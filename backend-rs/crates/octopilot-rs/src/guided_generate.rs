//! Guided Generation, step 5 (Generation): Zuly compacts each source, then
//! Lucas writes the essay, streamed as Server-Sent Events.
//!
//! The web runs Zuly in the background from Configuration
//! (`ZulyService.compactAllSources`) and Lucas from `/api/lucas/generate`;
//! here both run in one request, so the phone needs no background job.
//! Sources Zuly has already read come back with `compacted` set and are not
//! read again.
//!
//! Events: `{type:"compacting",index,total}`, `{type:"compacted",index,content}`
//! (content is null when Zuly couldn't read it; the web skips those too),
//! `{type:"delta",text}`, then `{type:"essay",essay,bibliography}` or
//! `{type:"error",message}`.
//!
//! Credits are charged by the app once the essay arrives, as the web does.
//! Prompts are the web's files (`agents/lucas.md`, `agents/zuly.md`).

use std::convert::Infallible;

use axum::extract::State;
use axum::response::sse::Event;
use axum::Json;
use futures::StreamExt;
use serde::Deserialize;
use serde_json::{json, Value};

use crate::auth::AuthedUser;
use crate::error::ApiError;
use crate::guided_sources::OutlineIn;
use crate::openrouter::{call_json_values, parse_json_loose, stream_chat};
use crate::{db, AppState};

const LUCAS_PROMPT: &str = include_str!("../prompts/guided/lucas.md");
const ZULY_PROMPT: &str = include_str!("../prompts/guided/zuly.md");
const PRIMARY_MODEL: &str = "anthropic/claude-sonnet-4-6";
const SECONDARY_MODEL: &str = "google/gemini-3-flash-preview";
const MAX_SOURCES: usize = 30;

#[derive(Deserialize, Default, Clone)]
pub struct RubricIn {
    #[serde(default)]
    pub name: String,
    pub points: Option<f64>,
    #[serde(default)]
    pub description: String,
}

#[derive(Deserialize, Default, Clone)]
#[serde(rename_all = "camelCase")]
pub struct SourceIn {
    /// search, pdf, image, fieldwork or manual.
    #[serde(default)]
    pub kind: String,
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub publisher: String,
    #[serde(default)]
    pub author: String,
    #[serde(default)]
    pub published_year: String,
    /// What Zuly reads: the web's `buildCompactionInput`, built by the app.
    #[serde(default)]
    pub content: String,
    /// Zuly's summary from an earlier try.
    pub compacted: Option<String>,
}

#[derive(Deserialize, Default, Clone)]
pub struct WritingStyle {
    #[serde(default)]
    pub writing_style: String,
    #[serde(default)]
    pub grammar_usage_style: String,
    #[serde(default)]
    pub vocabulary_usage_style_and_level: String,
    #[serde(default)]
    pub common_mistakes: Vec<String>,
}

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct GenerateBody {
    pub word_count: u32,
    #[serde(default)]
    pub essay_topic: String,
    #[serde(default)]
    pub essay_type: String,
    #[serde(default)]
    pub tone: String,
    #[serde(default)]
    pub citation_style: String,
    #[serde(default)]
    pub keywords: String,
    #[serde(default)]
    pub outlines: Vec<OutlineIn>,
    #[serde(default)]
    pub rubric: Vec<RubricIn>,
    #[serde(default)]
    pub sources: Vec<SourceIn>,
    /// Imperfect Mode's profile; none means Imperfect Mode is off.
    pub writing_style: Option<WritingStyle>,
}

/// A source after Zuly: the web's `CompactedSource`.
pub struct Compacted<'a> {
    pub source: &'a SourceIn,
    pub content: String,
}

fn or_unavailable(s: &str) -> &str {
    if s.trim().is_empty() { "Not available" } else { s }
}

