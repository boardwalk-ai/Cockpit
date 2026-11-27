//! Guided Generation, step 3 (Configuration): sources, as OctopilotWeb has them.
//!
//! - `POST /v1/guided/sources`: Alvin finds sources and each one is scraped;
//!   good ones stream back as Server-Sent Events, the web's
//!   `/api/sources/search` (`searchAndScrape`) round for round.
//! - `POST /v1/guided/scrape`: one link the student brought.
//! - `POST /v1/guided/pdf`: a PDF's text, page by page (`/api/pdf/extract`).
//! - `POST /v1/guided/spoonie`: citations, a fieldwork citation, and text read
//!   out of a photo (`/api/spoonie/citation`).
//! - `POST /v1/guided/charge`: source credits, through the legacy API with the
//!   student's own sign-in, exactly as the web charges them.
//!
//! Prompts are the web's files (`agents/alvin.md`, `agents/spoonie.md`).

use std::collections::HashSet;
use std::convert::Infallible;
use std::time::Duration;

use axum::extract::State;
use axum::http::HeaderMap;
use axum::response::sse::{Event, KeepAlive, Sse};
use axum::Json;
use base64::Engine;
use futures::Stream;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use crate::auth::AuthedUser;
use crate::error::ApiError;
use crate::openrouter::{call_json_values, parse_json_loose};
use crate::{db, AppState};

const ALVIN_PROMPT: &str = include_str!("../prompts/guided/alvin.md");
const SPOONIE_PROMPT: &str = include_str!("../prompts/guided/spoonie.md");
const SECONDARY_MODEL: &str = "google/gemini-3-flash-preview";
const MAX_ROUNDS: usize = 5;
const SCRAPE_TIMEOUT: Duration = Duration::from_secs(15);
pub const MAX_PDF_BYTES: usize = 25 * 1024 * 1024;
pub const PDF_BODY_LIMIT: usize = MAX_PDF_BYTES * 4 / 3 + 1024 * 1024;

// ── Sources ────────────────────────────────────────────────────────────────

