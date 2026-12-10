#!/bin/sh
# Samples CPU/memory of one or more containers with `docker stats` about
# once a second until sent SIGTERM, or until <max-seconds> have passed,
# whichever comes first — the deadline is what guarantees a sampler can
# never outlive the run that started it, even if that run's harness dies
# without cleaning up. On SIGTERM it stops starting samples, waits for
# the in-flight ones (at most ~3s) and exits. Writes its PID to
# <out.csv>.pid so a remote caller can signal exactly this process.
#
#   docker-stats-sampler.sh <out.csv> <max-seconds> <label=container>...
#
# Appends one line per container per sample:
#   <unix-epoch-seconds>,<label>,<cpu percent>,<memory usage as docker prints it>
# e.g. "1730000000,slim,183.52,41.3MiB". CPU is docker's own figure, where
# 100 = one core. A `docker stats --no-stream` call takes ~2s (it waits for
# a second CPU reading), so one is started every second and they overlap;
# each line is stamped when its call returns, i.e. at the end of the
# interval its CPU figure covers.
# POSIX sh on purpose: run-aws-sweep.sh ships this file verbatim to the
# app instance over SSM.
set -u

out=$1
max=$2
shift 2

deadline=$(( $(date +%s) + max ))
containers=""
for target in "$@"; do
    containers="$containers ${target#*=}"
done

sample() {
    # Word splitting of $containers is intended: one argument per container.
    # shellcheck disable=SC2086
    stats=$(docker stats --no-stream --format '{{.Container}},{{.CPUPerc}},{{.MemUsage}}' $containers 2>/dev/null) || return 0
    now=$(date +%s)
    printf '%s\n' "$stats" | while IFS=, read -r container cpu mem; do
        for target in "$@"; do
            if [ "${target#*=}" = "$container" ]; then
                printf '%s,%s,%s,%s\n' "$now" "${target%%=*}" "${cpu%\%}" "${mem%% /*}"
            fi
        done
    done >> "$out"
}

stopping=0
trap 'stopping=1' TERM INT
echo $$ > "${out}.pid"

while [ "$stopping" = 0 ] && [ "$(date +%s)" -lt "$deadline" ]; do
    sample "$@" &
    sleep 1
done
wait
rm -f "${out}.pid"
