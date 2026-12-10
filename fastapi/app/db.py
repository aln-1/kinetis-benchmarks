"""SQLAlchemy 2.x async ORM models and the per-process engine."""

from __future__ import annotations

from collections.abc import AsyncIterator

from sqlalchemy import Text
from sqlalchemy.engine import URL
from sqlalchemy.ext.asyncio import AsyncSession, async_sessionmaker, create_async_engine
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column

from .settings import database_from_env, sizing_from_env


class Base(DeclarativeBase):
    pass


class World(Base):
    __tablename__ = "world"

    id: Mapped[int] = mapped_column(primary_key=True)
    random_number: Mapped[int] = mapped_column("randomNumber")


class Fortune(Base):
    __tablename__ = "fortune"

    id: Mapped[int] = mapped_column(primary_key=True)
    message: Mapped[str] = mapped_column(Text)


_db = database_from_env()
_sizing = sizing_from_env()

# Each worker process imports this module and builds its own engine.
# pool_size = DB_POOL_SIZE // APP_CORES with no overflow keeps the total
# across all workers at or below DB_POOL_SIZE.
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
)

SessionFactory = async_sessionmaker(engine, expire_on_commit=False, autoflush=False)


async def get_session() -> AsyncIterator[AsyncSession]:
    async with SessionFactory() as session:
        yield session
