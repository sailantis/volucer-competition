#!/bin/bash
# Does the error-pages work change the request path? An interleaved A/B of one server.
#
# The question is narrow and so is the design: every variant here is the same
# `volucer worker` arm, same config, same PHP, same worker count, same transport.
# The ONLY thing that differs is which commit the binary was built from. So a
# ratio between two variants is that commit range's cost on the request path and
# nothing else — no transport, no deployment model, no host.
#
#   variant   commit     what it is
#   before    5ceaac3    the feature's parent          (the control)
#   prefix    a2ce0ff    the feature before the fixes  (what the feature cost)
#   head      1961745    the branch head, with the fixes (what the fixes cost)
#
# Two ratios are the whole report:
#
#   prefix / before   what the per-site error-page feature itself cost
#   head  / prefix    what the five review fixes cost
#
# `5ceaac3` is the feature's immediate parent rather than origin/main, because the
# branch also carries two commits that predate this feature (`3081979`, `5ceaac3`).
# Against merge base those would be charged to the error pages; against the feature's
# own parent they cannot be.
#
# And `before` is the control: it shares no code with the other two that they do not
# share with each other, so a round in which it moves too is the host moving.
#
# Why interleave rather than block: this repository has already published a 22%
# "effect" that reversed sign when two binaries were alternated instead of run in
# blocks (hazard 49), and the same trap turned a -3.3% into a different number on
# the worker_pool split. A quick 3-variant sweep is exactly the kind of run where a
# host that drifts over ten minutes would be read as a real effect, so every variant
# is measured inside the same round and the rotation moves which one goes first.
#
# The error-page feature is deliberately NOT exercised by the benchmark endpoint.
# `GET /items` answers 200; the feature adds work to the *error* path (a lookup of
# the site's page map on a failure) and a per-site error-page table built per
# generation. What could leak onto the success path is the per-generation table
# construction, and that is a reload-time cost, not a per-request one — which is
# what this measures: that a success request got no slower.
#
# Usage:
#   bash ab-error-pages.sh
#   ROUNDS=9 CONC=8,16,32 DUR=5s bash ab-error-pages.sh
#   ENDPOINTS=/items bash ab-error-pages.sh
#
# Environment:
#   BIN_BEFORE   binary built from 5ceaac3   (default ~/volucer-perf-before/target/release/volucer)
#   BIN_PREFIX   binary built from a2ce0ff
#   BIN_HEAD     binary built from 1961745 (the branch head)
#   ROOT         the competition checkout (default the script's parent)
#   RUNDIR       scratch + results (default ~/volucer-error-pages-ab)
set -uo pipefail

# The rows are TAB-separated numbers other tools read back. Under a comma-decimal
# locale `printf '%.3f'` writes `1,000` where the reader expects `1.000`, and the
# row silently becomes a different measurement.
export LC_ALL=C
export PATH="$HOME/.cargo/bin:$PATH"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${ROOT:-$(dirname "$SCRIPT_DIR")}"
BIN_BEFORE="${BIN_BEFORE:-$HOME/volucer-perf-before/target/release/volucer}"
BIN_PREFIX="${BIN_PREFIX:-$HOME/volucer-perf-prefix/target/release/volucer}"
BIN_HEAD="${BIN_HEAD:-$HOME/volucer-perf-after/target/release/volucer}"
RUNDIR="${RUNDIR:-$HOME/volucer-error-pages-ab}"
VARIANTS="${VARIANTS:-before,prefix,head}"
CONC="${CONC:-8,16,32}"
DUR="${DUR:-5s}"
ROUNDS="${ROUNDS:-5}"
ENDPOINTS="${ENDPOINTS:-/,/items}"
WORKERS="${WORKERS:-12}"
PORT_BASE="${PORT_BASE:-19800}"
WARMUP="${WARMUP:-2s}"
RESULTS="$RUNDIR/ab-rps.tsv"

fail() { echo "FAILED: $*" >&2; exit 1; }

# --- one PHP wrapper for every variant ---------------------------------------
# Spelled out rather than inherited, so the interpreter flags cannot differ
# between arms: opcache on, timestamps not validated (the worker boots once and
# nothing recycles), xdebug off, one memory limit.
PHP="$(command -v php)" || fail "php is not installed"
PHP_WORKER_WRAPPER="$RUNDIR/php-worker"
mkdir -p "$RUNDIR"
cat >"$PHP_WORKER_WRAPPER" <<WRAPPER
#!/bin/sh
exec $PHP -d opcache.enable_cli=1 -d opcache.validate_timestamps=0 \\
    -d xdebug.mode=off -d memory_limit=512M "\$@"
WRAPPER
chmod +x "$PHP_WORKER_WRAPPER"

