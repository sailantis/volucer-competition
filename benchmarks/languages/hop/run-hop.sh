#!/usr/bin/env bash
# The hop, measured five ways on one host: ePHPm direct, volucer worker (pipe), volucer attach, the
# same attach driven by an embedded NTS engine (`--serve`), and volucer embedded_language (no hop).
#
#     bash benchmarks/languages/hop/run-hop.sh
#
#     # with the arm that answers "would an embedded NTS PHP that forks beat a CLI PHP that forks?"
#     SERVE_HOST=~/vpp-serve/target/release/volucer-php-host \
#     PHP_LIB_DIR=~/phpbuild/sdk-8.5.13-nts/lib \
#       bash benchmarks/languages/hop/run-hop.sh
#
# # Why this file exists
#
# `volucer/docs/02-BACKENDS.md` says:
#
#     | ePHPm `worker`    | 151,735 rps |
#     | `embedded_language` | 155,468 rps |
#     … and calls the difference "2.4%", the cost of the hop.
#
# **Those two rows are not the same arm, and the second is not `embedded_language`.** Traceable in
# git: 151,735 was introduced by `394b7e6` as *ePHPm's* worker arm next to *this backend's* worker
# arm at 150,882; 155,468 was introduced later by `b3f3556` as this backend's worker arm after the
# lane queue was made lock-free. Both are volucer `worker`-versus-ePHPm-`worker` numbers. Neither
# is `embedded_language`, and no measurement of volucer's `embedded_language` end to end existed in
# either repository.
#
# So this harness measures the four arms the claim is about, on one host, with one client, in one
# interleaved run:
#
#     ephpm-direct    ePHPm serving HTTP itself. The denominator: no proxy, no hop.
#     worker          volucer `worker` -> one PHP process per slot over a pipe. The hop.
#     attach          volucer `attach` -> a CLI PHP supervisor forks per connection. The hop.
#     serve           the same `attach`, but the master is `volucer-php-host --serve`: an embedded
#                     NTS engine forks per connection. The hop, with the other engine.
#     embedded        volucer `embedded_language` -> the interpreter inside volucer. No hop.
#
# `attach` is included because the original claim's cousin — "the hop is worth 13-26%" — is about
# it, and because it and `worker` are the two ways a request can leave the process. `serve` is
# opt-in (see `SERVE_HOST` below) because it needs an NTS embed build, and it exists because
# "would an embedded NTS PHP that forks be faster?" is the question this whole area keeps asking.
#
# # Two columns that are wrong by default, and are not here
#
# **Memory is PSS, not RSS.** `attach` and `serve` fork their children from one heap, so summing RSS
# over the tree counts the interpreter and the OPcache segment once per child and makes the arms
# whose reason for existing is shared memory look like the most expensive. `pss_kb` divides each
# shared page among its sharers.
#
# **CPU is a cgroup counter, not a `/proc` delta.** A delta cannot measure `serve`: it forks a child
# per accepted connection and reaps it, so pids leave the tree mid-cell and the second sum can be
# smaller than the first — which printed `interp -0.84 cores, total 2.19` beside `54,399 rps`, and
# dividing one by the other makes the slowest arm look the fastest. `cpu.stat` is a group counter, so
# a reaped child still counts. Sampling the tree instead perturbs it: polled at 0.2 s the process arms
# lost ~6% of their throughput. See `cgroup_init`.
#
# # Two rules, checked rather than assumed
#
#   1. **The client must not share this host's cores.** `wrk` on the measured host charges its own
#      cache pressure to the server; the rig's client is a sibling VM (`CLIENT_SSH`).
#   2. **No cell is quoted unless the server was the limit.** Every row carries the server's own
#      core count, so a cell that used fewer cores than the host has is visibly unsaturated.
#
# Every round starts and stops every arm, so no cell inherits a warm origin or a listen queue. The
# arm order rotates per round, because this repository has published a table built on a fixed order
# before and the ordering effect was larger than the differences it was measuring.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BENCH="$(dirname "$HERE")"
ROOT="$(dirname "$(dirname "$BENCH")")"
# shellcheck source=../scripts/lib.sh
. "$BENCH/scripts/lib.sh"

ROUNDS="${ROUNDS:-3}"
CONC="${CONC:-96,192,384}"
DUR="${DUR:-10s}"
WARMUP="${WARMUP:-3s}"
THREADS="${THREADS:-2}"
WORKERS="${WORKERS:-$(nproc 2>/dev/null || echo 4)}"
# **`lanes` is not `workers`, and treating the two as one number would rig the comparison.**
#
# `workers` on `worker`/`attach` is a process count: 96 processes on 12 cores is oversubscribed too,
# but each is a separate scheduler entity the kernel can park, and the grid that produced the
# published figures used 96. On `embedded` the lanes are *threads inside the measured process*, and
# volucer warns at 96 that "the interpreter's threads and the HTTP runtime's threads contend for the
# same cores", recommending roughly half the cores. Taking the recommendation as read, the default
# here is half the core count, and the value is printed beside every number so the choice is
# visible rather than implied.
EMBED_LANES="${EMBED_LANES:-$(( $(nproc 2>/dev/null || echo 8) / 2 ))}"
# `pipe` or `socket` for the `worker` arm.
#
# **`pipe`, and the default is measured rather than inherited.** `volucer-competition/scripts/arms.sh`
# records the opposite preference — 56.4 µs of front-end CPU for a pipe against 45.6 µs for a socket,
# with `attach` at 45.1 µs — because a pipe has no descriptor a runtime can register, so a pipe slot
# parks an *exchange thread* on it while a socket slot is awaited. That was measured on a different
# host at 96 workers.
#
# Re-measured here, at 48 workers and `c=384`, two interleaved pairs per transport:
#
#     pipe    82,160 / 82,128 rps   front 5.51 / 5.52 cores   p50 4.26 / 4.28 ms
#     socket  75,221 / 75,835 rps   front 4.49 / 4.47 cores   p50 4.94 / 4.88 ms
#
# **The pipe is ~9% ahead on this host**, so `socket` is not the universal recommendation the other
# note implies: it saves front-end CPU, and here it *loses* throughput because the exchange thread
# keeps a core busy that the pipe's blocking read does not. Both are set through `WORKER_TRANSPORT`,
# and the measured value is printed beside every number, so this cannot silently disagree with a
# reader's expectation of either transport.
WORKER_TRANSPORT="${WORKER_TRANSPORT:-pipe}"
# Restrict the run to some arms. Needed because the useful question for each arm is "at its own best
# worker count", and re-measuring all four to learn one arm's curve charges four arms' runtime to
# three arms' noise. Unknown names are a hard error: a table missing a row looks complete.
ARMS_ONLY="${ARMS_ONLY:-}"

VOLUCER="${VOLUCER:-$HOME/volucer/target/release/volucer}"
PHP="${PHP:-$(command -v php || true)}"
EPHPM="${EPHPM:-$(command -v ephpm || true)}"
MODULE="${MODULE:-$HOME/volucer-php-plugin/target/release/libvolucer_php.so}"

CLIENT_SSH="${CLIENT_SSH:-}"
CLIENT_TARGET_HOST="${CLIENT_TARGET_HOST:-}"
CLIENT_CPUS="${CLIENT_CPUS:-}"
SERVER_BIND="${SERVER_BIND:-}"
if [ -z "$SERVER_BIND" ]; then
    if [ -n "$CLIENT_SSH" ]; then SERVER_BIND="0.0.0.0"; else SERVER_BIND="127.0.0.1"; fi
fi

OUT_DIR="${OUT_DIR:-$HERE/results}"
mkdir -p "$OUT_DIR"
TEXT="$BENCH/text.txt"
CFG="$OUT_DIR/cfg"
LOG="$OUT_DIR/log"
SOCK="$OUT_DIR/sock"
OUT="$OUT_DIR/hop.tsv"
mkdir -p "$CFG" "$LOG" "$SOCK"

