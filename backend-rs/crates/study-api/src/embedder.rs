//! The embedder. Two backends, one shape (1024-d, unit length):
//!
//! * **OpenRouter** when `EMBED_MODEL` is set (production: `mongodb/voyage-4`,
//!   chosen on the recall sets — recall@5 0.90 → 0.97–1.00 against bge-m3).
//!   Queries and passages are embedded as `search_query` / `search_document`,
//!   with `data_collection: deny`. The key is the shared DB's OpenRouter key.
//! * **TEI** (Hugging Face text-embeddings-inference, bge-m3) at
//!   `EMBED_SERVICE_URL` otherwise. The same request also serves the old
//!   Python service (`texts`, returns `{vectors}`).
//!
//! Vectors from different models don't mix: changing the model needs every
//! stored chunk re-embedded with the new one.

use std::time::Duration;

use serde_json::{json, Value};

use crate::AppState;

/// What `chunks.embedding` holds (`vector(1024)`).
pub const DIM: usize = 1024;

const OPENROUTER_EMBEDDINGS: &str = "https://openrouter.ai/api/v1/embeddings";

/// A search query or a stored passage (asymmetric models embed them differently).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Query,
    Document,
}

impl Kind {
    fn input_type(self) -> &'static str {
        match self {
            Kind::Query => "search_query",
            Kind::Document => "search_document",
        }
    }
}

pub fn body(texts: &[String]) -> Value {
    json!({ "inputs": texts, "texts": texts, "truncate": true, "normalize": true })
}

pub fn openrouter_body(model: &str, texts: &[String], kind: Kind) -> Value {
    json!({
        "model": model,
        "input": texts,
        "input_type": kind.input_type(),
        "encoding_format": "float",
        "provider": { "data_collection": "deny" },
    })
}

/// The vectors in a reply (TEI's list, or Python's `{vectors}`).
pub fn parse(v: Value) -> Option<Vec<Vec<f32>>> {
    let list = match v {
        Value::Array(_) => v,
        Value::Object(mut m) => m.remove("vectors")?,
        _ => return None,
    };
    serde_json::from_value(list).ok()
}

/// The vectors in an OpenRouter reply, in input order.
pub fn parse_openrouter(v: Value) -> Option<Vec<Vec<f32>>> {
    let mut data: Vec<(usize, Vec<f32>)> = v
        .get("data")?
        .as_array()?
        .iter()
        .map(|d| Some((d.get("index")?.as_u64()? as usize, serde_json::from_value(d.get("embedding")?.clone()).ok()?)))
        .collect::<Option<_>>()?;
    data.sort_by_key(|(i, _)| *i);
    Some(data.into_iter().map(|(_, e)| e).collect())
}

fn unit(mut v: Vec<f32>) -> Vec<f32> {
    let n = v.iter().map(|x| x * x).sum::<f32>().sqrt();
    if n > 0.0 {
        v.iter_mut().for_each(|x| *x /= n);
    }
    v
}

/// One call, no retries.
pub async fn embed_once(state: &AppState, texts: &[String], kind: Kind, wait: Duration) -> Result<Vec<Vec<f32>>, String> {
    let vecs = match &state.config.embed_model {
        Some(model) => openrouter(state, model, texts, kind, wait).await?,
        None => tei(state, texts, wait).await?,
    };
    if vecs.len() != texts.len() {
        return Err(format!("embed returned {} vectors for {} texts", vecs.len(), texts.len()));
    }
    if let Some(v) = vecs.iter().find(|v| v.len() != DIM) {
        return Err(format!("embed returned {}-d vectors, chunks hold {DIM}-d", v.len()));
    }
    Ok(vecs.into_iter().map(unit).collect())
}

async fn tei(state: &AppState, texts: &[String], wait: Duration) -> Result<Vec<Vec<f32>>, String> {
    let url = format!("{}/embed", state.config.embed_service_url.trim_end_matches('/'));
    let r = state.http.post(url).timeout(wait).json(&body(texts)).send().await.map_err(|e| e.to_string())?;
    if !r.status().is_success() {
        return Err(format!("embed HTTP {}", r.status()));
    }
    let v: Value = r.json().await.map_err(|e| e.to_string())?;
    parse(v).ok_or_else(|| "embed: no vectors in the reply".into())
}

async fn openrouter(state: &AppState, model: &str, texts: &[String], kind: Kind, wait: Duration) -> Result<Vec<Vec<f32>>, String> {
    let pool = state.shared.as_ref().ok_or("embed: no shared DB for the OpenRouter key")?;
    let key = octo_common::llm::openrouter_key(pool).await.ok_or("embed: no OpenRouter key")?;
    let r = state
        .http
        .post(OPENROUTER_EMBEDDINGS)
        .bearer_auth(key)
        .timeout(wait)
        .json(&openrouter_body(model, texts, kind))
        .send()
        .await
        .map_err(|e| e.to_string())?;
    let status = r.status();
    if !status.is_success() {
        let msg = r.text().await.unwrap_or_default();
        return Err(format!("embed HTTP {status}: {}", msg.chars().take(200).collect::<String>()));
    }
    let v: Value = r.json().await.map_err(|e| e.to_string())?;
    parse_openrouter(v).ok_or_else(|| "embed: no vectors in the reply".into())
}

/// Whether an embedder is configured at all.
pub fn configured(state: &AppState) -> bool {
    state.config.embed_model.is_some() || !state.config.embed_service_url.is_empty()
}

/// TEI: up when `/health` answers (only once the model is loaded).
/// OpenRouter: up when there is a key (no paid call per readiness probe).
pub async fn healthy(state: &AppState) -> bool {
    if state.config.embed_model.is_some() {
        return match &state.shared {
            Some(pool) => octo_common::llm::openrouter_key(pool).await.is_some(),
            None => false,
        };
    }
    let url = format!("{}/health", state.config.embed_service_url.trim_end_matches('/'));
    matches!(state.http.get(url).timeout(Duration::from_secs(3)).send().await, Ok(r) if r.status().is_success())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_tei_and_python_replies() {
        assert_eq!(parse(json!([[0.5, 1.0]])), Some(vec![vec![0.5, 1.0]]));
        assert_eq!(parse(json!({"vectors": [[0.25]]})), Some(vec![vec![0.25]]));
        assert_eq!(parse(json!({"error": "x"})), None);
    }

    #[test]
    fn reads_openrouter_replies_in_input_order() {
        let v = json!({"object": "list", "data": [
            {"object": "embedding", "index": 1, "embedding": [0.0, 2.0]},
            {"object": "embedding", "index": 0, "embedding": [1.0, 0.0]}
        ], "usage": {"prompt_tokens": 3, "total_tokens": 3}});
        assert_eq!(parse_openrouter(v), Some(vec![vec![1.0, 0.0], vec![0.0, 2.0]]));
        assert_eq!(parse_openrouter(json!({"error": {"message": "x"}})), None);
    }

    #[test]
    fn openrouter_body_marks_queries_and_passages() {
        let t = vec!["a".to_string()];
        let q = openrouter_body("mongodb/voyage-4", &t, Kind::Query);
        assert_eq!(q["input_type"], "search_query");
        assert_eq!(q["provider"]["data_collection"], "deny");
        assert_eq!(openrouter_body("m", &t, Kind::Document)["input_type"], "search_document");
    }

    #[test]
    fn vectors_come_out_unit_length() {
        assert_eq!(unit(vec![3.0, 4.0]), vec![0.6, 0.8]);
        assert_eq!(unit(vec![0.0, 0.0]), vec![0.0, 0.0]);
    }
}
