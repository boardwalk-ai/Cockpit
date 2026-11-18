//! The OctoSlides loop, as on the web: the model plans, writes build.js, runs it
//! in the sandbox, validates, reads the text back and looks at rendered slides,
//! then fixes and repeats until it calls finish. The conversation stays on the
//! run, so the user can ask for changes afterwards.

use std::sync::Arc;

use serde_json::{json, Value};

use crate::cancel::Cancel;
use crate::llm::{self, LlmError};
use crate::runs::{Run, Status};
use crate::{memory, prompt, tools, AppState};

pub struct Limits {
    pub max_steps: u32,
    pub max_cost_usd: f64,
}

fn env_or<T: std::str::FromStr>(key: &str, default: T) -> T {
    std::env::var(key).ok().and_then(|v| v.parse().ok()).unwrap_or(default)
}

pub fn first_turn() -> Limits {
    Limits { max_steps: env_or("OCTOSLIDES_MAX_STEPS", 60), max_cost_usd: env_or("OCTOSLIDES_MAX_COST_USD", 3.0) }
}
pub fn follow_up() -> Limits {
    Limits { max_steps: env_or("OCTOSLIDES_FOLLOWUP_MAX_STEPS", 30), max_cost_usd: env_or("OCTOSLIDES_FOLLOWUP_MAX_COST_USD", 1.5) }
}

const MAX_TEXT_ONLY_TURNS: u32 = 2;

enum TurnEnd {
    Stopped,
    Failed(String),
}

/// Only the newest set of images stays in the context; older ones become text.
fn prune_old_images(messages: &mut [Value]) {
    let mut seen_latest = false;
    for m in messages.iter_mut().rev() {
        if m["role"] != "user" {
            continue;
        }
        let Some(parts) = m["content"].as_array() else { continue };
        if !parts.iter().any(|p| p["type"] == "image_url") {
            continue;
        }
        if !seen_latest {
            seen_latest = true;
            continue;
        }
        let text = parts.iter().filter(|p| p["type"] == "text").filter_map(|p| p["text"].as_str()).collect::<Vec<_>>().join("\n");
        m["content"] = json!(format!("{text}\n[images removed to save context]"));
    }
}

/// Before a follow-up: old file bodies and long tool outputs go (build.js is
/// rewritten whole each time); the model re-reads what it needs.
fn compact_history(messages: &mut [Value]) {
    for m in messages.iter_mut() {
        if m["role"] == "assistant" {
            if let Some(calls) = m["tool_calls"].as_array_mut() {
                for call in calls {
                    if call["function"]["name"] != "write_file" {
                        continue;
                    }
                    let args = call["function"]["arguments"].as_str().unwrap_or("");
                    if args.len() < 600 {
                        continue;
                    }
                    if let Ok(parsed) = serde_json::from_str::<Value>(args) {
                        let path = parsed["path"].as_str().unwrap_or("build.js");
                        call["function"]["arguments"] = json!(json!({ "path": path, "content": format!("[omitted from history; read_file {path} for the current version]") }).to_string());
                    }
                }
            }
        } else if m["role"] == "tool" {
            if let Some(c) = m["content"].as_str() {
                if c.chars().count() > 1200 {
                    m["content"] = json!(format!("{}\n…[trimmed from history]", c.chars().take(600).collect::<String>()));
                }
            }
        }
    }
}

/// Messages the user sent while the designer worked, folded in before the next call.
fn apply_inbox(run: &Run) {
    let notes: Vec<String> = std::mem::take(&mut run.lock().inbox);
    if notes.is_empty() {
        return;
    }
    let text = format!(
        "While you were working, the user added:\n{}\nFold this into the work in progress. Keep what is already built unless this requires changing it; do not start over. Then continue.",
        notes.iter().map(|n| format!("- {n}")).collect::<Vec<_>>().join("\n")
    );
    run.lock().messages.push(json!({ "role": "user", "content": text }));
    for n in notes {
        run.emit(json!({ "type": "steer", "text": n, "applied": true }));
    }
}

