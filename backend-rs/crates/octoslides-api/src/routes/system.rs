use axum::extract::State;
use axum::Json;
use octo_common::{ApiError, AuthedUser};
use serde_json::{json, Value};

use crate::AppState;

/// Liveness, plus whether the shared DB is reachable.
pub async fn health(State(state): State<AppState>) -> Json<Value> {
    let db = match &state.octopilot {
        Some(pool) => octo_common::db::ping(pool).await,
        None => false,
    };
    Json(json!({ "ok": true, "service": "octoslides-api", "octopilotDb": db }))
}

/// Who is calling: the Firebase account and, when the shared DB is there,
/// their Octopilot user id (the same account as octopilotai.app).
pub async fn me(State(state): State<AppState>, user: AuthedUser) -> Result<Json<Value>, ApiError> {
    let user_id = match &state.octopilot {
        Some(pool) => state.user_ids.user_id(pool, &user.uid).await?,
        None => None,
    };
    Ok(Json(json!({
        "uid": user.uid,
        "email": user.email,
        "name": user.name,
        "userId": user_id,
    })))
}