#[derive(Deserialize, Serialize, Clone, Default)]
pub struct OutlineIn {
    #[serde(rename = "type", default)]
    pub kind: String,
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub description: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct SourcesBody {
    #[serde(default)]
    pub essay_topic: String,
    #[serde(default)]
    pub outlines: Vec<OutlineIn>,
    pub target_count: Option<usize>,
}

#[derive(Serialize, Clone, Debug, PartialEq, Default)]
#[serde(rename_all = "camelCase")]
pub struct Found {
    pub url: String,
    pub title: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub author: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub published_year: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub publisher: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub outline_index: Option<u32>,
    pub full_content: String,
}

/// A candidate's link, as the web takes it: http(s), not a PDF, lower case.
pub fn normalise_url(row: &Value) -> Option<String> {
    let raw = ["website_URL", "url", "link"]
        .iter()
        .find_map(|k| row.get(*k).and_then(|v| v.as_str()).filter(|s| !s.trim().is_empty()))?
        .trim();
    let lower = raw.to_ascii_lowercase();
    if !(lower.starts_with("http://") || lower.starts_with("https://")) {
        return None;
    }
    let path = lower.split(['?', '#']).next().unwrap_or("");
    if path.ends_with(".pdf") {
        return None;
    }
    Some(lower)
}

fn field(row: &Value, keys: &[&str]) -> Option<String> {
    keys.iter().find_map(|k| {
        row.get(*k).and_then(|v| match v {
            Value::String(s) if !s.trim().is_empty() => Some(s.trim().to_string()),
            Value::Number(n) => Some(n.to_string()),
            _ => None,
        })
    })
}

/// The rows of Alvin's answer: an array, `results`, or the first array in it.
pub fn candidate_rows(raw: &str) -> Vec<Value> {
    match parse_json_loose(raw) {
        Some(Value::Array(a)) => a,
        Some(Value::Object(o)) => o
            .get("results")
            .and_then(|v| v.as_array())
            .cloned()
            .or_else(|| o.values().find_map(|v| v.as_array().cloned()))
            .unwrap_or_default(),
        _ => Vec::new(),
    }
}

pub fn alvin_message(topic: &str, outlines: &[OutlineIn], count: usize, refinement: Option<&str>) -> String {
    let mut lines = vec![format!("Number of links needed: {count}"), format!("Essay Topic: {topic}")];
    if let Some(r) = refinement {
        lines.push(format!("Refinement: {r}"));
    }
    lines.push("Supporting Outlines:".into());
    lines.push(serde_json::to_string_pretty(outlines).unwrap_or_else(|_| "[]".into()));
    lines.join("\n")
}

/// What the scraper gives for a page.
#[derive(Default)]
pub struct Scraped {
    pub title: Option<String>,
    pub author: Option<String>,
    pub year: Option<String>,
    pub publisher: Option<String>,
    pub full_content: String,
}

pub fn read_scrape(data: &Value) -> Scraped {
    let s = |v: &Value, k: &str| v.get(k).and_then(|x| x.as_str()).map(str::trim).filter(|x| !x.is_empty()).map(String::from);
    if let Some(r) = data.get("references").and_then(|r| r.as_array()).and_then(|a| a.first()) {
        let authors = r
            .get("authors")
            .and_then(|a| a.as_array())
            .map(|a| a.iter().filter_map(|x| x.as_str()).collect::<Vec<_>>().join("; "))
            .filter(|a| !a.is_empty());
        return Scraped {
            title: s(r, "title"),
            author: authors,
            year: r.get("publicationYear").and_then(|y| y.as_i64()).map(|y| y.to_string()),
            publisher: s(r, "publisher").or_else(|| s(r, "source")),
            full_content: s(r, "rawContent").or_else(|| s(r, "fullContent")).unwrap_or_default(),
        };
    }
    Scraped {
        title: s(data, "title"),
        author: s(data, "author"),
        year: s(data, "publishedYear"),
        publisher: s(data, "publisher"),
        full_content: s(data, "fullContent").unwrap_or_default(),
    }
}

async fn scrape_url(st: &AppState, url: &str) -> Result<Scraped, ApiError> {
    let endpoint = format!("{}?url={}", st.config.upstream_scraper, urlencoding::encode(url));
    let resp = st
        .http
        .get(endpoint)
        .header("Accept", "application/json")
        .timeout(SCRAPE_TIMEOUT)
        .send()
        .await
        .map_err(|_| ApiError::bad_gateway("That page didn't answer."))?;
    if !resp.status().is_success() {
        return Err(ApiError::bad_gateway("That page couldn't be read."));
    }
    let data: Value = resp.json().await.map_err(|_| ApiError::bad_gateway("That page couldn't be read."))?;
    Ok(read_scrape(&data))
}

async fn source_model(st: &AppState) -> String {
    match db::setting(&st.db, "source_search_model").await.filter(|s| !s.trim().is_empty()) {
        Some(m) => m,
        None => db::model(&st.db, "secondary_model", SECONDARY_MODEL).await,
    }
}

pub async fn sources(
    State(st): State<AppState>,
    _user: AuthedUser,
    Json(body): Json<SourcesBody>,
) -> Result<impl axum::response::IntoResponse, ApiError> {
    let topic = body.essay_topic.trim().to_string();
    if topic.is_empty() {
        return Err(ApiError::bad_request("Your essay needs a topic first."));
    }
    let target = body.target_count.unwrap_or(12).clamp(5, 30);
    let key = db::openrouter_key(&st.db).await?;
    let model = source_model(&st).await;
    let outlines = body.outlines;

    let stream = async_stream::stream! {
        let mut found = 0usize;
        let mut used: HashSet<String> = HashSet::new();
        let mut failed: Option<String> = None;
        'rounds: for round in 0..MAX_ROUNDS {
            if found >= target {
                break;
            }
            let needed = target - found;
            let count = (needed * 2).clamp(10, 30);
            let refinement = (round > 0).then(|| format!(
                "Previous rounds found {found} good sources. Find {needed} more from DIFFERENT publishers, domains, and authors than before."
            ));
            let raw = call_json_values(
                &st.http,
                &key,
                &model,
                vec![
                    json!({ "role": "system", "content": ALVIN_PROMPT }),
                    json!({ "role": "user", "content": alvin_message(&topic, &outlines, count, refinement.as_deref()) }),
                ],
                0.25,
            )
            .await;
            let rows = match raw {
                Ok(r) => candidate_rows(&r),
                Err(e) if round == 0 => { failed = Some(e.message); break 'rounds; }
                Err(_) => break 'rounds,
            };
            let fresh: Vec<(String, Value)> = rows
                .into_iter()
                .filter_map(|row| normalise_url(&row).filter(|u| used.insert(u.clone())).map(|u| (u, row)))
                .collect();
            if fresh.is_empty() {
                break;
            }
            for (url, row) in fresh {
                if found >= target {
                    break 'rounds;
                }
                let Ok(page) = scrape_url(&st, &url).await else { continue };
                if page.full_content.trim().is_empty() {
                    continue;
                }
                let source = Found {
                    title: page.title.clone().or_else(|| field(&row, &["Title", "title"])).unwrap_or_default(),
                    author: field(&row, &["Author", "author"]),
                    published_year: field(&row, &["Published Year", "publishedYear", "year"]),
                    publisher: page.publisher.clone().or_else(|| field(&row, &["Publisher", "publisher", "source"])),
                    outline_index: field(&row, &["outline_index", "outlineIndex"]).and_then(|n| n.parse().ok()).filter(|n| *n > 0),
                    full_content: page.full_content,
                    url,
                };
                found += 1;
                yield Ok(Event::default().data(json!({ "type": "source", "source": source }).to_string()));
            }
        }
        match failed {
            Some(m) => yield Ok(Event::default().data(json!({ "type": "error", "message": m }).to_string())),
            None => yield Ok(Event::default().data(json!({ "type": "done", "count": found }).to_string())),
        }
    };
    Ok(crate::guided_sources::sse(stream))
}

/// A Server-Sent Events reply that nginx passes on as it comes (it would
/// otherwise buffer it), with keep-alive comments so a quiet stretch doesn't
/// hit its read timeout.
pub fn sse<S>(stream: S) -> impl axum::response::IntoResponse
where
    S: Stream<Item = Result<Event, Infallible>> + Send + 'static,
{
    ([("x-accel-buffering", "no")], Sse::new(stream).keep_alive(KeepAlive::default()))
}

#[derive(Deserialize)]
pub struct ScrapeBody {
    pub url: String,
}

pub async fn scrape(
    State(st): State<AppState>,
    _user: AuthedUser,
    Json(body): Json<ScrapeBody>,
) -> Result<Json<Found>, ApiError> {
    let url = body.url.trim();
    let lower = url.to_ascii_lowercase();
    if !(lower.starts_with("http://") || lower.starts_with("https://")) {
        return Err(ApiError::bad_request("Enter a web link that starts with http:// or https://"));
    }
    let page = scrape_url(&st, url).await?;
    if page.full_content.trim().is_empty() {
        return Err(ApiError::bad_gateway("That page had nothing to read."));
    }
    Ok(Json(Found {
        url: url.to_string(),
        title: page.title.unwrap_or_default(),
        author: page.author,
        published_year: page.year,
        publisher: page.publisher,
        outline_index: None,
        full_content: page.full_content,
    }))
}

// ── PDF ────────────────────────────────────────────────────────────────────

#[derive(Deserialize)]
pub struct PdfBody {
    pub name: String,
    pub data: String,
}

#[derive(Serialize, Debug)]
#[serde(rename_all = "camelCase")]
pub struct PdfPages {
    pub file_name: String,
    pub page_count: usize,
    pub pages: Vec<String>,
}

/// Each page's text, tidied: no runs of blank lines.
pub fn tidy_page(s: &str) -> String {
    let mut out = String::new();
    let mut blank = 0;
    for line in s.lines() {
        let line = line.trim_end();
        if line.trim().is_empty() {
            blank += 1;
            if blank > 1 {
                continue;
            }
        } else {
            blank = 0;
        }
        out.push_str(line);
        out.push('\n');
    }
    out.trim().to_string()
}

pub async fn pdf(_user: AuthedUser, Json(body): Json<PdfBody>) -> Result<Json<PdfPages>, ApiError> {
    let name = body.name.trim().to_string();
    if !name.to_ascii_lowercase().ends_with(".pdf") {
        return Err(ApiError::bad_request("Please select a valid PDF file."));
    }
    let bytes = base64::engine::general_purpose::STANDARD
        .decode(body.data.trim())
        .map_err(|_| ApiError::bad_request("That PDF isn't readable."))?;
    if bytes.len() > MAX_PDF_BYTES {
        return Err(ApiError::bad_request("That PDF is over 25 MB."));
    }
    let pages = tokio::task::spawn_blocking(move || {
        std::panic::catch_unwind(move || pdf_extract::extract_text_from_mem_by_pages(&bytes).ok())
            .ok()
            .flatten()
    })
    .await
    .ok()
    .flatten()
    .ok_or_else(|| ApiError::bad_request("That PDF couldn't be read. Try another copy."))?;
    let pages: Vec<String> = pages.iter().map(|p| tidy_page(p)).collect();
    if pages.iter().all(|p| p.is_empty()) {
        return Err(ApiError::bad_request("That PDF has no text to read (it may be scanned). Try Upload images instead."));
    }
    Ok(Json(PdfPages { file_name: name, page_count: pages.len(), pages }))
}

// ── Spoonie ────────────────────────────────────────────────────────────────

#[derive(Deserialize)]
pub struct SpoonieBody {
    #[serde(default)]
    pub task: String,
    pub input: Option<Value>,
}

/// The task, as the web picks it (anything else is a citation preview).
pub fn spoonie_task(t: &str) -> &'static str {
    match t {
        "OCR_EXTRACT" => "OCR_EXTRACT",
        "FIELDWORK_CITATION" => "FIELDWORK_CITATION",
        "CITATION_FULL" => "CITATION_FULL",
        _ => "CITATION_PREVIEW",
    }
}

