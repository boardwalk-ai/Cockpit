//! Decks being designed ("runs"), their events and conversation.
//!
//! A run lives in memory while it is in use and in `octoslides_decks` between
//! turns, in the same shape the web app saves, so a deck can move between the
//! app and octopilotai.app. Messages and events are the web's JSON, untouched.

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use chrono::{DateTime, Utc};
use serde_json::{json, Value};
use tokio::sync::{broadcast, oneshot};

use crate::cancel::Cancel;
use crate::db;

/// Idle runs leave memory after this; they reload from the DB when opened.
const MEMORY_TTL: Duration = Duration::from_secs(6 * 60 * 60);
const MAX_ACTIVE_PER_USER: usize = 2;
const MAX_EVENTS: usize = 3000;
/// Long file writes are cheaper to let finish and then patch than to redo.
const LET_FINISH_CHARS: usize = 1500;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Status {
    Running,
    WaitingForUser,
    Idle,
    Error,
}

impl Status {
    pub fn as_str(self) -> &'static str {
        match self {
            Status::Running => "running",
            Status::WaitingForUser => "waiting_for_user",
            Status::Idle => "idle",
            Status::Error => "error",
        }
    }
}

/// Everything about a run that changes while it works.
pub struct RunState {
    pub data_user_id: Option<String>,
    pub email: String,
    pub is_pro: bool,
    pub watermark_opt_out: bool,
    pub prompt: String,
    pub status: Status,
    pub created_at: DateTime<Utc>,
    pub events: Vec<Value>,
    pub pending_answer: Option<oneshot::Sender<String>>,
    /// OpenAI-style chat messages, the same JSON the web keeps.
    pub messages: Vec<Value>,
    pub deck_version: i32,
    pub validated_version: i32,
    pub rendered_version: i32,
    pub last_build_hash: Option<String>,
    pub cost_usd: f64,
    pub steps: i32,
    pub generated_images: i32,
    /// Openverse results by id: (url, credit).
    pub search_results: HashMap<String, (String, String)>,
    pub credits: Vec<Value>,
    pub active: bool,
    /// Cancels the current model call (a steer or Stop).
    pub step_cancel: Option<Arc<Cancel>>,
    /// Cancelled only by Stop: kills sandbox jobs too.
    pub stop: Arc<Cancel>,
    pub inbox: Vec<String>,
    pub stop_requested: bool,
    pub writing_chars: usize,
    pub last_activity: Instant,
    /// `updated_at` of the DB row this copy matches (to notice the web moved on).
    pub saved_at: Option<DateTime<Utc>>,
}

pub struct Run {
    pub id: String,
    pub owner_id: String,
    pub dir: PathBuf,
    pub state: Mutex<RunState>,
    events: broadcast::Sender<Value>,
}

impl Run {
    pub fn new(id: String, owner_id: String, dir: PathBuf, state: RunState) -> Arc<Self> {
        let (events, _) = broadcast::channel(1024);
        Arc::new(Self { id, owner_id, dir, state: Mutex::new(state), events })
    }

