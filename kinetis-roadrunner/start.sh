#!/bin/sh
set -eu

# Harness sizing contract (README, "Sizing contract"): the harness sets
# APP_CORES and DB_POOL_SIZE; every PHP worker-mode target derives its
# worker count from them with the same rule, workers = ceil(2.5 *
# APP_CORES). A RoadRunner worker is a PHP process that handles one
# request at a time. Kinetis keeps one async MySQL pool per worker, so
# each pool gets floor(DB_POOL_SIZE / workers) connections (at least 1),
# all opened at boot, keeping the total within DB_POOL_SIZE — the same
# rule as kinetis-frankenphp.
: "${APP_CORES:?APP_CORES must be set (the harness sizing contract)}"
: "${DB_POOL_SIZE:?DB_POOL_SIZE must be set (the harness sizing contract)}"
WORKERS=$(( (5 * APP_CORES + 1) / 2 ))
PER_WORKER=$(( DB_POOL_SIZE / WORKERS ))
[ "$PER_WORKER" -ge 1 ] || PER_WORKER=1
export DB_MAX_CONNECTIONS="$PER_WORKER" DB_WARM_CONNECTIONS="$PER_WORKER"
echo "kinetis-roadrunner: APP_CORES=${APP_CORES} DB_POOL_SIZE=${DB_POOL_SIZE} -> ${WORKERS} workers x ${PER_WORKER} DB connections"

# http.pool.num_workers overrides .rr.yaml's value. max_jobs stays at
# RoadRunner's default of 0: no request-count recycling.
exec rr serve -c /app/.rr.yaml -o "http.pool.num_workers=${WORKERS}"
