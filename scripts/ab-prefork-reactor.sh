#!/bin/bash
# Three-way interleaved A/B: does the `embedded_prefork` reactor setting change `/items-fast`?
#
# The published 20-arm grid measured `volucer-embedded-prefork` with a binary built
# from `2f97ff2c` (the inline reactor, working tree modified) while its config carried
# no `reactor` key. That commit was reverted afterwards (`0acf895`), so the three
# configurations that exist are:
#
#   reverted      `0acf895` - the reactor choice does not exist in the binary. Every
#                 worker runs the two-thread layout (an HTTP runtime thread plus an
#                 interpreter lane), and `reactor = ...` is refused as an unknown
#                 field - which this script proves before it measures anything.
#   rc5-inline    `v0.10.0-rc.5` with `reactor = "inline"` - one thread per worker: the
#                 runtime is driven from inside `take_request` while PHP waits.
#   rc5-threaded  `v0.10.0-rc.5` with `reactor = "threaded"` - runtime thread and lane
#                 thread, the same layout `reverted` has.
#
# Two comparisons come out of the one run:
#
#   rc5-inline vs rc5-threaded   the same binary, one config key changed. This is the
#                                only clean measurement of the setting itself.
#   reverted   vs rc5-threaded   the same layout from two revisions (the revert is
#                                `rc.5` with `08e0d98`/`2f97ff2c` undone). A gap here
#                                would mean the revert changed more than the layout.
#
# Everything else is held at the published `volucer-embedded-prefork` shape:
# `processes = 10`, `mode = "worker"`, the committed `embedded-worker.php`, opcache on
# with tracing JIT, static files off, wrk on the client host.
#
# `ENDPOINTS` is a comma-separated list; every listed route is measured for every
# concurrency inside the same arm-round. The default is the single `/items-fast`
# route the first run used; the route sweep passes the whole application surface.
#
# `RESEED=1` runs `seed.php` before each arm is started, so a route that writes to
# the database (the feature demos insert one sentinel row) starts from the same
# 1,000-row database in every arm-round. Without it the row count and therefore the
# `/items` page bodies drift between arms.
#
# The order is interleaved and rotated: round r starts at arm (r-1) mod N, so a drift
# over the run lands on every arm equally often. Each arm is started fresh each round
# and stopped afterwards, exactly like `matrix.sh`'s interleaved order, so the cells
# pay and lose the same startup per round.
#
# Usage:
#   BIN_REVERTED=... BIN_RC5=... bash scripts/ab-prefork-reactor.sh
#
# Environment:
#   BIN_REVERTED   binary built from `0acf895`   [~/volucer-ab/reverted/target/release/volucer]
#   BIN_RC5        binary built from rc.5       [~/volucer-ab/rc5/target/release/volucer]
#   MODULE         NTS PHP module                [~/volucer-php-plugin/nts/libvolucer_php.so]
#   ROOT           volucer-competition checkout  [script's parent directory]
#   RUNDIR         configs, logs, rows           [~/ab-prefork-reactor]
#   ARMS           arms to measure               [reverted rc5-inline rc5-threaded]
#   ENDPOINT       single page measured          [/items-fast]
#   ENDPOINTS      comma-separated routes        [$ENDPOINT]
#   RESEED         1: reseed the database before each arm start [0]
#   CONC           concurrency levels            [64,128,256,384]
#   DUR            wrk duration per cell         [10s]
#   WARMUP         unmeasured load before a cell [2s]
#   ROUNDS         repeats per arm/conc cell     [5]
#   THREADS        wrk threads, fixed            [12]
#   PROCESSES      forked prefork workers        [10]
#   PORT_BASE      first port used               [18700]
#   CLIENT_SSH     ssh target running wrk        [root@192.168.9.139]
#   CLIENT_TARGET_HOST  address the client uses  [192.168.9.138]
set -uo pipefail

