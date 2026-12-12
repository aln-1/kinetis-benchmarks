from __future__ import annotations

import asyncio
import random
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from pathlib import Path

import jinja2
from fastapi import FastAPI, Response
from fastapi.responses import HTMLResponse
from sqlalchemy import bindparam, select, update

from . import db
from .settings import clamp_queries

MAX_ID = 10000

templates = jinja2.Environment(
    loader=jinja2.FileSystemLoader(Path(__file__).parent / "templates"),
    autoescape=True,
    # Drop the newline after {% for %}/{% endfor %} and keep the final one,
    # so the output is byte-for-byte the markup slim's template produces
    # (apart from how each escaper spells quotes).
    trim_blocks=True,
    keep_trailing_newline=True,
)
fortunes_template = templates.get_template("fortunes.html")


@asynccontextmanager
async def lifespan(_: FastAPI) -> AsyncIterator[None]:
    yield
    await db.engine.dispose()


app = FastAPI(debug=False, lifespan=lifespan)

# Built once; each execution binds its own values. The compiled SQL is
# cached by the engine, so a request only pays for binding and the round
# trip.
SELECT_WORLD = select(db.world.c.id, db.world.c.randomNumber).where(
    db.world.c.id == bindparam("world_id")
)
UPDATE_WORLD = (
    update(db.world)
    .where(db.world.c.id == bindparam("world_id"))
    .values(randomNumber=bindparam("random_number"))
)
SELECT_FORTUNES = select(db.fortune.c.id, db.fortune.c.message)


def random_id() -> int:
    return random.randint(1, MAX_ID)


async def load_world(world_id: int) -> dict[str, int]:
    # Its own pooled connection per call, so gathered calls run in
    # parallel like Kinetis' concurrently(); one SELECT per row.
    async with db.engine.connect() as conn:
        row = (await conn.execute(SELECT_WORLD, {"world_id": world_id})).one()
    return {"id": row.id, "randomNumber": row.randomNumber}


async def store_world(world_id: int, random_number: int) -> None:
    # One single-row UPDATE per row, always sent, even when the value is
    # unchanged. AUTOCOMMIT commits it on its own.
    async with db.engine.connect() as conn:
        await conn.execute(UPDATE_WORLD, {"world_id": world_id, "random_number": random_number})


async def load_worlds(count: int) -> list[dict[str, int]]:
    return list(await asyncio.gather(*(load_world(random_id()) for _ in range(count))))


@app.get("/plaintext")
async def plaintext() -> Response:
    # An explicit header, because media_type="text/plain" would have
    # Starlette append "; charset=utf-8".
    return Response(b"Hello, World!", headers={"content-type": "text/plain"})


@app.get("/json")
async def json() -> dict[str, str]:
    return {"message": "Hello, World!"}


@app.get("/db")
async def single_query() -> dict[str, int]:
    return await load_world(random_id())


# queries is taken as a plain string and clamped by hand so that
# "foo" yields 1 row instead of FastAPI's 422 for an invalid int.
@app.get("/queries")
async def multiple_queries(queries: str | None = None) -> list[dict[str, int]]:
    return await load_worlds(clamp_queries(queries))


@app.get("/updates")
async def updates(queries: str | None = None) -> list[dict[str, int]]:
    worlds = await load_worlds(clamp_queries(queries))
    for world in worlds:
        world["randomNumber"] = random_id()
    await asyncio.gather(*(store_world(w["id"], w["randomNumber"]) for w in worlds))
    return worlds


@app.get("/fortunes")
async def fortunes() -> HTMLResponse:
    async with db.engine.connect() as conn:
        rows = [dict(row) for row in (await conn.execute(SELECT_FORTUNES)).mappings()]
    rows.append({"id": 0, "message": "Additional fortune added at request time."})
    # str ordering is code point ordering, which is UTF-8 byte ordering.
    rows.sort(key=lambda fortune: fortune["message"])
    return HTMLResponse(fortunes_template.render(fortunes=rows))
