//! Files the user gives a deck to build from (PDF, Word, text, photos),
//! read on the host and kept in the deck folder (`uploads/`), in the same
//! layout as the web: `uploads/manifest.json`, `uploads/source-N.txt`.
//!
//! Text extraction, best first:
//!   txt   as is
//!   docx  the document XML's text
//!   pdf   the text layer; a scan (almost no text) goes to OCR: the Hirara
//!         hub's `ocr_read`, then pdftoppm + tesseract
//!   image Hirara `ocr_read`, then a vision model; the picture itself is also
//!         saved to assets/ so the deck can use it

use std::io::Read;
use std::path::Path;
use std::sync::LazyLock;
use std::time::Duration;

use base64::Engine;
use regex::Regex;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use crate::images;
use crate::workspace;

pub const MAX_FILES: usize = 3;
pub const MAX_FILE_BYTES: usize = 20 * 1024 * 1024;
const MAX_TOTAL_BYTES: usize = 40 * 1024 * 1024;
const MAX_TEXT_CHARS: usize = 150_000;

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct UploadedSource {
    pub index: usize,
    pub name: String,
    #[serde(rename = "type")]
    pub kind: String,
    pub chars: usize,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub asset: Option<String>,
}

pub struct Upload {
    pub name: String,
    pub bytes: Vec<u8>,
}

fn kind_of(name: &str) -> Option<&'static str> {
    let n = name.to_lowercase();
    if n.ends_with(".pdf") {
        Some("pdf")
    } else if n.ends_with(".docx") {
        Some("docx")
    } else if n.ends_with(".txt") || n.ends_with(".md") {
        Some("txt")
    } else if [".png", ".jpg", ".jpeg", ".webp", ".gif"].iter().any(|e| n.ends_with(e)) {
        Some("image")
    } else {
        None
    }
}

pub fn validate(files: &[Upload]) -> Result<(), String> {
    if files.len() > MAX_FILES {
        return Err("Attach at most 3 files.".into());
    }
    if files.iter().any(|f| kind_of(&f.name).is_none()) {
        return Err("Use PDF, DOCX, TXT, PNG, JPG, WEBP or GIF files.".into());
    }
    if files.iter().any(|f| f.bytes.len() > MAX_FILE_BYTES) {
        return Err("Each file must be 20 MB or smaller.".into());
    }
    if files.iter().map(|f| f.bytes.len()).sum::<usize>() > MAX_TOTAL_BYTES {
        return Err("The files together must be 40 MB or smaller.".into());
    }
    Ok(())
}

static W_TAB: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"<w:tab\b[^>]*/>").unwrap());
static TAG: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"<[^>]+>").unwrap());
static ENTITY: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)&(amp|lt|gt|quot|apos|#\d+|#x[\da-f]+);").unwrap());
static GAPS: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"\n{3,}").unwrap());

fn xml_text(xml: &str) -> String {
    let s = W_TAB.replace_all(xml, "\t").replace("</w:p>", "\n");
    let s = TAG.replace_all(&s, "");
    let s = ENTITY.replace_all(&s, |c: &regex::Captures| {
        let e = c[1].to_lowercase();
        match e.as_str() {
            "amp" => "&".into(),
            "lt" => "<".into(),
            "gt" => ">".into(),
            "quot" => "\"".into(),
            "apos" => "'".into(),
            _ => {
                let code = if let Some(h) = e.strip_prefix("#x") { u32::from_str_radix(h, 16).ok() } else { e[1..].parse().ok() };
                code.and_then(char::from_u32).map(String::from).unwrap_or_default()
            }
        }
    });
    GAPS.replace_all(&s, "\n\n").trim().to_string()
}

fn docx_text(bytes: &[u8]) -> Result<String, String> {
    let mut zip = zip::ZipArchive::new(std::io::Cursor::new(bytes)).map_err(|_| "This DOCX could not be opened.".to_string())?;
    let mut f = zip.by_name("word/document.xml").map_err(|_| "This DOCX has no document text.".to_string())?;
    let mut xml = String::new();
    f.read_to_string(&mut xml).map_err(|e| e.to_string())?;
    Ok(xml_text(&xml))
}

/// Reads text off documents and pictures.
#[derive(Clone)]
pub struct Reader {
    pub http: reqwest::Client,
    pub hirara_url: String,
}

