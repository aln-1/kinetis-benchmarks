#!/bin/sh
set -eu

# Harness sizing contract (README, "Sizing contract"): the harness sets
# APP_CORES and DB_POOL_SIZE; every PHP worker-mode target derives its
# worker count from them with the same rule, workers = ceil(2.5 *
# APP_CORES). Symfony's DBAL connection is one per worker thread, so the
# target's total MySQL connections equal its worker count.
: "${APP_CORES:?APP_CORES must be set (the harness sizing contract)}"
: "${DB_POOL_SIZE:?DB_POOL_SIZE must be set (the harness sizing contract)}"
WORKERS=$(( (5 * APP_CORES + 1) / 2 ))
if [ "$WORKERS" -gt "$DB_POOL_SIZE" ]; then
    echo "symfony-frankenphp: ${WORKERS} workers (one DB connection each) exceed DB_POOL_SIZE=${DB_POOL_SIZE}" >&2
    exit 1
fi
echo "symfony-frankenphp: APP_CORES=${APP_CORES} DB_POOL_SIZE=${DB_POOL_SIZE} -> ${WORKERS} workers, ${WORKERS} DB connections"

exec frankenphp php-server --listen :8080 --root /app/public --worker "/app/public/index.php,${WORKERS}"
