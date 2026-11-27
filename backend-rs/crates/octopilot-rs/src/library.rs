//! The Essay Library: every essay the user has, from Essays (GhostWriter),
//! Guided Generation and Doc Oct, on one shelf (`documents`), and the lease
//! lock that keeps an essay edited in one place at a time (`document_locks`).
//!
//! A lock is a lease: the holder (an app session, or a server worker) renews
//! it with heartbeats; when it lapses anyone may take the essay. Another
//! session of the same user may take over an editor's lock (that session
//! turns read only); a worker's lock (AI still writing) can't be taken.
//! Saves and deletes are refused while someone else holds the lock.
//!
//! - `GET    /v1/library?holder=…`          the shelf, each essay with its lock
//! - `POST   /v1/essays/:id/lock`           take or renew (`takeOver` to take it)
//! - `DELETE /v1/essays/:id/lock?holder=…`  let go

use axum::extract::{Path, Query, State};
use axum::http::StatusCode;
use axum::response::{IntoResponse, Response};
use axum::Json;
use serde::{Deserialize, Serialize};
use serde_json::json;
use sqlx::Row;

use crate::auth::AuthedUser;
use crate::db::{self, db_err};
use crate::error::ApiError;
use crate::AppState;

/// An editor's lease; the app renews it every 30s.
pub const EDITOR_LEASE_SECS: f64 = 120.0;

pub const MODES: [&str; 3] = ["essays", "guided", "dococt"];
pub const STATUSES: [&str; 2] = ["in_progress", "finished"];

#[derive(Serialize, Clone, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct LockInfo {
    pub mode: String,
    pub device: String,
    pub kind: String,
    pub expires_at: String,
    /// Held by the asking session itself.
    pub mine: bool,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct LibraryItem {
    pub id: String,
    pub title: String,
    pub mode: String,
    pub status: String,
    pub step: String,
    pub citation_style: String,
    pub word_count: i32,
    pub updated_at: String,
    pub snippet: String,
    pub lock: Option<LockInfo>,
}

pub async fn user_id(st: &AppState, user: &AuthedUser) -> Result<String, ApiError> {
    db::user_by_firebase_uid(&st.db, &user.uid)
        .await?
        .map(|u| u.id)
        .ok_or_else(|| ApiError::not_found("no account for this user"))
}

/// What another device is told while the essay is held.
pub fn locked_message(mode: &str, device: &str, kind: &str) -> String {
    let tool = match mode {
        "essays" => "Essays",
        "guided" => "Guided Generation",
        "dococt" => "Doc Oct",
        other => other,
    };
    if kind == "worker" {
        return format!("{tool} is still writing this essay. You can edit it when it's done.");
    }
    if device.trim().is_empty() {
        format!("This essay is being edited in {tool} on another device.")
    } else {
        format!("This essay is being edited in {tool} on {}.", device.trim())
    }
}

/// The live lock on [doc], if any.
pub async fn current_lock(st: &AppState, doc: &str, holder: Option<&str>) -> Result<Option<(String, LockInfo)>, ApiError> {
    let row = sqlx::query(
        "SELECT holder, mode, device, kind, expires_at::text AS expires_at \
         FROM document_locks WHERE document_id = $1::uuid AND expires_at > now()",
    )
    .bind(doc)
    .fetch_optional(&st.db)
    .await
    .map_err(db_err)?;
    Ok(row.map(|r| {
        let h: String = r.get("holder");
        let info = LockInfo {
            mine: holder == Some(h.as_str()),
            mode: r.get("mode"),
            device: r.get("device"),
            kind: r.get("kind"),
            expires_at: r.get("expires_at"),
        };
        (h, info)
    }))
}

/// Refuses a write to [doc] while someone other than [holder] holds it.
pub async fn ensure_writable(st: &AppState, doc: &str, holder: Option<&str>) -> Result<(), ApiError> {
    match current_lock(st, doc, holder).await? {
        Some((_, lock)) if !lock.mine => Err(ApiError::new(StatusCode::LOCKED, locked_message(&lock.mode, &lock.device, &lock.kind))),
        _ => Ok(()),
    }
}

#[derive(Deserialize)]
pub struct HolderQuery {
    pub holder: Option<String>,
}