/// Lucas's user message, line for line as `/api/lucas/generate` builds it.
pub fn lucas_message(b: &GenerateBody, sources: &[Compacted]) -> String {
    let sources_string = sources
        .iter()
        .enumerate()
        .map(|(i, c)| {
            let s = c.source;
            format!(
                "source {}:\nkind: {}\ntitle: {}\nPublisher: {}\nAuthor: {}\nYear: {}\nContent(compacted): {}",
                i + 1,
                if s.kind.is_empty() { "unknown" } else { &s.kind },
                s.title,
                s.publisher,
                s.author,
                s.published_year,
                c.content
            )
        })
        .collect::<Vec<_>>()
        .join("\n\n");
    let outlines_string = b
        .outlines
        .iter()
        .enumerate()
        .map(|(i, o)| format!("Outline {} ({}): {} - {}", i + 1, o.kind, o.title, o.description))
        .collect::<Vec<_>>()
        .join("\n");
    let style_block = match &b.writing_style {
        Some(w) => {
            let mistakes = if w.common_mistakes.is_empty() { "None listed".to_string() } else { w.common_mistakes.join("; ") };
            format!(
                "\nImperfect Mode: ON\nFollow this Zuly writing profile while drafting. Mimic the user's natural style without making the writing unreadable.\nWriting Style: {}\nGrammar Usage Style: {}\nVocabulary Usage Style and Level: {}\nCommon Mistakes to imitate lightly: {}\n",
                or_unavailable(&w.writing_style),
                or_unavailable(&w.grammar_usage_style),
                or_unavailable(&w.vocabulary_usage_style_and_level),
                mistakes
            )
        }
        None => "\nImperfect Mode: OFF\nIgnore any user-style imitation instructions and write in the normal Octopilot academic standard.\n".to_string(),
    };
    let rubric_block = if b.rubric.is_empty() {
        String::new()
    } else {
        let lines = b
            .rubric
            .iter()
            .enumerate()
            .map(|(i, c)| {
                let pts = c.points.map(|p| format!(" ({p} pts)")).unwrap_or_default();
                format!("{}. {}{}: {}", i + 1, c.name, pts, c.description)
            })
            .collect::<Vec<_>>()
            .join("\n");
        format!("\nRubric Criteria (your essay MUST satisfy every criterion below — do not mention the rubric in your output, just write to these standards):\n{lines}\n")
    };
    let keywords = if b.keywords.trim().is_empty() { "None" } else { &b.keywords };
    format!(
        "\nWord Count: {}\nEssay Topic: {}\nEssay Type: {}\nWriting Tone: {}\nCitation Format: {}\nKeywords: {}\n{}{}\nOutlines ({} paragraphs):\n{}\n\nSources:\n{}\n",
        b.word_count,
        b.essay_topic,
        b.essay_type,
        b.tone,
        b.citation_style,
        keywords,
        style_block,
        rubric_block,
        b.outlines.len(),
        outlines_string,
        sources_string
    )
    .trim()
    .to_string()
}

/// Zuly's SOURCE_COMPACTION system prompt, as `/api/zuly/compact` adds it.
pub fn zuly_system() -> String {
    format!(
        "{ZULY_PROMPT}\n\nYou are now handling SOURCE_COMPACTION.\nReturn strict JSON with exactly these keys:\n- \"compacted_content\"\n- \"key_points\"\n- \"relevant_quotes\"\n\nNo markdown. No commentary. No extra keys."
    )
}

pub fn zuly_message(s: &SourceIn) -> String {
    format!(
        "Task: SOURCE_COMPACTION\nSource Type: {}\nSource Title: {}\n\nFull Content:\n{}",
        if s.kind.is_empty() { "unknown" } else { &s.kind },
        if s.title.is_empty() { "Unknown" } else { &s.title },
        s.content
    )
}

fn decode_loose(v: &str) -> String {
    v.replace("\\\"", "\"").replace("\\n", "\n").replace("\\\\", "\\")
}

/// The web's `extractGenerationResult`: the JSON object Lucas returns, or
/// the two fields found by hand when the JSON is broken.
pub fn extract_generation(raw: &str) -> Option<(String, String)> {
    if let Some(v) = parse_json_loose(raw) {
        if let Some(essay) = v.get("essay_content").and_then(|e| e.as_str()) {
            let bib = v.get("bibliography").and_then(|e| e.as_str()).unwrap_or("");
            return Some((essay.to_string(), bib.to_string()));
        }
    }
    let start = raw.find("\"essay_content\"")?;
    let after = &raw[start + "\"essay_content\"".len()..];
    let open = after.find('"')?;
    let body = &after[open + 1..];
    let (essay, rest) = match body.find("\",") {
        Some(end) if body[end..].contains("\"bibliography\"") => (&body[..end], &body[end..]),
        _ => (body.trim_end().trim_end_matches('}').trim_end().trim_end_matches('"'), ""),
    };
    let bib = rest
        .find("\"bibliography\"")
        .and_then(|i| {
            let r = &rest[i + "\"bibliography\"".len()..];
            let o = r.find('"')?;
            Some(r[o + 1..].trim_end().trim_end_matches('}').trim_end().trim_end_matches('"').to_string())
        })
        .unwrap_or_default();
    Some((decode_loose(essay).trim().to_string(), decode_loose(&bib).trim().to_string()))
}