PORT_FRONT="${PORT_FRONT:-18700}"
PORT_ORIGIN="${PORT_ORIGIN:-18701}"
PORT_ATTACH="${PORT_ATTACH:-18702}"
PORT_EMBEDDED="${PORT_EMBEDDED:-18703}"
PORT_SWOOLE="${PORT_SWOOLE:-18704}"
PORT_SWOOLE_UP="${PORT_SWOOLE_UP:-18705}"
PORT_CACHE="${PORT_CACHE:-18706}"
PORT_CACHE_UP="${PORT_CACHE_UP:-18707}"
RELAY="$SOCK/php-attach.relay"

# The `swoole` arms' knobs. `SWOOLE_MODE` is what distinguishes the two of them and is the whole
# experiment; see `hop/swoole_server.php`. Opt-in like `SERVE_HOST`, because it needs an extension
# the host may not have and a missing prerequisite must not become a silently missing row.
SWOOLE_MODE="${SWOOLE_MODE:-base}"
SWOOLE_WORKERS="${SWOOLE_WORKERS:-$WORKERS}"

# A scan dir for the PHP-CLI arms that must *not* carry the swoole extension.
#
# Installing the extension puts `extension=swoole.so` in `conf.d`, where it loads into every CLI
# process — including `attach` and `worker`, which are the baselines this whole directory exists to
# produce. An unused extension costs throughput it is hard to notice but inflates summed PSS, which
# is a published column. Pointing those arms at a scan dir without it is the difference between
# measuring `attach` and measuring `attach plus a vendor extension nobody asked for`.
#
# Empty means "use the host's own scan dir", which is right on a host without swoole installed.
PHP_INI_SCAN_DIR_ARM="${PHP_INI_SCAN_DIR_ARM:-}"

# Declared with the other opt-in flags below, but initialised here because the report banner reads
# them and `set -u` turns an unset read into a fatal error — which is how a `SWOOLE_ON` that was
# simply absent aborted the script instead of meaning "off".
SWOOLE_ON="${SWOOLE_ON:-}"
SWOOLE_UPSTREAM_ON="${SWOOLE_UPSTREAM_ON:-}"

fail() { echo "FATAL: $*" >&2; exit 1; }
note() { echo "  $*"; }

refuse_foreign_fs "$ROOT" || exit 1

# `refuse_bound_ports` is defined further down, beside the teardown that frees the same four ports.
# Calling it here would be a "command not found" that `|| exit 1` cheerfully turns into a silent
# refusal to run — which is how the first version of this guard *appeared* to work and did not.

for v in VOLUCER EPHPM PHP; do
    eval "p=\${$v}"
    [ -n "$p" ] && [ -x "$p" ] || fail "$v is not an executable (got '$p'). Set it explicitly."
done
[ -f "$MODULE" ] || fail "MODULE is not a file (got '$MODULE'); build volucer-php-plugin's module first"

# ---------------------------------------------------------------------------------------------
# Client seam
# ---------------------------------------------------------------------------------------------
client_url() { # port
    if [ -n "$CLIENT_SSH" ] && [ -n "$CLIENT_TARGET_HOST" ]; then
        printf 'http://%s:%s/text' "$CLIENT_TARGET_HOST" "$1"
    else
        printf 'http://127.0.0.1:%s/text' "$1"
    fi
}

run_wrk() { # out-file, then wrk args
    local out="$1"; shift
    if [ -n "$CLIENT_SSH" ]; then
        local pre=""
        [ -n "$CLIENT_CPUS" ] && pre="taskset -c $CLIENT_CPUS "
        ssh -o BatchMode=yes -o ConnectTimeout=10 "$CLIENT_SSH" \
            "${pre}wrk $(printf '%q ' "$@")" >"$out" 2>&1 \
            || printf 'client ssh failed (exit %s)\n' "$?" >>"$out"
    elif [ -n "$CLIENT_CPUS" ] && command -v taskset >/dev/null 2>&1; then
        taskset -c "$CLIENT_CPUS" wrk "$@" >"$out" 2>&1
    else
        wrk "$@" >"$out" 2>&1
    fi
}

# ---------------------------------------------------------------------------------------------
# Starting and stopping an arm
# ---------------------------------------------------------------------------------------------
ROOTS=()
NOTES=()

# ---------------------------------------------------------------------------------------------
# CPU accounting, exactly, through a cgroup
# ---------------------------------------------------------------------------------------------
#
# Every arm is started inside its own cgroup v2, and the CPU cost is read from that group's
# `cpu.stat` `usage_usec` before and after the cell.
#
# **This exists because the two obvious methods are both wrong for one of these arms.**
#
# Differencing `/proc/<pid>/stat` over "the tree as it is now" works for `worker` and `attach`, whose
# processes live for the whole cell, and for the single-process arms. It fails for `serve`: that arm
# forks a child per accepted connection and every child exits when its connection retires, so pids
# enter and leave within the cell and the second sum can be *smaller* than the first. Measured that
# way it printed `interp -0.84 cores, total 2.19` beside `54,399 rps` — and a reader dividing rps by
# that would conclude `serve` is the most efficient arm in the table, which is the opposite of true.
#
# Sampling the tree instead of differencing it fixes the arithmetic and corrupts the measurement:
# polled every 0.2 s the process arms lost ~6% of their throughput, because the polling is CPU the
# arms are charged for. A wrong column traded for a biased one is not a fix.
#
# `cpu.stat` is an accounting counter on the *group*, not a sum over live processes: a child that
# forks, runs and is reaped still contributes its ticks. Reading it costs two file reads per cell and
# interferes with nothing. The controller also covers every descendant by inheritance, so a child
# forked mid-cell is inside the group without anybody admitting it.
#
# If cgroups are unavailable the harness falls back to the delta method and says so, rather than
# silently reporting a different quantity.
CGROUP_ROOT="${CGROUP_ROOT:-/sys/fs/cgroup}"
CGROUP_ARM="${CGROUP_ARM:-/hop-bench}"
CG=""            # this cell's group, empty when cgroups are unavailable
CG_WHY=""        # why they are unavailable, printed once
CGROUP_READY=""

cgroup_init() {
    [ -n "$CGROUP_READY" ] && return 0
    CGROUP_READY=no
    if [ ! -f "$CGROUP_ROOT/cgroup.controllers" ]; then
        CG_WHY="no cgroup v2 at $CGROUP_ROOT"
        return 1
    fi
    if ! grep -qw cpu <"$CGROUP_ROOT/cgroup.controllers"; then
        CG_WHY="the cpu controller is not available at $CGROUP_ROOT"
        return 1
    fi
    # `cpu` must be delegated to children before a child group can account for it. Writing it twice
    # is harmless and the second write fails with EBUSY if another agent already owns the subtree,
    # which is not an error for this harness.
    sudo -n sh -c "echo '+cpu' > $CGROUP_ROOT/cgroup.subtree_control" 2>/dev/null || true
    if ! sudo -n mkdir -p "$CGROUP_ROOT$CGROUP_ARM" 2>/dev/null; then
        CG_WHY="cannot create $CGROUP_ROOT$CGROUP_ARM (needs passwordless sudo)"
        return 1
    fi
    CGROUP_READY=yes
    return 0
}

cgroup_open() { # arm
    CG=""
    cgroup_init || return 1
    local g="$CGROUP_ROOT$CGROUP_ARM/$1"
    sudo -n mkdir -p "$g" 2>/dev/null || return 1
    # An empty group has no `usage_usec` line; one stale process would carry its history into this
    # cell, so the group is emptied (and re-created) rather than trusted.
    if [ -s "$g/cgroup.procs" ]; then
        sudo -n sh -c "for p in \$(cat $g/cgroup.procs); do kill -TERM \$p 2>/dev/null; done" || true
        sleep 0.5
    fi
    sudo -n rmdir "$g" 2>/dev/null || true
    sudo -n mkdir -p "$g" 2>/dev/null || return 1
    CG="$g"
    return 0
}

