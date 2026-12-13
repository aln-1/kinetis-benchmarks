# nestjs target: pinned versions

Category: **full framework** (DI container, modules, providers,
controllers), not labelled in the summary tables. Its HTTP layer is a micro
framework, Fastify. NestJS runs on its Fastify platform adapter, with
Node.js `cluster` worker processes, hand-written SQL on `mysql2/promise`
pools (no ORM), and Handlebars templates through `@fastify/view`.

All versions were the latest stable releases on 2026-12-13, looked up with
`npm view` from the registry. Node.js came from the official `node` image;
26.15.0 is the newest 26.x tag and an LTS release. Every dependency is pure
JavaScript, so the image builds the same on `amd64` and `arm64`.

| Component | Version | Notes |
|---|---|---|
| Node.js | 26.15.0 | LTS; `process.release.lts` = `Lithium` |
| V8 | 14.6.202.34-node.58 | as bundled with Node 26.15.0, default flags (no JIT tuning) |
| libuv | 1.52.1 | as bundled |
| llhttp | 9.5.0 | Node's HTTP/1.1 parser, as bundled |
| Base image | `node:26.15.0-trixie-slim` | official, amd64 + arm64v8; pinned by tag and digest (see below) |
| NestJS | 12.6.3 | `@nestjs/core`, `@nestjs/common`, `@nestjs/platform-fastify` |
| Fastify | 5.12.8 | the exact version `@nestjs/platform-fastify` 12.6.3 depends on; find-my-way 9.10.2 (router), light-my-request 6.8.1 |
| `@fastify/view` | 12.0.1 | registered by Nest's `app.setViewEngine()`, `production: true` (templates compiled once, cached) |
| Handlebars | 4.7.10 | `{{ }}` HTML-escapes `& < > " ' \` =` |
| mysql2 | 3.26.6 | `mysql2/promise` pool, `pool.execute()` (server-side prepared statements, cached per connection) |
| reflect-metadata | 0.2.2 | |
| rxjs | 7.8.2 | Nest peer dependency |
| TypeScript | 7.0.2 | build only, `experimentalDecorators` + `emitDecoratorMetadata`; `@types/node` 26.6.12 |

`package-lock.json` locks the full closure (116 packages, `npm ci`). The
image installs production dependencies only (`npm ci --omit=dev`), and
`@nestjs/testing` 12.6.3 is a dev dependency used by the tests alone. No
`@nestjs/platform-express` is installed.

The base image is pinned by tag and multi-arch index digest:

    node:26.15.0-trixie-slim@sha256:d1bc497dd8ceb2b022365a924f667bca16d1cfe64079911ede70f426a8346818

## Runtime

    NODE_ENV=production node dist/src/main.js

- The `cluster` primary forks `APP_CORES` workers and serves no requests
  itself. Each worker runs one Nest application (`NestFactory.create` with
  `FastifyAdapter`) on its own event loop, listening on the shared port
  8080. That is one event loop per process, like Kinetis on AMPHP.
  Node's default cluster scheduling on Linux (`SCHED_RR`) has the primary
  accept each connection and hand it to the workers in turn. wrk keeps its
  connections open, so this costs the primary almost nothing during a run.
- `APP_CORES` defaults to `os.availableParallelism()`. That follows CPU
  affinity but not a CFS CPU quota, so set it explicitly under `cpus:`
  limits. The primary validates the sizing before it forks and passes the
  resolved values to every worker.
- If a worker dies, the primary stops the others and exits non-zero, so a
  run never measures fewer workers than it reports. On SIGTERM the primary
  stops the workers, which close Fastify and their pools through Nest's
  shutdown hooks.
- `DB_POOL_SIZE` caps the total MySQL connections and defaults to
  `APP_CORES * 16`. Each worker gets one pool with `connectionLimit =
  floor(DB_POOL_SIZE / APP_CORES)`, the fastapi rule (16 locally, 16 on
  AWS). Startup fails if `DB_POOL_SIZE < APP_CORES`. Connections open
  lazily, as fastapi's do, and stay open once opened.
- Connections run in autocommit mode (the server default), like the PHP
  targets' PDO default and fastapi, so each SELECT and UPDATE commits on
  its own.
- `allowPublicKeyRetrieval: true`: MySQL 8.4's `caching_sha2_password`
  needs an RSA public-key exchange on a user's first login after the
  server starts. mysql2 3.26 implements it but refuses it without TLS by
  default (`PUBLIC_KEY_RETRIEVAL_NOT_ALLOWED`), so a cold server would
  reject every connection. fastapi sets the same option for asyncmy.
- Logging is off: Nest's logger (`logger: false`) and Fastify's
  (`logger: false`).
- Responses use Fastify's default serializer (`JSON.stringify`). No route
  declares a response schema, so fast-json-stringify is never used.

## Database path

Hand-written, parameterised SQL. The SQL lives in two Nest providers,
`WorldRepository` and `FortuneRepository`, which mirror Kinetis'
repositories. A `Database` provider owns the worker's pool. There is no
ORM, entity mapping or unit of work.

- `/db` and `/fortunes` run one `pool.execute()`, which takes one pooled
  connection, runs one statement and releases the connection.
- `/queries?queries=N` starts N `pool.execute()` SELECTs at once and awaits
  them with `Promise.all`. Each one takes its own pooled connection, like
  Kinetis' `concurrently()` and fastapi's `asyncio.gather`.
- `/updates?queries=N` runs the N SELECTs the same way, then N
  single-row `UPDATE world SET randomNumber = ? WHERE id = ?` statements,
  also with `Promise.all`, each on its own connection. Every row costs one
  SELECT and one UPDATE, always sent, even when the value is unchanged.
  Nothing is batched or chunked.
- When one request starts more statements than the per-process
  `connectionLimit` (N goes up to 500), the extra ones wait in the pool's
  queue (`waitForConnections: true`, `queueLimit: 0`) for a returned
  connection. They don't fail, and the process never opens more than
  `connectionLimit` connections. mysql2 has no acquire timeout here,
  unlike SQLAlchemy's 30 s `pool_timeout`.

`/fortunes` sorts by code point (UTF-8 byte order), not by JavaScript's
UTF-16 code-unit `<`. The two differ only between U+E000..U+FFFF and
astral characters.

## Tests

    docker build --target build -t kb-nestjs-build nestjs
    docker run --rm kb-nestjs-build npm test

The tests use Node's built-in test runner on the real Nest application and
Fastify adapter, with requests sent through Fastify's `inject()`.
`@nestjs/testing` replaces the `Database` provider with a stub pool, so the
tests don't need MySQL. They count the statements per request and check
that the N SELECTs and UPDATEs overlap. They also check the clamp, the
escaping, the sort and the markup.
