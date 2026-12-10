pub mod db;
pub mod handlers;
pub mod models;
pub mod schema;
pub mod sizing;
pub mod views;

use std::sync::Arc;

use axum::Router;
use axum::routing::get;

use crate::db::DbPool;

#[derive(Clone)]
pub struct AppState {
    pub db: DbPool,
    pub views: Arc<minijinja::Environment<'static>>,
}

impl AppState {
    pub fn new(db: DbPool) -> Self {
        Self {
            db,
            views: Arc::new(views::environment()),
        }
    }
}

pub fn router(state: AppState) -> Router {
    Router::new()
        .route("/plaintext", get(handlers::plaintext))
        .route("/json", get(handlers::json))
        .route("/db", get(handlers::db))
        .route("/queries", get(handlers::queries))
        .route("/updates", get(handlers::updates))
        .route("/fortunes", get(handlers::fortunes))
        .with_state(state)
}