# TAB-separated numbers are read back by other tools; under a comma-decimal locale
# `printf '%.3f'` writes `1,000` and the row becomes a different measurement.
export LC_ALL=C

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${ROOT:-$(dirname "$SCRIPT_DIR")}"
BIN_REVERTED="${BIN_REVERTED:-$HOME/volucer-ab/reverted/target/release/volucer}"
BIN_RC5="${BIN_RC5:-$HOME/volucer-ab/rc5/target/release/volucer}"
MODULE="${MODULE:-$HOME/volucer-php-plugin/nts/libvolucer_php.so}"
RUNDIR="${RUNDIR:-$HOME/ab-prefork-reactor}"
ENDPOINT="${ENDPOINT:-/items-fast}"
ENDPOINTS="${ENDPOINTS:-$ENDPOINT}"
RESEED="${RESEED:-0}"
CONC="${CONC:-64,128,256,384}"
DUR="${DUR:-10s}"
WARMUP="${WARMUP:-2s}"
ROUNDS="${ROUNDS:-5}"
THREADS="${THREADS:-12}"
PROCESSES="${PROCESSES:-10}"
PORT_BASE="${PORT_BASE:-18700}"
CLIENT_SSH="${CLIENT_SSH:-root@192.168.9.139}"
CLIENT_TARGET_HOST="${CLIENT_TARGET_HOST:-192.168.9.138}"

ARMS="${ARMS:-reverted rc5-inline rc5-threaded}"

PHP="$(command -v php || true)"
fail() {
    echo "FATAL: $*" >&2
    exit 1
}

needs_arm() { # arm
    case " $ARMS " in
        *" $1 "*) return 0 ;;
        *) return 1 ;;
    esac
}

needs_arm reverted && {
    [ -x "$BIN_REVERTED" ] || fail "no reverted binary at $BIN_REVERTED (set BIN_REVERTED)"
}
[ -x "$BIN_RC5" ] || fail "no rc.5 binary at $BIN_RC5 (set BIN_RC5)"
[ -f "$MODULE" ] || fail "no NTS PHP module at $MODULE (set MODULE)"
[ -f "$ROOT/composer.json" ] || fail "no checkout at $ROOT (set ROOT)"
[ -d "$ROOT/vendor" ] || fail "$ROOT/vendor is missing - run: composer install"
[ -f "$ROOT/data/bench.sqlite" ] || fail "$ROOT/data/bench.sqlite is missing - run: php seed.php"
[ -n "$PHP" ] || fail "no php on PATH"
ssh -o BatchMode=yes -o ConnectTimeout=10 "$CLIENT_SSH" 'command -v wrk >/dev/null' \
    || fail "no wrk on the client host '$CLIENT_SSH' (or ssh to it failed)"

mkdir -p "$RUNDIR/cfg" "$RUNDIR/log"
CFG="$RUNDIR/cfg"
LOG="$RUNDIR/log"
RESULTS="$RUNDIR/ab.tsv"
MEMFILE="$RUNDIR/memory.tsv"
META="$RUNDIR/meta.txt"

bin_of() {
    case "$1" in
        reverted) echo "$BIN_REVERTED" ;;
        *) echo "$BIN_RC5" ;;
    esac
}

port_of() {
    case "$1" in
        reverted) echo $((PORT_BASE + 0)) ;;
        rc5-inline) echo $((PORT_BASE + 1)) ;;
        rc5-threaded) echo $((PORT_BASE + 2)) ;;
    esac
}

# The `reactor` line each arm's config carries, and the phrase its server log has to
# prove. `reverted` has no such key: the config writer emits nothing for it, and the
# probe below checks that the binary refuses one.
reactor_key_of() {
    case "$1" in
        rc5-inline) echo 'reactor = "inline"' ;;
        rc5-threaded) echo 'reactor = "threaded"' ;;
        *) echo "" ;;
    esac
}

log_marker_of() {
    case "$1" in
        rc5-inline) echo "embedded prefork interpreter adopted (inline reactor)" ;;
        rc5-threaded) echo "embedded prefork interpreter adopted (threaded reactor)" ;;
        *) echo "embedded prefork interpreter adopted" ;;
    esac
}

cfg_of() { echo "$CFG/$1.toml"; }