/// The essay so far, out of Lucas's partial JSON (what the web shows while
/// it streams): the `essay_content` string up to its closing quote, with
/// escapes undone. An escape cut off mid-way waits for the next chunk, so
/// what's shown only ever grows.
pub fn essay_so_far(raw: &str) -> String {
    let Some(start) = raw.find("\"essay_content\"") else { return String::new() };
    let after = &raw[start + "\"essay_content\"".len()..];
    let Some(colon) = after.find(':') else { return String::new() };
    let Some(open) = after[colon..].find('"') else { return String::new() };
    let mut out = String::new();
    let mut chars = after[colon + open + 1..].chars();
    while let Some(c) = chars.next() {
        match c {
            '"' => break,
            '\\' => match chars.next() {
                Some('n') => out.push('\n'),
                Some('t') => out.push('\t'),
                Some('r') => {}
                Some('u') => {
                    let hex: String = chars.by_ref().take(4).collect();
                    match u32::from_str_radix(&hex, 16).ok().filter(|_| hex.len() == 4).and_then(char::from_u32) {
                        Some(ch) => out.push(ch),
                        None => break,
                    }
                }
                Some(other) => out.push(other),
                None => break,
            },
            c => out.push(c),
        }
    }
    out
}

fn event(v: Value) -> Result<Event, Infallible> {
    Ok(Event::default().data(v.to_string()))
}

pub async fn generate(
    State(st): State<AppState>,
    _user: AuthedUser,
    Json(body): Json<GenerateBody>,
) -> Result<impl axum::response::IntoResponse, ApiError> {
    if body.word_count == 0 || body.word_count > 2000 {
        return Err(ApiError::bad_request("Choose a word count up to 2,000."));
    }
    if body.outlines.is_empty() {
        return Err(ApiError::bad_request("Pick at least one outline first."));
    }
    if body.sources.len() > MAX_SOURCES {
        return Err(ApiError::bad_request("That's more sources than one essay can use."));
    }
    let key = db::openrouter_key(&st.db).await?;
    let writer = db::model(&st.db, "primary_model", PRIMARY_MODEL).await;
    let reader = db::model(&st.db, "secondary_model", SECONDARY_MODEL).await;

    // The writing runs in its own task; a reader that goes away stops it
    // (the job endpoints keep it going instead).
    let (tx, mut rx) = tokio::sync::mpsc::unbounded_channel::<Value>();
    let task = AbortOnDrop(tokio::spawn(run_generation(st, key, writer, reader, body, tx)));
    let stream = async_stream::stream! {
        let _task = task;
        while let Some(v) = rx.recv().await {
            yield event(v);
        }
    };
    Ok(crate::guided_sources::sse(stream))
}

/// Aborts a task when the stream that owns it is dropped.
pub struct AbortOnDrop(pub tokio::task::JoinHandle<()>);

impl Drop for AbortOnDrop {
    fn drop(&mut self) {
        self.0.abort();
    }
}

