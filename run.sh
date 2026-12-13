#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
source ./scripts/bench-lib.sh

# The default comparison set, in this order. A target joins it with one
# "name:port" entry here once its compose service exists (environment
# <<: [*db_env, *app_sizing], cpus: "2", memory: 2g); the harness passes
# it the sizing variables and validates it before measuring without any
# other change.
DEFAULT_TARGETS=(
    "kinetis-amphp:8100"
    "laravel-octane-frankenphp:8089"
    "symfony-frankenphp:8094"
    "hyperf-swoole:8101"
    "spiral-roadrunner:8093"
)

# Every other service in docker-compose.yml (kinetis-frankenphp:8081
# gin:8095 axum:8097 fastapi:8099 nestjs:8102 laravel:8082 symfony:8083
# codeigniter:8084 yii2:8085 cakephp:8086 slim:8087 kinetis-fpm:8088
# slim-frankenphp:8090 kinetis-roadrunner:8092 laravel-go:8096
# laravel-rust:8098)
# still runs when named explicitly, e.g.
#   TARGETS="kinetis-frankenphp:8081 slim-frankenphp:8090" ./run.sh
# Only the named targets are started, so the rest never compete for the
# same CPU package as whatever is under test.
read -r -a TARGETS <<< "${TARGETS:-${DEFAULT_TARGETS[*]}}"

# The sizing contract (scripts/bench-lib.sh): every compose app service is
# limited to cpus: "2", so APP_CORES is 2 here. Exported, so `docker
# compose up` hands both variables to every target (x-app-sizing).
LOCAL_APP_CORES=2
bench_sizing "$LOCAL_APP_CORES"

CONCURRENCY_LEVELS=(${CONCURRENCY_LEVELS:-16 32 64 128 256})
QUERY_COUNTS=(${QUERY_COUNTS:-1 5 10 15 20})
QUERY_COUNT_CONCURRENCY=256
DURATION=${DURATION:-30}
WARMUP_DURATION=${WARMUP_DURATION:-10}
bench_ramp_defaults
CLIENT_THREADS=2
TIMESTAMP=$(date -u +%Y%m%dT%H%M%SZ)
RESULTS_DIR="results/${TIMESTAMP}"
RAW_DIR="${RESULTS_DIR}/raw"
CSV="${RESULTS_DIR}/results.csv"
RAMP_CSV="${RESULTS_DIR}/ramp.csv"
RAMP_SUMMARY="${RESULTS_DIR}/ramp-summary.csv"
MD="${RESULTS_DIR}/results.md"

mkdir -p "$RAW_DIR"

