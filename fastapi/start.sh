#!/bin/sh
set -eu

# One worker process per core. Export the resolved count so every worker
# divides DB_POOL_SIZE by the same number uvicorn starts.
APP_CORES="${APP_CORES:-$(nproc)}"
export APP_CORES

exec uvicorn app.main:app \
    --host 0.0.0.0 \
    --port 8080 \
    --workers "$APP_CORES" \
    --loop uvloop \
    --http httptools \
    --no-access-log \
    --log-level warning