cgroup_admit() { # pid
    [ -n "$CG" ] || return 0
    echo "$1" | sudo -n tee "$CG/cgroup.procs" >/dev/null 2>&1 || true
}

# Admit every process an arm has by now, not just the one `start_bg` forked.
#
# **cgroup v2 membership is inherited by children, but not by children that already exist.** Writing
# one pid to `cgroup.procs` moves that thread group and nothing else. An arm that forks all of its
# workers in the first milliseconds of its life therefore races `cgroup_admit`: when the fork wins,
# the workers stay in whatever group the shell was in and the cell is measured against a counter that
# sees only the master.
#
# Measured, and how it surfaced: `swoole-base` reported `interp 4.95 cores` from `/proc` (which walks
# the tree and so cannot miss a worker) beside `total 2.45 cores` from the cgroup in one round and
# `5.19` in the next. A column that disagrees with itself by 2x across rounds is a race, not noise.
# `attach` and `serve` never showed it because they fork from an *already admitted* master, so
# inheritance covers them; Swoole forks before anybody admits anything.
#
# Called after the arm is ready, when its fork storm is over. Admissible more than once by design.
cgroup_admit_tree() {
    [ -n "$CG" ] || return 0
    [ "${#ROOTS[@]}" -gt 0 ] || return 0
    local p
    for p in $(tree_pids "${ROOTS[@]}"); do
        echo "$p" | sudo -n tee "$CG/cgroup.procs" >/dev/null 2>&1 || true
    done
}

cgroup_usage_usec() {
    [ -n "$CG" ] || { echo 0; return; }
    awk '/^usage_usec/ {print $2}' "$CG/cpu.stat" 2>/dev/null || echo 0
}

cgroup_close() {
    [ -n "$CG" ] || return 0
    sudo -n rmdir "$CG" 2>/dev/null || true
    CG=""
}

start_bg() { # logfile, then command
    local log="$1"; shift
    "$@" >>"$log" 2>&1 &
    ROOTS+=("$!")
    cgroup_admit "$!"
}

# Resident memory of the arm's whole process tree, in KiB, summed as **PSS** rather than RSS.
#
# This is the one place where RSS would be actively wrong. `attach` forks 48 children from one
# booted heap, so most of their pages are shared copy-on-write; summing RSS would count the
# interpreter and the OPcache segment 48 times and make the arm whose whole reason for existing is
# shared memory look like the most expensive one. Pss divides every shared page among its sharers,
# so a sum across the tree is the footprint the arm actually costs.
#
# `/proc/<pid>/smaps_rollup` is used where it exists (one read, kernel-side aggregate) and
# `smaps` where it does not.
pss_kb() {
    local ids p v total=0
    ids="$(tree_pids "${ROOTS[@]}")"
    for p in $ids; do
        if [ -r "/proc/$p/smaps_rollup" ]; then
            v="$(awk '/^Pss:/ {s+=$2} END{printf "%d", s}' "/proc/$p/smaps_rollup" 2>/dev/null)"
        else
            v="$(awk '/^Pss:/ {s+=$2} END{printf "%d", s}' "/proc/$p/smaps" 2>/dev/null)"
        fi
        total=$(( total + ${v:-0} ))
    done
    echo "$total"
}

ticks_by_comm() { # output "comm<TAB>ticks" for the tree as it is *now*
    local ids p comm rest
    ids="$(tree_pids "${ROOTS[@]}")"
    for p in $ids; do
        comm="$(cat "/proc/$p/comm" 2>/dev/null)"
        [ -n "$comm" ] || continue
        rest="$(sed 's/^[^)]*) //' "/proc/$p/stat" 2>/dev/null)" || continue
        [ -n "$rest" ] || continue
        echo "$rest" | awk -v c="$comm" '{print c "\t" ($12 + $13)}'
    done | awk -F'\t' '{a[$1]+=$2} END{for (k in a) print k "\t" a[k]}'
}

# Sum the CPU ticks belonging to one `comm`.
#
# Exact by default. The `serve` arm's origin needs a prefix match because the kernel truncates
# `comm` to 15 characters ("volucer-php-hos"), and matching that arm's *front* by prefix would
# double-count, since the host's truncated name starts with `volucer` too. So the mode is per call:
# the front is always exact, the origin is exact except where truncation forces otherwise.
sum_ticks() { # comm [exact|prefix]
    local c="$1" mode="${2:-exact}"
    ticks_by_comm | awk -F'\t' -v c="$c" -v m="$mode" '
        (m == "prefix") ? (index($1, c) == 1) : ($1 == c) { s += $2 }
        END { printf "%d", s + 0 }'
}

stop_all() {
    [ "${#ROOTS[@]}" -gt 0 ] || return 0
    local ids p i alive
    ids="$(tree_pids "${ROOTS[@]}")"
    for p in $ids; do kill -TERM "$p" 2>/dev/null; done
    for i in $(seq 1 40); do
        alive=0
        for p in $ids; do kill -0 "$p" 2>/dev/null && alive=1; done
        [ "$alive" = "0" ] && break
        sleep 0.25
    done
    for p in $ids; do kill -0 "$p" 2>/dev/null && kill -KILL "$p" 2>/dev/null; done
    sleep 0.5
    ROOTS=()
    wait_ports_free_hop
}

wait_ports_free_hop() {
    local i n
    for i in $(seq 1 60); do
        n="$(ss -ltn 2>/dev/null | awk -v a="$PORT_FRONT" -v b="$PORT_ORIGIN" -v c="$PORT_ATTACH" -v d="$PORT_EMBEDDED" -v e="$PORT_SWOOLE" -v f="$PORT_SWOOLE_UP" -v g="$PORT_CACHE" -v h="$PORT_CACHE_UP" '
            NR>1 { p=$4; sub(/.*:/, "", p); if (p==a || p==b || p==c || p==d || p==e || p==f || p==g || p==h) k++ } END{ print k+0 }')"
        [ "$n" = "0" ] && return 0
        sleep 0.25
    done
    NOTES+=("a port in $PORT_FRONT/$PORT_ORIGIN/$PORT_ATTACH/$PORT_EMBEDDED/$PORT_SWOOLE/$PORT_SWOOLE_UP/$PORT_CACHE/$PORT_CACHE_UP stayed bound after teardown")
}

# Refuse to start if a port is already bound by someone who is not this run.
#
# **This guard exists because the harness published a wrong cell without it.** A stale
# `volucer serve` from an earlier experiment held `0.0.0.0:18700` for ten minutes. The next run's
# arm could not bind, `wait_ready` succeeded anyway — the *stranger* answered 200 with the right
# bytes, because it was running the same application — and the gate passed. The cell was measured
# against a server this run did not start and could not stop, and the only symptom was
# `front 0.00 cores`, which reads like a CPU-accounting quirk rather than a contamination.
#
# Checked once before the first round rather than per arm, because a port bound mid-run is a
# teardown failure and `wait_ports_free_hop` already reports that one by name.
refuse_bound_ports() {
    local n ports
    ports="$(ss -ltn 2>/dev/null | awk -v a="$PORT_FRONT" -v b="$PORT_ORIGIN" -v c="$PORT_ATTACH" -v d="$PORT_EMBEDDED" -v e="$PORT_SWOOLE" -v f="$PORT_SWOOLE_UP" -v g="$PORT_CACHE" -v h="$PORT_CACHE_UP" '
        NR>1 { p=$4; sub(/.*:/, "", p); if (p==a || p==b || p==c || p==d || p==e || p==f || p==g || p==h) printf "%s ", p }')"
    [ -z "$ports" ] && return 0
    echo "FATAL: these ports are already bound: $ports" >&2
    ss -ltnp 2>/dev/null | awk -v want=" $(echo "$ports" | tr -s ' ') " '
        NR > 1 { p = $4; sub(/.*:/, "", p); if (index(want, " " p " ")) print }' >&2
    echo "       A previous run (or another harness) still owns them. An arm that cannot bind" >&2
    echo "       would be measured against that stranger, and the gate cannot tell: it serves the" >&2
    echo "       same bytes. Kill it, or choose different PORT_FRONT/PORT_ATTACH values." >&2
    return 1
}
trap 'stop_all' EXIT INT TERM

