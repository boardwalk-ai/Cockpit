//! Guided Generation's Generation step as a server job: it keeps writing when
//! the app closes, takes the word credits when the essay is done, and saves
//! the raw essay into the student's Library row — so nothing is lost and the
//! essay is waiting when they come back.
//!
//! - `POST /v1/guided/jobs`                 start (or join) the job for a document
//! - `GET  /v1/guided/jobs?documentId=…`    the document's latest job, if any
//! - `GET  /v1/guided/jobs/:id/events?since=n`  its events from n on (SSE), live
//!
//! While it runs, the job holds the document's lock as a worker under the
//! app session's own holder, so the app may keep working on it but no other
//! device can take it over. Jobs live in memory (one octopilot-rs); a
//! restart loses a running one, and its lease lapses by itself.

use std::collections::HashMap;
use std::convert::Infallible;
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

use axum::extract::{Path, Query, State};
use axum::http::HeaderMap;
use axum::response::sse::Event;
use axum::Json;
use serde::Deserialize;
use serde_json::{json, Value};
use tokio::sync::Notify;

use crate::auth::AuthedUser;
use crate::db::{self, db_err};
use crate::error::ApiError;
use crate::guided_generate::{run_generation, GenerateBody};
use crate::AppState;

/// A worker's lease; renewed while the job runs.
const WORKER_LEASE_SECS: f64 = 900.0;
/// Kept after the end, so a returning app can still read how it went.
const KEEP_DONE: Duration = Duration::from_secs(30 * 60);

pub struct Job {
    pub id: String,
    pub uid: String,
    pub document_id: String,
    events: Mutex<Vec<Value>>,
    done: Mutex<Option<Instant>>,
    notify: Notify,
}

impl Job {
    fn push(&self, v: Value) {
        self.events.lock().unwrap().push(v);
        self.notify.notify_waiters();
    }

    fn finish(&self) {
        *self.done.lock().unwrap() = Some(Instant::now());
        self.notify.notify_waiters();
    }

    pub fn is_done(&self) -> bool {
        self.done.lock().unwrap().is_some()
    }

    fn from(&self, since: usize) -> Vec<Value> {
        let e = self.events.lock().unwrap();
        e.get(since.min(e.len())..).map(|s| s.to_vec()).unwrap_or_default()
    }
}

fn jobs() -> &'static Mutex<HashMap<String, Arc<Job>>> {
    static JOBS: OnceLock<Mutex<HashMap<String, Arc<Job>>>> = OnceLock::new();
    JOBS.get_or_init(Default::default)
}

fn tidy(map: &mut HashMap<String, Arc<Job>>) {
    map.retain(|_, j| j.done.lock().unwrap().is_none_or(|t| t.elapsed() < KEEP_DONE));
}

/// The running job for [doc], if there is one.
fn running_for(doc: &str) -> Option<Arc<Job>> {
    let mut map = jobs().lock().unwrap();
    tidy(&mut map);
    map.values().find(|j| j.document_id == doc && !j.is_done()).cloned()
}

/// The web's `creditsFromWords`: a credit per ten words.
pub fn credits_from_words(words: u32) -> i64 {
    if words == 0 { 0 } else { ((words as f64 / 10.0).round() as i64).max(1) }
}

