# TechEmpower-methodology benchmark: 5 default PHP runtime targets (plus Kinetis against 6 other PHP frameworks, Go, Rust, Python and Node.js targets, runnable on demand)

**TL;DR** — looking for the results? They're here:
[https://kinetis.dev/docs/benchmarks.html](https://kinetis.dev/docs/benchmarks.html).
This repository is the methodology and code behind them.

Compares [Kinetis](https://github.com/kinetis-dev/kinetis) against
Laravel, Symfony, CodeIgniter, Yii2, CakePHP, and Slim, implementing the
standard [TechEmpower Framework
Benchmarks](https://www.techempower.com/benchmarks) (TFB) test types
against identical schema and data — same 6 routes, same MySQL dataset,
same clamp/escaping rules, one implementation per framework, each using
that framework's own idiomatic minimal routing/DB/templating layer.

**Two frameworks appear twice, on two runtimes each.** `kinetis-frankenphp`
(FrankenPHP worker mode, the architecturally-intended way to deploy it)
and `kinetis-fpm` (the identical, unmodified application served under
classic nginx + PHP-FPM instead, same as every other framework here).
`slim` and `slim-frankenphp` are the same pairing for Slim.

That second pair is a control rather than a competitor: Slim is a
minimalistic "framework", nothing more than a request router and a PSR-7
implementation (`slim/slim` with `slim/psr7`), so putting it on the same
worker runtime Kinetis uses is what separates what a framework costs
from what the runtime provides. Together the four isolate Kinetis's own
request-handling cost (kinetis-fpm vs. the other 6, same runtime model,
though kinetis-fpm runs PHP 8.5 and the other 6 PHP 8.4),
what the persistent-worker runtime adds (kinetis-frankenphp vs.
kinetis-fpm), and what a near-zero-overhead framework reaches on that same
runtime (kinetis-frankenphp vs. slim-frankenphp).

**Default comparison set.** `run.sh` and `run-aws-sweep.sh` default to a
PHP-only set, in this order: `kinetis-amphp`,
`laravel-octane-frankenphp`, `symfony-frankenphp`, `hyperf-swoole`,
`spiral-roadrunner`: five PHP targets across the PHP application runtimes
(Kinetis on its AMPHP async runtime, Laravel Octane and Symfony on
FrankenPHP worker mode, Hyperf on Swoole, Spiral on RoadRunner).
`kinetis-frankenphp`, `gin`, `axum` and `fastapi` are no longer in it but
remain runnable on demand by naming them in `TARGETS`. All 5 obey the same
[sizing contract](#sizing-contract) and pass the same
[correctness validator](#correctness-validation) before they are
measured; [Under the hood](#under-the-hood) lists the HTTP, router, DB
and driver layers each one actually runs. Every other target in this
repository stays runnable by naming it in `TARGETS`.

Two ways to run it, covered in full below:

- **Local** (`docker compose` + `run.sh`) — fast, zero AWS cost, but every
  container shares one Docker host. Good for iterating on the
  framework implementations themselves.
- **AWS** (`infra/`) — three separate EC2 instances (app/db/client),
  matching TFB's own real machine-isolation practice. This is the
  methodologically meaningful run; the local one is not.

## Repository layout

```
schema/seed.sql       Shared MySQL schema + seed data (world/fortune tables)
docker-compose.yml     Local: every app + mysql + migrate + a profile-gated wrk client
docker/wrk/Dockerfile  The load-generator image: wrk (closed loop) + pinned wrkx (fixed rate)
run.sh                 Local: sweep harness + CSV/MD report
scripts/               Shared by run.sh and the AWS sweep: the sizing contract, wrk/wrkx/
                       docker-stats parsing and the ramp phase (bench-lib.sh), the docker
                       stats sampler, the correctness validator (validate-target.sh)
kinetis-frankenphp/    Kinetis on FrankenPHP (composer.json pulls kinetis/* from Packagist);
                       not in the default set
kinetis-amphp/         kinetis/amphp-adapter (amphp/http-server on Revolt) setup only — reuses
                       kinetis-frankenphp/'s own source unmodified; own composer.json/composer.lock
kinetis-fpm/           Docker/nginx/php-fpm setup only — reuses kinetis-frankenphp/'s own source
                       unmodified
laravel-octane-frankenphp/
                       Docker/Octane-on-FrankenPHP setup only — reuses laravel/'s own source unmodified
symfony-frankenphp/    Symfony 8 on FrankenPHP worker mode (symfony/runtime's native runner),
                       Doctrine DBAL via DoctrineBundle, Twig
hyperf-swoole/         Hyperf 3.2 on Swoole (coroutines), Hyperf query builder on
                       hyperf/db-connection's pool
spiral-roadrunner/     Spiral on RoadRunner, raw SQL via Cycle's DBAL (also half of the
                       "RoadRunner comparison" below)
gin/                   Gin + GORM (Go); not in the default set
axum/                  Axum + Diesel/diesel-async on mysql_async (Rust); not in the default set
fastapi/               FastAPI on Uvicorn + SQLAlchemy Core (Python); not in the default set
nestjs/                NestJS on its Fastify adapter, Node.js cluster workers + mysql2; not in
                       the default set
laravel-go/            Laravel Go beta (go.laravel.com) on net/http; not in the default set
laravel-rust/          Laravel Rust beta on the same Axum/Tokio stack as axum; not in the
                       default set
                       (hyperf-swoole, gin, laravel-go, axum, laravel-rust, fastapi and nestjs each
                       have their own VERSIONS.md; VERSIONS.md at the root summarizes the
                       5 default targets and the others it lists)
laravel/               One full implementation of the six routes per framework,
symfony/               each using that framework's own idiomatic minimal
codeigniter/           routing/DB/templating layer
yii2/
cakephp/
slim/
slim-frankenphp/       Docker/FrankenPHP-worker setup only — reuses slim/'s own source unmodified
kinetis-roadrunner/    Not in the default set — see "RoadRunner comparison" below
infra/                 AWS CDK stack (TypeScript) + deployment/sweep scripts
  lib/kinetis-benchmarks-stack.ts   The 3-instance stack definition
  scripts/                          Every script the AWS path runs — see below
  README.md                         CDK-specific one-time setup / deploy / destroy
results/               Written by run.sh / run-aws-sweep.sh (gitignored)
```

## The six test types

Every framework implements the same six routes, against the same
`world`/`fortune` MySQL tables (`schema/seed.sql` — 10,000 `world` rows,
12 `fortune` rows including a raw `<script>` tag and a bare `&`, to
verify each framework's template escaping is actually correct, not just
fast):

| Route | What it does |
|---|---|
| `GET /json` | `{"message":"Hello, World!"}`, fresh object every request. |
| `GET /db` | One random `id` (1–10000), fetch that `world` row, return as JSON. |
| `GET /queries?queries=N` | N independent single-row fetches (own query each — never `WHERE id IN (...)`). `N` clamped to 1–500; missing/invalid defaults to 1, never an error. |
| `GET /fortunes` | Every `fortune` row plus one in-memory-only extra, sorted by message, rendered as an HTML table with the message column escaped by the template engine. |
| `GET /updates?queries=N` | Same N-row fetch as `/queries`, each row's `randomNumber` reassigned and persisted with its own `UPDATE` (never batched). Returns the N updated rows. |
| `GET /plaintext` | Raw `Hello, World!`, `Content-Type: text/plain`. |

---

## Configuration and fairness

Read this before trusting any of the numbers — it exists specifically
so nothing here can be dismissed as "the numbers were tuned to make one
framework win." Every setting below applies identically wherever it
applies; where a framework has its own production mechanism, that
mechanism is used rather than a lowest-common-denominator substitute.

**Uniform PHP runtime, every PHP target:** `php.ini-production` active,
opcache with identical production tuning (`validate_timestamps=0`,
192M, tracing JIT with a 64M buffer), nginx access logging off on
every PHP-FPM target. Debug/development mode is off in every framework
(`APP_ENV=prod`, `YII_DEBUG=false`, `CI_ENVIRONMENT=production`,
CakePHP `debug=false`, Laravel `APP_DEBUG=false`, `symfony-frankenphp`
`APP_ENV=prod`/`APP_DEBUG=0` with no Monolog, so only the framework's
built-in stderr logger at warning level, `hyperf-swoole` `APP_ENV=prod` with
its stdout logger at warning level and no file watcher). The FrankenPHP targets share
one pinned base image and PHP version (see [Pinned
versions](#pinned-versions)); `kinetis-frankenphp` uses the PHP 8.6 build
of the same FrankenPHP release. The PHP-FPM targets build on
`php:8.4-fpm-alpine`, except `kinetis-fpm`, which builds on
`php:8.5.13-fpm-alpine`: the latest Kinetis releases need PHP 8.5 or 8.6,
and PHP 8.6 ships no NTS FPM image. `hyperf-swoole` builds on
`php:8.5.13-cli-trixie` (the FrankenPHP targets' PHP 8.5.13) and
`kinetis-amphp` on `php:8.6.0-nts-trixie`, both with the same
opcache/JIT tuning plus `opcache.enable_cli=1`, since amphp/http-server
and Swoole run under the CLI SAPI and would otherwise run without opcache
at all.

The two Kinetis SAPI targets additionally set `enable_post_data_reading=0`,
which Kinetis requires so it reads and bounds the request body itself
rather than letting PHP parse it first. It is a correctness requirement
of the framework, not a tuning knob, and it cannot affect these numbers
either way: all six routes are `GET` with no request body for PHP to
read.

**Each framework's own AOT/pre-warming, enabled:** Symfony
`cache:warmup` at image build; Laravel `config:cache`/`route:cache`/
`view:cache` at container start (config caching bakes env values, and
DB env arrives at run time); CodeIgniter `spark optimize`; Slim's
route cache file; Yii2's DB schema cache; Kinetis `kinetis build`
(compiled discovery caches, used by every Kinetis target);
Hyperf's annotation scan cache and DI proxies (`SCAN_CACHEABLE=true`),
generated at image build.

### Sizing contract

Both harnesses size every target the same way, through exactly two
environment variables and nothing else (`bench_sizing` in
`scripts/bench-lib.sh`):

| Variable | Local (`run.sh`) | AWS (`run-aws-sweep.sh`, `run-selective.sh`) |
|---|---|---|
| `APP_CORES` — CPUs the target may use | `2`, the `cpus: "2"` limit on every compose app service | `nproc` of the app instance (the container has no CPU or memory limit there: it gets the whole box) |
| `DB_POOL_SIZE` — most MySQL connections the target may hold in total, across all its processes and workers | `APP_CORES x 16` = `32` | `APP_CORES x 16` = `128` on the 8-vCPU `c6i.2xlarge` |

Each target derives its own worker, thread and pool counts from those
two in its start script; no harness passes a per-target knob. The rule
per runtime family:

- **PHP worker mode** (`laravel-octane-frankenphp`,
  `symfony-frankenphp`, `spiral-roadrunner`, and `kinetis-frankenphp` and
  `kinetis-roadrunner`, both outside the default set):
  one fixed rule for all of them,
  `workers = ceil(2.5 x APP_CORES)` — 5 locally, 20 on the AWS app
  instance — and no request-count recycling (Octane's `--max-requests`
  and symfony/runtime's `worker_loop_max` both disabled, RoadRunner's
  `max_jobs` left at 0). Per-worker DB
  connections keep the total within `DB_POOL_SIZE`: Kinetis builds one
  async pool per worker (thread or RoadRunner process), sized `DB_MAX_CONNECTIONS =
  floor(DB_POOL_SIZE / workers)` (minimum 1; 6 both locally and on AWS,
  all opened at boot); Laravel, Symfony and Spiral hold one connection
  per worker, and refuse to start if that exceeds `DB_POOL_SIZE`. Each
  worker handles exactly one HTTP request at a time
  (`frankenphp_handle_request()` blocks until the response is sent; a
  RoadRunner worker is a PHP process RoadRunner hands one request at a
  time), so cross-request concurrency is bounded by worker count.
  The two RoadRunner targets' `start.sh` pass the count to `rr serve` as
  `http.pool.num_workers`.
  Kinetis's Fiber/Revolt `concurrently()` adds parallelism *within* one
  request's work (fetching N rows at once for `/queries`), which is
  what its per-worker pool width is for.
- **PHP async runtime** (`kinetis-amphp`): one process per core
  (`APP_CORES`, forked by kinetis/amphp-adapter's supervisor), each
  serving many requests at once on its own Revolt event loop, with its
  own async MySQL pool of `DB_MAX_CONNECTIONS = floor(DB_POOL_SIZE /
  APP_CORES)` connections (minimum 1; 16 both locally and on AWS, all
  opened at boot).
- **Swoole** (`hyperf-swoole`): one Swoole worker process per core
  (`APP_CORES`, Hyperf's own `swoole_cpu_num()` default), each serving its
  requests as coroutines, and one hyperf/db-connection pool per worker of
  `floor(DB_POOL_SIZE / workers)` connections (16 locally, 16 on AWS),
  with no max-request recycling.
- **Go** (`gin`, outside the default set): `GOMAXPROCS = APP_CORES`.
- **Tokio (Rust)** (`axum`, outside the default set): worker threads = `APP_CORES`.
- **Python** (`fastapi`, outside the default set): worker processes = `APP_CORES`, DB pool per process =
  `DB_POOL_SIZE / processes`.
- **Node.js** (`nestjs`, outside the default set): `APP_CORES` `cluster` worker processes, one event
  loop each, DB pool per process = `floor(DB_POOL_SIZE / APP_CORES)` (the Python rule).

`DB_POOL_SIZE` is held to at most half of MySQL's `max_connections`
(1000 in both environments, `MYSQL_MAX_CONNECTIONS` in
`scripts/bench-lib.sh`); `bench_sizing` refuses to run past that (an app
instance above 31 vCPUs) rather than let the database become the
bottleneck. Every run's `README.txt` records the values it used.

The targets outside the default set that keep their own sizing: the
nginx + PHP-FPM targets run a static pool of `pm.max_children = 128`
(the stock default of 5 measures pool starvation, not framework
overhead), and `slim-frankenphp` runs `SLIM_WORKER_THREADS` workers (default 2). They
receive `APP_CORES`/`DB_POOL_SIZE` but ignore them. `laravel-go` and `laravel-rust`, also outside the default set,
follow the Go and Tokio rules above.

### Correctness validation

Before measuring a target, both harnesses run
`scripts/validate-target.sh <base_url>` against it (locally from the host
against its published port; on AWS from the client instance against the
app's private IP). It needs only bash, curl, jq and awk, and checks the
endpoint contract whose reference implementation is
`slim/src/routes.php` with `slim/templates/fortunes.php`:

- `/plaintext`: exactly `Hello, World!`, `text/plain`. `/json`: exactly
  `{"message":"Hello, World!"}`, `application/json`.
- `/db`: an object with exactly an integer `id` (1–10000) and an integer
  `randomNumber`.
- `/queries`: `queries=1`, `5`, `20` give arrays of that many such rows;
  `queries=0`, `queries=foo` and no parameter give 1, `queries=501`
  gives 500.
- `/updates?queries=5`: five such rows. Then persistence: 500 updated
  rows are read back through `/queries?queries=500`, and every id seen
  in both must carry its updated `randomNumber`.
- `/fortunes`: HTTP 200, `text/html; charset=utf-8`, 13 rows, the
  request-time fortune present, the `<script>` fortune escaped as
  `&lt;script&gt;`, rows sorted by message (byte order), and every
  decoded id/message pair exactly the seeded one.

It prints a `PASS`/`FAIL` line per check and exits non-zero on any
failure. A target that fails, or never starts, is skipped with a
warning, listed as `SKIPPED` at the end of the run's `README.txt`, and
the sweep continues with the next target; each validator report is kept
under `results/<timestamp>/validation/<target>.txt`.

### Adding a target

Registering a target with the harness is a list entry in each place,
with no harness code to change:

1. A compose service with `environment: <<: [*db_env, *app_sizing]`,
   `sysctls: *app_sysctls`, `cpus: "2"`, `memory: 2g`, `depends_on`
   migrate, serving the six routes on container port 8080.
2. Its `"name:port"` entry in `DEFAULT_TARGETS` in `run.sh` (or name it
   in `TARGETS`).
3. One `<name> <context> [<Dockerfile>]` line in `IMAGES` in
   `infra/scripts/setup-app.sh`, and its name in the `TARGETS` default of
   `infra/scripts/run-aws-sweep.sh`.

Both harnesses then hand it `APP_CORES`/`DB_POOL_SIZE` and the DB
settings, and validate it before measuring. Its start script must derive
its sizing from those two variables following the rule for its runtime
family above.

### Under the hood

What each of the 5 default targets actually runs, in the harness's order,
then `kinetis-frankenphp`, `gin`, `axum`, `fastapi`, `nestjs`, `laravel-go` and
`laravel-rust` (all outside the default set), from its own
`VERSIONS.md`, lock file and image (the same table is in
[`VERSIONS.md`](VERSIONS.md)):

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

- `/plaintext` and `/json` compare the frameworks and their HTTP layers.
  `/db`, `/queries`, `/updates` and `/fortunes` also include each ORM or
  query builder and each MySQL driver, so a gap there is not the
  framework alone.
- axum and Laravel Rust share mysql_async 0.37.1 on the same Axum/Tokio
  versions. They differ in the pool (deadpool with Fast recycling vs.
  Laravel's own pool), and Diesel re-prepares the UPDATE on every row,
  where Laravel Rust prepares it once per connection (see
  `axum/VERSIONS.md`).
- gin and Laravel Go share go-sql-driver/mysql v1.10.1, with the same
  driver session settings and pool limits.
- The FrankenPHP targets (kinetis-frankenphp included) run `ceil(2.5 × APP_CORES)` workers with no
  max-requests recycling. kinetis-amphp runs `APP_CORES` processes, each
  serving many requests at once on its event loop. hyperf-swoole runs
  `APP_CORES` Swoole workers, also without recycling, each serving its
  requests concurrently as coroutines. spiral-roadrunner runs the same
  `ceil(2.5 × APP_CORES)` RoadRunner workers as the FrankenPHP targets,
  one request at a time each.
- MySQL is `mysql:8.4.13` everywhere, locally and on AWS.

### Pinned versions

The two default FrankenPHP targets build on
`dunglas/frankenphp:1.14.1-php8.5-trixie` (PHP 8.5.13), FrankenPHP's
latest release (v1.14.1, 2026-12-03) on the PHP 8.5 line. It is a
multi-arch tag (`linux/amd64`, `linux/arm64`). FrankenPHP 1.14 made PHP
8.6 the default for its bare `latest`/`1.14.1` tags, so the PHP line is
pinned explicitly. `kinetis-frankenphp`, outside the default set, builds
on `dunglas/frankenphp:1.14.1-php8.6-trixie` (PHP 8.6.0, ZTS): the latest
Kinetis releases (kinetis/framework 1.38.0) require `php >=8.5 <8.7`.
(`slim-frankenphp`, outside the default set, keeps its own unpinned
`dunglas/frankenphp:latest` base.)

The other Kinetis targets run PHP 8.6.0 NTS too: `kinetis-amphp` on
`php:8.6.0-nts-trixie` and `kinetis-roadrunner` on `php:8.6.0-nts-alpine`
(PHP 8.6's default `cli`/`fpm` tags are ZTS; the `-nts-` tags are not).
`kinetis-fpm` stays on PHP 8.5, `php:8.5.13-fpm-alpine`, because PHP 8.6
ships no NTS FPM image; it installs from `kinetis-frankenphp/`'s
composer.json/lock, whose root constraint is `^8.5` so that the lock
installs on both. The PHP 8.6 images no longer compile mbstring in and
ship no pecl, so the Kinetis 8.6 images build mbstring (against
oniguruma) and ext-event 4.0.2 (from its checksummed PECL tarball, with
phpize and default configure options); opcache is built in.
`laravel-octane-frankenphp` installs `laravel/octane` 2.27.0 at build.
The other PHP dependencies are locked in each target's `composer.lock`
(`kinetis-frankenphp/` (also for `kinetis-fpm`), `kinetis-amphp/`, `kinetis-roadrunner/`, `laravel/` for both Laravel
targets, `symfony-frankenphp/`, `hyperf-swoole/`, `spiral-roadrunner/`).
`spiral-roadrunner` builds on `php:8.4.28-cli-alpine` and takes `rr` from
`ghcr.io/roadrunner-server/roadrunner:3.3.2`, pinned by tag and
multi-arch digest (`sha256:2d7d5af0…389114`). `hyperf-swoole` and the Go, Rust, Python and Node.js
targets pin their toolchains, base images and dependencies in their own
`VERSIONS.md`; `fastapi` pins its base image by tag and digest
(`python:3.15.3-slim-trixie@sha256:3d798c82…cadc4e`), and `nestjs` does
the same (`node:26.15.0-trixie-slim@sha256:d1bc497d…8346818`) and locks its
npm dependencies in `package-lock.json`. MySQL is
`mysql:8.4.13` in both environments. Each run's `README.txt` lists the
base images and the locked version of every direct dependency for the
targets it ran, read from the checkout it ran from (`run_versions` in
`scripts/bench-lib.sh`).

### Infrastructure parity and headroom

The rig must never bind before the framework under test does, and must
be configured the same way in both environments:

- MySQL version: the `mysql:8.4.13` image in both environments, the
  local compose `mysql`/`migrate` services and the AWS db instance
  (`infra/scripts/setup-db.sh` runs the same image with host networking;
  Ubuntu 24.04's own `mysql-server` package would be MySQL 8.0).
- MySQL durability, identical locally (`docker-compose.yml`'s mysql
  command) and on AWS (`infra/scripts/setup-db.sh`):
  `innodb_flush_log_at_trx_commit = 2` (redo log flushed about once a
  second rather than on every commit) and no binary log
  (`skip-log-bin`). `/updates` therefore measures the framework's
  per-row UPDATE round trips rather than the disk's fsync latency. Local
  runs before this change used MySQL's durable defaults, so their
  `/updates` numbers are not comparable with later ones.
- MySQL `max_connections = 1000` — well above any target's
  `DB_POOL_SIZE`, and above a 128-child PHP-FPM target's per-request
  connections.
- MySQL `max_connect_errors = 1000000` — MySQL blocks a client host
  outright after too many failed connection attempts, and a one-off
  bad deploy must not permanently wedge a run.
- `net.ipv4.ip_local_port_range` widened and `tcp_tw_reuse` enabled
  per app container — sustained 2000+ req/s of short-lived outbound
  DB connections can exhaust the default ~28k ephemeral port range
  before any CPU/DB/pool limit is reached, and a container's own
  network namespace means host-level sysctls don't apply.

---

## Running it locally

```sh
# Bring the whole stack up (every app + mysql + migrate), without the
# load-generator client:
docker compose up --build -d

# Smoke-test one framework by hand, e.g. Kinetis on its published port,
# then run the full correctness check against it (needs curl and jq):
curl http://localhost:8081/json
./scripts/validate-target.sh http://localhost:8081

# Run the full concurrency/query-count sweep plus the fixed-rate ramp
# across the default targets and write combined results tables (≈70 min
# per target — scope it with TARGETS, see below). run.sh first rebuilds
# the load-generator image (`docker compose --profile benchmark build
# wrk`, which `up --build` skips) and, unless RAMP=0, checks that it
# contains a working wrkx, exiting before any test if not. Each target
# is validated before it is measured, and skipped if it fails:
./run.sh

# Stop containers between runs, keeping the seeded database and
# installed vendor/ intact (never pass -v — that would force a full
# reseed/reinstall on the next run):
docker compose down
```

Published ports: `8081` Kinetis (FrankenPHP), `8082` Laravel, `8083`
Symfony, `8084` CodeIgniter, `8085` Yii2, `8086` CakePHP, `8087` Slim,
`8088` Kinetis (nginx + PHP-FPM), `8089` Laravel (Octane on FrankenPHP),
`8090` Slim (FrankenPHP worker mode), `8092` Kinetis (RoadRunner), `8093`
Spiral (RoadRunner), `8094` Symfony (FrankenPHP worker mode), `8095` Gin,
`8096` Laravel Go, `8097` Axum, `8098` Laravel Rust, `8099` FastAPI, `8100`
Kinetis (AMPHP), `8101` Hyperf (Swoole), `8102` NestJS (Fastify).

`run.sh` sweeps concurrency levels `16, 32, 64, 128, 256` across
`/json`, `/db`, `/fortunes`, `/plaintext` for every framework, then
sweeps `queries=1,5,10,15,20` at a fixed concurrency of `256` across
`/queries`/`/updates` — TechEmpower's own two-different-sweep-axis
split, not one sweep collapsed into the other. Each point is a 10s
unmeasured warm-up followed by a 30s measured `wrk` run. After a
target's sweep, the fixed-rate `wrkx` ramp phase runs against it (see
[Measurement methodology](#measurement-methodology) below). CPU/memory
are sampled throughout every measured window. What lands under
`results/<timestamp>/`:

| File | Contents |
|---|---|
| `results.csv` | Closed-loop sweep, one row per point. The original 12 columns, unchanged and in the same order (`framework,test,level_type,level,requests_per_sec,latency_avg_ms,latency_stdev_ms,latency_max_ms,p50_ms,p75_ms,p90_ms,p99_ms`), then `cpu_avg_pct,cpu_max_pct,mem_avg_mb,mem_max_mb,rps_per_core`. The latency columns are **uncorrected** — see below. |
| `ramp.csv` | Every fixed-rate stage: `framework,test,level,repeat,stage_pct,target_rps,achieved_rps,p50_ms,p90_ms,p99_ms,p999_ms,socket_errors,non_2xx` plus the same five resource columns. Percentiles are coordinated-omission corrected. `level` is the concurrency for json/db/fortunes/plaintext and the query count for queries/updates (those run at concurrency 256). |
| `ramp-summary.csv` | Per target/test point, medians over repeats: `framework,test,level,peak_rps,repeats,capped_repeats,max_sustainable_rps,max_sustainable_pct,cap_status,p99_ms_at_80pct`. |
| `results.md` | `README.txt` plus all three tables rendered as text. |
| `README.txt` | The methodology banner, the sizing (`APP_CORES`/`DB_POOL_SIZE`) and exact durations/ramp settings the run used, the pinned versions of each target, and a `SKIPPED <target>: <reason>` line per target that failed to start or validate. |
| `validation/<framework>.txt` | The correctness validator's report for each target. |
| `raw/<framework>_<test>_<level_type><level>.txt` / `_stats.csv` | Full `wrk` output and the docker stats samples for each sweep point. |
| `raw/<framework>_<test>_ramp_<level_type><level>_r<repeat>_<pct>pct.txt` / `_stats.csv` | Full `wrkx` output and samples for each ramp stage. |

Knobs (all environment variables):

| Variable | Default | Meaning |
|---|---|---|
| `TARGETS` | the default comparison set (`DEFAULT_TARGETS` in `run.sh`) | `name:port` pairs to run, e.g. `"kinetis-frankenphp:8081 kinetis-fpm:8088 slim-frankenphp:8090"`. Any compose app service can be named. |
| `CONCURRENCY_LEVELS` / `QUERY_COUNTS` | `16 32 64 128 256` / `1 5 10 15 20` | The closed-loop sweep axes. |
| `DURATION` / `WARMUP_DURATION` | `30` / `10` | Seconds per measured closed-loop run / per warm-up (sweep points and ramp test points). |
| `RAMP` | `1` | `RAMP=0` skips the fixed-rate phase (no `ramp*.csv`). |
| `RAMP_TESTS` | `json db fortunes plaintext queries updates` | Which tests get a ramp. |
| `RAMP_STAGES` | `50 70 80 85 90 95 100 110` | Stage rates as percent of the closed-loop peak at the same point (sorted ascending). |
| `RAMP_REPEATS` | `2` | Passes over all stages per test point. |
| `RAMP_STAGE_DURATION` | `30` | Seconds per stage. Keep it ≥ 20: wrkx spends up to ~10s calibrating, and longer under overload. |
| `RAMP_CONCURRENCY` / `RAMP_QUERY_COUNT` | `256` / `20` | The point each ramp runs at — json/db/fortunes/plaintext at `RAMP_CONCURRENCY`, queries/updates at `queries=RAMP_QUERY_COUNT` and concurrency 256. That point must also be in the closed-loop sweep, since it supplies the peak; if it isn't, that ramp is skipped with a warning. |

**Runtime.** About **20 minutes per target** for the closed-loop sweep
(30 points × 40s) plus about **50 minutes per target** for the ramp
(6 test points × (10s warm-up + 2 repeats × 8 stages × 30s)), plus a few
seconds of container start/stop per run: about 70 minutes per target,
about 5.8 hours for the five-target default set. Scope a run with `TARGETS` (e.g. the
three-way `TARGETS="kinetis-frankenphp:8081 kinetis-fpm:8088 slim-frankenphp:8090"`
≈ 3.5 hours), `RAMP_TESTS`, or `RAMP=0`.

A quick end-to-end check of the harness itself (not a benchmark):

```sh
TARGETS="slim:8087" CONCURRENCY_LEVELS="16" QUERY_COUNTS="1" DURATION=5 WARMUP_DURATION=2 \
    RAMP_TESTS=json RAMP_CONCURRENCY=16 RAMP_STAGES="50 110" RAMP_REPEATS=1 RAMP_STAGE_DURATION=10 ./run.sh
```

### Measurement methodology

**Two load generators, two jobs.**

- **`wrk` (closed loop) — throughput.** Each connection sends its next
  request only once the previous response arrives. That makes
  `requests_per_sec` a good "how fast can it go at this concurrency"
  number, and it is what the concurrency and query-count sweeps report.
  It also makes the latency columns unreliable at the tail. While the
  server stalls, the client sends nothing, so the requests that *would*
  have waited are never sampled (*coordinated omission*). The
  `p90_ms`/`p99_ms` (and `latency_*`) columns in `results.csv` are
  therefore **uncorrected**, and understate tail latency, increasingly
  so at high concurrency. Use them for relative comparison at most;
  use the ramp for tail latency.
- **[`wrkx`](https://github.com/devhands-io/wrkx) (fixed rate) — corrected
  latency and capacity.** A maintained derivative of Gil Tene's wrk2
  (wrk2 plus community fixes), the generator the [Yii3
  benchmarks](https://github.com/Yii3-Benchmarks/app-api) use. It sends
  at a constant total rate (`-R`) regardless of how fast responses come
  back, and measures each request's latency from when it was
  *scheduled* to be sent, so stalls show up in the percentiles. It is
  built from source at commit `bec57539360771bedc2fc63a48e3746f1b7a9975`
  — devhands-io/wrkx's `main` HEAD as of 2026-10-27 (its only tag,
  `v0.1.5`, is not on `main` but on the unmerged `devel` line, which
  adds a QuickJS scripting engine among ~125 other commits), and the same
  `WRKX_REF` the Yii3 benchmarks pin in
  [`benchmark/Dockerfile.wrkx`](https://github.com/Yii3-Benchmarks/app-api/blob/d9d609fb243cc2b67ab80e2e6d49e9a97537122c/benchmark/Dockerfile.wrkx#L3)
  — in `docker/wrk/Dockerfile` and
  natively on the AWS client by `infra/scripts/setup-client.sh`. On
  non-x86_64 Docker hosts (Apple Silicon) the image swaps in a pinned
  LuaJIT 2.1 and applies three small portability fixes, since wrkx's
  bundled LuaJIT 2.0 has no arm64 backend; x86_64 builds are unmodified.

**Ramp phase.** After a target's closed-loop sweep, for each test
point in `RAMP_TESTS` — json, db, fortunes, plaintext at concurrency 256;
queries, updates at `queries=20`, concurrency 256 — the harness takes
that point's closed-loop `requests_per_sec` as its *peak*. It runs one
unmeasured warm-up (`WARMUP_DURATION`, at the first stage's rate), then
`RAMP_REPEATS` passes over the stages: 50, 70, 80, 85, 90, 95, 100 and
110% of peak, each a separate 30s constant-rate run with the same
connections and threads as the sweep. Every stage is one `ramp.csv` row.

**Cap rule (max sustainable RPS).** Per repeat, walking the stages in
ascending order: the first stage whose achieved RPS is more than 5% below
its target (`achieved_rps < 0.95 × target_rps`), or that has any
`socket_errors` or `non_2xx` responses, is the failing stage. Fast error
responses don't count as sustained capacity.
The point's max sustainable RPS is the **target rate of the stage before
it**, or 0 if the very first stage fails. If no stage fails, the repeat is
**not capped** and contributes its highest stage's target, which is a
lower bound on capacity, not a measurement of it. `ramp-summary.csv`
reports the median of that value over repeats (and of its stage
percent). `cap_status` is `capped`, `not capped`, or
`capped in k/n repeats`. `p99_ms_at_80pct` is the median corrected p99
of the 80% stage, a fair like-for-like tail-latency point because every
target runs it at the same fraction of its own capacity. A missed target can be the load generator's limit as
well as the server's — locally, where client and server share one
host, quite possibly so.

**CPU/memory sampling.** `docker stats` samples the target container
about once a second, only while the measured `wrk`/`wrkx` run is going.
The tool's own start/end timestamps bound the window, so warm-ups,
container start/stop and the gaps between runs never count. Locally,
MySQL's container is sampled alongside it. Its rows are labelled `mysql`
in each `raw/*_stats.csv` but are not folded into the CSV columns. CPU
is docker's figure, where **100% = one core** (so 200% is two cores
fully busy); memory is in MiB (docker's KiB/MiB/GiB and kB/MB/GB are
all converted). `rps_per_core = requests_per_sec / (cpu_avg_pct / 100)`
— requests served per core-second of CPU actually used. That is the
like-for-like efficiency number when targets use different amounts of
CPU (e.g. kinetis-frankenphp vs. kinetis-fpm vs. slim-frankenphp under the same
2-CPU limit). Columns are left empty if a run produced no samples.

### Local methodology — read before trusting these numbers

TechEmpower runs the application, the database, and the `wrk`
load-generator client on three **separate physical machines** connected
by a dedicated switch, specifically so the load generator's own
CPU/network usage never contends with the app or database under test.

Locally, every container (the apps under test, the database, the
client) runs on **one Docker host**, sharing the same physical CPU package, kernel scheduler,
loopback network stack, and disk I/O — there is no real hardware
isolation between roles, only per-container CPU/memory limits (`cpus:
"2"`, `memory: 2g` on each service) as a partial approximation.

**Consequently: local results are only meaningful as relative,
same-machine comparisons between the targets of one run, run back to back
under identical conditions on the same hardware. They are not
comparable to TechEmpower's own published results, and are not directly
comparable to the AWS run's numbers either (different hardware, and the
AWS run has genuine machine isolation the local run doesn't).**

---

## Running it on AWS — real machine isolation

`infra/` provisions three separate EC2 instances via CDK — **app**
(Docker, one framework's container running at a time), **db** (MySQL as
the `mysql:8.4.13` image with host networking, not RDS), **client** (native `wrk` and `wrkx`) — so the load generator, the
database, and the framework under test never share CPU/scheduler time,
closely matching TFB's own real practice (short of TFB's own dedicated
physical hardware and switch).

### Prerequisites

- AWS credentials with permission to create VPC-scoped resources (EC2
  instances, security groups, IAM role/instance profile) in the target
  account/region. No key pair is created or needed — every instance is
  managed exclusively via SSM Session Manager, no inbound SSH anywhere.
- Node.js (for the CDK CLI) and the AWS CLI, both on the machine running
  these scripts (not on the EC2 instances themselves).
- `jq` is not required — plain `aws ... --query ... --output text` is
  used throughout.

### One-time setup

```sh
cd infra
npm install
npx cdk bootstrap          # once per AWS account+region
```

### Full run — the easy path

```sh
cd infra/scripts

# Provisions the 3 instances (npx cdk deploy), then installs/configures
# MySQL on db, Docker + builds every kb-* image on app, and wrk, jq and a
# pinned wrkx build on client — via SSM, no SSH. Idempotent; safe to re-run.
./deploy-and-setup.sh

# Runs the full concurrency/query-count sweep plus the fixed-rate ramp
# against the real, separate instances and writes
# results/<timestamp>-aws/{results.csv,ramp.csv,ramp-summary.csv,results.md}.
# Same knobs as run.sh (DURATION, WARMUP_DURATION, RAMP, RAMP_TESTS,
# RAMP_STAGES, RAMP_REPEATS, RAMP_STAGE_DURATION, ...); TARGETS takes
# bare names here, e.g. TARGETS="kinetis-frankenphp kinetis-fpm slim-frankenphp",
# and defaults to the same comparison set as run.sh.
./run-aws-sweep.sh

# Tear everything down once you're done — removes the 3 instances,
# their security groups, and the shared IAM role. The looked-up default
# VPC itself is never touched.
cd ..
npx cdk destroy
```

Set `AWS_PROFILE=<profile>` and/or `AWS_REGION=<region>` (default
`eu-west-1`) in the environment before any of the above if you're not
using the default profile/region. `STACK_NAME` (default
`KinetisBenchmarksStack`) only needs setting if you changed it in
`infra/bin/infra.ts`.

### What each script does

All under `infra/scripts/`:

| Script | Runs where | What it does |
|---|---|---|
| `lib.sh` | sourced, not run directly | Shared `stack_output()` (reads a CloudFormation output), `ssm_run()` (sends a command via SSM, polls for completion, returns stdout or fails loudly with stderr); also sources `scripts/bench-lib.sh`, the wrk/wrkx/docker-stats parsing (`to_ms()` included) and ramp logic shared with local `run.sh`. |
| `setup-db.sh` | on the **db** instance, via SSM | Installs Docker if missing, clones/pulls this repo, and runs MySQL as the `mysql:8.4.13` image (container `kb-mysql`, host networking, data in the `kb-mysql-data` volume) with `max_connections = 1000`, `innodb_flush_log_at_trx_commit = 2` and `skip-log-bin`, the same image and settings local compose uses. Stops a native MySQL left by an earlier setup, recreates the container when the pinned image changes, seeds `schema/seed.sql`. Idempotent. |
| `setup-app.sh` | on the **app** instance, via SSM | Installs Docker if missing, clones/pulls this repo, builds every `kb-<name>` image in its `IMAGES` list in parallel. Idempotent. |
| `setup-client.sh` | on the **client** instance, via SSM | Installs `wrk` and `jq` (for the correctness validator) natively (no Docker on the client, to keep its own resource footprint as close to bare metal as possible), and builds `wrkx` from source at the pinned commit into `/usr/local/bin/wrkx`, recording the commit in `/usr/local/share/wrkx/REF`. It skips the build when that commit is already installed. |
| `deploy-and-setup.sh` | your machine | `cdk deploy`, waits for each instance's SSM agent to register, then runs the three scripts above in the right order. |
| `run-aws-sweep.sh` | your machine, driving app+client via SSM | Reads the app instance's `nproc` once and sizes every target from it (`APP_CORES`, `DB_POOL_SIZE`; see [Sizing contract](#sizing-contract)). For each target: starts its container on the app instance (`docker run -p 8080:8080 ...` with the DB settings and those two variables, no CPU/memory limit), waits for it to answer, runs `scripts/validate-target.sh` against it from the client instance (copied there once per sweep) and skips it with a warning if it fails or never started, then runs the same concurrency/query-count wrk sweep and wrkx ramp as local `run.sh` (via SSM on the client instance, targeting the app instance's private IP directly — no port published to the internet), stops the container, moves to the next framework. Around each measured run it starts `scripts/docker-stats-sampler.sh` on the app instance against `kb-active` (background, via SSM) and collects and deletes its samples afterwards. An EXIT trap stops a sampler left running by a failed run, every sampler also exits on its own at a deadline, and installing or starting a sampler first kills one a crashed sweep left behind. The db instance's MySQL (the `mysql:8.4.13` container) is not sampled. Writes `results/<timestamp>-aws/`. |

### Manual walkthrough — every command by hand

Useful for debugging a failed step, or if you'd rather not run the
wrapper scripts at all. Every one of the commands below is exactly what
the corresponding script above automates.

**1. Provision the stack**

```sh
cd infra
npx cdk deploy --require-approval never
```

Read the outputs (or re-fetch them any time):

```sh
STACK=KinetisBenchmarksStack
REGION=eu-west-1

aws cloudformation describe-stacks --stack-name "$STACK" --region "$REGION" \
    --query 'Stacks[0].Outputs' --output table
```

You need `AppInstanceId`, `AppPrivateIp`, `DbInstanceId`, `DbPrivateIp`,
`ClientInstanceId` for everything below.

**2. Confirm SSM is ready on each instance**

```sh
aws ssm describe-instance-information --region "$REGION" \
    --filters "Key=InstanceIds,Values=<instance-id>" \
    --query 'InstanceInformationList[0].PingStatus' --output text
```

Should print `Online`. Takes ~30–60s after the instance first becomes
`running`.

**3. Run a command on an instance via SSM**

Every setup step below is really this same two-call pattern — send,
then poll for the result:

```sh
CMD_ID=$(aws ssm send-command \
    --instance-ids <instance-id> \
    --document-name AWS-RunShellScript \
    --parameters 'commands=["echo hello"]' \
    --region "$REGION" --query 'Command.CommandId' --output text)

# Poll until Status is Success/Failed/Cancelled/TimedOut:
aws ssm get-command-invocation \
    --command-id "$CMD_ID" --instance-id <instance-id> \
    --region "$REGION" --query 'Status' --output text

# Once Success, read the output:
aws ssm get-command-invocation \
    --command-id "$CMD_ID" --instance-id <instance-id> \
    --region "$REGION" --query 'StandardOutputContent' --output text
```

To run a whole script this way, pass its contents as one string in the
`commands` array — the easiest way to build that JSON-escaped array
correctly by hand is:

```sh
COMMAND=$(cat infra/scripts/setup-db.sh)
aws ssm send-command \
    --instance-ids <db-instance-id> \
    --document-name AWS-RunShellScript \
    --parameters "commands=[$(python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))' <<< "$COMMAND")]" \
    --region "$REGION" --query 'Command.CommandId' --output text
```

**4. Set up each instance**

Run `setup-db.sh`'s contents on the db instance, `setup-app.sh`'s on the
app instance, `setup-client.sh`'s on the client instance, each via the
pattern above. `setup-app.sh` takes the longest (builds every Docker
image) — expect several minutes.

**5. Start one framework on the app instance**

```sh
NAME=kinetis-frankenphp   # or laravel-octane-frankenphp / symfony-frankenphp / any other kb-<name> image setup-app.sh built
DB_IP=<DbPrivateIp>
# The sizing contract for the 8-vCPU app instance: APP_CORES = nproc,
# DB_POOL_SIZE = APP_CORES x 16.

aws ssm send-command --instance-ids <app-instance-id> --document-name AWS-RunShellScript \
    --parameters "commands=[\"docker run -d --name kb-active -p 8080:8080 -e DB_CONNECTION=mysql -e DB_HOST=${DB_IP} -e DB_PORT=3306 -e DB_NAME=tfbench -e DB_USER=tfbench -e DB_PASSWORD=tfbench -e APP_CORES=8 -e DB_POOL_SIZE=128 kb-${NAME}\"]" \
    --region "$REGION"
```

**6. Confirm it's answering, from the client instance**

```sh
APP_IP=<AppPrivateIp>
aws ssm send-command --instance-ids <client-instance-id> --document-name AWS-RunShellScript \
    --parameters "commands=[\"curl -sf http://${APP_IP}:8080/plaintext\"]" \
    --region "$REGION"
# then poll/read the invocation as in step 3
```

**7. Run wrk against it, from the client instance**

```sh
aws ssm send-command --instance-ids <client-instance-id> --document-name AWS-RunShellScript \
    --parameters "commands=[\"wrk -H 'Host: ${APP_IP}' --latency --timeout 8 -d 30 -c 64 -t 4 http://${APP_IP}:8080/json\"]" \
    --region "$REGION"
# poll/read the invocation — StandardOutputContent is wrk's normal report
```

Repeat for every route/concurrency-level/query-count combination you
want — `run-aws-sweep.sh` is exactly this loop, with the concurrency
levels `16 32 64 128 256` for `/json`, `/db`, `/fortunes`, `/plaintext`,
and query counts `1 5 10 15 20` at a fixed concurrency of `256` for
`/queries`/`/updates`, parsed into a CSV. A fixed-rate ramp stage is the
same call with `wrkx` and a target rate, e.g. 80% of a 10,000 req/s peak:
`wrkx -H 'Host: ${APP_IP}' --latency --timeout 8 -d 30 -c 256 -t 4 -R 8000 http://${APP_IP}:8080/json`.

**8. Stop the current framework before starting the next one**

```sh
aws ssm send-command --instance-ids <app-instance-id> --document-name AWS-RunShellScript \
    --parameters '{"commands":["docker stop kb-active && docker rm kb-active"]}' \
    --region "$REGION"
```

**9. Tear down**

```sh
cd infra
npx cdk destroy
```

### AWS cost

Real on-demand pricing in `eu-west-1` (fetched via the AWS Pricing API,
not estimated): `c6i.2xlarge` (app, db) is $0.3648/hr each,
`c6i.xlarge` (client) is $0.1824/hr — **$0.912/hr total** for all
three instances running. The sweep dominates the run time:
≈20 minutes per target for the closed-loop sweep and ≈50 minutes for the
ramp (see "Runtime" under [Running it locally](#running-it-locally)).
On AWS each measured run also costs a few SSM round trips of a few
seconds each (warm-up, sampler start, client run, sampler collect),
roughly another 20–25 minutes per target. Budget **≈1.5 hours per
target**, so ≈7.5 hours and **≈$7** for the five-target default set, or ≈4.5 hours / ≈$4 for a
three-target run such as `TARGETS="kinetis-frankenphp kinetis-fpm slim-frankenphp"`
(`RAMP=0` brings it back to ≈25 minutes per target). Deploy, setup and
destroy add well under an hour. EBS storage is negligible, and there's
no data-transfer cost beyond the free tier, since nothing crosses an AZ
or leaves the VPC. Nothing is left running after `cdk destroy`; there's
no idle cost between runs.

### What's deliberately not in the AWS stack

- **No key pair, no inbound SSH anywhere** — every instance is managed
  exclusively via SSM Session Manager. The IAM role attached to all
  three instances carries only `AmazonSSMManagedInstanceCore`.
- **No RDS** — the db instance runs MySQL itself (the same pinned
  `mysql:8.4.13` image as the local run, with host networking, so no
  NAT or proxy hop), matching TechEmpower's own real practice of a
  dedicated database box rather than a managed service with an extra
  network hop.
- **No load balancer, no auto-scaling** — this is a fixed, three-node
  benchmark rig, not a production service.
- **No public port on the app instance** — its security group only
  accepts `:8080` from the client instance's own security group, never
  from the internet.

---

## RoadRunner comparison — a separate benchmark, same full sweep

`kinetis-roadrunner` and `kinetis-frankenphp` are **not** part of the default
comparison set above; `spiral-roadrunner` is. Together they answer a
narrower, different question: not "how does Kinetis compare to the other
frameworks," but two focused comparisons that both anchor on
`kinetis-frankenphp` as the shared reference point. Narrower in *which
targets* run, not in how thoroughly each one does — this gets the exact
same full sweep as the main suite, just across 3 targets instead of the
default 5.

- **FrankenPHP vs. RoadRunner, same framework.** `kinetis-frankenphp` vs.
  `kinetis-roadrunner` — the identical Kinetis application from
  `kinetis-frankenphp/`, unmodified, served by RoadRunner's own `rr serve` instead
  of FrankenPHP (`RuntimeDetector` picks the right adapter on its own;
  only the Dockerfile/composer.json/`.rr.yaml` differ). What the
  runtime itself costs, holding the framework fixed.
- **Kinetis vs. Spiral, same runtime.** `kinetis-roadrunner` vs.
  `spiral-roadrunner` — Spiral Framework's own RoadRunner target (raw
  SQL via Cycle's DBAL only, no ORM entities/schema, the same
  minimal-target style every framework here uses). What the framework
  costs, holding RoadRunner fixed — RoadRunner's own equivalent of
  `kinetis-frankenphp` vs. `slim-frankenphp` in the main suite. Both
  RoadRunner targets size their pools by the sizing contract
  (`ceil(2.5 x APP_CORES)` workers, 5 locally) on the same pinned
  RoadRunner 3.3.2 image. The PHP differs: `kinetis-roadrunner` runs PHP
  8.6.0 (`php:8.6.0-nts-alpine`, which the latest Kinetis releases need),
  `spiral-roadrunner` PHP 8.4.28 (`php:8.4.28-cli-alpine`).

The exact same full sweep described in "Running it locally" above —
every concurrency level, every query count, nothing scaled down. The
only difference from the default run is which targets
`TARGETS` names:

```sh
# Bring up just these three targets plus their shared dependencies:
docker compose up --build -d mysql migrate kinetis-frankenphp kinetis-roadrunner spiral-roadrunner

# Scope run.sh to just these 3 targets — CONCURRENCY_LEVELS and
# QUERY_COUNTS left unset, so both default to the same full sweep the
# default run uses:
TARGETS="kinetis-frankenphp:8081 kinetis-roadrunner:8092 spiral-roadrunner:8093" ./run.sh
```

---

## What's deliberately not attempted here (either environment)

- No Postgres variant — only MySQL 8.4 (`mysql:8.4.13`). This suite measures each
  framework's request/serialization/DB-round-trip overhead, not
  MySQL-vs-Postgres performance.
- The perf sweep itself never runs in CI — shared, noisy CI runner
  hardware can't produce a reproducible requests/sec number; running it
  there would only manufacture flaky, meaningless "regressions."
- No `queries`/`updates` batching (`WHERE id IN (...)`, a bulk
  `UPDATE`) — TechEmpower's own rule is one query per row, deliberately
  measuring per-round-trip overhead, not what a hand-optimized query
  could achieve.