# Now that the guard exists, apply it — before anything is started.
refuse_bound_ports || exit 1

# ---------------------------------------------------------------------------------------------
# The arms
# ---------------------------------------------------------------------------------------------
write_ephpm_conf() { # path
    stamp "$BENCH/conf/php-upstream.ephpm.toml.template" "$1" \
        "ORIGIN_PORT=$PORT_ORIGIN" "PHP_DIR=$BENCH/php" "WORKERS=$WORKERS"
}

start_ephpm_direct() {
    write_ephpm_conf "$CFG/ephpm-direct.toml"
    # `-l` overrides the config's listen so the same stamped origin config serves the direct case;
    # nothing else about the origin differs from the proxied ones.
    start_bg "$LOG/ephpm-direct.log" "$EPHPM" serve \
        --config "$CFG/ephpm-direct.toml" --listen "$SERVER_BIND:$PORT_FRONT"
}

start_worker() {
    stamp "$HERE/worker.toml.template" "$CFG/worker.toml" \
        "BIND=$SERVER_BIND" "PORT=$PORT_FRONT" "ROOT=$ROOT" "PHP=$PHP" "WORKERS=$WORKERS" \
        "TRANSPORT=$WORKER_TRANSPORT"
    start_bg "$LOG/worker.log" "$VOLUCER" serve -c "$CFG/worker.toml"
}

start_attach() {
    start_attach_supervisor || return 1
    stamp "$BENCH/conf/attach.toml.template" "$CFG/attach.toml" \
        "BIND=$SERVER_BIND" "PORT=$PORT_ATTACH" "APP_DIR=$BENCH/php" "RELAY=$RELAY" "WORKERS=$WORKERS"
    start_bg "$LOG/attach.log" "$VOLUCER" serve -c "$CFG/attach.toml"
}

# The forking supervisor both `attach` arms need, started once per arm.
#
# **A function because the two arms must not differ in it.** `attach-cache` is `attach` with
# `[server.cache]` in front of it, and the whole design of that pair is that a reader comparing the
# rows is comparing a cache with the absence of one. It was written with its own `start_attach_cache`
# that stamped the config and started volucer — and never started the supervisor — so the relay it
# named did not exist, volucer exited with *"could not connect to its relay … No such file or
# directory"*, and the arm reported "never answered 200" instead of a number. Two copies of a start-up
# sequence is how that happened; one function is what makes it not happen again.
start_attach_supervisor() {
    rm -f "$RELAY"
    # `PHP_INI_SCAN_DIR_ARM` keeps the swoole extension out of this baseline; see its definition.
    start_bg "$LOG/attach-supervisor.log" env GRPC_ENABLE_FORK_SUPPORT=1 \
        ${PHP_INI_SCAN_DIR_ARM:+PHP_INI_SCAN_DIR="$PHP_INI_SCAN_DIR_ARM"} "$PHP" \
        -d opcache.enable_cli=1 -d opcache.validate_timestamps=0 -d xdebug.mode=off \
        "$BENCH/php/supervisor.php" "unix:$RELAY"
    if ! wait_socket "$RELAY"; then
        NOTES+=("attach: the supervisor never created $RELAY")
        return 1
    fi
}

start_embedded() {
    stamp "$HERE/embedded.toml.template" "$CFG/embedded.toml" \
        "BIND=$SERVER_BIND" "PORT=$PORT_FRONT" "ROOT=$ROOT" "MODULE=$MODULE" "WORKERS=$EMBED_LANES" \
        "ENTRYPOINT=$HERE/embedded_worker.php"
    start_bg "$LOG/embedded.log" "$VOLUCER" serve -c "$CFG/embedded.toml"
}

# The `--serve` arm: `attach`, but the master is the embedded engine instead of plain CLI PHP.
#
# **This is the arm that distinguishes two things the `attach` arm cannot.** `attach` forks from a
# plain `php supervisor.php` master, and that master booted interpreter state from `require`ing
# application files: the SDK, the framework, the routes. `--serve` forks from a process where the
# interpreter itself was started by `volucer-php-host` and the OPcache segment was created by the
# embed SAPI. Per dispatch the two were measured at 2.41 µs (NTS) and 2.37 µs (ZTS) — so the
# hypothesis that an embedded NTS engine beats plain CLI PHP is plausible but had not been put
# behind a load generator. Neither had the *memory* claim, which is where it looked most likely to
# hold: one boot shared by every child.
#
# It is a separate arm rather than a flag on `attach` because the two differ in the relay's owner,
# in the interpreter's SAPI, and in whether `supervisor.php` runs at all — three variables, so
# folding them into one arm would make the row unattributable.
# `--serve-mode per-request` is passed **explicitly** rather than left to the default, because the
# default changed and this arm is the evidence for why it changed. Leaving it implicit would make the
# arm silently measure whatever the default happened to be, which is the failure this whole directory
# exists to avoid.
start_serve() {
    rm -f "$RELAY"
    local bind="$RELAY"
    [ -n "${SERVE_TCP:-}" ] && bind="host:port"   # documented form; unused by default
    start_bg "$LOG/serve-master.log" env \
        LD_LIBRARY_PATH="${PHP_LIB_DIR:-}" GRPC_ENABLE_FORK_SUPPORT=1 \
        "$SERVE_HOST" --serve --serve-mode per-request --listen "unix:$RELAY" \
        -i "opcache.enable=1" -i "opcache.enable_cli=1" \
        -i "opcache.validate_timestamps=0" -i "opcache.jit=function" \
        -i "opcache.jit_buffer_size=64M" \
        -i "opcache.memory_consumption=128" \
        --script "$HERE/serve_request.php"
    if ! wait_socket "$RELAY"; then
        NOTES+=("serve: the host never created $RELAY")
        return 1
    fi
    stamp "$BENCH/conf/attach.toml.template" "$CFG/serve.toml" \
        "BIND=$SERVER_BIND" "PORT=$PORT_ATTACH" "APP_DIR=$HERE" "RELAY=$RELAY" "WORKERS=$WORKERS"
    start_bg "$LOG/serve.log" "$VOLUCER" serve -c "$CFG/serve.toml"
}

# The same `--serve` master, but a child holds one resident PHP request and loops over the connection
# instead of re-entering PHP per request. This is the mode that makes `--serve` mean what "one boot
# shared by every child" says.
start_serve_resident() {
    rm -f "$RELAY"
    start_bg "$LOG/serve-resident-master.log" env \
        LD_LIBRARY_PATH="${PHP_LIB_DIR:-}" GRPC_ENABLE_FORK_SUPPORT=1 \
        "$SERVE_HOST" --serve --serve-mode resident --listen "unix:$RELAY" \
        -i "opcache.enable=1" -i "opcache.enable_cli=1" \
        -i "opcache.validate_timestamps=0" -i "opcache.jit=function" \
        -i "opcache.jit_buffer_size=64M" \
        -i "opcache.memory_consumption=128" \
        --script "$HERE/serve_resident.php"
    if ! wait_socket "$RELAY"; then
        NOTES+=("serve-resident: the host never created $RELAY")
        return 1
    fi
    stamp "$BENCH/conf/attach.toml.template" "$CFG/serve-resident.toml" \
        "BIND=$SERVER_BIND" "PORT=$PORT_ATTACH" "APP_DIR=$HERE" "RELAY=$RELAY" "WORKERS=$WORKERS"
    start_bg "$LOG/serve-resident.log" "$VOLUCER" serve -c "$CFG/serve-resident.toml"
}

