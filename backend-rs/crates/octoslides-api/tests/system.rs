//! The setup-stage endpoints, with dev auth and no database.

use axum::body::Body;
use axum::http::{Request, StatusCode};
use http_body_util::BodyExt;
use octoslides_api::{app, config::Config, AppState};
use tower::ServiceExt;

async fn app_with(firebase_project_id: &str) -> axum::Router {
    let mut config = Config::dev(std::env::temp_dir().join("octoslides-test"));
    config.firebase_project_id = firebase_project_id.into();
    app(AppState::connect(config).await.unwrap())
}

async fn dev_app() -> axum::Router {
    app_with("").await
}

async fn json(res: axum::response::Response) -> serde_json::Value {
    serde_json::from_slice(&res.into_body().collect().await.unwrap().to_bytes()).unwrap()
}

#[tokio::test]
async fn health_answers() {
    let res = dev_app().await.oneshot(Request::get("/health").body(Body::empty()).unwrap()).await.unwrap();
    assert_eq!(res.status(), StatusCode::OK);
    assert_eq!(json(res).await["service"], "octoslides-api");
}

#[tokio::test]
async fn me_needs_a_token_when_auth_is_on() {
    let res = app_with("octopilot-test").await.oneshot(Request::get("/v1/me").body(Body::empty()).unwrap()).await.unwrap();
    assert_eq!(res.status(), StatusCode::UNAUTHORIZED);
}

#[tokio::test]
async fn me_is_the_dev_user_when_auth_is_off() {
    let res = dev_app().await.oneshot(Request::get("/v1/me").body(Body::empty()).unwrap()).await.unwrap();
    assert_eq!(res.status(), StatusCode::OK);
    assert_eq!(json(res).await["uid"], "dev-user");
}

#[tokio::test]
async fn me_in_dev_auth() {
    let req = Request::get("/v1/me").header("x-user-id", "dev-user").body(Body::empty()).unwrap();
    let res = dev_app().await.oneshot(req).await.unwrap();
    assert_eq!(res.status(), StatusCode::OK);
    assert_eq!(json(res).await["uid"], "dev-user");
}
