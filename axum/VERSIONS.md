# axum: pinned versions

Axum, a micro framework, with Diesel (diesel-async) and MiniJinja. It is the baseline for `laravel-rust/`, which
is built on the same Axum/Tokio stack, so the foundation crates are pinned with `=x.y.z` to the
exact versions laravel-rust 0.3.0 resolves in `laravel-rust/Cargo.lock`. All versions below come
from `Cargo.lock` (`cargo tree --locked -e normal -i <crate>`), resolved on 2026-12-09.

| Component | axum/ | laravel-rust/ | Pinned by (axum/) |
| --- | --- | --- | --- |
| Rust toolchain | 1.100.1 | 1.100.1 | `rust-toolchain.toml`, builder image tag |
| Builder image | `rust:1.100.1-slim-trixie` | same | `Dockerfile` |
| Runtime image | `debian:trixie-slim` | same | `Dockerfile` |
| axum / axum-core | 0.8.9 / 0.5.6 | 0.8.9 / 0.5.6 | `Cargo.toml` `=0.8.9` |
| hyper / hyper-util | 1.13.1 / 0.1.21 | 1.13.1 / 0.1.21 | `Cargo.toml` `=1.13.1` / `=0.1.21` |
| tokio | 1.54.1 | 1.54.1 | `Cargo.toml` `=1.54.1` |
| tower | 0.5.3 | 0.5.3 | `Cargo.toml` `=0.5.3` |
| http / http-body | 1.6.0 / 1.1.0 | 1.6.0 / 1.1.0 | `Cargo.lock` |
| serde / serde_json | 1.0.230 / 1.0.157 | 1.0.230 / 1.0.157 | `Cargo.toml` `serde_json = "=1.0.157"` |
| Template engine | minijinja 2.24.0, with Laravel's feature list | minijinja 2.24.0 | `Cargo.toml` `=2.24.0` |
| Allocator | mimalloc 0.1.52 | mimalloc 0.1.52 | `Cargo.toml` `=0.1.52` |
| RNG | rand 0.10.5 | rand 0.10.5 | `Cargo.toml` `=0.10.5` |
| ORM | Diesel 2.4.1 (`mysql_backend` only, no libmysqlclient) + diesel-async 0.10.1 | Laravel's `#[model]` (laravel-rust-database 0.3.0) | `Cargo.toml` `=2.4.1` / `=0.10.1` |
| Database driver | **mysql_async 0.37.1** (mysql_common 0.37.3) | **mysql_async 0.37.1** (mysql_common 0.37.3) | `Cargo.toml` `=0.37.1` |
| Driver features | `minimal-rust`, `rustls-tls`, `ring` (no defaults) | the same | `Cargo.toml`, copied from laravel-rust-database 0.3.0 |
| Connection pool | deadpool 0.13.1, through diesel-async's `pooled_connection::deadpool` | Laravel's own pool (laravel-rust-database `db/pools.rs`) | `Cargo.toml` (`deadpool` feature) |

Release profile, identical in `laravel-rust/Cargo.toml`: `lto = "fat"`, `codegen-units = 1`.

The axum features are axum's defaults, the same set laravel-rust's tree enables: `form`, `http1`,
`json`, `matched-path`, `original-uri`, `query`, `tokio`, `tower-log` and `tracing`.

## Where the two sides can't share a crate

- **ORM, on the same driver.** Both send the same SQL per request: one `SELECT … LIMIT 1` per row,
  and on `/updates` one `UPDATE … SET randomNumber` per row, with no batching and no re-read.
  - Both open plain `mysql_async::Conn`s with mysql_async's own statement cache off
    (`stmt_cache_size(0)`), and keep their own per-connection cache of prepared statements.
  - The SELECTs match: each is prepared once per connection, then only executed.
  - The UPDATEs differ. Diesel 2.4 marks every `UPDATE` statement as unsafe to cache
    (`UpdateStatement::walk_ast` calls `unsafe_to_cache_prepared()`), so axum prepares, executes
    and closes the UPDATE on every row: one extra round trip (`COM_STMT_PREPARE`) and one
    `COM_STMT_CLOSE` packet per row. laravel-rust prepares it once per connection. Diesel's raw
    `sql_query` isn't cached either, so there's no ORM-level way around it. This is a property of
    Diesel, and `/updates` measures it.
- **Connection pool.** Both cap open connections at `DB_POOL_SIZE` and open them on demand.
  - axum uses deadpool, the first pool diesel-async's README documents, through
    `diesel_async::pooled_connection::deadpool`. It needs no background task.
  - laravel-rust doesn't use `mysql_async::Pool`. Its own pool (a semaphore and an idle list
    around `mysql_async::Conn::new`) sends `COM_PING` before reusing a connection idle for more
    than a minute.
  - diesel-async's default recycling (`Verified`) would run `SELECT 1` on every checkout, so axum
    uses `RecyclingMethod::Fast`, which only checks for an unfinished transaction and sends
    nothing to the server.
  - axum holds one pooled connection for a whole request.
- **JSON features.** Laravel Rust compiles serde_json with `preserve_order` and `raw_value`. That
  changes only `serde_json::Map`/`Value`. Both targets' JSON endpoints serialize plain structs, so
  those features don't touch them. axum/ keeps serde_json's defaults.
- **HTML escaping.** Laravel replaces MiniJinja's HTML formatter with its own escaping
  (`& < > " '`). axum/ uses MiniJinja's default, which also escapes `/` as `&#x2f;`. Both are
  valid HTML escaping. The fortunes markup is otherwise byte-identical.

## Benchmark configuration

- **Server.**
  - `axum::serve` on `0.0.0.0:8080`.
  - TCP_NODELAY is set through `ListenerExt::tap_io`, because Laravel Rust's server sets it and
    `axum::serve` doesn't.
- **Sizing.**
  - `APP_CORES` sets the Tokio multi-thread runtime's `worker_threads`.
  - `DB_POOL_SIZE` sets the deadpool's `max_size`.
  - The defaults are the available parallelism and `APP_CORES * 16`.
- **Database connection.** The URL is built from `DB_HOST`/`DB_PORT`/`DB_NAME`/`DB_USER`/
  `DB_PASSWORD` with `prefer_socket=false`.
  - It has no SSL options, so mysql_async connects without TLS. laravel-rust's
    `ssl-mode=disabled` likewise builds its mysql_async options without any.
  - mysql_async does the RSA key exchange that MySQL 8.4's `caching_sha2_password` needs over
    plaintext, on both sides.
- **Logging.** No tracing subscriber or Diesel instrumentation is installed, so nothing is logged.
- **ORM usage.** Diesel's DSL only, no `sql_query`: `table!` with `#[sql_name = "randomNumber"]`,
  and `Queryable`/`Selectable` models.
- **Updates.** `diesel::update(world.find(id)).set(random_number.eq(n))` is a single UPDATE. The new
  random number always differs from the stored one, as on the laravel-rust side.