impl Reader {
    /// Hirara hub OCR (`ocr_read`): images and scanned PDFs.
    async fn hirara_ocr(&self, bytes: &[u8]) -> Result<String, String> {
        let body = json!({ "name": "ocr_read", "arguments": { "file_base64": base64::engine::general_purpose::STANDARD.encode(bytes) } });
        let res = self.http.post(format!("{}/call", self.hirara_url)).json(&body).timeout(Duration::from_secs(120)).send().await.map_err(|e| e.to_string())?;
        if !res.status().is_success() {
            return Err(format!("HiraraOCR {}", res.status().as_u16()));
        }
        let v: Value = res.json().await.map_err(|e| e.to_string())?;
        if let Some(e) = v["error"].as_str().filter(|e| !e.is_empty()) {
            return Err(e.to_string());
        }
        Ok(v["markdown"].as_str().filter(|t| !t.trim().is_empty()).or(v["text"].as_str()).unwrap_or("").trim().to_string())
    }

    /// pdftoppm + tesseract on the host (first 20 pages).
    async fn local_pdf_ocr(&self, bytes: &[u8]) -> Result<String, String> {
        let dir = std::env::temp_dir().join(format!("octoslides-ocr-{}", uuid::Uuid::new_v4()));
        tokio::fs::create_dir_all(&dir).await.map_err(|e| e.to_string())?;
        let result = async {
            let input = dir.join("source.pdf");
            tokio::fs::write(&input, bytes).await.map_err(|e| e.to_string())?;
            run("pdftoppm", &["-f", "1", "-l", "20", "-scale-to", "2000", "-png", &input.to_string_lossy(), &dir.join("page").to_string_lossy()], 120).await?;
            let mut pages = vec![];
            let mut rd = tokio::fs::read_dir(&dir).await.map_err(|e| e.to_string())?;
            while let Ok(Some(e)) = rd.next_entry().await {
                let n = e.file_name().to_string_lossy().to_string();
                if let Some(num) = n.strip_prefix("page-").and_then(|r| r.strip_suffix(".png")).and_then(|r| r.parse::<u32>().ok()) {
                    pages.push((num, e.path()));
                }
            }
            pages.sort();
            let mut text = vec![];
            for (_, p) in pages {
                text.push(run("tesseract", &[&p.to_string_lossy(), "stdout"], 30).await?.trim().to_string());
            }
            Ok(text.into_iter().filter(|t| !t.is_empty()).collect::<Vec<_>>().join("\n\n"))
        }
        .await;
        let _ = tokio::fs::remove_dir_all(&dir).await;
        result
    }

    /// A vision model reads the picture (the last resort).
    async fn vision_text(&self, db: Option<&sqlx::PgPool>, png: &[u8]) -> Result<String, String> {
        let pool = db.ok_or("no key store")?;
        let key = octo_common::llm::openrouter_key(pool).await.ok_or("no OpenRouter key")?;
        let model = octo_common::llm::model(pool, "octoslides_critic_model", "anthropic/claude-haiku-5.5").await;
        let body = json!({ "model": model, "max_tokens": 4000, "temperature": 0.1, "messages": [{ "role": "user", "content": [
            { "type": "image_url", "image_url": { "url": images::data_url("image/png", png) } },
            { "type": "text", "text": "Extract all readable text from this image. Preserve headings and reading order. Return only the text." }
        ] }] });
        let res = self.http.post("https://openrouter.ai/api/v1/chat/completions").bearer_auth(key).json(&body).timeout(Duration::from_secs(90)).send().await.map_err(|e| e.to_string())?;
        if !res.status().is_success() {
            return Err(format!("Image reading failed ({}).", res.status().as_u16()));
        }
        let v: Value = res.json().await.map_err(|e| e.to_string())?;
        Ok(v["choices"][0]["message"]["content"].as_str().unwrap_or("").trim().to_string())
    }