write_config() {
    local arm="$1" port
    port="$(port_of "$arm")"
    local reactor_line ini_log
    reactor_line="$(reactor_key_of "$arm")"
    ini_log="$LOG/$arm-ini.log"
    rm -f "$ini_log"
    cat > "$(cfg_of "$arm")" <<EOF
# volucer \`embedded_prefork\`: NTS interpreter, forked workers, no hop.
# Written by scripts/ab-prefork-reactor.sh; the arms differ only in the binary and
# the \`reactor\` key (absent, inline, threaded).
[server]
default_backend = "app"

http = "0.0.0.0:$port"
document_root = "$ROOT/public"

[server.static_files]
enabled = false

[backends.app]
kind = "embedded_prefork"
module = "$MODULE"
request_timeout = "30s"
processes = $PROCESSES
$reactor_line
mode = "worker"
entrypoint = "$ROOT/embedded-worker.php"

ini = '''
opcache.enable=1
opcache.validate_timestamps=0
opcache.jit=tracing
opcache.jit_buffer_size=64M
memory_limit=512M
date.timezone=UTC
display_errors=0
error_log=$ini_log
'''
EOF
}

# ---------------------------------------------------------------------------
# Process-tree helpers: every volucer prefork arm is one manager plus $PROCESSES
# forked workers, and the workers are children of the manager.
# ---------------------------------------------------------------------------
ROOTS=()
tree_pids() {
    [ "$#" -gt 0 ] || return 0
    ps -eo pid=,ppid= 2>/dev/null | awk -v roots="$*" '
        { pid[NR] = $1; ppid[NR] = $2; n = NR }
        END {
            k = split(roots, r, " ")
            for (j = 1; j <= k; j++) if (r[j] != "") sel[r[j]] = 1
            changed = 1
            while (changed) {
                changed = 0
                for (i = 1; i <= n; i++) {
                    if (sel[pid[i]] || pid[i] == "") continue
                    if (sel[ppid[i]]) { sel[pid[i]] = 1; changed = 1 }
                }
            }
            for (i = 1; i <= n; i++) if (sel[pid[i]]) print pid[i]
        }'
}

start_arm() { # arm
    local arm="$1" log="$LOG/$1.log"
    : > "$log"
    "$(bin_of "$arm")" serve -c "$(cfg_of "$arm")" >> "$log" 2>&1 &
    ROOTS+=("$!")
}

stop_arm() {
    local ids p i alive
    [ "${#ROOTS[@]}" -gt 0 ] || return 0
    # Collect the tree before signalling: a child re-parented to init after its parent
    # dies has no PPID link back to this arm any more.
    ids="$(tree_pids "${ROOTS[@]}")"
    for p in $ids; do kill -TERM "$p" 2>/dev/null; done
    for i in $(seq 1 60); do
        alive=0
        for p in $ids; do kill -0 "$p" 2>/dev/null && alive=1; done
        [ "$alive" = "0" ] && break
        sleep 0.25
    done
    for p in $ids; do kill -0 "$p" 2>/dev/null && kill -KILL "$p" 2>/dev/null; done
    sleep 0.4
    ROOTS=()
    # The process being gone is not the same as its listener being gone; a lingering
    # socket costs the next arm's start.
    for i in $(seq 1 60); do
        local bound
        bound="$(ss -ltn 2>/dev/null | awk -v base="$PORT_BASE" -v end="$((PORT_BASE + 3))" '
            NR > 1 { port = $4; sub(/.*:/, "", port); if (port >= base && port < end) n++ }
            END { print n + 0 }')"
        [ "$bound" = "0" ] && return 0
        sleep 0.25
    done
    echo "  LISTENERS: a benchmark port is still bound after teardown (base $PORT_BASE)" \
        | tee -a "$META" >&2
}

wait_ready() { # arm
    local arm="$1" code path="${ENDPOINTS%%,*}"
    for _ in $(seq 1 240); do
        code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 \
            "http://127.0.0.1:$(port_of "$arm")$path" 2>/dev/null)"
        [ "$code" = "200" ] && return 0
        sleep 0.25
    done
    return 1
}