async fn run_turn(app: &AppState, run: &Arc<Run>, limits: Limits) -> Result<(), TurnEnd> {
    let (key, model) = tools::key_and_model(app, "octoslides_model", "anthropic/claude-sonnet-5.5").await.map_err(TurnEnd::Failed)?;
    run.emit(json!({ "type": "status", "text": format!("Designing with {model}") }));
    let specs = tools::specs();
    let turn_start_cost = run.lock().cost_usd;
    let mut text_only = 0;

    for step in 1..=limits.max_steps {
        if run.lock().stop_requested {
            return Err(TurnEnd::Stopped);
        }
        apply_inbox(run);
        let (messages, cancel) = {
            let mut st = run.lock();
            prune_old_images(&mut st.messages);
            let cancel = Arc::new(Cancel::default());
            st.step_cancel = Some(cancel.clone());
            (st.messages.clone(), cancel)
        };
        let progress_id = uuid::Uuid::new_v4().to_string();
        run.emit(json!({ "type": "thinking_started", "id": progress_id, "step": step }));
        let result = llm::complete(&app.http, &key, &model, &messages, &specs, run, &cancel, &progress_id).await;
        run.emit(json!({ "type": "thinking_finished", "id": progress_id }));
        {
            let mut st = run.lock();
            st.step_cancel = None;
            st.writing_chars = 0;
        }
        let data = match result {
            Ok(d) => d,
            Err(LlmError::Cancelled) => {
                if run.lock().stop_requested {
                    return Err(TurnEnd::Stopped);
                }
                // a steer cut the call short: fold the message in and ask again
                continue;
            }
            Err(LlmError::Failed(e)) => {
                if run.lock().stop_requested {
                    return Err(TurnEnd::Stopped);
                }
                return Err(TurnEnd::Failed(e));
            }
        };
        let (cost, steps) = {
            let mut st = run.lock();
            st.cost_usd += data.cost;
            st.steps += 1;
            (st.cost_usd, st.steps)
        };
        run.emit(json!({ "type": "usage", "costUsd": (cost * 10000.0).round() / 10000.0, "steps": steps }));
        if cost - turn_start_cost > limits.max_cost_usd {
            return Err(TurnEnd::Failed(format!("Stopped: this request reached its ${} cost limit.", limits.max_cost_usd)));
        }

        if data.tool_calls.is_empty() {
            text_only += 1;
            let mut st = run.lock();
            let mut msg = json!({ "role": "assistant", "content": data.content.unwrap_or_default() });
            if let Some(d) = data.reasoning_details {
                msg["reasoning_details"] = json!(d);
            }
            st.messages.push(msg);
            if text_only > MAX_TEXT_ONLY_TURNS {
                return Err(TurnEnd::Failed("The designer stopped without finishing.".into()));
            }
            st.messages.push(json!({ "role": "user", "content": "Continue with the next tool call. When the deck validates and you have reviewed the slides you changed, call finish." }));
            continue;
        }
        text_only = 0;
        {
            let mut msg = json!({ "role": "assistant", "content": data.content, "tool_calls": data.tool_calls });
            if let Some(d) = &data.reasoning_details {
                msg["reasoning_details"] = json!(d);
            }
            run.lock().messages.push(msg);
        }

        let mut image_parts: Vec<Value> = vec![];
        let mut finished: Option<String> = None;
        for (i, call) in data.tool_calls.iter().enumerate() {
            let (stopped, has_inbox) = {
                let st = run.lock();
                (st.stop_requested, !st.inbox.is_empty())
            };
            if stopped || has_inbox {
                // every tool call needs a result; the rest of the batch is not run
                let why = if stopped { "Cancelled: the user stopped the designer." } else { "Skipped: the user added a request before this ran. Re-plan with it." };
                let mut st = run.lock();
                for rest in &data.tool_calls[i..] {
                    st.messages.push(json!({ "role": "tool", "tool_call_id": rest["id"], "content": json!({ "skipped": true, "reason": why }).to_string() }));
                }
                break;
            }
            let name = call["function"]["name"].as_str().unwrap_or("").to_string();
            let id = call["id"].as_str().unwrap_or("").to_string();
            let args: Value = match serde_json::from_str(call["function"]["arguments"].as_str().unwrap_or("{}").trim().trim_start_matches('\u{feff}')) {
                Ok(v) => v,
                Err(e) if call["function"]["arguments"].as_str().unwrap_or("").trim().is_empty() => {
                    let _ = e;
                    json!({})
                }
                Err(e) => {
                    run.lock().messages.push(json!({ "role": "tool", "tool_call_id": id, "content": json!({ "error": format!("Arguments were not valid JSON: {e}") }).to_string() }));
                    continue;
                }
            };
            run.emit(json!({ "type": "tool_started", "id": id, "name": name, "summary": tools::short_args(&name, &args) }));
            let started = std::time::Instant::now();
            let ticker = {
                let run = run.clone();
                let id = id.clone();
                tokio::spawn(async move {
                    loop {
                        tokio::time::sleep(std::time::Duration::from_secs(1)).await;
                        run.emit(json!({ "type": "tool_progress", "id": id, "elapsedMs": started.elapsed().as_millis() as u64 }));
                    }
                })
            };
            let out = tools::execute(app, run, &name, &args).await;
            ticker.abort();
            run.emit(json!({ "type": "tool_finished", "id": id, "name": name, "ok": out.ok, "summary": out.summary }));
            run.lock().messages.push(json!({ "role": "tool", "tool_call_id": id, "content": out.content }));
            for (label, url) in out.images {
                image_parts.push(json!({ "type": "text", "text": format!("{label}:") }));
                image_parts.push(json!({ "type": "image_url", "image_url": { "url": url } }));
            }
            if name == "finish" && out.ok {
                finished = serde_json::from_str::<Value>(&out.content).ok().map(|v| v["summary"].as_str().unwrap_or("").to_string()).or(Some(String::new()));
            }
        }

        if run.lock().stop_requested {
            return Err(TurnEnd::Stopped);
        }
        // a message that arrived during the last step is handled before handing over
        if finished.is_some() && !run.lock().inbox.is_empty() {
            finished = None;
        }
        if let Some(summary) = finished {
            run.emit(json!({ "type": "complete", "summary": summary }));
            return Ok(());
        }
        if !image_parts.is_empty() {
            // tool messages carry text only; images follow as a user turn
            let mut parts = vec![json!({ "type": "text", "text": "Images from the tool results above." })];
            parts.extend(image_parts);
            run.lock().messages.push(json!({ "role": "user", "content": parts }));
        }
    }
    Err(TurnEnd::Failed(format!("Stopped after {} steps without finishing.", limits.max_steps)))
}

