# Under the hood: the 5 default targets, then kinetis-frankenphp, gin, axum, fastapi, nestjs, laravel-go and laravel-rust

What each of the 5 default targets actually runs, in the harness's order,
then `kinetis-frankenphp`, `gin`, `axum`, `fastapi`, `nestjs`, `laravel-go` and
`laravel-rust`, which are outside the default set. Every
value comes from the target's own `VERSIONS.md` (hyperf-swoole, gin,
axum, fastapi, nestjs, laravel-go, laravel-rust), its lock file (`composer.lock`,
`go.mod`, `Cargo.lock`, `requirements.txt`, `package-lock.json`), or its Dockerfile and base
image. Those files are the source of truth; this is a summary.

| Target | Framework / version | Label | HTTP layer | Router | DB layer (ORM / query builder) | MySQL driver / version | Pool | Runtime / worker model |
|---|---|---|---|---|---|---|---|---|
| kinetis-amphp | kinetis/framework 1.38.0 (kinetis/amphp-adapter 1.3.0) | | amphp/http-server 3.4.10 on Revolt (revolt/event-loop 1.1.0, ext-event 4.0.2 backend) | Kinetis attribute routes (`#[Get]`) | kinetis/query-builder 1.9.0 over kinetis/persistence 1.9.0 (kinetis/database-bridge 1.7.0) | mysqli native async (`MYSQLI_ASYNC`, mysqlnd), PHP 8.6.0 | one async pool per process, `floor(DB_POOL_SIZE / APP_CORES)` connections each, opened at boot | PHP 8.6.0 NTS CLI, `APP_CORES` processes, each serving many requests at once on its event loop |
| laravel-octane-frankenphp | laravel/framework 13.46.0, laravel/octane 2.27.0 | | FrankenPHP 1.14.1 (Caddy 2.11.9) via Octane | Laravel router | Laravel query builder (`DB::table()`, no Eloquent models) | pdo_mysql (mysqlnd), PHP 8.5.13 | one connection per worker | PHP 8.5.13 ZTS, `ceil(2.5 × APP_CORES)` Octane workers, one request at a time each |
| symfony-frankenphp | Symfony 8.2.0 (symfony/runtime 8.2.0 native FrankenPHP runner) | | FrankenPHP 1.14.1 (Caddy 2.11.9), worker mode | Symfony routing 8.2.0 (attributes) | Doctrine DBAL 4.6.0 via DoctrineBundle 3.4.2 (no ORM entities) | pdo_mysql (mysqlnd), PHP 8.5.13 | one connection per worker | PHP 8.5.13 ZTS, `ceil(2.5 × APP_CORES)` worker threads, one request at a time each |
| hyperf-swoole | hyperf/framework 3.2.0 (hyperf/http-server 3.2.0) | | Swoole 6.3.1 HTTP server (`SWOOLE_PROCESS`, reactor threads = `APP_CORES`) | Hyperf router (`config/routes.php`, nikic/fast-route 1.4.0) | Hyperf query builder (`Db::table()`, hyperf/database 3.2.7, no models) via hyperf/db-connection 3.2.0 | pdo_mysql (mysqlnd) under Swoole's coroutine hooks, PHP 8.5.13 | hyperf/pool 3.2.1, one pool per worker, `max_connections = floor(DB_POOL_SIZE / workers)` | PHP 8.5.13 NTS CLI, `APP_CORES` Swoole worker processes, coroutine per request |
| spiral-roadrunner | spiral/framework 3.19.0 (spiral/roadrunner-bridge 3.8.0) | | RoadRunner 3.3.2 (`rr serve`, image pinned by tag and digest), spiral/roadrunner-http 3.6.0 | Spiral router (`RoutingConfigurator`) | Cycle DBAL (cycle/database 2.24.0 via spiral/cycle-bridge 2.13.0), raw SQL, no ORM entities | pdo_mysql (mysqlnd), PHP 8.4.28 | one connection per worker | PHP 8.4.28 NTS CLI, `ceil(2.5 × APP_CORES)` RoadRunner workers (`http.pool.num_workers`), one request at a time each |
| kinetis-frankenphp | kinetis/framework 1.38.0 | | FrankenPHP 1.14.1 (Caddy 2.11.9), worker mode | Kinetis attribute routes (`#[Get]`) | kinetis/query-builder 1.9.0 over kinetis/persistence 1.9.0 (kinetis/database-bridge 1.7.0) | mysqli native async (`MYSQLI_ASYNC`, mysqlnd), PHP 8.6.0 | one pool per worker, `floor(DB_POOL_SIZE / workers)` connections each, opened at boot | PHP 8.6.0 ZTS, `ceil(2.5 × APP_CORES)` worker threads, one request at a time each; Fiber fan-out within a request |
| gin | Gin v1.12.0 | micro framework | Go `net/http` (Go 1.27.5) | Gin router | GORM v1.31.2 + gorm.io/driver/mysql v1.6.0 (`PrepareStmt: true`) | go-sql-driver/mysql v1.10.1 | `database/sql`: max open = max idle = `DB_POOL_SIZE`, 5-minute idle timeout | Go 1.27.5, goroutine per connection, `GOMAXPROCS = APP_CORES` |
| axum | axum 0.8.9 | micro framework | hyper 1.13.1 via `axum::serve` | axum `Router` | Diesel 2.4.1 + diesel-async 0.10.1 | mysql_async 0.37.1 | deadpool 0.13.1 (diesel-async), `RecyclingMethod::Fast`, `max_size = DB_POOL_SIZE` | Tokio 1.54.1 multi-thread, `worker_threads = APP_CORES` |
| fastapi | FastAPI 0.166.0 (Starlette 1.10.0) | micro framework | Uvicorn 0.56.0 with httptools 0.9.0 and uvloop 0.24.0 | Starlette routing | SQLAlchemy 2.1.10 Core (async engine, `select()`/`update()` on `Table`s, no ORM session), N queries gathered concurrently | asyncmy 0.3.0 | SQLAlchemy pool per process, `pool_size = DB_POOL_SIZE // APP_CORES`, `max_overflow = 0` | CPython 3.15.3, `APP_CORES` Uvicorn worker processes, asyncio on uvloop |
| nestjs | NestJS 12.6.3 (`@nestjs/platform-fastify` 12.6.3) | | Fastify 5.12.8 on Node's `http` (llhttp 9.5.0) | Nest controller decorators (`@Get`) on Fastify's find-my-way 9.10.2 | hand-written SQL in Nest providers, no ORM or query builder; N queries run concurrently (`Promise.all`) | mysql2 3.26.6 (`mysql2/promise`, `pool.execute()` prepared statements) | mysql2 pool per process, `connectionLimit = floor(DB_POOL_SIZE / APP_CORES)` | Node.js 26.15.0 LTS (V8 14.6.202.34, libuv 1.52.1), `APP_CORES` `cluster` worker processes, one event loop each |
| laravel-go | Laravel Go (`go.laravel.com`) v0.3.0 | beta | Go `net/http` `http.Server` (Go 1.27.5) | Laravel Go routing (`go.laravel.com/routing`) | Laravel Go ORM (`go.laravel.com/model`) on its `go.laravel.com/db` query builder | go-sql-driver/mysql v1.10.1, through `go.laravel.com/db/mysql` | `database/sql`: max open = max idle = `DB_POOL_SIZE`, 5-minute idle timeout | Go 1.27.5, goroutine per connection, `GOMAXPROCS = APP_CORES` |
| laravel-rust | laravel-rust 0.3.0 | beta | hyper 1.13.1 `http1::Builder`, Laravel's own accept loop (not `axum::serve`) | Laravel `Router`, building an axum 0.8.9 `Router` | Laravel `#[model]` ORM and query builder (laravel-rust-database 0.3.0) | mysql_async 0.37.1 | Laravel's own pool (semaphore + idle list), `max_connections = DB_POOL_SIZE` | Tokio 1.54.1, `TOKIO_WORKER_THREADS = APP_CORES` |

