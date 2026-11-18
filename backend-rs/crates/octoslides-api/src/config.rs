//! Settings from the environment. Everything has a dev default, so
//! `cargo run -p octoslides-api` starts with no setup (dev auth, no DB).
//!
//! Decks are shared with octopilotai.app: the same database tables, the same
//! work folders (`OCTOSLIDES_WORK_DIR`) and the same sandbox image.

use std::path::PathBuf;

#[derive(Debug, Clone)]
pub struct Config {
    /// The shared octopilot DB: users, decks, memory, documents, keys.
    /// None = dev: identities from the token, no decks saved.
    pub octopilot_database_url: Option<String>,
    /// Empty = dev auth: the `X-User-Id` header is trusted.
    pub firebase_project_id: String,
    pub port: u16,
    pub bind: String,
    pub log_format: String,
    /// One folder per deck, shared with the web app.
    pub work_dir: PathBuf,
    pub sandbox_image: String,
    /// Sandbox jobs at once (LibreOffice and node builds are CPU heavy).
    pub sandbox_slots: usize,
    pub gyrfalcon_url: String,
    /// Hirara hub (`/call` with ocr_read, pdf_read, office_read).
    pub hirara_url: String,
    /// Feature flags and the invite list from the admin app.
    pub access_gate: bool,
    pub admin_emails: Vec<String>,
}

impl Config {
    pub fn from_env() -> Self {
        Self {
            octopilot_database_url: non_empty("OCTOPILOT_DATABASE_URL"),
            firebase_project_id: std::env::var("FIREBASE_PROJECT_ID").unwrap_or_default(),
            port: std::env::var("PORT").ok().and_then(|p| p.parse().ok()).unwrap_or(8797),
            bind: std::env::var("BIND").unwrap_or_else(|_| "0.0.0.0".into()),
            log_format: std::env::var("LOG_FORMAT").unwrap_or_else(|_| "text".into()),
            work_dir: non_empty("OCTOSLIDES_WORK_DIR")
                .map(PathBuf::from)
                .unwrap_or_else(|| PathBuf::from("/var/lib/octoslides")),
            sandbox_image: non_empty("OCTOSLIDES_SANDBOX_IMAGE").unwrap_or_else(|| "octoslides-sandbox:2".into()),
            sandbox_slots: std::env::var("OCTOSLIDES_MAX_CONCURRENT").ok().and_then(|v| v.parse().ok()).unwrap_or(2),
            gyrfalcon_url: non_empty("GYRFALCON_URL").unwrap_or_else(|| "http://127.0.0.1:7700".into()),
            hirara_url: non_empty("HIRARA_URL").unwrap_or_else(|| "http://127.0.0.1:8080".into()),
            access_gate: std::env::var("ACCESS_GATE").map(|v| v != "false" && v != "0").unwrap_or(false),
            admin_emails: std::env::var("ADMIN_EMAILS")
                .unwrap_or_default()
                .split(',')
                .map(|s| s.trim().to_lowercase())
                .filter(|s| !s.is_empty())
                .collect(),
        }
    }

    /// A config for tests and local runs: dev auth, no database.
    pub fn dev(work_dir: PathBuf) -> Self {
        Self {
            octopilot_database_url: None,
            firebase_project_id: String::new(),
            port: 0,
            bind: "127.0.0.1".into(),
            log_format: "text".into(),
            work_dir,
            sandbox_image: "octoslides-sandbox:2".into(),
            sandbox_slots: 1,
            gyrfalcon_url: "http://127.0.0.1:7700".into(),
            hirara_url: "http://127.0.0.1:8080".into(),
            access_gate: false,
            admin_emails: vec![],
        }
    }
}

fn non_empty(key: &str) -> Option<String> {
    std::env::var(key).ok().filter(|s| !s.trim().is_empty())
}
