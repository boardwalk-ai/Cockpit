//! Guided Slide Generation (phone): the plan and the speaker's script, before
//! OctoSlides builds the deck.
//!
//! - `POST /v1/guided/slides/plan`: a slide plan (title, content, layout per
//!   slide) for the whole deck, or one slide (slide-by-slide, or a rewrite).
//! - `POST /v1/guided/slides/scripts`: what to say on each slide and the
//!   transition into it, for the whole deck or one slide.
//!
//! The deck itself is built by octoslides-api from the approved plan (the app
//! sends it as the deck's request), so it is designed exactly as any other.
//! Like Lily's outlines, these steps take no credits.

use axum::extract::State;
use axum::Json;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use crate::auth::AuthedUser;
use crate::error::ApiError;
use crate::openrouter::{call_json_values, parse_json_loose};
use crate::{db, AppState};

const MODEL: &str = "google/gemini-3-flash-preview";
pub const MAX_SLIDES: usize = 20;
const MAX_PROMPT: usize = 8_000;

/// The layouts a slide can ask for (the app shows the same list).
pub const DIRECTIONS: [&str; 8] = ["Title", "Bullets", "Big number", "Image + text", "Timeline", "Compare", "Chart", "Quote"];
/// The transitions OctoSlides can apply (motion.json), as the app names them.
pub const TRANSITIONS: [&str; 8] = ["Fade", "Push", "Wipe", "Cover", "Zoom", "Dissolve", "Morph", "None"];
pub const TONES: [&str; 3] = ["Friendly", "Formal", "Energetic"];