    pub fn lock(&self) -> std::sync::MutexGuard<'_, RunState> {
        self.state.lock().unwrap_or_else(|e| e.into_inner())
    }

    /// Records and broadcasts an event. Progress events replace their previous
    /// value in the log, so a reconnect gets the latest, not every update.
    pub fn emit(&self, event: Value) {
        {
            let mut s = self.lock();
            let kind = event["type"].as_str().unwrap_or_default();
            let replace = matches!(kind, "thinking_progress" | "code_progress" | "tool_progress");
            let existing = if replace {
                s.events.iter().rposition(|e| e["type"] == event["type"] && e["id"] == event["id"])
            } else {
                None
            };
            match existing {
                Some(i) => s.events[i] = event.clone(),
                None => s.events.push(event.clone()),
            }
            if s.events.len() > MAX_EVENTS {
                let extra = s.events.len() - MAX_EVENTS;
                s.events.drain(0..extra);
            }
            s.last_activity = Instant::now();
        }
        let _ = self.events.send(event);
    }

    /// The events so far and a receiver for the ones after, with nothing lost
    /// between the two.
    pub fn subscribe(&self) -> (Vec<Value>, broadcast::Receiver<Value>) {
        let s = self.lock();
        (s.events.clone(), self.events.subscribe())
    }

    pub fn is_active(&self) -> bool {
        self.lock().active
    }

    /// Waits for the user's answer to an `ask_user` question.
    pub fn wait_for_answer(&self) -> oneshot::Receiver<String> {
        let (tx, rx) = oneshot::channel();
        self.lock().pending_answer = Some(tx);
        rx
    }

    /// Answers the open question. False when nothing is waiting.
    pub fn answer(&self, text: String) -> bool {
        let tx = self.lock().pending_answer.take();
        match tx {
            Some(tx) => tx.send(text).is_ok(),
            None => false,
        }
    }

    /// The user added something while the designer works: queued for the next
    /// step; the model call in flight is cut short unless it is writing a long file.
    pub fn steer(&self, text: &str) -> bool {
        let (answer, interrupt) = {
            let mut s = self.lock();
            s.inbox.push(text.to_string());
            s.last_activity = Instant::now();
            match s.pending_answer.take() {
                Some(tx) => (Some((tx, std::mem::take(&mut s.inbox).join("\n\n"))), false),
                None => {
                    let interrupt = s.writing_chars < LET_FINISH_CHARS;
                    if interrupt {
                        if let Some(c) = &s.step_cancel {
                            c.cancel();
                        }
                    }
                    (None, interrupt)
                }
            }
        };
        match answer {
            Some((tx, joined)) => {
                let _ = tx.send(joined);
                self.emit(json!({ "type": "steer", "text": text, "applied": true }));
            }
            None => self.emit(json!({ "type": "steer", "text": text, "applied": false })),
        }
        interrupt
    }

    /// Stops the turn: the model call, any sandbox job, an open question.
    pub fn stop(&self) {
        let mut s = self.lock();
        s.stop_requested = true;
        s.inbox.clear();
        if let Some(c) = &s.step_cancel {
            c.cancel();
        }
        s.stop.cancel();
        if let Some(tx) = s.pending_answer.take() {
            let _ = tx.send(String::new());
        }
    }

    /// The slide numbers of the latest render.
    pub fn rendered_slides(s: &RunState) -> Vec<i64> {
        s.events
            .iter()
            .rev()
            .find(|e| e["type"] == "slides_rendered")
            .and_then(|e| e["slides"].as_array())
            .map(|a| a.iter().filter_map(Value::as_i64).collect())
            .unwrap_or_default()
    }
}

/// Who started a run, from the shared users table.
#[derive(Clone)]
pub struct Account {
    pub owner_id: String,
    pub data_user_id: Option<String>,
    pub email: String,
    pub is_pro: bool,
}

/// All runs this process holds.
#[derive(Clone)]
pub struct Runs {
    map: Arc<Mutex<HashMap<String, Arc<Run>>>>,
    pub db: Option<sqlx::PgPool>,
    pub work_dir: PathBuf,
}

#[derive(Debug)]
pub enum RunError {
    TooMany,
    Busy(&'static str),
    Io(String),
}

impl std::fmt::Display for RunError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            RunError::TooMany => write!(f, "You already have two decks in progress. Wait for one to finish."),
            RunError::Busy(m) => write!(f, "{m}"),
            RunError::Io(m) => write!(f, "{m}"),
        }
    }
}

impl Runs {
    pub fn new(db: Option<sqlx::PgPool>, work_dir: PathBuf) -> Self {
        Self { map: Arc::default(), db, work_dir }
    }

