//! `octoslides_decks`, shared with octopilotai.app (migrations 007 and 008 in
//! OctopilotWeb own the table). Rows are written in exactly the web's shape.
//!
//! Lease: whoever runs a deck (`runner` 'web' or 'app') holds it until
//! `lease_until`, renewed while working and released at the end of the turn,
//! so the two never work on one deck at once.

use std::collections::HashMap;
use std::path::Path;
use std::sync::Arc;
use std::time::Instant;

use chrono::{DateTime, Utc};
use serde_json::Value;
use sqlx::types::Json;
use sqlx::{PgPool, Row};

use crate::cancel::Cancel;
use crate::runs::{Run, RunState, Status};

const RUNNER: &str = "app";
const LEASE_SECS: i32 = 90;
/// Saved decks are kept this long after their last change (as on the web).
const KEEP_DAYS: i32 = 30;

/// Images matter to the model only in the moment; the saved conversation keeps text.
fn savable(messages: &[Value]) -> Vec<Value> {
    messages
        .iter()
        .map(|m| {
            if m["role"] != "user" {
                return m.clone();
            }
            let Some(parts) = m["content"].as_array() else { return m.clone() };
            if !parts.iter().any(|p| p["type"] == "image_url") {
                return m.clone();
            }
            let text = parts.iter().filter(|p| p["type"] == "text").filter_map(|p| p["text"].as_str()).collect::<Vec<_>>().join(" ");
            serde_json::json!({ "role": "user", "content": format!("{text} [images not kept]") })
        })
        .collect()
}

pub async fn save(pool: &PgPool, run: &Run) -> Result<(), sqlx::Error> {
    let (row, created_at) = {
        let s = run.lock();
        let events: Vec<Value> = s.events.iter().rev().take(600).rev().cloned().collect();
        (
            (
                s.data_user_id.clone(),
                s.email.clone(),
                s.is_pro,
                s.prompt.clone(),
                s.status.as_str(),
                s.deck_version,
                s.rendered_version,
                s.validated_version,
                s.cost_usd,
                s.steps,
                s.watermark_opt_out,
                s.generated_images,
                Value::Array(s.credits.clone()),
                Value::Array(savable(&s.messages)),
                Value::Array(events),
            ),
            s.created_at,
        )
    };
    let updated: DateTime<Utc> = sqlx::query_scalar(
        "INSERT INTO octoslides_decks (run_id, owner_id, data_user_id, email, is_pro, prompt, status, deck_version, rendered_version,
            validated_version, cost_usd, steps, watermark_opt_out, generated_images, credits, messages, events, created_at, updated_at)
         VALUES ($1::uuid, $2, $3::uuid, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $16, $17, $18, now())
         ON CONFLICT (run_id) DO UPDATE SET status = $7, deck_version = $8, rendered_version = $9, validated_version = $10,
            cost_usd = $11, steps = $12, watermark_opt_out = $13, generated_images = $14, credits = $15, messages = $16,
            events = $17, updated_at = now()
         RETURNING updated_at",
    )
    .bind(&run.id)
    .bind(&run.owner_id)
    .bind(&row.0)
    .bind(&row.1)
    .bind(row.2)
    .bind(&row.3)
    .bind(row.4)
    .bind(row.5)
    .bind(row.6)
    .bind(row.7)
    .bind(row.8)
    .bind(row.9)
    .bind(row.10)
    .bind(row.11)
    .bind(Json(row.12))
    .bind(Json(row.13))
    .bind(Json(row.14))
    .bind(created_at)
    .fetch_one(pool)
    .await?;
    run.lock().saved_at = Some(updated);
    Ok(())
}

pub async fn updated_at(pool: &PgPool, id: &str) -> Option<DateTime<Utc>> {
    sqlx::query_scalar("SELECT updated_at FROM octoslides_decks WHERE run_id = $1::uuid")
        .bind(id)
        .fetch_optional(pool)
        .await
        .ok()
        .flatten()
}

