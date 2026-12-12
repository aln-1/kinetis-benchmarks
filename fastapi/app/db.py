"""SQLAlchemy 2.x Core tables and the per-process async engine.

Core only: Table objects and select()/update() statements run on a pooled
connection, with rows mapped to plain dicts. No ORM session, identity map
or unit of work, the same weight as the Kinetis query builder.
"""

from __future__ import annotations

from sqlalchemy import Column, Integer, MetaData, Table, Text
from sqlalchemy.engine import URL
from sqlalchemy.ext.asyncio import create_async_engine

from .settings import database_from_env, sizing_from_env

metadata = MetaData()

world = Table(
    "world",
    metadata,
    Column("id", Integer, primary_key=True),
    Column("randomNumber", Integer, nullable=False),
)

fortune = Table(
    "fortune",
    metadata,
    Column("id", Integer, primary_key=True),
    Column("message", Text, nullable=False),
)

_db = database_from_env()
_sizing = sizing_from_env()

# Each worker process imports this module and builds its own engine.
# pool_size = DB_POOL_SIZE // APP_CORES with no overflow keeps the total
# across all workers at or below DB_POOL_SIZE. When one request gathers
# more tasks than pool_size, the extra tasks wait in the pool's asyncio
# queue for a returned connection (up to the default pool_timeout of 30 s)
# rather than failing.
#
# AUTOCOMMIT matches the PHP targets (PDO's default): every SELECT and
# UPDATE commits on its own, so /updates never holds row locks across a
# request and concurrent requests cannot deadlock on random ids. With no
# transaction ever open there is nothing for the pool to roll back when
# a connection is returned, so the reset round trip is skipped.
engine = create_async_engine(
    URL.create(
        "mysql+asyncmy",
        username=_db.user,
        password=_db.password,
        host=_db.host,
        port=_db.port,
        database=_db.name,
        query={"charset": "utf8mb4"},
    ),
    pool_size=_sizing.pool_size_per_process,
    max_overflow=0,
    isolation_level="AUTOCOMMIT",
    pool_reset_on_return=None,
    # MySQL 8.4's caching_sha2_password needs an RSA public-key exchange on
    # a user's first login after the server starts; asyncmy refuses it by
    # default (error 2061), so a cold server would reject every connection.
    connect_args={"allow_public_key_retrieval": True},
)