    /// Reads, stores and returns the sources (the caller indexes their text).
    pub async fn save(&self, db: Option<&sqlx::PgPool>, dir: &Path, files: Vec<Upload>) -> Result<Vec<(UploadedSource, String)>, String> {
        validate(&files)?;
        let mut out = vec![];
        for (i, file) in files.into_iter().enumerate() {
            let index = i + 1;
            let kind = kind_of(&file.name).expect("validated");
            let name: String = file.name.replace(['\r', '\n'], " ").chars().take(120).collect();
            let mut asset = None;
            let text = match kind {
                "txt" => String::from_utf8(file.bytes.clone()).map_err(|_| format!("{name} is not UTF-8 text."))?,
                "docx" => docx_text(&file.bytes)?,
                "pdf" => {
                    let bytes = file.bytes.clone();
                    let layer = tokio::task::spawn_blocking(move || pdf_extract::extract_text_from_mem(&bytes).unwrap_or_default()).await.unwrap_or_default();
                    if layer.trim().chars().count() >= 80 {
                        layer
                    } else {
                        match self.hirara_ocr(&file.bytes).await {
                            Ok(t) if !t.is_empty() => t,
                            _ => self.local_pdf_ocr(&file.bytes).await.unwrap_or(layer),
                        }
                    }
                }
                _ => {
                    let img = images::decode(&file.bytes).map_err(|e| format!("{name}: {e}"))?;
                    let safe = images::png(&images::fit(&img, 2400, 2400));
                    let path = format!("assets/upload-{index}.png");
                    workspace::write_bytes(dir, &path, &safe).await.map_err(|e| e.to_string())?;
                    asset = Some(path);
                    match self.hirara_ocr(&safe).await {
                        Ok(t) if !t.is_empty() => t,
                        _ => self.vision_text(db, &safe).await.unwrap_or_default(),
                    }
                }
            };
            if text.trim().is_empty() && kind != "image" {
                return Err(format!("Could not read text from {name}."));
            }
            let text: String = text.chars().take(MAX_TEXT_CHARS).collect();
            let ext = if kind == "image" { "bin" } else { kind };
            workspace::write_bytes(dir, &format!("uploads/source-{index}.{ext}"), &file.bytes).await.map_err(|e| e.to_string())?;
            workspace::write_text(dir, &format!("uploads/source-{index}.txt"), &text).await.map_err(|e| e.to_string())?;
            out.push((UploadedSource { index, name, kind: kind.into(), chars: text.chars().count(), asset }, text));
        }
        let manifest: Vec<&UploadedSource> = out.iter().map(|(s, _)| s).collect();
        workspace::write_text(dir, "uploads/manifest.json", &serde_json::to_string(&manifest).unwrap_or_default()).await.map_err(|e| e.to_string())?;
        Ok(out)
    }
}

async fn run(program: &str, args: &[&str], timeout_secs: u64) -> Result<String, String> {
    let fut = tokio::process::Command::new(program).args(args).kill_on_drop(true).output();
    let out = tokio::time::timeout(Duration::from_secs(timeout_secs), fut).await.map_err(|_| format!("{program} timed out"))?.map_err(|e| e.to_string())?;
    if !out.status.success() {
        return Err(format!("{program}: {}", String::from_utf8_lossy(&out.stderr).chars().rev().take(300).collect::<String>().chars().rev().collect::<String>()));
    }
    Ok(String::from_utf8_lossy(&out.stdout).to_string())
}

pub async fn sources(dir: &Path) -> Vec<UploadedSource> {
    tokio::fs::read_to_string(dir.join("uploads/manifest.json")).await.ok().and_then(|t| serde_json::from_str(&t).ok()).unwrap_or_default()
}

pub async fn text(dir: &Path, index: usize) -> Result<String, String> {
    if !(1..=MAX_FILES).contains(&index) {
        return Err("Invalid file number.".into());
    }
    if !sources(dir).await.iter().any(|s| s.index == index) {
        return Err("No such uploaded file.".into());
    }
    tokio::fs::read_to_string(dir.join(format!("uploads/source-{index}.txt"))).await.map_err(|e| e.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn docx_xml_to_text() {
        let xml = r#"<w:document><w:body><w:p><w:r><w:t>Compost &amp; soil</w:t></w:r></w:p><w:p><w:r><w:tab/><w:t>&#x2013; 40&#37;</w:t></w:r></w:p></w:body></w:document>"#;
        assert_eq!(xml_text(xml), "Compost & soil\n\t– 40%");
    }

    #[test]
    fn upload_rules() {
        let f = |n: &str, size: usize| Upload { name: n.into(), bytes: vec![0; size] };
        assert!(validate(&[f("a.pdf", 10), f("b.docx", 10), f("c.png", 10)]).is_ok());
        assert!(validate(&[f("a.exe", 10)]).is_err());
        assert!(validate(&(0..4).map(|_| f("a.pdf", 1)).collect::<Vec<_>>()).is_err());
        assert!(validate(&[f("a.pdf", MAX_FILE_BYTES + 1)]).is_err());
    }
}