# What the body of a route must contain for a 200 to be evidence it rendered the
# route asked for, rather than a front controller fallback or a PHP source file.
marker_of() { # path
    case "$1" in
        /) echo "Welcome" ;;
        /features) echo "Features" ;;
        /echo) echo "bench" ;;
        /items|/items-fast|/items/1|/items-qb|/items-qb/1) echo "Benchmark Item" ;;
        /api/items|/api/items-fast|/api/items/1) echo "Benchmark Item" ;;
        /features/aop) echo '"feature":"AOP #[Transactional]"' ;;
        /features/cache) echo '"feature":"AOP #[Cache]"' ;;
        /features/log) echo '"feature":"AOP #[Log]"' ;;
        /features/db-events) echo '"feature":"Db Events"' ;;
        /features/validation) echo '"feature":"Validation"' ;;
        /features/config) echo '"feature":"Config"' ;;
        /features/request-scoped) echo '"feature":"RequestScoped"' ;;
        /features/pipeline) echo '"feature":"AOP Pipeline (direct)"' ;;
        /features/events) echo '"feature":"PSR-14 Events"' ;;
        /features/security) echo '"feature":"Security (Hasher + CSRF)"' ;;
        /features/rate-limit) echo '"feature":"RateLimiter"' ;;
        *) echo "" ;;
    esac
}

sanity_page() { # arm path
    local arm="$1" path="$2" body marker
    marker="$(marker_of "$path")"
    body="$(curl -sS --max-time 30 "http://127.0.0.1:$(port_of "$arm")$path" 2>/dev/null)"
    if [ "$path" = "/echo" ]; then
        if [ "$body" = "bench" ]; then return 0; fi
        echo "  sanity FAILED $path: body is not the echo token (${#body} bytes)" >&2
        return 1
    fi
    case "$body" in
        *"$marker"*) return 0 ;;
        "") echo "  sanity FAILED $path: empty body" >&2 ;;
        *) echo "  sanity FAILED $path: 200 but no '$marker' (${#body} bytes)" >&2 ;;
    esac
    return 1
}

# The server's own log has to say which layout it actually started, or the arm is
# measuring a shape nobody can name. `volucer check` proves the config parsed; this
# proves the running worker took that branch.
assert_reactor_live() { # arm
    local arm="$1" log="$LOG/$1.log" want got
    want="$(log_marker_of "$arm")"
    got="$(grep -cF "$want" "$log" 2>/dev/null || true)"
    got="${got:-0}"
    if [ "$got" -lt 1 ]; then
        echo "  reactor check [$arm]: FAILED - log lacks '$want'" | tee -a "$META" >&2
        tail -8 "$log" | sed 's/^/    /' >&2
        return 1
    fi
    if [ "$arm" = "reverted" ]; then
        # The reverted binary has no reactor concept; a log line naming one would mean
        # the binary is not the one this arm claims. Matched with the parentheses the
        # other arms' marker carries, so the run's own config path cannot trip it.
        if grep -qE "adopted \((inline|threaded) reactor\)" "$log" 2>/dev/null; then
            echo "  reactor check [reverted]: FAILED - the reverted binary logged a reactor" \
                | tee -a "$META" >&2
            return 1
        fi
    fi
    echo "  reactor check [$arm]: live, $got worker(s) logged '$want'"
    return 0
}

# Threads and memory over the whole arm tree, sampled between the boot and the first
# cell. `inline` claims one thread per worker, `threaded` and `reverted` two, so the
# count is the cheapest proof that the layout under test is the one that ran.
sample_tree() { # arm round
    local arm="$1" round="$2" pids p n threads=0 pss=0 rss=0 s r workers threads_per_worker
    pids="$(tree_pids "${ROOTS[@]}")"
    n=0
    for p in $pids; do
        n=$((n + 1))
        s="$(awk '/^Threads:/{print $2; exit}' "/proc/$p/status" 2>/dev/null)"
        threads=$((threads + ${s:-0}))
        s="$(awk '/^Pss:/{print $2; exit}' "/proc/$p/smaps_rollup" 2>/dev/null)"
        r="$(awk '/^VmRSS:/{print $2; exit}' "/proc/$p/status" 2>/dev/null)"
        pss=$((pss + ${s:-0}))
        rss=$((rss + ${r:-0}))
    done
    # The tree is one manager plus $PROCESSES forked workers; the per-worker average
    # is over the workers, since the manager's own threads would flatten the figure.
    workers="$PROCESSES"
    threads_per_worker="$(awk -v t="$threads" -v w="$workers" 'BEGIN{printf "%.1f", t/w}')"
    printf '%s\t%s\t%s\t%s\t%s\t%.1f\t%.1f\n' \
        "$arm" "$round" "$n" "$threads" "$threads_per_worker" \
        "$(awk -v k="$pss" 'BEGIN{printf "%.1f", k/1024}')" \
        "$(awk -v k="$rss" 'BEGIN{printf "%.1f", k/1024}')" >> "$MEMFILE"
    echo "$threads"
}

