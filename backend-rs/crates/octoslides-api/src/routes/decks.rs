//! The app's deck API (prefix /v1). Decks are the web's decks: the same rows,
//! folders and event stream.
//!
//!   GET    /v1/decks                 your decks (app and web), newest first
//!   POST   /v1/decks                 multipart: prompt, documentId?, files[] -> { id }
//!   GET    /v1/decks/:id             one deck's summary
//!   GET    /v1/decks/:id/events      server-sent events: history, then live
//!   POST   /v1/decks/:id/answer      { answer } to the designer's question
//!   POST   /v1/decks/:id/messages    { text }: a note while it works, or a change after
//!   POST   /v1/decks/:id/stop
//!   DELETE /v1/decks/:id
//!   GET    /v1/decks/:id/file        the .pptx (marks re-applied)
//!   GET    /v1/decks/:id/slides/:n   a rendered slide (PNG)

use std::convert::Infallible;
use std::sync::Arc;
use std::time::Duration;

use axum::body::Body;
use axum::extract::{Multipart, Path, State};
use axum::http::{header, StatusCode};
use axum::response::sse::{Event, KeepAlive, Sse};
use axum::response::{IntoResponse, Response};
use axum::Json;
use futures::Stream;
use octo_common::{ApiError, AuthedUser};
use serde::Deserialize;
use serde_json::{json, Value};

use crate::attachments::Upload;
use crate::runs::{Account, Run, RunError, Status};
use crate::{agent, rag, stamp, workspace, AppState};

/// The caller as an OctoSlides owner: `users.id` (the web keys decks by it).
pub async fn account(state: &AppState, user: &AuthedUser) -> Result<Account, ApiError> {
    if let Some(access) = &state.access {
        access.admit(user, Some("octoslides")).await?;
    }
    let Some(pool) = &state.octopilot else {
        // dev: no shared DB, the token's uid stands in for the account
        return Ok(Account { owner_id: user.uid.clone(), data_user_id: None, email: user.email.clone().unwrap_or_else(|| "dev@octopilot.local".into()), is_pro: false });
    };
    let found = octo_common::identity::user_by_firebase_uid(pool, &user.uid).await?;
    let Some(row) = found else {
        // dev auth against a real DB (end-to-end tests): a test owner that no
        // real account can collide with, and an optional test user for memory
        if !state.firebase.enabled() {
            return Ok(Account {
                owner_id: format!("dev-{}", user.uid),
                data_user_id: std::env::var("OCTOSLIDES_DEV_USER_ID").ok().filter(|v| uuid::Uuid::parse_str(v).is_ok()),
                email: user.email.clone().unwrap_or_else(|| "dev@octopilot.local".into()),
                is_pro: false,
            });
        }
        return Err(ApiError::unauthorized("No Octopilot account for this sign-in. Sign in on octopilotai.app once first."));
    };
    let pro = row.plan.as_deref().is_some_and(|p| {
        let p = p.to_lowercase();
        ["pro", "premium", "plus", "paid"].iter().any(|w| p.contains(w))
    });
    Ok(Account { owner_id: row.id.clone(), data_user_id: Some(row.id), email: row.email.or(user.email.clone()).unwrap_or_default(), is_pro: pro })
}

fn run_error(e: RunError) -> ApiError {
    match e {
        RunError::TooMany => ApiError::new(StatusCode::TOO_MANY_REQUESTS, e.to_string()),
        RunError::Busy(_) => ApiError::new(StatusCode::CONFLICT, e.to_string()),
        RunError::Io(m) => ApiError::internal(m),
    }
}

async fn deck(state: &AppState, user: &AuthedUser, id: &str) -> Result<(Account, Arc<Run>), ApiError> {
    let acct = account(state, user).await?;
    let run = state.runs.get(id, &acct.owner_id).await.ok_or_else(|| ApiError::not_found("Deck not found."))?;
    Ok((acct, run))
}

/// A short title from the request (the web shows the prompt; the app a title).
fn title_of(prompt: &str) -> String {
    let first = prompt.lines().find(|l| !l.trim().is_empty()).unwrap_or("").trim();
    let t: String = first.chars().take(60).collect();
    if first.chars().count() > 60 {
        format!("{}…", t.trim_end())
    } else if t.is_empty() {
        "New deck".into()
    } else {
        t
    }
}