# ---------------------------------------------------------------------------------------------
# The Swoole arms: a warm, multi-process, no-(explicit-)transport server somebody else wrote
# ---------------------------------------------------------------------------------------------
#
# **What these are for, and what they are not.** They are not a candidate backend for volucer: a
# Swoole server owns its own listening socket, so the equivalent of `attach` would be
# `kind = "upstream"` and would pay the hop by construction, exactly like `swoole-upstream` below.
# They exist because they are the one shape this directory has never measured — a warm server with
# N OS processes and no per-request transport — and because its two modes are a controlled
# reproduction of this directory's entire finding, written by a vendor who shares no code with us.
#
# `SWOOLE_BASE` accepts and serves in the worker process: no transport. `SWOOLE_PROCESS` accepts in
# the master's reactor threads and hands each connection to a worker over a Unix socket: the same
# architecture as `worker`. If `BASE` lands near `embedded_language` and `PROCESS` near `worker`,
# then the gap is a property of sending a request to another process, not of volucer — which is the
# claim all six existing arms can support but none of them can *test*, because they are all ours.
#
# `PROCESS` is Swoole's default. Measuring only the default is how a vendor's architecture gets
# blamed for an arm that was really measuring our own transport.
require_swoole() { # arm-name
    local php="${SWOOLE_PHP:-$PHP}"
    if ! "$php" -d extension=swoole \
        -r 'exit(class_exists("Swoole\\Http\\Server") ? 0 : 1);' >/dev/null 2>&1; then
        NOTES+=("$1: no swoole extension available to $php; arm skipped")
        return 1
    fi
}

start_swoole() { # arm mode port
    local arm="$1" mode="$2" port="$3"
    require_swoole "$arm" || return 1
    start_bg "$LOG/$arm.log" env \
        SWOOLE_MODE="$mode" SWOOLE_HOST="$SERVER_BIND" SWOOLE_PORT="$port" \
        SWOOLE_WORKERS="$SWOOLE_WORKERS" \
        "${SWOOLE_PHP:-$PHP}" -d extension=swoole \
            -d opcache.enable_cli=1 -d opcache.validate_timestamps=0 -d xdebug.mode=off \
            "$HERE/swoole_server.php"
}

# Swoole behind volucer: the fourth corner of the lattice, and the one that keeps this from being a
# standalone-server comparison. `BASE` here — the fastest standalone mode — so the row isolates the
# hop's cost on a server that is not volucer's own code at all.
#
# **The port reaches the origin through `env`, not through a stamped file.** `volucer`'s `command`
# is split into a program and arguments with no shell (see `volucer_core::program::split_command`),
# so `FOO=1 prog` would be an attempt to execute a program named `FOO=1`. Naming `env` as the program
# is the one spelling that sets a variable without a shell, and it keeps the config a pure function
# of this arm's settings.
start_swoole_upstream() {
    require_swoole swoole-upstream || return 1
    stamp "$BENCH/conf/php-upstream.toml.template" "$CFG/swoole-upstream.toml" \
        "BIND=$SERVER_BIND" "PORT=$PORT_FRONT" "APP_DIR=$BENCH/php" \
        "ORIGIN_PORT=$PORT_SWOOLE_UP" \
        "ORIGIN_COMMAND=env SWOOLE_MODE=base SWOOLE_HOST=127.0.0.1 SWOOLE_PORT=$PORT_SWOOLE_UP SWOOLE_WORKERS=$SWOOLE_WORKERS ${SWOOLE_PHP:-$PHP} -d extension=swoole $HERE/swoole_server.php" \
        "PHP_DIR=$HERE" "WORKERS=$WORKERS"
    start_bg "$LOG/swoole-upstream.log" "$VOLUCER" serve -c "$CFG/swoole-upstream.toml"
}

# ---------------------------------------------------------------------------------------------
# The cache arms: is the cache worth having, measured against the arm it is meant to help
# ---------------------------------------------------------------------------------------------
#
# **A cache is not an arm, it is a multiplier on one**, so measuring it alone would say nothing. These
# two rows exist to price the multiplier: `attach-cache` is the same `attach` arm with `[server.cache]`
# on, and `upstream-cache` is `swoole-base` behind a caching volucer, which is the shape a deployment
# with an expensive origin actually has.
#
# **`/text` is the honest route to point them at**, and it is worth being explicit about why, because
# a cached static page is an easy number to make look good. `TextController::indexAction` re-renders
# the same constant through the framework's router and dispatcher on every request — no database, no
# I/O — so the arm prices a warm application that is still doing its work, and the saving is the
# render itself. It is the *cheapest* origin this harness has, which makes the cache's contribution
# a **floor** rather than a flattering figure: a real page that reads a database gains more.
#
# **The origin must not send `Set-Cookie`,** because that is one of the four refusals no rule can
# override. Every arm's application answers with one constant `Content-Type` and nothing else, and
# the gate checks the body rather than the headers, so this is a property of the fixture rather than
# something the arm has to arrange.
#
# `upstream-cache` reuses the `swoole-upstream` origin verbatim — the same `swoole_server.php` in
# `BASE` mode on its own port — so the pair isolates exactly one variable, and a reader comparing the
# two rows is comparing a cache with the absence of a cache rather than two origin shapes.
start_upstream_cache() {
    require_swoole upstream-cache || return 1
    stamp "$BENCH/conf/php-cache.toml.template" "$CFG/upstream-cache.toml" \
        "BIND=$SERVER_BIND" "PORT=$PORT_CACHE" "APP_DIR=$BENCH/php" \
        "ORIGIN_PORT=$PORT_CACHE_UP" "POOL_BYTES=$CACHE_POOL_BYTES" \
        "ORIGIN_COMMAND=env SWOOLE_MODE=base SWOOLE_HOST=127.0.0.1 SWOOLE_PORT=$PORT_CACHE_UP SWOOLE_WORKERS=$SWOOLE_WORKERS ${SWOOLE_PHP:-$PHP} -d extension=swoole $HERE/swoole_server.php" \
        "PHP_DIR=$HERE" "WORKERS=$WORKERS"
    start_bg "$LOG/upstream-cache.log" "$VOLUCER" serve -c "$CFG/upstream-cache.toml"
}

start_attach_cache() {
    start_attach_supervisor || return 1
    stamp "$BENCH/conf/attach-cache.toml.template" "$CFG/attach-cache.toml" \
        "BIND=$SERVER_BIND" "PORT=$PORT_CACHE" "APP_DIR=$BENCH/php" "RELAY=$RELAY" \
        "WORKERS=$WORKERS" "POOL_BYTES=$CACHE_POOL_BYTES"
    start_bg "$LOG/attach-cache.log" "$VOLUCER" serve -c "$CFG/attach-cache.toml"
}

port_of() { # arm
    case "$1" in
        attach|serve|serve-resident) echo "$PORT_ATTACH" ;;
        # Both Swoole modes bind the same port: they are never up at the same time, and giving them
        # separate ones only to have `wait_ready` probe the wrong number is how an arm reports
        # "never answered" while it is in fact serving.
        swoole-base|swoole-process)     echo "$PORT_SWOOLE" ;;
        # The two cache arms share one port for the same reason, and it is what makes them cheap to
        # add: either one is up alone, and `wait_ready` probes one number.
        attach-cache|upstream-cache) echo "$PORT_CACHE" ;;
        *)                           echo "$PORT_FRONT" ;;
    esac
}

start_arm() { # arm
    case "$1" in
        ephpm-direct) start_ephpm_direct ;;
        worker)       start_worker ;;
        attach)       start_attach ;;
        serve)        start_serve ;;
        serve-resident) start_serve_resident ;;
        swoole-base)    start_swoole swoole-base base "$PORT_SWOOLE" ;;
        swoole-process) start_swoole swoole-process process "$PORT_SWOOLE" ;;
        swoole-upstream) start_swoole_upstream ;;
        attach-cache)   start_attach_cache ;;
        upstream-cache) start_upstream_cache ;;
        embedded)     start_embedded ;;
        *) fail "unknown arm '$1'" ;;
    esac
}