/// Zuly reads the sources, then Lucas writes; each step is sent to [tx] as
/// the generate stream's events (`compacting`, `compacted`, `delta`, then
/// `essay` or `error`).
pub async fn run_generation(
    st: AppState,
    key: String,
    writer: String,
    reader: String,
    body: GenerateBody,
    tx: tokio::sync::mpsc::UnboundedSender<Value>,
) {
    let send = |v: Value| {
        let _ = tx.send(v);
    };
        // Zuly, one source at a time like the web (rate limits).
        let total = body.sources.len();
        let mut compacted: Vec<(usize, String)> = Vec::new();
        for (i, s) in body.sources.iter().enumerate() {
            if let Some(done) = s.compacted.as_ref().filter(|c| !c.trim().is_empty()) {
                compacted.push((i, done.clone()));
                continue;
            }
            send(json!({ "type": "compacting", "index": i, "total": total }));
            let raw = call_json_values(
                &st.http,
                &key,
                &reader,
                vec![
                    json!({ "role": "system", "content": zuly_system() }),
                    json!({ "role": "user", "content": zuly_message(s) }),
                ],
                0.2,
            )
            .await;
            let content = raw
                .ok()
                .and_then(|r| parse_json_loose(&r))
                .and_then(|v| v.get("compacted_content").and_then(|c| c.as_str()).map(str::to_string))
                .filter(|c| !c.trim().is_empty());
            send(json!({ "type": "compacted", "index": i, "content": content }));
            if let Some(c) = content {
                compacted.push((i, c));
            }
        }
        let sources: Vec<Compacted> = compacted
            .iter()
            .map(|(i, c)| Compacted { source: &body.sources[*i], content: c.clone() })
            .collect();

        // Lucas.
        let messages = vec![
            json!({ "role": "system", "content": LUCAS_PROMPT }),
            json!({ "role": "user", "content": lucas_message(&body, &sources) }),
        ];
        let chunks = match stream_chat(&st.http, &key, &writer, messages, 0.4).await {
            Ok(c) => c,
            Err(e) => {
                tracing::warn!("lucas: {}", e.message);
                send(json!({ "type": "error", "message": "The writer couldn't start. No credits were taken. Try again." }));
                return;
            }
        };
        let mut chunks = std::pin::pin!(chunks);
        let mut raw = String::new();
        let mut shown = 0usize;
        while let Some(chunk) = chunks.next().await {
            match chunk {
                Ok(t) => {
                    raw.push_str(&t);
                    let so_far = essay_so_far(&raw);
                    let count = so_far.chars().count();
                    if count > shown {
                        let added: String = so_far.chars().skip(shown).collect();
                        shown = count;
                        send(json!({ "type": "delta", "text": added }));
                    }
                }
                Err(e) => {
                    tracing::warn!("lucas stream: {}", e.message);
                    send(json!({ "type": "error", "message": "The writer stopped before the essay was finished. No credits were taken." }));
                    return;
                }
            }
        }
        match extract_generation(&raw) {
            Some((essay, bibliography)) if !essay.trim().is_empty() => {
                send(json!({ "type": "essay", "essay": essay, "bibliography": bibliography }));
            }
            _ => send(json!({ "type": "error", "message": "Failed to parse the generated essay. No credits were taken. Try again." })),
        }
}

// ── Step 6: the rubric grade (`/api/rubric/grade`) ─────────────────────────

const GRADER_PROMPT: &str = r#"You are an academic essay grader. You will receive a rubric with grading criteria and a student essay.
Evaluate the essay against each rubric criterion and return ONLY valid JSON with no markdown, no explanation, no extra text.

Respond in exactly this format:
{
  "criteria": [
    {
      "name": "Criterion name (must match the input criterion name exactly)",
      "score": 18,
      "maxPoints": 20,
      "feedback": "One or two sentences of specific, actionable feedback for this criterion."
    }
  ],
  "overallPercentage": 85,
  "summary": "One or two sentences summarising the essay's overall strengths and main area to improve."
}

Rules:
- Evaluate every criterion provided — do not skip any.
- "name" must match the input criterion name exactly.
- "score" is your assessed score for the criterion.
- "maxPoints" is the criterion's maximum possible points (use null if no points were given).
- If no points were specified for a criterion, estimate a 0–10 scale score.
- "overallPercentage" is a single integer (0–100) representing overall essay quality across all criteria.
- Be fair, specific, and academically constructive in feedback."#;

#[derive(Deserialize)]
pub struct GradeBody {
    #[serde(default)]
    pub essay: String,
    #[serde(default)]
    pub criteria: Vec<RubricIn>,
}

/// The grader's user message, as the web builds it.
pub fn grade_message(essay: &str, criteria: &[RubricIn]) -> String {
    let lines = criteria
        .iter()
        .enumerate()
        .map(|(i, c)| {
            let pts = c.points.map(|p| format!(" ({p} pts)")).unwrap_or_default();
            format!("{}. {}{}: {}", i + 1, c.name, pts, c.description)
        })
        .collect::<Vec<_>>()
        .join("\n");
    format!("Rubric Criteria:\n{lines}\n\n---\n\nEssay to Grade:\n{essay}")
}