run_wrk() { # outfile, wrk args...
    local out="$1"; shift
    ssh -o BatchMode=yes -o ConnectTimeout=10 "$CLIENT_SSH" \
        "wrk $(printf '%q ' "$@")" >"$out" 2>&1 \
        || printf 'client ssh failed (exit %s)\n' "$?" >>"$out"
}

run_cell() { # arm conc round path
    local arm="$1" conc="$2" round="$3" path="$4"
    local slug; slug="$(echo "$path" | sed 's|^/||; s|/|_|g')"
    [ -n "$slug" ] || slug="root"
    local out="$LOG/wrk-$arm-c$conc-r$round-$slug.txt"
    local threads="$THREADS"
    [ "$threads" -gt "$conc" ] && threads="$conc"
    local rps served p50 p99 errs attempt
    for attempt in 1 2 3; do
        run_wrk "$out" -t"$threads" -c"$conc" -d"$DUR" --latency \
            "http://$CLIENT_TARGET_HOST:$(port_of "$arm")$path"
        rps="$(awk '/^Requests\/sec:/{print $2; exit}' "$out")"
        served="$(awk '/^[[:space:]]*[0-9]+ requests in/{print $1; exit}' "$out")"
        [ -n "$served" ] && [ "$served" = "0" ] || break
        printf '    %-24s %-13s c=%-3s r=%s  0 requests, retry %s/3\n' \
            "$path" "$arm" "$conc" "$round" "$attempt" | tee -a "$META"
        sleep 3
    done
    errs="$(grep -cE 'Non-2xx or 3xx responses|Socket errors' "$out" 2>/dev/null || true)"
    errs="${errs:-0}"
    p50="$(awk '/^[[:space:]]+50%/{print $2; exit}' "$out")"
    p99="$(awk '/^[[:space:]]+99%/{print $2; exit}' "$out")"
    if [ -z "$rps" ] || [ -z "$p50" ] || [ -z "$p99" ] || [ "${served:-0}" = "0" ]; then
        printf '%s\t%s\t%s\t%s\tFAIL\t?\t?\t%s\n' "$path" "$arm" "$conc" "$round" "$errs" >> "$RESULTS"
        printf '    %-24s %-13s c=%-3s r=%s  FAILED (served=%s errs=%s)\n' \
            "$path" "$arm" "$conc" "$round" "${served:-?}" "$errs"
        return 0
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$path" "$arm" "$conc" "$round" "$rps" "$p50" "$p99" "$errs" >> "$RESULTS"
    printf '    %-24s %-13s c=%-3s r=%s  %10s rps  p50 %8s  p99 %8s\n' \
        "$path" "$arm" "$conc" "$round" "$rps" "$p50" "$p99"
}

# ---------------------------------------------------------------------------
# Preflight: the three arms have to be three different things, and each binary has
# to be the revision it is named after.
# ---------------------------------------------------------------------------
checkout_of() { # arm
    (cd "$(dirname "$(bin_of "$1")")/../.." 2>/dev/null && pwd)
}
ref_of() { # arm
    local dir
    dir="$(checkout_of "$1")"
    if [ -n "$dir" ] && [ -e "$dir/.git" ]; then
        local ref dirty
        ref="$(git -C "$dir" rev-parse --short HEAD 2>/dev/null)"
        dirty="$(git -C "$dir" status --porcelain 2>/dev/null | head -1)"
        [ -n "$ref" ] && { [ -n "$dirty" ] && echo "$ref (working tree modified)" || echo "$ref"; return 0; }
    fi
    echo "(untraceable)"
}

: > "$RESULTS"
: > "$MEMFILE"

for arm in $ARMS; do
    write_config "$arm"
done

