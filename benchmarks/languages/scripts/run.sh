#!/usr/bin/env bash
# The language benchmark: one constant page, nine arms, two deployment models.
#
#   attach    volucer dials a relay; a supervisor that owns the application forked one child per
#             dialled connection. PHP, Python, Ruby.
#   upstream  volucer relays HTTP to an origin that runs its own loop. Python, Ruby, Node.js.
#
#   scripts/run.sh                 the published grid
#   scripts/run.sh --smoke         start, gate, count, and stop — no measurement
#
# The comparison this benchmark supports is the within-language pair: same framework, same page,
# same process count, different transport and memory model. The cross-language column is
# "framework + runtime + server" and is published as such.
#
# **Holding the process count equal does not hold the in-flight request count equal**, and this
# harness says so in three places rather than one. An `attach` child serves exactly one request at
# a time; a threaded or event-loop origin worker serves many. So the measured origin (`*-upstream`)
# is faster than `attach` at the same process count mostly because it is more concurrent, and the
# per-language pair carries a `*-serial-upstream` control — a server with the same process count
# and one request per process — for the cell where the comparison is actually about transport.
#
# Environment (defaults in brackets):
#
#   ROUNDS       timed rounds per arm                        [3]
#   CONC         wrk concurrency levels, comma separated    [4,8,16,32,64]
#     WORKERS is always added if it is absent, because `CONC=WORKERS` is the only cell where the
#     two models have the same number of requests in flight. See `WORKERS` below.
#   DUR          wrk duration per cell                      [10s]
#   WARMUP       first touch, discarded                     [2s]
#   THREADS      wrk threads, fixed across cells            [nproc]
#   WORKERS      processes per arm                          [nproc]
#     One number, two meanings, and they agree: how many processes serve. On `attach` it is the
#     connections volucer dials and therefore the children the supervisor forks — one number,
#     both sides, because the supervisor forks per accepted connection. On `upstream` it is the
#     origin's own worker count. What the number does *not* fix is how many requests each process
#     serves at once: an attach child serves exactly one, a threaded or event-loop origin worker
#     serves several. That gap is the origin's own concurrency, and it is why the serial control
#     arms exist.
#   VOLUCER      the binary under test      [$HOME/volucer-bench/target/release/volucer]
#   PHP PYTHON RUBY NODE   interpreters     [from PATH]
#   RUNDIR       TSV, meta, logs, configs    [benchmarks/languages/results]
#   ROUND_ROBIN  interleave arms and rotate [1]
#
# Two shapes are refused rather than reported, because each would produce a plausible table of
# the wrong thing:
#
#   - xdebug loaded in PHP. This repository measured it as roughly a 2x difference, which looks
#     exactly like a server result.
#   - a checkout on a network or WSL-bridge filesystem, where every require/import in every boot
#     path is a round trip charged to every arm.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BENCH="$(dirname "$HERE")"
ROOT="$(dirname "$(dirname "$BENCH")")"
# shellcheck source=lib.sh
. "$HERE/lib.sh"

# ---------------------------------------------------------------------------------------------
# Settings
# ---------------------------------------------------------------------------------------------
SMOKE=0
[ "${1:-}" = "--smoke" ] && SMOKE=1

ROUNDS="${ROUNDS:-3}"
CONC="${CONC:-4,8,16,32,64}"
DUR="${DUR:-10s}"
WARMUP="${WARMUP:-2s}"
THREADS="${THREADS:-$(nproc 2>/dev/null || echo 4)}"
WORKERS="${WORKERS:-$(nproc 2>/dev/null || echo 4)}"
ROUND_ROBIN="${ROUND_ROBIN:-1}"

# Which cores the *server* may run on, as a `taskset` cpu list. Empty means "no affinity", which
# is the ordinary case and correct for a ratio measured against a fixed client.
#
# **A saturation run needs this, and that is not obvious until the numbers are checked.** `wrk`
# runs `THREADS` threads on the same host as the server, so at every concurrency level the client
# and the server are competing for one set of cores. Two things follow, and both of them hide:
#
#   - The server's measured `cores` is its *share* of a contended box, not its headroom. A run
#     reporting "46% CPU" reads like the host had half its capacity spare when in fact the client
#     was using the other half.
#   - `c` becomes the limit before the CPU does. At `c=96, p50=0.98 ms` the concurrency ceiling is
#     `96 / 0.00098 = 97,959 rps`, and the measured rate was 91,646 — the run was 94% of what `c`
#     allowed, so raising `w` could not have helped and the CPU never became the limit.
#
# Pinning the server to a subset and leaving the client unpinned (or pinned to the rest) means the
# server's `cores` figure is its own, so "saturated" means what it says. `rps_per_core` is then a
# property of the server rather than of the argument between two tenants.
SERVER_CPUS="${SERVER_CPUS:-}"
CLIENT_CPUS="${CLIENT_CPUS:-}"

# Where the load generator runs. Empty means "here", which is the default and the historical
# behaviour: `wrk` is started locally and its CPU is excluded from every `cores` figure by not
# being in `ROOTS`.
#
# **A remote client is the honest answer to the same problem `SERVER_CPUS` addresses, and it is a
# better one on a small host.** Pinning the server to a subset and the client to the rest still
# makes them tenants of one machine: the two halves share an LLC, a memory controller and a
# scheduler, so "the server used 2.3 cores" is measured in the presence of a client fighting for
# the same cache. On this project's 6-core laptop that contention was worth 22% of the front-end's
# CPU per request — large enough to swamp the difference being measured.
#
# `CLIENT_SSH` is an ssh destination (`user@host`) whose `wrk` drives the load. When it is set:
#   - the cell URL targets `CLIENT_TARGET_HOST` (default: this host's own address) instead of
#     127.0.0.1, because 127.0.0.1 on the client is the client;
#   - readiness and body verification still run **locally**, so a broken arm is caught before it
#     is measured rather than reported as a fast 502;
#   - `CLIENT_CPUS` is applied on the remote side if `taskset` is available there;
#   - the client's CPU no longer appears anywhere in the figures, by construction.
#
# **The link is a hard requirement, not a formality: a client that cannot carry the rate is the
# limiting factor and the run measures the network instead of the server.** Measured on this
# project's hardware, a WiFi link topped out at ~40k rps for 59-byte responses -- below every rate
# in the published table -- while wired Ethernet carried 342 Mbit/s and the same client reached
# 100k. Neither `wrk` nor `bombardier` was the limit there; the link was. So check the link
# before trusting a remote run: if the client's own loopback cannot beat the rates in the table,
# a remote cell is a measurement of the cable.
CLIENT_SSH="${CLIENT_SSH:-}"
CLIENT_TARGET_HOST="${CLIENT_TARGET_HOST:-}"

# The address the *server* binds. `127.0.0.1` by default, which is the ordinary case and keeps the
# front-end off the network entirely.
#
# It has to be 0.0.0.0 (or a specific routable address) whenever `CLIENT_SSH` is set, because a
# server on `127.0.0.1` is reachable only from the machine it runs on: the remote client would
# connect to *its own* loopback and get a refusal, which looks exactly like a broken arm. Derived
# from `CLIENT_SSH` rather than required separately, so the two cannot disagree — a remote client
# and a loopback bind is never a configuration anyone wants.
SERVER_BIND="${SERVER_BIND:-}"
if [ -z "$SERVER_BIND" ]; then
    if [ -n "$CLIENT_SSH" ]; then SERVER_BIND="0.0.0.0"; else SERVER_BIND="127.0.0.1"; fi
fi

# How many file descriptors the benchmark may hold. Empty means "leave the host alone".
#
# **A saturation run needs this, and its absence produces a bug report against the wrong thing.**
# Each in-flight request holds a client socket and an origin socket, so a few hundred connections
# plus volucer's own descriptors is enough to exhaust the default soft limit: `ulimit -n` is
# **1024** on a stock Ubuntu login shell. The failure is not a refusal — the accept path returns
# `Too many open files (os error 24)`, the connection is dropped, and the client records a non-2xx
# or a socket error. That reads exactly like a server that cannot handle the load. Measured on the
# VM: at `c=768` the run reported 256 non-2xx responses with the limit at 1024, and **zero** with
# it at 65536 — at the same throughput, so the rate was never the problem.
FD_LIMIT="${FD_LIMIT:-}"

