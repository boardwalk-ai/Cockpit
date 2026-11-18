//! OctoSlides backend.

use octoslides_api::{app, config::Config, AppState};
use tokio::net::TcpListener;

#[tokio::main]
async fn main() {
    let config = Config::from_env();
    let filter = tracing_subscriber::EnvFilter::try_from_default_env()
        .unwrap_or_else(|_| "octoslides_api=info,octo_common=info,tower_http=info".into());
    if config.log_format == "json" {
        tracing_subscriber::fmt().json().with_current_span(true).with_env_filter(filter).init();
    } else {
        tracing_subscriber::fmt().with_env_filter(filter).init();
    }

    let (bind, port) = (config.bind.clone(), config.port);
    let state = AppState::connect(config).await.expect("start octoslides-api");
    octoslides_api::start_sweeper(state.clone());
    let listener = TcpListener::bind((bind.as_str(), port)).await.expect("bind");
    tracing::info!("octoslides-api listening on http://{bind}:{port}");
    axum::serve(listener, app(state))
        .with_graceful_shutdown(shutdown())
        .await
        .expect("serve");
}

/// Ctrl-C or SIGTERM (systemd stop): stop accepting, finish in-flight requests.
async fn shutdown() {
    let ctrl_c = async {
        let _ = tokio::signal::ctrl_c().await;
    };
    #[cfg(unix)]
    let term = async {
        if let Ok(mut s) = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate()) {
            s.recv().await;
        }
    };
    #[cfg(not(unix))]
    let term = std::future::pending::<()>();
    tokio::select! { _ = ctrl_c => {}, _ = term => {} }
    tracing::info!("shutting down");
}
