from __future__ import annotations

import random
from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from pathlib import Path
from typing import Annotated

import jinja2
from fastapi import Depends, FastAPI, Response
from fastapi.responses import HTMLResponse
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm.attributes import flag_modified

from .db import Fortune, World, engine, get_session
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
    await engine.dispose()


app = FastAPI(debug=False, lifespan=lifespan)

Session = Annotated[AsyncSession, Depends(get_session)]


def random_id() -> int:
    return random.randint(1, MAX_ID)


async def load_world(session: AsyncSession, world_id: int) -> World:
    # select() rather than session.get(): get() answers a repeated id from
    # the identity map without a query, and every row must cost a SELECT.
    return (await session.scalars(select(World).where(World.id == world_id))).one()


def world_json(world: World) -> dict[str, int]:
    return {"id": world.id, "randomNumber": world.random_number}


@app.get("/plaintext")
async def plaintext() -> Response:
    # An explicit header, because media_type="text/plain" would have
    # Starlette append "; charset=utf-8".
    return Response(b"Hello, World!", headers={"content-type": "text/plain"})


@app.get("/json")
async def json() -> dict[str, str]:
    return {"message": "Hello, World!"}


@app.get("/db")
async def single_query(session: Session) -> dict[str, int]:
    return world_json(await load_world(session, random_id()))


# queries is taken as a plain string and clamped by hand so that
# "foo" yields 1 row instead of FastAPI's 422 for an invalid int.
@app.get("/queries")
async def multiple_queries(session: Session, queries: str | None = None) -> list[dict[str, int]]:
    count = clamp_queries(queries)
    return [world_json(await load_world(session, random_id())) for _ in range(count)]


@app.get("/updates")
async def updates(session: Session, queries: str | None = None) -> list[dict[str, int]]:
    count = clamp_queries(queries)
    results = []
    for _ in range(count):
        world = await load_world(session, random_id())
        world.random_number = random_id()
        # Force the UPDATE even when the new value happens to equal the
        # old one, and flush per row so each row is its own statement.
        flag_modified(world, "random_number")
        await session.flush()
        results.append(world_json(world))
    await session.commit()
    return results


@app.get("/fortunes")
async def fortunes(session: Session) -> HTMLResponse:
    rows = list((await session.scalars(select(Fortune))).all())
    rows.append(Fortune(id=0, message="Additional fortune added at request time."))
    # str ordering is code point ordering, which is UTF-8 byte ordering.
    rows.sort(key=lambda fortune: fortune.message)
    return HTMLResponse(fortunes_template.render(fortunes=rows))