# `c = WORKERS` is the only concurrency at which both models have the same number of requests in
# flight, so it is never optional. Forcing it in here rather than documenting it means a run
# cannot produce a table that has no apples-to-apples cell in it.
#
# The rest of the ladder is what makes the difference legible: `attach` stops climbing once every
# child is busy — a fifth connection queues behind a slot — while a threaded or event-loop origin
# keeps climbing. The point where the attach curve flattens is the finding, and one concurrency
# level could not show it.
concurrency_levels() {
    local c found=0
    for c in ${CONC//,/ }; do
        [ "$c" = "$WORKERS" ] && found=1
    done
    if [ "$found" = "1" ]; then
        printf '%s\n' ${CONC//,/ } | sort -n | awk 'NR>1{printf ","} {printf "%s", $0}'
        return
    fi
    printf '%s\n' ${CONC//,/ } "$WORKERS" | sort -n | awk 'NR>1{printf ","} {printf "%s", $0}'
}
CONC="$(concurrency_levels)"

VOLUCER="${VOLUCER:-$HOME/volucer-bench/target/release/volucer}"
PHP="${PHP:-$(command -v php || true)}"
PYTHON="${PYTHON:-$(command -v python3 || command -v python || true)}"
RUBY="${RUBY:-$(command -v ruby || true)}"
NODE="${NODE:-$(command -v node || true)}"

# ePHPm, the PHP `upstream` arm's origin server. Not looked up on `PATH` by default: nothing
# installs it as a package, and a machine that happens to have a *different* PHP application
# server must not silently serve an arm named after this one. Set `EPHPM=/path/to/ephpm`.
EPHPM="${EPHPM:-$(command -v ephpm || true)}"

# nginx and php-fpm, for the two `php-nginx*` arms. Looked up on PATH because both are packaged
# and a run without them should say so once rather than fail per cell.
#
# **Neither is defaulted to a specific build.** The arms measure the pair (nginx version + PHP
# build), so both versions are recorded in `meta.txt`; a different host with a different nginx
# is a different arm, and stating it is more honest than pinning a binary the reader cannot
# reproduce.
NGINX_BIN="${NGINX_BIN:-$(command -v nginx || true)}"
FPM_BIN="${FPM_BIN:-$(command -v php-fpm8.5 || command -v php-fpm || true)}"

# Ruby's gems installed with `gem install --user-install` live in a directory that is not on PATH
# by default, and an origin command that names a gem's executable (`puma`, `falcon`, `agoo`) would
# then be a command that exists but cannot be found — volucer splits `command` on whitespace and
# runs the program directly, so a missing program is a startup failure rather than a shell
# fallback. Appending rather than prepending: only the *executables* need to be discoverable, and
# the interpreter itself must stay the one the harness resolved.
if [ -n "$RUBY" ]; then
    gem_bin="$("$RUBY" -e 'print(Gem.user_dir + "/bin")' 2>/dev/null || true)"
    if [ -n "$gem_bin" ] && [ -d "$gem_bin" ]; then
        case ":$PATH:" in
            *":$gem_bin:"*) : ;;
            *) PATH="$PATH:$gem_bin"; export PATH ;;
        esac
    fi
    unset gem_bin
fi

# `PHP_INI_SCAN_DIR` for every PHP process this run starts.
#
# xdebug and this repository's internal `psr` extension are both loaded from the host's conf.d,
# and neither can be removed with `-d`: `-d xdebug.mode=off` leaves the extension loaded, and the
# `psr` extension's untyped `LoggerInterface` fatals this checkout's app outright. The only way to
# exclude one is to point PHP at a scan directory that does not contain it.
#
# Empty means "leave the host's conf.d alone", which is the ordinary case on a machine without
# either. `run.sh` refuses to start when that turns out to be wrong, rather than measuring a
# debugger.
INI_SCAN_DIR="${INI_SCAN_DIR:-}"

# Whether the PHP arms run with OPcache's JIT compiler.
#
# **`on` by default, because that is what the published `/echo` matrix runs.** The two harnesses
# had silently diverged: `matrix.sh` uses `opcache.enable_cli=1` and supplies JIT through
# `PHP_INI_SCAN_DIR`, while this one set `opcache.enable_cli=0` for the attach supervisor — and with
# opcache off, JIT cannot run at all. A `/echo` cell measured here then read 84,218 rps against
# 98,837 for the identical server and settings, and that 17.4% gap looked like a regression when it
# was a configuration difference. Interleaved, three rounds each: JIT off 84,218 / 83,858 / 84,954,
# JIT on 98,837 / 98,740 / 99,100.
#
# The difference is application work, not the transport. JIT is worth **nothing** on this
# benchmark's own `/text` — three interleaved rounds across opcache-off, opcache-on and
# opcache+JIT gave medians of 82,927 / 82,782 / 83,242, a 0.4% spread, because a one-route
# constant-body page has no loop for tracing to compile. It is worth +17.4% on `/echo`, which
# dispatches through `apps/azera`'s 119-route table. Both are recorded in
# `benchmarks/languages/results/limits/CEILINGS.md`.
#
# So this is off by default only if you ask for it. `PHP_JIT=off` reproduces a pre-JIT run, and the
# probe in `write_php_supervisor_wrapper` fails the run if the setting did not take effect — a JIT
# flag that silently does nothing is how the 17.4% went unnoticed the first time.
PHP_JIT="${PHP_JIT:-on}"

# What `PHP_JIT=on` means: the tracing compiler, with a buffer large enough for a framework boot.
#
# `tracing` rather than `function` because tracing compiles hot *loops* — a router's match loop, a
# dispatcher's iteration — which is where `/echo`'s 17.4% comes from. Both are overridable so a
# bisect can pin a mode rather than edit this file.
PHP_JIT_MODE="${PHP_JIT_MODE:-$([ "$PHP_JIT" = "on" ] && echo tracing || echo disable)}"
PHP_JIT_BUFFER="${PHP_JIT_BUFFER:-$([ "$PHP_JIT" = "on" ] && echo 64M || echo 0)}"

# Proved by the supervisor wrapper's own probe and printed in `meta.txt`. Empty until then, and
# `${JIT_STATE:-...}` in the preflight so `set -u` is satisfied before an attach arm is started.
JIT_STATE=""

RUNDIR="${RUNDIR:-$BENCH/results}"
TEXT="$BENCH/text.txt"
# CONTENT_TYPE comes from lib.sh so the gate and the harness cannot disagree about it.

CFG="$RUNDIR/cfg"
LOG="$RUNDIR/log"
SOCK="$RUNDIR/sock"
RESULTS="$RUNDIR/languages.tsv"
META="$RUNDIR/meta.txt"
WINNER_ENV="$RUNDIR/origin-winner.env"

PORT_BASE="${PORT_BASE:-18600}"
# One port per arm, for the same reason `matrix.sh` gives: a cell that fails to stop must not be
# reachable from the next cell's URL, because every request would then be served by a stale pool
# at the wrong configuration and recorded as the new one.
PORT_PHP_ATTACH=$((PORT_BASE + 0))
PORT_PY_ATTACH=$((PORT_BASE + 1))
PORT_RB_ATTACH=$((PORT_BASE + 2))
PORT_PY_UP=$((PORT_BASE + 3))
PORT_RB_UP=$((PORT_BASE + 4))
PORT_NODE_UP=$((PORT_BASE + 5))
PORT_PY_SERIAL=$((PORT_BASE + 6))
PORT_RB_SERIAL=$((PORT_BASE + 7))
PORT_PHP_UP=$((PORT_BASE + 8))
# The two `nginx` arms. nginx cannot be fronted by volucer, so these are the only arms with a
# third-party reverse proxy in front, and they exist because "what does the front-end cost" has
# no answer from volucer-vs-volucer comparisons alone.
PORT_PHP_NGINX=$((PORT_BASE + 9))
PORT_PHP_NGINX_FPM=$((PORT_BASE + 11))

# The origin ports are a second range so an arm's front-end listener and its origin can never
# collide with each other or with another arm's.
ORIGIN_BASE=$((PORT_BASE + 10))
ORIGIN_PY=$((ORIGIN_BASE + 0))
ORIGIN_RB=$((ORIGIN_BASE + 1))
ORIGIN_NODE=$((ORIGIN_BASE + 2))
ORIGIN_PY_SERIAL=$((ORIGIN_BASE + 3))
ORIGIN_RB_SERIAL=$((ORIGIN_BASE + 4))
ORIGIN_PHP=$((ORIGIN_BASE + 5))
# php-fpm listens on a unix socket, not a port, so this exists only to keep the arm table's
# shape uniform; the FPM arm never binds it.
ORIGIN_PHP_FPM=$((ORIGIN_BASE + 6))

# The published grid: the six measured arms, then the two serial controls.
#
# The controls are not extra arms in the comparison — they are the cell the pair cannot answer on
# its own. `attach` serves one request per process; the measured origins serve many. A control
# server with the same process count and one request per process therefore puts the two models on
# the same footing, and what is left at that point is transport and process cost.
#
# They are measured at every concurrency level like everything else — the ladder shows a serial
# origin and `attach` saturating at the same point, which is the shape that proves the earlier
# gap was concurrency rather than transport.
ARMS_ALL="php-attach,python-attach,ruby-attach,php-upstream,python-upstream,ruby-upstream,node-upstream,python-serial-upstream,ruby-serial-upstream"

# The nginx arms are **not** in the published list, and the reason is reproducibility rather
# than confidence: they measure a third-party proxy whose version, build flags and event
# behaviour differ per distribution, so a published row would be a statement about this host's
# nginx. They are opt-in -- `ARMS=php-attach,php-nginx,php-nginx-fpm` -- and `meta.txt` records
# both versions beside the numbers so a reader knows what pair produced them.
ARMS_NGINX="php-nginx,php-nginx-fpm"
ARMS="${ARMS:-$ARMS_ALL}"

#: The arm whose rate is the per-language transport reference: the serial origin, not the measured
#: winner. Read by `report.py` to choose which arms the pair table compares at `c = WORKERS`.
SERIAL_OF="python-serial-upstream ruby-serial-upstream"

fail() {
    echo "FATAL: $*" >&2
    exit 1
}
note() {
    echo "  $*"
}
record() { # text
    echo "$*" | tee -a "$META"
}

mkdir -p "$CFG" "$LOG" "$SOCK"
: > "$META"

# Stamped configs are rebuilt from templates on every start, so a stale one can only ever be read
# by accident. Clearing them is not tidiness: a config left by an earlier — possibly buggy —
# version of this harness once survived into a run and made an arm fail on a `command` line no
# template contained, which reads exactly like a broken server. Anything a run needs is stamped
# before it is started.
rm -f "$CFG"/*.toml 2>/dev/null

# ---------------------------------------------------------------------------------------------
# Arm table. One row per arm: model, port, origin port, interpreter, directory.
# ---------------------------------------------------------------------------------------------
arm_model() {
    case "$1" in
        *-attach)   echo attach ;;
        *-nginx)    echo upstream ;;
        *-upstream) echo upstream ;;
    esac
}

# `serial` is a property of the *origin's* concurrency model, not a third deployment model: a
# serial arm is an `upstream` arm whose server serves one request per process. It is recorded in
# its own column so the report can find the controls without parsing arm names.
arm_serial() {
    case "$1" in
        *-serial-upstream) echo 1 ;;
        *)                 echo 0 ;;
    esac
}

arm_language() {
    case "$1" in
        php-*)  echo PHP ;;
        python-*) echo Python ;;
        ruby-*) echo Ruby ;;
        node-*) echo Node.js ;;
    esac
}

arm_port() {
    case "$1" in
        php-attach)          echo "$PORT_PHP_ATTACH" ;;
        python-attach)       echo "$PORT_PY_ATTACH" ;;
        ruby-attach)         echo "$PORT_RB_ATTACH" ;;
        php-upstream)        echo "$PORT_PHP_UP" ;;
        php-nginx)           echo "$PORT_PHP_NGINX" ;;
        php-nginx-fpm)       echo "$PORT_PHP_NGINX_FPM" ;;
        python-upstream)     echo "$PORT_PY_UP" ;;
        ruby-upstream)       echo "$PORT_RB_UP" ;;
        node-upstream)       echo "$PORT_NODE_UP" ;;
        python-serial-upstream) echo "$PORT_PY_SERIAL" ;;
        ruby-serial-upstream)   echo "$PORT_RB_SERIAL" ;;
    esac
}

arm_origin_port() {
    case "$1" in
        php-upstream)           echo "$ORIGIN_PHP" ;;
        # Both nginx arms reach a PHP origin: ePHPm over HTTP for `php-nginx`, php-fpm over
        # FastCGI for `php-nginx-fpm`. Each gets its own origin port so the two can be compared
        # in one run without the second one's origin answering the first one's requests.
        php-nginx)              echo "$ORIGIN_PHP" ;;
        php-nginx-fpm)          echo "$ORIGIN_PHP_FPM" ;;
        python-upstream)        echo "$ORIGIN_PY" ;;
        ruby-upstream)          echo "$ORIGIN_RB" ;;
        node-upstream)          echo "$ORIGIN_NODE" ;;
        python-serial-upstream) echo "$ORIGIN_PY_SERIAL" ;;
        ruby-serial-upstream)   echo "$ORIGIN_RB_SERIAL" ;;
    esac
}

arm_relay() { # arm
    echo "$SOCK/$(arm_slug "$1").relay"
}

# A unix socket path is capped at 107 bytes, and the failure when it is exceeded is not a useful
# one: the supervisor throws inside `listen()`, the harness reports "the supervisor never created
# <path>", and the arm is recorded as not having started.
#
# Two things make the limit bind tighter than the configured path suggests, and both are checked:
#
#   - The Python supervisor binds `{path}.{pid}.new` and `rename(2)`s it onto the configured path
#     (its hand-over dance — see `volucer_worker/supervisor.py`). The temporary sibling is ~12
#     bytes longer, so a path that fits can still fail.
#   - The relay basename is an arm slug rather than the full arm name, because
#     `python-serial-upstream` alone would spend 22 of the 107 bytes.
#
# Reported before anything is started, with both lengths, because the only fix is to move the run
# directory — and a reader told "the supervisor never started" will look at PHP instead.
check_relay_paths() {
    local arm path len temp
    for arm in ${ARMS//,/ }; do
        case "$(arm_model "$arm")" in
            attach) ;;
            *) continue ;;
        esac
        path="$(arm_relay "$arm")"
        len=${#path}
        # `.` + a 7-digit pid + `.new`
        temp=$((len + 13))
        if [ "$len" -le 107 ] && [ "$temp" -le 107 ]; then
            continue
        fi
        fail "the relay socket path does not fit in 107 bytes (a unix socket's limit):
       configured: $len bytes  $path
       temporary:  $temp bytes (the Python supervisor binds '\$path.\$PID.new' first)
       Shorten RUNDIR. The relay lives at \$RUNDIR/sock/, so a run directory nested one
       level deeper than the published one can exceed the limit without changing anything
       else about the run."
    done
}

# ---------------------------------------------------------------------------------------------
# Preflight
# ---------------------------------------------------------------------------------------------
volucer_ref() {
    local dir
    dir="$(cd "$(dirname "$VOLUCER")/../.." 2>/dev/null && pwd)"
    if [ -n "$dir" ] && [ -d "$dir/.git" ]; then
        local ref
        ref="$(cd "$dir" && git rev-parse --short HEAD 2>/dev/null)"
        local dirty
        dirty="$(cd "$dir" && git status --porcelain 2>/dev/null | head -1)"
        if [ -n "$ref" ]; then
            [ -n "$dirty" ] && echo "$ref (working tree modified)" && return 0
            echo "$ref"
            return 0
        fi
    fi
    echo "(untraceable: no git checkout at $dir)"
}

# The interpreter's version, and a refusal when it is missing. An arm that cannot start should be
# a named error before the run rather than a `SKIP` row that reads like a broken server.
need() { # name value purpose
    local name="$1" value="$2" purpose="$3"
    if [ -z "$value" ] || ! command -v "$value" >/dev/null 2>&1; then
        fail "$name is not on PATH, and $purpose needs it. Set $name=/path/to/it."
    fi
}

preflight() {
    # A checkout on a foreign filesystem would charge its own reads to every arm. Refused here
    # rather than discovered in the numbers.
    refuse_foreign_fs "$ROOT" || exit 1

    # Raise the descriptor limit before anything is started, because the child inherits it and a
    # limit applied afterwards would not reach the server that needs it. `ulimit -n` cannot raise
    # past the hard limit, so the result is re-read and the run stops if the ask was not granted
    # rather than measuring a lower ceiling than the one it reports.
    if [ -n "$FD_LIMIT" ]; then
        ulimit -n "$FD_LIMIT" 2>/dev/null || true
        local got
        got="$(ulimit -n)"
        [ "$got" -ge "$FD_LIMIT" ] 2>/dev/null || fail "asked for FD_LIMIT=$FD_LIMIT but the soft limit is $got.
       The hard limit is the ceiling; raise it with 'ulimit -Hn' as root or a systemd LimitNOFILE.
       A low limit surfaces as 'Too many open files' on the accept path and reads as a server that
       cannot take the load."
    fi

    [ -x "$VOLUCER" ] || fail "no volucer binary at $VOLUCER (set VOLUCER)"
    [ -f "$TEXT" ] || fail "no payload at $TEXT"
    check_relay_paths

    local arm
    for arm in ${ARMS//,/ }; do
        case "$arm" in
            php-*) need PHP "$PHP" "the $arm arm" ;;
            python-*) need PYTHON "$PYTHON" "the $arm arm" ;;
            ruby-*) need RUBY "$RUBY" "the $arm arm" ;;
            node-*) need NODE "$NODE" "the $arm arm" ;;
            *) fail "unknown arm '$arm' (known: $ARMS_ALL)" ;;
        esac
    done

    # **Every `upstream` arm's origin command is checked here, before anything is started.**
    #
    # `origin-winner.env` names an absolute interpreter and absolute paths, because `volucer` splits
    # `command` on whitespace and runs the program directly -- no shell, no PATH lookup. So a winner
    # written on another machine is not a slow arm, it is a `command` that does not exist, and
    # volucer refuses the backend with `the origin command ... does not exist`. Left to the run
    # that is a `SKIP` row and a stack of noise per arm; caught here it is one sentence naming the
    # file and the fix.
    #
    # This is the check that would have saved a debugging session: a committed `origin-winner.env`
    # pointed at `$ROOT/.venv/bin/python`, which this checkout has never had, and the failure
    # looked like a broken Python origin rather than a stale path from another host.
    check_origin_commands() {
        local arm prog
        for arm in ${ARMS//,/ }; do
            case "$arm" in *-upstream) ;; *) continue ;; esac
            prog="$(origin_command "$arm" | awk '{ print $1 }')"
            [ -n "$prog" ] || fail "$arm: origin_command produced nothing"
            if [ ! -x "$prog" ]; then
                fail "$arm: the origin command starts with '$prog', which is not executable.
       It comes from ${WINNER_ENV#"$ROOT"/} (written by the sweep on another host) or from the
       template default. Re-run scripts/sweep-origins.sh here, or set the interpreter explicitly:
         ORIGIN_COMMAND_PYTHON=\"\$(command -v python3) -m granian ...\""
            fi
        done
    }
    [ -f "$WINNER_ENV" ] || note "no $WINNER_ENV — the origin server is the template default, not a sweep winner"

    # The origin commands are sourced *before* the xdebug check below, because the Python attach
    # arm's interpreter is now the sweep winner's — a virtualenv — and `PYTHON` may point at a
    # different one. Both checks after this point have to look at the interpreter that will
    # actually run.
    if [ -f "$WINNER_ENV" ]; then
        # shellcheck source=/dev/null
        . "$WINNER_ENV"
    fi

    # Only meaningful once the winner env above has been sourced.
    check_origin_commands

    # **One interpreter per language, for every arm that language has.** The sweep's winner names
    # an absolute interpreter — usually a virtualenv's python, because that is where gunicorn and
    # granian are installed — while `PYTHON` is whatever `python3` resolves to. An `attach` arm and
    # a `serial-upstream` control running on a different interpreter from the arm they are
    # compared with is two variables changing instead of one. So the winner's interpreter becomes
    # the harness's, and a missing SDK is a named startup failure below rather than a `ModuleNotFoundError`
    # inside a supervisor that the cell records as "the arm did not start".
    local winner_python winner_ruby
    winner_python="$(serial_interpreter python)"
    winner_ruby="$(serial_interpreter ruby)"
    [ -x "$winner_python" ] && PYTHON="$winner_python"
    [ -x "$winner_ruby" ] && RUBY="$winner_ruby"

    # The SDKs, in the interpreters the arms will actually use. A worker SDK that is not installed
    # is not a server result: without this check the arm starts, the supervisor dies on its own
    # import, and the run records a `SKIP` that reads exactly like a broken arm. Named before the
    # first cell instead.
    for arm in ${ARMS//,/ }; do
        case "$arm" in
            python-attach)
                "$(serial_interpreter python)" -c 'import volucer_worker, falcon' 2>/dev/null || fail \
                    "the python-attach arm needs volucer-worker and falcon in $(serial_interpreter python).
       Install them with: $(serial_interpreter python) -m pip install -r $BENCH/python/requirements.txt"
                ;;
            ruby-attach)
                "$RUBY" -e 'require "volucer"; require "roda"' 2>/dev/null || fail \
                    "the ruby-attach arm needs volucer-worker and roda in $RUBY.
       Install them with: BUNDLE_GEMFILE=$BENCH/ruby/Gemfile bundle install"
                ;;
        esac
    done

    # xdebug in a benchmark measures the debugger. This repository measured it as roughly a 2x
    # difference, which reads as a server result; refusing is the only honest response.
    #
    # Probed through `INI_SCAN_DIR` when one is set, because that is how the arm will actually run
    # — `-d xdebug.mode=off` leaves the extension loaded, so checking the bare interpreter would
    # pass while every measurement ran with a debugger attached.
    if [ -n "$PHP" ] && [ -x "$PHP" ]; then
        local xd
        if [ -n "$INI_SCAN_DIR" ]; then
            xd="$(PHP_INI_SCAN_DIR="$INI_SCAN_DIR" "$PHP" -r 'echo extension_loaded("xdebug") ? "1" : "0";' 2>/dev/null)"
        else
            xd="$("$PHP" -r 'echo extension_loaded("xdebug") ? "1" : "0";' 2>/dev/null)"
        fi
        [ "$xd" = "1" ] && fail "$PHP loads xdebug${INI_SCAN_DIR:+ with INI_SCAN_DIR=$INI_SCAN_DIR}. Point
       PHP at a scan directory whose conf.d has no xdebug ini, e.g.
       INI_SCAN_DIR=/path/to/clean-conf.d (see the repository README's hazard 28). A debugger in
       a benchmark measures the debugger."
    fi

    {
        # The count is derived, not written down. It said "eight" for a whole published run after
        # the ninth arm was added, because a hand-maintained number is a number that drifts.
        echo "=== language benchmark: one constant page, $N_CELLS arms ==="
        echo "  host:        $(nproc) cores, $(awk '/MemTotal/ {printf "%d", $2/1024}' /proc/meminfo) MB"
        echo "  kernel:      $(uname -sr)"
        echo "  filesystem:  $(stat -f -c '%T' "$ROOT" 2>/dev/null) at $ROOT"
        "$PHP" --version 2>/dev/null | head -1 | sed 's/^/  php:         /'
        # Recorded because a JIT flag that did not take effect is invisible in every column of the
        # TSV, and it is worth 17.4% on /echo. The value comes from the supervisor wrapper's own
        # probe — the same process the arm runs — not from an ini query made here.
        #
        # **It describes `php-attach` only**, and saying so is a correction rather than pedantry:
        # the line used to read "php jit" for every run, so a `php-upstream`-only run printed
        # `jit-on` while the ePHPm origin it actually measured was stamped `opcache_jit =
        # "disable"`. The two arms' JIT states come from two different places and can disagree.
        echo "  php jit:     ${JIT_STATE:-(not probed: no attach arm)}   (attach child; PHP_JIT=$PHP_JIT, mode=$PHP_JIT_MODE)"
        "$PYTHON" --version 2>&1 | head -1 | sed 's/^/  python:      /'
        "$RUBY" --version 2>/dev/null | head -1 | sed 's/^/  ruby:        /'
        "$NODE" --version 2>/dev/null | head -1 | sed 's/^/  node:        /'
        # The PHP `upstream` arm's origin server is a separate runtime with its own version, and
        # its own PHP patch — `ephpm` links a Zend build in, so it can differ from `php` above.
        # Recording only one of them would leave the two PHP arms' interpreters unaccounted for.
        if [ -n "$EPHPM" ]; then
            "$EPHPM" --version 2>/dev/null | head -1 | sed 's/^/  ephpm:       /'
            # The origin's JIT mode, read from the template it will be stamped from. Without this
            # the only JIT figure in `meta.txt` is the attach child's, which is a different
            # process and may disagree — see the note on `php jit` above.
            echo "  ephpm jit:   $(awk -F' *= *' '/^opcache_jit/ {gsub(/"/, "", $2); print $2; f=1} END{if (!f) print "(unset: ephpms own default)"}' "$BENCH/conf/php-upstream.ephpm.toml.template") (origin; stamped into php-upstream.ephpm.toml)"
        else
            echo "  ephpm:       (not set; php-upstream cannot start)"
        fi
        # The two `php-nginx*` arms measure a pair, so both halves are recorded. A different nginx
        # on another host is a different arm, and the version is the only way a reader can tell.
        if [ -n "$NGINX_BIN" ]; then
            echo "  nginx:       $("$NGINX_BIN" -v 2>&1 | head -1)"
        else
            echo "  nginx:       (not set; php-nginx, php-nginx-fpm cannot start)"
        fi
        if [ -n "$FPM_BIN" ]; then
            echo "  php-fpm:     $("$FPM_BIN" -v 2>/dev/null | head -1)"
        else
            echo "  php-fpm:     (not set; php-nginx-fpm cannot start)"
        fi
        echo "  volucer:     $("$VOLUCER" version 2>/dev/null | head -1)"
        echo "  volucer ref: $(volucer_ref)"
        echo "  app ref:     $(cd "$ROOT" && git rev-parse --short HEAD 2>/dev/null || echo '(no git)')"
        echo "  arms:        $ARMS"
        echo "  workers:     $WORKERS ($(proc_kind attach) on attach, $(proc_kind upstream) on upstream)"
        echo "  in-flight:   attach 1 per child; the measured origins serve many per worker; the"
        echo "               *-serial-upstream arms pin their origin to 1 per worker, so c=$WORKERS is"
        echo "               the cell where all three models have the same number of requests in flight"
        echo "  endpoints:   /text"
        echo "  concurrency: $CONC   wrk threads: $THREADS   duration: $DUR   rounds: $ROUNDS"
        # **A remote client is the whole reason the numbers below are unsaturated, so it has to be
        # in the meta.** Without it a reader sees a 6-core host and assumes the generator shared
        # those cores — the configuration that produced the earlier, contention-bound table — and
        # has no way to tell the two runs apart.
        if [ -n "$CLIENT_SSH" ]; then
            echo "  client:      remote via '$CLIENT_SSH', load reaches this host at ${CLIENT_TARGET_HOST:-(unset)}"
            echo "               (the generator does NOT share this host's cores; only the wrk"
            echo "               command line and its output cross the ssh connection)"
        else
            echo "  client:      local (wrk on this host)"
        fi
        # Recorded because an unpinned run's `cores` is a share of a contended box, not headroom.
        # A table without this line cannot be read as a saturation result.
        if [ -n "$CLIENT_SSH" ]; then
            echo "  affinity:    server ${SERVER_CPUS:-(none)}   client ${CLIENT_CPUS:-(none; remote, so not this host)}"
        else
            echo "  affinity:    server ${SERVER_CPUS:-(none: client and server share every core)}   client ${CLIENT_CPUS:-(none)}"
        fi
        # Recorded because the default soft limit is 1024 on a stock login shell, and reaching it
        # shows up as non-2xx responses that read like a server that cannot take the load.
        echo "  fd limit:    ${FD_LIMIT:-(inherited: $(ulimit -n))}"
        if [ -f "$WINNER_ENV" ]; then
            sed 's/^/  origin winner: /' "$WINNER_ENV"
        fi
    } | tee -a "$META"
}

# ---------------------------------------------------------------------------------------------
# Starting an arm
# ---------------------------------------------------------------------------------------------
# Each arm records the pids it started in ROOTS; teardown walks that tree, so a leaked child of a
# leaked child is still this run's.
ROOTS=()

start_bg() { # logfile, then the command
    local log="$1"; shift
    # Affinity is applied at the root of the arm's tree and inherited by every child it forks or
    # spawns, so a pin covers the whole server without a second call per backend process.
    if [ -n "$SERVER_CPUS" ] && command -v taskset >/dev/null 2>&1; then
        taskset -c "$SERVER_CPUS" "$@" >>"$log" 2>&1 &
    else
        "$@" >>"$log" 2>&1 &
    fi
    ROOTS+=("$!")
}

# `wrk` pinned to the client's cores. Kept separate from `start_bg` because the client is not part
# of the arm and must not be in ROOTS: its CPU is deliberately excluded from every `cores` figure,
# and adding it to the tree would make the teardown wait for a finished benchmark.
#
# A remote client goes through the same seam, so every cell in a run is measured the same way
# whether `wrk` runs here or somewhere else, and `measure_cell` keeps its single parser. `--latency`
# output is identical over ssh, so the file it writes is byte-comparable with a local run's.
run_client() { # out-file, then wrk arguments
    local out="$1"; shift
    if [ -n "$CLIENT_SSH" ]; then
        local remote_taskset=""
        if [ -n "$CLIENT_CPUS" ]; then
            remote_taskset="taskset -c $CLIENT_CPUS "
        fi
        # `--latency` output is unchanged by the transport, so the file is byte-comparable with a
        # local run's and every existing reader keeps working. A non-zero ssh exit is written into
        # the file rather than swallowed, so a failed cell becomes a FAIL row instead of a zero.
        ssh -o BatchMode=yes -o ConnectTimeout=10 "$CLIENT_SSH" \
            "${remote_taskset}wrk $(printf '%q ' "$@")" >"$out" 2>&1 \
            || { printf 'client ssh failed (exit %s)\n' "$?" >>"$out"; }
    elif [ -n "$CLIENT_CPUS" ] && command -v taskset >/dev/null 2>&1; then
        taskset -c "$CLIENT_CPUS" wrk "$@" >"$out" 2>&1
    else
        wrk "$@" >"$out" 2>&1
    fi
}

# The address the client dials for an arm. Local runs keep `127.0.0.1`; a remote client needs an
# address it can reach, and getting this wrong is silent — the client would measure its own
# loopback and report a number for an arm it never touched.
client_url() { # port [path]
    local port="$1" path="${2:-/text}"
    if [ -n "$CLIENT_SSH" ] && [ -n "$CLIENT_TARGET_HOST" ]; then
        # Bracket an IPv6 literal; a bare `host:port` is ambiguous with a colon-separated v6 address.
        case "$CLIENT_TARGET_HOST" in
            *:*) printf 'http://[%s]:%s%s' "$CLIENT_TARGET_HOST" "$port" "$path" ;;
            *)   printf 'http://%s:%s%s' "$CLIENT_TARGET_HOST" "$port" "$path" ;;
        esac
    else
        printf 'http://127.0.0.1:%s%s' "$port" "$path"
    fi
}

# The path an arm answers on, and it is not always `/text`.
#
# The resident arms run an application with a router, so the page is `/text`. A per-request server
# -- php-fpm, and ePHPm's own `per_request` mode -- maps one script to one URL and has no router at
# all: `fastcgi_param SCRIPT_FILENAME` names the script and nothing consults the path. Asking such
# an arm for `/text` gets its 404, so the gate compares bytes rather than assuming a URL.
arm_path() {
    case "$1" in
        php-nginx-fpm) echo "/" ;;
        *)             echo "/text" ;;
    esac
}

# The PHP wrapper, for the same reason `matrix.sh` writes one: a worker started without the same
# opcache settings as the rest is a different measurement, not a different server. The scan
# directory goes in front as `env`, so it reaches the interpreter the wrapper execs.
write_php_wrapper() {
    PHP_WRAPPER="$CFG/php-languages"
    local scan=""
    [ -n "$INI_SCAN_DIR" ] && scan="env PHP_INI_SCAN_DIR=$INI_SCAN_DIR"
    cat > "$PHP_WRAPPER" <<WRAPPER
#!/bin/sh
exec $scan $PHP -d opcache.enable_cli=1 -d opcache.validate_timestamps=0 \\
    -d memory_limit=512M -d date.timezone=UTC -d display_errors=0 "\$@"
WRAPPER
    chmod +x "$PHP_WRAPPER"

    local got
    if [ -n "$INI_SCAN_DIR" ]; then
        got="$(PHP_INI_SCAN_DIR="$INI_SCAN_DIR" "$PHP" -r 'echo extension_loaded("xdebug") ? "dbg" : (@opcache_get_status(false) ? 1 : 0);' 2>/dev/null)"
    else
        got="$("$PHP_WRAPPER" -r 'echo @opcache_get_status(false) ? 1 : 0;' 2>/dev/null)"
    fi
    [ "$got" = "1" ] || fail "the PHP wrapper reports '$got', expected opcache active (1). Got 'dbg' means xdebug is still loaded under INI_SCAN_DIR=$INI_SCAN_DIR."
}

# A second wrapper, for the `attach` supervisor only, and the difference is the one thing the
# supervisor needs that a `worker` child does not.
#
# **`GRPC_ENABLE_FORK_SUPPORT=1`.** A PHP with the `grpc` extension loaded — which the distro's
# build is, and which this repository's own PHP-arm notes cover — installs an `atexit` handler that
# joins a gRPC thread that does not exist in a forked child. Every child then deadlocks in
# `exit()` and is never reaped. The symptom is not an error: the supervisor says "listening", the
# pool forks children, and the arm answers two requests and then stalls forever. Measured here,
# that is exactly what happened before this variable was set.
#
# **`opcache.enable_cli` follows `PHP_JIT`, and it used to be `0` unconditionally.** The reasoning
# was that a forked child inherits the bytecode the master compiled, so opcache in a child only pays
# to *write* a shared segment it never reads back. That is true of the *bytecode cache* and it is
# why the master still compiles before the fork. It is **not** true of the JIT: with
# `enable_cli=0` the engine never initialises the JIT buffer at all, so a forked child silently ran
# interpreted. Turning it on is worth +17.4% on `/echo` — see `PHP_JIT` above for the numbers.
write_php_supervisor_wrapper() {
    PHP_SUPERVISOR_WRAPPER="$CFG/php-attach-supervisor"
    local scan=""
    [ -n "$INI_SCAN_DIR" ] && scan="PHP_INI_SCAN_DIR=$INI_SCAN_DIR"
    # `opcache.enable_cli=1` only when the run asked for JIT: the JIT is initialised by the same
    # flag that enables opcache on the CLI SAPI, so asking for one without the other is the state
    # that produced a silent 17.4% difference between two harnesses.
    local oc=0
    [ "$PHP_JIT" = "on" ] && oc=1
    cat > "$PHP_SUPERVISOR_WRAPPER" <<WRAPPER
#!/bin/sh
exec env GRPC_ENABLE_FORK_SUPPORT=1 $scan $PHP \\
    -d opcache.enable_cli=$oc -d opcache.validate_timestamps=0 \\
    -d opcache.jit=$PHP_JIT_MODE -d opcache.jit_buffer_size=$PHP_JIT_BUFFER \\
    -d memory_limit=512M -d date.timezone=UTC -d display_errors=0 "\$@"
WRAPPER
    chmod +x "$PHP_SUPERVISOR_WRAPPER"

    # Prove both settings from the outside, because neither shows up in a 200: a supervisor with
    # grpc unset answers the first two requests and then hangs, and one with a stale scan dir
    # runs the whole arm under a debugger.
    #
    # A probe *file* rather than `-r`: the wrapper's `exec env NAME=value php` line is part of what
    # is being checked, and a probe that bypassed it would pass while the wrapper was wrong.
    #
    # The probe runs a hot loop before reading `opcache_get_status()`, because the JIT reports
    # `enabled` without having compiled anything — the honest question is whether the engine
    # *ran*, and a page too small to trace would answer "yes" to the wrong one.
    local out
    printf '<?php function hott($n){$s=0;for($i=0;$i<$n;$i++){$s+=($i*31)%%7;}return $s;} for($i=0;$i<20000;$i++){hott(80);} $j=@opcache_get_status(false)["jit"]??null; echo (extension_loaded("grpc") ? "grpc" : "nogrpc"), ":", getenv("GRPC_ENABLE_FORK_SUPPORT") ?: "unset", ":", @opcache_get_status(false) ? "oc-on" : "oc-off", ":", (($j["on"]??false) ? "jit-on" : "jit-off");' \
        > "$CFG/supervisor-probe.php"
    out="$("$PHP_SUPERVISOR_WRAPPER" "$CFG/supervisor-probe.php" 2>/dev/null)"
    # **No backticks in these messages.** They are double-quoted, so a backtick would be command
    # substitution — the first version of this check emitted
    # `opcache.enable_cli=0: command not found` and reported it as the failure instead of the
    # diagnostic, which is a good way to spend an hour on a gate rather than on a measurement.
    case "$PHP_JIT:$out" in
        on:*:oc-off:*) fail "PHP_JIT=on but the attach supervisor wrapper reports '$out'.
       opcache.enable_cli=0 means the JIT buffer is never initialised, so a forked child runs
       interpreted and the arm is up to 17.4% slower for a reason no column of the TSV shows." ;;
        on:*:jit-off) fail "PHP_JIT=on but the attach supervisor wrapper reports '$out'.
       Either the ini scan dir excluded opcache, or this PHP has no JIT; check PHP_JIT_MODE and
       PHP_JIT_BUFFER against php -i before trusting any PHP number." ;;
        off:*:oc-on) fail "PHP_JIT=off but the attach supervisor wrapper reports '$out'.
       A JIT-off run that leaves opcache on is a different measurement from a pre-JIT one." ;;
        off:*:jit-on) fail "PHP_JIT=off but the attach supervisor wrapper reports '$out'." ;;
    esac
    case "$out" in
        *:unset:*) fail "GRPC_ENABLE_FORK_SUPPORT is unset in the supervisor wrapper ('$out').
       Without it a forked PHP child with the grpc extension deadlocks in exit()." ;;
    esac
    JIT_STATE="$out"
}

# The origin command for the upstream arms: the sweep's winner, or the template default.
#
# **The port is part of the template, not of the command.** The sweep measures on the sweep's
# origin port and the run measures on the run's, so a command produced by the sweep must not name
# an address — otherwise every `upstream` arm in the run dials the sweep's port, finds nothing, and
# records a 502 as a server result. The command therefore carries a `{origin}` placeholder that is
# substituted here, and the sweep writes it with the placeholder intact.
#
# **`{origin}` must never appear inside a `${VAR:-default}` default.** `${…}` ends at the first
# unescaped `}`, and `{origin}` contains one: bash would close the expansion at the `}` of
# `{origin}` and then *append the rest of the intended default* to the value. With
# `ORIGIN_COMMAND_PYTHON` set to a granian line, the result was
#
#     … --working-dir /…/python app:app --chdir /…/python app:app}
#
# — granian was handed gunicorn's arguments, exited 2, and the arm recorded a startup failure that
# looked like a broken server. Resolving each variable into a local *first*, then substituting the
# placeholder into that local, keeps the placeholder out of every brace expansion.

# The interpreter the measured arm's own command uses, for the serial controls.
#
# A control has to differ from the thing it controls for in exactly one respect. The sweep's winner
# names an absolute interpreter — usually a virtualenv's python, because that is where gunicorn and
# granian are installed, whereas `run.sh`'s `PYTHON` is whatever `python3` resolves to. Running the
# control on the harness's interpreter and the arm on the virtualenv's would add a second variable
# and make the control worthless. The measured command's first word is reused whenever it names an
# executable file, which is the ordinary case; the harness's interpreter is the fallback for a run
# with no sweep winner.
serial_interpreter() { # language
    local cmd="" interp=""
    case "$1" in
        python) cmd="${ORIGIN_COMMAND_PYTHON:-}" ;;
        ruby)   cmd="${ORIGIN_COMMAND_RUBY:-}" ;;
        *)      return 1 ;;
    esac
    interp="${cmd%% *}"
    if [ -n "$interp" ] && [ -x "$interp" ]; then
        printf '%s' "$interp"
        return 0
    fi
    case "$1" in
        python) printf '%s' "$PYTHON" ;;
        ruby)   printf '%s' "$RUBY" ;;
    esac
}

origin_command() { # arm
    local cmd
    case "$1" in
        # ePHPm, and unlike the other three it is not configured on the command line: it reads a
        # TOML file, so the command names one that `start_arm` stamps from
        # `conf/php-upstream.ephpm.toml.template`. `{origin}` therefore appears twice in this arm —
        # once in the listen address inside that config, once as the proxy's `origin` — and both
        # come from `ORIGIN_PHP`, so a proxy pointed at a port the origin never bound is not
        # expressible here.
        #
        # `serve` rather than `install`/`start`: `serve` stays in the foreground, which is what a
        # supervised `command` origin requires (volucer spawns it in its own process group with
        # `PR_SET_PDEATHSIG`). The service subcommands would put the origin outside the harness's
        # process tree, where it holds the port across runs and survives teardown.
        #
        # `$EPHPM` is required rather than defaulted: there is no distro package to fall back on,
        # and a silent fallback to some other PHP server would rename the arm without renaming it.
        php-upstream)
            cmd="$EPHPM serve --config $CFG/php-upstream.ephpm.toml"
            ;;
        python-upstream)
            cmd="${ORIGIN_COMMAND_PYTHON:-}"
            if [ -z "$cmd" ]; then
                cmd="$PYTHON -m gunicorn --workers $WORKERS --bind 127.0.0.1:${ORIGIN_PY} --chdir $BENCH/python app:app"
            fi
            ;;
        ruby-upstream)
            cmd="${ORIGIN_COMMAND_RUBY:-}"
            if [ -z "$cmd" ]; then
                cmd="$RUBY -S puma -w $WORKERS -b tcp://127.0.0.1:${ORIGIN_RB} --dir $BENCH/ruby $BENCH/ruby/config.ru"
            fi
            ;;
        node-upstream)
            cmd="${ORIGIN_COMMAND_NODE:-}"
            if [ -z "$cmd" ]; then
                cmd="$NODE $BENCH/node/server.js --port ${ORIGIN_NODE} --workers $WORKERS --cluster reuseport"
            fi
            ;;
        # The two serial controls, and they are a measurement rather than a preference.
        #
        # `attach` serves one request per process, so a fair transport comparison needs an origin
        # that also serves one request per process. Both commands below are the *same applications*
        # the measured arms serve, on the same process count, with the server's own concurrency
        # pinned to a single request:
        #
        #   gunicorn    the `sync` worker class, which is one request at a time by definition. The
        #               arbiter is in the data path for both this and the measured origin, so no
        #               asymmetry is introduced there.
        #   puma        `-t 0:1` is at most one thread per worker; Puma defaults to `0:5`, which lets
        #               a worker serve several requests at once and is exactly what this removes.
        #
        # Deliberately **not** `-w 1`: the process count has to stay equal to the measured arms or
        # the control is a different deployment rather than a different concurrency model.
        #
        # **The interpreter is the measured arm's, not `$PATH`'s.** The sweep's winner names an
        # absolute interpreter — usually the virtualenv's python, because gunicorn and granian live
        # there and `run.sh`'s `PYTHON` is whatever `python3` resolves to. A control run on a
        # different interpreter than the arm it controls for is not a control; it is a second
        # variable. `serial_interpreter` reuses the measured command's first word when it is
        # executable, and falls back on the harness's own interpreter otherwise.
        #
        # Each command is one line. A backslash-newline inside double quotes is removed *together
        # with the newline*, so `--threads 1 \` followed by `--bind` would arrive as `1--bind` —
        # a startup failure that reads as a broken server.
        python-serial-upstream)
            cmd="$(serial_interpreter python) -m gunicorn --workers $WORKERS --worker-class sync --bind 127.0.0.1:${ORIGIN_PY_SERIAL} --chdir $BENCH/python app:app"
            ;;
        ruby-serial-upstream)
            cmd="$(serial_interpreter ruby) -S puma -w $WORKERS -t 0:1 -b tcp://127.0.0.1:${ORIGIN_RB_SERIAL} --dir $BENCH/ruby $BENCH/ruby/config.ru"
            ;;
        *) return 1 ;;
    esac

    # The sweep's command carries `{origin}` and `{workers}`; a built-in default carries neither.
    #
    # Both placeholders are substituted into a local, for the reason above: a literal `{origin}` in
    # the winner must become this run's port, and a default that already names one must be left
    # alone.
    #
    # **`{workers}` is what keeps the process count equal.** The sweep chooses a server, not a
    # process count: it measures every candidate at its own `WORKERS`, but a published run may use
    # a different one. A winner with `--workers 4` baked in once ran four origin processes beside
    # twelve attach children in the same table, which reads as a slow Python origin and is
    # actually a four-versus-twelve process count. A literal number left by an older sweep is
    # rewritten to this run's count for the same reason — a stale file must not silently change
    # what the run is measuring.
    #
    # Each worker flag is rewritten by name rather than by position, because the servers spell it
    # differently and a positional rewrite would corrupt a `--workers` that is not there.
    #
    # **`--threads` is deliberately not in this list.** It is Puma's *thread* count and takes
    # `min:max`, so rewriting it turned `--threads 0:5` into `--threads 12:5` — a corrupted server
    # command produced by a safety net that was trying to help. Only flags that unambiguously name
    # a worker count are listed, and a stale file using anything else keeps its number; that is the
    # right failure, because the sweep writes `{workers}` and the substitution above is the path
    # that matters.
    local workers_re='(-w |--workers |--count )([0-9]+)'
    case "$1" in
        php-upstream)           printf '%s' "${cmd//\{origin\}/$ORIGIN_PHP}" ;;
        python-upstream)        cmd="${cmd//\{workers\}/$WORKERS}"; cmd="$(printf '%s' "$cmd" | sed -E "s/$workers_re/\1$WORKERS/g")"; printf '%s' "${cmd//\{origin\}/$ORIGIN_PY}" ;;
        ruby-upstream)          cmd="${cmd//\{workers\}/$WORKERS}"; cmd="$(printf '%s' "$cmd" | sed -E "s/$workers_re/\1$WORKERS/g")"; printf '%s' "${cmd//\{origin\}/$ORIGIN_RB}" ;;
        node-upstream)          cmd="${cmd//\{workers\}/$WORKERS}"; cmd="$(printf '%s' "$cmd" | sed -E "s/$workers_re/\1$WORKERS/g")"; printf '%s' "${cmd//\{origin\}/$ORIGIN_NODE}" ;;
        python-serial-upstream) printf '%s' "${cmd//\{origin\}/$ORIGIN_PY_SERIAL}" ;;
        ruby-serial-upstream)   printf '%s' "${cmd//\{origin\}/$ORIGIN_RB_SERIAL}" ;;
    esac
}

start_arm() { # arm
    local arm="$1" port relay model
    port="$(arm_port "$arm")"
    model="$(arm_model "$arm")"

    case "$arm" in
        php-attach)
            relay="$(arm_relay "$arm")"
            rm -f "$relay"
            # The supervisor first, because volucer only dials: starting it second would make the
            # pool's boot fail on a socket that is not there yet, which reads as an `attach` bug
            # and is an ordering bug in the harness.
            start_bg "$LOG/$arm-supervisor.log" \
                "$PHP_SUPERVISOR_WRAPPER" "$BENCH/php/supervisor.php" "unix:$relay"
            if ! wait_socket "$relay"; then
                echo "  $arm: the supervisor never created $relay" | tee -a "$META" >&2
                tail -4 "$LOG/$arm-supervisor.log" 2>/dev/null | sed 's/^/    /' >&2
                return 1
            fi
            stamp "$BENCH/conf/attach.toml.template" "$CFG/$arm.toml" \
                "BIND=$SERVER_BIND" "PORT=$port" "APP_DIR=$BENCH/php" "RELAY=$relay" "WORKERS=$WORKERS"
            start_bg "$LOG/$arm.log" "$VOLUCER" serve -c "$CFG/$arm.toml"
            ;;
        python-attach)
            relay="$(arm_relay "$arm")"
            rm -f "$relay"
            start_bg "$LOG/$arm-supervisor.log" \
                "$PYTHON" "$BENCH/python/attach.py" "unix:$relay"
            if ! wait_socket "$relay"; then
                echo "  $arm: the supervisor never created $relay" | tee -a "$META" >&2
                tail -8 "$LOG/$arm-supervisor.log" 2>/dev/null | sed 's/^/    /' >&2
                return 1
            fi
            stamp "$BENCH/conf/attach.toml.template" "$CFG/$arm.toml" \
                "BIND=$SERVER_BIND" "PORT=$port" "APP_DIR=$BENCH/php" "RELAY=$relay" "WORKERS=$WORKERS"
            start_bg "$LOG/$arm.log" "$VOLUCER" serve -c "$CFG/$arm.toml"
            ;;
        ruby-attach)
            relay="$(arm_relay "$arm")"
            rm -f "$relay"
            start_bg "$LOG/$arm-supervisor.log" \
                "$RUBY" "$BENCH/ruby/attach.rb" "unix:$relay"
            if ! wait_socket "$relay"; then
                echo "  $arm: the supervisor never created $relay" | tee -a "$META" >&2
                tail -8 "$LOG/$arm-supervisor.log" 2>/dev/null | sed 's/^/    /' >&2
                return 1
            fi
            stamp "$BENCH/conf/attach.toml.template" "$CFG/$arm.toml" \
                "BIND=$SERVER_BIND" "PORT=$port" "APP_DIR=$BENCH/php" "RELAY=$relay" "WORKERS=$WORKERS"
            start_bg "$LOG/$arm.log" "$VOLUCER" serve -c "$CFG/$arm.toml"
            ;;
        php-upstream)
            # Two configs, because ePHPm's own listener is configured in a file rather than on the
            # command line. Both are stamped from the same `ORIGIN_PHP`, so the proxy's `origin`
            # and the origin's `listen` cannot disagree.
            stamp "$BENCH/conf/php-upstream.ephpm.toml.template" "$CFG/php-upstream.ephpm.toml" \
                "ORIGIN_PORT=$ORIGIN_PHP" "PHP_DIR=$BENCH/php" "WORKERS=$WORKERS"
            stamp "$BENCH/conf/php-upstream.toml.template" "$CFG/$arm.toml" \
                "BIND=$SERVER_BIND" "PORT=$port" "APP_DIR=$BENCH/php" "ORIGIN_PORT=$ORIGIN_PHP" \
                "ORIGIN_COMMAND=$(origin_command "$arm")" "PHP_DIR=$BENCH/php"
            start_bg "$LOG/$arm.log" "$VOLUCER" serve -c "$CFG/$arm.toml"
            ;;
        php-nginx)
            # nginx fronting ePHPm over HTTP, because ePHPm has no FastCGI accept mode.
            #
            # The origin is started here rather than by volucer, the one structural difference from
            # every other arm: an `upstream` arm normally hands its origin to the proxy via `command`.
            # nginx has no such feature, so the harness spawns it and `start_bg` puts it in ROOTS,
            # where teardown can reach it.
            stamp "$BENCH/conf/php-upstream.ephpm.toml.template" "$CFG/php-nginx.ephpm.toml" \
                "ORIGIN_PORT=$ORIGIN_PHP" "PHP_DIR=$BENCH/php" "WORKERS=$WORKERS"
            start_bg "$LOG/$arm-origin.log" \
                "$EPHPM" serve --config "$CFG/php-nginx.ephpm.toml"
            if ! wait_ready "$ORIGIN_PHP" "/text"; then
                echo "  $arm: the ePHPm origin never answered on $ORIGIN_PHP" | tee -a "$META" >&2
                return 1
            fi
            stamp "$BENCH/conf/php-nginx.conf.template" "$CFG/$arm.conf" \
                "WORKERS=$WORKERS" "BIND=$SERVER_BIND" "PORT=$port" "APP_DIR=$BENCH/php" \
                "ORIGIN_PORT=$ORIGIN_PHP" "RUNDIR=$RUNDIR" "ARM=$arm"
            start_bg "$LOG/$arm.log" \
                "$NGINX_BIN" -p "$RUNDIR" -c "$CFG/$arm.conf"
            ;;
        php-nginx-fpm)
            # nginx fronting php-fpm over FastCGI. One script, one URL: `fpm.php` is named by
            # `fastcgi_param SCRIPT_FILENAME`, so this arm answers on `/` rather than `/text`.
            pool_socket="$SOCK/$arm.sock"
            rm -f "$pool_socket"
            stamp "$BENCH/conf/php-nginx-fpm.pool.template" "$CFG/$arm.pool.conf" \
                "POOL=bench-$arm" "SOCKET=$pool_socket" "WORKERS=$WORKERS"
            stamp "$BENCH/conf/php-nginx-fpm.conf.template" "$CFG/$arm.conf" \
                "WORKERS=$WORKERS" "BIND=$SERVER_BIND" "PORT=$port" "APP_DIR=$BENCH/php" \
                "ORIGIN_PORT=$ORIGIN_PHP_FPM" "SOCKET=$pool_socket" "RUNDIR=$RUNDIR" "ARM=$arm"
            # The global block has to exist before php-fpm will read a pool, and FPM insists its
            # `error_log` be writable by the invoking user, so both are written per arm.
            printf '[global]\nerror_log = %s\npid = %s\ndaemonize = no\ninclude = %s\n' \
                "$LOG/$arm-fpm.log" "$SOCK/$arm-fpm.pid" "$CFG/$arm.pool.conf" \
                > "$CFG/$arm.fpm.conf"
            start_bg "$LOG/$arm-fpm-stdout.log" \
                "$FPM_BIN" -y "$CFG/$arm.fpm.conf"
            if ! wait_socket "$pool_socket"; then
                echo "  $arm: php-fpm never created $pool_socket" | tee -a "$META" >&2
                tail -6 "$LOG/$arm-fpm-stdout.log" 2>/dev/null | sed 's/^/    /' >&2
                return 1
            fi
            start_bg "$LOG/$arm.log" \
                "$NGINX_BIN" -p "$RUNDIR" -c "$CFG/$arm.conf"
            ;;
        python-upstream)
            stamp "$BENCH/conf/python-upstream.toml.template" "$CFG/$arm.toml" \
                "BIND=$SERVER_BIND" "PORT=$port" "APP_DIR=$BENCH/python" "ORIGIN_PORT=$ORIGIN_PY" \
                "ORIGIN_COMMAND=$(origin_command "$arm")" "PYTHON_DIR=$BENCH/python"
            start_bg "$LOG/$arm.log" "$VOLUCER" serve -c "$CFG/$arm.toml"
            ;;
        ruby-upstream)
            stamp "$BENCH/conf/ruby-upstream.toml.template" "$CFG/$arm.toml" \
                "BIND=$SERVER_BIND" "PORT=$port" "APP_DIR=$BENCH/ruby" "ORIGIN_PORT=$ORIGIN_RB" \
                "ORIGIN_COMMAND=$(origin_command "$arm")" "RUBY_DIR=$BENCH/ruby"
            start_bg "$LOG/$arm.log" "$VOLUCER" serve -c "$CFG/$arm.toml"
            ;;
        node-upstream)
            stamp "$BENCH/conf/node-upstream.toml.template" "$CFG/$arm.toml" \
                "BIND=$SERVER_BIND" "PORT=$port" "APP_DIR=$BENCH/node" "ORIGIN_PORT=$ORIGIN_NODE" \
                "ORIGIN_COMMAND=$(origin_command "$arm")" "NODE_DIR=$BENCH/node"
            start_bg "$LOG/$arm.log" "$VOLUCER" serve -c "$CFG/$arm.toml"
            ;;
        python-serial-upstream)
            stamp "$BENCH/conf/python-upstream.toml.template" "$CFG/$arm.toml" \
                "BIND=$SERVER_BIND" "PORT=$port" "APP_DIR=$BENCH/python" "ORIGIN_PORT=$ORIGIN_PY_SERIAL" \
                "ORIGIN_COMMAND=$(origin_command "$arm")" "PYTHON_DIR=$BENCH/python"
            start_bg "$LOG/$arm.log" "$VOLUCER" serve -c "$CFG/$arm.toml"
            ;;
        ruby-serial-upstream)
            stamp "$BENCH/conf/ruby-upstream.toml.template" "$CFG/$arm.toml" \
                "BIND=$SERVER_BIND" "PORT=$port" "APP_DIR=$BENCH/ruby" "ORIGIN_PORT=$ORIGIN_RB_SERIAL" \
                "ORIGIN_COMMAND=$(origin_command "$arm")" "RUBY_DIR=$BENCH/ruby"
            start_bg "$LOG/$arm.log" "$VOLUCER" serve -c "$CFG/$arm.toml"
            ;;
        *) fail "start_arm: unknown arm '$arm'" ;;
    esac
}

# ---------------------------------------------------------------------------------------------
# Teardown
# ---------------------------------------------------------------------------------------------
stop_arm() {
    local ids p i alive
    [ "${#ROOTS[@]}" -gt 0 ] || return 0
    # Collect the tree BEFORE signalling: a child re-parented to init after its parent dies no
    # longer has a PPID link back to this arm, so a tree walked afterwards would miss exactly the
    # processes that leaked.
    ids="$(tree_pids "${ROOTS[@]}")"
    for p in $ids; do kill -TERM "$p" 2>/dev/null; done
    for i in $(seq 1 60); do
        alive=0
        for p in $ids; do kill -0 "$p" 2>/dev/null && alive=1; done
        [ "$alive" = "0" ] && break
        sleep 0.25
    done
    # A pool that ignores SIGTERM must not survive into the next cell: a leaked origin holds a
    # port and competes for the cores under test.
    for p in $ids; do kill -0 "$p" 2>/dev/null && kill -KILL "$p" 2>/dev/null; done
    sleep 0.4
    ids="$(tree_pids "${ROOTS[@]}")"
    if [ -n "${ids// /}" ]; then
        record "LEAK $(echo $ids | wc -w) process(es) survived SIGKILL: $ids"
    fi
    ROOTS=()
    wait_ports_free
}

# A process being gone is not the same as its listener being gone, and the gap costs a whole
# cell: an aborted run left a volucer holding a port once, and the next run recorded eight FAIL
# rows — correctly, since serving behind another run's listener would have been worse.
wait_ports_free() {
    local i bound
    for i in $(seq 1 60); do
        bound="$(ss -ltn 2>/dev/null | awk -v base="$PORT_BASE" '
            NR > 1 {
                port = $4
                sub(/.*:/, "", port)
                if (port >= base && port < base + 20) n++
            }
            END { print n + 0 }')"
        [ "$bound" = "0" ] && return 0
        sleep 0.25
    done
    record "LISTENERS: benchmark port(s) still bound after teardown (base $PORT_BASE)"
    return 1
}

cleanup() {
    stop_arm
    # Anchored on this run directory, so this can only reach processes this run started — not a
    # stray supervisor somebody else is serving with.
    pkill -f "$SOCK" 2>/dev/null
    pkill -f "$BENCH/php/supervisor.php" 2>/dev/null
    pkill -f "$BENCH/python/attach.py" 2>/dev/null
    pkill -f "$BENCH/ruby/attach.rb" 2>/dev/null
    rm -f "$SOCK"/*.relay 2>/dev/null
}
trap cleanup EXIT INT TERM

# ---------------------------------------------------------------------------------------------
# Measurement
# ---------------------------------------------------------------------------------------------
sample_arm() { # arm phase conc [requests]
    local arm="$1" phase="$2" conc="$3" requests="${4:-0}" pids
    local back_pss back_rss back_n front_pss front_rss front_n

    pids="$(pids_of "${ROOTS[@]}")"
    [ -n "$pids" ] || return 0

    # The split is by executable name: every arm's tree holds exactly one `volucer` process, and
    # everything else is the application. Summing `volucer`'s PSS against the rest is simpler and
    # harder to get wrong than walking subtrees to find an origin's root.
    #
    # The process's own name is the `comm` field. `volucer` is what the binary was built as; a
    # renamed local build would show a different name and make the front-end column zero, which
    # is why the check below reports the split rather than trusting it.
    local -a front=() back=()
    for p in $pids; do
        if [ "$(cat "/proc/$p/comm" 2>/dev/null)" = "volucer" ]; then
            front+=("$p")
        else
            back+=("$p")
        fi
    done

    read -r front_pss front_rss front_n <<< "$(mem_sample "${front[@]:-}")"
    read -r back_pss back_rss back_n <<< "$(mem_sample "${back[@]:-}")"

    {
        printf '*\t%s\t%s\t%s\t%s\t%s' \
            "$arm" "$(arm_model "$arm")" "$phase" "$conc" "${requests:-0}"
        printf '\t%s\t%s\t%s' \
            "$(LC_ALL=C awk -v k="${back_pss:-0}" 'BEGIN{printf "%.1f", k/1024}')" \
            "$(LC_ALL=C awk -v k="${back_rss:-0}" 'BEGIN{printf "%.1f", k/1024}')" \
            "${back_n:-0}"
        printf '\t%s\t%s\t%s' \
            "$(LC_ALL=C awk -v k="${front_pss:-0}" 'BEGIN{printf "%.1f", k/1024}')" \
            "$(LC_ALL=C awk -v k="${front_rss:-0}" 'BEGIN{printf "%.1f", k/1024}')" \
            "${front_n:-0}"
        printf '\t%s\n' "$(( ${back_n:-0} + ${front_n:-0} ))"
    } >> "$MEMFILE"
}

run_cell() { # arm conc round
    local arm="$1" conc="$2" round="$3" port threads out rps p50 p99 errs requests
    port="$(arm_port "$arm")"

    threads="$THREADS"
    # `wrk` refuses `-c` below `-t`, and a fixed thread count would therefore make every low
    # concurrency level fail outright rather than measure. Clamping per cell keeps the levels
    # measurable and changes nothing at c >= THREADS.
    [ "$threads" -gt "$conc" ] && threads="$conc"

    out="$LOG/wrk-$arm-c$conc-r$round.txt"

    # CPU is sampled *during* the run and folded by per-pid maximum, not by a before/after
    # subtraction. The subtraction was silently wrong wherever children churn: `attach` forks and
    # reaps children while serving, so the pid set after the run differed from the one before it,
    # `after - before` came out at or below zero, and the clamp wrote `backend_cpu_us = 0.00`.
    # That does not read as an error — it reads as an arm that used no CPU, and it inflated
    # `rps/core` from ~10,500 to 22,148 on the saturated `php-attach` rows. See `cpu_watch_start`
    # in `lib.sh` for why the maximum is the right estimator.
    local watch="$LOG/../cpu-watch-$arm-c$conc-r$round.tsv"
    local baseline="$LOG/../cpu-base-$arm-c$conc-r$round.tsv"
    pids_now="$(pids_of "${ROOTS[@]}")"
    CPU_WATCH_FILE="$watch"
    {
        local p rest
        for p in $pids_now; do
            rest="$(sed 's/^[^)]*) //' "/proc/$p/stat" 2>/dev/null)" || continue
            [ -n "$rest" ] || continue
            echo "$rest" | awk -v pid="$p" '{ print pid "\t" ($12 + $13) }'
        done
    } >"$baseline"
    cpu_watch_start "$watch" "${ROOTS[@]}"

    run_client "$out" -t"$threads" -c"$conc" -d"$DUR" --latency \
        "$(client_url "$port" "$(arm_path "$arm")")"

    cpu_watch_stop
    cpu_watch_peaks "$watch" >"$watch.peaks"

    rps="$(awk '/^Requests\/sec:/{print $2}' "$out")"
    requests="$(awk '/requests in /{print $1}' "$out")"
    p50="$(awk '/^ +50%/{print $2}' "$out")"
    p99="$(awk '/^ +99%/{print $2}' "$out")"
    errs="$(awk -F: '/Non-2xx or 3xx/{gsub(/ /,"",$2); print $2+0}' "$out")"
    errs="${errs:-0}"

    # A row with no rate is a FAIL, never a zero: a cell whose retries all returned nothing is a
    # failure, and a zero would be averaged as a real measurement of an arm that never ran. Every
    # column is written, in the header's order, so the file stays parseable.
    if [ -z "$rps" ] || [ -z "$p50" ]; then
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\tFAIL\t?\t?\t%s\t0\t0\t0\n' \
            "$arm" "$(arm_language "$arm")" "$(arm_model "$arm")" "$(arm_serial "$arm")" \
            "$conc" "$round" "$threads" \
            "FAIL" "$errs" \
            >> "$RESULTS"
        printf '    %-16s c=%-3s r=%s  FAILED (incomplete wrk output, see %s)\n' \
            "$arm" "$conc" "$round" "$out"
        return 1
    fi

    # CPU per request in microseconds, per half. `requests` is wrk's own count, so the divisor is
    # the work that actually happened rather than the work that was asked for. The backend is the
    # tree minus the front-end, both over the same interval.
    local n="${requests:-0}"
    [ "$n" -gt 0 ] || n=1
    local fe_ticks total_ticks be_ticks
    # What counts as the front-end, by process name. Every arm but the two nginx ones runs
    # volucer in front; those two run nginx, whose workers carry `nginx` as their comm. Naming it
    # per arm is the difference between "the proxy's cost" and "the whole stack's cost" -- with
    # `volucer` hardcoded, both nginx arms charged nginx *and* their origin to the backend column.
    local fe_comm="volucer"
    case "$arm" in
        php-nginx | php-nginx-fpm) fe_comm="nginx" ;;
    esac
    fe_ticks="$(cpu_watch_total "$watch.peaks" "$baseline" "$fe_comm")"
    total_ticks="$(cpu_watch_total "$watch.peaks" "$baseline")"
    be_ticks=$((total_ticks - fe_ticks))
    # Should be impossible now; kept as a floor because a negative microsecond figure in a
    # published table is worse than an obvious zero, and if it ever fires the sampler is wrong.
    [ "$be_ticks" -lt 0 ] && { be_ticks=0; record "NOTE $arm c=$conc r=$round: backend ticks negative after peak-folding"; }

    local fe_us be_us
    fe_us="$(LC_ALL=C awk -v d="$fe_ticks" -v c="$CLK_TCK" -v n="$n" 'BEGIN{printf "%.2f", (d/c)*1000000/n}')"
    be_us="$(LC_ALL=C awk -v d="$be_ticks" -v c="$CLK_TCK" -v n="$n" 'BEGIN{printf "%.2f", (d/c)*1000000/n}')"

    # **The front-end's core count, recorded per cell, because it is the denominator of every
    # ratio this table supports and it can silently come out too low.**
    #
    # A front-end figure is only a measurement if the sampler saw all of the front-end's pids.
    # When it did not, the arithmetic still produces a plausible-looking number: a four-worker
    # nginx sampled as one worker reported 0.36 cores where `/proc` ticks said 1.44, which turned
    # a 1.5x cost into a 6x one with no error anywhere. The row is cheap to write and impossible
    # to reconstruct afterwards, so it goes in the table rather than being recomputed later from
    # a pid list nobody kept.
    #
    # `rps / fe_cores * fe_us` is ~1e6 by definition, so `fe_cores` also gives `report.py` an
    # independent way to check the CPU column against the rate column.
    local fe_cores
    fe_cores="$(LC_ALL=C awk -v d="$fe_ticks" -v c="$CLK_TCK" -v dur="$(duration_seconds "$DUR")" \
        'BEGIN{ if (dur > 0) printf "%.3f", (d/c)/dur; else print "0.000" }')"

    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$arm" "$(arm_language "$arm")" "$(arm_model "$arm")" "$(arm_serial "$arm")" \
        "$conc" "$round" "$threads" \
        "$requests" "$rps" "$p50" "$p99" "$errs" "$be_us" "$fe_us" "$fe_cores" \
        >> "$RESULTS"


    printf '    %-16s c=%-3s r=%-2s  %9s rps  p50 %8s  p99 %8s  be %6s us  fe %6s us  errs %s\n' \
        "$arm" "$conc" "$round" "$rps" "$p50" "$p99" "$be_us" "$fe_us" "$errs"

    sample_arm "$arm" post "$conc" "$requests"
}

# ---------------------------------------------------------------------------------------------
# The grid
# ---------------------------------------------------------------------------------------------
# One cell = one arm at one round's worth of measurement. Split out so the blocked and interleaved
# orders differ only in the loop around it, rather than in two copies of the start, gate and
# teardown sequence — two copies is how a check that was added to one order silently missed the
# other.
#
# Returns 0 when the cell was measured, and **non-zero when the arm could not be measured**.
#
# An arm that fails to start used to `return 0` here, which made the whole run exit successfully
# with that arm silently absent from the TSV. That is worse than a crash: the integrity of a grid
# is "every arm, in every round", so a missing arm is a missing row that nothing downstream can
# distinguish from an arm the run never asked for. It happened -- `php-attach` was skipped for all
# three rounds of a published run because `composer install` had not been run, and the report
# produced nine-arm tables from a seven-arm grid.
run_cell_block() { # arm round
    local arm="$1" round="$2" conc

    echo
    echo "--- $arm (round $round)"
    start_arm "$arm" || {
        record "SKIP $arm r$round: did not start"
        stop_arm
        return 1
    }

    # `wait_ready_or_dead` returns 0 ready, 1 timed out, 2 the server died. Captured into a
    # variable because `$?` after `if !` is the *negated* status, which would report a timeout as
    # a death and a death as a timeout.
    local rc=0
    wait_ready_or_dead "$(arm_port "$arm")" /text "${ROOTS[0]:-}"
    rc=$?
    if [ "$rc" != "0" ]; then
        if [ "$rc" = "2" ]; then
            echo "  NOT MEASURED: the server exited before the arm answered on $(arm_port "$arm")/text"
        else
            echo "  NOT MEASURED: never answered 200 on $(arm_port "$arm")/text"
        fi
        tail -8 "$LOG/$arm.log" 2>/dev/null | sed 's/^/    /'
        record "SKIP $arm r$round: not ready"
        stop_arm
        return 1
    fi

    # The gate, before anything is timed. A 502 answers faster than a real request, so a dead
    # backend wins a race it never ran unless this runs first.
    if ! gate_response "$(arm_port "$arm")" "$arm" "$TEXT" "$CONTENT_TYPE"; then
        record "SKIP $arm r$round: the body gate failed"
        stop_arm
        return 1
    fi

    if [ "$SMOKE" = "1" ]; then
        # Boot footprint: what this configuration costs before it serves anything. That is the
        # number a host is sized from, and the one a smoke run can report honestly.
        local pids_now
        pids_now="$(pids_of "${ROOTS[@]}")"
        record "SMOKE $arm: $(echo $pids_now | wc -w) processes, $(mem_sample $pids_now | awk '{printf "%.1f MB PSS", $1/1024}')"
        stop_arm
        return 0
    fi

    # First touch: compiles every script under the warm arms, wakes the origin, and is not part
    # of any measurement.
    #
    # **The warmup runs at the highest concurrency of the ladder, not at `THREADS`.** A warmup
    # that opens fewer connections than the arm has processes leaves the rest of them cold, and
    # the cost lands entirely on round 1. Measured on the 6-core bare-metal host: with the warmup
    # at `c=THREADS=4` and 6 workers, `ruby-upstream` read 14,569 rps in round 1 against 28,806 in
    # round 2, `node-upstream` 21,488 against 41,685, and `node-upstream` at `c=6` spanned
    # 1,062..12,573 -- an 11.8x spread inside one cell, which the report correctly flags as
    # nothing to quote. The same cells were flat from round 2 on, so the cause was a cold first
    # pass rather than drift. Touching every process once is what "first touch" was always meant
    # to mean; the arms that were already flat (`php-attach`, the single-server serial controls)
    # are unaffected because at that concurrency they have nothing left to wake.
    local warm_conc
    warm_conc="$(printf '%s\n' ${CONC//,/ } | sort -n | tail -1)"
    run_client /dev/null -t"$THREADS" -c"$warm_conc" -d"$WARMUP" "$(client_url "$(arm_port "$arm")" "$(arm_path "$arm")")"

    sample_arm "$arm" boot 0

    for conc in ${CONC//,/ }; do
        run_cell "$arm" "$conc" "$round"
    done

    stop_arm
}

CELLS=()
for arm in ${ARMS//,/ }; do
    CELLS+=("$arm")
done
N_CELLS=${#CELLS[@]}
[ "$N_CELLS" -gt 0 ] || fail "no arms to measure"

# Counted, not asserted. A cell that could not be measured is a hole in the grid, and a run with
# a hole must not exit 0 — see the note on `run_cell_block`'s return value.
SKIPPED=0

# **The wrappers are written before `preflight`, not after it.** The supervisor wrapper's probe is
# the only evidence that JIT actually took effect, and `preflight` is what records it in `meta.txt`;
# writing them afterwards printed "not probed" for a run whose JIT state was known and passing.
if [ -n "$PHP" ]; then
    write_php_wrapper
    write_php_supervisor_wrapper
fi

preflight

MEMFILE="$RUNDIR/memory.tsv"
if [ "$SMOKE" = "0" ]; then
    # `serial` is the origin's concurrency model, and it is a column rather than a naming
    # convention so the report can find the controls without parsing arm names. `1` = the server
    # serves one request per process, which is what `attach` does too; `0` = it serves many, and
    # the row is therefore not comparable to `attach` on in-flight count.
    printf 'arm\tlanguage\tmodel\tserial\tconc\tround\tthreads\trequests\trps\tp50\tp99\terrors\tbackend_cpu_us\tfrontend_cpu_us\tfrontend_cores\n' \
        > "$RESULTS"
    printf 'path\tarm\tmodel\tphase\tconc\trequests\tbackend_pss_mb\tbackend_rss_mb\tbackend_pids\tfrontend_pss_mb\tfrontend_rss_mb\tfrontend_pids\tprocesses\n' \
        > "$MEMFILE"
else
    : > "$MEMFILE"
fi

echo
echo "=============================================================="
echo " $([ "$SMOKE" = 1 ] && echo 'SMOKE: start, gate, count, stop' || echo 'MEASURE')"
echo "=============================================================="

START_AT=$SECONDS

if [ "$SMOKE" = "1" ]; then
    # A smoke run is a wiring check, and repeating every arm once per round proves nothing the
    # first pass did not: it only makes the check cost minutes instead of seconds, so it gets run
    # less often, which is the opposite of what a smoke test is for. One round only.
    for arm in "${CELLS[@]}"; do
        run_cell_block "$arm" 1
    done
elif [ "$ROUND_ROBIN" = "1" ]; then
    # Interleaved: round r measures one round of every cell before round r+1 measures the next of
    # any. A blocked order measures one arm's whole grid and then the next, so a host that drifts
    # charges the drift to whichever arm ran last — and the published grid is interleaved for that
    # reason. The cost is that every cell is started once per round, which is what WARMUP absorbs.
    #
    # The rotation starts a different arm first in every round, so no arm keeps a fixed neighbour
    # or a fixed position: a hand-maintained order silently dropped an arm in this repository once
    # already.
    for round in $(seq 1 "$ROUNDS"); do
        echo
        echo "--------------------------------------------------------------"
        echo " ROUND $round of $ROUNDS (interleaved, rotating)"
        echo "--------------------------------------------------------------"
        for k in $(seq 0 $((N_CELLS - 1))); do
            index=$(( (k + round - 1) % N_CELLS ))
            run_cell_block "${CELLS[$index]}" "$round" || SKIPPED=$((SKIPPED + 1))
        done
    done
else
    for arm in "${CELLS[@]}"; do
        for round in $(seq 1 "$ROUNDS"); do
            run_cell_block "$arm" "$round" || SKIPPED=$((SKIPPED + 1))
        done
    done
fi

ELAPSED=$((SECONDS - START_AT))

echo
echo "=============================================================="
echo " results"
echo "=============================================================="
echo "  raw:     $RESULTS"
echo "  memory:  $MEMFILE"
echo "  meta:    $META"
echo "  elapsed: ${ELAPSED}s"

# The teardown claim, proved rather than asserted: nothing of this run may still be running.
strays="$(pgrep -fc "volucer serve -c $CFG/" 2>/dev/null || true)"
strays="${strays:-0}"
echo "  stray volucer processes after teardown: $strays"
echo "  cells not measured:                     $SKIPPED"
echo
if [ "$SMOKE" = "0" ]; then
    echo "  report: python3 $HERE/report.py $RESULTS $MEMFILE"
fi

# A grid with a hole in it exits non-zero. The TSV is still written and still inspectable — the
# cells that did run are real measurements — but a caller that chains runs together must not treat
# this as a complete grid. Silent success on a missing arm is how a nine-arm report got built from
# a seven-arm grid.
if [ "$SKIPPED" -gt 0 ]; then
    echo
    echo "  FAILED: $SKIPPED cell(s) could not be measured; this grid is incomplete." >&2
    echo "          See the SKIP rows in $META and the logs in $LOG." >&2
    exit 1
fi