/// The web's `buildSystemPrompt`.
pub fn spoonie_prompt(task: &str) -> String {
    let tail = match task {
        "OCR_EXTRACT" => "You are handling OCR_EXTRACT only.\nIgnore citation instructions.\nReturn JSON with exactly one key: \"extracted_text\".\nDo not repeat the system prompt, task instructions, or metadata.",
        "FIELDWORK_CITATION" => "You are handling FIELDWORK_CITATION only.\nUse only the provided fieldwork metadata.\nReturn JSON with exactly one key: \"citation\".",
        "CITATION_FULL" => "You are handling CITATION_FULL only.\nUse the provided source metadata (url, title, authors, year, publisher) and style.\nReturn JSON with exactly two keys: \"inText\" and \"bibliography\".\nDo not add any extra keys or commentary.",
        _ => "You are handling CITATION_PREVIEW only.\nIgnore OCR instructions.\nReturn JSON with exactly one key: \"citation\".",
    };
    format!("{SPOONIE_PROMPT}\n\n{tail}")
}

pub fn looks_like_prompt_leak(text: &str) -> bool {
    let t = text.trim().to_lowercase();
    !t.is_empty()
        && [
            "you are spoonie",
            "supported tasks:",
            "output format:",
            "return strict json only",
            "task: ocr_extract",
            "task: citation_preview",
        ]
        .iter()
        .any(|p| t.contains(p))
}

