//! Octopilot AI marks on decks, applied on the host after every build and
//! again on every download (as on the web), so nothing the model writes can
//! remove them:
//!  - the visible badge, bottom-right of every slide (Free: always; Pro or an
//!    admin exemption: the owner may switch it off)
//!  - the deep mark (always): document properties naming Octopilot AI, the deck
//!    id and the generation time

use std::io::{Cursor, Read, Write};
use std::path::Path;
use std::sync::LazyLock;

use regex::Regex;
use sha2::{Digest, Sha256};
use sqlx::PgPool;

pub const WATERMARK_NAME: &str = "Octopilot AI Watermark";
const MEDIA_PATH: &str = "ppt/media/octopilot-ai-badge.png";
const REL_ID: &str = "rIdOctopilotAiBadge";
const REL_TYPE: &str = "http://schemas.openxmlformats.org/officeDocument/2006/relationships/image";
/// The same badge the web draws (rendered from its logo once): 605 x 164.
const BADGE: &[u8] = include_bytes!("badge.png");
const BADGE_ASPECT: f64 = 605.0 / 164.0;

#[derive(Debug, Clone, Copy, serde::Serialize)]
#[serde(rename_all = "camelCase")]
pub struct WatermarkState {
    pub enabled: bool,
    pub can_toggle: bool,
    pub reason: &'static str,
}

/// The owner's badge: shown or not, and whether they may switch it.
pub async fn watermark_state(db: Option<&PgPool>, email: &str, is_pro: bool, opt_out: bool) -> WatermarkState {
    if is_pro {
        return WatermarkState { enabled: !opt_out, can_toggle: true, reason: "pro" };
    }
    let policy: Option<(bool, Vec<String>)> = match db {
        Some(pool) => sqlx::query_as("SELECT free_watermark, exempt_emails FROM octoslides_policy WHERE id = 1").fetch_optional(pool).await.ok().flatten(),
        None => None,
    };
    let (free_watermark, exempt) = policy.unwrap_or((true, vec![]));
    let exempt = !free_watermark || exempt.iter().any(|e| e.eq_ignore_ascii_case(email));
    if exempt {
        WatermarkState { enabled: !opt_out, can_toggle: true, reason: "admin" }
    } else {
        WatermarkState { enabled: true, can_toggle: false, reason: "free" }
    }
}

fn esc(s: &str) -> String {
    s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;").replace('"', "&quot;")
}

/// Every picture block; the badge is the one carrying [WATERMARK_NAME].
static PIC: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"<p:pic>[\s\S]*?</p:pic>").unwrap());

