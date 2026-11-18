//! The designer's tools, ported one for one from the web (same names,
//! descriptions and parameters), so the model works the same in the app and on
//! octopilotai.app. They mirror what the pptx skill does in a terminal: write a
//! pptxgenjs script, run it, validate, read the text back, look at the slides.

use std::sync::Arc;
use std::time::Duration;

use serde_json::{json, Value};
use sha2::{Digest, Sha256};

use crate::runs::{Run, Status};
use crate::sandbox::Limits;
use crate::{attachments, images, llm, memory, prompt, rag, safe_fetch, stamp, workspace, AppState};

const MAX_RENDER_IMAGES: usize = 8;
/// 13.333in x 100dpi = 1333px wide slides, as the web renders them.
const RENDER_DPI: &str = "100";
const MAX_GENERATED_IMAGES: i32 = 6;
const PAGE_CHARS: usize = 24_000;
const OPENVERSE: &str = "https://api.openverse.org/v1/images/";

pub struct ToolOutput {
    pub ok: bool,
    pub content: String,
    /// (label, data URL) shown to the model after the tool results.
    pub images: Vec<(String, String)>,
    pub summary: String,
}

fn ok(content: impl Into<String>, summary: impl Into<String>) -> ToolOutput {
    ToolOutput { ok: true, content: content.into(), images: vec![], summary: summary.into() }
}
fn fail(error: &str, summary: impl Into<String>) -> ToolOutput {
    ToolOutput { ok: false, content: json!({ "error": error }).to_string(), images: vec![], summary: summary.into() }
}

fn s(args: &Value, key: &str) -> Result<String, String> {
    args[key].as_str().filter(|v| !v.trim().is_empty()).map(str::to_string).ok_or_else(|| format!("\"{key}\" is required."))
}

fn safe_name(raw: &Value, fallback: &str) -> String {
    let base: String = raw.as_str().unwrap_or("").to_lowercase().chars().map(|c| if c.is_ascii_alphanumeric() || c == '_' || c == '-' { c } else { '-' }).collect();
    let base = base.trim_matches('-').chars().take(40).collect::<String>();
    if base.is_empty() { fallback.to_string() } else { base }
}

fn tool(name: &str, description: &str, parameters: Value) -> Value {
    json!({ "type": "function", "function": { "name": name, "description": description, "parameters": parameters } })
}

fn obj(props: Value, required: &[&str]) -> Value {
    json!({ "type": "object", "additionalProperties": false, "required": required, "properties": props })
}