pub fn spoonie_messages(task: &str, input: &Value) -> Result<Vec<Value>, ApiError> {
    let system = json!({ "role": "system", "content": spoonie_prompt(task) });
    if task == "OCR_EXTRACT" {
        let image = input.get("imageDataUrl").and_then(|v| v.as_str()).unwrap_or("");
        if !image.starts_with("data:image/") {
            return Err(ApiError::bad_request("Add a photo to read."));
        }
        return Ok(vec![
            system,
            json!({ "role": "user", "content": [
                { "type": "text", "text": "Task: OCR_EXTRACT\nRead the attached image and return only JSON with the extracted_text field." },
                { "type": "image_url", "image_url": { "url": image } },
            ]}),
        ]);
    }
    let input_text = serde_json::to_string_pretty(input).unwrap_or_else(|_| "{}".into());
    Ok(vec![system, json!({ "role": "user", "content": format!("Task: {task}\nInput:\n{input_text}") })])
}

pub fn spoonie_answer(task: &str, raw: &str) -> Result<Value, ApiError> {
    let v = parse_json_loose(raw).unwrap_or(Value::Null);
    let s = |k: &str| v.get(k).and_then(|x| x.as_str()).unwrap_or("").trim().to_string();
    match task {
        "OCR_EXTRACT" => {
            let text = s("extracted_text");
            if text.is_empty() || looks_like_prompt_leak(&text) {
                return Err(ApiError::bad_gateway("No text could be read from that photo."));
            }
            Ok(json!({ "extracted_text": text }))
        }
        "CITATION_FULL" => {
            let (in_text, bib) = (s("inText"), s("bibliography"));
            if in_text.is_empty() || bib.is_empty() {
                return Err(ApiError::bad_gateway("Spoonie couldn't finish that citation."));
            }
            Ok(json!({ "inText": in_text, "bibliography": bib }))
        }
        _ => {
            let c = s("citation");
            if c.is_empty() {
                return Err(ApiError::bad_gateway("Spoonie couldn't write that citation."));
            }
            Ok(json!({ "citation": c }))
        }
    }
}

