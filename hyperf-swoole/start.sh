#!/bin/sh
set -eu

# Harness sizing contract (README, "Sizing contract"): the harness sets
# APP_CORES and DB_POOL_SIZE. Hyperf follows the async-runtime rule the
# Python target uses rather than the 2.5x rule of the blocking PHP worker
# targets: one Swoole worker process per core (Hyperf's own default,
# swoole_cpu_num()), each an event loop serving every in-flight request as
# a coroutine, so more workers than cores would only add context switches.
# Each worker holds its own hyperf/db-connection pool of
# floor(DB_POOL_SIZE / workers) connections, keeping the total within
# DB_POOL_SIZE.
: "${APP_CORES:?APP_CORES must be set (the harness sizing contract)}"
: "${DB_POOL_SIZE:?DB_POOL_SIZE must be set (the harness sizing contract)}"
case "$APP_CORES" in
    ''|*[!0-9]*|0) echo "hyperf-swoole: invalid APP_CORES '${APP_CORES}'" >&2; exit 1 ;;
esac
case "$DB_POOL_SIZE" in
    ''|*[!0-9]*) echo "hyperf-swoole: invalid DB_POOL_SIZE '${DB_POOL_SIZE}'" >&2; exit 1 ;;
esac
HYPERF_WORKERS=$APP_CORES
DB_MAX_CONNECTIONS=$((DB_POOL_SIZE / HYPERF_WORKERS))
if [ "$DB_MAX_CONNECTIONS" -lt 1 ]; then
    echo "hyperf-swoole: DB_POOL_SIZE=${DB_POOL_SIZE} is below one connection per worker (${HYPERF_WORKERS} workers)" >&2
    exit 1
fi
export HYPERF_WORKERS DB_MAX_CONNECTIONS
echo "hyperf-swoole: APP_CORES=${APP_CORES} DB_POOL_SIZE=${DB_POOL_SIZE} -> ${HYPERF_WORKERS} workers, ${DB_MAX_CONNECTIONS} DB connections each"

exec php /app/bin/hyperf.php start