#[derive(Deserialize, Serialize, Clone, Debug, PartialEq, Default)]
pub struct PlannedSlide {
    #[serde(default)]
    pub title: String,
    #[serde(default)]
    pub content: String,
    #[serde(default)]
    pub direction: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlanBody {
    /// What the deck is about (the user's request).
    pub prompt: String,
    /// "auto" = the whole deck; "single" = one slide at [at].
    #[serde(default = "auto")]
    pub mode: String,
    #[serde(default)]
    pub count: Option<usize>,
    /// The plan so far, for context (and the slide being redone).
    #[serde(default)]
    pub slides: Vec<PlannedSlide>,
    /// Where the one slide goes (single).
    #[serde(default)]
    pub at: Option<usize>,
    /// What the one slide should be about (slide-by-slide), if the user said.
    #[serde(default)]
    pub topic: String,
}

fn auto() -> String {
    "auto".into()
}

fn clip(s: &str, n: usize) -> String {
    s.trim().chars().take(n).collect()
}

fn direction_of(s: &str) -> String {
    DIRECTIONS.iter().find(|d| d.eq_ignore_ascii_case(s.trim())).unwrap_or(&"Bullets").to_string()
}

fn transition_of(s: &str) -> String {
    TRANSITIONS.iter().find(|d| d.eq_ignore_ascii_case(s.trim())).unwrap_or(&"Fade").to_string()
}

fn plan_lines(slides: &[PlannedSlide]) -> String {
    slides
        .iter()
        .enumerate()
        .map(|(i, s)| format!("{}. {} [{}] {}", i + 1, s.title.trim(), s.direction.trim(), clip(&s.content, 300)))
        .collect::<Vec<_>>()
        .join("\n")
}

pub fn plan_prompt(b: &PlanBody) -> String {
    let base = format!(
        r#"You are Iris, a presentation planner for OctoPilot AI. You plan student presentations slide by slide before a designer builds them.
You must respond with ONLY valid JSON — no markdown, no explanation, no extra text.

Each slide must have:
- "title": a short, specific slide title (at most 8 words)
- "content": what the slide shows, in 1-3 short sentences: the key point, and the facts, numbers or examples on it. Never invent statistics, quotes or sources; describe what to show instead.
- "direction": the layout, exactly one of {}

Respond in exactly this JSON format:
{{ "slides": [ {{ "title": "...", "content": "...", "direction": "..." }} ] }}"#,
        DIRECTIONS.iter().map(|d| format!("\"{d}\"")).collect::<Vec<_>>().join(", ")
    );
    if b.mode == "single" {
        let at = b.at.unwrap_or(b.slides.len()) + 1;
        let about = if b.topic.trim().is_empty() {
            "Make it the slide that best fits this place in the deck.".to_string()
        } else {
            format!("The user wants it to be about: \"{}\".", clip(&b.topic, 300))
        };
        return format!("{base}\n\nGenerate exactly 1 slide, for position {at} in the deck. {about}\nIt must fit with the slides around it and not repeat them.");
    }
    let n = b.count.unwrap_or(8).clamp(3, MAX_SLIDES);
    format!(
        "{base}\n\nGenerate exactly {n} slides, in presentation order: a title slide first, then the body, then a closing slide (a summary, a question to the audience, or sources when the deck uses them).\nVary the layouts; use \"Title\" only for the first slide and section openers."
    )
}

pub fn plan_message(b: &PlanBody) -> String {
    let mut m = format!("The presentation:\n{}", clip(&b.prompt, MAX_PROMPT));
    if !b.slides.is_empty() {
        m.push_str(&format!("\n\nThe plan so far:\n{}", plan_lines(&b.slides)));
    }
    m
}

pub fn parse_plan(raw: &str) -> Result<Vec<PlannedSlide>, ApiError> {
    let v = parse_json_loose(raw).ok_or_else(|| ApiError::bad_gateway("The plan wasn't readable. Try again."))?;
    let rows = v.get("slides").and_then(Value::as_array).cloned().or_else(|| v.as_array().cloned()).unwrap_or_default();
    Ok(rows
        .iter()
        .filter_map(|r| {
            let title = clip(r.get("title").and_then(Value::as_str).unwrap_or(""), 120);
            if title.is_empty() {
                return None;
            }
            Some(PlannedSlide {
                title,
                content: clip(r.get("content").and_then(Value::as_str).unwrap_or(""), 800),
                direction: direction_of(r.get("direction").and_then(Value::as_str).unwrap_or("")),
            })
        })
        .take(MAX_SLIDES)
        .collect())
}

pub async fn plan(State(st): State<AppState>, _user: AuthedUser, Json(body): Json<PlanBody>) -> Result<Json<Value>, ApiError> {
    if body.prompt.trim().is_empty() {
        return Err(ApiError::bad_request("Say what the presentation is about."));
    }
    if !matches!(body.mode.as_str(), "auto" | "single") {
        return Err(ApiError::bad_request("Unknown plan mode."));
    }
    if body.mode == "single" && body.slides.len() >= MAX_SLIDES && body.at.is_none() {
        return Err(ApiError::bad_request(format!("A deck can have up to {MAX_SLIDES} slides.")));
    }
    let key = db::openrouter_key(&st.db).await?;
    let model = db::model(&st.db, "secondary_model", MODEL).await;
    let raw = call_json_values(
        &st.http,
        &key,
        &model,
        vec![json!({ "role": "system", "content": plan_prompt(&body) }), json!({ "role": "user", "content": plan_message(&body) })],
        0.6,
    )
    .await?;
    let mut slides = parse_plan(&raw)?;
    if body.mode == "single" {
        slides.truncate(1);
    }
    if slides.is_empty() {
        return Err(ApiError::bad_gateway("No plan came back. Try again."));
    }
    Ok(Json(json!({ "slides": slides })))
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ScriptsBody {
    pub prompt: String,
    pub slides: Vec<PlannedSlide>,
    #[serde(default)]
    pub tone: String,
    /// Only this slide (0-based); otherwise every slide.
    #[serde(default)]
    pub only: Option<usize>,
    /// For one slide: "shorter", "longer", or a fresh take.
    #[serde(default)]
    pub length: String,
    /// The slide's script now (for shorter/longer).
    #[serde(default)]
    pub current: String,
}

#[derive(Serialize, Debug, PartialEq)]
pub struct Script {
    pub script: String,
    pub transition: String,
}

fn tone_of(s: &str) -> &'static str {
    TONES.iter().find(|t| t.eq_ignore_ascii_case(s.trim())).copied().unwrap_or("Friendly")
}

pub fn scripts_prompt(b: &ScriptsBody) -> String {
    let tone = match tone_of(&b.tone) {
        "Formal" => "formal and precise, like a strong academic talk",
        "Energetic" => "energetic and lively, with short punchy sentences",
        _ => "friendly and natural, like a confident student talking to classmates",
    };
    let base = format!(
        r#"You are Iris, a presentation coach for OctoPilot AI. You write what the speaker says on each slide, and pick how each slide comes in.
You must respond with ONLY valid JSON — no markdown, no explanation, no extra text.

For each slide:
- "script": the words the speaker says, in the first person, {tone}. About 60-110 words for a content slide, 25-50 for the title and closing slides. Spoken language: no bullet points, no stage directions, no headings. Never invent statistics, quotes or sources that are not in the slide's content.
- "transition": how the slide comes in, exactly one of {}. Keep one calm default for the deck (usually "Fade" or "Push"); use "Morph" only when a slide continues the previous one's picture or number, "Zoom" for a big reveal; at most two kinds besides the default. The first slide's transition is "Fade".

Respond in exactly this JSON format:
{{ "scripts": [ {{ "script": "...", "transition": "..." }} ] }}"#,
        TRANSITIONS.iter().map(|d| format!("\"{d}\"")).collect::<Vec<_>>().join(", ")
    );
    match b.only {
        Some(i) => {
            let n = i + 1;
            let how = match b.length.as_str() {
                "shorter" => format!("Make it clearly shorter (about half) than the current script, keeping its best lines:\n\"{}\"", clip(&b.current, 1500)),
                "longer" => format!("Make it clearly longer (about half again) than the current script, adding an example or a link to the next slide:\n\"{}\"", clip(&b.current, 1500)),
                _ => "Write a fresh take.".into(),
            };
            format!("{base}\n\nWrite exactly 1 script, for slide {n} only. {how}")
        }
        None => format!("{base}\n\nWrite exactly {} scripts, one per slide, in order. Let each script lead into the next slide.", b.slides.len()),
    }
}

pub fn scripts_message(b: &ScriptsBody) -> String {
    format!("The presentation:\n{}\n\nThe slides:\n{}", clip(&b.prompt, MAX_PROMPT), plan_lines(&b.slides))
}

pub fn parse_scripts(raw: &str, want: usize) -> Result<Vec<Script>, ApiError> {
    let v = parse_json_loose(raw).ok_or_else(|| ApiError::bad_gateway("The scripts weren't readable. Try again."))?;
    let rows = v.get("scripts").and_then(Value::as_array).cloned().or_else(|| v.as_array().cloned()).unwrap_or_default();
    let out: Vec<Script> = rows
        .iter()
        .take(want)
        .map(|r| Script {
            script: clip(r.get("script").and_then(Value::as_str).unwrap_or(""), 1500),
            transition: transition_of(r.get("transition").and_then(Value::as_str).unwrap_or("")),
        })
        .collect();
    if out.len() < want || out.iter().any(|s| s.script.is_empty()) {
        return Err(ApiError::bad_gateway("Some scripts came back empty. Try again."));
    }
    Ok(out)
}

pub async fn scripts(State(st): State<AppState>, _user: AuthedUser, Json(body): Json<ScriptsBody>) -> Result<Json<Value>, ApiError> {
    if body.slides.is_empty() {
        return Err(ApiError::bad_request("Plan the slides first."));
    }
    if body.slides.len() > MAX_SLIDES {
        return Err(ApiError::bad_request(format!("A deck can have up to {MAX_SLIDES} slides.")));
    }
    if body.only.is_some_and(|i| i >= body.slides.len()) {
        return Err(ApiError::bad_request("That slide isn't in the plan."));
    }
    let want = if body.only.is_some() { 1 } else { body.slides.len() };
    let key = db::openrouter_key(&st.db).await?;
    let model = db::model(&st.db, "secondary_model", MODEL).await;
    let raw = call_json_values(
        &st.http,
        &key,
        &model,
        vec![json!({ "role": "system", "content": scripts_prompt(&body) }), json!({ "role": "user", "content": scripts_message(&body) })],
        0.7,
    )
    .await?;
    let mut out = parse_scripts(&raw, want)?;
    if matches!(body.only, None | Some(0)) {
        // the first slide simply appears
        out[0].transition = "Fade".into();
    }
    Ok(Json(json!({ "scripts": out })))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn body(mode: &str) -> PlanBody {
        PlanBody { prompt: "Bagan for history class".into(), mode: mode.into(), count: Some(50), slides: vec![], at: None, topic: String::new() }
    }

    #[test]
    fn whole_plans_ask_for_a_bounded_count() {
        let p = plan_prompt(&body("auto"));
        assert!(p.contains("Generate exactly 20 slides"));
        assert!(p.contains("\"Big number\""));
        let p = plan_prompt(&PlanBody { count: Some(1), ..body("auto") });
        assert!(p.contains("Generate exactly 3 slides"));
    }

    #[test]
    fn one_slide_knows_its_place_and_topic() {
        let b = PlanBody {
            at: Some(2),
            topic: "the 2016 earthquake".into(),
            slides: vec![PlannedSlide { title: "Bagan".into(), content: "Title".into(), direction: "Title".into() }],
            ..body("single")
        };
        let p = plan_prompt(&b);
        assert!(p.contains("position 3"));
        assert!(p.contains("the 2016 earthquake"));
        assert!(plan_message(&b).contains("1. Bagan [Title] Title"));
    }

    #[test]
    fn plans_are_read_loosely_and_layouts_kept_to_the_list() {
        let s = parse_plan("```json\n{\"slides\":[{\"title\":\"Bagan\",\"content\":\"A city of temples.\",\"direction\":\"title\"},{\"title\":\"\",\"content\":\"x\"},{\"title\":\"Temples\",\"content\":\"10,000 built.\",\"direction\":\"Pie chart\"}]}\n```").unwrap();
        assert_eq!(s.len(), 2);
        assert_eq!(s[0].direction, "Title");
        assert_eq!(s[1].direction, "Bullets");
        assert!(parse_plan("nope").is_err());
    }

    #[test]
    fn scripts_come_back_one_per_slide() {
        let s = parse_scripts("{\"scripts\":[{\"script\":\"Hello.\",\"transition\":\"push\"},{\"script\":\"Next.\",\"transition\":\"spin\"}]}", 2).unwrap();
        assert_eq!(s[0].transition, "Push");
        assert_eq!(s[1].transition, "Fade");
        assert!(parse_scripts("{\"scripts\":[{\"script\":\"Hello.\"}]}", 2).is_err());
        assert!(parse_scripts("{\"scripts\":[{\"script\":\"\"}]}", 1).is_err());
    }

    #[test]
    fn one_script_can_be_shorter_or_longer() {
        let b = ScriptsBody {
            prompt: "Bagan".into(),
            slides: vec![PlannedSlide::default(), PlannedSlide::default()],
            tone: "formal".into(),
            only: Some(1),
            length: "shorter".into(),
            current: "Over two hundred years…".into(),
        };
        let p = scripts_prompt(&b);
        assert!(p.contains("for slide 2 only"));
        assert!(p.contains("clearly shorter"));
        assert!(p.contains("Over two hundred years"));
        assert!(p.contains("formal and precise"));
    }
}
