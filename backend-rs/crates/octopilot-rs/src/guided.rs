//! Guided Generation for the phone app — the same agents as OctopilotWeb's
//! Guided Generation, so the web and the app read an assignment the same way.
//!
//! - `POST /v1/guided/analyze`: Hein reads the assignment (text plus up to
//!   three files: photos, PDF, Word, text) and returns its breakdown.
//! - `POST /v1/guided/rubric`: reads a rubric into criteria.
//!
//! Prompts are the web's, word for word (`src/app/api/hein/analyze` and
//! `src/app/api/rubric/parse`). Model and key come from the shared DB.

use std::io::Read;

use axum::extract::State;
use axum::Json;
use base64::Engine;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use crate::auth::AuthedUser;
use crate::error::ApiError;
use crate::openrouter::{call_json_values, parse_json_loose};
use crate::{db, AppState};

/// The web's `getOpenRouterConfig("secondary")`.
const SECONDARY_MODEL: &str = "google/gemini-3-flash-preview";
pub const MAX_FILES: usize = 3;
/// Per file, decoded.
pub const MAX_FILE_BYTES: usize = 10 * 1024 * 1024;
/// Text sent to the model from one Word or text file.
const MAX_FILE_TEXT: usize = 60_000;
/// Request bodies carry files as base64.
pub const BODY_LIMIT: usize = 4 * (MAX_FILES * MAX_FILE_BYTES) / 3 + 1024 * 1024;

const HEIN_PROMPT: &str = r#"You are Hein, an academic assignment analysis agent for OctoPilot AI.
Your job is to analyze the user's assignment instructions along with their selected major and essay type.
If images are attached, read them carefully — they may contain assignment sheets, rubrics, or visual prompts.
You must respond with ONLY valid JSON — no markdown, no explanation, no extra text.

Respond in exactly this JSON format:
{
  "analysis": "A 2-3 sentence summary of what the assignment is asking the student to do",
  "essayTopic": "The main topic/subject identified from the instructions",
  "essayType": "The type of essay (e.g., Informative, Argumentative, Analytical, Persuasive, etc.)",
  "scope": "What the essay should cover — the boundaries and focus area",
  "structure": "The recommended essay structure (e.g., introduction, body paragraphs, and conclusion)"
}"#;

const RUBRIC_PROMPT: &str = r#"You are a rubric parser for an academic essay writing tool.
Read the provided rubric document carefully — it may be an image, PDF text, or plain text.
Extract every grading criterion and return ONLY valid JSON with no markdown, no explanation, no extra text.

Respond in exactly this format:
{
  "criteria": [
    {
      "name": "Criterion name",
      "description": "What the student must do to earn full marks on this criterion",
      "points": 25
    }
  ]
}

Rules:
- Include ALL criteria listed in the rubric.
- "description" should be a concise actionable summary of what is expected.
- Include "points" only if the rubric specifies a numeric value for that criterion. Omit it otherwise.
- If the rubric has performance levels (Excellent/Good/Fair/Poor), summarise the Excellent/full-marks descriptor in "description"."#;

