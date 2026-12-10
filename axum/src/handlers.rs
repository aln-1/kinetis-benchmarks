use axum::Json;
use axum::extract::{Query, State};
use axum::http::StatusCode;
use axum::response::{Html, IntoResponse, Response};
use diesel::prelude::*;
use diesel_async::{AsyncMysqlConnection, RunQueryDsl};
use rand::RngExt as _;
use serde::{Deserialize, Serialize};

use crate::AppState;
use crate::models::{Fortune, World};
use crate::schema::{fortune, world};

const WORLD_ROWS: u32 = 10_000;

#[derive(Serialize)]
pub struct Message {
    pub message: &'static str,
}

/// `?queries=N`, read as text so a non-numeric value falls back to 1 instead of a `400`.
#[derive(Deserialize)]
pub struct Queries {
    pub queries: Option<String>,
}

impl Queries {
    /// The row count, clamped to 1..=500. Missing, blank, or non-numeric gives 1.
    pub fn count(&self) -> usize {
        self.queries
            .as_deref()
            .and_then(|raw| raw.trim().parse::<i64>().ok())
            .map_or(1, clamp_queries)
    }
}

pub fn clamp_queries(requested: i64) -> usize {
    // The clamp keeps the value in 1..=500, so the cast can't truncate.
    requested.clamp(1, 500) as usize
}

/// A failed query or render: a `500` with no details, like a production error page.
pub struct AppError;

impl<E: std::error::Error> From<E> for AppError {
    fn from(_: E) -> Self {
        Self
    }
}

impl IntoResponse for AppError {
    fn into_response(self) -> Response {
        StatusCode::INTERNAL_SERVER_ERROR.into_response()
    }
}

pub async fn plaintext() -> &'static str {
    "Hello, World!"
}

pub async fn json() -> Json<Message> {
    Json(Message {
        message: "Hello, World!",
    })
}

pub async fn db(State(state): State<AppState>) -> Result<Json<World>, AppError> {
    let mut conn = state.db.get().await?;

    Ok(Json(find_world(&mut conn, random_id()).await?))
}

pub async fn queries(
    State(state): State<AppState>,
    Query(queries): Query<Queries>,
) -> Result<Json<Vec<World>>, AppError> {
    let count = queries.count();
    let mut conn = state.db.get().await?;
    let mut worlds = Vec::with_capacity(count);
    for _ in 0..count {
        worlds.push(find_world(&mut conn, random_id()).await?);
    }

    Ok(Json(worlds))
}

pub async fn updates(
    State(state): State<AppState>,
    Query(queries): Query<Queries>,
) -> Result<Json<Vec<World>>, AppError> {
    let count = queries.count();
    let mut conn = state.db.get().await?;
    let mut worlds = Vec::with_capacity(count);
    for _ in 0..count {
        let mut world = find_world(&mut conn, random_id()).await?;
        world.random_number = new_random_number(world.random_number);

        // One UPDATE per row, no batching.
        diesel::update(world::table.find(world.id))
            .set(world::random_number.eq(world.random_number))
            .execute(&mut conn)
            .await?;

        worlds.push(world);
    }

    Ok(Json(worlds))
}

pub async fn fortunes(State(state): State<AppState>) -> Result<Html<String>, AppError> {
    let mut conn = state.db.get().await?;
    let mut fortunes = fortune::table.select(Fortune::as_select()).load(&mut conn).await?;
    fortunes.push(Fortune {
        id: 0,
        message: "Additional fortune added at request time.".to_owned(),
    });
    sort_fortunes(&mut fortunes);

    Ok(Html(render_fortunes(&state.views, &fortunes)?))
}

/// Sort by message in byte order, as PHP's `<=>` on strings does.
pub fn sort_fortunes(fortunes: &mut [Fortune]) {
    fortunes.sort_unstable_by(|a, b| a.message.as_bytes().cmp(b.message.as_bytes()));
}

pub fn render_fortunes(
    views: &minijinja::Environment<'static>,
    fortunes: &[Fortune],
) -> Result<String, minijinja::Error> {
    views
        .get_template("fortunes.html")?
        .render(minijinja::context! { fortunes })
}

async fn find_world(conn: &mut AsyncMysqlConnection, id: u32) -> Result<World, AppError> {
    Ok(world::table.find(id).select(World::as_select()).first(conn).await?)
}

fn random_id() -> u32 {
    rand::rng().random_range(1..=WORLD_ROWS)
}

/// A random number in 1..=10000 that differs from `current`, so every UPDATE changes the row,
/// as in laravel-rust/.
fn new_random_number(current: i32) -> i32 {
    let mut rng = rand::rng();
    loop {
        let candidate = rng.random_range(1..=10_000);
        if candidate != current {
            return candidate;
        }
    }
}
