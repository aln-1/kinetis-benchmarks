#!/bin/sh
set -eu

# Harness sizing contract (README, "Sizing contract"): the harness sets
# APP_CORES and DB_POOL_SIZE. A RoadRunner worker is a PHP process that
# handles one request at a time, like a FrankenPHP worker thread, so
# spiral-roadrunner follows the PHP worker-mode rule: workers = ceil(2.5 *
# APP_CORES). Each worker holds one Cycle DBAL connection, so the target's
# total MySQL connections equal its worker count, which must fit in
# DB_POOL_SIZE. Outside the harness, APP_CORES defaults to the CPUs
# visible here and DB_POOL_SIZE to APP_CORES x 16, the harness's own rule.
APP_CORES=${APP_CORES:-$(nproc)}
DB_POOL_SIZE=${DB_POOL_SIZE:-$(( APP_CORES * 16 ))}
case "$APP_CORES" in
    ''|*[!0-9]*|0) echo "spiral-roadrunner: invalid APP_CORES '${APP_CORES}'" >&2; exit 1 ;;
esac
case "$DB_POOL_SIZE" in
    ''|*[!0-9]*) echo "spiral-roadrunner: invalid DB_POOL_SIZE '${DB_POOL_SIZE}'" >&2; exit 1 ;;
esac
WORKERS=$(( (5 * APP_CORES + 1) / 2 ))
if [ "$WORKERS" -gt "$DB_POOL_SIZE" ]; then
    echo "spiral-roadrunner: ${WORKERS} workers (one DB connection each) exceed DB_POOL_SIZE=${DB_POOL_SIZE}" >&2
    exit 1
fi
echo "spiral-roadrunner: APP_CORES=${APP_CORES} DB_POOL_SIZE=${DB_POOL_SIZE} -> ${WORKERS} workers, ${WORKERS} DB connections"

# http.pool.num_workers overrides .rr.yaml's value. max_jobs stays at
# RoadRunner's default of 0: no request-count recycling.
exec rr serve -c /app/.rr.yaml -o "http.pool.num_workers=${WORKERS}"