    fn map(&self) -> std::sync::MutexGuard<'_, HashMap<String, Arc<Run>>> {
        self.map.lock().unwrap_or_else(|e| e.into_inner())
    }

    fn gc(&self) {
        self.map().retain(|_, r| {
            let s = r.lock();
            s.active || r.events.receiver_count() > 0 || s.last_activity.elapsed() < MEMORY_TTL
        });
    }

    fn fresh_state(account: &Account, prompt: String) -> RunState {
        RunState {
            data_user_id: account.data_user_id.clone(),
            email: account.email.clone(),
            is_pro: account.is_pro,
            watermark_opt_out: false,
            prompt,
            status: Status::Running,
            created_at: Utc::now(),
            events: vec![],
            pending_answer: None,
            messages: vec![],
            deck_version: 0,
            validated_version: -1,
            rendered_version: -1,
            last_build_hash: None,
            cost_usd: 0.0,
            steps: 0,
            generated_images: 0,
            search_results: HashMap::new(),
            credits: vec![],
            active: true,
            step_cancel: None,
            stop: Arc::new(Cancel::default()),
            inbox: vec![],
            stop_requested: false,
            writing_chars: 0,
            last_activity: Instant::now(),
            saved_at: None,
        }
    }

    /// A new deck, already holding its lease (saved at once, so the web sees it).
    pub async fn create(&self, account: &Account, prompt: String) -> Result<Arc<Run>, RunError> {
        self.gc();
        let active = self.map().values().filter(|r| r.owner_id == account.owner_id && r.is_active()).count();
        if active >= MAX_ACTIVE_PER_USER {
            return Err(RunError::TooMany);
        }
        let id = uuid::Uuid::new_v4().to_string();
        let dir = crate::workspace::create(&self.work_dir, &id).await.map_err(|e| RunError::Io(e.to_string()))?;
        let run = Run::new(id.clone(), account.owner_id.clone(), dir, Self::fresh_state(account, prompt));
        if let Some(pool) = &self.db {
            db::save(pool, &run).await.map_err(|e| RunError::Io(e.to_string()))?;
            db::acquire_lease(pool, &id).await.map_err(|e| RunError::Io(e.to_string()))?;
        }
        self.map().insert(id, run.clone());
        Ok(run)
    }

    /// The run, only to its owner: from memory, or from the DB when it left
    /// memory or the web app changed it since.
    pub async fn get(&self, id: &str, owner_id: &str) -> Option<Arc<Run>> {
        self.gc();
        if uuid::Uuid::parse_str(id).is_err() {
            return None;
        }
        let cached = self.map().get(id).cloned();
        if let Some(run) = &cached {
            if run.owner_id != owner_id {
                return None;
            }
            let (active, saved_at) = {
                let s = run.lock();
                (s.active, s.saved_at)
            };
            let Some(pool) = &self.db else { return cached };
            if active {
                return cached;
            }
            // the web app may have worked on it since we loaded it
            match db::updated_at(pool, id).await {
                Some(t) if saved_at.is_some_and(|s| t > s) => {}
                _ => return cached,
            }
        }
        let pool = self.db.as_ref()?;
        let run = db::load(pool, id, owner_id, &self.work_dir).await?;
        let mut map = self.map();
        // a concurrent request may have loaded it meanwhile
        if let Some(existing) = map.get(id) {
            if existing.is_active() {
                return Some(existing.clone());
            }
        }
        map.insert(id.to_string(), run.clone());
        Some(run)
    }

    /// Marks an idle run busy (a follow-up). Fails when it is busy here or the
    /// web app holds it.
    pub async fn claim(&self, run: &Arc<Run>) -> Result<(), RunError> {
        {
            let mut s = run.lock();
            if s.active {
                return Err(RunError::Busy("The designer is still working. Wait for it to finish."));
            }
            s.active = true;
        }
        if let Some(pool) = &self.db {
            match db::acquire_lease(pool, &run.id).await {
                Ok(true) => {}
                Ok(false) => {
                    run.lock().active = false;
                    return Err(RunError::Busy("This deck is being designed on octopilotai.app right now. Try again when it finishes."));
                }
                Err(e) => {
                    run.lock().active = false;
                    return Err(RunError::Io(e.to_string()));
                }
            }
        }
        let mut s = run.lock();
        s.status = Status::Running;
        s.stop_requested = false;
        s.stop = Arc::new(Cancel::default());
        s.inbox.clear();
        s.last_activity = Instant::now();
        Ok(())
    }

    /// Ends the turn: saves the deck and lets go of the lease.
    pub async fn finish(&self, run: &Arc<Run>, status: Status) {
        {
            let mut s = run.lock();
            s.status = status;
            s.active = false;
            s.pending_answer = None;
            s.step_cancel = None;
            s.writing_chars = 0;
            s.last_activity = Instant::now();
        }
        if let Some(pool) = &self.db {
            if let Err(e) = db::save(pool, run).await {
                tracing::warn!(run = %run.id, "could not save: {e}");
            }
            db::release_lease(pool, &run.id).await;
        }
    }

    /// Keeps the lease while the run works (a crash lets it lapse).
    pub fn keep_lease(&self, run: &Arc<Run>) {
        let Some(pool) = self.db.clone() else { return };
        let run = run.clone();
        tokio::spawn(async move {
            loop {
                tokio::time::sleep(Duration::from_secs(30)).await;
                if !run.is_active() {
                    return;
                }
                db::renew_lease(&pool, &run.id).await;
            }
        });
    }

    pub async fn delete(&self, id: &str, owner_id: &str) -> bool {
        let Some(run) = self.get(id, owner_id).await else { return false };
        if run.is_active() {
            run.stop();
        }
        self.map().remove(id);
        if let Some(pool) = &self.db {
            db::delete(pool, id, owner_id).await;
        }
        crate::workspace::remove(&self.work_dir, &run.dir).await;
        true
    }

    /// Live summaries of this owner's runs in memory.
    pub fn live(&self, owner_id: &str) -> Vec<Arc<Run>> {
        self.map().values().filter(|r| r.owner_id == owner_id).cloned().collect()
    }
}
