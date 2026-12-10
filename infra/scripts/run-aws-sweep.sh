#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
source ./lib.sh
cd ../..

APP_INSTANCE=$(stack_output AppInstanceId)
APP_IP=$(stack_output AppPrivateIp)
DB_IP=$(stack_output DbPrivateIp)
CLIENT_INSTANCE=$(stack_output ClientInstanceId)

echo "App:    ${APP_INSTANCE} (${APP_IP})"
echo "DB:     $(stack_output DbInstanceId) (${DB_IP})"
echo "Client: ${CLIENT_INSTANCE}"

# The sizing contract (scripts/bench-lib.sh): the target gets the whole
# app instance (no docker run CPU/memory limit), so APP_CORES is its nproc.
bench_sizing "$(ssm_run "$APP_INSTANCE" "nproc" 20 | tr -d '[:space:]')"
echo "App vCPUs: ${APP_CORES} (APP_CORES=${APP_CORES}, DB_POOL_SIZE=${DB_POOL_SIZE})"

# The default comparison set, in order (see DEFAULT_TARGETS in run.sh).
# Any other kb-<name> image setup-app.sh builds runs when named in TARGETS.
TARGETS=(${TARGETS:-kinetis-amphp laravel-octane-frankenphp symfony-frankenphp hyperf-swoole spiral-roadrunner})
CONCURRENCY_LEVELS=(${CONCURRENCY_LEVELS:-16 32 64 128 256})
QUERY_COUNTS=(1 5 10 15 20)
QUERY_COUNT_CONCURRENCY=256
DURATION=${DURATION:-30}
WARMUP_DURATION=${WARMUP_DURATION:-10}
bench_ramp_defaults
CLIENT_THREADS=4
TIMESTAMP=$(date -u +%Y%m%dT%H%M%SZ)
RESULTS_DIR="results/${TIMESTAMP}-aws"
RAW_DIR="${RESULTS_DIR}/raw"
CSV="${RESULTS_DIR}/results.csv"
RAMP_CSV="${RESULTS_DIR}/ramp.csv"
RAMP_SUMMARY="${RESULTS_DIR}/ramp-summary.csv"
MD="${RESULTS_DIR}/results.md"

mkdir -p "$RAW_DIR"

