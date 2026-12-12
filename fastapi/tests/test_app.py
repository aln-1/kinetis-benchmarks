"""Endpoint tests with FastAPI's TestClient and a stubbed engine.

Run from fastapi/:  pip install -r requirements-test.txt && python -m pytest -q
No MySQL is needed: the real engine is created lazily and never connects,
and the tests swap in a stub that answers the Core statements.
"""

from __future__ import annotations

import asyncio
import re

import pytest
from fastapi.testclient import TestClient

from app import db, main
from app.main import app
from app.settings import clamp_queries, sizing_from_env

FORTUNES = [
    (1, "fortune: No such file or directory"),
    (2, "A computer scientist is someone who fixes things that aren't broken."),
    (3, "After enough decimal places, nobody gives a damn."),
    (4, "A bad random number generator: 1, 1, 1, 1, 1, 4.33e+67, 1, 1, 1"),
    (5, "A computer program does what you tell it to do, not what you want it to do."),
    (6, "Emacs is a nice operating system, but I prefer UNIX."),
    (7, "Any program that runs right is obsolete."),
    (8, "A list is only as strong as its weakest link. — Donald Knuth"),
    (9, "Feature: A bug with seniority."),
    (10, "Computers make very fast, very accurate mistakes."),
    (11, '<script>alert("This should not be displayed in a browser alert box.");</script>'),
    (12, "Q: What is the equivalent of Viagra for programmers? A: A can of Jolt and a pizza & a deadline."),
]


class _Row:
    def __init__(self, **values):
        self.__dict__.update(values)
        self._values = values


class _Result:
    def __init__(self, rows):
        self._rows = rows

    def one(self):
        assert len(self._rows) == 1
        return self._rows[0]

    def mappings(self):
        return [dict(row._values) for row in self._rows]


class StubConnection:
    def __init__(self, engine):
        self._engine = engine

    async def __aenter__(self):
        engine = self._engine
        engine.connections += 1
        engine.open += 1
        engine.peak_open = max(engine.peak_open, engine.open)
        return self

    async def __aexit__(self, *exc):
        self._engine.open -= 1

    async def execute(self, statement, params=None):
        engine = self._engine
        # Yield once so gathered tasks interleave, as they would while
        # waiting on MySQL; a sequential loop would never overlap.
        await asyncio.sleep(0)
        if statement is main.SELECT_WORLD:
            engine.world_selects += 1
            return _Result([_Row(id=params["world_id"], randomNumber=42)])
        if statement is main.UPDATE_WORLD:
            engine.updates.append((params["world_id"], params["random_number"]))
            return _Result([])
        if statement is main.SELECT_FORTUNES:
            engine.fortune_selects += 1
            return _Result([_Row(id=i, message=m) for i, m in FORTUNES])
        raise AssertionError(f"unexpected statement: {statement}")


class StubEngine:
    """Hands out stub connections and counts connections and statements."""

    def __init__(self):
        self.connections = 0
        self.open = 0
        self.peak_open = 0
        self.world_selects = 0
        self.fortune_selects = 0
        self.updates = []

    def connect(self):
        return StubConnection(self)

    async def dispose(self):
        pass


@pytest.fixture
def engine(monkeypatch):
    stub = StubEngine()
    monkeypatch.setattr(db, "engine", stub)
    return stub


@pytest.fixture
def client(engine):
    with TestClient(app) as test_client:
        yield test_client


def test_plaintext(client):
    response = client.get("/plaintext")
    assert response.status_code == 200
    assert response.content == b"Hello, World!"
    assert response.headers["content-type"] == "text/plain"


def test_json(client):
    response = client.get("/json")
    assert response.status_code == 200
    assert response.json() == {"message": "Hello, World!"}
    assert response.headers["content-type"] == "application/json"


def test_db(client, engine):
    response = client.get("/db")
    assert response.status_code == 200
    body = response.json()
    assert set(body) == {"id", "randomNumber"}
    assert 1 <= body["id"] <= 10000
    assert engine.world_selects == 1
    assert engine.connections == 1