/// GET /v1/library — the shelf, newest first.
pub async fn list(State(st): State<AppState>, user: AuthedUser, Query(q): Query<HolderQuery>) -> Result<Json<serde_json::Value>, ApiError> {
    let uid = user_id(&st, &user).await?;
    let rows = sqlx::query(
        "SELECT d.id::text AS id, d.title, d.mode, d.status, d.step, d.format_style, \
                d.word_count, d.updated_at::text AS updated_at, d.preview, \
                l.holder, l.mode AS lock_mode, l.device, l.kind, l.expires_at::text AS expires_at \
         FROM documents d \
         LEFT JOIN document_locks l ON l.document_id = d.id AND l.expires_at > now() \
         WHERE d.user_id = $1::uuid ORDER BY d.updated_at DESC LIMIT 200",
    )
    .bind(&uid)
    .fetch_all(&st.db)
    .await
    .map_err(db_err)?;
    let items: Vec<LibraryItem> = rows
        .into_iter()
        .map(|r| {
            let holder: Option<String> = r.get("holder");
            LibraryItem {
                id: r.get("id"),
                title: r.get("title"),
                mode: r.get("mode"),
                status: r.get("status"),
                step: r.get("step"),
                citation_style: r.get("format_style"),
                word_count: r.get("word_count"),
                updated_at: r.get("updated_at"),
                snippet: r.get("preview"),
                lock: holder.map(|h| LockInfo {
                    mine: q.holder.as_deref() == Some(h.as_str()),
                    mode: r.get("lock_mode"),
                    device: r.get("device"),
                    kind: r.get("kind"),
                    expires_at: r.get("expires_at"),
                }),
            }
        })
        .collect();
    Ok(Json(json!({ "essays": items })))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LockBody {
    pub holder: String,
    pub mode: String,
    #[serde(default)]
    pub device: String,
    #[serde(default)]
    pub take_over: bool,
}

/// POST /v1/essays/:id/lock — take, renew, or take over the lease. A refusal
/// is 423 with the lock that holds it.
pub async fn lock(State(st): State<AppState>, user: AuthedUser, Path(id): Path<String>, Json(b): Json<LockBody>) -> Result<Response, ApiError> {
    uuid::Uuid::parse_str(&id).map_err(|_| ApiError::bad_request("invalid document id"))?;
    let holder = b.holder.trim();
    if holder.is_empty() || holder.len() > 120 || !MODES.contains(&b.mode.as_str()) {
        return Err(ApiError::bad_request("A lock needs a holder and a mode."));
    }
    let uid = user_id(&st, &user).await?;
    let owned = sqlx::query("SELECT 1 FROM documents WHERE id = $1::uuid AND user_id = $2::uuid")
        .bind(&id)
        .bind(&uid)
        .fetch_optional(&st.db)
        .await
        .map_err(db_err)?;
    if owned.is_none() {
        return Err(ApiError::not_found("document not found"));
    }
    let device: String = b.device.trim().chars().take(60).collect();
    let row = sqlx::query(
        "INSERT INTO document_locks (document_id, user_id, holder, mode, device, kind, expires_at) \
         VALUES ($1::uuid, $2::uuid, $3, $4, $5, 'editor', now() + make_interval(secs => $6)) \
         ON CONFLICT (document_id) DO UPDATE SET holder = EXCLUDED.holder, mode = EXCLUDED.mode, \
                device = EXCLUDED.device, \
                kind = CASE WHEN document_locks.kind = 'worker' AND document_locks.holder = EXCLUDED.holder \
                            AND document_locks.expires_at > now() THEN 'worker' ELSE EXCLUDED.kind END, \
                expires_at = GREATEST(EXCLUDED.expires_at, CASE WHEN document_locks.holder = EXCLUDED.holder \
                            THEN document_locks.expires_at ELSE EXCLUDED.expires_at END), \
                acquired_at = CASE WHEN document_locks.holder = EXCLUDED.holder \
                                   THEN document_locks.acquired_at ELSE now() END \
         WHERE document_locks.holder = EXCLUDED.holder \
            OR document_locks.expires_at < now() \
            OR ($7 AND document_locks.kind <> 'worker') \
         RETURNING mode, device, kind, expires_at::text AS expires_at",
    )
    .bind(&id)
    .bind(&uid)
    .bind(holder)
    .bind(&b.mode)
    .bind(&device)
    .bind(EDITOR_LEASE_SECS)
    .bind(b.take_over)
    .fetch_optional(&st.db)
    .await
    .map_err(db_err)?;
    match row {
        Some(r) => Ok(Json(json!({
            "lock": LockInfo { mine: true, mode: r.get("mode"), device: r.get("device"), kind: r.get("kind"), expires_at: r.get("expires_at") }
        }))
        .into_response()),
        None => {
            let held = current_lock(&st, &id, Some(holder)).await?.map(|(_, l)| l);
            let message = held
                .as_ref()
                .map(|l| locked_message(&l.mode, &l.device, &l.kind))
                .unwrap_or_else(|| "This essay is being edited somewhere else.".into());
            Ok((StatusCode::LOCKED, Json(json!({ "error": message, "lock": held }))).into_response())
        }
    }
}

/// DELETE /v1/essays/:id/lock — let go (only the holder can).
pub async fn unlock(State(st): State<AppState>, user: AuthedUser, Path(id): Path<String>, Query(q): Query<HolderQuery>) -> Result<Json<serde_json::Value>, ApiError> {
    uuid::Uuid::parse_str(&id).map_err(|_| ApiError::bad_request("invalid document id"))?;
    let uid = user_id(&st, &user).await?;
    let holder = q.holder.unwrap_or_default();
    // A worker (this session's own Generation job) keeps it until it ends.
    let res = sqlx::query("DELETE FROM document_locks WHERE document_id = $1::uuid AND user_id = $2::uuid AND holder = $3 AND kind <> 'worker'")
        .bind(&id)
        .bind(&uid)
        .bind(&holder)
        .execute(&st.db)
        .await
        .map_err(db_err)?;
    Ok(Json(json!({ "released": res.rows_affected() > 0 })))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn other_devices_are_told_who_holds_it() {
        assert_eq!(locked_message("essays", "MacBook", "editor"), "This essay is being edited in Essays on MacBook.");
        assert_eq!(locked_message("guided", " ", "editor"), "This essay is being edited in Guided Generation on another device.");
        assert_eq!(locked_message("guided", "", "worker"), "Guided Generation is still writing this essay. You can edit it when it's done.");
    }
}