/// The web's result shape, with numbers made numbers.
pub fn read_grade(v: &Value) -> Value {
    let num = |x: &Value| x.as_f64().or_else(|| x.as_str().and_then(|s| s.trim().parse().ok()));
    let criteria: Vec<Value> = v["criteria"]
        .as_array()
        .map(|a| {
            a.iter()
                .map(|c| {
                    json!({
                        "name": c["name"].as_str().unwrap_or(""),
                        "score": num(&c["score"]).unwrap_or(0.0),
                        "maxPoints": num(&c["maxPoints"]),
                        "feedback": c["feedback"].as_str().unwrap_or(""),
                    })
                })
                .collect()
        })
        .unwrap_or_default();
    json!({
        "criteria": criteria,
        "overallPercentage": num(&v["overallPercentage"]).map(|p| p.round().clamp(0.0, 100.0) as i64).unwrap_or(0),
        "summary": v["summary"].as_str().unwrap_or(""),
    })
}

pub async fn grade(State(st): State<AppState>, _user: AuthedUser, Json(body): Json<GradeBody>) -> Result<Json<Value>, ApiError> {
    let essay = body.essay.trim();
    if essay.is_empty() {
        return Err(ApiError::bad_request("Essay text is required"));
    }
    if body.criteria.is_empty() {
        return Err(ApiError::bad_request("At least one rubric criterion is required"));
    }
    let key = db::openrouter_key(&st.db).await?;
    let model = db::model(&st.db, "secondary_model", SECONDARY_MODEL).await;
    let raw = call_json_values(
        &st.http,
        &key,
        &model,
        vec![
            json!({ "role": "system", "content": GRADER_PROMPT }),
            json!({ "role": "user", "content": grade_message(essay, &body.criteria) }),
        ],
        0.1,
    )
    .await?;
    let v = parse_json_loose(&raw).ok_or_else(|| ApiError::bad_gateway("The grader didn't answer in a form we could read."))?;
    Ok(Json(read_grade(&v)))
}

// ── Step 7: the humanizer (`/api/humanize/stealthgpt`) ─────────────────────
//
// StealthGPT only; Undetectable AI is being dropped. Waits 110s (the web waits
// 150s, but nginx cuts /api/v1 at 120s). The key is the shared
// setting the web reads (`stealthgpt_api_key`).

const STEALTHGPT_URL: &str = "https://www.stealthgpt.ai/api/stealthify";
pub const EDUCATION_LEVELS: [&str; 4] = ["Standard", "High School", "College", "PHD"];
pub const STRENGTHS: [&str; 3] = ["Low", "Medium", "High"];
pub const DETECTORS: [&str; 2] = ["Turnitin", "GPTZero"];

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HumanizeBody {
    #[serde(default)]
    pub prompt: String,
    pub rephrase: Option<bool>,
    #[serde(default)]
    pub education_level: String,
    #[serde(default)]
    pub strength: String,
    #[serde(default)]
    pub detector: String,
}

/// What StealthGPT is sent, as the web's route maps the settings.
pub fn stealth_request(b: &HumanizeBody) -> Value {
    let tone = match b.education_level.as_str() {
        "High School" => "HighSchool",
        "PHD" => "PhD",
        "" => "Standard",
        other => other,
    };
    json!({
        "prompt": b.prompt,
        "rephrase": b.rephrase.unwrap_or(false),
        "tone": tone,
        "mode": if b.strength.is_empty() { "Medium" } else { &b.strength },
        "detector": if b.detector.is_empty() { "GPTZero" } else { &b.detector },
    })
}

