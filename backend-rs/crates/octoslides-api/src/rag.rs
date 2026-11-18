//! Retrieval with Gyrfalcon (hybrid BM25 + dense, `gyr serve` on localhost),
//! the same index the web uses. One collection holds everyone's chunks; every
//! write carries the owner and every search filters on it.
//!
//!   doc:<id>:text                      a saved document's body     kind=text
//!   doc:<id>:src:<n>                   source n of that document   kind=source
//!   octoslides-upload:<run>:<file>     a file uploaded for a deck  scope=octoslides-upload

use std::sync::LazyLock;
use std::time::Duration;

use regex::Regex;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use sqlx::{PgPool, Row};

#[derive(Debug)]
pub enum RagError {
    Unavailable(String),
    Failed(String),
}

impl std::fmt::Display for RagError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            RagError::Unavailable(m) | RagError::Failed(m) => f.write_str(m),
        }
    }
}

#[derive(Clone)]
pub struct Gyrfalcon {
    url: String,
    http: reqwest::Client,
}

impl Gyrfalcon {
    pub fn new(url: String, http: reqwest::Client) -> Self {
        Self { url, http }
    }

    async fn call(&self, method: reqwest::Method, path: &str, body: Option<Value>) -> Result<Value, RagError> {
        let mut req = self.http.request(method.clone(), format!("{}{path}", self.url)).timeout(Duration::from_secs(15));
        if let Some(b) = body {
            req = req.json(&b);
        }
        let res = req.send().await.map_err(|e| RagError::Unavailable(format!("search index unreachable: {e}")))?;
        let status = res.status();
        let text = res.text().await.unwrap_or_default();
        if status.as_u16() == 404 && method == reqwest::Method::DELETE {
            return Ok(json!({}));
        }
        if !status.is_success() {
            return Err(RagError::Failed(format!("gyrfalcon {}: {}", status.as_u16(), text.chars().take(200).collect::<String>())));
        }
        Ok(if text.is_empty() { json!({}) } else { serde_json::from_str(&text).unwrap_or(json!({})) })
    }

    pub async fn put(&self, id: &str, text: &str, metadata: Value) -> Result<(), RagError> {
        self.call(reqwest::Method::PUT, &format!("/v1/documents/{}", urlencoding::encode(id)), Some(json!({ "text": text, "metadata": metadata }))).await.map(|_| ())
    }

    pub async fn delete(&self, id: &str) -> Result<(), RagError> {
        self.call(reqwest::Method::DELETE, &format!("/v1/documents/{}", urlencoding::encode(id)), None).await.map(|_| ())
    }

    pub async fn retrieve(&self, query: &str, limit: usize, filter: Value) -> Result<Vec<Value>, RagError> {
        let r = self.call(reqwest::Method::POST, "/v1/retrieve", Some(json!({ "query": query, "limit": limit, "filter": filter }))).await?;
        Ok(r["hits"].as_array().cloned().unwrap_or_default())
    }
}

// ── saved documents ──────────────────────────────────────────────────────────

static TAG: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"<[^>]+>").unwrap());
static BR: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)<br\s*/?>").unwrap());
static BLOCK_END: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)</(p|div|h[1-6]|li|blockquote)>").unwrap());
static LI: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)<li[^>]*>").unwrap());
static TRAIL: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"[ \t]+\n").unwrap());
static GAPS: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\n{3,}").unwrap());

pub fn html_to_text(html: &str) -> String {
    let s = BR.replace_all(html, "\n");
    let s = BLOCK_END.replace_all(&s, "\n");
    let s = LI.replace_all(&s, "- ");
    let s = TAG.replace_all(&s, "");
    let s = s.replace("&nbsp;", " ").replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", "\"").replace("&#39;", "'").replace("&amp;", "&");
    let s = TRAIL.replace_all(&s, "\n");
    GAPS.replace_all(&s, "\n\n").trim().to_string()
}

/// The best full text of a saved document's `state` (as the web reads it).
pub fn document_text(state: &Value) -> String {
    if let Some(pages) = state["snapshot"]["pages"].as_array() {
        let text = pages
            .iter()
            .map(|p| match p["plainText"].as_str().filter(|t| !t.trim().is_empty()) {
                Some(t) => t.to_string(),
                None => p["html"].as_str().map(html_to_text).unwrap_or_default(),
            })
            .collect::<Vec<_>>()
            .join("\n\n");
        if !text.trim().is_empty() {
            return text.trim().to_string();
        }
    }
    for key in ["body", "rawContent"] {
        if let Some(c) = state[key].as_str().filter(|c| !c.trim().is_empty()) {
            return if c.contains('<') { html_to_text(c) } else { c.trim().to_string() };
        }
    }
    String::new()
}

pub fn parse_state(v: Option<Value>) -> Value {
    match v {
        Some(Value::String(s)) => serde_json::from_str(&s).unwrap_or(Value::Null),
        Some(v) => v,
        None => Value::Null,
    }
}