@pytest.mark.parametrize(
    ("query", "rows"),
    [("", 1), ("?queries=0", 1), ("?queries=foo", 1), ("?queries=501", 500),
     ("?queries=-3", 1), ("?queries=20", 20), ("?queries=", 1)],
)
def test_queries_clamp(client, engine, query, rows):
    response = client.get(f"/queries{query}")
    assert response.status_code == 200
    body = response.json()
    assert len(body) == rows
    assert all(set(row) == {"id", "randomNumber"} for row in body)
    assert engine.world_selects == rows  # one SELECT per row
    assert engine.connections == rows  # each on its own pooled connection


def test_queries_run_concurrently(client, engine):
    assert client.get("/queries?queries=20").status_code == 200
    assert engine.peak_open == 20


@pytest.mark.parametrize(("query", "rows"), [("?queries=0", 1), ("?queries=foo", 1), ("?queries=501", 500)])
def test_updates_clamp_and_one_update_per_row(client, engine, query, rows):
    response = client.get(f"/updates{query}")
    assert response.status_code == 200
    body = response.json()
    assert len(body) == rows
    assert all(1 <= row["randomNumber"] <= 10000 for row in body)
    assert engine.world_selects == rows
    # One UPDATE per row, carrying exactly the values returned, with no
    # batching and no skipping of unchanged values.
    assert engine.updates == [(row["id"], row["randomNumber"]) for row in body]
    assert engine.connections == 2 * rows


def test_updates_run_concurrently(client, engine):
    assert client.get("/updates?queries=20").status_code == 200
    assert engine.peak_open == 20
    assert len(engine.updates) == 20


def test_fortunes_one_statement(client, engine):
    assert client.get("/fortunes").status_code == 200
    assert engine.fortune_selects == 1
    assert engine.connections == 1


def test_fortunes(client):
    response = client.get("/fortunes")
    assert response.status_code == 200
    assert response.headers["content-type"] == "text/html; charset=utf-8"
    html = response.text

    cells = re.findall(r"<tr><td>(\d+)</td><td>(.*?)</td></tr>", html)
    assert len(cells) == len(FORTUNES) + 1
    assert ("0", "Additional fortune added at request time.") in cells

    # Escaped, never raw.
    assert "<script>" not in html
    assert "&lt;script&gt;alert(&#34;This should not be displayed" in html
    assert "a pizza &amp; a deadline." in html

    # Sorted by message in byte order (compare the unescaped messages).
    by_id = dict(FORTUNES) | {0: "Additional fortune added at request time."}
    messages = [by_id[int(i)] for i, _ in cells]
    assert messages == sorted(messages, key=lambda m: m.encode("utf-8"))
    assert cells[0][0] == "11"  # '<' sorts before letters
    assert cells[-1][0] == "1"  # lowercase "fortune: ..." sorts after uppercase


def test_fortunes_markup_mirrors_slim(client):
    html = client.get("/fortunes").text
    assert html.startswith(
        "<!DOCTYPE html>\n<html>\n<head><title>Fortunes</title></head>\n"
        "<body>\n<table>\n<tr><th>id</th><th>message</th></tr>\n<tr><td>"
    )
    assert html.endswith("</td></tr>\n</table>\n</body>\n</html>\n")
    assert "\n\n" not in html


def test_clamp_queries_edge_cases():
    assert clamp_queries(None) == 1
    assert clamp_queries("1e2") == 100
    assert clamp_queries("7.9") == 7
    assert clamp_queries("nan") == 1
    assert clamp_queries("inf") == 1
    assert clamp_queries("100000") == 500


def test_pool_sizing():
    assert sizing_from_env({"APP_CORES": "2"}).pool_size_per_process == 16
    sizing = sizing_from_env({"APP_CORES": "3", "DB_POOL_SIZE": "64"})
    assert sizing.pool_size_per_process == 21
    assert sizing.pool_size_per_process * sizing.app_cores <= 64
    with pytest.raises(ValueError):
        sizing_from_env({"APP_CORES": "4", "DB_POOL_SIZE": "3"})
