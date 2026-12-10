//! Endpoint contract tests that need no MySQL: the database endpoints' query clamp runs through
//! the real `Query<Queries>` extractor on a probe route, and the fortunes view renders stub rows.

use app::http::handlers::bench::{FortuneRow, Queries, sort_fortunes};
use laravel::prelude::*;
use laravel::testing::prelude::*;

fn app_with_count_probe() -> Application {
    app::testing::configure()
        .with_routing(|routing, _| {
            routing.routes(|route: &mut Router| {
                route.get("/count", async |Query(queries): Query<Queries>| {
                    queries.count().to_string()
                });
            });
        })
        .create()
}

#[laravel::test(app = app_with_count_probe)]
async fn the_queries_parameter_is_clamped_to_1_through_500(app: Application) {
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
        let response = app.get(format!("/count{query}")).await;
        response.assert_ok();
        assert_eq!(response.text(), expected, "/count{query}");
    }
}

#[laravel::test]
async fn plaintext_says_hello_as_text(app: Application) {
    let response = app.get("/plaintext").await;
    response.assert_ok();
    assert_eq!(response.text(), "Hello, World!");
    let content_type = response.header("content-type").expect("content-type");
    assert!(content_type.starts_with("text/plain"), "{content_type}");
}

#[laravel::test]
async fn json_says_hello_as_json(app: Application) {
    let response = app.get("/json").await;
    response.assert_ok().assert_header("content-type", "application/json");
    assert_eq!(response.text(), r#"{"message":"Hello, World!"}"#);
}

#[laravel::test]
async fn fortunes_are_sorted_by_message_and_escaped(app: Application) -> laravel::Result<()> {
    let _ = &app;
    let mut fortunes = vec![
        FortuneRow {
            id: 1,
            message: "fortune: No such file or directory".to_owned(),
        },
        FortuneRow {
            id: 11,
            message: "<script>alert(\"This should not be displayed in a browser alert box.\");</script>".to_owned(),
        },
        FortuneRow {
            id: 0,
            message: "Additional fortune added at request time.".to_owned(),
        },
        FortuneRow {
            id: 12,
            message: "フレームワークのベンチマーク".to_owned(),
        },
        FortuneRow {
            id: 2,
            message: "A computer scientist is someone who fixes things that aren't broken.".to_owned(),
        },
    ];
    sort_fortunes(&mut fortunes);
    let ids: Vec<u32> = fortunes.iter().map(|fortune| fortune.id).collect();
    assert_eq!(ids, [11, 2, 0, 1, 12]);

    let html = view("fortunes", data! { fortunes }).render()?.into_string();
    assert_eq!(
        html,
        "<!DOCTYPE html>\n<html>\n<head><title>Fortunes</title></head>\n<body>\n<table>\n\
         <tr><th>id</th><th>message</th></tr>\n\
         <tr><td>11</td><td>&lt;script&gt;alert(&quot;This should not be displayed in a browser alert box.&quot;);&lt;/script&gt;</td></tr>\n\
         <tr><td>2</td><td>A computer scientist is someone who fixes things that aren&#039;t broken.</td></tr>\n\
         <tr><td>0</td><td>Additional fortune added at request time.</td></tr>\n\
         <tr><td>1</td><td>fortune: No such file or directory</td></tr>\n\
         <tr><td>12</td><td>フレームワークのベンチマーク</td></tr>\n\
         </table>\n</body>\n</html>"
    );

    Ok(())
}

#[laravel::test]
async fn a_view_response_is_utf8_html(app: Application) {
    let _ = &app;
    let response = view("fortunes", data! { fortunes => Vec::<FortuneRow>::new() }).into_response();
    let content_type = response.headers().get("content-type").expect("content-type");
    assert_eq!(content_type, "text/html; charset=utf-8");
}
