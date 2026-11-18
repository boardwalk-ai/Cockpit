//! One streamed model call on OpenRouter (OpenAI-style tool calls), as the web
//! makes it: Anthropic prompt caching, reasoning, usage with cost. Streaming
//! lets a steer or Stop cut the call short, and tells us when the model is in
//! the middle of writing a long file.

use std::time::{Duration, Instant};

use futures::StreamExt;
use serde_json::{json, Value};

use crate::cancel::Cancel;
use crate::runs::Run;

const URL: &str = "https://openrouter.ai/api/v1/chat/completions";
const TIMEOUT: Duration = Duration::from_secs(180);
const MAX_OUTPUT_TOKENS: u32 = 16_000;

pub struct Completion {
    pub content: Option<String>,
    pub tool_calls: Vec<Value>,
    pub reasoning_details: Option<Vec<Value>>,
    pub cost: f64,
}

#[derive(Debug)]
pub enum LlmError {
    /// A steer or Stop cut the call short.
    Cancelled,
    Failed(String),
}

/// Characters of a write_file `content` string so far, before its JSON is complete.
pub fn streamed_content_chars(args: &str) -> usize {
    let Some(start) = args.find("\"content\"") else { return 0 };
    let rest = &args[start + "\"content\"".len()..];
    let Some(colon) = rest.find(':') else { return 0 };
    let Some(body) = rest[colon + 1..].trim_start().strip_prefix('"') else { return 0 };
    let c: Vec<char> = body.chars().collect();
    let (mut i, mut count) = (0, 0);
    while i < c.len() {
        match c[i] {
            '"' => break,
            '\\' => {
                if i + 1 >= c.len() {
                    break;
                }
                if c[i + 1] == 'u' {
                    if i + 5 >= c.len() {
                        break;
                    }
                    i += 6;
                } else {
                    i += 2;
                }
            }
            _ => i += 1,
        }
        count += 1;
    }
    count
}

/// Cache breakpoints on the system prompt and the newest message, so each step
/// re-reads the long, unchanged prefix from Anthropic's prompt cache.
fn with_cache_breakpoints(messages: &[Value]) -> Vec<Value> {
    fn mark(m: &mut Value) {
        let mut parts: Vec<Value> = match &m["content"] {
            Value::String(s) => vec![json!({ "type": "text", "text": if s.is_empty() { " " } else { s } })],
            Value::Array(a) => a.clone(),
            _ => return,
        };
        if let Some(last) = parts.last_mut() {
            last["cache_control"] = json!({ "type": "ephemeral" });
        }
        m["content"] = Value::Array(parts);
    }
    let mut out = messages.to_vec();
    if let Some(first) = out.first_mut() {
        mark(first);
    }
    if out.len() > 1 {
        if let Some(last) = out.last_mut() {
            mark(last);
        }
    }
    out
}