fn remove_badge(xml: &str) -> String {
    PIC.replace_all(xml, |c: &regex::Captures| if c[0].contains(&format!(r#"name="{WATERMARK_NAME}""#)) { String::new() } else { c[0].to_string() }).to_string()
}
static SLD_SZ: LazyLock<Regex> = LazyLock::new(|| Regex::new(r#"<p:sldSz[^>]*cx="(\d+)"[^>]*cy="(\d+)""#).unwrap());
static CNV_ID: LazyLock<Regex> = LazyLock::new(|| Regex::new(r#"<p:cNvPr[^>]*\sid="(\d+)""#).unwrap());
static SLIDE: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^ppt/slides/slide\d+\.xml$").unwrap());
static PROPS_END: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(</[a-zA-Z:]+Properties>)\s*$").unwrap());

fn badge_xml(id: u64, x: i64, y: i64, cx: i64, cy: i64) -> String {
    format!(
        r#"<p:pic><p:nvPicPr><p:cNvPr id="{id}" name="{WATERMARK_NAME}" descr="Made with Octopilot AI (octopilotai.app)"/><p:cNvPicPr><a:picLocks noGrp="1" noSelect="1" noRot="1" noChangeAspect="1" noMove="1" noResize="1" noEditPoints="1" noAdjustHandles="1" noChangeArrowheads="1" noChangeShapeType="1" noCrop="1"/></p:cNvPicPr><p:nvPr userDrawn="1"/></p:nvPicPr><p:blipFill><a:blip r:embed="{REL_ID}"/><a:stretch><a:fillRect/></a:stretch></p:blipFill><p:spPr><a:xfrm><a:off x="{x}" y="{y}"/><a:ext cx="{cx}" cy="{cy}"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></p:spPr></p:pic>"#
    )
}

fn set_rel(rels: Option<&str>) -> String {
    let rel = format!(r#"<Relationship Id="{REL_ID}" Type="{REL_TYPE}" Target="../media/octopilot-ai-badge.png"/>"#);
    match rels {
        None => format!("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">{rel}</Relationships>"),
        Some(r) if r.contains(&format!(r#"Id="{REL_ID}""#)) => r.to_string(),
        Some(r) => r.replacen("</Relationships>", &format!("{rel}</Relationships>"), 1),
    }
}

fn upsert_tag(xml: &str, tag: &str, value: &str, attrs: &str) -> String {
    let re = Regex::new(&format!(r"<{t}(\s[^>]*)?(/>|>[\s\S]*?</{t}>)", t = regex::escape(tag))).unwrap();
    let el = format!("<{tag}{attrs}>{}</{tag}>", esc(value));
    if re.is_match(xml) {
        re.replace(xml, regex::NoExpand(&el)).to_string()
    } else {
        PROPS_END.replace(xml, format!("{}$1", el.replace('$', "$$"))).to_string()
    }
}

type Files = Vec<(String, Vec<u8>)>;

fn get<'a>(files: &'a Files, name: &str) -> Option<&'a [u8]> {
    files.iter().find(|(n, _)| n == name).map(|(_, b)| b.as_slice())
}
fn get_str(files: &Files, name: &str) -> Option<String> {
    get(files, name).map(|b| String::from_utf8_lossy(b).to_string())
}
fn put(files: &mut Files, name: &str, data: Vec<u8>) {
    match files.iter_mut().find(|(n, _)| n == name) {
        Some(f) => f.1 = data,
        None => files.push((name.to_string(), data)),
    }
}

fn deep_mark(files: &mut Files, deck_id: &str) {
    let now = chrono::Utc::now().format("%Y-%m-%dT%H:%M:%SZ").to_string();
    let fingerprint = hex::encode(Sha256::digest(format!("octopilot-ai:{deck_id}").as_bytes()))[..24].to_string();

    let mut core = get_str(files, "docProps/core.xml").unwrap_or_else(|| {
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<cp:coreProperties xmlns:cp=\"http://schemas.openxmlformats.org/package/2006/metadata/core-properties\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\" xmlns:dcterms=\"http://purl.org/dc/terms/\" xmlns:dcmitype=\"http://purl.org/dc/dcmitype/\" xmlns:xsi=\"http://www.w3.org/2001/XMLSchema-instance\"></cp:coreProperties>".into()
    });
    core = upsert_tag(&core, "dc:creator", "Octopilot AI", "");
    core = upsert_tag(&core, "cp:lastModifiedBy", "Octopilot AI", "");
    core = upsert_tag(&core, "dc:description", &format!("Generated with OctoSlides by Octopilot AI (https://octopilotai.app). Deck {fingerprint}."), "");
    core = upsert_tag(&core, "cp:keywords", "Octopilot AI; OctoSlides", "");
    core = upsert_tag(&core, "dc:identifier", &format!("octopilot-ai:{fingerprint}"), "");
    core = upsert_tag(&core, "dcterms:modified", &now, r#" xsi:type="dcterms:W3CDTF""#);
    put(files, "docProps/core.xml", core.into_bytes());

    if let Some(app) = get_str(files, "docProps/app.xml") {
        let app = upsert_tag(&app, "Application", "Octopilot AI OctoSlides", "");
        let app = upsert_tag(&app, "Company", "Octopilot AI", "");
        put(files, "docProps/app.xml", app.into_bytes());
    }

    let props = [
        ("GeneratedBy", "Octopilot AI".to_string()),
        ("Generator", "OctoSlides".to_string()),
        ("GeneratorUrl", "https://octopilotai.app".to_string()),
        ("OctopilotDeckId", fingerprint),
        ("OctopilotGeneratedAt", now),
    ];
    let custom = format!(
        "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n<Properties xmlns=\"http://schemas.openxmlformats.org/officeDocument/2006/custom-properties\" xmlns:vt=\"http://schemas.openxmlformats.org/officeDocument/2006/docPropsVTypes\">{}</Properties>",
        props
            .iter()
            .enumerate()
            .map(|(i, (n, v))| format!(r#"<property fmtid="{{D5CDD505-2E9C-101B-9397-08002B2CF9AE}}" pid="{}" name="{n}"><vt:lpwstr>{}</vt:lpwstr></property>"#, i + 2, esc(v)))
            .collect::<String>()
    );
    put(files, "docProps/custom.xml", custom.into_bytes());

    if let Some(rels) = get_str(files, "_rels/.rels") {
        if !rels.contains("docProps/custom.xml") {
            let rels = rels.replacen("</Relationships>", r#"<Relationship Id="rIdOctopilotCustom" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/custom-properties" Target="docProps/custom.xml"/></Relationships>"#, 1);
            put(files, "_rels/.rels", rels.into_bytes());
        }
    }
    let types = get_str(files, "[Content_Types].xml").unwrap_or_default();
    let mut next = types.clone();
    if !next.contains(r#"PartName="/docProps/custom.xml""#) {
        next = next.replacen("</Types>", r#"<Override PartName="/docProps/custom.xml" ContentType="application/vnd.openxmlformats-officedocument.custom-properties+xml"/></Types>"#, 1);
    }
    if !next.to_lowercase().contains(r#"extension="png""#) {
        next = next.replacen("</Types>", r#"<Default Extension="png" ContentType="image/png"/></Types>"#, 1);
    }
    if next != types {
        put(files, "[Content_Types].xml", next.into_bytes());
    }
}

/// The deck with the badge applied (or removed) and the deep mark. Idempotent.
pub fn stamp(input: &[u8], watermark: bool, deck_id: &str) -> Result<Vec<u8>, String> {
    let mut zip = zip::ZipArchive::new(Cursor::new(input)).map_err(|e| format!("not a deck: {e}"))?;
    let mut files: Files = Vec::with_capacity(zip.len());
    for i in 0..zip.len() {
        let mut f = zip.by_index(i).map_err(|e| e.to_string())?;
        if f.is_dir() {
            continue; // folder entries upset cloud editors
        }
        let mut buf = Vec::with_capacity(f.size() as usize);
        f.read_to_end(&mut buf).map_err(|e| e.to_string())?;
        files.push((f.name().to_string(), buf));
    }

    let pres = get_str(&files, "ppt/presentation.xml").unwrap_or_default();
    let (slide_w, slide_h) = SLD_SZ
        .captures(&pres)
        .map(|c| (c[1].parse::<f64>().unwrap_or(12192000.0), c[2].parse::<f64>().unwrap_or(6858000.0)))
        .unwrap_or((12192000.0, 6858000.0));
    let emu_in = 914400.0;
    let scale = slide_w / 12192000.0;
    let cy = (0.3 * emu_in * scale).round() as i64;
    let cx = (cy as f64 * BADGE_ASPECT).round() as i64;
    let margin = (0.22 * emu_in * scale).round() as i64;
    let (x, y) = (slide_w as i64 - cx - margin, slide_h as i64 - cy - margin);

    let slides: Vec<String> = files.iter().map(|(n, _)| n.clone()).filter(|n| SLIDE.is_match(n)).collect();
    for path in slides {
        let mut xml = remove_badge(&get_str(&files, &path).unwrap_or_default());
        if watermark {
            let id = CNV_ID.captures_iter(&xml).filter_map(|c| c[1].parse::<u64>().ok()).max().unwrap_or(1) + 1;
            // last child of spTree: drawn above everything the model placed
            if let Some(i) = xml.rfind("</p:spTree>") {
                xml.insert_str(i, &badge_xml(id, x, y, cx, cy));
            }
        }
        let rels_path = format!("{}.rels", path.replacen("ppt/slides/", "ppt/slides/_rels/", 1));
        let rels = get_str(&files, &rels_path);
        if watermark {
            put(&mut files, &rels_path, set_rel(rels.as_deref()).into_bytes());
        } else if let Some(r) = rels.filter(|r| r.contains(&format!(r#"Id="{REL_ID}""#))) {
            let re = Regex::new(&format!(r#"<Relationship [^>]*Id="{REL_ID}"[^>]*/>"#)).unwrap();
            put(&mut files, &rels_path, re.replace(&r, "").to_string().into_bytes());
        }
        put(&mut files, &path, xml.into_bytes());
    }
    if watermark {
        put(&mut files, MEDIA_PATH, BADGE.to_vec());
    } else {
        files.retain(|(n, _)| n != MEDIA_PATH);
    }
    deep_mark(&mut files, deck_id);

    let mut out = Cursor::new(Vec::with_capacity(input.len() + BADGE.len()));
    {
        let mut w = zip::ZipWriter::new(&mut out);
        let opts = zip::write::SimpleFileOptions::default().compression_method(zip::CompressionMethod::Deflated);
        // [Content_Types].xml first, as Office writes it
        files.sort_by_key(|(n, _)| n != "[Content_Types].xml");
        for (name, data) in &files {
            w.start_file(name.as_str(), opts).map_err(|e| e.to_string())?;
            w.write_all(data).map_err(|e| e.to_string())?;
        }
        w.finish().map_err(|e| e.to_string())?;
    }
    Ok(out.into_inner())
}

/// Stamps out/deck.pptx in place (atomically), keeping it writable for the sandbox.
pub async fn stamp_file(dir: &Path, watermark: bool, deck_id: &str) -> Result<(), String> {
    let file = dir.join("out/deck.pptx");
    let Ok(input) = tokio::fs::read(&file).await else { return Ok(()) };
    let deck_id = deck_id.to_string();
    let out = tokio::task::spawn_blocking(move || stamp(&input, watermark, &deck_id)).await.map_err(|e| e.to_string())??;
    let tmp = dir.join("out/deck.pptx.stamp");
    tokio::fs::write(&tmp, out).await.map_err(|e| e.to_string())?;
    crate::workspace::own_to_sandbox(&tmp);
    tokio::fs::rename(&tmp, &file).await.map_err(|e| e.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tiny_deck() -> Vec<u8> {
        let mut out = Cursor::new(Vec::new());
        {
            let mut w = zip::ZipWriter::new(&mut out);
            let o = zip::write::SimpleFileOptions::default();
            for (n, d) in [
                ("[Content_Types].xml", r#"<?xml version="1.0"?><Types xmlns="x"></Types>"#),
                ("_rels/.rels", r#"<Relationships xmlns="x"></Relationships>"#),
                ("ppt/presentation.xml", r#"<p:presentation><p:sldSz cx="12192000" cy="6858000"/></p:presentation>"#),
                ("ppt/slides/slide1.xml", r#"<p:sld><p:cSld><p:spTree><p:sp><p:nvSpPr><p:cNvPr id="4" name="Title"/></p:nvSpPr></p:sp></p:spTree></p:cSld></p:sld>"#),
            ] {
                w.start_file(n, o).unwrap();
                w.write_all(d.as_bytes()).unwrap();
            }
            w.finish().unwrap();
        }
        out.into_inner()
    }

    fn has(deck: &[u8], name: &str) -> bool {
        zip::ZipArchive::new(Cursor::new(deck)).is_ok_and(|mut z| z.by_name(name).is_ok())
    }

    fn read(deck: &[u8], name: &str) -> Option<String> {
        let mut z = zip::ZipArchive::new(Cursor::new(deck)).ok()?;
        let mut f = z.by_name(name).ok()?;
        let mut s = String::new();
        f.read_to_string(&mut s).ok()?;
        Some(s)
    }

    #[test]
    fn badge_on_off_and_deep_mark() {
        let on = stamp(&tiny_deck(), true, "d1").unwrap();
        let slide = read(&on, "ppt/slides/slide1.xml").unwrap();
        assert_eq!(slide.matches(WATERMARK_NAME).count(), 1);
        assert!(slide.contains(r#"id="5""#), "the badge takes the next free id");
        assert!(has(&on, MEDIA_PATH));
        assert!(read(&on, "ppt/slides/_rels/slide1.xml.rels").unwrap().contains(REL_ID));
        assert!(read(&on, "docProps/custom.xml").unwrap().contains("OctopilotDeckId"));
        assert!(read(&on, "docProps/core.xml").unwrap().contains("<dc:creator>Octopilot AI</dc:creator>"));
        // stamping again does not add a second badge
        let twice = stamp(&on, true, "d1").unwrap();
        assert_eq!(read(&twice, "ppt/slides/slide1.xml").unwrap().matches(WATERMARK_NAME).count(), 1);
        // switching off removes it but keeps the deep mark
        let off = stamp(&twice, false, "d1").unwrap();
        assert!(!read(&off, "ppt/slides/slide1.xml").unwrap().contains(WATERMARK_NAME));
        assert!(!has(&off, MEDIA_PATH));
        assert!(read(&off, "docProps/custom.xml").is_some());
    }
}