# The rc.5 binary must accept `reactor`, and the reverted binary must refuse it. If it
# does not, it is not the reverted build and the 'no reactor setting' arm is really a
# rc.5 arm. The probe config is one written arm's config with the key inserted.
probe_cfg="$CFG/probe-reactor-key.toml"
first_arm="$(printf '%s\n' $ARMS | head -1)"
sed -e '/^reactor = /d' -e 's/^mode = "worker"$/reactor = "threaded"\nmode = "worker"/' \
    "$(cfg_of "$first_arm")" > "$probe_cfg"
if needs_arm reverted; then
    if "$BIN_REVERTED" check -c "$probe_cfg" >/dev/null 2>&1; then
        fail "$BIN_REVERTED accepted 'reactor = \"threaded\"', so it is not the reverted build (set BIN_REVERTED to a binary built from 0acf895)"
    fi
fi
if ! "$BIN_RC5" check -c "$probe_cfg" >/dev/null 2>&1; then
    fail "$BIN_RC5 refused 'reactor = \"threaded\"', so it is not a rc.4/rc.5 build with the reactor setting (set BIN_RC5)"
fi

{
    echo "=== embedded_prefork reactor A/B ($ENDPOINTS) ==="
    echo "  host:        $(nproc) cores, $(awk '/MemTotal/ {printf "%d", $2/1024}' /proc/meminfo) MB"
    echo "  kernel:      $(uname -sr)"
    echo "  php:         $($PHP -v | head -1)"
    echo "  module:      $MODULE ($(md5sum "$MODULE" | cut -d' ' -f1))"
    for arm in $ARMS; do
        echo "  arm $arm: binary $(md5sum "$(bin_of "$arm")" | cut -d' ' -f1) check=$(checkout_of "$arm") ref=$(ref_of "$arm") version=$("$(bin_of "$arm")" version 2>/dev/null | head -1)"
        key="$(reactor_key_of "$arm")"
        echo "    reactor key: ${key:-(absent)}"
    done
    echo "  app:         $ROOT"
    echo "  app ref:     $(cd "$ROOT" && git rev-parse --short HEAD 2>/dev/null || echo '(no git)')"
    echo "  endpoints:   $ENDPOINTS"
    echo "  reseed:      $([ "$RESEED" = "1" ] && echo "seed.php before every arm start" || echo "off")"
    echo "  concurrency: $CONC   wrk threads: $THREADS   duration: $DUR   rounds: $ROUNDS   warmup: $WARMUP"
    echo "  workers:     $PROCESSES forked workers (mode = worker), static files off, opcache on, JIT tracing"
    echo "  client:      remote via '$CLIENT_SSH', load reaches this host at $CLIENT_TARGET_HOST"
    echo "  order:       interleaved (rotated by round)"
} | tee "$META"

# `volucer check` has to describe each arm as the shape its name claims, and to be
# silent about a reactor on the reverted binary.
for arm in $ARMS; do
    out="$("$(bin_of "$arm")" check -c "$(cfg_of "$arm")" 2>&1)" || {
        echo "$out" | sed 's/^/    /' >&2
        fail "volucer check failed for arm $arm"
    }
    case "$out" in
        *"app: embedded-prefork (default)"*) ;;
        *) echo "$out" | sed 's/^/    /' >&2; fail "arm $arm: default backend is not embedded-prefork" ;;
    esac
    case "$out" in
        *"processes:         $PROCESSES forked worker(s)"*) ;;
        *) echo "$out" | grep -i processes: | sed 's/^/    /' >&2; fail "arm $arm: check does not report $PROCESSES forked workers" ;;
    esac
    case "$arm" in
        rc5-inline)
            printf '%s\n' "$out" | grep -qE 'reactor: +inline' || {
                printf '%s\n' "$out" | grep -i 'reactor' | sed 's/^/    /' >&2
                fail "arm $arm: check does not report the inline reactor"
            }
            ;;
        rc5-threaded)
            printf '%s\n' "$out" | grep -qE 'reactor: +threaded' || {
                printf '%s\n' "$out" | grep -i 'reactor' | sed 's/^/    /' >&2
                fail "arm $arm: check does not report the threaded reactor"
            }
            ;;
        reverted)
            # Matched on the label `reactor:` rather than the bare word, which also
            # occurs in this run's own config path.
            if printf '%s\n' "$out" | grep -qE 'reactor:'; then
                printf '%s\n' "$out" | grep -E 'reactor:' | sed 's/^/    /' >&2
                fail "arm reverted: check reports a reactor on the reverted binary"
            fi
            ;;
    esac
    echo "  check [$arm]: ok" | tee -a "$META"