/// The tools, as OpenRouter takes them.
pub fn specs() -> Vec<Value> {
    let predicates = memory::PREDICATES.iter().map(|(p, _)| *p).collect::<Vec<_>>();
    let predicate_help = memory::PREDICATES.iter().map(|(p, d)| format!("{p} = {d}")).collect::<Vec<_>>().join("; ");
    vec![
        tool("write_file", "Create or overwrite a text file in the deck workspace (e.g. build.js, theme.json). The workspace is the current directory of every script run. Write the WHOLE file each time.",
            obj(json!({ "path": { "type": "string", "description": "Relative path, e.g. build.js" }, "content": { "type": "string" } }), &["path", "content"])),
        tool("edit_file", "Change part of a text file in the workspace: replaces the exact text `old` with `new`. `old` must occur exactly once (include enough surrounding lines to make it unique) unless all is true. Much cheaper than rewriting build.js with write_file for small fixes.",
            obj(json!({ "path": { "type": "string" }, "old": { "type": "string" }, "new": { "type": "string" }, "all": { "type": "boolean", "description": "Replace every occurrence" } }), &["path", "old", "new"])),
        tool("read_file", "Read a text file from the deck workspace.", obj(json!({ "path": { "type": "string" } }), &["path"])),
        tool("list_files", "List every file in the deck workspace with its size.", obj(json!({}), &[])),
        tool("run_script", "Run a Node.js script from the workspace in the sandbox (no network; pptxgenjs, sharp, react, react-dom, react-icons, lucide-static are installed). The script must write the deck to out/deck.pptx and should call applyTheme afterwards. After the script, the sandbox applies edits.json (the user's manual text edits) and motion.json (transitions/animations); warnings from that step appear in stderr. Returns exit code, stdout and stderr.",
            obj(json!({ "path": { "type": "string", "description": "Defaults to build.js" } }), &[])),
        tool("validate_deck", "Run the pptx skill's validator on out/deck.pptx: schema, relationships, content types, chart and slide checks that PowerPoint would refuse or repair. Each failure names its fix. Fix problems in build.js, never by editing the zip.", obj(json!({}), &[])),
        tool("deck_text", "Dump every slide's text, tables, chart data and speaker notes as markdown (content QA: missing text, typos, order, leftover placeholders).", obj(json!({}), &[])),
        tool("render_slides", "Render out/deck.pptx with LibreOffice and SHOW you the slides as images (visual QA). Pass the slide numbers to look at (max 8 per call); omit to see the first 8. Look for overflow, overlaps, cramped or uneven spacing, low contrast, misalignment, titles drifting between slides.",
            obj(json!({ "slides": { "type": "array", "items": { "type": "integer", "minimum": 1 } } }), &[])),
        tool("critique_slides", "Get a second opinion from a separate design critic on the latest render (call render_slides first). Returns a 1-10 score and concrete problems/fixes per slide. Use once after your own review and fixes; fix every slide that scores below 7, then re-render those slides.",
            obj(json!({ "slides": { "type": "array", "items": { "type": "integer", "minimum": 1 }, "description": "Slides to review (default all, max 16)" }, "focus": { "type": "string", "description": "Optional: what the critic should pay extra attention to" } }), &[])),
        tool("search_images", "Search openly licensed photos (Openverse: Flickr, Wikimedia and others; licenses allow commercial use and modification). Shows you small previews. Then call fetch_image with the result's id to download one; its credit is recorded for you. Use short, concrete, visual queries of 1-3 words (\"compost\", \"rice terraces\"), not abstractions (\"growth\"); every word must match.",
            obj(json!({ "query": { "type": "string" }, "orientation": { "type": "string", "enum": ["landscape", "portrait", "square", "any"] }, "count": { "type": "integer", "minimum": 1, "maximum": 8, "description": "Previews to show (default 6)" } }), &["query"])),
        tool("fetch_image", "Download an image into assets/ so the build script can embed it (the sandbox itself has no network). Pass search_id (a search_images result) or a url the user gave you. Returns the saved path, pixel size and, for search results, the credit line you must put in that slide's speaker notes.",
            obj(json!({ "search_id": { "type": "string", "description": "id from search_images" }, "url": { "type": "string", "description": "https image URL the user provided" }, "name": { "type": "string", "description": "File name without extension, e.g. hero" } }), &["name"])),
        tool("generate_image", &format!("Generate an image with an image model and save it to assets/ (max {MAX_GENERATED_IMAGES} per deck). Good for abstract backgrounds, textures, conceptual illustrations and scenes no stock photo shows. Never for logos, real people, charts, or anything containing text (models misspell). Describe subject, style, palette (use the deck's hex colors), lighting and empty space for text."),
            obj(json!({ "prompt": { "type": "string" }, "name": { "type": "string", "description": "File name without extension, e.g. cover-bg" }, "aspect_ratio": { "type": "string", "enum": ["16:9", "4:3", "1:1", "3:4", "9:16"] } }), &["prompt", "name"])),
        tool("refresh_deck", "Re-apply motion.json and edits.json to the current out/deck.pptx without re-running build.js (use after changing only motion.json or edits.json). Validate again afterwards.", obj(json!({}), &[])),
        tool("list_my_documents", "List the user's saved Octopilot documents (essays and drafts from Ghostwriter / Writing Chamber) with word and source counts. Use when the user wants a deck from their own work, mentions their essay/paper/research, or attached a document.", obj(json!({}), &[])),
        tool("search_document", "Search the user's saved documents (essay text and the sources they cite) and get back only the passages that answer your query, with source titles and URLs for citations. Much cheaper than reading a whole document: use it for each slide's facts, numbers and quotes. Pass id to search one document; kind to search only the essay text or only its sources.",
            obj(json!({ "query": { "type": "string", "description": "What you need, in plain words (e.g. 'cost of running a compost program')" }, "id": { "type": "string", "description": "Document id from list_my_documents (optional)" }, "kind": { "type": "string", "enum": ["text", "source", "all"] }, "limit": { "type": "integer", "minimum": 1, "maximum": 10 } }), &["query"])),
        tool("read_document", &format!("Read one of the user's documents. part \"text\" = the essay text (paged, {PAGE_CHARS} chars per call, use offset), \"outline\" = section outline, \"sources\" = the sources it cites (title, url, excerpt). Take facts, numbers and quotes from here; do not invent any. Put citations in the speaker notes of the slides that use them."),
            obj(json!({ "id": { "type": "string" }, "part": { "type": "string", "enum": ["text", "outline", "sources"] }, "offset": { "type": "integer", "minimum": 0 } }), &["id", "part"])),
        tool("list_uploaded_files", "List the PDF, Word, text, and image files attached to this deck request.", obj(json!({}), &[])),
        tool("read_uploaded_file", "Read extracted text from one uploaded source. Use offset to page through long files. For an image, also returns the image for visual understanding.",
            obj(json!({ "file": { "type": "integer", "minimum": 1, "maximum": 3 }, "offset": { "type": "integer", "minimum": 0 } }), &["file"])),
        tool("search_uploaded_files", "Search only the files uploaded for this deck. Results are scoped to this user and run.", obj(json!({ "query": { "type": "string" } }), &["query"])),
        tool("remember", &format!("Store one durable fact about the USER (not about this deck) so future decks get it right without asking: their brand color, school, preferred tone, things they want or never want. Only what they said or clearly showed (e.g. they shortened every title by hand). One fact per call; a new value replaces the old one. Predicates: {predicate_help}."),
            obj(json!({ "predicate": { "type": "string", "enum": predicates }, "object": { "type": "string", "description": "The value, short: 'EF4444', 'dark', 'Yangon University', 'stock photos of handshakes'" }, "polarity": { "type": "integer", "enum": [1, -1], "description": "-1 when it is a 'not' (rarely needed: prefer 'avoid')" }, "note": { "type": "string", "description": "Optional context, e.g. 'said on the composting deck'" } }), &["predicate", "object"])),
        tool("forget", "Drop a remembered fact about the user when they say it no longer holds (and there is no new value to remember instead).",
            obj(json!({ "predicate": { "type": "string", "enum": predicates }, "object": { "type": "string", "description": "For prefer / avoid / brand_color / font: which one" } }), &["predicate"])),
        tool("outline_deck", "Announce the deck's plan as soon as you know the slide count: one short working title per slide, in order. The user immediately sees that many slides being prepared on screen. Call it once before writing build.js, and again only if the number or order of slides changes.",
            obj(json!({ "slides": { "type": "array", "minItems": 1, "maxItems": 60, "items": { "type": "object", "additionalProperties": false, "required": ["title"], "properties": { "title": { "type": "string", "description": "Working title, a few words" } } } } }), &["slides"])),
        tool("ask_user", "Ask the user ONE question and wait. On the first deck request, ask for a missing slide count (kind slide_count), then a missing palette (kind color_theme). The color_theme UI shows the ten fixed palettes and an option to type custom colors. Do not ask about values already specified.",
            obj(json!({ "question": { "type": "string" }, "kind": { "type": "string", "enum": ["slide_count", "color_theme", "other"] }, "suggestions": { "type": "array", "items": { "type": "string" }, "maxItems": 5 } }), &["question", "kind"])),
        tool("finish", "Hand the finished deck to the user. Only call after the latest build passed validate_deck and you have looked at every slide with render_slides and fixed what you saw.",
            obj(json!({ "summary": { "type": "string", "description": "Two or three sentences for the user about the deck." } }), &["summary"])),
    ]
}

/// The short label the UI shows next to a running tool.
pub fn short_args(name: &str, a: &Value) -> String {
    let st = |k: &str| a[k].as_str().unwrap_or("").to_string();
    match name {
        "write_file" => format!("{} ({} chars)", st("path"), a["content"].as_str().map(|c| c.chars().count()).unwrap_or(0)),
        "edit_file" | "read_file" => st("path"),
        "render_slides" | "critique_slides" => match a["slides"].as_array() {
            Some(s) if !s.is_empty() => format!("slides {}", s.iter().map(|v| v.to_string()).collect::<Vec<_>>().join(", ")),
            _ => "all slides".into(),
        },
        "fetch_image" | "generate_image" => st("name"),
        "search_images" => st("query"),
        "run_script" => a["path"].as_str().unwrap_or("build.js").to_string(),
        "read_document" => st("part"),
        "search_document" => st("query").chars().take(60).collect(),
        "remember" | "forget" => match a["object"].as_str() {
            Some(o) => format!("{}: {o}", st("predicate")),
            None => st("predicate"),
        },
        _ => String::new(),
    }
}

