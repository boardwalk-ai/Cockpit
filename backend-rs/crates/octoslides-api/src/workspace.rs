//! One folder per deck, mounted at /work in the sandbox (shared with the web):
//!   build.js and other text files the model writes
//!   assets/  images fetched on the host (the sandbox has no network)
//!   uploads/ the user's source files and their extracted text
//!   out/     deck.pptx, layout.json and render/slide-N.png from the sandbox

use std::path::{Component, Path, PathBuf};

use regex::Regex;
use std::sync::LazyLock;

const SANDBOX_UID: u32 = 10001;
const MAX_TEXT_FILE: usize = 400 * 1024;
static TEXT_EXT: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"(?i)\.(m?js|json|md|txt|csv|svg)$").unwrap());
static SAFE_PATH: LazyLock<Regex> = LazyLock::new(|| Regex::new(r"^[A-Za-z0-9_\-./]+$").unwrap());

#[derive(Debug)]
pub struct WorkspaceError(pub String);

impl std::fmt::Display for WorkspaceError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(&self.0)
    }
}
impl std::error::Error for WorkspaceError {}

fn err(m: impl Into<String>) -> WorkspaceError {
    WorkspaceError(m.into())
}

/// The sandbox runs as uid 10001 and must be able to write what we create.
#[cfg(unix)]
pub fn own_to_sandbox(path: &Path) {
    use std::os::unix::fs::chown;
    if is_root() {
        let _ = chown(path, Some(SANDBOX_UID), Some(SANDBOX_UID));
    }
}

#[cfg(unix)]
fn is_root() -> bool {
    std::fs::metadata("/proc/self").map(|m| {
        use std::os::unix::fs::MetadataExt;
        m.uid() == 0
    }).unwrap_or(false)
}

#[cfg(not(unix))]
pub fn own_to_sandbox(_path: &Path) {
    let _ = SANDBOX_UID;
}

pub async fn create(root: &Path, id: &str) -> std::io::Result<PathBuf> {
    let dir = root.join(id);
    for sub in ["", "assets", "out"] {
        let p = if sub.is_empty() { dir.clone() } else { dir.join(sub) };
        tokio::fs::create_dir_all(&p).await?;
        own_to_sandbox(&p);
    }
    Ok(dir)
}

pub async fn remove(root: &Path, dir: &Path) {
    if dir.starts_with(root) && dir != root {
        let _ = tokio::fs::remove_dir_all(dir).await;
    }
}

/// A model-supplied relative path inside the workspace, or an error.
pub fn resolve(dir: &Path, path: &str) -> Result<PathBuf, WorkspaceError> {
    if path.is_empty() || path.len() > 200 || !SAFE_PATH.is_match(path) || path.contains("..") || path.starts_with('/') {
        return Err(err("Use a simple relative path like build.js or assets/logo.png."));
    }
    let rel = Path::new(path);
    if rel.components().any(|c| !matches!(c, Component::Normal(_) | Component::CurDir)) {
        return Err(err("Path is outside the workspace."));
    }
    Ok(dir.join(rel))
}

pub async fn write_text(dir: &Path, path: &str, content: &str) -> Result<usize, WorkspaceError> {
    if !TEXT_EXT.is_match(path) {
        return Err(err("Only .js, .mjs, .json, .md, .txt, .csv and .svg files can be written."));
    }
    if path.starts_with("out/") {
        return Err(err("out/ is written by the build script, not directly."));
    }
    let bytes = content.len();
    if bytes > MAX_TEXT_FILE {
        return Err(err(format!("File is {bytes} bytes; the limit is {MAX_TEXT_FILE}.")));
    }
    write_bytes(dir, path, content.as_bytes()).await?;
    Ok(bytes)
}

pub async fn write_bytes(dir: &Path, path: &str, data: &[u8]) -> Result<(), WorkspaceError> {
    let full = resolve(dir, path)?;
    if let Some(parent) = full.parent() {
        tokio::fs::create_dir_all(parent).await.map_err(|e| err(e.to_string()))?;
        own_to_sandbox(parent);
    }
    tokio::fs::write(&full, data).await.map_err(|e| err(e.to_string()))?;
    own_to_sandbox(&full);
    Ok(())
}

pub async fn read_text(dir: &Path, path: &str) -> Result<String, WorkspaceError> {
    let full = resolve(dir, path)?;
    if !TEXT_EXT.is_match(path) {
        return Err(err("Only text files can be read."));
    }
    let text = tokio::fs::read_to_string(&full).await.map_err(|_| err(format!("{path} does not exist.")))?;
    Ok(if text.chars().count() > 60_000 {
        format!("{}\n…[truncated]", text.chars().take(60_000).collect::<String>())
    } else {
        text
    })
}

pub struct FileInfo {
    pub path: String,
    pub bytes: u64,
}

pub async fn list(dir: &Path) -> Vec<FileInfo> {
    let mut out = vec![];
    let mut stack = vec![String::new()];
    while let Some(sub) = stack.pop() {
        let Ok(mut rd) = tokio::fs::read_dir(dir.join(&sub)).await else { continue };
        while let Ok(Some(e)) = rd.next_entry().await {
            let name = e.file_name().to_string_lossy().to_string();
            let rel = if sub.is_empty() { name } else { format!("{sub}/{name}") };
            match e.metadata().await {
                Ok(m) if m.is_dir() => stack.push(rel),
                Ok(m) => out.push(FileInfo { path: rel, bytes: m.len() }),
                Err(_) => {}
            }
        }
    }
    out.sort_by(|a, b| a.path.cmp(&b.path));
    out
}

pub struct DeckInfo {
    pub exists: bool,
    pub bytes: u64,
    pub modified: Option<std::time::SystemTime>,
}

pub async fn deck_info(dir: &Path) -> DeckInfo {
    match tokio::fs::metadata(dir.join("out/deck.pptx")).await {
        Ok(m) => DeckInfo { exists: true, bytes: m.len(), modified: m.modified().ok() },
        Err(_) => DeckInfo { exists: false, bytes: 0, modified: None },
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn paths_stay_inside() {
        let d = Path::new("/w/x");
        assert!(resolve(d, "build.js").is_ok());
        assert!(resolve(d, "assets/a.png").is_ok());
        for bad in ["../etc/passwd", "/etc/passwd", "a/../../b", "", "a b.js", "x\\y.js"] {
            assert!(resolve(d, bad).is_err(), "{bad}");
        }
    }
}