done

# Nothing from a previous run may answer on a port this run is about to measure.
for arm in $ARMS; do
    port="$(port_of "$arm")"
    if curl -s -o /dev/null -m 1 "http://127.0.0.1:$port/" 2>/dev/null; then
        fail "something already answers on port $port (arm $arm); see: ss -ltnp"
    fi
done

printf 'path\tarm\tconc\tround\trps\tp50\tp99\terrors\n' >> "$RESULTS"
printf 'arm\tround\tpids\tthreads\tthreads_per_worker\tpss_mb\trss_mb\n' >> "$MEMFILE"

cleanup() { stop_arm; }
trap cleanup EXIT

IFS=',' read -ra CS <<<"$CONC"
IFS=',' read -ra EPS <<<"$ENDPOINTS"
IFS=' ' read -ra AS <<<"$ARMS"
N=${#AS[@]}

# Reseeding before an arm starts, not per route: a route that inserts the sentinel
# row (the feature demos do) must not change the row count the `/items` routes see
# part-way through an arm's sweep, and it must not differ between arms either.
reseed_db() {
    [ "$RESEED" = "1" ] || return 0
    local out
    out="$("$PHP" "$ROOT/seed.php" 2>&1)" || {
        echo "$out" | sed 's/^/    /' >&2
        fail "seed.php failed; RESEED=1 cannot reset the database"
    }
    echo "  reseeded: $(echo "$out" | tail -1)"
}

for round in $(seq 1 "$ROUNDS"); do
    echo
    echo "=============================================================="
    echo " ROUND $round of $ROUNDS (interleaved, $N arms, rotating)"
    echo "=============================================================="
    for k in $(seq 0 $((N - 1))); do
        arm="${AS[$(( (k + round - 1) % N ))]}"
        echo "--------------------------------------------------------------"
        echo " $arm  round=$round"
        echo "--------------------------------------------------------------"
        reseed_db
        start_arm "$arm"
        if ! wait_ready "$arm" || ! assert_reactor_live "$arm"; then
            echo "  $arm NOT MEASURED this round:" | tee -a "$META"
            tail -12 "$LOG/$arm.log" 2>/dev/null | sed 's/^/    /'
            stop_arm
            continue
        fi
        # Every route is proved to render before the first measurement: a cell whose
        # route 404s or returns the wrong body would otherwise record a throughput
        # number for a page nobody asked for.
        bad=0
        for path in "${EPS[@]}"; do
            if ! sanity_page "$arm" "$path"; then
                bad=1
                break
            fi
        done
        if [ "$bad" = "1" ]; then
            echo "  $arm NOT MEASURED this round: route sanity failed" | tee -a "$META"
            stop_arm
            continue
        fi
        threads="$(sample_tree "$arm" "$round")"
        echo "  tree: $threads thread(s) over $(tree_pids "${ROOTS[@]}" | wc -w) process(es)"
        for path in "${EPS[@]}"; do
            # One warm-up per route-arm-round, not per cell: the pool is already warm
            # and the route's own code paths (templates, DB statement cache) need the
            # same first touch on every arm.
            run_wrk /dev/null -t"$THREADS" -c"$THREADS" -d"$WARMUP" \
                "http://$CLIENT_TARGET_HOST:$(port_of "$arm")$path"
            for conc in "${CS[@]}"; do
                run_cell "$arm" "$conc" "$round" "$path"
            done
        done
        stop_arm
    done
    echo
done

echo
echo "=============================================================="
echo " results"
echo "=============================================================="
echo "  raw:    $RESULTS"
echo "  memory: $MEMFILE"
echo "  meta:   $META"
awk -F'\t' 'NR>1 && $5!="FAIL"{n++} END{print "  measured cells: " n+0}' "$RESULTS"
awk -F'\t' 'NR>1 && $5=="FAIL"{n++} END{print "  failed cells:   " n+0}' "$RESULTS"
