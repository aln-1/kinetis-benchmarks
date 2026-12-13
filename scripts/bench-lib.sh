# shellcheck shell=bash
# Shared by run.sh (local) and infra/scripts/run-aws-sweep.sh (AWS): every
# piece of wrk/wrkx/docker-stats parsing and the fixed-rate ramp phase, so
# the two harnesses can't drift apart. bash 3.2-compatible (macOS).
#
# A harness sourcing this file defines, before calling run_point or
# run_ramp_phase:
#   warmup  <name> <tool> <duration> <concurrency> <threads> <path> [rate]
#       Runs <tool> (wrk|wrkx) unmeasured; output and failures discarded.
#   measure <name> <tool> <raw-file> <samples-file> <duration> <concurrency> <threads> <path> [rate]
#       Runs <tool> with --latency, writes its full output to <raw-file>,
#       and writes the resource samples (docker-stats-sampler.sh format)
#       taken during the measured window — and only then — to
#       <samples-file>, under the label <name> for the target itself.
# and the globals CSV, RAMP_CSV, RAW_DIR, CLIENT_THREADS,
# WARMUP_DURATION, DURATION, QUERY_COUNT_CONCURRENCY and the RAMP_* knobs
# (bench_ramp_defaults sets the latter).

# --- Sizing contract (README "Sizing contract") ---------------------------
# Every target gets exactly two sizing variables, from both harnesses:
#   APP_CORES     CPUs the target may use: 2 locally (compose's cpus: "2"
#                 on every service), nproc of the app instance on AWS.
#   DB_POOL_SIZE  the most MySQL connections the target may open in total,
#                 across all its processes and workers:
#                 APP_CORES x DB_POOL_PER_CORE.
# Each target derives its own worker/thread/pool counts from these two in
# its start script; the harnesses pass no other sizing knob.
DB_POOL_PER_CORE=16
# MySQL max_connections in both environments: docker-compose.yml's mysql
# command and infra/scripts/setup-db.sh. Keep the three in sync.
MYSQL_MAX_CONNECTIONS=1000

# bench_sizing <cores>: sets and exports APP_CORES and DB_POOL_SIZE, and
# refuses a pool that would take more than half of MySQL's
# max_connections (headroom for the harness, migrate, and a still-closing
# previous target).
bench_sizing() {
    case "$1" in
        ''|*[!0-9]*|0) echo "bench_sizing: invalid core count '$1'" >&2; return 1 ;;
    esac
    APP_CORES=$1
    DB_POOL_SIZE=$((APP_CORES * DB_POOL_PER_CORE))
    if [ $((DB_POOL_SIZE * 2)) -gt "$MYSQL_MAX_CONNECTIONS" ]; then
        echo "bench_sizing: DB_POOL_SIZE=${DB_POOL_SIZE} (${APP_CORES} cores x ${DB_POOL_PER_CORE}) leaves too little of MySQL's max_connections=${MYSQL_MAX_CONNECTIONS}; raise it in docker-compose.yml, infra/scripts/setup-db.sh and MYSQL_MAX_CONNECTIONS together." >&2
        return 1
    fi
    export APP_CORES DB_POOL_SIZE
}

# --- Per-target bookkeeping -----------------------------------------------
# skip_target <name> <reason>: records a target the harness did not
# measure, on stderr and in README.txt (which results.md includes).
skip_target() {
    echo "WARNING: skipping ${1}: ${2}" >&2
    echo "SKIPPED ${1}: ${2}" >> "${RESULTS_DIR}/README.txt"
}

# Directory with a target's dependency manifests, for target_versions:
# laravel-octane-frankenphp builds laravel/'s source unmodified and
# kinetis-fpm installs kinetis-frankenphp/'s composer.json/lock; every
# other target builds its own directory.
target_source_dir() {
    case "$1" in
        laravel-octane-frankenphp) echo laravel ;;
        kinetis-fpm) echo kinetis-frankenphp ;;
        *) echo "$1" ;;
    esac
}

target_dockerfile() {
    case "$1" in
        kinetis-frankenphp) echo kinetis-frankenphp/docker/Dockerfile ;;
        *) echo "$1/Dockerfile" ;;
    esac
}

