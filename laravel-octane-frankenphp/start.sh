#!/bin/bash
set -euo pipefail

# Harness sizing contract (README, "Sizing contract"): the harness sets
# APP_CORES and DB_POOL_SIZE; every PHP worker-mode target derives its
# worker count from them with the same rule, workers = ceil(2.5 *
# APP_CORES). Laravel holds one MySQL connection per worker, so the
# target's total is its worker count.
: "${APP_CORES:?APP_CORES must be set (the harness sizing contract)}"
: "${DB_POOL_SIZE:?DB_POOL_SIZE must be set (the harness sizing contract)}"
WORKERS=$(( (5 * APP_CORES + 1) / 2 ))
if [ "$WORKERS" -gt "$DB_POOL_SIZE" ]; then
    echo "laravel-octane-frankenphp: ${WORKERS} workers (one DB connection each) exceed DB_POOL_SIZE=${DB_POOL_SIZE}" >&2
    exit 1
fi
echo "laravel-octane-frankenphp: APP_CORES=${APP_CORES} DB_POOL_SIZE=${DB_POOL_SIZE} -> ${WORKERS} workers, ${WORKERS} DB connections"

export APP_KEY="${APP_KEY:-base64:$(head -c 32 /dev/urandom | base64)}"

php artisan config:cache
php artisan route:cache
php artisan view:cache

# No request-count recycling. Octane has no "unlimited" value: octane:start
# turns 0 into its 500 default (`?: config('octane.max_requests', 500)`),
# and the FrankenPHP worker loops while requests handled < MAX_REQUESTS,
# so PHP_INT_MAX is the "never".
exec php artisan octane:start --server=frankenphp --host=0.0.0.0 --port=8080 \
    --workers="$WORKERS" --max-requests=9223372036854775807
