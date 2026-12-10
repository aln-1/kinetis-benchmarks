# wrk (closed-loop, from Ubuntu's package) for the concurrency/query-count
# sweeps, plus wrkx (https://github.com/devhands-io/wrkx — a maintained
# wrk2 derivative: constant-rate -R load, coordinated-omission-corrected
# HdrHistogram latencies) for the fixed-rate ramp phase. wrkx is built
# from source at a pinned commit; keep WRKX_REF in sync with
# infra/scripts/setup-client.sh. The pin is wrkx's main HEAD as of
# 2026-10-27 and the WRKX_REF Yii3-Benchmarks/app-api pins in
# benchmark/Dockerfile.wrkx; see README.md for why not the v0.1.5 tag.
FROM ubuntu:24.04 AS wrkx-build

ARG WRKX_REF=bec57539360771bedc2fc63a48e3746f1b7a9975
# wrkx bundles LuaJIT 2.0.3, which has no arm64 backend. On anything but
# x86_64 (e.g. Docker on Apple Silicon) swap in a pinned LuaJIT 2.1 —
# what upstream wrk itself bundles — and apply three portability fixes:
# drop an unused <x86intrin.h> include (only the portable
# __builtin_clzll is used), spell LuaJIT 2.1's luaL_Reg, and hold
# getopt_long()'s result in an int — as a char, unsigned on arm64, its
# -1 end marker never matches and every invocation fails with usage.
# x86_64 builds (the AWS client) compile wrkx's sources exactly as pinned.
ARG LUAJIT_REF=a4c064539ea931274d407e1249b4bb575424a0f4

RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        build-essential ca-certificates git libssl-dev zlib1g-dev \
    && git clone https://github.com/devhands-io/wrkx.git /src/wrkx \
    && git -C /src/wrkx checkout --detach "${WRKX_REF}" \
    && if [ "$(uname -m)" != x86_64 ]; then \
        rm -rf /src/wrkx/deps/luajit \
        && git clone https://github.com/LuaJIT/LuaJIT.git /src/wrkx/deps/luajit \
        && git -C /src/wrkx/deps/luajit checkout --detach "${LUAJIT_REF}" \
        && sed -i '/#include <x86intrin.h>/d' /src/wrkx/src/hdr_histogram.c \
        && sed -i 's/struct luaL_reg /struct luaL_Reg /' /src/wrkx/src/script.c \
        && sed -i 's/^    char c, \*\*header = headers;$/    int c; char **header = headers;/' /src/wrkx/src/wrk.c \
        && grep -q '^    int c; char \*\*header = headers;$' /src/wrkx/src/wrk.c; \
    fi \
    && make -C /src/wrkx -j"$(nproc)"

FROM ubuntu:24.04

RUN apt-get update \
    && apt-get install -y --no-install-recommends wrk curl ca-certificates libssl3 \
    && rm -rf /var/lib/apt/lists/*

COPY --from=wrkx-build /src/wrkx/wrk /usr/local/bin/wrkx

# Closed-loop wrk stays the default; run wrkx with --entrypoint wrkx.
ENTRYPOINT ["wrk"]