#[allow(clippy::too_many_arguments)]
pub async fn complete(
    http: &reqwest::Client,
    key: &str,
    model: &str,
    messages: &[Value],
    tools: &[Value],
    run: &Run,
    cancel: &Cancel,
    progress_id: &str,
) -> Result<Completion, LlmError> {
    let anthropic = model.starts_with("anthropic/");
    let body = json!({
        "model": model,
        "messages": if anthropic { with_cache_breakpoints(messages) } else { messages.to_vec() },
        "tools": tools,
        "tool_choice": "auto",
        "temperature": 0.4,
        "max_tokens": MAX_OUTPUT_TOKENS,
        "reasoning": if anthropic { json!({ "max_tokens": 2000 }) } else { json!({ "enabled": true }) },
        "usage": { "include": true },
        "stream": true,
    });
    let send = http
        .post(URL)
        .bearer_auth(key)
        .header("HTTP-Referer", "https://octopilotai.app")
        .header("X-Title", "OctoSlides")
        .json(&body)
        .timeout(TIMEOUT)
        .send();
    let res = tokio::select! {
        r = send => r.map_err(|e| LlmError::Failed(format!("OpenRouter: {e}")))?,
        _ = cancel.cancelled() => return Err(LlmError::Cancelled),
    };
    if !res.status().is_success() {
        let status = res.status().as_u16();
        let text = res.text().await.unwrap_or_default();
        return Err(LlmError::Failed(format!("OpenRouter {status}: {}", text.chars().take(300).collect::<String>())));
    }

    let mut stream = res.bytes_stream();
    let mut buf = String::new();
    let mut content = String::new();
    let mut reasoning = String::new();
    let mut details: Vec<Value> = vec![];
    // (id, name, args)
    let mut calls: Vec<(String, String, String)> = vec![];
    // write_file progress per call index: (id, path, chars, sent chars, sent at)
    let mut writing: std::collections::BTreeMap<usize, (String, String, usize, Option<usize>, Instant)> = Default::default();
    let mut shown = String::new();
    let mut shown_at = Instant::now() - Duration::from_secs(1);
    let mut cost = 0.0;
    let mut completed = false;

    let result: Result<(), LlmError> = async {
        loop {
            let chunk = tokio::select! {
                c = stream.next() => c,
                _ = cancel.cancelled() => return Err(LlmError::Cancelled),
            };
            let Some(chunk) = chunk else { break };
            let chunk = chunk.map_err(|e| LlmError::Failed(format!("OpenRouter stream: {e}")))?;
            buf.push_str(&String::from_utf8_lossy(&chunk));
            while let Some(nl) = buf.find('\n') {
                let line = buf[..nl].trim().to_string();
                buf.drain(..=nl);
                let Some(payload) = line.strip_prefix("data:").map(str::trim) else { continue };
                if payload == "[DONE]" {
                    continue;
                }
                let Ok(v) = serde_json::from_str::<Value>(payload) else { continue };
                if let Some(msg) = v["error"]["message"].as_str() {
                    return Err(LlmError::Failed(format!("OpenRouter: {msg}")));
                }
                if let Some(c) = v["usage"]["cost"].as_f64() {
                    cost = c;
                }
                let delta = &v["choices"][0]["delta"];
                if delta.is_null() {
                    continue;
                }
                if let Some(ds) = delta["reasoning_details"].as_array().filter(|d| !d.is_empty()) {
                    for d in ds {
                        if let Some(t) = d["text"].as_str().or(d["summary"].as_str()) {
                            reasoning.push_str(t);
                        }
                        details.push(d.clone());
                    }
                } else if let Some(r) = delta["reasoning"].as_str() {
                    reasoning.push_str(r);
                }
                if let Some(c) = delta["content"].as_str() {
                    content.push_str(c);
                }
                let thinking = if reasoning.is_empty() { &content } else { &reasoning };
                if !thinking.is_empty() && *thinking != shown && (shown.is_empty() || shown_at.elapsed() >= Duration::from_millis(100)) {
                    run.emit(json!({ "type": "thinking_progress", "id": progress_id, "text": thinking }));
                    shown = thinking.clone();
                    shown_at = Instant::now();
                }
                for tc in delta["tool_calls"].as_array().cloned().unwrap_or_default() {
                    let i = tc["index"].as_u64().unwrap_or(0) as usize;
                    while calls.len() <= i {
                        calls.push(Default::default());
                    }
                    if let Some(id) = tc["id"].as_str() {
                        calls[i].0 = id.to_string();
                    }
                    if let Some(n) = tc["function"]["name"].as_str() {
                        calls[i].1.push_str(n);
                    }
                    if let Some(a) = tc["function"]["arguments"].as_str() {
                        calls[i].2.push_str(a);
                    }
                    if calls[i].1 == "write_file" {
                        let chars = streamed_content_chars(&calls[i].2);
                        let path = calls[i]
                            .2
                            .split("\"path\"")
                            .nth(1)
                            .and_then(|r| r.split('"').nth(1))
                            .filter(|p| !p.is_empty())
                            .unwrap_or("build.js")
                            .to_string();
                        let state = writing.entry(i).or_insert_with(|| (format!("{progress_id}:code:{i}"), path.clone(), 0, None, Instant::now()));
                        state.1 = path;
                        state.2 = chars;
                        run.lock().writing_chars = chars;
                        if state.3.is_none() || state.4.elapsed() >= Duration::from_millis(100) {
                            run.emit(json!({ "type": "code_progress", "id": state.0, "path": state.1, "chars": chars }));
                            state.3 = Some(chars);
                            state.4 = Instant::now();
                        }
                    } else {
                        run.lock().writing_chars = 0;
                    }
                }
            }
        }
        completed = true;
        Ok(())
    }
    .await;

    // the latest progress, whatever happened
    let thinking = if reasoning.is_empty() { &content } else { &reasoning };
    if *thinking != shown {
        run.emit(json!({ "type": "thinking_progress", "id": progress_id, "text": thinking }));
    }
    for (id, path, chars, sent, _) in writing.values() {
        if Some(*chars) != *sent {
            run.emit(json!({ "type": "code_progress", "id": id, "path": path, "chars": chars }));
        }
        run.emit(json!({ "type": "code_finished", "id": id, "interrupted": !completed }));
    }
    result?;

    let stamp = chrono::Utc::now().timestamp_millis();
    let tool_calls = calls
        .into_iter()
        .enumerate()
        .filter(|(_, c)| !c.1.is_empty())
        .map(|(i, (id, name, args))| {
            json!({ "id": if id.is_empty() { format!("call_{stamp}_{i}") } else { id }, "type": "function", "function": { "name": name, "arguments": args } })
        })
        .collect();
    Ok(Completion {
        content: if content.is_empty() { None } else { Some(content) },
        tool_calls,
        reasoning_details: if details.is_empty() { None } else { Some(details) },
        cost,
    })
}

