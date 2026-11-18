//! OctoSlides backend: the slide-deck designer behind the Octopilot app's
//! Create → OctoSlides, sharing decks, memory and documents with
//! octopilotai.app through the octopilot database and the deck folders.

pub mod agent;
pub mod attachments;
pub mod cancel;
pub mod config;
pub mod db;
pub mod images;
pub mod llm;
pub mod memory;
pub mod prompt;
pub mod rag;
pub mod routes;
pub mod runs;
pub mod safe_fetch;
pub mod sandbox;
pub mod stamp;
pub mod tools;
pub mod workspace;

use std::sync::Arc;
use std::time::Duration;

use axum::extract::DefaultBodyLimit;
use axum::http::{header, HeaderName, Method};
use axum::routing::{delete, get, post};
use axum::Router;
use octo_common::identity::UserIdCache;
use octo_common::{FirebaseAuth, HasFirebase};
use sqlx::PgPool;
use tower_http::cors::{Any, CorsLayer};
use tower_http::request_id::{MakeRequestUuid, PropagateRequestIdLayer, SetRequestIdLayer};
use tower_http::trace::TraceLayer;

use crate::config::Config;

#[derive(Clone)]
pub struct AppState {
    pub config: Arc<Config>,
    pub http: reqwest::Client,
    pub firebase: FirebaseAuth,
    pub octopilot: Option<PgPool>,
    pub user_ids: UserIdCache,
    pub access: Option<octo_common::access::Access>,
    pub runs: runs::Runs,
    pub sandbox: sandbox::Sandbox,
    pub gyr: rag::Gyrfalcon,
    pub reader: attachments::Reader,
}

impl HasFirebase for AppState {
    fn firebase(&self) -> &FirebaseAuth {
        &self.firebase
    }
}

impl AppState {
    pub async fn connect(config: Config) -> Result<Self, Box<dyn std::error::Error>> {
        let octopilot = match &config.octopilot_database_url {
            Some(url) => Some(octo_common::db::connect(url, 10).await?),
            None => {
                tracing::warn!("OCTOPILOT_DATABASE_URL not set — dev identities, decks are not saved");
                None
            }
        };
        let http = reqwest::Client::builder().user_agent("octoslides-api/0.1").timeout(Duration::from_secs(200)).build()?;
        if config.firebase_project_id.trim().is_empty() {
            tracing::warn!("FIREBASE_PROJECT_ID empty — auth disabled, X-User-Id trusted (dev only)");
        }
        let access = match (&octopilot, config.access_gate) {
            (Some(pool), true) => {
                let a = octo_common::access::Access::new(pool.clone(), config.admin_emails.clone());
                a.ensure_schema().await?;
                Some(a)
            }
            _ => None,
        };
        tokio::fs::create_dir_all(&config.work_dir).await.ok();
        Ok(Self {
            firebase: FirebaseAuth::new(config.firebase_project_id.clone(), http.clone()),
            runs: runs::Runs::new(octopilot.clone(), config.work_dir.clone()),
            sandbox: sandbox::Sandbox::new(config.sandbox_image.clone(), config.sandbox_slots),
            gyr: rag::Gyrfalcon::new(config.gyrfalcon_url.clone(), http.clone()),
            reader: attachments::Reader { http: http.clone(), hirara_url: config.hirara_url.clone() },
            config: Arc::new(config),
            http,
            octopilot,
            user_ids: UserIdCache::default(),
            access,
        })
    }
}

pub fn app(state: AppState) -> Router {
    use routes::{decks, memory, system};
    let request_id = HeaderName::from_static("x-request-id");
    Router::new()
        .route("/health", get(system::health))
        .route("/v1/me", get(system::me))
        .route("/v1/decks", get(decks::list).post(decks::create))
        .route("/v1/decks/:id", get(decks::get_one).delete(decks::delete))
        .route("/v1/decks/:id/events", get(decks::events))
        .route("/v1/decks/:id/answer", post(decks::answer))
        .route("/v1/decks/:id/messages", post(decks::message))
        .route("/v1/decks/:id/stop", post(decks::stop))
        .route("/v1/decks/:id/file", get(decks::file))
        .route("/v1/decks/:id/slides/:n", get(decks::slide))
        .route("/v1/memory", get(memory::list))
        .route("/v1/memory/:id", delete(memory::forget))
        // three files of up to 20 MB, plus the form
        .layer(DefaultBodyLimit::max(64 * 1024 * 1024))
        .with_state(state)
        .layer(TraceLayer::new_for_http())
        .layer(PropagateRequestIdLayer::new(request_id.clone()))
        .layer(SetRequestIdLayer::new(request_id, MakeRequestUuid))
        .layer(
            CorsLayer::new()
                .allow_origin(Any)
                .allow_methods([Method::GET, Method::POST, Method::PUT, Method::PATCH, Method::DELETE])
                .allow_headers([header::AUTHORIZATION, header::CONTENT_TYPE, HeaderName::from_static("x-user-id")]),
        )
}

/// Removes decks past their 30 days (rows here, folders and upload index too).
pub fn start_sweeper(state: AppState) {
    let Some(pool) = state.octopilot.clone() else { return };
    tokio::spawn(async move {
        loop {
            for id in db::expire(&pool).await {
                rag::remove_uploads(&state.gyr, &id).await;
                workspace::remove(&state.config.work_dir, &state.config.work_dir.join(&id)).await;
            }
            tokio::time::sleep(Duration::from_secs(30 * 60)).await;
        }
    });
}
