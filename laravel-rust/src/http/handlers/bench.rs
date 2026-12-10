use laravel::model::update;
use laravel::prelude::*;
use laravel::view::View;
use rand::RngExt as _;
use serde::Serialize;

use crate::models::{Fortune, World};

const WORLD_ROWS: u32 = 10_000;

#[derive(Serialize)]
pub struct Message {
    pub message: &'static str,
}

/// `?queries=N`. A missing, blank, or non-numeric value falls back to 1, as `#[laravel::query]`
/// drops a parameter that doesn't parse.
#[laravel::query]
pub struct Queries {
    #[default = 1]
    pub queries: i64,
}

impl Queries {
    /// The row count, clamped to 1..=500.
    pub fn count(&self) -> usize {
        clamp_queries(self.queries)
    }
}

pub fn clamp_queries(requested: i64) -> usize {
    // The clamp keeps the value in 1..=500, so the cast can't truncate.
    requested.clamp(1, 500) as usize
}

/// A fortune as the view renders it: a model loaded from the table, or the one added per request.
#[derive(Serialize)]
pub struct FortuneRow {
    pub id: u32,
    pub message: String,
}

pub async fn plaintext() -> &'static str {
    "Hello, World!"
}

pub async fn json() -> Json<Message> {
    Json(Message {
        message: "Hello, World!",
    })
}

pub async fn db() -> laravel::Result<Json<World>> {
    Ok(Json(World::find_or_fail(random_id()).await?))
}

pub async fn queries(Query(queries): Query<Queries>) -> laravel::Result<Json<Vec<World>>> {
    let count = queries.count();
    let mut worlds = Vec::with_capacity(count);
    for _ in 0..count {
        worlds.push(World::find_or_fail(random_id()).await?);
    }

    Ok(Json(worlds))
}

pub async fn updates(Query(queries): Query<Queries>) -> laravel::Result<Json<Vec<World>>> {
    let count = queries.count();
    let mut worlds = Vec::with_capacity(count);
    for _ in 0..count {
        let mut world = World::find_or_fail(random_id()).await?;
        let random_number = new_random_number(world.random_number);
        // One UPDATE per row. `update!` skips the query when no value changed, so the new number
        // always differs from the old one.
        update!(world { random_number }).await?;
        worlds.push(world);
    }

    Ok(Json(worlds))
}

pub async fn fortunes() -> laravel::Result<View> {
    let mut fortunes: Vec<FortuneRow> = Fortune::all()
        .await?
        .into_iter()
        .map(|fortune| FortuneRow {
            id: fortune.id,
            message: fortune.message,
        })
        .collect();
    fortunes.push(FortuneRow {
        id: 0,
        message: "Additional fortune added at request time.".to_owned(),
    });
    sort_fortunes(&mut fortunes);

    Ok(view("fortunes", data! { fortunes }))
}

/// Sort by message in byte order, as PHP's `<=>` on strings does.
pub fn sort_fortunes(fortunes: &mut [FortuneRow]) {
    fortunes.sort_unstable_by(|a, b| a.message.as_bytes().cmp(b.message.as_bytes()));
}

fn random_id() -> u32 {
    rand::rng().random_range(1..=WORLD_ROWS)
}

/// A random number in 1..=10000 that differs from `current`.
fn new_random_number(current: i32) -> i32 {
    let mut rng = rand::rng();
    loop {
        let candidate = rng.random_range(1..=10_000);
        if candidate != current {
            return candidate;
        }
    }
}
