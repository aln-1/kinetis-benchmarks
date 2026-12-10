#!/bin/sh
set -eu

# Production needs an APP_KEY. Rather than bake one into the image, generate one per container
# with the application's own `key:generate --show` when none is provided.
if [ -z "${APP_KEY:-}" ]; then
    APP_KEY="$(/app/app key:generate --show)"
    export APP_KEY
fi

exec /app/app "$@"