/// A plain (non-streamed) call, for the critic, image generation and OCR.
pub async fn call(http: &reqwest::Client, key: &str, model: &str, body: Value, timeout: Duration) -> Result<(Value, f64), String> {
    let mut body = body;
    body["model"] = json!(model);
    body["usage"] = json!({ "include": true });
    let res = http
        .post(URL)
        .bearer_auth(key)
        .header("HTTP-Referer", "https://octopilotai.app")
        .header("X-Title", "OctoSlides")
        .json(&body)
        .timeout(timeout)
        .send()
        .await
        .map_err(|e| format!("OpenRouter: {e}"))?;
    let status = res.status();
    let text = res.text().await.unwrap_or_default();
    if !status.is_success() {
        return Err(format!("OpenRouter {}: {}", status.as_u16(), text.chars().take(300).collect::<String>()));
    }
    let v: Value = serde_json::from_str(&text).map_err(|e| e.to_string())?;
    if let Some(m) = v["error"]["message"].as_str() {
        return Err(format!("OpenRouter: {m}"));
    }
    let cost = v["usage"]["cost"].as_f64().unwrap_or(0.0);
    Ok((v, cost))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn counts_streamed_file_chars() {
        assert_eq!(streamed_content_chars(r#"{"path":"build.js","content":"abc"#), 3);
        assert_eq!(streamed_content_chars(r#"{"path":"build.js","content":"a\nb\"c"#), 5);
        assert_eq!(streamed_content_chars(r#"{"path":"build.js","content":"éx"#), 2);
        assert_eq!(streamed_content_chars(r#"{"path":"build.js","content":"héllo"}"#), 5);
        assert_eq!(streamed_content_chars(r#"{"path":"build.js""#), 0);
    }

    #[test]
    fn cache_marks_first_and_last() {
        let m = vec![json!({ "role": "system", "content": "sys" }), json!({ "role": "user", "content": "a" }), json!({ "role": "user", "content": "b" })];
        let out = with_cache_breakpoints(&m);
        assert_eq!(out[0]["content"][0]["cache_control"]["type"], "ephemeral");
        assert!(out[1]["content"].is_string());
        assert_eq!(out[2]["content"][0]["cache_control"]["type"], "ephemeral");
    }
}
