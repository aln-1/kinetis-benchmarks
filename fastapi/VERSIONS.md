# fastapi target: pinned versions

Category: **micro framework**. FastAPI on Uvicorn worker processes, with
SQLAlchemy 2.x Core on its async engine over the `asyncmy` MySQL driver, and
Jinja2 templates.

All versions were the latest stable releases on 2026-12-09. Python packages
were looked up in PyPI's JSON API, including the `requires_dist` closure
evaluated for CPython 3.15 on Linux. Python came from the CPython release
tags, and the image tag came from docker-library's `library/python` manifest.
Every compiled package ships `cp315` manylinux wheels for both `x86_64` and
`aarch64`, so asyncmy works and the aiomysql fallback isn't needed.

| Component | Version | Notes |
|---|---|---|
| Python | 3.15.3 | released 2026-12-08 |
| Base image | `python:3.15.3-slim-trixie` | official, amd64 + arm64v8; pinned by tag (see below) |
| FastAPI | 0.166.0 | |
| Starlette | 1.10.0 | |
| Pydantic | 2.14.4 | pydantic-core 2.50.5 |
| SQLAlchemy | 2.1.10 | Core only; `[asyncmy]` extra -> greenlet 3.5.6, which `sqlalchemy.ext.asyncio` requires |
| asyncmy | 0.3.0 | MySQL driver, with `allow_public_key_retrieval` so it can log in to a cold MySQL 8.4 |
| cryptography | 51.0.1 | cffi 2.1.1, pycparser 3.12; asyncmy needs it for `caching_sha2_password`'s RSA key exchange |
| Uvicorn | 0.56.0 | the server FastAPI's deployment docs use (`fastapi run`, `--workers`) |
| uvloop | 0.24.0 | `--loop uvloop` |
| httptools | 0.9.0 | `--http httptools` |
| Jinja2 | 3.1.6 | MarkupSafe 3.0.4 |

Transitive pins are in `requirements.txt`: annotated-doc 0.0.7,
annotated-types 0.8.0, anyio 4.16.0, click 8.5.1, h11 0.16.0, idna 3.21,
opentelemetry-api 1.46.1, typing-extensions 4.16.0 and typing-inspection
0.4.5. Test-only pins are in `requirements-test.txt`: pytest 9.2.0,
httpx 0.29.0 and their dependencies.

The base image is pinned by its exact patch tag, not by digest, because the
registry wasn't reachable when it was pinned. To pin the digest as well, run:

    docker buildx imagetools inspect python:3.15.3-slim-trixie --format '{{json .Manifest.Digest}}'

and change the `FROM` line to `python:3.15.3-slim-trixie@sha256:...`.

## Runtime

    uvicorn app.main:app --host 0.0.0.0 --port 8080 --workers "$APP_CORES" \
        --loop uvloop --http httptools --no-access-log --log-level warning

- `APP_CORES` sets the worker process count. It defaults to `nproc`, which
  follows CPU affinity but not a CFS CPU quota, so set it explicitly under
  `cpus:` limits.
- `DB_POOL_SIZE` caps the total MySQL connections and defaults to
  `APP_CORES * 16`. Each worker gets `pool_size = DB_POOL_SIZE // APP_CORES`
  with `max_overflow = 0`. Startup fails if `DB_POOL_SIZE < APP_CORES`,
  because a per-process `pool_size` of 0 would mean an unlimited pool.
- Connections run in autocommit mode, like the PHP targets' PDO default, so
  each SELECT and UPDATE commits on its own.

## Database path

SQLAlchemy Core, not the ORM: `Table` objects for `world` and `fortune`,
`select()`/`update()` statements built once with bound parameters, and rows
mapped to plain dicts. There is no `AsyncSession`, identity map or unit of
work, which matches the weight of the Kinetis query builder (SQL plus a plain
DTO).

- `/db` and `/fortunes` take one pooled connection (`engine.connect()`) and
  run one statement.
- `/queries?queries=N` runs N tasks with `asyncio.gather`. Each task takes
  its own pooled connection and runs one SELECT, like Kinetis'
  `concurrently()`.
- `/updates?queries=N` gathers the N SELECTs the same way, then gathers N
  single-row `UPDATE world SET randomNumber = ? WHERE id = ?` statements,
  each on its own connection. Every row costs one SELECT and one UPDATE,
  always sent, even when the value is unchanged. Nothing is batched or
  chunked; there is no counterpart to Kinetis' opt-in `KINETIS_UPDATE_FANOUT`.
- When one request gathers more tasks than the per-process `pool_size`
  (N goes up to 500), the extra tasks wait in the pool's asyncio queue for a
  returned connection, up to SQLAlchemy's default `pool_timeout` of 30 s.
  They don't fail, and the process never opens more than `pool_size`
  connections.

## Tests

    cd fastapi
    python3.15 -m venv .venv && .venv/bin/pip install -r requirements-test.txt
    .venv/bin/python -m pytest -q

The tests stub the engine, so they don't need MySQL. They count the
connections and statements per request and check that the N SELECTs and
UPDATEs overlap.
