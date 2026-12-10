#!/bin/sh
set -e

if ! command -v wrk >/dev/null 2>&1; then
    sudo apt-get update -y
    sudo apt-get install -y wrk
fi

# jq for scripts/validate-target.sh, which run-aws-sweep.sh runs here
# against each target before measuring it.
if ! command -v jq >/dev/null 2>&1; then
    sudo apt-get update -y
    sudo apt-get install -y jq
fi

# wrkx (https://github.com/devhands-io/wrkx), the constant-rate,
# coordinated-omission-corrected wrk2 derivative the ramp phase uses,
# built natively at a pinned commit — keep WRKX_REF in sync with
# docker/wrk/Dockerfile (the pin's rationale is noted there and in
# README.md). Its version banner still reads "wrk 4.0.0", so
# the installed commit is recorded in WRKX_MARKER, and a rebuild only
# happens when that doesn't match.
WRKX_REF=bec57539360771bedc2fc63a48e3746f1b7a9975
WRKX_MARKER=/usr/local/share/wrkx/REF

if [ -x /usr/local/bin/wrkx ] && [ "$(cat "$WRKX_MARKER" 2>/dev/null)" = "$WRKX_REF" ]; then
    echo "wrkx ${WRKX_REF} already installed."
else
    if [ "$(uname -m)" != x86_64 ]; then
        # The pinned sources only build as-is on x86_64; docker/wrk/Dockerfile
        # carries the arm64 fixes if the client ever moves to Graviton.
        echo "wrkx build: unsupported client architecture $(uname -m) (expected x86_64)" >&2
        exit 1
    fi
    sudo apt-get update -y
    sudo DEBIAN_FRONTEND=noninteractive apt-get install -y build-essential git libssl-dev zlib1g-dev
    build_dir=$(mktemp -d)
    git clone https://github.com/devhands-io/wrkx.git "${build_dir}/wrkx"
    git -C "${build_dir}/wrkx" checkout --detach "$WRKX_REF"
    make -C "${build_dir}/wrkx" -j"$(nproc)"
    sudo install -m 0755 "${build_dir}/wrkx/wrk" /usr/local/bin/wrkx
    sudo mkdir -p "$(dirname "$WRKX_MARKER")"
    echo "$WRKX_REF" | sudo tee "$WRKX_MARKER" >/dev/null
    rm -rf "$build_dir"
fi

wrk --version 2>&1 | head -1 || true
echo "wrkx $(cat "$WRKX_MARKER") at /usr/local/bin/wrkx"
echo "Client setup complete."