pub fn timeout_of(name: &str) -> Duration {
    Duration::from_secs(match name {
        "run_script" => 100,
        "validate_deck" | "deck_text" | "refresh_deck" => 70,
        "render_slides" => 130,
        "critique_slides" => 120,
        "search_images" | "search_document" => 45,
        "fetch_image" => 30,
        "generate_image" => 150,
        "ask_user" => 30 * 60 + 10,
        _ => 60,
    })
}

/// The OpenRouter key and the model for one job.
pub async fn key_and_model(app: &AppState, setting: &str, default: &str) -> Result<(String, String), String> {
    match &app.octopilot {
        Some(pool) => {
            let key = octo_common::llm::openrouter_key(pool).await.ok_or("No active OpenRouter key is configured.")?;
            Ok((key, octo_common::llm::model(pool, setting, default).await))
        }
        None => std::env::var("OPENROUTER_API_KEY").map(|k| (k, default.to_string())).map_err(|_| "No OpenRouter key (set OPENROUTER_API_KEY in dev).".into()),
    }
}

/// Re-applies the badge (per plan and policy) and the deep mark; tells the UI.
pub async fn apply_marks(app: &AppState, run: &Arc<Run>) {
    let (email, pro, opt_out) = {
        let st = run.lock();
        (st.email.clone(), st.is_pro, st.watermark_opt_out)
    };
    let state = stamp::watermark_state(app.octopilot.as_ref(), &email, pro, opt_out).await;
    if let Err(e) = stamp::stamp_file(&run.dir, state.enabled, &run.id).await {
        tracing::warn!(run = %run.id, "stamp failed: {e}");
    }
    let mut ev = serde_json::to_value(state).unwrap_or_default();
    ev["type"] = json!("watermark");
    run.emit(ev);
}

/// Fingerprint of everything a build reads (outside out/).
async fn inputs_hash(dir: &std::path::Path) -> String {
    let mut h = Sha256::new();
    for f in workspace::list(dir).await {
        if f.path.starts_with("out/") {
            continue;
        }
        h.update(format!("{}|{}|", f.path, f.bytes).as_bytes());
        if !f.path.starts_with("assets/") {
            if let Ok(b) = tokio::fs::read(dir.join(&f.path)).await {
                h.update(&b);
            }
        }
    }
    hex::encode(h.finalize())
}

fn slide_numbers(listing: &str) -> Vec<i64> {
    let mut v: Vec<i64> = listing.lines().filter_map(|l| l.trim().strip_prefix("slide-")?.strip_suffix(".png")?.parse().ok()).collect();
    v.sort_unstable();
    v
}

/// Runs one tool. Errors become a failed result the model can read.
pub async fn execute(app: &AppState, run: &Arc<Run>, name: &str, args: &Value) -> ToolOutput {
    let fut = exec(app, run, name, args);
    match tokio::time::timeout(timeout_of(name), fut).await {
        Ok(Ok(out)) => out,
        Ok(Err(e)) => ToolOutput { ok: false, content: json!({ "error": e }).to_string(), images: vec![], summary: e.chars().take(120).collect() },
        Err(_) => fail(&format!("{name} took longer than {}s", timeout_of(name).as_secs()), "Timed out"),
    }
}

