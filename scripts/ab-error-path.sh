#!/bin/bash
# The error path, on a shape that actually takes the new code.
#
# A first attempt at this measured `/definitely-not-a-page` and was worthless: that
# 404 comes from the *application*, and `error_pages` deliberately leaves a
# backend's own error response alone. All four arms returned the app's 22-byte
# `<h1>404 Not Found</h1>`, so nothing on that path had changed and the run could
# only have measured noise. `scripts/check-page-served.sh` is what caught it.
#
# What the feature does touch is an error THIS SERVER generates, and
# `scripts/probe-error-shapes.sh` confirms the `[server.access]` 403 is one: with a
# page configured the body is the page's bytes, without one it is the server's own
# text. That is the shape measured here.
#
# Six arms, all the same page, same concurrency, same duration:
#
#   before-nopage / before-page    5ceaac3   feature's parent
#   prefix-nopage / prefix-page    a2ce0ff   the feature, before the fixes
#   head-nopage   / head-page      1961745   the branch head, with the fixes
#
# `-nopage` is the 403 with no `[server.error_pages]` table; `-page` is the same
# 403 with `"403"` configured, so the server reads the file and substitutes it.
#
# Usage: bash ab-error-path.sh [ROUNDS]
set -uo pipefail
export LC_ALL=C

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(dirname "$SCRIPT_DIR")"
BIN_BEFORE="$HOME/volucer-perf-before/target/release/volucer"
BIN_PREFIX="$HOME/volucer-perf-prefix/target/release/volucer"
BIN_HEAD="$HOME/volucer-perf-after/target/release/volucer"
RUNDIR="$HOME/volucer-error-path-ab"
ROUNDS="${1:-5}"
DUR="${DUR:-5s}"
CONC="${CONC:-32}"
WORKERS="${WORKERS:-12}"
RESULTS="$RUNDIR/ab-rps.tsv"
PAGE="$RUNDIR/page.html"
PATH_UNDER_TEST="/x"

mkdir -p "$RUNDIR"
# A page with a recognisable body, so the probe can tell a substitution from the
# server's own 95-byte text.
printf '<!doctype html><h1>PROBE-CONFIGURED-PAGE</h1>\n' >"$PAGE"

PHP_WRAPPER="$RUNDIR/php-wrapper"
cat >"$PHP_WRAPPER" <<WRAPPER
#!/bin/sh
exec $(command -v php) -d opcache.enable_cli=1 -d opcache.validate_timestamps=0 \\
    -d xdebug.mode=off -d memory_limit=512M "\$@"
WRAPPER
chmod +x "$PHP_WRAPPER"

port_of() {
    case "$1" in
        before-nopage) echo 19860 ;;
        before-page) echo 19861 ;;
        prefix-nopage) echo 19862 ;;
        prefix-page) echo 19863 ;;
        head-nopage) echo 19864 ;;
        head-page) echo 19865 ;;
    esac
}

binary_of() {
    case "$1" in
        before-*) echo "$BIN_BEFORE" ;;
        prefix-*) echo "$BIN_PREFIX" ;;
        head-*) echo "$BIN_HEAD" ;;
    esac
}

write_config() {
    local variant port file
    variant="$1"
    port="$(port_of "$variant")"
    file="$RUNDIR/$variant.toml"
    {
        # `default_backend` is a bare key of `[server]`, so it has to precede any
        # sub-table: TOML is positional and a later bare key would join the last
        # table opened.
        printf '[server]\nhttp = "127.0.0.1:%s"\ndocument_root = "%s/public"\n' "$port" "$ROOT"
        printf 'default_backend = "app"\n'
        printf '[server.static_files]\nenabled = false\n'
        printf '[backends.app]\nkind = "worker"\ncommand = "%s %s/worker.php"\n' \
            "$PHP_WRAPPER" "$ROOT"
        printf 'workers = %s\nworking_dir = "%s"\nmax_requests = 0\nchecksum = "required"\n' \
            "$WORKERS" "$ROOT"
        # The refusal this measures. `default = "deny"` with no rules refuses every
        # client, which is what makes the 403 free of any backend work.
        printf '[server.access]\ndefault = "deny"\nrules = []\n'
        case "$variant" in
            *-page)
                printf '[server.error_pages]\n"403" = "%s"\n' "$PAGE"
                ;;
        esac
    } >"$file"
}

PID=""
stop_variant() {
    [ -n "$PID" ] && kill "$PID" 2>/dev/null
    [ -n "$PID" ] && wait "$PID" 2>/dev/null
    PID=""
    pkill -f "php.*$ROOT/worker.php" 2>/dev/null
}