banner() {
    cat <<'BANNER'
================================================================================
This run used three SEPARATE EC2 instances (app/db/client), not one
shared Docker host — the real machine isolation TechEmpower's own
methodology calls for. Numbers here are not directly comparable to a
same-host local run's numbers (see that run's own results/*/README.txt
for the disclosure it carries) and sit much closer to TechEmpower's own
published methodology, though still not on TechEmpower's own dedicated
bare-metal hardware.

Concurrency levels swept: 16/32/64/128/256 (override via
CONCURRENCY_LEVELS="16 32 64 128 256 512" — genuinely meaningful here,
unlike the local single-host run, since the client has its own real,
separate instance).

Query-count sweep (queries=1,5,10,15,20) held at a fixed concurrency of
256, per TechEmpower's own methodology split.

Two load generators, two jobs, both native on the client instance:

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
  ("not capped" if no stage fails). The cap can in principle be the
  client's as well as the app's.

cpu_*/mem_* columns: docker stats of the kb-active container on the app
instance, sampled ~1s during the measured window only (never warm-up);
100% CPU = one core, memory in MiB, rps_per_core = rps / (cpu_avg_pct /
100). The db instance runs MySQL (the mysql:8.4.13 image, host
networking) and is not sampled.

Every target passes scripts/validate-target.sh (run on the client
instance against the app's private IP) before it is measured; one that
fails, or never starts, is skipped and listed as SKIPPED at the end of
this file.
================================================================================
BANNER
}

{ banner; run_parameters; run_versions "${TARGETS[@]}"; } | tee "${RESULTS_DIR}/README.txt"

echo "$RESULTS_CSV_HEADER" > "$CSV"
[ "$RAMP" = 0 ] || echo "$RAMP_CSV_HEADER" > "$RAMP_CSV"

wait_for_app() {
    for _ in $(seq 1 60); do
        if ssm_run "$CLIENT_INSTANCE" "curl -sf --connect-timeout 2 --max-time 5 -o /dev/null http://${APP_IP}:8080/plaintext" 15 >/dev/null 2>&1; then
            return 0
        fi
        sleep 2
    done
    echo "App on ${APP_IP}:8080 never became reachable from the client." >&2
    return 1
}

# Starts kb-<name> with the DB settings and the two sizing variables, and
# nothing else, then waits for it to answer. Returns non-zero (after
# printing the container's log tail) if it doesn't.
start_framework() {
    local name=$1
    ssm_run "$APP_INSTANCE" "docker stop kb-active >/dev/null 2>&1 || true; docker rm kb-active >/dev/null 2>&1 || true; docker run -d --name kb-active -p 8080:8080 --sysctl net.ipv4.ip_local_port_range='1024 65535' --sysctl net.ipv4.tcp_tw_reuse=1 -e DB_CONNECTION=mysql -e DB_HOST=${DB_IP} -e DB_PORT=3306 -e DB_NAME=tfbench -e DB_USER=tfbench -e DB_PASSWORD=tfbench -e APP_CORES=${APP_CORES} -e DB_POOL_SIZE=${DB_POOL_SIZE} kb-${name}" 30 >/dev/null \
        && wait_for_app && return 0
    ssm_run "$APP_INSTANCE" "docker logs --tail 30 kb-active 2>&1 || true" 30 >&2 || true
    return 1
}

# scripts/validate-target.sh, copied to the client instance once per sweep
# (the client reaches the app's private IP; this machine does not) and run
# there against each target before it is measured.
REMOTE_VALIDATOR=/tmp/kb-validate-target.sh

install_validator() {
    ssm_run "$CLIENT_INSTANCE" "cat > ${REMOTE_VALIDATOR} <<'KB_VALIDATOR_EOF'
$(cat scripts/validate-target.sh)
KB_VALIDATOR_EOF
chmod 0755 ${REMOTE_VALIDATOR}
command -v jq >/dev/null || { echo 'jq is missing on the client instance; re-run setup-client.sh' >&2; exit 1; }" 30 >/dev/null
}

# Runs the validator against the running target; its report goes to
# validation/<name>.txt. ssm_run prints a failed command's stderr (where
# the FAIL lines go) on its own stderr, so both streams are kept.
validate_framework() {
    local name=$1 out="${RESULTS_DIR}/validation.out" status=0
    ssm_run "$CLIENT_INSTANCE" "${REMOTE_VALIDATOR} http://${APP_IP}:8080" 300 > "$out" 2>&1 || status=$?
    validate_target_output "$name" "$out" "$status" || true
    rm -f "$out"
    return "$status"
}

stop_framework() {
    ssm_run "$APP_INSTANCE" "docker stop kb-active && docker rm kb-active" 30 >/dev/null
}

# wrk or wrkx command line for the client instance (both native there).
client_cmd() {
    local tool=$1 duration=$2 concurrency=$3 threads=$4 path=$5 rate=$6 latency=$7
    echo "${tool} -H 'Host: ${APP_IP}' -H 'Accept: application/json,text/html;q=0.9,application/xhtml+xml;q=0.9,application/xml;q=0.8,*/*;q=0.7' ${latency} --timeout 8 -d ${duration} -c ${concurrency} -t ${threads}${rate:+ -R ${rate}} 'http://${APP_IP}:8080${path}'"
}

warmup() {
    local tool=$2 duration=$3 concurrency=$4 threads=$5 path=$6 rate=${7:-}
    ssm_run "$CLIENT_INSTANCE" "$(client_cmd "$tool" "$duration" "$concurrency" "$threads" "$path" "$rate" "")" \
        $((duration + 20)) >/dev/null 2>&1 || true
}

# The resource sampler runs on the app instance, next to kb-active: a copy
# of scripts/docker-stats-sampler.sh installed once per sweep, started in
# the background (setsid, all fds redirected, so the SSM command returns
# at once) before each measured client run and stopped/collected right
# after it. The client's own KB_START/KB_END epoch markers then select the
# samples inside the measured window (the markers have 1s resolution, so
# the instances' ordinary NTP-synced clocks are close enough). It can't
# leak: an EXIT trap stops and deletes it if anything fails mid-run, and
# it exits on its own at its deadline (measured duration + 180s) even if
# this script can't reach it.
REMOTE_SAMPLER=/tmp/kb-docker-stats-sampler.sh
REMOTE_SAMPLES=/tmp/kb-docker-stats.csv
SAMPLER_ACTIVE=0

# Remote shell snippet: SIGKILLs a sampler still running from a sweep that
# died without its EXIT trap (it would otherwise keep appending to
# REMOTE_SAMPLES until its deadline, or run on from a script file being
# overwritten) and waits up to ~5s for it to go. setsid makes the sampler
# its own process-group leader, so killing the group also takes its
# in-flight sample subshells; the cmdline check keeps a recycled PID from
# a sampler that already exited from ever hitting anything else.
KILL_STALE_SAMPLER="pid=\$(cat ${REMOTE_SAMPLES}.pid 2>/dev/null)
if [ -n \"\$pid\" ] && grep -q kb-docker-stats-sampler /proc/\$pid/cmdline 2>/dev/null; then
    kill -9 -\$pid 2>/dev/null
    for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 -\$pid 2>/dev/null || break; sleep 0.5; done
fi"

install_sampler() {
    ssm_run "$APP_INSTANCE" "${KILL_STALE_SAMPLER}
cat > ${REMOTE_SAMPLER} <<'KB_SAMPLER_EOF'
$(cat scripts/docker-stats-sampler.sh)
KB_SAMPLER_EOF
chmod 0755 ${REMOTE_SAMPLER}" 30 >/dev/null
}

start_sampler() {
    local name=$1 duration=$2
    SAMPLER_ACTIVE=1
    ssm_run "$APP_INSTANCE" "${KILL_STALE_SAMPLER}
rm -f ${REMOTE_SAMPLES} ${REMOTE_SAMPLES}.pid
setsid ${REMOTE_SAMPLER} ${REMOTE_SAMPLES} $((duration + 180)) ${name}=kb-active </dev/null >/dev/null 2>&1 &" 30 >/dev/null
}

# SIGTERMs the sampler (it finishes in-flight samples and exits within
# ~3s), prints everything it recorded, and removes its files.
stop_sampler() {
    ssm_run "$APP_INSTANCE" "pid=\$(cat ${REMOTE_SAMPLES}.pid 2>/dev/null)
if [ -n \"\$pid\" ]; then
    kill \"\$pid\" 2>/dev/null
    for _ in 1 2 3 4 5 6 7 8 9 10; do kill -0 \"\$pid\" 2>/dev/null || break; sleep 0.5; done
fi
cat ${REMOTE_SAMPLES} 2>/dev/null
rm -f ${REMOTE_SAMPLES} ${REMOTE_SAMPLES}.pid
true" 30
    SAMPLER_ACTIVE=0
}

cleanup_sampler() {
    if [ "$SAMPLER_ACTIVE" = 1 ]; then
        echo "Stopping the resource sampler on the app instance..." >&2
        stop_sampler >/dev/null 2>&1 || true
    fi
}
trap cleanup_sampler EXIT

measure() {
    local name=$1 tool=$2 raw=$3 samples=$4 duration=$5 concurrency=$6 threads=$7 path=$8 rate=${9:-}
    local window

    start_sampler "$name" "$duration"
    ssm_run "$CLIENT_INSTANCE" "echo \"KB_START \$(date +%s)\"
$(client_cmd "$tool" "$duration" "$concurrency" "$threads" "$path" "$rate" --latency)
rc=\$?
echo \"KB_END \$(date +%s)\"
exit \$rc" $((duration + 20)) > "$raw"
    stop_sampler > "${samples}.all"

    window=$(measured_window "$raw")
    filter_samples "${window% *}" "${window#* }" < "${samples}.all" > "$samples"
    warn_sparse_samples "$samples" "${window% *}" "${window#* }" "$raw" "$name"
    rm -f "${samples}.all"
}

install_sampler
install_validator

for name in "${TARGETS[@]}"; do
    echo "=== ${name} ==="
    if ! start_framework "$name"; then
        skip_target "$name" "kb-${name} did not start or never answered on ${APP_IP}:8080"
        stop_framework 2>/dev/null || true
        continue
    fi
    echo "Validating ${name}..."
    if ! validate_framework "$name"; then
        stop_framework
        continue
    fi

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

    stop_framework
done

write_reports "TechEmpower-methodology benchmark results (AWS, real machine isolation) — ${TIMESTAMP}"

echo "Done. Results: ${CSV} / ${MD}"
