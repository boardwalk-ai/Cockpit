//! Saved documents — the `documents` table (the canonical saved-project store,
//! shared with the web app), scoped to the authed user (Firebase UID →
//! `users.id`). `state` (JSONB) holds the full serialized editor document.

use axum::extract::{Path, State};
use axum::Json;
use serde::{Deserialize, Serialize};
use sqlx::Row;

use crate::auth::AuthedUser;
use crate::db::{self, db_err};
use crate::error::ApiError;
use crate::AppState;

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Essay {
    pub id: String,
    pub title: String,
    pub content: String,
    pub word_count: i32,
    pub citation_style: Option<String>,
    pub updated_at: Option<String>,
    /// Which tool wrote it, how far along it is (the Essay Library).
    pub mode: String,
    pub status: String,
    pub step: String,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct EssaySummary {
    pub id: String,
    pub title: String,
    pub word_count: i32,
    pub citation_style: Option<String>,
    pub updated_at: Option<String>,
    pub snippet: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SaveBody {
    pub id: Option<String>,
    pub title: String,
    pub content: String,
    #[serde(default)]
    pub word_count: i32,
    pub citation_style: Option<String>,
    /// essays | guided | dococt; kept as it is when left out.
    pub mode: Option<String>,
    /// in_progress | finished; kept as it is when left out.
    pub status: Option<String>,
    pub step: Option<String>,
    /// The saving session's lock holder: a save is refused while another
    /// session or worker holds the essay.
    pub holder: Option<String>,
}

/// Resolves the authed user's `users.id`, or 404 if they have no row yet.
async fn user_id(st: &AppState, user: &AuthedUser) -> Result<String, ApiError> {
    db::user_by_firebase_uid(&st.db, &user.uid)
        .await?
        .map(|u| u.id)
        .ok_or_else(|| ApiError::not_found("no account for this user"))
}

/// GET /v1/essays — the user's saved documents (newest first).
pub async fn list(
    State(st): State<AppState>,
    user: AuthedUser,
) -> Result<Json<Vec<EssaySummary>>, ApiError> {
    let uid = user_id(&st, &user).await?;
    let rows = sqlx::query(
        "SELECT id::text AS id, title, COALESCE(word_count,0) AS word_count, \
                format_style AS citation_style, updated_at::text AS updated_at, \
                COALESCE(preview,'') AS snippet \
         FROM documents WHERE user_id = $1::uuid ORDER BY updated_at DESC NULLS LAST \
         LIMIT 100",
    )
    .bind(&uid)
    .fetch_all(&st.db)
    .await
    .map_err(db_err)?;

    let out = rows
        .into_iter()
        .map(|r| EssaySummary {
            id: r.get("id"),
            title: r.get("title"),
            word_count: r.get("word_count"),
            citation_style: r.get("citation_style"),
            updated_at: r.get("updated_at"),
            snippet: r.get::<String, _>("snippet"),
        })
        .collect();
    Ok(Json(out))
}

/// GET /v1/essays/:id — one document (must belong to the user).
pub async fn get_one(
    State(st): State<AppState>,
    user: AuthedUser,
    Path(id): Path<String>,
) -> Result<Json<Essay>, ApiError> {
    let uid = user_id(&st, &user).await?;
    let row = sqlx::query(
        "SELECT id::text AS id, title, COALESCE(state::text,'') AS content, \
                COALESCE(word_count,0) AS word_count, format_style AS citation_style, \
                updated_at::text AS updated_at, mode, status, step \
         FROM documents WHERE id = $1::uuid AND user_id = $2::uuid",
    )
    .bind(&id)
    .bind(&uid)
    .fetch_optional(&st.db)
    .await
    .map_err(db_err)?
    .ok_or_else(|| ApiError::not_found("document not found"))?;

    Ok(Json(Essay {
        id: row.get("id"),
        title: row.get("title"),
        content: row.get("content"),
        word_count: row.get("word_count"),
        citation_style: row.get("citation_style"),
        updated_at: row.get("updated_at"),
        mode: row.get("mode"),
        status: row.get("status"),
        step: row.get("step"),
    }))
}

/// POST /v1/essays — create or update (when `id` is supplied) a document.
pub async fn save(
    State(st): State<AppState>,
    user: AuthedUser,
    Json(body): Json<SaveBody>,
) -> Result<Json<Essay>, ApiError> {
    let uid = user_id(&st, &user).await?;
    if body.mode.as_deref().is_some_and(|m| !crate::library::MODES.contains(&m)) {
        return Err(ApiError::bad_request("unknown essay mode"));
    }
    if body.status.as_deref().is_some_and(|m| !crate::library::STATUSES.contains(&m)) {
        return Err(ApiError::bad_request("unknown essay status"));
    }
    let step: Option<String> = body.step.as_ref().map(|s| s.trim().chars().take(80).collect());
    let title = if body.title.trim().is_empty() {
        "Untitled document".to_string()
    } else {
        body.title.trim().to_string()
    };

    let row = match body.id {
        // Upsert by id: the client picks a new document's UUID itself, so a
        // retried/duplicated first save lands on the same row instead of
        // creating a second document (idempotent create). A row owned by
        // someone else is never touched — the conflict update is user-scoped.
        Some(id) => {
            uuid::Uuid::parse_str(&id)
                .map_err(|_| ApiError::bad_request("invalid document id"))?;
            crate::library::ensure_writable(&st, &id, body.holder.as_deref()).await?;
            sqlx::query(
                "INSERT INTO documents (id, user_id, title, format_style, word_count, \
                        preview, state, created_at, updated_at, mode, status, step) \
                 VALUES ($5::uuid, $6::uuid, $1, COALESCE($2,'none'), $3, \
                        left(COALESCE($4::jsonb->>'body',''),200), $4::jsonb, now(), now(), \
                        COALESCE($7,'dococt'), COALESCE($8,'finished'), COALESCE($9,'')) \
                 ON CONFLICT (id) DO UPDATE SET title=EXCLUDED.title, \
                        format_style=EXCLUDED.format_style, word_count=EXCLUDED.word_count, \
                        preview=EXCLUDED.preview, state=EXCLUDED.state, updated_at=now(), \
                        mode=COALESCE($7, documents.mode), status=COALESCE($8, documents.status), \
                        step=COALESCE($9, documents.step) \
                 WHERE documents.user_id = EXCLUDED.user_id \
                 RETURNING id::text AS id, title, COALESCE(state::text,'') AS content, \
                        COALESCE(word_count,0) AS word_count, format_style AS citation_style, \
                        updated_at::text AS updated_at, mode, status, step",
            )
            .bind(&title)
            .bind(&body.citation_style)
            .bind(body.word_count)
            .bind(&body.content)
            .bind(&id)
            .bind(&uid)
            .bind(&body.mode)
            .bind(&body.status)
            .bind(&step)
            .fetch_optional(&st.db)
            .await
            .map_err(db_err)?
            .ok_or_else(|| ApiError::not_found("document not found"))?
        }
        None => sqlx::query(
            "INSERT INTO documents (id, user_id, title, format_style, word_count, \
                    preview, state, created_at, updated_at, mode, status, step) \
             VALUES (gen_random_uuid(), $1::uuid, $2, COALESCE($3,'none'), $4, \
                    left(COALESCE($5::jsonb->>'body',''),200), $5::jsonb, now(), now(), \
                    COALESCE($6,'dococt'), COALESCE($7,'finished'), COALESCE($8,'')) \
             RETURNING id::text AS id, title, COALESCE(state::text,'') AS content, \
                    COALESCE(word_count,0) AS word_count, format_style AS citation_style, \
                    updated_at::text AS updated_at, mode, status, step",
        )
        .bind(&uid)
        .bind(&title)
        .bind(&body.citation_style)
        .bind(body.word_count)
        .bind(&body.content)
        .bind(&body.mode)
        .bind(&body.status)
        .bind(&step)
        .fetch_one(&st.db)
        .await
        .map_err(db_err)?,
    };

    Ok(Json(Essay {
        id: row.get("id"),
        title: row.get("title"),
        content: row.get("content"),
        word_count: row.get("word_count"),
        citation_style: row.get("citation_style"),
        updated_at: row.get("updated_at"),
        mode: row.get("mode"),
        status: row.get("status"),
        step: row.get("step"),
    }))
}

/// DELETE /v1/essays/:id
pub async fn remove(
    State(st): State<AppState>,
    user: AuthedUser,
    Path(id): Path<String>,
    axum::extract::Query(q): axum::extract::Query<crate::library::HolderQuery>,
) -> Result<Json<serde_json::Value>, ApiError> {
    let uid = user_id(&st, &user).await?;
    uuid::Uuid::parse_str(&id).map_err(|_| ApiError::bad_request("invalid document id"))?;
    crate::library::ensure_writable(&st, &id, q.holder.as_deref()).await?;
    let res = sqlx::query("DELETE FROM documents WHERE id=$1::uuid AND user_id=$2::uuid")
        .bind(&id)
        .bind(&uid)
        .execute(&st.db)
        .await
        .map_err(db_err)?;
    Ok(Json(serde_json::json!({ "deleted": res.rows_affected() })))
}
