#!/bin/sh
set -eu

# Harness sizing contract (README, "Sizing contract"): the harness sets
# APP_CORES and DB_POOL_SIZE. kinetis/amphp-adapter's supervisor forks one
# process per core (APP_CORES), and each process serves many requests at
# once on its own Revolt event loop, with its own async MySQL pool. Each
# pool gets floor(DB_POOL_SIZE / APP_CORES) connections (at least 1), all
# opened at boot, keeping the total within DB_POOL_SIZE.
: "${APP_CORES:?APP_CORES must be set (the harness sizing contract)}"
: "${DB_POOL_SIZE:?DB_POOL_SIZE must be set (the harness sizing contract)}"
PER_PROCESS=$(( DB_POOL_SIZE / APP_CORES ))
[ "$PER_PROCESS" -ge 1 ] || PER_PROCESS=1
export DB_MAX_CONNECTIONS="$PER_PROCESS" DB_WARM_CONNECTIONS="$PER_PROCESS"
export APP_HOST=0.0.0.0 APP_PORT=8080
echo "kinetis-amphp: APP_CORES=${APP_CORES} DB_POOL_SIZE=${DB_POOL_SIZE} -> ${APP_CORES} processes x ${PER_PROCESS} DB connections"

exec php vendor/bin/kinetis-amphp