/// The palette the user picked, from the question/answer events.
fn theme_of(events: &[Value]) -> Option<String> {
    let mut asked_color = false;
    let mut theme = None;
    for e in events {
        match e["type"].as_str() {
            Some("ask_user") => asked_color = e["kind"] == "color_theme",
            Some("answered") if asked_color => {
                theme = e["text"].as_str().and_then(crate::prompt::find_theme).map(|t| t.name.to_string()).or(theme);
                asked_color = false;
            }
            _ => {}
        }
    }
    theme
}

fn slide_count(events: &[Value]) -> usize {
    events.iter().rev().find(|e| e["type"] == "slides_rendered").and_then(|e| e["slides"].as_array()).map(Vec::len).unwrap_or(0)
}

fn summary_of_run(run: &Run) -> Value {
    let st = run.lock();
    let status = match st.status {
        Status::Running => "designing",
        Status::WaitingForUser => "waiting",
        Status::Error => "failed",
        Status::Idle => {
            if st.deck_version > 0 { "ready" } else { "idle" }
        }
    };
    let progress = st.events.iter().rev().find(|e| e["type"] == "tool_started").and_then(|e| e["summary"].as_str()).map(str::to_string);
    json!({
        "id": run.id,
        "title": title_of(&st.prompt),
        "prompt": st.prompt.chars().take(200).collect::<String>(),
        "status": status,
        "slideCount": slide_count(&st.events),
        "themeName": theme_of(&st.events),
        "progress": if st.active { progress } else { None },
        "createdAt": st.created_at.to_rfc3339(),
        "updatedAt": st.saved_at.unwrap_or(st.created_at).to_rfc3339(),
        "busyOn": Value::Null,
    })
}

pub async fn list(State(state): State<AppState>, user: AuthedUser) -> Result<Json<Value>, ApiError> {
    let acct = account(&state, &user).await?;
    let live = state.runs.live(&acct.owner_id);
    let mut out: Vec<Value> = live.iter().map(|r| summary_of_run(r)).collect();
    if let Some(pool) = &state.octopilot {
        for row in crate::db::list(pool, &acct.owner_id).await {
            if live.iter().any(|r| r.id == row.id) {
                continue;
            }
            let rendered = slide_count(&row.events);
            let status = if row.busy_on.as_deref() == Some("web") {
                "designing"
            } else if row.status == "error" {
                "failed"
            } else if rendered > 0 {
                "ready"
            } else {
                "idle"
            };
            out.push(json!({
                "id": row.id,
                "title": title_of(&row.prompt),
                "prompt": row.prompt.chars().take(200).collect::<String>(),
                "status": status,
                "slideCount": rendered,
                "themeName": theme_of(&row.events),
                "progress": if row.busy_on.as_deref() == Some("web") { Some("Being designed on octopilotai.app") } else { None },
                "createdAt": row.created_at.to_rfc3339(),
                "updatedAt": row.updated_at.to_rfc3339(),
                "busyOn": row.busy_on,
            }));
        }
    }
    out.sort_by(|a, b| b["updatedAt"].as_str().cmp(&a["updatedAt"].as_str()));
    out.truncate(30);
    Ok(Json(json!({ "decks": out })))
}

