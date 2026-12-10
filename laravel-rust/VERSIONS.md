# laravel-rust: pinned versions

Laravel Rust, the official beta (crate [`laravel-rust`](https://crates.io/crates/laravel-rust),
framework [laravel/rust-framework](https://github.com/laravel/rust-framework), starter
[laravel/rust](https://github.com/laravel/rust)). The benchmark measures what it adds on top of
the Axum/Tokio stack, so `axum/` is pinned to the same foundation (see `axum/VERSIONS.md`).
All versions below come from `Cargo.lock` (`cargo tree --locked -e normal -i <crate>`), resolved
on 2026-12-09.

| Component | Version | Pinned by |
| --- | --- | --- |
| Rust toolchain | 1.100.1, the latest stable; Laravel Rust's MSRV is 1.99 | `rust-toolchain.toml`, builder image tag |
| Builder image | `rust:1.100.1-slim-trixie` (index digest `sha256:391b75c3f92c9be38199a8c5b93a4e05394f1b33e288aac99f327706f918a578`) | `Dockerfile` |
| Runtime image | `debian:trixie-slim` (index digest `sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0`) | `Dockerfile` |
| laravel-rust | 0.3.0, the latest release (0.1.6 and 0.2.0 are older) | `Cargo.toml` (`=0.3.0`), `Cargo.lock` |
| axum / axum-core | 0.8.9 / 0.5.6 | `Cargo.lock` (laravel-rust requires `axum ^0.8`) |
| hyper / hyper-util | 1.13.1 / 0.1.21 | `Cargo.lock` (laravel-rust requires `hyper ^1.6`, `hyper-util ^0.1.5`) |
| tokio | 1.54.1 | `Cargo.lock` |
| tower | 0.5.3 | `Cargo.lock` |
| sqlx | not in the tree | Laravel Rust 0.3.0 dropped sqlx |
| Database driver | mysql_async 0.37.1, through laravel-rust-database 0.3.0 | `Cargo.lock` |
| ORM | Laravel Rust's own (`#[model]`, laravel-rust-database 0.3.0) | `Cargo.lock` |
| Template engine | minijinja 2.24.0, Laravel's `view()` layer (laravel-rust-http 0.3.0) | `Cargo.lock` |
| JSON | serde_json 1.0.157 (Laravel enables `preserve_order` and `raw_value`) | `Cargo.lock` |
| Allocator | mimalloc 0.1.52 (the official starter's `#[global_allocator]`) | `Cargo.toml`, `Cargo.lock` |
| RNG | rand 0.10.5 | `Cargo.toml`, `Cargo.lock` |

Release profile, identical in `axum/Cargo.toml`: `lto = "fat"`, `codegen-units = 1`.

## How Laravel Rust sits on Axum

- **Routing.** `Router` (`route.get(...)`) and `#[laravel::query]`/`Query<T>` build an
  `axum::Router`. Handlers are wrapped in Laravel's extractors, error rendering, and middleware
  stack.
- **Serving.** `Application::run()` starts Tokio with `Runtime::new()`. It then serves that
  `axum::Router` from its own accept loop: hyper's `http1::Builder` with `TowerToHyperService`,
  TCP_NODELAY on each connection, and a connection limit (`SERVER_MAX_CONNECTIONS`, default 8192).
  It does not use `axum::serve`.
- **Middleware.** Every request goes through Laravel's global middleware: trusted proxies,
  `SecurityHeaders`, `TrustHosts`, `HandleCors`, `SpoofMethods`, `TrimStrings` and
  `ConvertEmptyStringsToNull`. It also gets an `x-request-id`.
- **Database layer.** It is no longer sqlx: 0.3.0 has its own pool and query builder over
  `mysql_async` (and `tokio-postgres`/`rusqlite` for the other drivers). Statements are prepared
  and cached per connection (100 per connection by default).

## Benchmark configuration

- **Routes.** They are registered with `routing.routes(...)`, outside the `web` group, so there is
  no session, cookie encryption or CSRF. This matches the PHP `laravel/` target, which removes
  those middleware from its routes.
- **Production environment.** The settings from Laravel's deployment guide: `APP_ENV=production`
  and `APP_DEBUG=false`. There is no `APP_KEY` in the image; `docker-entrypoint.sh` generates one
  per container with `app key:generate --show`.
- **Logging.** `LOG_LEVEL=off`.
- **Trusted hosts.** `middleware.trust_hosts(["*"])`. In production, `TrustHosts` otherwise answers
  only `APP_URL`'s host and returns `400` to the load generator. The middleware still runs.
- **Listen address.** `SERVER_HOST=0.0.0.0` and `SERVER_PORT=8080` (Dockerfile `ENV`).
- **Sizing.**
  - `APP_CORES` becomes `TOKIO_WORKER_THREADS` before `run()` starts the runtime.
  - `DB_POOL_SIZE` becomes the `mysql` connection's `max_connections`.
  - The defaults are the available parallelism and `APP_CORES * 16`.
- **Database connection.** `src/config/database.rs` builds the URL from
  `DB_HOST`/`DB_PORT`/`DB_NAME`/`DB_USER`/`DB_PASSWORD` with `ssl-mode=disabled`, as on the axum
  side. MySQL 8.4 generates a TLS certificate, so the driver default (`prefer`) would otherwise
  encrypt this target's traffic and not the others'.
- **Updates.** `/updates` picks a new random number that differs from the stored one, because
  `update!` skips the query when nothing changed. The axum target does the same, so every row
  gets one UPDATE.