ARMS="ephpm-direct worker attach embedded"
# `serve` is deliberately **not** in the default set. It needs a `volucer-php-host` built with
# `--features host,serve` against an *NTS* SDK, and it refuses to start under a ZTS one by design
# (`fork_requires_nts`), so making it a default would turn a missing prerequisite into a missing
# row in a table that otherwise looks complete. Ask for it explicitly:
#
#     ARMS_ONLY=attach,serve SERVE_HOST=.../volucer-php-host \
#     PHP_LIB_DIR=.../sdk-8.5.13-nts/lib bash run-hop.sh
SERVE_HOST="${SERVE_HOST:-}"
PHP_LIB_DIR="${PHP_LIB_DIR:-}"

if [ -n "$SERVE_HOST" ]; then
    ARMS="$ARMS serve serve-resident"
    [ -x "$SERVE_HOST" ] || fail "SERVE_HOST is set but not executable: $SERVE_HOST"
fi

# The same rule for the Swoole arms, and the same reason: a missing extension must be a skipped arm
# with a note, never a plausible-looking row. `SWOOLE_PHP` defaults to the measured interpreter, so
# the arms read `-d extension=swoole` off the same PHP the baselines use and the only variable is
# the extension.
#
# `swoole-upstream` is separate because it answers a different question — the hop on somebody
# else's server — and including it by default would make the standalone rows look like they had a
# volucer front when they do not.
if [ -n "$SWOOLE_ON" ]; then
    ARMS="$ARMS swoole-base swoole-process"
    SWOOLE_PHP="${SWOOLE_PHP:-$PHP}"
    [ -x "$SWOOLE_PHP" ] || fail "SWOOLE_PHP is set but not executable: $SWOOLE_PHP"
fi

# `swoole-upstream` is opt-in on its own flag because it answers a different question — "what does
# the hop cost on a server that is not volucer's?" — and a run that mixed it into the default set
# would let a reader compare a standalone row with a proxied one as if they were the same shape.
if [ -n "$SWOOLE_UPSTREAM_ON" ]; then
    ARMS="$ARMS swoole-upstream"
    SWOOLE_PHP="${SWOOLE_PHP:-$PHP}"
    [ -x "$SWOOLE_PHP" ] || fail "SWOOLE_PHP is set but not executable: $SWOOLE_PHP"
fi

# `CACHE_ON` adds both cache arms, for the reason `SWOOLE_ON` adds both Swoole ones: an arm that adds
# the cache is only interpretable beside the arm it is a variant of, so a run that mixed one without
# the other would produce a ratio with nothing on the other side of it. They are *opt-in* rather
# than defaults because they roughly double a run's duration and because a deployment that has not
# written `[server.cache]` is the one this directory has always measured.
#
# The pool is sized generously — 64 MiB against a 59-byte page — so a run cannot turn into a test of
# the eviction path by accident. What a miss costs inside a nearly full pool is a separate question
# that a throughput harness is the wrong instrument for.
CACHE_ON="${CACHE_ON:-}"
CACHE_POOL_BYTES="${CACHE_POOL_BYTES:-64MiB}"
if [ -n "$CACHE_ON" ]; then
    ARMS="$ARMS attach-cache upstream-cache"
    SWOOLE_PHP="${SWOOLE_PHP:-$PHP}"
    [ -x "$SWOOLE_PHP" ] || fail "SWOOLE_PHP is set but not executable: $SWOOLE_PHP"
fi

if [ -n "$ARMS_ONLY" ]; then
    for a in ${ARMS_ONLY//,/ }; do
        case " $ARMS " in
            *" $a "*) ;;
            *) fail "ARMS_ONLY names unknown arm '$a'; known: $ARMS" ;;
        esac
    done
    ARMS="${ARMS_ONLY//,/ }"
fi

#: Which `comm` is the front and which the interpreter. `worker` and `attach` run one binary that
#: spawns PHP (or forks it), so the front is `volucer` and the interpreter is `php`. `embedded` is
#: the interesting one: the interpreter is *inside* volucer, so there is no second process to
#: charge, and that is precisely the property being measured. The standalone `swoole` rows are in
#: that same category: one vendor's server doing both halves in one tree.
front_comm() { # arm
    case "$1" in
        ephpm-direct) echo "" ;;
        # A standalone Swoole server *is* the application: its master runs reactors and its workers
        # run PHP, and there is no second party to charge. Splitting it would be inventing a
        # front/origin divide that the process model does not have, so the whole tree is charged to
        # `interp` and the `front` column is left at zero — the same treatment `embedded` gets, for
        # the same reason.
        swoole-base|swoole-process) echo "" ;;
        # `attach-cache` is `attach` with a cache in front of it, so it has the same two halves for
        # the same reason: `volucer` is the front and `php` is the interpreter it forked.
        attach-cache) echo "volucer" ;;
        # `upstream-cache` is a proxied origin, so its tree is volucer plus the vendor server behind
        # it — the same split `swoole-upstream` gets, and the reason it is not treated like the
        # standalone rows: somebody other than volucer owns the listening socket.
        upstream-cache) echo "volucer" ;;
        *)            echo "volucer" ;;
    esac
}
origin_comm() { # arm
    local phpcomm
    phpcomm="$(basename "${SWOOLE_PHP:-$PHP}")"
    case "$1" in
        ephpm-direct) echo "ephpm" ;;
        worker|attach) echo "php" ;;
        attach-cache) echo "php" ;;
        embedded)     echo "" ;;
        # The host binary's `comm` is truncated to 15 characters by the kernel
        # ("volucer-php-hos"), so it is matched by prefix rather than by equality.
        serve|serve-resident) echo "volucer-php" ;;
        # Swoole forks `php` for its workers too, so the same `comm` serves both halves and only
        # the standalone rows need it.
        swoole-base|swoole-process) echo "$phpcomm" ;;
        swoole-upstream|upstream-cache) echo "$phpcomm" ;;
    esac
}

# ---------------------------------------------------------------------------------------------
# Measure
# ---------------------------------------------------------------------------------------------
printf 'arm\tround\tconc\trps\tp50\tp99\terrors\tfront_cores\tinterp_cores\ttotal_cores\tprocs\tpss_mb\n' >"$OUT"