pub async fn create(State(state): State<AppState>, user: AuthedUser, mut form: Multipart) -> Result<(StatusCode, Json<Value>), ApiError> {
    let acct = account(&state, &user).await?;
    let mut prompt = String::new();
    let mut document_id: Option<String> = None;
    let mut files: Vec<Upload> = vec![];
    while let Some(field) = form.next_field().await.map_err(|e| ApiError::bad_request(format!("Could not read the upload: {e}")))? {
        match field.name().unwrap_or("") {
            "prompt" => prompt = field.text().await.unwrap_or_default().trim().to_string(),
            "documentId" => document_id = Some(field.text().await.unwrap_or_default()).filter(|d| !d.trim().is_empty()),
            "files" => {
                let name = field.file_name().unwrap_or("file").to_string();
                let bytes = field.bytes().await.map_err(|e| ApiError::bad_request(format!("Could not read {name}: {e}")))?;
                if bytes.len() > crate::attachments::MAX_FILE_BYTES {
                    return Err(ApiError::bad_request("Each file must be 20 MB or smaller."));
                }
                files.push(Upload { name, bytes: bytes.to_vec() });
            }
            _ => {}
        }
    }
    crate::attachments::validate(&files).map_err(ApiError::bad_request)?;
    if prompt.is_empty() {
        return Err(ApiError::bad_request("Describe the deck you want."));
    }
    if prompt.chars().count() > 20_000 {
        return Err(ApiError::bad_request("The request is longer than 20,000 characters."));
    }
    let attached = match (&document_id, &state.octopilot, &acct.data_user_id) {
        (Some(doc), Some(pool), Some(user_id)) => {
            let found: Option<(String, String)> = sqlx::query_as("SELECT id::text, title FROM documents WHERE id = $1::uuid AND user_id = $2::uuid")
                .bind(doc)
                .bind(user_id)
                .fetch_optional(pool)
                .await
                .ok()
                .flatten();
            Some(found.ok_or_else(|| ApiError::not_found("That document was not found in your account."))?)
        }
        (Some(_), _, _) => return Err(ApiError::not_found("That document was not found in your account.")),
        _ => None,
    };

    let run = state.runs.create(&acct, prompt).await.map_err(run_error)?;
    let sources = if files.is_empty() {
        vec![]
    } else {
        match state.reader.save(state.octopilot.as_ref(), &run.dir, files).await {
            Ok(s) => s,
            Err(e) => {
                state.runs.delete(&run.id, &acct.owner_id).await;
                return Err(ApiError::bad_request(e));
            }
        }
    };
    for (src, text) in &sources {
        if !text.trim().is_empty() {
            if let Err(e) = rag::index_upload(&state.gyr, &acct.owner_id, &run.id, src.index, &src.name, text).await {
                tracing::warn!(run = %run.id, "upload not indexed: {e}");
            }
        }
    }
    let uploaded: Vec<_> = sources.into_iter().map(|(s, _)| s).collect();
    agent::start(&state, &run, attached, &uploaded).await;
    Ok((StatusCode::CREATED, Json(json!({ "id": run.id }))))
}

pub async fn get_one(State(state): State<AppState>, user: AuthedUser, Path(id): Path<String>) -> Result<Json<Value>, ApiError> {
    let (_, run) = deck(&state, &user, &id).await?;
    Ok(Json(summary_of_run(&run)))
}

pub async fn events(State(state): State<AppState>, user: AuthedUser, Path(id): Path<String>) -> Result<Sse<impl Stream<Item = Result<Event, Infallible>>>, ApiError> {
    let (_, run) = deck(&state, &user, &id).await?;
    let (history, mut rx) = run.subscribe();
    let stream = async_stream::stream! {
        // keep the run (and its sender) alive while someone listens
        let _run = run;
        for e in history {
            yield Ok(Event::default().event(e["type"].as_str().unwrap_or("message")).data(e.to_string()));
        }
        loop {
            match rx.recv().await {
                Ok(e) => yield Ok(Event::default().event(e["type"].as_str().unwrap_or("message")).data(e.to_string())),
                // a slow reader missed some progress updates: carry on with the next
                Err(tokio::sync::broadcast::error::RecvError::Lagged(_)) => continue,
                Err(_) => break,
            }
        }
    };
    Ok(Sse::new(stream).keep_alive(KeepAlive::new().interval(Duration::from_secs(15))))
}

#[derive(Deserialize)]
pub struct AnswerBody {
    answer: String,
}

pub async fn answer(State(state): State<AppState>, user: AuthedUser, Path(id): Path<String>, Json(body): Json<AnswerBody>) -> Result<Json<Value>, ApiError> {
    let (_, run) = deck(&state, &user, &id).await?;
    let text: String = body.answer.trim().chars().take(4000).collect();
    if text.is_empty() {
        return Err(ApiError::bad_request("Answer is empty."));
    }
    if !run.answer(text) {
        return Err(ApiError::new(StatusCode::CONFLICT, "The designer is not waiting for an answer."));
    }
    Ok(Json(json!({ "ok": true })))
}

#[derive(Deserialize)]
pub struct MessageBody {
    text: String,
}