wait_port() {
    local port i
    port="$1"
    for i in $(seq 1 100); do
        # A 403 still proves the listener is up, so any HTTP answer is success.
        curl -s -o /dev/null --max-time 1 "http://127.0.0.1:$port$PATH_UNDER_TEST" && return 0
        sleep 0.1
    done
    return 1
}

# The answer has to be the one the arm claims, or the row measures something else.
# This is the check the first version of this script lacked, and its absence is why
# that run could not have detected the mistake it made.
check_shape() {
    local port expect_page body
    port="$1"
    expect_page="$2"
    body="$(curl -s --max-time 10 "http://127.0.0.1:$port$PATH_UNDER_TEST")"
    if [ "$expect_page" = "yes" ]; then
        if ! grep -q PROBE-CONFIGURED-PAGE <<<"$body"; then
            echo "  shape check FAILED: the configured page was not served"
            return 1
        fi
    else
        if grep -q PROBE-CONFIGURED-PAGE <<<"$body"; then
            echo "  shape check FAILED: a page was served where none is configured"
            return 1
        fi
    fi
    return 0
}

run_cell() {
    local variant port round out rps p50 p99 threads
    variant="$1"
    port="$2"
    round="$3"
    threads="$(nproc)"
    [ "$threads" -gt "$CONC" ] && threads="$CONC"
    out="$(wrk -t"$threads" -c"$CONC" -d"$DUR" --latency "http://127.0.0.1:$port$PATH_UNDER_TEST" 2>/dev/null)"
    rps="$(awk '/^Requests\/sec:/{print $2; exit}' <<<"$out")"
    p50="$(awk '/^[[:space:]]+50%/{print $2; exit}' <<<"$out")"
    p99="$(awk '/^[[:space:]]+99%/{print $2; exit}' <<<"$out")"
    if [ -z "$rps" ] || [ -z "$p50" ] || [ -z "$p99" ]; then
        echo "    $variant r$round  FAILED"
        printf '%s\t%s\t%s\t%s\t%s\tFAIL\t?\t?\n' \
            "$variant" "$CONC" "$round" "$PATH_UNDER_TEST" "$variant" >>"$RESULTS"
        return 0
    fi
    printf "    r%-2s %-14s %10s rps  p50 %8s  p99 %8s\n" "$round" "$variant" "$rps" "$p50" "$p99"
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$variant" "$CONC" "$round" "$PATH_UNDER_TEST" "$variant" "$rps" "$p50" "$p99" >>"$RESULTS"
}

trap 'stop_variant' EXIT INT TERM

echo "=============================================================="
echo " interleaved A/B: a server-generated 403"
echo "=============================================================="
echo "  host:        $(nproc) cores"
echo "  path:        $PATH_UNDER_TEST  (refused by [server.access])  status 403"
echo "  concurrency: $CONC   duration: $DUR   rounds: $ROUNDS"
echo "  before $(md5sum "$BIN_BEFORE" | cut -d' ' -f1 | head -c 8)  prefix $(md5sum "$BIN_PREFIX" | cut -d' ' -f1 | head -c 8)  head $(md5sum "$BIN_HEAD" | cut -d' ' -f1 | head -c 8)"
echo

VARIANTS="${VARIANTS:-before-nopage,before-page,prefix-nopage,prefix-page,head-nopage,head-page}"
for v in ${VARIANTS//,/ }; do
    write_config "$v"
done

: >"$RESULTS"
printf 'variant\tconc\tround\tendpoint\tlabel\trps\tp50\tp99\n' >>"$RESULTS"

IFS=',' read -ra VS <<<"$VARIANTS"
N=${#VS[@]}

for round in $(seq 1 "$ROUNDS"); do
    echo "--------------------------------------------------------------"
    echo "ROUND $round of $ROUNDS"
    echo "--------------------------------------------------------------"
    for k in $(seq 0 $((N - 1))); do
        variant="${VS[$(( (k + round - 1) % N ))]}"
        port="$(port_of "$variant")"
        "$(binary_of "$variant")" serve -c "$RUNDIR/$variant.toml" >"$RUNDIR/$variant.log" 2>&1 &
        PID=$!
        expect=no
        case "$variant" in *-page) expect=yes ;; esac
        if ! wait_port "$port" || ! check_shape "$port" "$expect"; then
            echo "  $variant NOT MEASURED:"; tail -8 "$RUNDIR/$variant.log"
            stop_variant
            continue
        fi
        wrk -t"$(nproc)" -c"$WORKERS" -d1s "http://127.0.0.1:$port$PATH_UNDER_TEST" >/dev/null 2>&1
        run_cell "$variant" "$port" "$round"
        stop_variant
        sleep 1
    done
    echo
done

echo "=============================================================="
echo " raw rows: $RESULTS"
echo "=============================================================="