async fn exec(app: &AppState, run: &Arc<Run>, name: &str, a: &Value) -> Result<ToolOutput, String> {
    let dir = run.dir.clone();
    let stop = run.lock().stop.clone();
    let we = |e: workspace::WorkspaceError| e.0;
    Ok(match name {
        "write_file" => {
            let path = s(a, "path")?;
            let bytes = workspace::write_text(&dir, &path, a["content"].as_str().unwrap_or("")).await.map_err(we)?;
            ok(json!({ "written": path, "bytes": bytes }).to_string(), format!("Wrote {path}"))
        }
        "edit_file" => {
            let path = s(a, "path")?;
            let old = a["old"].as_str().unwrap_or("");
            let new = a["new"].as_str().unwrap_or("");
            if old.is_empty() {
                return Err("\"old\" must not be empty.".into());
            }
            let current = workspace::read_text(&dir, &path).await.map_err(we)?;
            let count = current.matches(old).count();
            if count == 0 {
                return Ok(fail("old text not found; read_file and copy it exactly (whitespace included).", format!("No match in {path}")));
            }
            let all = a["all"].as_bool().unwrap_or(false);
            if count > 1 && !all {
                return Ok(fail(&format!("old text occurs {count} times; add surrounding lines to make it unique, or pass all: true."), format!("{count} matches in {path}")));
            }
            let next = if all { current.replace(old, new) } else { current.replacen(old, new, 1) };
            workspace::write_text(&dir, &path, &next).await.map_err(we)?;
            ok(json!({ "edited": path, "replacements": if all { count } else { 1 } }).to_string(), format!("Edited {path}"))
        }
        "read_file" => {
            let path = s(a, "path")?;
            ok(workspace::read_text(&dir, &path).await.map_err(we)?, format!("Read {path}"))
        }
        "list_files" => {
            let files: Vec<Value> = workspace::list(&dir).await.into_iter().map(|f| json!({ "path": f.path, "bytes": f.bytes })).collect();
            let n = files.len();
            ok(Value::Array(files).to_string(), format!("{n} files"))
        }
        "run_script" => {
            let path = a["path"].as_str().filter(|p| !p.is_empty()).unwrap_or("build.js").to_string();
            let before = workspace::deck_info(&dir).await;
            let fingerprint = format!("{path}:{}", inputs_hash(&dir).await);
            {
                let st = run.lock();
                if before.exists && st.deck_version > 0 && st.last_build_hash.as_deref() == Some(fingerprint.as_str()) {
                    let v = st.deck_version;
                    return Ok(ok(json!({ "skipped": true, "reason": format!("Nothing changed since deck version {v} was built; it is still current. Change a file first.") }).to_string(), "Unchanged, not rebuilt"));
                }
            }
            let result = app.sandbox.run(&dir, &["deck-run", &path], Limits { timeout: Duration::from_secs(90), ..Default::default() }, Some(&stop)).await;
            let after = workspace::deck_info(&dir).await;
            let built = after.exists && after.modified != before.modified;
            let mut version = run.lock().deck_version;
            if built {
                apply_marks(app, run).await;
                version += 1;
                run.lock().deck_version = version;
                run.emit(json!({ "type": "deck_ready", "bytes": workspace::deck_info(&dir).await.bytes, "version": version }));
            }
            let good = result.ok();
            run.lock().last_build_hash = if good && built { Some(fingerprint) } else { None };
            let mut content = result.report(6000);
            if built {
                content.push_str(&format!("\nout/deck.pptx: {} bytes (version {version}).", after.bytes));
            }
            if good && !built {
                content.push_str(" Note: out/deck.pptx was not (re)written.");
            }
            let summary = if good {
                if built { format!("Built deck v{version}") } else { "Script ran, no deck written".into() }
            } else if result.timed_out {
                "Script timed out".into()
            } else {
                format!("Script failed (exit {})", result.exit_code.map(|c| c.to_string()).unwrap_or_else(|| "?".into()))
            };
            ToolOutput { ok: good, content, images: vec![], summary }
        }
        "validate_deck" => {
            let r = app.sandbox.run(&dir, &["deck-validate"], Limits::default(), Some(&stop)).await;
            if r.ok() {
                let mut st = run.lock();
                st.validated_version = st.deck_version;
            }
            ToolOutput { ok: r.ok(), content: r.report(8000), images: vec![], summary: if r.ok() { "Validation passed".into() } else { "Validation found problems".into() } }
        }
        "deck_text" => {
            let r = app.sandbox.run(&dir, &["deck-text"], Limits::default(), Some(&stop)).await;
            if r.ok() {
                ok(r.stdout.chars().take(40_000).collect::<String>(), "Read deck text")
            } else {
                ToolOutput { ok: false, content: r.report(6000), images: vec![], summary: "Could not read deck text".into() }
            }
        }
        "render_slides" => {
            let render_dir = dir.join("out/render");
            let (deck_version, fresh) = {
                let st = run.lock();
                (st.deck_version, st.rendered_version != st.deck_version)
            };
            let listing = if fresh {
                let r = app.sandbox.run(&dir, &["deck-render", RENDER_DPI], Limits { timeout: Duration::from_secs(120), memory_mb: 1536, cpus: 2.0 }, Some(&stop)).await;
                if !r.ok() {
                    return Ok(ToolOutput { ok: false, content: r.report(6000), images: vec![], summary: "Render failed".into() });
                }
                r.stdout
            } else {
                let mut names = vec![];
                if let Ok(mut rd) = tokio::fs::read_dir(&render_dir).await {
                    while let Ok(Some(e)) = rd.next_entry().await {
                        names.push(e.file_name().to_string_lossy().to_string());
                    }
                }
                names.join("\n")
            };
            let available = slide_numbers(&listing);
            let wanted: Vec<i64> = match a["slides"].as_array().filter(|s| !s.is_empty()) {
                Some(s) => s.iter().filter_map(Value::as_i64).filter(|n| available.contains(n)).collect(),
                None => available.clone(),
            };
            let pick: Vec<i64> = wanted.into_iter().take(MAX_RENDER_IMAGES).collect();
            let mut imgs = vec![];
            for n in &pick {
                if let Ok(png) = tokio::fs::read(render_dir.join(format!("slide-{n}.png"))).await {
                    if let Ok(url) = tokio::task::spawn_blocking(move || images::preview(&png, 1024, 78)).await.unwrap_or(Err(String::new())) {
                        imgs.push((format!("Slide {n}"), url));
                    }
                }
            }
            run.lock().rendered_version = deck_version;
            if fresh {
                run.emit(json!({ "type": "slides_rendered", "slides": available, "version": deck_version }));
            }
            ToolOutput {
                ok: true,
                content: json!({
                    "slideCount": available.len(),
                    "shown": pick,
                    "note": if pick.len() < available.len() { Some(format!("Showing {} of {}; call again with other slide numbers.", pick.len(), available.len())) } else { None },
                    "caveat": "LibreOffice substitutes fonts it lacks; only Calibri, Cambria, Arial, Times New Roman and Courier New render true-to-width here.",
                })
                .to_string(),
                images: imgs,
                summary: format!("Rendered {} slides, viewed {}", available.len(), pick.iter().map(|n| n.to_string()).collect::<Vec<_>>().join(", ")),
            }
        }
        "critique_slides" => critique(app, run, a).await?,
        "search_images" => search_images(app, run, a).await?,
        "fetch_image" => {
            let search_id = a["search_id"].as_str().unwrap_or("").trim().to_string();
            let found = if search_id.is_empty() { None } else { run.lock().search_results.get(&search_id).cloned() };
            if !search_id.is_empty() && found.is_none() {
                return Err("Unknown search_id; use an id from the latest search_images results.".into());
            }
            let url = match &found {
                Some((u, _)) => u.clone(),
                None => s(a, "url")?,
            };
            let base = safe_name(&a["name"], "image");
            let (data, _) = safe_fetch::fetch_public_image(&app.http, &url).await?;
            // re-encode: proves it is an image, strips metadata, a format pptxgenjs takes
            let (bytes, ext, w, h) = tokio::task::spawn_blocking(move || -> Result<_, String> {
                let img = images::decode(&data)?;
                let (w, h) = (img.width(), img.height());
                Ok(if images::has_alpha(&img) { (images::png(&img), "png", w, h) } else { (images::jpeg(&img, 88), "jpg", w, h) })
            })
            .await
            .map_err(|e| e.to_string())??;
            let path = format!("assets/{base}.{ext}");
            workspace::write_bytes(&dir, &path, &bytes).await.map_err(we)?;
            let mut out = json!({ "path": path, "width": w, "height": h, "bytes": bytes.len() });
            if let Some((_, credit)) = found {
                out["credit"] = json!(credit);
                let mut st = run.lock();
                st.credits.retain(|c| c["path"] != json!(path));
                st.credits.push(json!({ "path": path, "credit": credit }));
            }
            ok(out.to_string(), format!("Saved {path}"))
        }
        "generate_image" => generate_image(app, run, a).await?,
        "refresh_deck" => {
            let r = app.sandbox.run(&dir, &["deck-post"], Limits::default(), Some(&stop)).await;
            let mut v = run.lock().deck_version;
            if r.ok() {
                apply_marks(app, run).await;
                v += 1;
                run.lock().deck_version = v;
                run.emit(json!({ "type": "deck_ready", "bytes": workspace::deck_info(&dir).await.bytes, "version": v }));
            }
            ToolOutput { ok: r.ok(), content: r.report(6000), images: vec![], summary: if r.ok() { format!("Refreshed deck v{v}") } else { "Refresh failed".into() } }
        }
        "list_my_documents" | "read_document" | "search_document" => documents(app, run, name, a).await?,
        "list_uploaded_files" => {
            let files = attachments::sources(&dir).await;
            let n = files.len();
            ok(json!({ "files": files }).to_string(), format!("{n} uploaded files"))
        }
        "read_uploaded_file" => {
            let index = a["file"].as_u64().unwrap_or(0) as usize;
            let Some(source) = attachments::sources(&dir).await.into_iter().find(|f| f.index == index) else {
                return Ok(fail("No such uploaded file.", "File missing"));
            };
            let text = attachments::text(&dir, index).await?;
            let chars: Vec<char> = text.chars().collect();
            let offset = (a["offset"].as_u64().unwrap_or(0) as usize).min(chars.len());
            let end = (offset + PAGE_CHARS).min(chars.len());
            let mut imgs = vec![];
            if let Some(asset) = &source.asset {
                if let Ok(png) = tokio::fs::read(dir.join(asset)).await {
                    imgs.push((source.name.clone(), images::data_url("image/png", &png)));
                }
            }
            ToolOutput {
                ok: true,
                content: json!({ "name": source.name, "text": chars[offset..end].iter().collect::<String>(), "offset": offset, "totalChars": chars.len(), "nextOffset": if end < chars.len() { Some(end) } else { None } }).to_string(),
                images: imgs,
                summary: format!("Read {}", source.name),
            }
        }
        "search_uploaded_files" => {
            let q = s(a, "query")?;
            let hits: Vec<Value> = match rag::search_uploads(&app.gyr, &run.owner_id, &run.id, &q).await {
                Ok(h) => h
                    .into_iter()
                    .map(|h| json!({ "file": h["metadata"]["file_index"], "title": h["metadata"]["title"], "text": h["body"].as_str().unwrap_or("").chars().take(6000).collect::<String>(), "score": h["score"] }))
                    .collect(),
                // the index is down: a plain word match over the extracted text
                Err(_) => {
                    let terms: Vec<String> = q.to_lowercase().split(|c: char| !c.is_alphanumeric()).filter(|t| t.len() > 2).map(str::to_string).collect();
                    let mut rows = vec![];
                    for src in attachments::sources(&dir).await {
                        let text = attachments::text(&dir, src.index).await.unwrap_or_default();
                        let lower = text.to_lowercase();
                        let score = terms.iter().filter(|t| lower.contains(t.as_str())).count();
                        rows.push((score, json!({ "file": src.index, "title": src.name, "text": text.chars().take(6000).collect::<String>(), "score": score })));
                    }
                    rows.sort_by_key(|r| std::cmp::Reverse(r.0));
                    rows.into_iter().take(3).map(|r| r.1).collect()
                }
            };
            let n = hits.len();
            ok(json!({ "hits": hits }).to_string(), format!("{n} source matches"))
        }
        "remember" => {
            let (Some(pool), Some(user)) = (&app.octopilot, run.lock().data_user_id.clone()) else {
                return Ok(fail("Memory is unavailable for this account.", "No memory"));
            };
            let predicate = a["predicate"].as_str().unwrap_or("");
            let object = a["object"].as_str().unwrap_or("");
            let polarity: i16 = if a["polarity"].as_i64() == Some(-1) { -1 } else { 1 };
            let what = memory::describe(predicate, object, polarity);
            match memory::remember(pool, &user, predicate, object, polarity, a["note"].as_str(), "agent").await? {
                memory::Remembered::Stored => ok(json!({ "status": "stored" }).to_string(), format!("Remembered: {what}")),
                memory::Remembered::Confirmed => ok(json!({ "status": "confirmed" }).to_string(), format!("Still true: {what}")),
                memory::Remembered::Replaced(old) => ok(json!({ "status": "replaced", "replaced": old }).to_string(), format!("Updated: {what} (was {old})")),
            }
        }
        "forget" => {
            let (Some(pool), Some(user)) = (&app.octopilot, run.lock().data_user_id.clone()) else {
                return Ok(fail("Memory is unavailable for this account.", "No memory"));
            };
            let predicate = a["predicate"].as_str().unwrap_or("");
            let n = memory::forget_slot(pool, &user, predicate, a["object"].as_str()).await;
            ok(json!({ "forgotten": n }).to_string(), if n > 0 { format!("Forgot {predicate}") } else { "Nothing to forget".into() })
        }
        "outline_deck" => {
            let slides: Vec<Value> = a["slides"]
                .as_array()
                .cloned()
                .unwrap_or_default()
                .into_iter()
                .take(60)
                .enumerate()
                .map(|(i, s)| {
                    let t: String = s["title"].as_str().unwrap_or("").trim().chars().take(120).collect();
                    json!({ "title": if t.is_empty() { format!("Slide {}", i + 1) } else { t } })
                })
                .collect();
            if slides.is_empty() {
                return Err("slides must list at least one slide.".into());
            }
            let n = slides.len();
            run.emit(json!({ "type": "outline", "slides": slides }));
            ok(json!({ "shown": n }).to_string(), format!("{n} slides planned"))
        }
        "ask_user" => {
            let question = s(a, "question")?;
            // models sometimes send "other" for a colour question: the text decides
            let raw = a["kind"].as_str().unwrap_or("").to_lowercase();
            let q = question.to_lowercase();
            let kind = if raw == "slide_count" || raw == "color_theme" {
                raw
            } else if ["colour", "color", "theme", "palette"].iter().any(|w| raw.contains(w) || q.contains(w)) {
                "color_theme".into()
            } else if ["slide", "count", "length"].iter().any(|w| raw.contains(w)) || ["how many slides", "number of slides", "slide count"].iter().any(|w| q.contains(w)) {
                "slide_count".into()
            } else {
                "other".into()
            };
            let suggestions: Option<Vec<String>> = match a["suggestions"].as_array() {
                Some(s) => Some(s.iter().filter_map(|v| v.as_str().map(str::to_string)).take(5).collect()),
                None if kind == "slide_count" => Some(vec!["3 slides".into(), "5 slides".into(), "8 slides".into()]),
                None => None,
            };
            run.lock().status = Status::WaitingForUser;
            let rx = run.wait_for_answer();
            run.emit(json!({ "type": "ask_user", "question": question, "kind": kind, "suggestions": if kind == "color_theme" { None } else { suggestions } }));
            let answer = tokio::time::timeout(Duration::from_secs(30 * 60), rx).await.map_err(|_| "No answer within the time limit.".to_string())?.unwrap_or_default();
            if !answer.trim().is_empty() {
                run.emit(json!({ "type": "answered", "text": answer }));
            }
            run.lock().status = Status::Running;
            let content = match prompt::find_theme(&answer).filter(|_| kind == "color_theme") {
                Some(t) => json!({ "answer": t.name, "colors": t.colors, "description": t.description }),
                None => json!({ "answer": answer }),
            };
            ok(content.to_string(), "User answered")
        }
        "finish" => {
            let (version, validated) = {
                let st = run.lock();
                (st.deck_version, st.validated_version)
            };
            if !workspace::deck_info(&dir).await.exists || version == 0 {
                return Ok(fail("No deck has been built yet. Run build.js first.", "Not ready"));
            }
            if validated != version {
                return Ok(fail(&format!("Deck version {version} has not passed validate_deck. Validate (and fix) before finishing."), "Not validated"));
            }
            ok(json!({ "done": true, "summary": a["summary"].as_str().unwrap_or("") }).to_string(), "Finished")
        }
        other => fail(&format!("Unknown tool {other}"), "Unknown tool"),
    })
}