# --- variant -> index, binary, port ------------------------------------------
variant_index() {
    local i=0 v
    for v in ${VARIANTS//,/ }; do
        [ "$v" = "$1" ] && { echo "$i"; return 0; }
        i=$((i + 1))
    done
    echo "-1"
}

port_of() { echo $((PORT_BASE + $(variant_index "$1"))); }

binary_of() {
    case "$1" in
        before) echo "$BIN_BEFORE" ;;
        prefix) echo "$BIN_PREFIX" ;;
        head) echo "$BIN_HEAD" ;;
        *) echo "$1" ;;
    esac
}

label_of() {
    case "$1" in
        before) echo "volucer worker (feature's parent, 5ceaac3)" ;;
        prefix) echo "volucer worker (feature, pre-fix a2ce0ff)" ;;
        head) echo "volucer worker (branch head 1961745, fixed)" ;;
        *) echo "$1" ;;
    esac
}

# Every arm gets the same config, byte for byte. That is the point of this script:
# a config diff between arms would be a second variable.
#
# Stamped from `conf/volucer-pipe.toml.template` rather than inlined, so it cannot
# drift from the shape the published arms use. Two of its values matter here:
#
#   static_files.enabled = false   the layer sits on the request path ahead of
#                                  dispatch, and a page that names no file would
#                                  pay that `spawn_blocking` hop. Every arm here
#                                  has it off, so it is held constant — and it is
#                                  held OFF rather than ON because that is what the
#                                  published numbers were measured with.
#   workers = 12                   one per core of this host, matching the sweep.
write_config() {
    local variant="$1" port file
    port="$(port_of "$variant")"
    file="$RUNDIR/$variant.toml"
    sed -e "s#{{PORT}}#$port#g" \
        -e "s#{{ROOT}}#$ROOT#g" \
        -e "s#{{PHP}}#$PHP_WORKER_WRAPPER#g" \
        -e "s#{{WORKERS}}#$WORKERS#g" \
        "$ROOT/conf/volucer-pipe.toml.template" >"$file"
    # `checksum` is the one key the template leaves out and every variant must spell
    # the same, so it is appended rather than inherited.
    printf '\n# Appended by ab-error-pages.sh so every arm spells it identically.\nchecksum = "required"\n' >>"$file"
}

# --- process control ---------------------------------------------------------
PID=""

stop_variant() {
    [ -n "$PID" ] && kill "$PID" 2>/dev/null
    [ -n "$PID" ] && wait "$PID" 2>/dev/null
    PID=""
}

# The warm arm's children are `php .../worker.php`, so the worker script path is
# what to match after a failed stop. `-ww` is load-bearing: without it the argv is
# truncated to the terminal width and the path is lost.
guard_variant() {
    pkill -f "php.*$ROOT/worker.php" 2>/dev/null
    return 0
}

start_variant() {
    local variant="$1" port
    port="$(port_of "$variant")"
    "$(binary_of "$variant")" serve -c "$RUNDIR/$variant.toml" \
        >"$RUNDIR/$variant.log" 2>&1 &
    PID=$!
}

wait_port() {
    local port="$1" i
    for i in $(seq 1 100); do
        curl -s -o /dev/null --max-time 1 "http://127.0.0.1:$port/items" && return 0
        sleep 0.1
    done
    return 1
}

# Answering 200 is not enough: an arm that serves the wrong page measures the
# wrong application, and this repository has already published a number for an
# nginx arm that was serving the front controller's SOURCE with a happy 200.
check_page() {
    local port="$1" path="$2" marker="$3" body
    body="$(curl -sS --max-time 20 "http://127.0.0.1:$port$path" 2>/dev/null)"
    case "$body" in
        *"$marker"*) return 0 ;;
    esac
    echo "  sanity FAILED $path: '$marker' is missing (${#body} bytes)"
    return 1
}

sanity() {
    local port="$1"
    check_page "$port" "/items" "Benchmark Item" || return 1
    check_page "$port" "/" "Azera" || return 1
    return 0
}

