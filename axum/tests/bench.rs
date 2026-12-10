//! Endpoint contract tests that need no MySQL. They drive the router with tower's `oneshot`; the
//! pool points at no database, so only routes that don't query it run here. The query clamp
//! runs through the real `Query<Queries>` extractor on a probe route, and the fortunes template
//! renders stub rows.

use axum::Router;
use axum::body::Body;
use axum::extract::Query;
use axum::http::{Request, StatusCode, header};
use axum::routing::get;
use http_body_util::BodyExt as _;
use tower::ServiceExt as _;

use app::db::{Settings, pool};
use app::handlers::{Queries, render_fortunes, sort_fortunes};
use app::models::Fortune;
use app::{AppState, router};

fn app() -> Router {
    // deadpool opens connections on first checkout, so these routes never touch the database.
    let settings = Settings {
        url: "mysql://nobody@db.invalid/none".to_owned(),
        pool_size: 1,
    };
    router(AppState::new(pool(&settings).unwrap()))
}

async fn get_path(router: Router, uri: &str) -> (StatusCode, Option<String>, String) {
    let response = router
        .oneshot(Request::get(uri).body(Body::empty()).unwrap())
        .await
        .unwrap();
    let status = response.status();
    let content_type = response
        .headers()
        .get(header::CONTENT_TYPE)
        .map(|value| value.to_str().unwrap().to_owned());
    let body = response.into_body().collect().await.unwrap().to_bytes();

    (status, content_type, String::from_utf8(body.to_vec()).unwrap())
}

#[tokio::test]
async fn the_queries_parameter_is_clamped_to_1_through_500() {
    let probe = Router::new().route(
        "/count",
        get(async |Query(queries): Query<Queries>| queries.count().to_string()),
    );

    for (query, expected) in [
        ("?queries=0", "1"),
        ("?queries=foo", "1"),
        ("?queries=501", "500"),
        ("", "1"),
        ("?queries=", "1"),
        ("?queries=-3", "1"),
        ("?queries=20", "20"),
        ("?queries=500", "500"),
    ] {
        let (status, _, body) = get_path(probe.clone(), &format!("/count{query}")).await;
        assert_eq!(status, StatusCode::OK, "/count{query}");
        assert_eq!(body, expected, "/count{query}");
    }
}

#[tokio::test]
async fn plaintext_says_hello_as_text() {
    let (status, content_type, body) = get_path(app(), "/plaintext").await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(body, "Hello, World!");
    let content_type = content_type.expect("content-type");
    assert!(content_type.starts_with("text/plain"), "{content_type}");
}

#[tokio::test]
async fn json_says_hello_as_json() {
    let (status, content_type, body) = get_path(app(), "/json").await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(content_type.as_deref(), Some("application/json"));
    assert_eq!(body, r#"{"message":"Hello, World!"}"#);
}

#[test]
fn fortunes_are_sorted_by_message_and_escaped() {
    let fortune = |id: u32, message: &str| Fortune {
        id,
        message: message.to_owned(),
    };
    let mut fortunes = vec![
        fortune(1, "fortune: No such file or directory"),
        fortune(
            11,
            "<script>alert(\"This should not be displayed in a browser alert box.\");</script>",
        ),
        fortune(0, "Additional fortune added at request time."),
        fortune(12, "フレームワークのベンチマーク"),
        fortune(
            2,
            "A computer scientist is someone who fixes things that aren't broken.",
        ),
    ];
    sort_fortunes(&mut fortunes);
    let ids: Vec<u32> = fortunes.iter().map(|fortune| fortune.id).collect();
    assert_eq!(ids, [11, 2, 0, 1, 12]);

    let html = render_fortunes(&app::views::environment(), &fortunes).unwrap();
    // MiniJinja's own HTML escaping, which also escapes `/` (laravel-rust's view layer replaces it
    // with Laravel's, which doesn't).
    assert_eq!(
        html,
        "<!DOCTYPE html>\n<html>\n<head><title>Fortunes</title></head>\n<body>\n<table>\n\
         <tr><th>id</th><th>message</th></tr>\n\
         <tr><td>11</td><td>&lt;script&gt;alert(&quot;This should not be displayed in a browser alert box.&quot;);&lt;&#x2f;script&gt;</td></tr>\n\
         <tr><td>2</td><td>A computer scientist is someone who fixes things that aren&#x27;t broken.</td></tr>\n\
         <tr><td>0</td><td>Additional fortune added at request time.</td></tr>\n\
         <tr><td>1</td><td>fortune: No such file or directory</td></tr>\n\
         <tr><td>12</td><td>フレームワークのベンチマーク</td></tr>\n\
         </table>\n</body>\n</html>"
    );
}

#[tokio::test]
async fn an_html_response_is_utf8_html() {
    use axum::response::{Html, IntoResponse as _};

    let response = Html(String::new()).into_response();
    assert_eq!(response.headers()[header::CONTENT_TYPE], "text/html; charset=utf-8");
}