/// The Library state with the raw essay put in: the draft moves to Preview
/// (any old grade or editor document is for older text), and the keys other
/// tools read follow.
pub fn state_with_essay(mut state: Value, essay: &str, bibliography: &str, words: u32) -> Value {
    let paragraphs: Vec<&str> = essay.split('\n').map(str::trim).filter(|l| !l.is_empty()).collect();
    let body = paragraphs.join("\n");
    if !state.is_object() {
        state = json!({});
    }
    let steps = ["Instructions", "Outlines", "Configuration", "Format", "Generation", "Preview", "Humanizer", "Editor", "Export"];
    if let Some(draft) = state.get_mut("draft").and_then(|d| d.as_object_mut()) {
        draft.insert(
            "essay".into(),
            json!({ "generatedEssay": essay, "generatedBibliography": bibliography, "words": words, "isHumanized": false }),
        );
        draft.insert("step".into(), json!("preview"));
        draft.remove("grade");
        draft.remove("document");
        draft.insert("updatedAt".into(), json!(chrono::Utc::now().to_rfc3339()));
    }
    let o = state.as_object_mut().unwrap();
    o.insert("v".into(), json!(1));
    o.insert("body".into(), json!(body));
    o.insert("delta".into(), json!([{ "insert": format!("{body}\n") }]));
    o.insert("bibliography".into(), json!(bibliography));
    let progress = o.entry("progress").or_insert_with(|| json!({}));
    if let Some(p) = progress.as_object_mut() {
        p.insert("tool".into(), json!("guided"));
        p.insert("status".into(), json!("in_progress"));
        p.insert("step".into(), json!("Step 6 of 9 · Preview"));
        p.insert("done".into(), json!(&steps[..5]));
        p.insert("todo".into(), json!(&steps[5..]));
        p.insert("hasEssay".into(), json!(true));
        p.insert("humanized".into(), json!(false));
        p.insert("edited".into(), json!(false));
        p.insert("rubricGraded".into(), json!(false));
    }
    state
}

async fn save_essay(st: &AppState, doc: &str, uid: &str, essay: &str, bibliography: &str, words: u32) -> Result<(), ApiError> {
    let row = sqlx::query_scalar::<_, Value>("SELECT state FROM documents WHERE id = $1::uuid AND user_id = $2::uuid")
        .bind(doc)
        .bind(uid)
        .fetch_optional(&st.db)
        .await
        .map_err(db_err)?
        .ok_or_else(|| ApiError::not_found("document not found"))?;
    let state = state_with_essay(row, essay, bibliography, words);
    let count = essay.split_whitespace().count() as i32;
    let preview: String = state["body"].as_str().unwrap_or("").chars().take(200).collect();
    sqlx::query(
        "UPDATE documents SET state = $3, word_count = $4, preview = $5, status = 'in_progress', \
                step = 'Step 6 of 9 · Preview' WHERE id = $1::uuid AND user_id = $2::uuid",
    )
    .bind(doc)
    .bind(uid)
    .bind(&state)
    .bind(count)
    .bind(preview)
    .execute(&st.db)
    .await
    .map_err(db_err)?;
    Ok(())
}

/// Holds [doc] as a worker under [holder] (the app session's own lock may
/// already be there); refused while another session or worker has it.
async fn hold_as_worker(st: &AppState, doc: &str, uid: &str, holder: &str) -> Result<bool, ApiError> {
    let row = sqlx::query(
        "INSERT INTO document_locks (document_id, user_id, holder, mode, device, kind, expires_at) \
         VALUES ($1::uuid, $2::uuid, $3, 'guided', '', 'worker', now() + make_interval(secs => $4)) \
         ON CONFLICT (document_id) DO UPDATE SET holder = EXCLUDED.holder, mode = 'guided', kind = 'worker', \
                expires_at = EXCLUDED.expires_at \
         WHERE document_locks.holder = EXCLUDED.holder OR document_locks.expires_at < now() \
         RETURNING holder",
    )
    .bind(doc)
    .bind(uid)
    .bind(holder)
    .bind(WORKER_LEASE_SECS)
    .fetch_optional(&st.db)
    .await
    .map_err(db_err)?;
    Ok(row.is_some())
}