# target_versions <name>: the pinned versions a target's image is built
# from, read from this checkout: the Dockerfile's base images and its
# explicit `composer require pkg:version` pins, then the locked version of
# every direct composer.json requirement (php/ext-* excluded). Parses
# composer's own fixed 4-space lock layout, so it needs neither jq nor PHP.
target_versions() {
    local name=$1 dockerfile src
    dockerfile=$(target_dockerfile "$name")
    src=$(target_source_dir "$name")
    if [ -f "$dockerfile" ]; then
        awk -v t="$name" '$1 == "FROM" { print "  " t ": image " $2 }' "$dockerfile"
        { grep -oE 'composer require [a-z0-9/_.-]+:[^ ]+' "$dockerfile" || true; } | awk -v t="$name" '{ print "  " t ": " $3 " (composer require)" }'
    fi
    if [ -f "${src}/composer.json" ] && [ -f "${src}/composer.lock" ]; then
        awk -v t="$name" '
            FNR == 1 { file++ }
            file == 1 && /^    "require": \{/ { inreq = 1; next }
            file == 1 && inreq && /^    \}/ { inreq = 0 }
            file == 1 && inreq {
                pkg = $1; gsub(/[":]/, "", pkg)
                if (pkg != "php" && pkg !~ /^ext-/) want[pkg] = 1
            }
            file == 2 && /^            "name": / { n = $2; gsub(/[",]/, "", n) }
            file == 2 && /^            "version": / && n != "" {
                v = $2; gsub(/[",]/, "", v)
                if (n in want) print "  " t ": " n " " v
                n = ""
            }' "${src}/composer.json" "${src}/composer.lock"
    fi
}

# Appended to README.txt: what every target in this run was built from.
run_versions() {
    local name
    echo "Pinned versions (from this checkout, commit $(git rev-parse --short HEAD 2>/dev/null || echo unknown)):"
    for name in "$@"; do
        target_versions "$name"
    done
}

# validate_target_output <name> <validator output file> <exit status>:
# keeps the validator's report under RESULTS_DIR/validation/, and on
# failure prints it and records the skip. Returns the status.
validate_target_output() {
    local name=$1 out=$2 status=$3
    mkdir -p "${RESULTS_DIR}/validation"
    cp "$out" "${RESULTS_DIR}/validation/${name}.txt"
    if [ "$status" != 0 ]; then
        sed 's/^/    /' "$out" >&2
        skip_target "$name" "correctness validation failed (see validation/${name}.txt)"
    fi
    return "$status"
}

# CSV headers, written by the harnesses. results.csv keeps its original 12
# columns in their original order; the resource columns are appended.
# shellcheck disable=SC2034
RESULTS_CSV_HEADER="framework,test,level_type,level,requests_per_sec,latency_avg_ms,latency_stdev_ms,latency_max_ms,p50_ms,p75_ms,p90_ms,p99_ms,cpu_avg_pct,cpu_max_pct,mem_avg_mb,mem_max_mb,rps_per_core"
# shellcheck disable=SC2034
RAMP_CSV_HEADER="framework,test,level,repeat,stage_pct,target_rps,achieved_rps,p50_ms,p90_ms,p99_ms,p999_ms,socket_errors,non_2xx,cpu_avg_pct,cpu_max_pct,mem_avg_mb,mem_max_mb,rps_per_core"
# shellcheck disable=SC2034
RAMP_SUMMARY_HEADER="framework,test,level,peak_rps,repeats,capped_repeats,max_sustainable_rps,max_sustainable_pct,cap_status,p99_ms_at_80pct"

# awk helper: wrk/wrkx duration string -> milliseconds, 3 decimals. Both
# tools format latencies with format_time_us (units.c): "us"/"ms" under
# one second, "s"/"m" from one second up (e.g. "1.02m" for a 61s
# latency); "h" is handled too for completeness. A bare number is taken
# as ms; an unknown unit is reported on stderr and yields an empty field
# rather than a silently wrong number.
BENCH_AWK_MS='
function ms(raw,   value, unit, factor) {
    value = raw; unit = raw
    sub(/[a-zA-Z]+$/, "", value)
    sub(/^[0-9.]+/, "", unit)
    if (unit == "us") factor = 0.001
    else if (unit == "ms" || unit == "") factor = 1
    else if (unit == "s") factor = 1000
    else if (unit == "m") factor = 60000
    else if (unit == "h") factor = 3600000
    else { print "to_ms: unknown duration unit in \"" raw "\"" > "/dev/stderr"; return "" }
    return sprintf("%.3f", value * factor)
}'

to_ms() {
    awk -v raw="$1" "${BENCH_AWK_MS}"' BEGIN { print ms(raw) }'
}

# Closed-loop wrk report -> "rps,avg,stdev,max,p50,p75,p90,p99" (ms). The
# percentiles are wrk's own, i.e. NOT corrected for coordinated omission.
parse_wrk() {
    awk "${BENCH_AWK_MS}"'
        $1 == "Requests/sec:" { rps = $2 }
        $1 == "Latency" && $2 != "Distribution" && !seen { avg = $2; sd = $3; mx = $4; seen = 1 }
        $1 == "50%" { p50 = $2 }
        $1 == "75%" { p75 = $2 }
        $1 == "90%" { p90 = $2 }
        $1 == "99%" { p99 = $2 }
        END {
            printf "%s,%s,%s,%s,%s,%s,%s,%s\n", (rps == "" ? 0 : rps),
                ms(avg == "" ? "0ms" : avg), ms(sd == "" ? "0ms" : sd), ms(mx == "" ? "0ms" : mx),
                ms(p50 == "" ? "0ms" : p50), ms(p75 == "" ? "0ms" : p75),
                ms(p90 == "" ? "0ms" : p90), ms(p99 == "" ? "0ms" : p99)
        }' "$1"
}

# wrkx (wrk2) --latency report -> "achieved_rps,p50,p90,p99,p99.9,socket_errors,non_2xx".
# Percentiles come from the first "Latency Distribution (HdrHistogram -
# Recorded Latency)" block, which is the coordinated-omission-corrected
# one (latency measured from each request's scheduled send time); wrkx
# prints them as e.g. " 99.900%   12.30ms". Missing values stay empty —
# including when that histogram recorded nothing ("Total count = 0"),
# which happens when wrk2's calibration period outlasts a short stage
# under overload; it then prints 0.00us for every percentile.
parse_wrkx() {
    awk "${BENCH_AWK_MS}"'
        /Latency Distribution/ { block++; next }
        block == 1 && /Total count *=/ {
            count = $0; sub(/.*Total count *= */, "", count); sub(/[^0-9].*/, "", count)
            if (count + 0 == 0) empty = 1
        }
        /^-+$/ { if (block == 1) block++ }
        block == 1 && $1 ~ /^[0-9.]+%$/ {
            pct = $1; sub(/%$/, "", pct); pct += 0
            if (pct == 50) p50 = ms($2)
            else if (pct == 90) p90 = ms($2)
            else if (pct == 99) p99 = ms($2)
            else if (pct == 99.9) p999 = ms($2)
        }
        /Socket errors:/ { line = $0; gsub(/,/, "", line); split(line, f, " "); errors = f[4] + f[6] + f[8] + f[10] }
        /Non-2xx or 3xx responses:/ { non2xx = $NF }
        $1 == "Requests/sec:" { rps = $2 }
        END {
            if (empty) p50 = p90 = p99 = p999 = ""
            printf "%s,%s,%s,%s,%s,%s,%s\n", (rps == "" ? 0 : rps), p50, p90, p99, p999,
                errors + 0, non2xx + 0
        }' "$1"
}

# Prints the "KB_START <epoch>" / "KB_END <epoch>" markers a harness
# echoes around the measured run as "start end".
measured_window() {
    awk '$1 == "KB_START" { s = $2 } $1 == "KB_END" { e = $2 } END { print s + 0, e + 0 }' "$1"
}

# Keeps the samples whose ~1s CPU interval lies inside the measured
# window: a sample is stamped when its interval ends, and the markers
# have 1s resolution, so the first second after KB_START is dropped.
filter_samples() {
    local start=$1 end=$2
    awk -F, -v s="$start" -v e="$end" 'NF == 4 && $1 > s + 1 && $1 <= e'
}

# Warns on stderr when a filtered samples file holds fewer than 70% of the
# ~1/s samples its window should have for any expected label (or the
# window markers are missing). An empty or thin file otherwise only shows
# up as blank or noisy cpu_*/mem_* columns: a sampler that never started,
# a container ID docker stats did not echo back, or clock drift between
# the sampler's host and the load generator moving samples out of the
# window. Never fails the run.
warn_sparse_samples() {
    local file=$1 start=$2 end=$3 raw=$4
    shift 4
    if [ "$start" = 0 ] || [ "$end" = 0 ]; then
        echo "WARNING: no KB_START/KB_END markers in ${raw}; resource samples dropped." >&2
        return 0
    fi
    awk -F, -v s="$start" -v e="$end" -v labels="$*" -v file="$file" '
        { n[$2]++ }
        END {
            expected = e - s - 1
            if (expected < 3) exit
            count = split(labels, want, " ")
            for (i = 1; i <= count; i++)
                if (n[want[i]] + 0 < 0.7 * expected)
                    printf "WARNING: %s has %d \"%s\" samples for a %ds window (expected ~%d).\n",
                        file, n[want[i]] + 0, want[i], e - s, expected > "/dev/stderr"
        }' "$file"
}

# Samples file + label + achieved RPS -> "cpu_avg,cpu_max,mem_avg,mem_max,rps_per_core".
# CPU in docker's percent (100 = one core); memory in MiB, converting
# whatever unit docker printed (B, KiB/MiB/GiB/TiB, or kB/MB/GB/TB).
# rps_per_core = rps / (cpu_avg / 100). All empty when there are no samples.
resource_columns() {
    awk -F, -v label="$2" -v rps="$3" '
        function mib(raw,   value, unit) {
            value = raw; unit = raw
            sub(/[a-zA-Z]+$/, "", value)
            sub(/^[0-9.]+/, "", unit)
            if (unit == "B") return value / 1048576
            if (unit == "KiB") return value / 1024
            if (unit == "MiB") return value
            if (unit == "GiB") return value * 1024
            if (unit == "TiB") return value * 1048576
            if (unit == "kB" || unit == "KB") return value * 1000 / 1048576
            if (unit == "MB") return value * 1000000 / 1048576
            if (unit == "GB") return value * 1000000000 / 1048576
            if (unit == "TB") return value * 1000000000000 / 1048576
            print "resource_columns: unknown memory unit in \"" raw "\"" > "/dev/stderr"
            return ""
        }
        $2 == label && $3 != "" && $3 != "--" {
            m = mib($4)
            if (m == "") next
            n++; cpu += $3; mem += m
            if (n == 1 || $3 + 0 > cmax) cmax = $3 + 0
            if (n == 1 || m > mmax) mmax = m
        }
        END {
            if (!n) { print ",,,,"; exit }
            avg = cpu / n
            printf "%.2f,%.2f,%.1f,%.1f,%s\n", avg, cmax, mem / n, mmax,
                (avg > 0 ? sprintf("%.1f", rps / (avg / 100)) : "")
        }' "$1"
}

# CSV file -> aligned text table for results.md. Empty fields become "-"
# first: column(1) would otherwise collapse them and shift every later
# column left.
csv_table() {
    sed -e 's/^,/-,/' -e ':a' -e 's/,,/,-,/g' -e 'ta' -e 's/,$/,-/' "$1" | column -s, -t
}

client_threads() {
    local concurrency=$1
    echo $(( concurrency < CLIENT_THREADS ? concurrency : CLIENT_THREADS ))
}

# One closed-loop wrk test point: warm-up, then a sampled, measured run;
# appends its results.csv row.
run_point() {
    local name=$1 test=$2 level_type=$3 level=$4 concurrency=$5 path=$6
    local threads base wrk_cols
    threads=$(client_threads "$concurrency")
    base="${RAW_DIR}/${name}_${test}_${level_type}${level}"

    warmup "$name" wrk "$WARMUP_DURATION" "$concurrency" "$threads" "$path"
    measure "$name" wrk "${base}.txt" "${base}_stats.csv" "$DURATION" "$concurrency" "$threads" "$path"

    wrk_cols=$(parse_wrk "${base}.txt")
    echo "${name},${test},${level_type},${level},${wrk_cols},$(resource_columns "${base}_stats.csv" "$name" "${wrk_cols%%,*}")" >> "$CSV"
}

bench_ramp_defaults() {
    RAMP=${RAMP:-1}
    RAMP_TESTS=${RAMP_TESTS:-json db fortunes plaintext queries updates}
    # Ascending order is what the cap rule assumes; sort whatever was given.
    # shellcheck disable=SC2086
    RAMP_STAGES=$(printf '%s\n' ${RAMP_STAGES:-50 70 80 85 90 95 100 110} | sort -n | tr '\n' ' ')
    RAMP_REPEATS=${RAMP_REPEATS:-2}
    RAMP_STAGE_DURATION=${RAMP_STAGE_DURATION:-30}
    RAMP_CONCURRENCY=${RAMP_CONCURRENCY:-256}
    RAMP_QUERY_COUNT=${RAMP_QUERY_COUNT:-20}
}

# Requests/sec the closed-loop sweep measured for this point, from results.csv.
closed_loop_peak() {
    awk -F, -v f="$2" -v t="$3" -v lt="$4" -v l="$5" \
        '$1 == f && $2 == t && $3 == lt && $4 == l { print $5; exit }' "$1"
}

# The fixed-rate wrkx phase for one target, run after its closed-loop
# sweep: for each RAMP_TESTS point, one unmeasured warm-up at the first
# stage's rate, then RAMP_REPEATS passes over RAMP_STAGES (percent of the
# closed-loop peak at the same point), each a RAMP_STAGE_DURATION-second
# constant-rate (-R) run. Appends to ramp.csv.
run_ramp_phase() {
    local name=$1
    local test level_type level concurrency threads path peak repeat pct rate base wrkx_cols
    [ "$RAMP" = 0 ] && return 0

    for test in $RAMP_TESTS; do
        case "$test" in
            queries|updates)
                level_type=queries; level=$RAMP_QUERY_COUNT; concurrency=$QUERY_COUNT_CONCURRENCY
                path="/${test}?queries=${level}" ;;
            *)
                level_type=concurrency; level=$RAMP_CONCURRENCY; concurrency=$level
                path="/${test}" ;;
        esac
        threads=$(client_threads "$concurrency")

        peak=$(closed_loop_peak "$CSV" "$name" "$test" "$level_type" "$level")
        if ! awk -v p="${peak:-0}" 'BEGIN { exit !(p > 0) }'; then
            echo "[${name}] ramp: no closed-loop peak for /${test} at ${level_type} ${level} — skipped (is it in CONCURRENCY_LEVELS/QUERY_COUNTS?)" >&2
            continue
        fi

        # shellcheck disable=SC2086
        set -- $RAMP_STAGES
        rate=$(stage_rate "$peak" "$1")
        echo "[${name}] ramp /${test} (${level_type} ${level}, peak ${peak} req/s): warm-up at ${rate} req/s"
        warmup "$name" wrkx "$WARMUP_DURATION" "$concurrency" "$threads" "$path" "$rate"

        repeat=1
        while [ "$repeat" -le "$RAMP_REPEATS" ]; do
            for pct in $RAMP_STAGES; do
                rate=$(stage_rate "$peak" "$pct")
                echo "[${name}] ramp /${test} repeat ${repeat}: ${pct}% = ${rate} req/s"
                base="${RAW_DIR}/${name}_${test}_ramp_${level_type}${level}_r${repeat}_${pct}pct"
                measure "$name" wrkx "${base}.txt" "${base}_stats.csv" "$RAMP_STAGE_DURATION" "$concurrency" "$threads" "$path" "$rate"
                wrkx_cols=$(parse_wrkx "${base}.txt")
                echo "${name},${test},${level},${repeat},${pct},${rate},${wrkx_cols},$(resource_columns "${base}_stats.csv" "$name" "${wrkx_cols%%,*}")" >> "$RAMP_CSV"
            done
            repeat=$((repeat + 1))
        done
    done
}

stage_rate() {
    awk -v p="$1" -v s="$2" 'BEGIN { r = int(p * s / 100 + 0.5); print (r < 1 ? 1 : r) }'
}

# Appended to each results/<ts>/README.txt after the harness's banner.
run_parameters() {
    echo "Sizing: APP_CORES=${APP_CORES}, DB_POOL_SIZE=${DB_POOL_SIZE} (APP_CORES x ${DB_POOL_PER_CORE}) passed to every target;"
    echo "        PHP worker-mode targets run ceil(2.5 x APP_CORES) workers, no request-count recycling."
    echo "Measured ${DURATION}s per closed-loop point after a ${WARMUP_DURATION}s warm-up."
    if [ "$RAMP" = 0 ]; then
        echo "Ramp phase disabled (RAMP=0)."
    else
        echo "Ramp: tests [${RAMP_TESTS}] at concurrency ${RAMP_CONCURRENCY} (queries/updates: queries=${RAMP_QUERY_COUNT} at concurrency ${QUERY_COUNT_CONCURRENCY}),"
        echo "      stages [${RAMP_STAGES% }]% of peak, ${RAMP_STAGE_DURATION}s each, ${RAMP_REPEATS} repeat(s), one ${WARMUP_DURATION}s warm-up per test point."
    fi
}

# Writes ramp-summary.csv (unless RAMP=0), then results.md: <title>,
# README.txt, and every table.
write_reports() {
    local title=$1
    if [ "$RAMP" != 0 ]; then
        { echo "$RAMP_SUMMARY_HEADER"; ramp_summary "$CSV" "$RAMP_CSV"; } > "$RAMP_SUMMARY"
    fi
    {
        echo "# ${title}"
        echo
        cat "${RESULTS_DIR}/README.txt"
        echo
        echo "## Closed-loop sweep (wrk; latency columns uncorrected)"
        echo
        echo '```'
        csv_table "$CSV"
        echo '```'
        if [ "$RAMP" != 0 ]; then
            echo
            echo "## Fixed-rate ramp (wrkx; corrected latencies) — max sustainable RPS, p99 at 80% of peak"
            echo
            echo '```'
            csv_table "$RAMP_SUMMARY"
            echo '```'
            echo
            echo "### Every ramp stage"
            echo
            echo '```'
            csv_table "$RAMP_CSV"
            echo '```'
        fi
    } > "$MD"
}

# ramp.csv (+ results.csv for the peak) -> ramp-summary.csv rows.
#
# Cap rule, per repeat, stages in ascending order: the first stage whose
# achieved RPS is more than 5% below its target (achieved < 0.95 x
# target), or that has any socket error or non-2xx response, is the
# failing stage; max sustainable RPS is the target rate of
# the stage before it (0 when the very first stage fails). If no stage
# fails, the repeat is "not capped" and contributes its highest stage's
# target — a lower bound. The summary reports the median over repeats of
# max sustainable RPS (and of its stage percent), how many repeats were
# capped, and the median corrected p99 of the 80% stage.
ramp_summary() {
    awk -F, '
        function median(list,   v, n, i, j, t) {
            n = split(list, v, " ")
            if (!n) return ""
            for (i = 2; i <= n; i++) for (j = i; j > 1 && v[j - 1] + 0 > v[j] + 0; j--) { t = v[j]; v[j] = v[j - 1]; v[j - 1] = t }
            return (n % 2) ? v[(n + 1) / 2] : (v[n / 2] + v[n / 2 + 1]) / 2
        }
        FNR == 1 { next }
        FILENAME == ARGV[1] { peak[$1 "," $2 "," $4] = $5; next }
        {
            g = $1 "," $2 "," $3; r = g SUBSEP $4
            if (!(g in seen)) { seen[g] = 1; order[++groups] = g }
            if (!(r in reps)) { reps[r] = 1; repeats[g] = repeats[g] " " $4 }
            if ($5 == 80) p99_80[g] = p99_80[g] " " $10
            if (failed[r]) next
            if ($7 + 0 < 0.95 * $6 || $12 + 0 > 0 || $13 + 0 > 0) { failed[r] = 1; capped[g]++ }
            else { ok_rate[r] = $6; ok_pct[r] = $5 }
        }
        END {
            for (k = 1; k <= groups; k++) {
                g = order[k]; rates = ""; pcts = ""
                n = split(substr(repeats[g], 2), rs, " ")
                for (i = 1; i <= n; i++) {
                    r = g SUBSEP rs[i]
                    rates = rates " " (ok_rate[r] + 0); pcts = pcts " " (ok_pct[r] + 0)
                }
                c = capped[g] + 0
                status = (c == n) ? "capped" : (c == 0 ? "not capped" : "capped in " c "/" n " repeats")
                printf "%s,%s,%d,%s,%s,%s,%s,%s\n", g, peak[g], n, c, median(rates), median(pcts), status, median(p99_80[g])
            }
        }' "$1" "$2"
}