/// A file from the phone: base64 bytes and what they are.
#[derive(Deserialize, Clone)]
pub struct InFile {
    pub name: String,
    pub mime: String,
    pub data: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct AnalyzeBody {
    #[serde(default)]
    pub instructions: String,
    #[serde(default)]
    pub essay_type: String,
    #[serde(default)]
    pub major: String,
    #[serde(default)]
    pub files: Vec<InFile>,
}

#[derive(Serialize, Debug, PartialEq)]
#[serde(rename_all = "camelCase")]
pub struct Analysis {
    pub analysis: String,
    pub essay_topic: String,
    pub essay_type: String,
    pub scope: String,
    pub structure: String,
}

#[derive(Deserialize)]
pub struct RubricBody {
    #[serde(default)]
    pub text: String,
    pub file: Option<InFile>,
}

#[derive(Serialize, Debug, PartialEq)]
pub struct Criterion {
    pub name: String,
    pub description: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub points: Option<f64>,
}

/// One file as content blocks for the model. Photos and PDFs go as they are
/// (the model reads them); Word and text files go as their text.
pub fn file_blocks(f: &InFile) -> Result<Vec<Value>, ApiError> {
    let bytes = base64::engine::general_purpose::STANDARD
        .decode(f.data.trim())
        .map_err(|_| ApiError::bad_request(format!("{} isn't readable.", f.name)))?;
    if bytes.is_empty() {
        return Err(ApiError::bad_request(format!("{} is empty.", f.name)));
    }
    if bytes.len() > MAX_FILE_BYTES {
        return Err(ApiError::bad_request(format!("{} is over 10 MB.", f.name)));
    }
    let mime = f.mime.to_ascii_lowercase();
    let name = f.name.to_ascii_lowercase();
    let b64 = base64::engine::general_purpose::STANDARD.encode(&bytes);
    if mime.starts_with("image/") {
        return Ok(vec![json!({
            "type": "image_url",
            "image_url": { "url": format!("data:{mime};base64,{b64}") },
        })]);
    }
    if mime == "application/pdf" || name.ends_with(".pdf") {
        return Ok(vec![json!({
            "type": "file",
            "file": {
                "filename": f.name,
                "file_data": format!("data:application/pdf;base64,{b64}"),
            },
        })]);
    }
    let text = if name.ends_with(".docx") || mime.contains("wordprocessingml") {
        docx_text(&bytes).ok_or_else(|| ApiError::bad_request(format!("{} isn't a readable Word file.", f.name)))?
    } else if mime.starts_with("text/") || name.ends_with(".txt") || name.ends_with(".md") {
        String::from_utf8_lossy(&bytes).into_owned()
    } else {
        return Err(ApiError::bad_request(format!(
            "{} isn't a photo, PDF, Word or text file.",
            f.name
        )));
    };
    let text: String = text.trim().chars().take(MAX_FILE_TEXT).collect();
    Ok(vec![json!({
        "type": "text",
        "text": format!("Uploaded File ({}):\n{text}", f.name),
    })])
}

/// The paragraphs of a .docx, one per line.
pub fn docx_text(bytes: &[u8]) -> Option<String> {
    let mut zip = zip::ZipArchive::new(std::io::Cursor::new(bytes)).ok()?;
    let mut xml = String::new();
    zip.by_name("word/document.xml").ok()?.read_to_string(&mut xml).ok()?;
    let mut out = String::new();
    let mut rest = xml.as_str();
    while let Some(open) = rest.find('<') {
        let close = rest[open..].find('>')? + open;
        let tag = &rest[open + 1..close];
        if tag.starts_with("w:t") && !tag.starts_with("w:tab") && !tag.ends_with('/') {
            let end = rest[close..].find("</w:t>")? + close;
            out.push_str(&unescape(&rest[close + 1..end]));
            rest = &rest[end..];
            continue;
        }
        if tag == "/w:p" {
            out.push('\n');
        } else if tag.starts_with("w:tab") || tag.starts_with("w:br") {
            out.push(if tag.starts_with("w:tab") { '\t' } else { '\n' });
        }
        rest = &rest[close + 1..];
    }
    let out = out.trim().to_string();
    (!out.is_empty()).then_some(out)
}

fn unescape(s: &str) -> String {
    s.replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&apos;", "'")
        .replace("&amp;", "&")
}

fn text_of(v: &Value, key: &str) -> String {
    v.get(key).and_then(|x| x.as_str()).unwrap_or("").trim().to_string()
}

pub fn parse_analysis(raw: &str) -> Result<Analysis, ApiError> {
    let v = parse_json_loose(raw).ok_or_else(|| ApiError::bad_gateway("Hein's answer wasn't readable."))?;
    let a = Analysis {
        analysis: text_of(&v, "analysis"),
        essay_topic: text_of(&v, "essayTopic"),
        essay_type: text_of(&v, "essayType"),
        scope: text_of(&v, "scope"),
        structure: text_of(&v, "structure"),
    };
    if a.analysis.is_empty() && a.essay_topic.is_empty() {
        return Err(ApiError::bad_gateway("Hein's answer was empty."));
    }
    Ok(a)
}

pub fn parse_criteria(raw: &str) -> Result<Vec<Criterion>, ApiError> {
    let v = parse_json_loose(raw).ok_or_else(|| ApiError::bad_gateway("The rubric answer wasn't readable."))?;
    let rows = v
        .get("criteria")
        .and_then(|c| c.as_array())
        .cloned()
        .or_else(|| v.as_array().cloned())
        .unwrap_or_default();
    Ok(rows
        .iter()
        .filter_map(|r| {
            let name = text_of(r, "name");
            (!name.is_empty()).then(|| Criterion {
                name,
                description: text_of(r, "description"),
                points: r.get("points").and_then(|p| p.as_f64()),
            })
        })
        .collect())
}

pub async fn analyze(
    State(st): State<AppState>,
    _user: AuthedUser,
    Json(body): Json<AnalyzeBody>,
) -> Result<Json<Analysis>, ApiError> {
    let instructions = body.instructions.trim();
    if instructions.is_empty() && body.files.is_empty() {
        return Err(ApiError::bad_request("Add your assignment, or attach it."));
    }
    if body.files.len() > MAX_FILES {
        return Err(ApiError::bad_request("You can attach up to 3 files."));
    }
    let mut blocks = Vec::new();
    for f in &body.files {
        blocks.extend(file_blocks(f)?);
    }
    let text = format!(
        "Major: {}\nEssay Type: {}\n\nAssignment Instructions:\n{}",
        or_unset(&body.major),
        or_unset(&body.essay_type),
        if instructions.is_empty() { "(No text — see attached file(s) above)" } else { instructions },
    );
    blocks.push(json!({ "type": "text", "text": text }));

    let key = db::openrouter_key(&st.db).await?;
    let model = db::model(&st.db, "secondary_model", SECONDARY_MODEL).await;
    let raw = call_json_values(
        &st.http,
        &key,
        &model,
        vec![
            json!({ "role": "system", "content": HEIN_PROMPT }),
            json!({ "role": "user", "content": blocks }),
        ],
        0.3,
    )
    .await?;
    Ok(Json(parse_analysis(&raw)?))
}

pub async fn rubric(
    State(st): State<AppState>,
    _user: AuthedUser,
    Json(body): Json<RubricBody>,
) -> Result<Json<Value>, ApiError> {
    let text = body.text.trim();
    let mut blocks = match &body.file {
        Some(f) => file_blocks(f)?,
        None if !text.is_empty() => Vec::new(),
        None => return Err(ApiError::bad_request("Attach the rubric.")),
    };
    blocks.push(json!({
        "type": "text",
        "text": if text.is_empty() { "Parse the rubric in this file.".to_string() } else { format!("Rubric document:\n\n{text}") },
    }));

    let key = db::openrouter_key(&st.db).await?;
    let model = db::model(&st.db, "secondary_model", SECONDARY_MODEL).await;
    let raw = call_json_values(
        &st.http,
        &key,
        &model,
        vec![
            json!({ "role": "system", "content": RUBRIC_PROMPT }),
            json!({ "role": "user", "content": blocks }),
        ],
        0.1,
    )
    .await?;
    let criteria = parse_criteria(&raw)?;
    if criteria.is_empty() {
        return Err(ApiError::bad_gateway("No criteria were found in that rubric."));
    }
    Ok(Json(json!({ "criteria": criteria })))
}

// ── Lily: outlines ─────────────────────────────────────────────────────────

#[derive(Deserialize, Default)]
#[serde(rename_all = "camelCase")]
pub struct OutlinesBody {
    #[serde(default)]
    pub analysis: String,
    #[serde(default)]
    pub essay_topic: String,
    #[serde(default)]
    pub essay_type: String,
    #[serde(default)]
    pub scope: String,
    #[serde(default)]
    pub structure: String,
    /// `auto` (a whole outline), `single` (one section of a type), `build`
    /// (one section of a type, on the student's own title).
    #[serde(default)]
    pub mode: String,
    #[serde(default)]
    pub requested_type: String,
    #[serde(default)]
    pub custom_title: String,
    pub count: Option<u32>,
    #[serde(default)]
    pub bullets: bool,
}

#[derive(Serialize, Debug, PartialEq)]
pub struct OutlineItem {
    #[serde(rename = "type")]
    pub kind: String,
    pub title: String,
    pub description: String,
    pub bullets: Vec<String>,
}

pub const SECTION_TYPES: [&str; 3] = ["Introduction", "Body Paragraph", "Conclusion"];

/// The web's `getSystemPrompt`, word for word.
pub fn lily_prompt(b: &OutlinesBody) -> String {
    let base = if b.bullets {
        r#"You are Lily, an academic outline generation agent for OctoPilot AI.
You must respond with ONLY valid JSON — no markdown, no explanation, no extra text.

Each outline item must have:
- "type": exactly one of "Introduction", "Body Paragraph", or "Conclusion"
- "title": a specific, descriptive title for this section
- "bullets": an array of 3 to 5 short, concrete bullet points (each a concise phrase, not a full sentence) listing exactly what this paragraph should cover

Respond in exactly this JSON format:
{
  "outlines": [
    { "type": "...", "title": "...", "bullets": ["...", "...", "..."] }
  ]
}"#
    } else {
        r#"You are Lily, an academic outline generation agent for OctoPilot AI.
You must respond with ONLY valid JSON — no markdown, no explanation, no extra text.

Each outline item must have:
- "type": exactly one of "Introduction", "Body Paragraph", or "Conclusion"
- "title": a specific, descriptive title for this section
- "description": 2-3 sentences describing what this section should cover

Respond in exactly this JSON format:
{
  "outlines": [
    { "type": "...", "title": "...", "description": "..." }
  ]
}"#
    };
    match b.mode.as_str() {
        "auto" => {
            let total = b.count.unwrap_or(5).clamp(3, 20);
            let body = (total - 2).max(1);
            let s = if body == 1 { "" } else { "s" };
            format!(
                "{base}\n\nGenerate exactly {total} outline items in this order:\n1. One Introduction\n2. {body} Body Paragraph{s} (each covering a distinct aspect)\n{total}. One Conclusion\n\nThe {total} items must consist of exactly 1 Introduction, {body} Body Paragraph{s}, and 1 Conclusion — in that order.\nMake each section specific, detailed, and directly related to the assignment."
            )
        }
        "build" => format!(
            "{base}\n\nGenerate exactly 1 outline item of type \"{}\".\nThe user wants the section to focus on this topic: \"{}\"\nMake it specific and directly related to both the assignment and the user's requested topic.",
            b.requested_type, b.custom_title
        ),
        "single" => format!(
            "{base}\n\nGenerate exactly 1 outline item of type \"{}\".\nMake it specific, detailed, and directly related to the assignment.",
            b.requested_type
        ),
        _ => base.to_string(),
    }
}

pub fn lily_message(b: &OutlinesBody) -> String {
    format!(
        "Essay Topic: {}\nEssay Type: {}\nScope: {}\nStructure: {}\n\nAssignment Analysis:\n{}",
        or_unset(&b.essay_topic),
        or_unset(&b.essay_type),
        or_unset(&b.scope),
        or_unset(&b.structure),
        if b.analysis.trim().is_empty() { "No analysis available" } else { b.analysis.trim() },
    )
}

pub fn parse_outlines(raw: &str) -> Result<Vec<OutlineItem>, ApiError> {
    let v = parse_json_loose(raw).ok_or_else(|| ApiError::bad_gateway("Lily's answer wasn't readable."))?;
    let rows = v
        .get("outlines")
        .and_then(|o| o.as_array())
        .cloned()
        .or_else(|| v.as_array().cloned())
        .unwrap_or_default();
    Ok(rows
        .iter()
        .filter_map(|r| {
            let title = text_of(r, "title");
            if title.is_empty() {
                return None;
            }
            let kind = text_of(r, "type");
            Some(OutlineItem {
                kind: if SECTION_TYPES.contains(&kind.as_str()) { kind } else { "Body Paragraph".into() },
                title,
                description: text_of(r, "description"),
                bullets: r
                    .get("bullets")
                    .and_then(|b| b.as_array())
                    .map(|a| {
                        a.iter()
                            .filter_map(|x| x.as_str().map(str::trim).filter(|s| !s.is_empty()).map(String::from))
                            .collect()
                    })
                    .unwrap_or_default(),
            })
        })
        .collect())
}

pub async fn outlines(
    State(st): State<AppState>,
    _user: AuthedUser,
    Json(body): Json<OutlinesBody>,
) -> Result<Json<Value>, ApiError> {
    if !matches!(body.mode.as_str(), "auto" | "single" | "build") {
        return Err(ApiError::bad_request("Unknown outline mode."));
    }
    if body.mode != "auto" && !SECTION_TYPES.contains(&body.requested_type.as_str()) {
        return Err(ApiError::bad_request("Pick Introduction, Body Paragraph or Conclusion."));
    }
    if body.mode == "build" && body.custom_title.trim().is_empty() {
        return Err(ApiError::bad_request("Give the section a title."));
    }
    let key = db::openrouter_key(&st.db).await?;
    let model = db::model(&st.db, "secondary_model", SECONDARY_MODEL).await;
    let raw = call_json_values(
        &st.http,
        &key,
        &model,
        vec![
            json!({ "role": "system", "content": lily_prompt(&body) }),
            json!({ "role": "user", "content": lily_message(&body) }),
        ],
        0.5,
    )
    .await?;
    let items = parse_outlines(&raw)?;
    if items.is_empty() {
        return Err(ApiError::bad_gateway("Lily didn't come up with an outline. Try again."));
    }
    Ok(Json(json!({ "outlines": items })))
}

fn or_unset(s: &str) -> &str {
    if s.trim().is_empty() { "Not specified" } else { s.trim() }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn ok<T>(r: Result<T, ApiError>) -> T {
        match r {
            Ok(v) => v,
            Err(e) => panic!("{}", e.message),
        }
    }

    fn file(name: &str, mime: &str, bytes: &[u8]) -> InFile {
        InFile {
            name: name.into(),
            mime: mime.into(),
            data: base64::engine::general_purpose::STANDARD.encode(bytes),
        }
    }

    #[test]
    fn photos_and_pdfs_go_as_they_are() {
        let img = ok(file_blocks(&file("sheet.jpg", "image/jpeg", b"\xff\xd8jpeg")));
        assert_eq!(img[0]["type"], "image_url");
        assert!(img[0]["image_url"]["url"].as_str().unwrap().starts_with("data:image/jpeg;base64,"));
        let pdf = ok(file_blocks(&file("brief.pdf", "application/octet-stream", b"%PDF-1.4")));
        assert_eq!(pdf[0]["type"], "file");
        assert_eq!(pdf[0]["file"]["filename"], "brief.pdf");
    }

    #[test]
    fn text_files_go_as_text() {
        let t = ok(file_blocks(&file("notes.md", "text/markdown", b"# Write about Bagan")));
        assert_eq!(t[0]["text"], "Uploaded File (notes.md):\n# Write about Bagan");
    }

    #[test]
    fn other_files_say_why() {
        let e = file_blocks(&file("song.mp3", "audio/mpeg", b"ID3")).err().unwrap();
        assert!(e.message.contains("isn't a photo, PDF, Word or text file"));
        let e = file_blocks(&InFile { name: "x.txt".into(), mime: "text/plain".into(), data: "%%%".into() })
            .err()
            .unwrap();
        assert!(e.message.contains("isn't readable"));
    }

    #[test]
    fn word_files_give_their_paragraphs() {
        let mut buf = std::io::Cursor::new(Vec::new());
        {
            let mut z = zip::ZipWriter::new(&mut buf);
            z.start_file("word/document.xml", zip::write::SimpleFileOptions::default()).unwrap();
            std::io::Write::write_all(
                &mut z,
                br#"<w:document><w:body><w:p><w:r><w:t>Essay on Bagan</w:t></w:r></w:p><w:p><w:r><w:t xml:space="preserve">1,500 words &amp; APA</w:t></w:r></w:p></w:body></w:document>"#,
            )
            .unwrap();
            z.finish().unwrap();
        }
        assert_eq!(docx_text(buf.get_ref()).unwrap(), "Essay on Bagan\n1,500 words & APA");
        assert!(docx_text(b"not a zip").is_none());
    }

    #[test]
    fn analysis_reads_fenced_json() {
        let a = ok(parse_analysis(
            "```json\n{\"analysis\":\"Explain Bagan.\",\"essayTopic\":\"Bagan\",\"essayType\":\"Informative\",\"scope\":\"Temples\",\"structure\":\"Five paragraphs\"}\n```",
        ));
        assert_eq!(a.essay_topic, "Bagan");
        assert_eq!(a.essay_type, "Informative");
        assert!(parse_analysis("{}").is_err());
    }

    #[test]
    fn lily_prompts_follow_the_web() {
        let auto = OutlinesBody { mode: "auto".into(), ..Default::default() };
        let p = lily_prompt(&auto);
        assert!(p.contains("Generate exactly 5 outline items"));
        assert!(p.contains("3 Body Paragraphs (each covering a distinct aspect)"));
        assert!(p.contains("\"description\": 2-3 sentences"));
        let three = OutlinesBody { mode: "auto".into(), count: Some(1), ..Default::default() };
        assert!(lily_prompt(&three).contains("1 Body Paragraph (each"));
        let build = OutlinesBody {
            mode: "build".into(),
            requested_type: "Conclusion".into(),
            custom_title: "Bagan today".into(),
            bullets: true,
            ..Default::default()
        };
        let p = lily_prompt(&build);
        assert!(p.contains("of type \"Conclusion\""));
        assert!(p.contains("focus on this topic: \"Bagan today\""));
        assert!(p.contains("\"bullets\": an array"));
        assert!(lily_message(&auto).contains("Essay Topic: Not specified"));
    }

    #[test]
    fn outlines_keep_known_types_only() {
        let o = ok(parse_outlines(
            r#"{"outlines":[{"type":"Introduction","title":"Hook","description":"Open."},{"type":"Chapter","title":"Kings","bullets":["Anawrahta"," ",3]},{"type":"Conclusion","title":""}]}"#,
        ));
        assert_eq!(o.len(), 2);
        assert_eq!(o[1].kind, "Body Paragraph");
        assert_eq!(o[1].bullets, vec!["Anawrahta".to_string()]);
    }

    #[test]
    fn criteria_keep_points_only_when_given() {
        let c = ok(parse_criteria(
            r#"{"criteria":[{"name":"Thesis","description":"Clear claim","points":25},{"name":"Sources","description":"Five"},{"description":"no name"}]}"#,
        ));
        assert_eq!(c.len(), 2);
        assert_eq!(c[0].points, Some(25.0));
        assert_eq!(c[1].points, None);
    }
}
