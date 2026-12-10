#!/usr/bin/env bash
# Correctness validator for one benchmark target:
#
#   scripts/validate-target.sh <base_url>      e.g. http://localhost:8081
#
# Checks the six-route endpoint contract every target implements (the
# reference implementation is slim/src/routes.php with
# slim/templates/fortunes.php) and prints one PASS/FAIL line per check,
# FAIL lines on stderr. Exit status: 0 when every check passes, 1 when
# any fails, 2 on a usage or missing-dependency error.
#
# Needs only bash (3.2 is enough), curl, jq and awk. run.sh runs it on the
# host before measuring each target; run-aws-sweep.sh copies it to the
# client instance and runs it there. It writes to the database: one
# /updates?queries=5 and one /updates?queries=500 call.
#
# VALIDATE_TIMEOUT (default 30) is the per-request curl timeout in seconds.

set -u

if [ $# -ne 1 ] || [ -z "$1" ]; then
    echo "usage: $0 <base_url>" >&2
    exit 2
fi
for tool in curl jq awk; do
    if ! command -v "$tool" >/dev/null 2>&1; then
        echo "validate-target: '${tool}' is required but not installed" >&2
        exit 2
    fi
done

BASE=${1%/}
TIMEOUT=${VALIDATE_TIMEOUT:-30}
FAILURES=0
CHECKS=0
WORK=$(mktemp -d "${TMPDIR:-/tmp}/kb-validate.XXXXXX") || exit 2
trap 'rm -rf "$WORK"' EXIT

pass() { CHECKS=$((CHECKS + 1)); echo "PASS ${1}"; }
fail() { CHECKS=$((CHECKS + 1)); FAILURES=$((FAILURES + 1)); echo "FAIL ${1}: ${2}" >&2; }

# The 12 seeded fortune rows (schema/seed.sql) plus the one added at
# request time, as "id<TAB>message", decoded. Keep in sync with the seed.
expected_fortunes() {
    cat <<'FORTUNES'
1	fortune: No such file or directory
2	A computer scientist is someone who fixes things that aren't broken.
3	After enough decimal places, nobody gives a damn.
4	A bad random number generator: 1, 1, 1, 1, 1, 4.33e+67, 1, 1, 1
5	A computer program does what you tell it to do, not what you want it to do.
6	Emacs is a nice operating system, but I prefer UNIX.
7	Any program that runs right is obsolete.
8	A list is only as strong as its weakest link. — Donald Knuth
9	Feature: A bug with seniority.
10	Computers make very fast, very accurate mistakes.
11	<script>alert("This should not be displayed in a browser alert box.");</script>
12	Q: What is the equivalent of Viagra for programmers? A: A can of Jolt and a pizza & a deadline.
0	Additional fortune added at request time.
FORTUNES
}

# fetch <path> <file>: GETs BASE<path> into <file>, setting STATUS and
# CTYPE (the Content-Type header as sent). Returns 1 on a transport error.
fetch() {
    local out
    STATUS=000
    CTYPE=
    out=$(curl -sS --max-time "$TIMEOUT" -o "$2" -w '%{http_code}\n%{content_type}' "${BASE}$1" 2>"${WORK}/curl.err") || {
        FETCH_ERROR=$(head -c 300 "${WORK}/curl.err")
        return 1
    }
    STATUS=${out%%$'\n'*}
    CTYPE=${out#*$'\n'}
    return 0
}

# Lower-cased Content-Type with all whitespace removed.
norm_ctype() {
    printf '%s' "$1" | tr 'A-Z' 'a-z' | tr -d ' \t'
}

# media_type_is <expected>: the Content-Type's media type (parameters
# such as "; charset=UTF-8" allowed) equals <expected>.
media_type_is() {
    local ct
    ct=$(norm_ctype "$CTYPE")
    [ "${ct%%;*}" = "$1" ]
}

# get <check> <path> <file> <media type>: fetch plus the status and media
# type checks every route shares; reports a failure and returns 1 on any.
get() {
    local check=$1 path=$2 file=$3 media=$4
    if ! fetch "$path" "$file"; then
        fail "$check" "GET ${path} failed: ${FETCH_ERROR}"
        return 1
    fi
    if [ "$STATUS" != 200 ]; then
        fail "$check" "GET ${path} returned HTTP ${STATUS}, expected 200 (body: $(head -c 200 "$file"))"
        return 1
    fi
    if ! media_type_is "$media"; then
        fail "$check" "GET ${path} Content-Type is '${CTYPE}', expected ${media}"
        return 1
    fi
    return 0
}

# jq definition shared by the world-row checks: an object with exactly
# the keys id (integer 1..10000) and randomNumber (integer).
JQ_WORLD='def int: type == "number" and . == floor;
def world: type == "object" and (keys == ["id", "randomNumber"])
    and (.id | int and . >= 1 and . <= 10000) and (.randomNumber | int);'

# A JSON number written with a fraction or exponent ("5.0", "5e0") passes
# jq's floor test but is not an integer on the wire.
has_non_integer_number() {
    grep -Eq '[0-9][.eE]' "$1"
}

# check_world_array <check> <path> <expected length>
check_world_array() {
    local check=$1 path=$2 expected=$3 file="${WORK}/array.json" length
    get "$check" "$path" "$file" application/json || return 1
    if ! length=$(jq -e 'if type == "array" then length else error("not an array") end' "$file" 2>/dev/null); then
        fail "$check" "GET ${path} is not a JSON array: $(head -c 200 "$file")"
        return 1
    fi
    if [ "$length" != "$expected" ]; then
        fail "$check" "GET ${path} returned ${length} rows, expected ${expected}"
        return 1
    fi
    if ! jq -e "${JQ_WORLD} all(.[]; world)" "$file" >/dev/null 2>&1 || has_non_integer_number "$file"; then
        fail "$check" "GET ${path}: not every row is {\"id\": 1..10000, \"randomNumber\": integer}: $(head -c 200 "$file")"
        return 1
    fi
    pass "$check"
}

# --- /plaintext ---------------------------------------------------------
if get plaintext /plaintext "${WORK}/plaintext" text/plain; then
    if printf 'Hello, World!' | cmp -s - "${WORK}/plaintext"; then
        pass plaintext
    else
        fail plaintext "body is '$(head -c 100 "${WORK}/plaintext")', expected exactly 'Hello, World!'"
    fi
fi

# --- /json --------------------------------------------------------------
if get json /json "${WORK}/json" application/json; then
    if jq -e '. == {"message": "Hello, World!"}' "${WORK}/json" >/dev/null 2>&1; then
        pass json
    else
        fail json "body is '$(head -c 200 "${WORK}/json")', expected {\"message\":\"Hello, World!\"}"
    fi
fi

# --- /db ----------------------------------------------------------------
if get db /db "${WORK}/db" application/json; then
    if jq -e "${JQ_WORLD} world" "${WORK}/db" >/dev/null 2>&1 && ! has_non_integer_number "${WORK}/db"; then
        pass db
    else
        fail db "body is '$(head -c 200 "${WORK}/db")', expected {\"id\": 1..10000, \"randomNumber\": integer}"
    fi
fi

# --- /queries: lengths and the clamp ------------------------------------
check_world_array queries-1 '/queries?queries=1' 1
check_world_array queries-5 '/queries?queries=5' 5
check_world_array queries-20 '/queries?queries=20' 20
check_world_array queries-clamp-0 '/queries?queries=0' 1
check_world_array queries-clamp-foo '/queries?queries=foo' 1
check_world_array queries-clamp-501 '/queries?queries=501' 500
check_world_array queries-missing '/queries' 1

# --- /updates: shape, then persistence ----------------------------------
check_world_array updates-5 '/updates?queries=5' 5

# Persistence: update 500 random rows, then read 500 random rows back
# (up to three times, until some ids overlap — ~25 expected per read) and
# require every overlapping id to carry its updated randomNumber. Ids
# the update call drew more than once are left out, since a target may
# run one request's updates concurrently. Prints "none", "ok <n>" or
# "bad <details>".
JQ_PERSISTED='
($u[0] | group_by(.id) | map(select(length == 1) | .[0] | {key: (.id | tostring), value: .randomNumber}) | from_entries) as $want
| [$q[0][] | select($want[.id | tostring] != null) | {id, got: .randomNumber, want: $want[.id | tostring]}] as $seen
| ($seen | map(select(.got != .want))) as $bad
| if ($seen | length) == 0 then "none"
  elif ($bad | length) == 0 then "ok \($seen | length)"
  else "bad \($bad | length)/\($seen | length): " + ($bad[:3] | map("id \(.id) reads \(.got), was updated to \(.want)") | join("; "))
  end'
if get updates-persist '/updates?queries=500' "${WORK}/updated.json" application/json; then
    if ! jq -e "${JQ_WORLD} type == \"array\" and length == 500 and all(.[]; world)" "${WORK}/updated.json" >/dev/null 2>&1; then
        fail updates-persist "GET /updates?queries=500 did not return 500 world rows: $(head -c 200 "${WORK}/updated.json")"
    else
        verdict=
        for _ in 1 2 3; do
            get updates-persist '/queries?queries=500' "${WORK}/readback.json" application/json || { verdict=error; break; }
            verdict=$(jq -rn --slurpfile u "${WORK}/updated.json" --slurpfile q "${WORK}/readback.json" \
                "$JQ_PERSISTED" 2>/dev/null) || verdict="bad (could not compare the responses)"
            [ "$verdict" = none ] || break
        done
        verdict_kind=${verdict%% *}
        verdict_detail=${verdict#* }
        if [ "$verdict_kind" = ok ]; then
            pass "updates-persist (${verdict_detail} updated rows read back)"
        elif [ "$verdict_kind" = none ]; then
            fail updates-persist "no updated id came back in three /queries?queries=500 reads; persistence unverified"
        elif [ "$verdict_kind" != error ]; then
            fail updates-persist "updated rows did not persist: ${verdict_detail}"
        fi
    fi
fi

# --- /fortunes ----------------------------------------------------------
# Rows are parsed from the markup (any whitespace, attributes allowed):
# every <tr> holding <td> cells gives "id<TAB>message", the message's
# HTML entities decoded (named ones plus decimal/hex numeric references,
# re-encoded as UTF-8). A message cell is matched as [^<]*, so an
# unescaped "<script>" breaks its row's parse rather than passing.
FORTUNES_AWK='
function utf8(n) {
    if (n < 128) return sprintf("%c", n)
    if (n < 2048) return sprintf("%c%c", 192 + int(n / 64), 128 + n % 64)
    if (n < 65536) return sprintf("%c%c%c", 224 + int(n / 4096), 128 + int(n / 64) % 64, 128 + n % 64)
    return sprintf("%c%c%c%c", 240 + int(n / 262144), 128 + int(n / 4096) % 64, 128 + int(n / 64) % 64, 128 + n % 64)
}
function hex(s,   i, n, c) {
    n = 0
    for (i = 1; i <= length(s); i++) { c = index("0123456789abcdef", tolower(substr(s, i, 1))) - 1; n = n * 16 + c }
    return n
}
function decode(s,   out, ent, name) {
    out = ""
    while (match(s, /&(#[0-9]+|#[xX][0-9a-fA-F]+|[a-zA-Z]+);/)) {
        out = out substr(s, 1, RSTART - 1)
        ent = substr(s, RSTART + 1, RLENGTH - 2)
        s = substr(s, RSTART + RLENGTH)
        if (ent ~ /^#[xX]/) out = out utf8(hex(substr(ent, 3)))
        else if (ent ~ /^#/) out = out utf8(substr(ent, 2) + 0)
        else if (ent == "lt") out = out "<"
        else if (ent == "gt") out = out ">"
        else if (ent == "amp") out = out "&"
        else if (ent == "quot") out = out "\""
        else if (ent == "apos") out = out "\047"
        else out = out "&" ent ";"
    }
    return out s
}
function trim(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
function cell(   c) {
    if (!match(row, /<td[^>]*>[^<]*<\/td>/)) return "\001"
    c = substr(row, RSTART, RLENGTH)
    row = substr(row, RSTART + RLENGTH)
    sub(/^<td[^>]*>/, "", c); sub(/<\/td>$/, "", c)
    return trim(c)
}
{
    n = split($0, rows, /<[tT][rR][^>]*>/)
    for (i = 2; i <= n; i++) {
        row = rows[i]
        if (row !~ /<td/) continue
        id = cell(); message = cell()
        if (id == "\001" || message == "\001") { print "UNPARSABLE\t" substr(rows[i], 1, 120); continue }
        print id "\t" decode(message)
    }
}'

if get fortunes /fortunes "${WORK}/fortunes.html" text/html; then
    if [ "$(norm_ctype "$CTYPE")" != 'text/html;charset=utf-8' ]; then
        fail fortunes-content-type "Content-Type is '${CTYPE}', expected text/html; charset=utf-8"
    else
        pass fortunes-content-type
    fi

    tr -d '\r\n' < "${WORK}/fortunes.html" | LC_ALL=C awk "$FORTUNES_AWK" > "${WORK}/rows.tsv"
    row_count=$(wc -l < "${WORK}/rows.tsv" | tr -d ' ')
    cut -f2- "${WORK}/rows.tsv" > "${WORK}/messages.txt"

    if [ "$row_count" = 13 ]; then
        pass fortunes-rows
    else
        fail fortunes-rows "found ${row_count} fortune rows, expected 13 (12 seeded + 1 added)"
    fi
    if grep -q '^UNPARSABLE' "${WORK}/rows.tsv"; then
        fail fortunes-markup "a row is not <tr><td>id</td><td>escaped message</td>: $(grep -m1 '^UNPARSABLE' "${WORK}/rows.tsv" | cut -f2-)"
    fi
    if grep -Fq 'Additional fortune added at request time.' "${WORK}/fortunes.html"; then
        pass fortunes-added-row
    else
        fail fortunes-added-row "missing 'Additional fortune added at request time.'"
    fi
    if grep -Fq '&lt;script&gt;' "${WORK}/fortunes.html" && ! grep -Fiq '<script' "${WORK}/fortunes.html"; then
        pass fortunes-escaping
    else
        fail fortunes-escaping "the <script> fortune is not HTML-escaped as &lt;script&gt;"
    fi
    # Byte order (LC_ALL=C), which is what PHP's <=> on these strings, Go,
    # Rust and Python (code point order of UTF-8) all sort by.
    if LC_ALL=C sort -c "${WORK}/messages.txt" 2>/dev/null; then
        pass fortunes-sorted
    else
        fail fortunes-sorted "rows are not sorted by message: $(LC_ALL=C sort -c "${WORK}/messages.txt" 2>&1 | head -c 200)"
    fi
    # Exact content: every id/message pair, decoded, in sorted order.
    expected_fortunes | LC_ALL=C sort -t "$(printf '\t')" -k2 > "${WORK}/expected.tsv"
    if cmp -s "${WORK}/expected.tsv" "${WORK}/rows.tsv"; then
        pass fortunes-content
    else
        fail fortunes-content "rows differ from the seeded fortunes; first difference: $(diff "${WORK}/expected.tsv" "${WORK}/rows.tsv" | grep -m2 '^[<>]' | tr '\n\t' '  ')"
    fi
fi

if [ "$FAILURES" -gt 0 ]; then
    echo "${BASE}: ${FAILURES} of ${CHECKS} checks FAILED" >&2
    exit 1
fi
echo "${BASE}: all ${CHECKS} checks passed"
exit 0