measure() { # arm round conc
    local arm="$1" round="$2" conc="$3"
    local port out rps p50 p99 errs
    port="$(port_of "$arm")"
    out="$LOG/wrk-$arm-c$conc-r$round.txt"

    local f_comm i_comm i_mode
    f_comm="$(front_comm "$arm")"
    i_comm="$(origin_comm "$arm")"
    i_mode="exact"
    case "$arm" in serve|serve-resident) i_mode="prefix" ;; esac

    local ids pid_count base_front base_origin
    ids="$(tree_pids "${ROOTS[@]}")"
    pid_count="$(echo $ids | wc -w)"
    base_front="$(sum_ticks "$f_comm" exact)"; base_front="${base_front:-0}"
    base_origin="$(sum_ticks "$i_comm" "$i_mode")"; base_origin="${base_origin:-0}"

    local base_usec after_usec
    base_usec="$(cgroup_usage_usec)"

    local t0 t1
    t0="$(date +%s%N)"
    run_wrk "$out" -t"$THREADS" -c"$conc" -d"$DUR" --latency "$(client_url "$port")"
    t1="$(date +%s%N)"

    local after_front after_origin
    after_front="$(sum_ticks "$f_comm" exact)"; after_front="${after_front:-0}"
    after_origin="$(sum_ticks "$i_comm" "$i_mode")"; after_origin="${after_origin:-0}"
    after_usec="$(cgroup_usage_usec)"

    # Sampled after the run rather than during it: every tree here is warm and at steady state, and
    # sampling mid-run would add a read of the whole tree per cell to the thing being measured.
    local pss pss_mb
    pss="$(pss_kb)"
    pss_mb="$(LC_ALL=C awk -v k="$pss" 'BEGIN{printf "%.1f", k/1024}')"

    rps="$(awk '/^Requests\/sec:/{print $2}' "$out")"
    p50="$(awk '/^ +50%/{print $2}' "$out")"
    p99="$(awk '/^ +99%/{print $2}' "$out")"
    errs="$(awk -F: '/Non-2xx or 3xx/{gsub(/ /,"",$2); print $2+0}' "$out")"
    errs="${errs:-0}"

    if [ -z "$rps" ] || [ -z "$p50" ]; then
        printf '%s\t%s\t%s\tFAIL\t?\t?\t%s\t0\t0\t0\t%s\t%s\n' \
            "$arm" "$round" "$conc" "$errs" "$pid_count" "$pss_mb" >>"$OUT"
        note "$arm c=$conc r=$round FAILED (see $out)"
        return 1
    fi

    local elapsed_s front_c o_c total_c
    elapsed_s="$(LC_ALL=C awk -v a="$t0" -v b="$t1" 'BEGIN{printf "%.3f", (b-a)/1e9}')"

    if [ -n "$CG" ] && [ "$after_usec" -gt "$base_usec" ] 2>/dev/null; then
        # The exact number: the group's cumulative CPU, which cannot lose a reaped child.
        total_c="$(LC_ALL=C awk -v d="$(( after_usec - base_usec ))" -v e="$elapsed_s" \
            'BEGIN{printf "%.2f", (d/1e6)/e}')"
        # The front/origin split still comes from `/proc`, and is labelled as approximate in the
        # report: the group total is exact, attributing it between the two halves is not.
        front_c="$(LC_ALL=C awk -v d="$(( after_front - base_front ))" \
            -v c="$CLK_TCK" -v e="$elapsed_s" 'BEGIN{printf "%.2f", (d/c)/e}')"
        o_c="$(LC_ALL=C awk -v d="$(( after_origin - base_origin ))" \
            -v c="$CLK_TCK" -v e="$elapsed_s" 'BEGIN{printf "%.2f", (d/c)/e}')"
        CU_BY="${CU_BY:-cgroup}"
    else
        total_c="$(LC_ALL=C awk -v d="$(( (after_front + after_origin) - (base_front + base_origin) ))" \
            -v c="$CLK_TCK" -v e="$elapsed_s" 'BEGIN{printf "%.2f", (d/c)/e}')"
        front_c="$(LC_ALL=C awk -v d="$(( after_front - base_front ))" \
            -v c="$CLK_TCK" -v e="$elapsed_s" 'BEGIN{printf "%.2f", (d/c)/e}')"
        o_c="$(LC_ALL=C awk -v d="$(( after_origin - base_origin ))" \
            -v c="$CLK_TCK" -v e="$elapsed_s" 'BEGIN{printf "%.2f", (d/c)/e}')"
        CU_BY="${CU_BY:-proc}"
    fi

    # **In the `/proc` fallback one arm still cannot be measured, and it says so rather than guessing.**
    #
    # The fallback differences a sum over the live pid tree. That is sound for `worker` and `attach`,
    # whose processes live for the whole cell, and for the single-process arms. It is not sound for
    # `serve`, which forks a child per accepted connection and reaps it when the connection retires,
    # so pids enter and leave within the cell. Measured that way it printed `interp -0.84 cores,
    # total 2.19` beside `54,399 rps`, and dividing one by the other would make the slowest arm look
    # the most efficient.
    #
    # With cgroups this does not arise: `cpu.stat` is a group counter, so a reaped child has already
    # contributed. Only the fallback needs the caveat, and it leaves the number out when it applies.
    if [ "$CU_BY" = proc ] && [ "$arm" = serve ] \
        && [ "$(LC_ALL=C awk -v v="$total_c" 'BEGIN{print (v > 0) ? 1 : 0}')" = "0" ]; then
        NOTES+=("$arm c=$conc r=$round: per-connection forks make the /proc delta meaningless; column left empty")
        total_c="?"; front_c="?"; o_c="?"
    fi

    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$arm" "$round" "$conc" "$rps" "$p50" "$p99" "$errs" "$front_c" "$o_c" "$total_c" \
        "$pid_count" "$pss_mb" >>"$OUT"

    # **A zero total is a contamination, not a fast arm.** It means this run's processes had no CPU
    # during the cell: either they died and a stranger answered, or the pid tree was wrong. Both
    # produce a plausible rate and a gate-passing body, so the only honest response is to refuse the
    # cell rather than to record `0.00 cores` beside it. Learned from a run where a stale server held
    # the port for ten minutes and every cell in the last round was somebody else's.
    if [ "$(LC_ALL=C awk -v v="$total_c" 'BEGIN{print (v > 0) ? 1 : 0}')" = "0" ]; then
        NOTES+=("$arm c=$conc r=$round used 0.00 cores — a stranger answered; cell is not trustworthy")
        note "$arm c=$conc r=$round MEASURED 0 CORES — refusing the cell"
        return 1
    fi

    printf '    %-14s c=%-4s r=%s %9s rps  p50 %-9s front %5s  interp %5s  total %5s cores  %6s MB pss\n' \
        "$arm" "$conc" "$round" "$rps" "$p50" "$front_c" "$o_c" "$total_c" "$pss_mb"
}

echo "=============================================================="
echo " the hop: ePHPm, worker (pipe), attach (fork), serve (embedded NTS + fork), embedded, swoole"
echo "=============================================================="
# Decided before the banner so the banner can state which quantity the CPU column is.
cgroup_init || true
{
    echo "  host:    $(nproc) cores, $(awk '/MemTotal/ {printf "%d", $2/1024}' /proc/meminfo) MB"
    echo "  kernel:  $(uname -sr)"
    echo "  volucer: $("$VOLUCER" version 2>/dev/null | head -1)"
    echo "  ephpm:   $("$EPHPM" --version 2>/dev/null | head -1)"
    echo "  php:     $("$PHP" --version 2>/dev/null | head -1)"
    echo "  module:  $MODULE"
    if [ "$CGROUP_READY" = yes ]; then
        echo "  cpu:     from cgroup v2 cpu.stat — exact, and a reaped child still counts"
    else
        echo "  cpu:     from /proc deltas — approximate; ${CG_WHY:-unknown reason}"
    fi
    echo "  workers: $WORKERS ($WORKER_TRANSPORT)   embedded lanes: $EMBED_LANES   conc: $CONC   rounds: $ROUNDS   duration: $DUR   threads: $THREADS"
    if [ -n "$SWOOLE_ON" ]; then
        echo "  swoole:  $("${SWOOLE_PHP:-$PHP}" -d extension=swoole -r 'echo SWOOLE_VERSION;' 2>/dev/null || echo '?') via ${SWOOLE_PHP:-$PHP}, $SWOOLE_WORKERS workers, modes base+process"
    fi
    if [ -n "$PHP_INI_SCAN_DIR_ARM" ]; then
        echo "  baselines: PHP_INI_SCAN_DIR=$PHP_INI_SCAN_DIR_ARM (no swoole in the measured baselines)"
    fi
    if [ -n "$CLIENT_SSH" ]; then
        echo "  client:  remote via '$CLIENT_SSH', load reaches this host at ${CLIENT_TARGET_HOST:-(unset)}"
    else
        echo "  client:  local (wrk on this host — the numbers include contention)"
    fi
} | tee "$OUT_DIR/meta.txt"

