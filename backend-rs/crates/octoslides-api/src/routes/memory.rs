//! What OctoSlides remembers about the caller (shared with the web).
//!   GET    /v1/memory       the active facts
//!   DELETE /v1/memory/:id   forget one

use axum::extract::{Path, State};
use axum::Json;
use octo_common::{ApiError, AuthedUser};
use serde_json::{json, Value};

use crate::{memory, AppState};

async fn user_id(state: &AppState, user: &AuthedUser) -> Result<(sqlx::PgPool, String), ApiError> {
    let acct = super::decks::account(state, user).await?;
    match (&state.octopilot, acct.data_user_id) {
        (Some(pool), Some(id)) => Ok((pool.clone(), id)),
        _ => Err(ApiError::unavailable("Memory needs the Octopilot account database.")),
    }
}

pub async fn list(State(state): State<AppState>, user: AuthedUser) -> Result<Json<Value>, ApiError> {
    let (pool, id) = user_id(&state, &user).await?;
    let facts = memory::active(&pool, &id).await.map_err(octo_common::db_err)?;
    Ok(Json(json!({ "facts": facts })))
}

pub async fn forget(State(state): State<AppState>, user: AuthedUser, Path(fact): Path<String>) -> Result<Json<Value>, ApiError> {
    if uuid::Uuid::parse_str(&fact).is_err() {
        return Err(ApiError::bad_request("Invalid id."));
    }
    let (pool, id) = user_id(&state, &user).await?;
    if memory::forget_fact(&pool, &id, &fact).await {
        Ok(Json(json!({ "ok": true })))
    } else {
        Err(ApiError::not_found("Not found."))
    }
}