pub async fn message(State(state): State<AppState>, user: AuthedUser, Path(id): Path<String>, Json(body): Json<MessageBody>) -> Result<(StatusCode, Json<Value>), ApiError> {
    let (_, run) = deck(&state, &user, &id).await?;
    let text = body.text.trim().to_string();
    if text.is_empty() {
        return Err(ApiError::bad_request("Say what to change."));
    }
    if text.chars().count() > 4000 {
        return Err(ApiError::bad_request("The request is longer than 4,000 characters."));
    }
    if run.is_active() {
        let interrupted = run.steer(&text);
        return Ok((StatusCode::ACCEPTED, Json(json!({ "ok": true, "mode": "steer", "interrupted": interrupted }))));
    }
    state.runs.claim(&run).await.map_err(run_error)?;
    agent::follow_up_turn(&state, &run, &text).await;
    Ok((StatusCode::ACCEPTED, Json(json!({ "ok": true, "mode": "turn" }))))
}

pub async fn stop(State(state): State<AppState>, user: AuthedUser, Path(id): Path<String>) -> Result<Json<Value>, ApiError> {
    let (_, run) = deck(&state, &user, &id).await?;
    if !run.is_active() {
        return Ok(Json(json!({ "ok": true, "alreadyIdle": true })));
    }
    run.stop();
    Ok(Json(json!({ "ok": true })))
}

pub async fn delete(State(state): State<AppState>, user: AuthedUser, Path(id): Path<String>) -> Result<Json<Value>, ApiError> {
    let acct = account(&state, &user).await?;
    if !state.runs.delete(&id, &acct.owner_id).await {
        return Err(ApiError::not_found("Deck not found."));
    }
    rag::remove_uploads(&state.gyr, &id).await;
    Ok(Json(json!({ "ok": true })))
}

pub async fn file(State(state): State<AppState>, user: AuthedUser, Path(id): Path<String>) -> Result<Response, ApiError> {
    let (_, run) = deck(&state, &user, &id).await?;
    let data = tokio::fs::read(run.dir.join("out/deck.pptx")).await.map_err(|_| ApiError::not_found("Not built yet."))?;
    let (email, pro, opt_out, title) = {
        let st = run.lock();
        (st.email.clone(), st.is_pro, st.watermark_opt_out, title_of(&st.prompt))
    };
    // the marks go on again at every download, whatever happened to the file
    let mark = stamp::watermark_state(state.octopilot.as_ref(), &email, pro, opt_out).await;
    let deck_id = run.id.clone();
    let out = tokio::task::spawn_blocking(move || stamp::stamp(&data, mark.enabled, &deck_id)).await.map_err(|e| ApiError::internal(e.to_string()))?.map_err(ApiError::internal)?;
    let safe: String = title.chars().filter(|c| c.is_alphanumeric() || *c == ' ' || *c == '-').collect::<String>().trim().to_string();
    let name = if safe.is_empty() { format!("octoslides-{}", &run.id[..8]) } else { safe };
    Ok((
        [
            (header::CONTENT_TYPE, "application/vnd.openxmlformats-officedocument.presentationml.presentation".to_string()),
            (header::CONTENT_DISPOSITION, format!("attachment; filename=\"{}.pptx\"", name.replace('"', ""))),
            (header::CACHE_CONTROL, "private, no-store".to_string()),
        ],
        Body::from(out),
    )
        .into_response())
}

pub async fn slide(State(state): State<AppState>, user: AuthedUser, Path((id, n)): Path<(String, String)>) -> Result<Response, ApiError> {
    let (_, run) = deck(&state, &user, &id).await?;
    let num: u32 = n.trim_end_matches(".png").parse().map_err(|_| ApiError::not_found("No such slide."))?;
    let path = workspace::resolve(&run.dir, &format!("out/render/slide-{num}.png")).map_err(|_| ApiError::not_found("No such slide."))?;
    let data = tokio::fs::read(path).await.map_err(|_| ApiError::not_found("Not rendered yet."))?;
    Ok(([(header::CONTENT_TYPE, "image/png"), (header::CACHE_CONTROL, "private, max-age=60")], Body::from(data)).into_response())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn titles_and_themes() {
        assert_eq!(title_of("\n  Campus composting proposal\nmore"), "Campus composting proposal");
        assert_eq!(title_of(""), "New deck");
        assert!(title_of(&"a".repeat(80)).ends_with('…'));
        let events = vec![
            json!({ "type": "ask_user", "kind": "slide_count" }),
            json!({ "type": "answered", "text": "6 slides" }),
            json!({ "type": "ask_user", "kind": "color_theme" }),
            json!({ "type": "answered", "text": "moss ledger" }),
        ];
        assert_eq!(theme_of(&events).as_deref(), Some("Moss Ledger"));
        assert_eq!(theme_of(&events[..2]), None);
    }
}