banner() {
    cat <<'BANNER'
================================================================================
METHODOLOGY NOTE — read before trusting these numbers

This suite approximates TechEmpower's own methodology, which runs the
application, the database, and the wrk load-generator client on three
SEPARATE physical machines connected by a dedicated switch, specifically
so the load generator's own CPU/network usage never contends with the
app or database under test.

Here, all services run as containers on ONE Docker host, sharing the
same physical CPU package, kernel scheduler, loopback network stack, and
disk I/O. There is no real hardware isolation between "roles."

Consequently: these numbers are only meaningful as RELATIVE, same-machine
comparisons between the targets of this run, run back to back under
identical conditions. They are NOT comparable to TechEmpower's own
published results, which run on dedicated hardware.

Concurrency levels swept: 16/32/64/128/256 (TechEmpower's own historical
set additionally includes 512; omitted here — at that level on shared
single-host hardware, the number increasingly reflects contention with
the wrk client's own CPU usage, not the framework under test). Override
via CONCURRENCY_LEVELS="16 32 64 128 256 512" if running this on
genuinely separate hardware.

Query-count sweep (queries=1,5,10,15,20) held at a FIXED concurrency of
256, per TechEmpower's own methodology split — a different sweep axis
than the other four test types, not a reduced version of the same one.

Two load generators, two jobs:

- results.csv is the closed-loop wrk sweep. Its requests_per_sec is the
  throughput number. Its latency columns (latency_*_ms, p50/p75/p90/
  p99_ms) are UNCORRECTED: a closed-loop client stops sending while it
  waits, so a stalled server is sampled less (coordinated omission) and
  p90/p99 understate tail latency, increasingly so at high concurrency.
- ramp.csv is the fixed-rate wrkx phase: constant-rate stages at a
  percentage of each point's closed-loop peak, with latencies measured
  from each request's scheduled send time (coordinated-omission
  corrected). Use ramp.csv / ramp-summary.csv for tail latency.
  Max sustainable RPS = the target rate of the last stage before the
  first stage whose achieved RPS is more than 5% below its target
  ("not capped" if no stage fails). The cap can be the load generator's
  as well as the server's — on one shared host, more likely so.

cpu_*/mem_* columns: docker stats of the target container, sampled ~1s
during the measured window only (never warm-up); 100% CPU = one core,
memory in MiB, rps_per_core = rps / (cpu_avg_pct / 100). MySQL's
samples are kept separately in raw/*_stats.csv, labelled "mysql".

Every target passes scripts/validate-target.sh (the endpoint contract,
response bodies included) before it is measured; one that fails, or
never answers, is skipped and listed as SKIPPED at the end of this file.
================================================================================
BANNER
}

TARGET_NAMES=()
for target in "${TARGETS[@]}"; do
    TARGET_NAMES+=("${target%%:*}")
done

{ banner; run_parameters; run_versions "${TARGET_NAMES[@]}"; } | tee "${RESULTS_DIR}/README.txt"

echo "$RESULTS_CSV_HEADER" > "$CSV"
[ "$RAMP" = 0 ] || echo "$RAMP_CSV_HEADER" > "$RAMP_CSV"

wait_for_target() {
    local port=$1
    for _ in $(seq 1 60); do
        if curl -sf --connect-timeout 2 --max-time 5 -o /dev/null "http://localhost:${port}/plaintext"; then
            return 0
        fi
        sleep 2
    done
    echo "Target on port ${port} never became reachable." >&2
    return 1
}

ACCEPT_HEADER='Accept: application/json,text/html;q=0.9,application/xhtml+xml;q=0.9,application/xml;q=0.8,*/*;q=0.7'

# Runs wrk or wrkx (both in the wrk image) against a target. The sh
# entrypoint echoes KB_START/KB_END epoch markers around the tool itself,
# so the resource-sampling window excludes docker compose's own container
# start/stop time.
client() {
    local tool=$1 name=$2
    shift 2
    docker compose --profile benchmark run --rm -T --entrypoint sh wrk -c \
        'echo "KB_START $(date +%s)"; "$0" "$@"; rc=$?; echo "KB_END $(date +%s)"; exit $rc' \
        "$tool" -H "Host: ${name}" -H "$ACCEPT_HEADER" --timeout 8 "$@"
}

warmup() {
    local name=$1 tool=$2 duration=$3 concurrency=$4 threads=$5 path=$6 rate=${7:-}
    client "$tool" "$name" -d "$duration" -c "$concurrency" -t "$threads" ${rate:+-R "$rate"} \
        "http://${name}:8080${path}" >/dev/null 2>&1 || true
}

# Set per target in the main loop: the containers docker stats samples.
TARGET_CID=""
MYSQL_CID=""
SAMPLER_PID=""

# SIGTERM makes the sampler finish its in-flight samples and exit (~3s at
# most); also run on any exit, so a failed wrk run can't leave one behind.
stop_sampler() {
    if [ -n "$SAMPLER_PID" ]; then
        kill "$SAMPLER_PID" 2>/dev/null || true
        wait "$SAMPLER_PID" 2>/dev/null || true
        SAMPLER_PID=""
    fi
}
trap stop_sampler EXIT

measure() {
    local name=$1 tool=$2 raw=$3 samples=$4 duration=$5 concurrency=$6 threads=$7 path=$8 rate=${9:-}
    local window

    : > "${samples}.all"
    ./scripts/docker-stats-sampler.sh "${samples}.all" $((duration + 60)) \
        "${name}=${TARGET_CID}" "mysql=${MYSQL_CID}" &
    SAMPLER_PID=$!

    client "$tool" "$name" --latency -d "$duration" -c "$concurrency" -t "$threads" ${rate:+-R "$rate"} \
        "http://${name}:8080${path}" > "$raw"

    stop_sampler
    window=$(measured_window "$raw")
    filter_samples "${window% *}" "${window#* }" < "${samples}.all" > "$samples"
    warn_sparse_samples "$samples" "${window% *}" "${window#* }" "$raw" "$name" mysql
    rm -f "${samples}.all"
}

# The load-generator image. `up --build` below skips the profile-gated
# wrk service, and `compose run` only builds it when no image exists at
# all, so an image built before wrkx was added would otherwise be reused
# and the first ramp stage would fail only after a whole sweep.
# The correctness validator runs on this host before each target.
for tool in curl jq; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "${tool} is required (scripts/validate-target.sh checks every target before it is measured)." >&2
        exit 1
    fi
done

echo "Building the load-generator image..."
docker compose --profile benchmark build wrk

# `wrkx -v` exits non-zero even when it works (it prints the version and
# usage), so check its output for the fixed-rate option instead.
if [ "$RAMP" != 0 ] && ! docker compose --profile benchmark run --rm --entrypoint sh wrk -c \
        'wrkx -v 2>&1 | grep -q -- "--rate"'; then
    echo "The wrk image has no working wrkx (fixed-rate wrk2 build), which the ramp phase needs." >&2
    echo "Rebuild it with: docker compose --profile benchmark build --no-cache wrk  (or set RAMP=0)." >&2
    exit 1
fi

echo "Bringing up the stack..."
docker compose up --build -d mysql migrate "${TARGET_NAMES[@]}"

MYSQL_CID=$(docker compose ps -q mysql)

for target in "${TARGETS[@]}"; do
    name=${target%%:*}
    port=${target##*:}
    echo "Waiting for ${name} (port ${port})..."
    if ! wait_for_target "$port"; then
        skip_target "$name" "never answered GET /plaintext on port ${port}"
        continue
    fi

    # Correctness first: a target whose responses break the endpoint
    # contract is skipped (with its validator report kept), and the
    # sweep goes on to the next one.
    echo "Validating ${name}..."
    status=0
    ./scripts/validate-target.sh "http://localhost:${port}" > "${RESULTS_DIR}/validation.out" 2>&1 || status=$?
    validate_target_output "$name" "${RESULTS_DIR}/validation.out" "$status" || continue
    rm -f "${RESULTS_DIR}/validation.out"

    TARGET_CID=$(docker compose ps -q "$name")

    for test in json db fortunes plaintext; do
        for level in "${CONCURRENCY_LEVELS[@]}"; do
            echo "[${name}] /${test} @ concurrency ${level}"
            run_point "$name" "$test" "concurrency" "$level" "$level" "/${test}"
        done
    done

    for test in queries updates; do
        for qcount in "${QUERY_COUNTS[@]}"; do
            echo "[${name}] /${test}?queries=${qcount} @ concurrency ${QUERY_COUNT_CONCURRENCY}"
            run_point "$name" "$test" "queries" "$qcount" "$QUERY_COUNT_CONCURRENCY" "/${test}?queries=${qcount}"
        done
    done

    run_ramp_phase "$name"
done

docker compose down

write_reports "TechEmpower-methodology benchmark results — ${TIMESTAMP}"

echo "Done. Results: ${CSV} / ${MD}"