// ── creative ─────────────────────────────────────────────────────────────────

async fn search_images(app: &AppState, run: &Arc<Run>, a: &Value) -> Result<ToolOutput, String> {
    let q: String = a["query"].as_str().unwrap_or("").trim().chars().take(120).collect();
    if q.is_empty() {
        return Err("\"query\" is required.".into());
    }
    let count = a["count"].as_u64().unwrap_or(6).clamp(1, 8) as usize;
    let aspect = match a["orientation"].as_str().unwrap_or("landscape") {
        "landscape" => Some("wide"),
        "portrait" => Some("tall"),
        "square" => Some("square"),
        _ => None,
    };
    let search = |terms: String| {
        let http = app.http.clone();
        async move {
            let mut req = http
                .get(OPENVERSE)
                .query(&[("q", terms.as_str()), ("page_size", "20"), ("license_type", "commercial,modification"), ("mature", "false")])
                .header("User-Agent", "OctoSlides/1.0 (+https://octopilotai.app)")
                .timeout(Duration::from_secs(20));
            if let Some(ar) = aspect {
                req = req.query(&[("aspect_ratio", ar)]);
            }
            let res = req.send().await.map_err(|e| e.to_string())?;
            if !res.status().is_success() {
                return Err(format!("Image search failed ({}).", res.status().as_u16()));
            }
            let v: Value = res.json().await.map_err(|e| e.to_string())?;
            Ok::<_, String>(
                v["results"]
                    .as_array()
                    .cloned()
                    .unwrap_or_default()
                    .into_iter()
                    .filter(|r| r["url"].as_str().is_some_and(|u| u.starts_with("https://")) && r["width"].as_u64().unwrap_or(1200) >= 1000)
                    .take(count)
                    .collect::<Vec<_>>(),
            )
        }
    };
    let mut used = q.clone();
    let mut results = search(q.clone()).await?;
    let words: Vec<&str> = q.split_whitespace().collect();
    // Openverse matches every word: long queries often find nothing
    if results.is_empty() && words.len() > 2 {
        used = words[..2].join(" ");
        results = search(used.clone()).await?;
    }
    if results.is_empty() {
        return Ok(ok(json!({ "results": [], "hint": "Nothing usable; use 1-3 concrete words." }).to_string(), format!("No photos for \"{q}\"")));
    }
    let mut imgs = vec![];
    let mut listed = vec![];
    for (i, r) in results.iter().enumerate() {
        let id = r["id"].as_str().unwrap_or("").to_string();
        let lic = format!("{} {}", r["license"].as_str().unwrap_or(""), r["license_version"].as_str().unwrap_or("")).trim().to_string();
        let credit = r["attribution"].as_str().map(str::to_string).unwrap_or_else(|| {
            format!("\"{}\" by {} ({})", r["title"].as_str().unwrap_or("Untitled"), r["creator"].as_str().unwrap_or("unknown"), lic.to_uppercase()).trim().to_string()
        });
        run.lock().search_results.insert(id.clone(), (r["url"].as_str().unwrap_or("").to_string(), credit));
        listed.push(json!({ "n": i + 1, "id": id, "title": r["title"], "size": match (r["width"].as_u64(), r["height"].as_u64()) { (Some(w), Some(h)) => Some(format!("{w}x{h}")), _ => None }, "license": lic, "creator": r["creator"] }));
        if let Some(thumb) = r["thumbnail"].as_str() {
            if let Ok((data, _)) = safe_fetch::fetch_public_image(&app.http, thumb).await {
                if let Ok(Ok(url)) = tokio::task::spawn_blocking(move || {
                    let img = images::decode(&data)?;
                    Ok::<_, String>(images::data_url("image/jpeg", &images::jpeg(&images::fit(&img, 320, 320), 70)))
                })
                .await
                {
                    imgs.push((format!("Result {} (id {id})", i + 1), url));
                }
            }
        }
    }
    let n = listed.len();
    Ok(ToolOutput { ok: true, content: json!({ "query": used, "results": listed }).to_string(), images: imgs, summary: format!("{n} photos for \"{used}\"") })
}

