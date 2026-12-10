"""Process sizing and database settings, read from the environment.

Kept free of third-party imports so the sizing rules can be checked
without the application's dependencies installed.
"""

from __future__ import annotations

import math
import os
from dataclasses import dataclass
from typing import Mapping

MIN_QUERIES = 1
MAX_QUERIES = 500


def clamp_queries(raw: str | None) -> int:
    """Mirror slim's clampedQueryCount(): missing or non-numeric -> 1,
    otherwise truncate to an integer and clamp to 1..500."""
    if raw is None:
        return MIN_QUERIES
    try:
        count = int(raw)
    except ValueError:
        try:
            number = float(raw)
        except ValueError:
            return MIN_QUERIES
        if not math.isfinite(number):
            return MIN_QUERIES
        count = int(number)
    return min(max(count, MIN_QUERIES), MAX_QUERIES)


def _cpu_count() -> int:
    # Honours the process's CPU affinity (cpuset), like nproc in start.sh.
    return os.process_cpu_count() or os.cpu_count() or 1


@dataclass(frozen=True)
class Sizing:
    app_cores: int
    db_pool_size: int

    @property
    def pool_size_per_process(self) -> int:
        return self.db_pool_size // self.app_cores


def sizing_from_env(env: Mapping[str, str] = os.environ) -> Sizing:
    app_cores = int(env.get("APP_CORES") or _cpu_count())
    if app_cores < 1:
        raise ValueError(f"APP_CORES must be >= 1, got {app_cores}")
    db_pool_size = int(env.get("DB_POOL_SIZE") or app_cores * 16)
    # SQLAlchemy treats pool_size=0 as "no limit", which would break the
    # cap on total connections, so refuse a budget smaller than the
    # process count instead of rounding it up.
    if db_pool_size < app_cores:
        raise ValueError(
            f"DB_POOL_SIZE ({db_pool_size}) must be >= APP_CORES ({app_cores})"
        )
    return Sizing(app_cores=app_cores, db_pool_size=db_pool_size)


@dataclass(frozen=True)
class Database:
    host: str
    port: int
    name: str
    user: str
    password: str


def database_from_env(env: Mapping[str, str] = os.environ) -> Database:
    return Database(
        host=env.get("DB_HOST") or "127.0.0.1",
        port=int(env.get("DB_PORT") or 3306),
        name=env.get("DB_NAME") or "tfbench",
        user=env.get("DB_USER") or "tfbench",
        password=env.get("DB_PASSWORD") or "tfbench",
    )