/// (Re)indexes one document when its content changed. False when skipped.
pub async fn index_document(pool: &PgPool, gyr: &Gyrfalcon, document_id: &str) -> Result<bool, RagError> {
    let db = |e: sqlx::Error| RagError::Failed(e.to_string());
    let Some(doc) = sqlx::query("SELECT id::text AS id, user_id::text AS user_id, title, state FROM documents WHERE id = $1::uuid")
        .bind(document_id)
        .fetch_optional(pool)
        .await
        .map_err(db)?
    else {
        return Ok(false);
    };
    let user_id: String = doc.get("user_id");
    let title: String = doc.try_get::<Option<String>, _>("title").ok().flatten().unwrap_or_default();
    let text = document_text(&parse_state(doc.try_get::<Option<Value>, _>("state").ok().flatten()));
    let sources = sqlx::query("SELECT title, url, content FROM document_sources WHERE document_id = $1::uuid ORDER BY position LIMIT 100")
        .bind(document_id)
        .fetch_all(pool)
        .await
        .map_err(db)?;
    let src: Vec<(String, String, String)> = sources
        .iter()
        .map(|s| {
            let g = |k: &str| s.try_get::<Option<String>, _>(k).ok().flatten().unwrap_or_default();
            (g("title"), g("url"), g("content"))
        })
        .collect();
    // the same fingerprint as the web, so the two never re-index each other's work
    let mut h = Sha256::new();
    for part in [user_id.clone(), title.clone(), text.clone()].into_iter().chain(src.iter().map(|(t, u, c)| format!("{t}|{u}|{c}"))) {
        h.update(part.as_bytes());
        h.update([0u8]);
    }
    let hash = hex::encode(h.finalize());
    let prev: Option<(String, i32)> = sqlx::query_as("SELECT text_hash, source_count FROM rag_index_state WHERE document_id = $1::uuid")
        .bind(document_id)
        .fetch_optional(pool)
        .await
        .map_err(db)?;
    if prev.as_ref().is_some_and(|p| p.0 == hash) {
        return Ok(false);
    }
    let title = if title.is_empty() { "Untitled document".to_string() } else { title };
    let base = |kind: &str| json!({ "user_id": user_id, "document_id": document_id, "kind": kind, "title": title });
    let text_id = format!("doc:{document_id}:text");
    if text.trim().is_empty() {
        gyr.delete(&text_id).await?;
    } else {
        gyr.put(&text_id, &format!("{title}\n\n{text}"), base("text")).await?;
    }
    for (n, (t, u, c)) in src.iter().enumerate() {
        let body = [t, u, c].iter().filter(|x| !x.is_empty()).map(|x| x.as_str()).collect::<Vec<_>>().join("\n\n");
        let id = format!("doc:{document_id}:src:{n}");
        if body.trim().is_empty() {
            gyr.delete(&id).await?;
        } else {
            gyr.put(&id, &body, json!({ "user_id": user_id, "document_id": document_id, "kind": "source", "title": t, "url": u, "n": n })).await?;
        }
    }
    for n in src.len()..prev.map(|p| p.1 as usize).unwrap_or(0) {
        gyr.delete(&format!("doc:{document_id}:src:{n}")).await?;
    }
    sqlx::query(
        "INSERT INTO rag_index_state (document_id, user_id, text_hash, source_count, indexed_at) VALUES ($1::uuid, $2::uuid, $3, $4, now())
         ON CONFLICT (document_id) DO UPDATE SET user_id = $2::uuid, text_hash = $3, source_count = $4, indexed_at = now()",
    )
    .bind(document_id)
    .bind(&user_id)
    .bind(&hash)
    .bind(src.len() as i32)
    .execute(pool)
    .await
    .map_err(db)?;
    Ok(true)
}

/// Hybrid search over the user's own documents.
pub async fn search_documents(gyr: &Gyrfalcon, user_id: &str, query: &str, document_id: Option<&str>, kind: Option<&str>, limit: usize) -> Result<Vec<Value>, RagError> {
    let mut filter = json!({ "user_id": user_id });
    if let Some(d) = document_id {
        filter["document_id"] = json!(d);
    }
    if let Some(k) = kind {
        filter["kind"] = json!(k);
    }
    let hits = gyr.retrieve(query, limit.clamp(1, 12), filter).await?;
    Ok(hits
        .into_iter()
        // belt and braces: never hand back someone else's chunk
        .filter(|h| h["metadata"]["user_id"].as_str() == Some(user_id))
        .collect())
}

// ── uploads for one deck ─────────────────────────────────────────────────────

fn upload_id(run_id: &str, index: usize) -> String {
    format!("octoslides-upload:{run_id}:{index}")
}

pub async fn index_upload(gyr: &Gyrfalcon, owner_id: &str, run_id: &str, index: usize, name: &str, text: &str) -> Result<(), RagError> {
    gyr.put(
        &upload_id(run_id, index),
        &format!("{name}\n\n{text}"),
        json!({ "scope": "octoslides-upload", "owner_id": owner_id, "run_id": run_id, "file_index": index, "title": name }),
    )
    .await
}

pub async fn search_uploads(gyr: &Gyrfalcon, owner_id: &str, run_id: &str, query: &str) -> Result<Vec<Value>, RagError> {
    let hits = gyr.retrieve(query, 8, json!({ "scope": "octoslides-upload", "owner_id": owner_id, "run_id": run_id })).await?;
    Ok(hits
        .into_iter()
        .filter(|h| h["metadata"]["owner_id"].as_str() == Some(owner_id) && h["metadata"]["run_id"].as_str() == Some(run_id))
        .collect())
}

pub async fn remove_uploads(gyr: &Gyrfalcon, run_id: &str) {
    for i in 1..=3 {
        let _ = gyr.delete(&upload_id(run_id, i)).await;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn document_text_prefers_pages() {
        let state = json!({ "snapshot": { "pages": [ { "plainText": "One" }, { "html": "<p>Two &amp; <b>three</b></p><ul><li>four</li></ul>" } ] } });
        assert_eq!(document_text(&state), "One\n\nTwo & three\n- four");
        assert_eq!(document_text(&json!({ "body": "<p>Hi</p>" })), "Hi");
        assert_eq!(document_text(&json!({})), "");
    }
}