async fn generate_image(app: &AppState, run: &Arc<Run>, a: &Value) -> Result<ToolOutput, String> {
    {
        let mut st = run.lock();
        if st.generated_images >= MAX_GENERATED_IMAGES {
            return Ok(fail(&format!("This deck already used its {MAX_GENERATED_IMAGES} generated images. Reuse one or use search_images."), "Image limit reached"));
        }
        st.generated_images += 1;
    }
    let text: String = a["prompt"].as_str().unwrap_or("").trim().chars().take(2000).collect();
    if text.is_empty() {
        return Err("\"prompt\" is required.".into());
    }
    let name = safe_name(&a["name"], "generated");
    let aspect = a["aspect_ratio"].as_str().unwrap_or("16:9");
    let (key, model) = key_and_model(app, "octoslides_image_model", "google/gemini-3.1-flash-image").await?;
    let (v, cost) = llm::call(
        &app.http,
        &key,
        &model,
        json!({ "messages": [{ "role": "user", "content": format!("{text}\n\nNo text, letters, numbers, logos or watermarks in the image.") }], "modalities": ["image", "text"], "image_config": { "aspect_ratio": aspect } }),
        Duration::from_secs(140),
    )
    .await?;
    run.lock().cost_usd += cost;
    let url = v["choices"][0]["message"]["images"][0]["image_url"]["url"].as_str().unwrap_or("");
    let Some(b64) = url.split_once(";base64,").map(|(_, b)| b.to_string()).filter(|_| url.starts_with("data:image/")) else {
        return Ok(fail("The image model returned no image. Rephrase the prompt or use search_images.", "No image returned"));
    };
    use base64::Engine;
    let raw = base64::engine::general_purpose::STANDARD.decode(b64).map_err(|e| e.to_string())?;
    let (png, preview, w, h) = tokio::task::spawn_blocking(move || -> Result<_, String> {
        let img = images::decode(&raw)?;
        Ok((images::png(&img), images::data_url("image/jpeg", &images::jpeg(&images::fit(&img, 512, u32::MAX), 72)), img.width(), img.height()))
    })
    .await
    .map_err(|e| e.to_string())??;
    let path = format!("assets/{name}.png");
    workspace::write_bytes(&run.dir, &path, &png).await.map_err(|e| e.0)?;
    let remaining = MAX_GENERATED_IMAGES - run.lock().generated_images;
    Ok(ToolOutput {
        ok: true,
        content: json!({ "path": path, "width": w, "height": h, "model": model, "remaining": remaining }).to_string(),
        images: vec![(path.clone(), preview)],
        summary: format!("Generated {path}"),
    })
}