pub async fn humanize(State(st): State<AppState>, _user: AuthedUser, Json(body): Json<HumanizeBody>) -> Result<Json<Value>, ApiError> {
    if body.prompt.trim().is_empty() || body.rephrase.is_none() {
        return Err(ApiError::bad_request("Missing required fields for StealthGPT: prompt, rephrase (boolean)"));
    }
    let known = |v: &str, list: &[&str]| v.is_empty() || list.contains(&v);
    if !known(&body.education_level, &EDUCATION_LEVELS) || !known(&body.strength, &STRENGTHS) || !known(&body.detector, &DETECTORS) {
        return Err(ApiError::bad_request("Unknown humanizer setting."));
    }
    let key = db::setting(&st.db, "stealthgpt_api_key")
        .await
        .filter(|k| !k.trim().is_empty())
        .ok_or_else(|| ApiError::bad_gateway("The humanizer isn't available right now."))?;
    let resp = st
        .http
        .post(STEALTHGPT_URL)
        .header("api-token", key)
        .timeout(std::time::Duration::from_secs(110))
        .json(&stealth_request(&body))
        .send()
        .await
        .map_err(|_| ApiError::bad_gateway("StealthGPT didn't answer. Try again."))?;
    let status = resp.status();
    if !status.is_success() {
        let text = resp.text().await.unwrap_or_default();
        tracing::warn!("stealthgpt {status}: {text}");
        return Err(ApiError::bad_gateway(format!("StealthGPT API error: {}", status.as_u16())));
    }
    let data: Value = resp.json().await.map_err(|_| ApiError::bad_gateway("StealthGPT sent an unreadable reply."))?;
    let result = data["result"].as_str().unwrap_or("").trim().to_string();
    if result.is_empty() {
        return Err(ApiError::bad_gateway("StealthGPT returned nothing. Try again."));
    }
    Ok(Json(json!({ "result": result })))
}

// ── Step 8: in-text citations in a new style ───────────────────────────────
//
// The Editor's format changer relays the pages itself; the citations inside
// the text need rewriting. The model only names what to swap, so the app
// can change those spans and keep the student's bold and italics.

const RECITE_PROMPT: &str = r#"You convert the in-text citations of an essay from one citation style to another.

Return ONLY valid JSON, no markdown:
{"replacements":[{"find":"the citation exactly as it appears in the essay","replace":"the same citation in the new style"}]}

Rules:
- Change only in-text citations: parenthetical or narrative citation markers such as "(Smith, 2020)", "Smith (2020)", "(Smith 14)" or "[3]".
- "find" must be copied character for character from the essay, including its brackets and punctuation, so it can be found again.
- "replace" is only the citation in the new style. Never change any other words.
- Use the sources list for authors, years and numbering. For IEEE, number sources in the order they are first cited.
- If the new style needs a page number that is not known, leave the page number out.
- List each distinct citation once. If nothing needs to change, return {"replacements":[]}."#;

const MAX_ESSAY_CHARS: usize = 60_000;

#[derive(Deserialize, Default, Clone)]
#[serde(rename_all = "camelCase")]
pub struct CitedSource {
    #[serde(default)]
    pub author: String,
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub published_year: String,
    #[serde(default)]
    pub publisher: String,
}

#[derive(Deserialize)]
pub struct ReciteBody {
    #[serde(default)]
    pub essay: String,
    #[serde(default)]
    pub from: String,
    #[serde(default)]
    pub to: String,
    #[serde(default)]
    pub sources: Vec<CitedSource>,
}

pub fn recite_message(b: &ReciteBody) -> String {
    let sources = b
        .sources
        .iter()
        .enumerate()
        .map(|(i, s)| {
            let mut line = format!("{}. {}", i + 1, if s.author.trim().is_empty() { "Unknown author" } else { s.author.trim() });
            if !s.title.trim().is_empty() {
                line.push_str(&format!(" — {}", s.title.trim()));
            }
            if !s.published_year.trim().is_empty() {
                line.push_str(&format!(" ({})", s.published_year.trim()));
            }
            if !s.publisher.trim().is_empty() {
                line.push_str(&format!(", {}", s.publisher.trim()));
            }
            line
        })
        .collect::<Vec<_>>()
        .join("\n");
    format!(
        "From: {}\nTo: {}\n\nSources:\n{}\n\nEssay:\n{}",
        b.from,
        b.to,
        if sources.is_empty() { "None listed".to_string() } else { sources },
        b.essay
    )
}

/// The model's swaps that can really be made: each `find` is in the essay,
/// short, and actually changes; duplicates dropped.
pub fn usable_replacements(essay: &str, v: &Value) -> Vec<Value> {
    let mut seen = std::collections::HashSet::new();
    v["replacements"]
        .as_array()
        .map(|a| {
            a.iter()
                .filter_map(|r| {
                    let find = r["find"].as_str()?.to_string();
                    let replace = r["replace"].as_str()?.trim().to_string();
                    let ok = !find.trim().is_empty()
                        && !replace.is_empty()
                        && find.chars().count() <= 200
                        && find != replace
                        && essay.contains(&find)
                        && seen.insert(find.clone());
                    ok.then(|| json!({ "find": find, "replace": replace }))
                })
                .collect()
        })
        .unwrap_or_default()
}

