//! Ask Octo: one question about the app, one short answer. Not part of a
//! run, not saved, not charged. With `scope: "app"` it is the app's main
//! chat instead (Octopilot, about the whole app), which also sends the last
//! few turns of the conversation, and may name a model from [`CHAT_MODELS`],
//! a thinking level, web search and a photo.

use std::sync::Arc;

use axum::extract::State;
use axum::Json;
use octo_common::llm::parse_json_loose;
use octo_common::ApiError;
use serde::Deserialize;
use serde_json::{json, Value};

use super::clean_text;
use crate::agent::prompt;
use crate::ctx::Caller;
use crate::llm::{system, user, ChatRequest, Llm, OpenRouter};
use crate::AppState;

const QUESTION_LIMIT: usize = 500;
/// The main chat takes longer messages.
const APP_QUESTION_LIMIT: usize = 4000;
/// A photo, base64 (the app shrinks it first).
const IMAGE_LIMIT: usize = 1_500_000;

/// The models the main chat may pick (OpenRouter ids, all with vision), and
/// whether each takes a thinking level. Anything else is refused, so nobody
/// can name an arbitrary, costly model.
pub const CHAT_MODELS: &[(&str, bool)] = &[
    ("openai/gpt-6.2-astra", true),
    ("openai/gpt-6.2-sol", true),
    ("openai/gpt-6-luna", true),
    ("anthropic/claude-fable-5.2", true),
    ("anthropic/claude-opus-5.5", true),
    ("anthropic/claude-sonnet-5.5", true),
    ("anthropic/claude-haiku-5.5", true),
    ("google/gemini-4-neon", true),
    ("google/gemini-4-hydrogen", true),
    ("google/gemini-3.8-flash", true),
    ("deepseek/deepseek-v4.1-flash", true),
    ("x-ai/grok-4.7", true),
    ("qwen/qwen4-max", true),
    ("qwen/qwen3.8-flash", true),
    ("moonshotai/kimi-k3.1-pro", true),
    ("meta-llama/llama-4-maverick", false),
];

/// The model id to send (`:online` adds OpenRouter's web search) and the
/// thinking level, for a picked model; an unknown one is refused.
pub fn picked(model: &str, effort: Option<&str>, web: bool) -> Result<(String, Option<String>), ApiError> {
    let (id, thinks) = CHAT_MODELS
        .iter()
        .find(|(id, _)| *id == model)
        .ok_or_else(|| ApiError::bad_request("that model isn't available").with_code("unknown_model"))?;
    let effort = match effort.map(str::trim) {
        None | Some("") => None,
        Some(e @ ("low" | "medium" | "high")) => Some(e.to_string()),
        Some(_) => return Err(ApiError::bad_request("effort must be low, medium or high")),
    };
    let id = if web { format!("{id}:online") } else { id.to_string() };
    Ok((id, if *thinks { effort.or(Some("medium".into())) } else { None }))
}
/// Earlier turns sent with a question, at most.
const HISTORY_TURNS: usize = 12;
const DEFAULT_MODEL: &str = "google/gemini-3.1-flash-lite-preview";
/// The main chat's model unless `system_settings.main_chat_model` says
/// otherwise. Chosen for speed: its answers are often spoken.
const MAIN_CHAT_MODEL: &str = "openai/gpt-oss-safeguard-20b";

#[derive(Deserialize)]
pub struct Ask {
    question: Option<String>,
    /// `app`: the main chat. Otherwise Ask Octo inside GhostWriter.
    #[serde(default)]
    scope: Option<String>,
    /// Earlier turns, oldest first.
    #[serde(default)]
    history: Vec<Turn>,
    /// Main chat only: a model from [`CHAT_MODELS`]; none = the default.
    #[serde(default)]
    model: Option<String>,
    /// `low` | `medium` | `high`.
    #[serde(default)]
    effort: Option<String>,
    /// Search the web for this answer.
    #[serde(default)]
    web: bool,
    #[serde(default)]
    image: Option<Image>,
}

#[derive(Deserialize)]
pub struct Image {
    /// `image/png` | `image/jpeg` | `image/webp`.
    mime: String,
    /// Base64.
    data: String,
}

#[derive(Deserialize)]
pub struct Turn {
    role: String,
    text: String,
}