const CRITIC_PROMPT: &str = r#"You are a strict senior presentation designer reviewing rendered slides from one deck.
Score each slide 1-10 on overall design quality and list concrete, fixable problems.
Check: text overflowing or cut off; overlapping elements; cramped or uneven spacing; < 0.5in margins;
weak hierarchy (title vs body size contrast); low contrast; misalignment; walls of text; generic or
repetitive layouts across slides; decorative clutter (accent bars, stripes); inconsistent title position
between slides of the same type; a slide with no visual element; images stretched or badly cropped.
Also say if the deck as a whole feels generic and what single change would make it more distinctive.
Be specific ("subtitle box overlaps the photo bottom-left; move it up 0.3in"), not vague ("improve spacing").
Ignore font substitution artefacts (the renderer lacks some fonts).
Reply with JSON only:
{"slides":[{"slide":1,"score":7,"problems":["..."],"fixes":["..."]}],"deck":{"score":7,"generic":false,"advice":"..."}}"#;

async fn critique(app: &AppState, run: &Arc<Run>, a: &Value) -> Result<ToolOutput, String> {
    let (rendered, version, brief) = {
        let st = run.lock();
        (st.rendered_version, st.deck_version, st.prompt.chars().take(1500).collect::<String>())
    };
    if rendered != version {
        return Ok(fail("The latest build has not been rendered. Call render_slides first.", "Render first"));
    }
    let wanted: Vec<i64> = match a["slides"].as_array().filter(|s| !s.is_empty()) {
        Some(s) => s.iter().filter_map(Value::as_i64).collect(),
        None => (1..=40).collect(),
    };
    let mut parts = vec![json!({ "type": "text", "text": format!("The deck's brief: {brief}") })];
    let mut shown = 0;
    for n in wanted {
        if shown >= 16 {
            break;
        }
        let Ok(png) = tokio::fs::read(run.dir.join(format!("out/render/slide-{n}.png"))).await else { continue };
        if let Ok(Ok(url)) = tokio::task::spawn_blocking(move || images::preview(&png, 960, 75)).await {
            parts.push(json!({ "type": "text", "text": format!("Slide {n}:") }));
            parts.push(json!({ "type": "image_url", "image_url": { "url": url } }));
            shown += 1;
        }
    }
    if shown == 0 {
        return Ok(fail("No rendered slides found.", "Nothing to review"));
    }
    let focus = a["focus"].as_str().map(str::trim).filter(|f| !f.is_empty()).map(|f| format!("\nExtra focus: {}", f.chars().take(500).collect::<String>())).unwrap_or_default();
    let (key, model) = key_and_model(app, "octoslides_critic_model", "anthropic/claude-haiku-5.5").await?;
    let (v, cost) = llm::call(
        &app.http,
        &key,
        &model,
        json!({ "messages": [{ "role": "system", "content": format!("{CRITIC_PROMPT}{focus}") }, { "role": "user", "content": parts }], "temperature": 0.2, "max_tokens": 4000 }),
        Duration::from_secs(110),
    )
    .await?;
    run.lock().cost_usd += cost;
    let raw = v["choices"][0]["message"]["content"].as_str().unwrap_or("").to_string();
    let parsed: Option<Value> = match (raw.find('{'), raw.rfind('}')) {
        (Some(i), Some(j)) if j > i => serde_json::from_str(&raw[i..=j]).ok(),
        _ => None,
    };
    Ok(match parsed {
        Some(mut p) => {
            let low: Vec<Value> = p["slides"].as_array().cloned().unwrap_or_default().into_iter().filter(|s| s["score"].as_f64().unwrap_or(10.0) < 7.0).map(|s| s["slide"].clone()).collect();
            let deck_score = p["deck"]["score"].clone();
            p["critic"] = json!(model);
            p["mustFix"] = json!(low);
            let fix = if low.is_empty() { String::new() } else { format!(", fix slides {}", low.iter().map(|v| v.to_string()).collect::<Vec<_>>().join(", ")) };
            ok(p.to_string(), format!("Critic: deck {}/10{fix}", if deck_score.is_null() { "?".into() } else { deck_score.to_string() }))
        }
        None => ok(raw.chars().take(8000).collect::<String>(), "Critic replied"),
    })
}

// ── the user's documents ─────────────────────────────────────────────────────

/// id, title, words, updated, sources, outline sections
type DocRow = (String, String, Option<i32>, chrono::DateTime<chrono::Utc>, i64, i64);
/// source_ref, title, url, content
type SourceRow = (Option<String>, Option<String>, Option<String>, Option<String>);

async fn owns_document(pool: &sqlx::PgPool, user: &str, id: &str) -> Option<(String, String)> {
    uuid::Uuid::parse_str(id).ok()?;
    sqlx::query_as::<_, (String, String)>("SELECT id::text, title FROM documents WHERE id = $1::uuid AND user_id = $2::uuid LIMIT 1")
        .bind(id)
        .bind(user)
        .fetch_optional(pool)
        .await
        .ok()
        .flatten()
}