/// Back to the session's editor lease (it lapses if the app is gone).
async fn hand_back(st: &AppState, doc: &str, holder: &str) {
    let _ = sqlx::query(
        "UPDATE document_locks SET kind = 'editor', expires_at = now() + interval '120 seconds' \
         WHERE document_id = $1::uuid AND holder = $2",
    )
    .bind(doc)
    .bind(holder)
    .execute(&st.db)
    .await;
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StartBody {
    pub document_id: String,
    pub holder: String,
    pub request: GenerateBody,
}

/// POST /v1/guided/jobs — starts the Generation job (or joins the running one).
pub async fn start(State(st): State<AppState>, user: AuthedUser, headers: HeaderMap, Json(b): Json<StartBody>) -> Result<Json<Value>, ApiError> {
    uuid::Uuid::parse_str(&b.document_id).map_err(|_| ApiError::bad_request("invalid document id"))?;
    if b.holder.trim().is_empty() {
        return Err(ApiError::bad_request("A job needs the session's holder."));
    }
    let r = &b.request;
    if r.word_count == 0 || r.word_count > 2000 {
        return Err(ApiError::bad_request("Choose a word count up to 2,000."));
    }
    if r.outlines.is_empty() {
        return Err(ApiError::bad_request("Pick at least one outline first."));
    }
    let auth = headers
        .get(axum::http::header::AUTHORIZATION)
        .and_then(|v| v.to_str().ok())
        .ok_or_else(|| ApiError::unauthorized("Sign in again to continue."))?
        .to_string();
    let uid = crate::library::user_id(&st, &user).await?;
    if let Some(j) = running_for(&b.document_id) {
        if j.uid == user.uid {
            return Ok(Json(json!({ "jobId": j.id, "joined": true })));
        }
    }
    let owned = sqlx::query("SELECT 1 FROM documents WHERE id = $1::uuid AND user_id = $2::uuid")
        .bind(&b.document_id)
        .bind(&uid)
        .fetch_optional(&st.db)
        .await
        .map_err(db_err)?;
    if owned.is_none() {
        return Err(ApiError::not_found("Save the essay to your Library first."));
    }
    if !hold_as_worker(&st, &b.document_id, &uid, &b.holder).await? {
        crate::library::ensure_writable(&st, &b.document_id, Some(&b.holder)).await?;
        return Err(ApiError::bad_request("This essay is being edited somewhere else."));
    }
    let key = db::openrouter_key(&st.db).await?;
    let writer = db::model(&st.db, "primary_model", "anthropic/claude-sonnet-4-6").await;
    let reader = db::model(&st.db, "secondary_model", "google/gemini-3-flash-preview").await;

    let job = Arc::new(Job {
        id: uuid::Uuid::new_v4().to_string(),
        uid: user.uid.clone(),
        document_id: b.document_id.clone(),
        events: Mutex::new(Vec::new()),
        done: Mutex::new(None),
        notify: Notify::new(),
    });
    jobs().lock().unwrap().insert(job.id.clone(), job.clone());
    let words = r.word_count;
    let request = b.request;
    let holder = b.holder;
    let id = job.id.clone();
    let running = job.clone();
    tokio::spawn(async move {
        let job = running;
        let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel::<Value>();
        let writing = tokio::spawn(run_generation(st.clone(), key, writer, reader, request, tx));
        let mut beat = tokio::time::interval(Duration::from_secs(60));
        beat.tick().await;
        loop {
            tokio::select! {
                ev = rx.recv() => {
                    let Some(ev) = ev else { break };
                    if ev["type"] == "essay" {
                        let essay = ev["essay"].as_str().unwrap_or("").to_string();
                        let bib = ev["bibliography"].as_str().unwrap_or("").to_string();
                        let charge_key = format!("guided:job:{id}:generation");
                        let charged = crate::guided_sources::charge_with(&st, &auth, "word", credits_from_words(words), &charge_key).await;
                        match charged {
                            Ok(_) => {
                                let saved = save_essay(&st, &job.document_id, &uid, &essay, &bib, words).await.is_ok();
                                job.push(json!({ "type": "essay", "essay": essay, "bibliography": bib, "charged": true, "saved": saved, "chargeKey": charge_key }));
                            }
                            Err(e) => {
                                tracing::warn!("guided job {id}: charge failed: {}", e.message);
                                // Left to the app (if it's there) to charge and keep.
                                job.push(json!({ "type": "essay", "essay": essay, "bibliography": bib, "charged": false, "saved": false, "chargeKey": charge_key }));
                            }
                        }
                    } else {
                        job.push(ev);
                    }
                }
                _ = beat.tick() => {
                    let _ = hold_as_worker(&st, &job.document_id, &uid, &holder).await;
                }
            }
        }
        let _ = writing.await;
        hand_back(&st, &job.document_id, &holder).await;
        job.finish();
    });
    Ok(Json(json!({ "jobId": job.id, "joined": false })))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LatestQuery {
    pub document_id: String,
}

/// GET /v1/guided/jobs?documentId=… — the document's latest job.
pub async fn latest(user: AuthedUser, Query(q): Query<LatestQuery>) -> Json<Value> {
    let mut map = jobs().lock().unwrap();
    tidy(&mut map);
    let j = map
        .values()
        .filter(|j| j.document_id == q.document_id && j.uid == user.uid)
        .max_by_key(|j| !j.is_done())
        .cloned();
    Json(match j {
        Some(j) => json!({ "jobId": j.id, "done": j.is_done() }),
        None => json!({ "jobId": null }),
    })
}

#[derive(Deserialize)]
pub struct SinceQuery {
    pub since: Option<usize>,
}

/// GET /v1/guided/jobs/:id/events?since=n — every event from n, then live.
pub async fn events(user: AuthedUser, Path(id): Path<String>, Query(q): Query<SinceQuery>) -> Result<impl axum::response::IntoResponse, ApiError> {
    let job = jobs()
        .lock()
        .unwrap()
        .get(&id)
        .cloned()
        .filter(|j| j.uid == user.uid)
        .ok_or_else(|| ApiError::not_found("That writing job has ended. Try again."))?;
    let mut at = q.since.unwrap_or(0);
    let stream = async_stream::stream! {
        loop {
            let waiting = job.notify.notified();
            let fresh = job.from(at);
            at += fresh.len();
            for ev in fresh {
                yield Ok::<Event, Infallible>(Event::default().data(ev.to_string()));
            }
            if job.is_done() && job.from(at).is_empty() {
                break;
            }
            waiting.await;
        }
    };
    Ok(crate::guided_sources::sse(stream))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_raw_essay_lands_in_the_draft_and_for_every_tool() {
        let state = json!({
            "v": 1, "kind": "guided",
            "draft": { "step": "generation", "grade": { "x": 1 }, "document": { "style": "APA" } },
            "progress": { "tool": "guided", "step": "Step 5 of 9 · Generation", "sources": 2 }
        });
        let s = state_with_essay(state, "The temples rose.\n\nKings built them.", "UNESCO.", 1000);
        assert_eq!(s["draft"]["step"], "preview");
        assert_eq!(s["draft"]["essay"]["generatedEssay"], "The temples rose.\n\nKings built them.");
        assert_eq!(s["draft"]["essay"]["words"], 1000);
        assert!(s["draft"].get("grade").is_none());
        assert!(s["draft"].get("document").is_none());
        assert_eq!(s["body"], "The temples rose.\nKings built them.");
        assert_eq!(s["delta"][0]["insert"], "The temples rose.\nKings built them.\n");
        assert_eq!(s["progress"]["step"], "Step 6 of 9 · Preview");
        assert_eq!(s["progress"]["done"], json!(["Instructions", "Outlines", "Configuration", "Format", "Generation"]));
        assert_eq!(s["progress"]["sources"], 2, "the rest of progress stays");
        assert_eq!(credits_from_words(1000), 100);
        assert_eq!(credits_from_words(4), 1);
    }

    #[test]
    fn events_replay_from_where_the_reader_was() {
        let j = Job { id: "j".into(), uid: "u".into(), document_id: "d".into(), events: Mutex::new(Vec::new()), done: Mutex::new(None), notify: Notify::new() };
        j.push(json!({"type": "delta", "text": "A"}));
        j.push(json!({"type": "delta", "text": "B"}));
        assert_eq!(j.from(0).len(), 2);
        assert_eq!(j.from(1), vec![json!({"type": "delta", "text": "B"})]);
        assert!(j.from(5).is_empty());
        j.finish();
        assert!(j.is_done());
    }
}