/// `POST /v1/octo/ask` — `{ question, scope?, history? }` → `{ answer }`.
pub async fn ask(
    State(st): State<AppState>,
    caller: Caller,
    Json(body): Json<Ask>,
) -> Result<Json<Value>, ApiError> {
    let app_scope = body.scope.as_deref() == Some("app");
    let limit = if app_scope { APP_QUESTION_LIMIT } else { QUESTION_LIMIT };
    let question = clean_text(body.question, limit, "question")?
        .ok_or_else(|| ApiError::bad_request("question is required"))?;
    // A picked model, thinking level and photo are the main chat's.
    let pick = match (&body.model, app_scope) {
        (Some(m), true) => Some(picked(m, body.effort.as_deref(), body.web)?),
        (Some(_), false) => return Err(ApiError::bad_request("only the main chat picks a model")),
        (None, _) => None,
    };
    if let Some(img) = &body.image {
        if !app_scope {
            return Err(ApiError::bad_request("only the main chat takes a photo"));
        }
        if !matches!(img.mime.as_str(), "image/png" | "image/jpeg" | "image/webp") {
            return Err(ApiError::bad_request("the photo must be PNG, JPEG or WEBP"));
        }
        if img.data.is_empty() || img.data.len() > IMAGE_LIMIT {
            return Err(ApiError::bad_request("the photo is too big").with_code("image_too_big"));
        }
    }
    let unavailable = || ApiError::unavailable("Octo cannot answer right now.");
    if let Some(access) = &st.access {
        // The main chat and GhostWriter's Ask Octo have their own flags.
        let feature = if body.scope.as_deref() == Some("app") { "main_chat" } else { "ghostwriter" };
        let email = caller.email.as_deref().map(str::to_lowercase);
        if !access.is_admin(email.as_deref()) && !access.snapshot().await.flag(feature, email.as_deref()) {
            return Err(octo_common::access::feature_off(feature));
        }
    }

    let (llm, model): (Arc<dyn Llm>, String) = match (&st.llm, &st.octopilot) {
        (Some(llm), _) => (llm.clone(), DEFAULT_MODEL.to_string()),
        (None, Some(pool)) => {
            let key = octo_common::llm::openrouter_key(pool)
                .await
                .ok_or_else(unavailable)?;
            let model = octo_common::llm::model(pool, "secondary_model", DEFAULT_MODEL).await;
            (Arc::new(OpenRouter::new(st.http.clone(), key)), model)
        }
        (None, None) => return Err(unavailable()),
    };
    // The user's chosen fast model and voice. Octo keeps its own name.
    let ai = crate::agent::snapshot_for(&st, caller.user_id).await;
    let main_chat = body.scope.as_deref() == Some("app");
    let model = match (&st.llm, &st.octopilot) {
        (Some(_), _) => model,
        (None, Some(_)) if pick.is_some() => pick.as_ref().map(|p| p.0.clone()).unwrap_or_default(),
        (None, Some(pool)) if main_chat => {
            octo_common::llm::model(pool, "main_chat_model", MAIN_CHAT_MODEL).await
        }
        _ => ai.fast.clone().unwrap_or(model),
    };
    let name = if main_chat { "Octopilot" } else { "Octo" };
    let system_prompt = format!(
        "{}{}",
        if main_chat {
            prompt::MAIN_CHAT
        } else {
            prompt::OCTO
        },
        prompt::persona(name, ai.voice.as_deref())
    );
    let mut messages = vec![system(system_prompt)];
    let skip = body.history.len().saturating_sub(HISTORY_TURNS);
    for turn in body.history.into_iter().skip(skip) {
        let text: String = turn.text.chars().take(limit * 2).collect();
        messages.push(match turn.role.as_str() {
            // Its own earlier answers, in the shape it is asked to reply in.
            "assistant" => json!({
                "role": "assistant",
                "content": json!({ "answer": text }).to_string(),
            }),
            _ => user(text),
        });
    }
    messages.push(match &body.image {
        Some(img) => json!({
            "role": "user",
            "content": [
                { "type": "text", "text": question },
                { "type": "image_url", "image_url": { "url": format!("data:{};base64,{}", img.mime, img.data) } },
            ],
        }),
        None => user(question),
    });

    let reply = llm
        .chat(ChatRequest {
            model,
            messages,
            temperature: Some(0.2),
            // Not every picked model takes a JSON response format; the
            // prompt still asks for {"answer"} and plain text is taken too.
            json: pick.is_none(),
            tools: Vec::new(),
            // The main chat should answer at once: think as little as the
            // model allows, unless the student picked a level.
            reasoning: match &pick {
                Some((_, effort)) => effort.clone(),
                None => main_chat.then(|| "low".to_string()),
            },
        })
        .await
        .map_err(|error| {
            tracing::warn!(%error, "octo: the model failed");
            unavailable()
        })?;

    // The model is asked for {"answer": "..."}; one that replies in plain
    // text is taken at its word.
    let answer = parse_json_loose(&reply.content)
        .and_then(|value| value["answer"].as_str().map(str::trim).map(str::to_string))
        .unwrap_or_else(|| reply.content.trim().to_string());
    if answer.is_empty() {
        return Err(unavailable());
    }
    let terms = octo_common::ai::masked_terms(st.octopilot.as_ref()).await;
    let (answer, _) = octo_common::ai::mask(&answer, &terms, name);
    let used = pick.map(|p| p.0);
    Ok(Json(json!({ "answer": answer, "model": used })))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_listed_models_and_levels() {
        let (id, effort) = picked("openai/gpt-6-luna", Some("high"), false).unwrap();
        assert_eq!((id.as_str(), effort.as_deref()), ("openai/gpt-6-luna", Some("high")));
        let (id, effort) = picked("anthropic/claude-sonnet-5.5", None, true).unwrap();
        assert_eq!((id.as_str(), effort.as_deref()), ("anthropic/claude-sonnet-5.5:online", Some("medium")));
        let (_, effort) = picked("meta-llama/llama-4-maverick", Some("high"), false).unwrap();
        assert_eq!(effort, None, "Llama doesn't think");
        assert!(picked("openai/gpt-6.2-astra-pro", None, false).is_err(), "not on the list");
        assert!(picked("openai/gpt-6-luna", Some("max"), false).is_err());
    }
}