check_ports_free() {
    local v port
    for v in ${VARIANTS//,/ }; do
        port="$(port_of "$v")"
        if curl -s -o /dev/null --max-time 1 "http://127.0.0.1:$port/" 2>/dev/null; then
            fail "port $port (for $v) is already answering; stop whatever holds it"
        fi
    done
}

# --- one measured cell -------------------------------------------------------
run_cell() {
    local variant="$1" port="$2" ep="$3" conc="$4" round="$5" label="$6"
    local out rps p50 p99 threads
    # Threads are the core count, clamped to the connection count: one generator
    # thread per connection would oversubscribe a 12-core host and bias every CPU
    # figure against the busier server.
    threads="$(nproc)"
    [ "$threads" -gt "$conc" ] && threads="$conc"
    out="$(wrk -t"$threads" -c"$conc" -d"$DUR" --latency "http://127.0.0.1:$port$ep" 2>/dev/null)"
    rps="$(awk '/^Requests\/sec:/{print $2; exit}' <<<"$out")"
    p50="$(awk '/^[[:space:]]+50%/{print $2; exit}' <<<"$out")"
    p99="$(awk '/^[[:space:]]+99%/{print $2; exit}' <<<"$out")"
    if [ -z "$rps" ] || [ -z "$p50" ] || [ -z "$p99" ]; then
        echo "    $ep conc $conc  FAILED (incomplete wrk output)"
        printf '%s\t%s\t%s\t%s\t%s\tFAIL\t?\t?\n' \
            "$variant" "$conc" "$round" "$ep" "$label" >>"$RESULTS"
        return 0
    fi
    printf "    r%-2s %-7s conc %3s  %10s rps  p50 %8s  p99 %8s\n" \
        "$round" "$ep" "$conc" "$rps" "$p50" "$p99"
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$variant" "$conc" "$round" "$ep" "$label" "$rps" "$p50" "$p99" >>"$RESULTS"
}

# --- identity of what is being measured --------------------------------------
identity() {
    local bin="$1" rev="$2" path sum
    path="$(binary_of "$bin")"
    [ -x "$path" ] || fail "variant $bin needs a binary at $path"
    sum="$(md5sum "$path" | cut -d' ' -f1)"
    echo "  $(printf '%-7s' "$bin") $sum  $($path version 2>/dev/null | head -1)  [$rev]"
}

# --- preflight ---------------------------------------------------------------
trap 'stop_variant' EXIT INT TERM

echo "=============================================================="
echo " interleaved A/B: does the error-pages work cost anything?"
echo "=============================================================="
echo "  host:        $(nproc) cores, $(awk '/MemTotal/ {printf "%d", $2/1024}' /proc/meminfo) MB"
echo "  php:         $(php -v | head -1)"
echo "  variants:    $VARIANTS"
echo "  rotation:    round r starts at variant r mod $(awk -F, '{print NF}' <<<"$VARIANTS")"
echo "  endpoints:   $ENDPOINTS"
echo "  concurrency: $CONC   duration: $DUR   rounds: $ROUNDS   workers: $WORKERS"
echo

identity before 5ceaac3
identity prefix a2ce0ff
identity head 1961745
echo

for v in ${VARIANTS//,/ }; do
    write_config "$v"
    echo "  $v -> $RUNDIR/$v.toml  port $(port_of "$v")"
done
echo

# Before the results file is truncated, so a run that refuses to start leaves the
# previous one's rows intact rather than emptying the file it is about to fail to fill.
check_ports_free

: >"$RESULTS"
printf 'variant\tconc\tround\tendpoint\tlabel\trps\tp50\tp99\n' >>"$RESULTS"

IFS=',' read -ra VS <<<"$VARIANTS"
N=${#VS[@]}
IFS=',' read -ra CS <<<"$CONC"
IFS=',' read -ra EPS <<<"$ENDPOINTS"

for round in $(seq 1 "$ROUNDS"); do
    echo "--------------------------------------------------------------"
    echo "ROUND $round of $ROUNDS"
    echo "--------------------------------------------------------------"
    for k in $(seq 0 $((N - 1))); do
        variant="${VS[$(( (k + round - 1) % N ))]}"
        port="$(port_of "$variant")"
        echo "  [$variant] starting on port $port"
        start_variant "$variant"
        if ! wait_port "$port" || ! sanity "$port"; then
            echo "  $variant NOT MEASURED this round:"; tail -12 "$RUNDIR/$variant.log" 2>/dev/null
            stop_variant
            guard_variant
            continue
        fi
        # One warm-up per variant-round, not per cell: the pool reaches steady state
        # once, and paying for it six times would be most of the run.
        wrk -t"$(nproc)" -c"$WORKERS" -d"$WARMUP" "http://127.0.0.1:$port/items" >/dev/null 2>&1
        for ep in "${EPS[@]}"; do
            for conc in "${CS[@]}"; do
                run_cell "$variant" "$port" "$ep" "$conc" "$round" "$(label_of "$variant")"
            done
        done
        stop_variant
        guard_variant
    done
    echo
done

echo "=============================================================="
echo " raw rows: $RESULTS"
echo " $(wc -l <"$RESULTS") lines"
echo "=============================================================="
awk -F'\t' 'NR>1 && $6!="FAIL"{n++} END{print "  measured cells: " n+0}' "$RESULTS"
awk -F'\t' 'NR>1 && $6=="FAIL"{n++} END{print "  failed cells:   " n+0}' "$RESULTS"