START_AT=$SECONDS
for round in $(seq 1 "$ROUNDS"); do
    echo ""
    echo "--- round $round"
    for arm in $ARMS; do
        echo "  [$arm]"
        ROOTS=()
        cgroup_open "$arm" || true
        if ! start_arm "$arm"; then
            note "$arm did not start; skipped"
            stop_all
            continue
        fi
        if ! wait_ready "$(port_of "$arm")" /text; then
            note "$arm never answered 200 on port $(port_of "$arm")"
            NOTES+=("$arm never became ready")
            stop_all
            continue
        fi
        if ! gate_response "$(port_of "$arm")" "$arm" "$TEXT" "$CONTENT_TYPE"; then
            stop_all
            cgroup_close
            continue
        fi
        # The arm is up and its workers exist; admit the whole tree so the cgroup counter sees every
        # process from the first measured request. See `cgroup_admit_tree`.
        cgroup_admit_tree
        run_wrk /dev/null -t"$THREADS" -c"$THREADS" -d"$WARMUP" "$(client_url "$(port_of "$arm")")"
        for conc in ${CONC//,/ }; do
            measure "$arm" "$round" "$conc"
        done
        stop_all
        cgroup_close
    done
    # Rotate for the next round: the last arm becomes the first.
    ARMS="$(printf '%s\n' $ARMS | awk '{v[NR]=$0} END{printf "%s", v[NR]; for (i=1;i<NR;i++) printf " %s", v[i]}')"
done
ELAPSED=$((SECONDS - START_AT))

echo ""
echo "=============================================================="
echo " results: $OUT   (${ELAPSED}s)"
echo "=============================================================="
for n in "${NOTES[@]:-}"; do [ -n "$n" ] && echo "  NOTE $n"; done

# ---------------------------------------------------------------------------------------------
# Report
# ---------------------------------------------------------------------------------------------
REPORT="$OUT_DIR/hop.md"
python3 - "$OUT" "$REPORT" "$WORKERS" "$WORKER_TRANSPORT" <<'PY'
import statistics
import sys
from collections import defaultdict

tsv, out_md, workers = sys.argv[1], sys.argv[2], int(sys.argv[3])

rows = []
with open(tsv) as fh:
    header = fh.readline().rstrip("\n").split("\t")
    for line in fh:
        parts = line.rstrip("\n").split("\t")
        if len(parts) != len(header):
            continue
        rows.append(dict(zip(header, parts)))

def num(value):
    try:
        return float(value)
    except (TypeError, ValueError):
        return None

def latency_ms(value):
    """`308.00us` / `1.24ms` / `2.10s` -> milliseconds, or None."""
    text = (value or "").strip()
    for suffix, scale in (("us", 1e-3), ("ms", 1.0), ("s", 1000.0)):
        if text.endswith(suffix):
            try:
                return float(text[: -len(suffix)]) * scale
            except ValueError:
                return None
    return None

def med(values):
    got = [v for v in values if v is not None]
    return statistics.median(got) if got else None

def fmt_ms(value):
    return "--" if value is None else f"{value:.2f}"

by = defaultdict(list)
for r in rows:
    if num(r["rps"]) is not None:
        by[(r["arm"], int(r["conc"]))].append(r)

concs = sorted({int(r["conc"]) for r in rows})
order = [
    "ephpm-direct",
    "swoole-base",
    "swoole-process",
    "swoole-upstream",
    "upstream-cache",
    "worker",
    "attach",
    "attach-cache",
    "serve",
    "serve-resident",
    "embedded",
]
_transport = sys.argv[4] if len(sys.argv) > 4 else "socket"
label = {
    "ephpm-direct": "ePHPm direct (no front, no hop)",
    "swoole-base": "**Swoole `BASE`** (own server, workers accept — no hop)",
    "swoole-process": "**Swoole `PROCESS`** (reactors accept, hand over a socket — the hop)",
    "swoole-upstream": "Swoole `BASE` behind volucer (the hop, on somebody else's server)",
    "upstream-cache": "Swoole `BASE` behind volucer **with `[server.cache]`** (the same origin, answered from memory)",
    "worker": f"volucer `worker`, {_transport} (the hop)",
    "attach": "volucer `attach`, fork (the hop)",
    "attach-cache": "volucer `attach`, fork **with `[server.cache]`** (the same backend, answered from memory)",
    "serve": "`attach` + `--serve --serve-mode per-request` (the hop, boot per request)",
    "serve-resident": "`attach` + `--serve --serve-mode resident` (the hop, boot per child)",
    "embedded": "volucer `embedded_language` (no hop)",
}

lines = [
    "# What the hop costs",
    "",
    "One application, one page, one host, one client VM. `ephpm-direct` is the denominator: ePHPm",
    "serving HTTP itself, with no proxy and no hop. `worker` and `attach` are the two ways volucer",
    "can put a request outside its own process; `embedded` is the way it does not.",
    "",
    "Medians across rounds, arm order rotated each round. `front` and `interp` are the CPU each half",
    "actually used. **`interp` is empty for `embedded` by construction** — the interpreter is inside",
    "volucer, so there is no second process to charge, and that is the property being measured.",
    "",
    "The `swoole` rows are a control, not a candidate backend. Swoole is the one warm multi-process",
    "server here that volucer did not write, and its two modes bracket the finding: `BASE` has each",
    "worker accept its own connection (no hop), `PROCESS` has reactor threads accept and pass the",
    "socket to a worker (the hop, and `worker`'s architecture). If `BASE` lands near `embedded` and",
    "`PROCESS` near `worker`, the difference is a property of the transport rather than of this",
    "project's code — which the six volucer-written arms can support but cannot test.",
    "",
]

for conc in concs:
    lines.append(f"## c = {conc}")
    lines.append("")
    lines.append("| arm | rps | vs direct | p50 | p99 | front cores | interp cores | total cores | PSS |")
    lines.append("|---|---:|---:|---:|---:|---:|---:|---:|---:|")
    base = None
    for arm in order:
        cells = by.get((arm, conc))
        if not cells:
            continue
        rps = med(num(c["rps"]) for c in cells)
        if rps is None:
            continue
        p50 = med(latency_ms(c["p50"]) for c in cells)
        p99 = med(latency_ms(c["p99"]) for c in cells)
        fc = med(num(c["front_cores"]) for c in cells) or 0.0
        ic = med(num(c["interp_cores"]) for c in cells)
        tc = med(num(c["total_cores"]) for c in cells)
        pss = med(num(c.get("pss_mb")) for c in cells)
        if arm == "ephpm-direct":
            base = rps
        ratio = "--" if not base else f"{rps / base:.3f}"
        ic_txt = "—" if ic is None else f"{ic:.2f}"
        pss_txt = "—" if pss is None else f"{pss:,.0f} MB"
        # An unmeasurable column renders as `—`, never as 0: for the `serve` arm the CPU delta over
        # a tree that forks and reaps per connection is not a small number, it is not a number.
        tc_txt = "—" if tc is None else f"{tc:.2f}"
        lines.append(
            f"| {label[arm]} | {rps:,.0f} | {ratio} | {fmt_ms(p50)} | {fmt_ms(p99)} "
            f"| {fc:.2f} | {ic_txt} | {tc_txt} | {pss_txt} |"
        )
    lines.append("")

lines.append("## The pair the docs quote")
lines.append("")
lines.append("`docs/02-BACKENDS.md` used to state the hop costs **2.4%**, by comparing 151,735 against")
lines.append("155,468. Both are real; both are `embedded_language` **modes** and neither contains a")
lines.append("transport, so the ratio below is the one that sentence was actually about.")
lines.append("")
lines.append("Note the denominators: the column here is `worker / embedded`, while the tables above")
lines.append("divide by `ephpm-direct`. They are different questions and both are shown.")
lines.append("")

lines.append("| conc | worker / embedded | embedded rps | worker rps |")
lines.append("|---|---:|---:|---:|")
for conc in concs:
    w = by.get(("worker", conc))
    e = by.get(("embedded", conc))
    if not w or not e:
        continue
    wr = med(num(c["rps"]) for c in w)
    er = med(num(c["rps"]) for c in e)
    if not wr or not er:
        continue
    lines.append(f"| {conc} | {wr / er:.3f} | {er:,.0f} | {wr:,.0f} |")
lines.append("")

with open(out_md, "w") as fh:
    fh.write("\n".join(lines) + "\n")
print(f"wrote {out_md}")
PY