/// Runs a turn in the background and ends it properly whatever happens.
pub fn launch(app: AppState, run: Arc<Run>, limits: Limits) {
    app.runs.keep_lease(&run);
    tokio::spawn(async move {
        match run_turn(&app, &run, limits).await {
            Ok(()) => app.runs.finish(&run, Status::Idle).await,
            Err(TurnEnd::Stopped) => {
                let built = run.lock().deck_version > 0;
                run.emit(json!({ "type": "stopped", "message": if built { "Stopped. The deck is as it was after the last build." } else { "Stopped before the first build." } }));
                app.runs.finish(&run, Status::Idle).await;
            }
            Err(TurnEnd::Failed(message)) => {
                if run.lock().stop_requested {
                    run.emit(json!({ "type": "stopped", "message": "Stopped." }));
                    app.runs.finish(&run, Status::Idle).await;
                } else {
                    run.emit(json!({ "type": "error", "message": message }));
                    app.runs.finish(&run, Status::Error).await;
                }
            }
        }
    });
}

/// The first turn of a new deck.
pub async fn start(app: &AppState, run: &Arc<Run>, attached: Option<(String, String)>, uploaded: &[crate::attachments::UploadedSource]) {
    let (data_user, prompt_text) = {
        let st = run.lock();
        (st.data_user_id.clone(), st.prompt.clone())
    };
    let memory = memory::block(app.octopilot.as_ref(), data_user.as_deref()).await;
    let attach = attached
        .map(|(id, title)| format!("\n\n[The user attached their Octopilot document \"{title}\" (id {id}). Build the deck from it: read_document its text, outline and sources first; take facts only from it.]"))
        .unwrap_or_default();
    let upload_note = if uploaded.is_empty() {
        String::new()
    } else {
        format!(
            "\n\n[The user uploaded {} source file(s): {}. Call read_uploaded_file or search_uploaded_files to get their content. Build from these sources; do not invent facts. You may ask_user to clarify the presentation.]",
            uploaded.len(),
            uploaded
                .iter()
                .map(|f| format!("{}: {} ({}, {} extracted characters{})", f.index, f.name, f.kind, f.chars, f.asset.as_ref().map(|a| format!(", usable image at {a}")).unwrap_or_default()))
                .collect::<Vec<_>>()
                .join("; ")
        )
    };
    let system = if memory.is_empty() { prompt::SYSTEM_PROMPT.to_string() } else { format!("{}\n\n{memory}", prompt::SYSTEM_PROMPT) };
    run.lock().messages = vec![json!({ "role": "system", "content": system }), json!({ "role": "user", "content": format!("{prompt_text}{attach}{upload_note}") })];
    run.emit(json!({ "type": "run_started", "runId": run.id }));
    run.emit(json!({ "type": "turn_started", "text": prompt_text }));
    launch(app.clone(), run.clone(), first_turn());
}