pub async fn spoonie(
    State(st): State<AppState>,
    _user: AuthedUser,
    Json(body): Json<SpoonieBody>,
) -> Result<Json<Value>, ApiError> {
    let input = body.input.ok_or_else(|| ApiError::bad_request("Missing required field: input"))?;
    let task = spoonie_task(&body.task);
    let messages = spoonie_messages(task, &input)?;
    let key = db::openrouter_key(&st.db).await?;
    let model = db::model(&st.db, "secondary_model", SECONDARY_MODEL).await;
    let raw = call_json_values(&st.http, &key, &model, messages, 0.2).await?;
    Ok(Json(spoonie_answer(task, &raw)?))
}

// ── Credits ────────────────────────────────────────────────────────────────

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChargeBody {
    pub credit_type: String,
    pub amount: i64,
    pub idempotency_key: String,
}

/// The legacy API's base: where the scraper lives, without `/api/scrape`.
pub fn legacy_base(scraper: &str) -> String {
    scraper.trim_end_matches('/').trim_end_matches("/api/scrape").to_string()
}

/// Charges through the legacy API (it owns the ledger and the rates), with
/// the student's own token, as the web's `CreditService.deduct` does.
pub async fn charge(
    State(st): State<AppState>,
    _user: AuthedUser,
    headers: HeaderMap,
    Json(body): Json<ChargeBody>,
) -> Result<Json<Value>, ApiError> {
    if !matches!(body.credit_type.as_str(), "word" | "source" | "humanizer") {
        return Err(ApiError::bad_request("Invalid credit type"));
    }
    if body.amount <= 0 {
        return Ok(Json(json!({ "success": true, "charged": 0 })));
    }
    let auth = headers
        .get(axum::http::header::AUTHORIZATION)
        .and_then(|v| v.to_str().ok())
        .ok_or_else(|| ApiError::unauthorized("Sign in again to continue."))?;
    Ok(Json(charge_with(&st, auth, &body.credit_type, body.amount, &body.idempotency_key).await?))
}