pub async fn load(pool: &PgPool, id: &str, owner_id: &str, work_dir: &Path) -> Option<Arc<Run>> {
    let row = sqlx::query(
        "SELECT owner_id, data_user_id::text AS data_user_id, email, is_pro, prompt, status, deck_version, rendered_version,
                validated_version, cost_usd::float8 AS cost_usd, steps, watermark_opt_out, generated_images, credits, messages,
                events, created_at, updated_at
           FROM octoslides_decks WHERE run_id = $1::uuid AND owner_id = $2",
    )
    .bind(id)
    .bind(owner_id)
    .fetch_optional(pool)
    .await
    .ok()??;
    let dir = work_dir.join(id);
    if !tokio::fs::try_exists(&dir).await.unwrap_or(false) {
        return None;
    }
    let arr = |name: &str| -> Vec<Value> {
        row.try_get::<Json<Value>, _>(name).ok().and_then(|j| j.0.as_array().cloned()).unwrap_or_default()
    };
    let deck_exists = tokio::fs::try_exists(dir.join("out/deck.pptx")).await.unwrap_or(false);
    let state = RunState {
        data_user_id: row.try_get("data_user_id").ok().flatten(),
        email: row.get("email"),
        is_pro: row.get("is_pro"),
        watermark_opt_out: row.get("watermark_opt_out"),
        prompt: row.get("prompt"),
        status: if row.get::<String, _>("status") == "error" { Status::Error } else { Status::Idle },
        created_at: row.get("created_at"),
        events: arr("events"),
        pending_answer: None,
        messages: arr("messages"),
        deck_version: if deck_exists { row.get("deck_version") } else { 0 },
        validated_version: row.get("validated_version"),
        rendered_version: row.get("rendered_version"),
        last_build_hash: None,
        cost_usd: row.get("cost_usd"),
        steps: row.get("steps"),
        generated_images: row.get("generated_images"),
        search_results: HashMap::new(),
        credits: arr("credits"),
        active: false,
        step_cancel: None,
        stop: Arc::new(Cancel::default()),
        inbox: vec![],
        stop_requested: false,
        writing_chars: 0,
        last_activity: Instant::now(),
        saved_at: Some(row.get("updated_at")),
    };
    Some(Run::new(id.to_string(), row.get("owner_id"), dir, state))
}

/// Takes the deck's lease for this service. False when the web app holds it.
pub async fn acquire_lease(pool: &PgPool, id: &str) -> Result<bool, sqlx::Error> {
    let got = sqlx::query(
        "UPDATE octoslides_decks SET runner = $2, lease_until = now() + make_interval(secs => $3)
          WHERE run_id = $1::uuid AND (lease_until IS NULL OR lease_until < now() OR runner = $2) RETURNING run_id",
    )
    .bind(id)
    .bind(RUNNER)
    .bind(LEASE_SECS)
    .fetch_optional(pool)
    .await?;
    Ok(got.is_some())
}

pub async fn renew_lease(pool: &PgPool, id: &str) {
    let _ = sqlx::query("UPDATE octoslides_decks SET lease_until = now() + make_interval(secs => $3) WHERE run_id = $1::uuid AND runner = $2")
        .bind(id)
        .bind(RUNNER)
        .bind(LEASE_SECS)
        .execute(pool)
        .await;
}

pub async fn release_lease(pool: &PgPool, id: &str) {
    let _ = sqlx::query("UPDATE octoslides_decks SET lease_until = NULL WHERE run_id = $1::uuid AND runner = $2")
        .bind(id)
        .bind(RUNNER)
        .execute(pool)
        .await;
}

pub async fn delete(pool: &PgPool, id: &str, owner_id: &str) {
    let _ = sqlx::query("DELETE FROM octoslides_decks WHERE run_id = $1::uuid AND owner_id = $2").bind(id).bind(owner_id).execute(pool).await;
}

/// A saved deck, as the list shows it.
pub struct DeckRow {
    pub id: String,
    pub prompt: String,
    pub status: String,
    pub created_at: DateTime<Utc>,
    pub updated_at: DateTime<Utc>,
    /// slides_rendered / ask_user / answered / outline events, in order.
    pub events: Vec<Value>,
    /// Someone holds the lease right now ('web' or 'app').
    pub busy_on: Option<String>,
}

pub async fn list(pool: &PgPool, owner_id: &str) -> Vec<DeckRow> {
    let rows = sqlx::query(
        "SELECT run_id::text AS id, prompt, status, created_at, updated_at,
                (SELECT COALESCE(jsonb_agg(e), '[]'::jsonb) FROM jsonb_array_elements(events) e
                  WHERE e->>'type' IN ('slides_rendered', 'ask_user', 'answered', 'outline')) AS events,
                CASE WHEN lease_until > now() THEN runner END AS busy_on
           FROM octoslides_decks WHERE owner_id = $1 ORDER BY updated_at DESC LIMIT 30",
    )
    .bind(owner_id)
    .fetch_all(pool)
    .await
    .unwrap_or_default();
    rows.into_iter()
        .map(|r| DeckRow {
            id: r.get("id"),
            prompt: r.get("prompt"),
            status: r.get("status"),
            created_at: r.get("created_at"),
            updated_at: r.get("updated_at"),
            events: r.try_get::<Json<Value>, _>("events").ok().and_then(|j| j.0.as_array().cloned()).unwrap_or_default(),
            busy_on: r.try_get("busy_on").ok().flatten(),
        })
        .collect()
}

/// Expired decks: their rows go (folders are removed by the caller).
pub async fn expire(pool: &PgPool) -> Vec<String> {
    sqlx::query_scalar("DELETE FROM octoslides_decks WHERE updated_at < now() - make_interval(days => $1) RETURNING run_id::text")
        .bind(KEEP_DAYS)
        .fetch_all(pool)
        .await
        .unwrap_or_default()
}
