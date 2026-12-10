use laravel::prelude::*;

use crate::http::handlers::bench;

pub fn routes(route: &mut Router) {
    route.get("/plaintext", bench::plaintext);
    route.get("/json", bench::json);
    route.get("/db", bench::db);
    route.get("/queries", bench::queries);
    route.get("/updates", bench::updates);
    route.get("/fortunes", bench::fortunes);
}