/// A change request on an idle deck (the caller has claimed it).
pub async fn follow_up_turn(app: &AppState, run: &Arc<Run>, text: &str) {
    let edits = tokio::fs::read_to_string(run.dir.join("edits.json")).await.unwrap_or_default();
    let edits_note = if edits.contains("\"text\"") {
        "\n(edits.json holds the user's manual text edits; they are re-applied after every build. If this request changes one of those elements, update or remove its entry in edits.json too.)"
    } else {
        ""
    };
    {
        let mut st = run.lock();
        compact_history(&mut st.messages);
        st.messages.push(json!({ "role": "user", "content": format!("Change request for the existing deck (build.js and the other files are still in the workspace):\n{text}{edits_note}\nMake the change in build.js (or motion.json), rebuild, validate, render the slides you changed and check them, then call finish.") }));
    }
    run.emit(json!({ "type": "turn_started", "text": text }));
    launch(app.clone(), run.clone(), follow_up());
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_the_newest_images_stay() {
        let img = |t: &str| json!({ "role": "user", "content": [{ "type": "text", "text": t }, { "type": "image_url", "image_url": { "url": "data:x" } }] });
        let mut m = vec![img("old"), json!({ "role": "tool", "content": "x" }), img("new")];
        prune_old_images(&mut m);
        assert_eq!(m[0]["content"], "old\n[images removed to save context]");
        assert!(m[2]["content"].is_array());
    }

    #[test]
    fn history_drops_old_file_bodies() {
        let big = "x".repeat(700);
        let mut m = vec![
            json!({ "role": "assistant", "tool_calls": [{ "function": { "name": "write_file", "arguments": json!({ "path": "build.js", "content": big }).to_string() } }] }),
            json!({ "role": "tool", "content": "y".repeat(1300) }),
        ];
        compact_history(&mut m);
        assert!(m[0]["tool_calls"][0]["function"]["arguments"].as_str().unwrap().contains("omitted from history"));
        assert!(m[1]["content"].as_str().unwrap().ends_with("[trimmed from history]"));
    }
}