pub async fn recite(State(st): State<AppState>, _user: AuthedUser, Json(body): Json<ReciteBody>) -> Result<Json<Value>, ApiError> {
    const STYLES: [&str; 5] = ["APA", "MLA", "Chicago", "Harvard", "IEEE"];
    if body.essay.trim().is_empty() {
        return Err(ApiError::bad_request("Essay text is required"));
    }
    if body.essay.chars().count() > MAX_ESSAY_CHARS {
        return Err(ApiError::bad_request("That essay is too long to update in one go."));
    }
    if !STYLES.contains(&body.to.as_str()) || !STYLES.contains(&body.from.as_str()) {
        return Err(ApiError::bad_request("Unknown citation style."));
    }
    if body.from == body.to {
        return Ok(Json(json!({ "replacements": [] })));
    }
    let key = db::openrouter_key(&st.db).await?;
    let model = db::model(&st.db, "secondary_model", SECONDARY_MODEL).await;
    let raw = call_json_values(
        &st.http,
        &key,
        &model,
        vec![json!({ "role": "system", "content": RECITE_PROMPT }), json!({ "role": "user", "content": recite_message(&body) })],
        0.1,
    )
    .await?;
    let v = parse_json_loose(&raw).ok_or_else(|| ApiError::bad_gateway("The citations couldn't be read back. Try again."))?;
    Ok(Json(json!({ "replacements": usable_replacements(&body.essay, &v) })))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn body() -> GenerateBody {
        GenerateBody {
            word_count: 1000,
            essay_topic: "The temples of Bagan".into(),
            essay_type: "Informative".into(),
            tone: "Formal Academic".into(),
            citation_style: "APA".into(),
            keywords: String::new(),
            outlines: vec![OutlineIn { kind: "Introduction".into(), title: "Four thousand temples".into(), description: "Open.".into() }],
            rubric: vec![RubricIn { name: "Thesis".into(), points: Some(10.0), description: "Clear.".into() }],
            sources: vec![],
            writing_style: None,
        }
    }

    #[test]
    fn lucas_is_asked_like_the_web() {
        let s = SourceIn { kind: "search".into(), title: "Bagan".into(), publisher: "UNESCO".into(), published_year: "2019".into(), ..Default::default() };
        let m = lucas_message(&body(), &[Compacted { source: &s, content: "Temples.".into() }]);
        assert!(m.starts_with("Word Count: 1000\nEssay Topic: The temples of Bagan\nEssay Type: Informative\nWriting Tone: Formal Academic\nCitation Format: APA\nKeywords: None\n"));
        assert!(m.contains("Imperfect Mode: OFF"));
        assert!(m.contains("1. Thesis (10 pts): Clear."));
        assert!(m.contains("Outlines (1 paragraphs):\nOutline 1 (Introduction): Four thousand temples - Open."));
        assert!(m.ends_with("source 1:\nkind: search\ntitle: Bagan\nPublisher: UNESCO\nAuthor: \nYear: 2019\nContent(compacted): Temples."));
    }

    #[test]
    fn imperfect_mode_brings_the_profile() {
        let mut b = body();
        b.writing_style = Some(WritingStyle { writing_style: "Short.".into(), common_mistakes: vec!["its/it's".into()], ..Default::default() });
        let m = lucas_message(&b, &[]);
        assert!(m.contains("Imperfect Mode: ON"));
        assert!(m.contains("Grammar Usage Style: Not available"));
        assert!(m.contains("Common Mistakes to imitate lightly: its/it's"));
    }

    #[test]
    fn the_essay_shows_while_it_streams() {
        assert_eq!(essay_so_far("{\n  \"essay_content\": \"Rising from"), "Rising from");
        assert_eq!(essay_so_far("{\"essay_content\": \"A \\\"plain\\\"\\nof"), "A \"plain\"\nof");
        assert_eq!(essay_so_far("{\"essay_content\": \"Line\\"), "Line");
        assert_eq!(essay_so_far("{\"essay_content\": \"Done.\",\n  \"bibliography\": \"UNESCO"), "Done.");
        assert_eq!(essay_so_far("{\"essay"), "");
    }

    #[test]
    fn the_result_is_read_even_when_broken() {
        let ok = extract_generation("```json\n{\"essay_content\":\"E\",\"bibliography\":\"B\"}\n```").unwrap();
        assert_eq!(ok, ("E".into(), "B".into()));
        let broken = extract_generation("{\"essay_content\": \"Bagan \\\"rose\\\"\", \"bibliography\": \"UNESCO (2019)\"").unwrap();
        assert_eq!(broken, ("Bagan \"rose\"".into(), "UNESCO (2019)".into()));
        assert!(extract_generation("no essay here").is_none());
    }

    #[test]
    fn zuly_is_asked_like_the_web() {
        let s = SourceIn { kind: "pdf".into(), title: "Pagan".into(), content: "Text".into(), ..Default::default() };
        assert_eq!(zuly_message(&s), "Task: SOURCE_COMPACTION\nSource Type: pdf\nSource Title: Pagan\n\nFull Content:\nText");
        assert!(zuly_system().ends_with("No markdown. No commentary. No extra keys."));
    }

    #[test]
    fn stream_lines_give_their_text() {
        use crate::openrouter::stream_delta;
        assert_eq!(stream_delta("data: {\"choices\":[{\"delta\":{\"content\":\"Hi\"}}]}").as_deref(), Some("Hi"));
        assert_eq!(stream_delta("data: [DONE]"), None);
        assert_eq!(stream_delta(": OPENROUTER PROCESSING"), None);
    }

    #[test]
    fn the_grader_is_asked_and_read_like_the_web() {
        let c = vec![RubricIn { name: "Thesis".into(), points: Some(10.0), description: "Clear.".into() }, RubricIn { name: "Style".into(), points: None, description: "Plain.".into() }];
        assert_eq!(grade_message("Essay.", &c), "Rubric Criteria:\n1. Thesis (10 pts): Clear.\n2. Style: Plain.\n\n---\n\nEssay to Grade:\nEssay.");
        let g = read_grade(&json!({"criteria":[{"name":"Thesis","score":"9","maxPoints":10,"feedback":"Good."},{"name":"Style","score":7,"maxPoints":null}],"overallPercentage":85.6,"summary":"Fine."}));
        assert_eq!(g["criteria"][0]["score"], 9.0);
        assert!(g["criteria"][1]["maxPoints"].is_null());
        assert_eq!(g["overallPercentage"], 86);
        assert_eq!(g["summary"], "Fine.");
    }

    #[test]
    fn stealthgpt_is_asked_like_the_web() {
        let b = HumanizeBody { prompt: "Text".into(), rephrase: Some(true), education_level: "PHD".into(), strength: String::new(), detector: "Turnitin".into() };
        assert_eq!(stealth_request(&b), json!({"prompt":"Text","rephrase":true,"tone":"PhD","mode":"Medium","detector":"Turnitin"}));
        let b = HumanizeBody { prompt: "T".into(), rephrase: Some(false), education_level: "High School".into(), strength: "High".into(), detector: String::new() };
        assert_eq!(stealth_request(&b)["tone"], "HighSchool");
        assert_eq!(stealth_request(&b)["detector"], "GPTZero");
    }

    #[test]
    fn citation_swaps_are_kept_only_when_they_can_be_made() {
        let essay = "Temples rose (Luce, 1969). Later (Aung, 2001) and (Luce, 1969).";
        let v = json!({"replacements":[
            {"find":"(Luce, 1969)","replace":"(Luce 12)"},
            {"find":"(Luce, 1969)","replace":"(Luce 12)"},
            {"find":"(Nobody, 1900)","replace":"(Nobody)"},
            {"find":"(Aung, 2001)","replace":"(Aung, 2001)"},
            {"find":"","replace":"x"}
        ]});
        assert_eq!(usable_replacements(essay, &v), vec![json!({"find":"(Luce, 1969)","replace":"(Luce 12)"})]);
        let m = recite_message(&ReciteBody { essay: "E".into(), from: "APA".into(), to: "MLA".into(), sources: vec![CitedSource { author: "Luce".into(), title: "Old Burma".into(), published_year: "1969".into(), publisher: String::new() }] });
        assert_eq!(m, "From: APA\nTo: MLA\n\nSources:\n1. Luce — Old Burma (1969)\n\nEssay:\nE");
    }
}