Notes:

- `/plaintext` and `/json` compare the frameworks and their HTTP layers.
  `/db`, `/queries`, `/updates` and `/fortunes` also include each ORM or
  query builder and each MySQL driver, so a gap there is not the framework
  alone.
- axum and Laravel Rust share mysql_async 0.37.1 on the same Axum/Tokio
  versions. They differ in the pool (deadpool with Fast recycling vs.
  Laravel's own pool), and Diesel re-prepares the UPDATE on every row
  (Diesel marks UPDATEs unsafe to cache), where Laravel Rust prepares it
  once per connection. See `axum/VERSIONS.md`.
- gin and Laravel Go share go-sql-driver/mysql v1.10.1, the version Laravel
  Go v0.3.0 requires, with the same driver session settings and pool
  limits. See `gin/VERSIONS.md` and `laravel-go/VERSIONS.md`.
- The PHP worker-mode targets (the FrankenPHP targets and
  spiral-roadrunner) run `ceil(2.5 × APP_CORES)` workers (5
  locally, 20 on the 8-vCPU AWS app instance) with no max-requests
  recycling.
- kinetis-amphp is the kinetis-frankenphp application (same `src/`, `public/`,
  `resources/`) served by kinetis/amphp-adapter 1.3.0 instead of
  FrankenPHP: `APP_CORES` processes forked by the adapter's supervisor,
  each serving many requests at once on a Revolt loop with the ext-event
  4.0.2 backend, and one async MySQL pool per process of `floor(DB_POOL_SIZE /
  APP_CORES)` connections (16 locally, 16 on AWS). Its base image is
  `php:8.6.0-nts-trixie` (NTS) with `opcache.enable_cli=1`; its versions
  are locked in `kinetis-amphp/composer.lock`.
- The default FrankenPHP targets are pinned to
  `dunglas/frankenphp:1.14.1-php8.5-trixie` (PHP 8.5.13); PHP 8.6 is
  FrankenPHP 1.14's default, so the PHP line is pinned explicitly.
  kinetis-frankenphp uses `dunglas/frankenphp:1.14.1-php8.6-trixie` (PHP
  8.6.0, ZTS): the latest Kinetis releases (kinetis/framework 1.38.0)
  require `php >=8.5 <8.7`.
- The Kinetis targets outside this table: kinetis-roadrunner runs
  `php:8.6.0-nts-alpine` (kinetis/roadrunner-adapter 1.5.0, RoadRunner
  3.3.2), with `REVOLT_DRIVER` pinning Revolt to `StreamSelectDriver`,
  its backend on PHP 8.4: without uv/ev/event, revolt/event-loop 1.1.0
  would pick `IoPollDriver` on PHP 8.6. kinetis-fpm runs
  `php:8.5.13-fpm-alpine`, on PHP 8.5 because PHP 8.6 ships no NTS FPM
  image, and installs from `kinetis-frankenphp/composer.lock` (root
  constraint `^8.5`). The PHP 8.6 images no longer compile mbstring in
  and ship no pecl, so the Kinetis 8.6 images build mbstring (against oniguruma) and ext-event 4.0.2 (from its
  checksummed PECL tarball); opcache is built in.
- fastapi's base image is pinned by tag and digest:
  `python:3.15.3-slim-trixie@sha256:3d798c82cc312c95993cb79b1b22b02c838fc5fa6f43beb5cffe75d067cadc4e`.
- nestjs runs like fastapi and kinetis-amphp: `APP_CORES` processes (a Node
  `cluster` primary forks them), each serving many requests at once on
  its own event loop, with its own pool of `floor(DB_POOL_SIZE / APP_CORES)`
  connections (16 locally, 16 on AWS). It runs hand-written prepared SQL on
  mysql2 with no ORM, and Handlebars through `@fastify/view`. Responses go
  through plain `JSON.stringify`, with no Fastify response schemas, and no V8
  flags are set. Its base image is pinned by tag and digest:
  `node:26.15.0-trixie-slim@sha256:d1bc497dd8ceb2b022365a924f667bca16d1cfe64079911ede70f426a8346818`.
  See `nestjs/VERSIONS.md`.
- hyperf-swoole runs one Swoole worker per core (`APP_CORES`), not the
  `ceil(2.5 × APP_CORES)` of the blocking PHP worker targets: each Swoole
  worker serves all its requests concurrently as coroutines. Its base image
  is `php:8.5.13-cli-trixie` (the same PHP 8.5.13), with Swoole 6.3.1 built
  from its release tag. See `hyperf-swoole/VERSIONS.md`.
- spiral-roadrunner's `start.sh` passes `ceil(2.5 × APP_CORES)` to
  `rr serve` as `http.pool.num_workers`; each worker holds one Cycle DBAL
  connection, within `DB_POOL_SIZE`. It builds on `php:8.4.28-cli-alpine`
  with RoadRunner 3.3.2 pinned by tag and digest
  (`ghcr.io/roadrunner-server/roadrunner:3.3.2@sha256:2d7d5af0bc7ec1c25db47f18e2ff1c3272d04ed9edfd37514a8815c178389114`),
  and its PHP dependencies are locked in `spiral-roadrunner/composer.lock`.
- MySQL is `mysql:8.4.13` everywhere: the local compose `mysql` and
  `migrate` services, and the AWS db instance (`infra/scripts/setup-db.sh`
  runs the same image).