async fn documents(app: &AppState, run: &Arc<Run>, name: &str, a: &Value) -> Result<ToolOutput, String> {
    let (Some(pool), Some(user)) = (&app.octopilot, run.lock().data_user_id.clone()) else {
        return Ok(fail("Could not link this deck to an Octopilot account, so documents are unavailable.", "No account"));
    };
    let e = |e: sqlx::Error| e.to_string();
    match name {
        "list_my_documents" => {
            let rows: Vec<DocRow> = sqlx::query_as(
                "SELECT d.id::text, d.title, d.word_count, d.updated_at,
                        (SELECT count(*) FROM document_sources s WHERE s.document_id = d.id),
                        (SELECT count(*) FROM document_outlines o WHERE o.document_id = d.id)
                   FROM documents d WHERE d.user_id = $1::uuid ORDER BY d.updated_at DESC LIMIT 50",
            )
            .bind(&user)
            .fetch_all(pool)
            .await
            .map_err(e)?;
            let docs: Vec<Value> = rows
                .into_iter()
                .map(|(id, title, words, updated, sources, outlines)| json!({ "id": id, "title": title, "words": words, "sources": sources, "outlineSections": outlines, "updated": updated.format("%Y-%m-%d").to_string() }))
                .collect();
            let n = docs.len();
            Ok(ok(json!({ "documents": docs }).to_string(), format!("{n} documents")))
        }
        "read_document" => {
            let id = a["id"].as_str().unwrap_or("");
            let Some((doc_id, title)) = owns_document(pool, &user, id).await else {
                return Ok(fail("No such document in this account.", "Document not found"));
            };
            match a["part"].as_str().unwrap_or("text") {
                "outline" => {
                    let sections: Vec<(String, Option<String>, Option<String>)> =
                        sqlx::query_as("SELECT id::text, title, type FROM document_outlines WHERE document_id = $1::uuid ORDER BY position").bind(&doc_id).fetch_all(pool).await.map_err(e)?;
                    let bullets: Vec<(String, Option<String>, String, String)> = sqlx::query_as(
                        "SELECT b.outline_id::text, b.parent_bullet_id::text, b.id::text, b.text FROM document_outline_bullets b
                           JOIN document_outlines o ON o.id = b.outline_id WHERE o.document_id = $1::uuid ORDER BY b.position",
                    )
                    .bind(&doc_id)
                    .fetch_all(pool)
                    .await
                    .map_err(e)?;
                    let outline: Vec<Value> = sections
                        .iter()
                        .map(|(sid, stitle, stype)| {
                            let points: Vec<Value> = bullets
                                .iter()
                                .filter(|b| &b.0 == sid && b.1.is_none())
                                .map(|b| json!({ "text": b.3, "sub": bullets.iter().filter(|c| c.1.as_deref() == Some(b.2.as_str())).map(|c| c.3.clone()).collect::<Vec<_>>() }))
                                .collect();
                            json!({ "section": stitle, "type": stype, "points": points })
                        })
                        .collect();
                    Ok(ok(json!({ "title": title, "outline": outline }).to_string(), format!("Outline of \"{title}\"")))
                }
                "sources" => {
                    let rows: Vec<SourceRow> =
                        sqlx::query_as("SELECT source_ref, title, url, content FROM document_sources WHERE document_id = $1::uuid ORDER BY position LIMIT 40").bind(&doc_id).fetch_all(pool).await.map_err(e)?;
                    let list: Vec<Value> = rows
                        .into_iter()
                        .enumerate()
                        .map(|(i, (r, t, u, c))| json!({ "n": i + 1, "ref": r, "title": t, "url": u, "excerpt": c.unwrap_or_default().split_whitespace().collect::<Vec<_>>().join(" ").chars().take(1200).collect::<String>() }))
                        .collect();
                    let n = list.len();
                    Ok(ok(json!({ "title": title, "sources": list }).to_string(), format!("{n} sources of \"{title}\"")))
                }
                _ => {
                    let state: Option<Value> = sqlx::query_scalar("SELECT state FROM documents WHERE id = $1::uuid AND user_id = $2::uuid").bind(&doc_id).bind(&user).fetch_optional(pool).await.map_err(e)?.flatten();
                    let text = rag::document_text(&rag::parse_state(state));
                    if text.is_empty() {
                        return Ok(ok(json!({ "title": title, "text": "", "note": "This document has no body text yet; try its outline or sources." }).to_string(), format!("\"{title}\" is empty")));
                    }
                    let chars: Vec<char> = text.chars().collect();
                    let offset = (a["offset"].as_u64().unwrap_or(0) as usize).min(chars.len());
                    let end = (offset + PAGE_CHARS).min(chars.len());
                    let next = if end < chars.len() { Some(end) } else { None };
                    let pct = next.map(|n| format!(" ({}%)", n * 100 / chars.len())).unwrap_or_default();
                    Ok(ok(
                        json!({ "title": title, "totalChars": chars.len(), "offset": offset, "nextOffset": next, "text": chars[offset..end].iter().collect::<String>() }).to_string(),
                        format!("Read \"{title}\"{pct}"),
                    ))
                }
            }
        }
        _ => {
            let q: String = a["query"].as_str().unwrap_or("").trim().chars().take(500).collect();
            if q.is_empty() {
                return Ok(fail("query is required", "No query"));
            }
            let id = a["id"].as_str().filter(|i| !i.is_empty());
            if let Some(id) = id {
                if owns_document(pool, &user, id).await.is_none() {
                    return Ok(fail("No such document in this account.", "Document not found"));
                }
            }
            // what we search must be current (cheap when nothing changed)
            let ids: Vec<String> = match id {
                Some(i) => vec![i.to_string()],
                None => sqlx::query_scalar("SELECT id::text FROM documents WHERE user_id = $1::uuid ORDER BY updated_at DESC LIMIT 20").bind(&user).fetch_all(pool).await.map_err(e)?,
            };
            for d in &ids {
                if let Err(rag::RagError::Unavailable(_)) = rag::index_document(pool, &app.gyr, d).await {
                    return Ok(fail("Document search is unavailable right now; use read_document instead.", "Search unavailable"));
                }
            }
            let kind = a["kind"].as_str().filter(|k| *k == "text" || *k == "source");
            let limit = a["limit"].as_u64().unwrap_or(6) as usize;
            let hits = match rag::search_documents(&app.gyr, &user, &q, id, kind, limit).await {
                Ok(h) => h,
                Err(rag::RagError::Unavailable(_)) => return Ok(fail("Document search is unavailable right now; use read_document instead.", "Search unavailable")),
                Err(err) => return Err(err.to_string()),
            };
            let passages: Vec<Value> = hits
                .iter()
                .enumerate()
                .map(|(i, h)| {
                    let m = &h["metadata"];
                    let source = m["kind"] == "source";
                    let body = h["body"].as_str().unwrap_or("");
                    let text = if body.chars().count() > 1400 { format!("{}…", body.chars().take(1400).collect::<String>()) } else { body.to_string() };
                    json!({
                        "n": i + 1,
                        "document": m["title"],
                        "documentId": m["document_id"],
                        "from": if source { format!("source {}: {}", m["n"].as_u64().unwrap_or(0) + 1, m["title"].as_str().unwrap_or("")) } else { "essay text".into() },
                        "url": if source { m["url"].as_str().filter(|u| !u.is_empty()) } else { None },
                        "score": (h["score"].as_f64().unwrap_or(0.0) * 1000.0).round() / 1000.0,
                        "text": text,
                    })
                })
                .collect();
            let n = passages.len();
            let note = if n > 0 { "Cite sources by title/url in the speaker notes." } else { "Nothing matched; try other words, or read_document the outline." };
            Ok(ok(json!({ "query": q, "passages": passages, "note": note }).to_string(), format!("{n} passages for \"{}\"", q.chars().take(40).collect::<String>())))
        }
    }
}