/// One charge on the legacy ledger, as [auth] (the student's own bearer).
pub async fn charge_with(st: &AppState, auth: &str, credit_type: &str, amount: i64, idempotency_key: &str) -> Result<Value, ApiError> {
    let resp = st
        .http
        .post(format!("{}/api/v1/me/credits/deduct", legacy_base(&st.config.upstream_scraper)))
        .header(axum::http::header::AUTHORIZATION, auth)
        .json(&json!({
            "credit_type": credit_type,
            "amount": amount,
            "idempotency_key": idempotency_key,
        }))
        .send()
        .await
        .map_err(|_| ApiError::bad_gateway("Couldn't reach your credits. Try again."))?;
    let status = resp.status();
    let data: Value = resp.json().await.unwrap_or(Value::Null);
    if !status.is_success() {
        let said = data.get("detail").and_then(|d| d.as_str()).unwrap_or("Couldn't charge your credits.");
        return Err(ApiError::new(
            if status.as_u16() == 402 || status.as_u16() == 400 { axum::http::StatusCode::PAYMENT_REQUIRED } else { axum::http::StatusCode::BAD_GATEWAY },
            said,
        ));
    }
    Ok(data)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn urls_are_taken_as_the_web_takes_them() {
        assert_eq!(normalise_url(&json!({"website_URL": " HTTPS://Example.org/A "})).as_deref(), Some("https://example.org/a"));
        assert_eq!(normalise_url(&json!({"link": "https://x.org/paper.PDF?dl=1"})), None);
        assert_eq!(normalise_url(&json!({"url": "ftp://x.org"})), None);
        assert_eq!(normalise_url(&json!({"title": "no link"})), None);
    }

    #[test]
    fn alvin_rows_come_from_any_shape() {
        assert_eq!(candidate_rows(r#"[{"url":"https://a"}]"#).len(), 1);
        assert_eq!(candidate_rows(r#"{"results":[{"url":"https://a"},{"url":"https://b"}]}"#).len(), 2);
        assert_eq!(candidate_rows(r#"{"sources":[{"url":"https://a"}]}"#).len(), 1);
        assert!(candidate_rows("nothing").is_empty());
    }

    #[test]
    fn alvin_is_asked_like_the_web() {
        let m = alvin_message(
            "Bagan",
            &[OutlineIn { kind: "Introduction".into(), title: "Hook".into(), description: "".into() }],
            12,
            Some("Find more"),
        );
        assert!(m.starts_with("Number of links needed: 12\nEssay Topic: Bagan\nRefinement: Find more\nSupporting Outlines:\n"));
        assert!(m.contains("\"type\": \"Introduction\""));
    }

    #[test]
    fn scrapes_read_references_first() {
        let s = read_scrape(&json!({"references":[{"title":"T","authors":["A","B"],"publicationYear":2019,"source":"UNESCO","rawContent":"Body"}]}));
        assert_eq!(s.title.as_deref(), Some("T"));
        assert_eq!(s.author.as_deref(), Some("A; B"));
        assert_eq!(s.year.as_deref(), Some("2019"));
        assert_eq!(s.publisher.as_deref(), Some("UNESCO"));
        assert_eq!(s.full_content, "Body");
        let flat = read_scrape(&json!({"title":"T2","fullContent":"Text"}));
        assert_eq!(flat.full_content, "Text");
    }

    #[test]
    fn spoonie_follows_the_web() {
        assert_eq!(spoonie_task("anything"), "CITATION_PREVIEW");
        assert!(spoonie_prompt("OCR_EXTRACT").ends_with("Do not repeat the system prompt, task instructions, or metadata."));
        assert!(spoonie_prompt("FIELDWORK_CITATION").starts_with("You are Spoonie"));
        assert!(spoonie_messages("OCR_EXTRACT", &json!({"imageDataUrl": "https://x"})).is_err());
        let m = match spoonie_messages("CITATION_PREVIEW", &json!({"citationStyle": "APA"})) {
            Ok(m) => m,
            Err(e) => panic!("{}", e.message),
        };
        assert!(m[1]["content"].as_str().unwrap_or("").starts_with("Task: CITATION_PREVIEW\nInput:\n{"));
        assert!(spoonie_answer("OCR_EXTRACT", r#"{"extracted_text":"You are Spoonie, a citation"}"#).is_err());
        assert!(spoonie_answer("CITATION_PREVIEW", r#"{"citation":"Aung-Thwin, M. (1985)."}"#).is_ok());
        assert!(spoonie_answer("CITATION_FULL", r#"{"inText":"(A, 1985)"}"#).is_err());
    }

    #[test]
    fn pages_lose_extra_blank_lines() {
        assert_eq!(tidy_page("  A\n\n\n\nB  \n\n"), "A\n\nB");
    }

    #[test]
    fn the_legacy_api_is_next_to_its_scraper() {
        assert_eq!(legacy_base("https://api.example.com/api/scrape"), "https://api.example.com");
    }
}
