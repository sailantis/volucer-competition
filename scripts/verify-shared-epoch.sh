#!/usr/bin/env bash
# Does one purge reach every instance?
#
# # The claim
#
# `[server.cache.purge] epoch = "shared"` makes the invalidation counter one key in the pool's
# Redis, so a purge in one process is seen by the others within `epoch_refresh`. `volucer check`
# prints the setting, `crates/volucer-cache/tests/epoch.rs` proves the counter crosses between two
# `EpochReader`s, and until this script existed **nothing ran two real `volucer serve` processes
# against one server** — which is the only arrangement the claim is about.
#
# That gap was not academic. Building this script found two bugs the unit suites could not:
#
#   1. `serve` dialled the epoch with `futures::executor::block_on`, and an `EpochReader` owns a
#      `redis::aio::ConnectionManager` whose connect calls `tokio::spawn`. Under a reactive-free
#      executor that panics — *"there is no reactor running"* — before any listener binds, so every
#      `epoch = "shared"` deployment died at startup. `tests/epoch.rs` missed it because it builds
#      its readers inside `#[tokio::test]`, which supplies the reactor the real binary did not.
#   2. `POST /cache/purge` and `POST /cache/clear` never called `CacheControl::publish`; only the
#      ban route did. So the counter never moved on a purge, and every peer kept serving the page
#      that was just invalidated — while the answer said `{"matched":1,"generation":1}`.
#
# So the arms here are chosen to fail loudly rather than to look reassuring: an untouched peer must
# answer `HIT`, a purged one must stop, and the Redis key must actually move.
#
# # The arms
#
#   A   a volucer serving `/` with a shared epoch, one status listener
#   B   a second volucer, same config otherwise, its own port and its own status listener
#   S   one Redis both point at, flushed before the run so a stale counter cannot pass the test
#
# Both are warmed independently, so B's entry is B's own — a hit on B after a purge of A can only be
# B's copy surviving, which is exactly the failure being tested for.
#
# # Why the status route and not the CLI
#
# `volucer cache purge` is a client of the same route, so testing the route is testing both. A
# deployment whose script uses the CLI gets the same answer by construction.
#
#   verify-shared-epoch.sh
#
#   VOLUCER=/path/to/volucer            the binary (default: $HOME/volucer/target/release/volucer)
#   REDIS_PORT=6390                     a private, password-less instance on loopback
#   KEEP=1                              leave the two servers up afterwards, for poking at
#
# **The binary must be built with `--features redis`.** Without it `driver = "redis"` is a parse
# error naming the driver it does not have, which is a clear failure rather than a silent one.
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VOLUCER="${VOLUCER:-$HOME/volucer/target/release/volucer}"
REDIS_PORT="${REDIS_PORT:-6390}"
KEEP="${KEEP:-}"

D="${D:-$HOME/shared-epoch}"
PORT_A="${PORT_A:-18901}"
PORT_B="${PORT_B:-18902}"
STATUS_A="${STATUS_A:-18911}"
STATUS_B="${STATUS_B:-18912}"

# The page both instances serve. `/text` is the harness's own constant — no database, no I/O — so a
# difference in what is cached cannot be a difference in what the origin did.
TEXT="$REPO/benchmarks/languages/text.txt"
CFG="$D/cfg"
LOG="$D/log"

FAILED=0
fail() { printf '  FAIL: %s\n' "$*" >&2; FAILED=$((FAILED + 1)); }
ok() { printf '  ok:   %s\n' "$*"; }
note() { printf '  %s\n' "$*"; }

# Every check names both what it expected and what it saw, because "B served the purged page" is
# only actionable with the header beside it.
expect() { # what got want
    if [ "$2" = "$3" ]; then
        ok "$1: $3"
    else
        fail "$1: expected $3, got ${2:-<nothing>}"
    fi
}

cleanup() {
    [ -n "$KEEP" ] && { note "KEEP=1: leaving $D up"; return; }
    pkill -f "$VOLUCER serve -c $CFG" 2>/dev/null
    sleep 0.5
    pkill -9 -f "$VOLUCER serve -c $CFG" 2>/dev/null
    # **Through `rcli`**, which is bounded: `redis-cli` against a port nothing listens on blocks for
    # ever rather than refusing (measured — `timeout 10 redis-cli -p <dead> ping` is killed at 10 s),
    # so a cleanup that called it bare would hang the exit path instead of finishing.
    rcli shutdown nosave
    rm -rf "$D"
}
trap cleanup EXIT INT TERM

# Every `redis-cli` call goes through here, and the reason is not stylistic.
#
# **`redis-cli` has no connect timeout.** Pointed at a port nothing is listening on it blocks
# indefinitely rather than failing, so a probe, a preflight check or a cleanup that called it bare
# would hang the whole run — which is exactly what the first version of this script did when a
# previous run had already stopped the private instance. `timeout` turns every one of those into the
# bounded failure they were meant to be.
rcli() {
    timeout 5 redis-cli -p "$REDIS_PORT" "$@" 2>/dev/null
}

# ---------------------------------------------------------------------------------------------
# Preconditions, each a clear failure rather than a confusing one
# ---------------------------------------------------------------------------------------------
[ -x "$VOLUCER" ] || { echo "FATAL: no volucer at $VOLUCER (set VOLUCER)" >&2; exit 1; }
command -v redis-cli >/dev/null || { echo "FATAL: redis-cli is not on PATH" >&2; exit 1; }
command -v curl >/dev/null || { echo "FATAL: curl is not on PATH" >&2; exit 1; }
command -v python3 >/dev/null || { echo "FATAL: python3 is not on PATH (the origin is fcgi-dummy.py)" >&2; exit 1; }
[ -f "$TEXT" ] || { echo "FATAL: $TEXT is missing" >&2; exit 1; }

rm -rf "$D"; mkdir -p "$CFG" "$LOG"

# ---------------------------------------------------------------------------------------------
# A private Redis
# ---------------------------------------------------------------------------------------------
#
# Password-less and on loopback, deliberately. The configuration refuses a credentialed `redis://`
# URL — a password over plaintext is refused by name, so a probe that used one would fail on the
# rule rather than on the thing being tested — and a private port means the run cannot flush a
# counter some other deployment depends on.
rcli ping | grep -q PONG && {
    echo "FATAL: something already listens on $REDIS_PORT; set REDIS_PORT" >&2
    exit 1
}
redis-server --port "$REDIS_PORT" --save "" --appendonly no --daemonize yes \
    --pidfile "$D/redis.pid" --logfile "$D/redis.log"
for _ in $(seq 1 100); do
    rcli ping | grep -q PONG && break
    sleep 0.1
done
rcli ping | grep -q PONG || { echo "FATAL: the private Redis did not start" >&2; exit 1; }
note "redis on :$REDIS_PORT (pid $(cat "$D/redis.pid" 2>/dev/null))"

# The epoch key, spelled once. `Pools` appends the pool name to the prefix and the reader appends
# `epoch`, so a test that guessed this would pass or fail on its own arithmetic.
EPOCH_KEY="volucer:cache:default:epoch"

# ---------------------------------------------------------------------------------------------
# Two instances, one config apart
# ---------------------------------------------------------------------------------------------
#
# `spawn_cgi` -> `fcgi-dummy.py` rather than an Azera page: this script is about invalidation
# propagation, and a PHP framework would add a boot cost to a test that measures none. The dummy is
# the same far end `bench.sh`'s control arm uses, so it is a fixture rather than a new invention.
write_config() { # port status port-suffix
    local port="$1" status="$2" tag="$3"
    cat >"$CFG/$tag.toml" <<TOML
[server]
http = "127.0.0.1:$port"
default_backend = "cgi"
document_root = "$REPO/apps/hello/public"

[server.static_files]
enabled = false

[backends.cgi]
kind = "spawn_cgi"
command = "python3 $REPO/apps/hello/fcgi-dummy.py {address}"
workers = 1
concurrency = 1
socket = "unix:$D/$tag-sock/cgi"
max_requests = 0

[status]
listen = "127.0.0.1:$status"
allow = ["cache.read", "cache.purge", "cache.ban"]

[server.cache]
enabled = true
# The shared epoch needs a redis pool to reach. **The entries stay in memory**, which is why this
# test can still detect a surviving copy: B's entry is B's own heap.
driver = "redis"
url = "redis://127.0.0.1:$REDIS_PORT"
# Written so the header is in every answer, which is how each assertion reads what happened rather
# than inferring it from a status code.
diagnostic = true
max_bytes = "16MiB"
max_object_bytes = "1MiB"

[server.cache.purge]
epoch = "shared"
# 200ms rather than the 1s default: the window is a real property of the design and this test is
# not trying to measure it, only to be quick enough to run on every change.
epoch_refresh = "200ms"

[[server.cache.rules]]
name = "text"
paths = ["/text"]
ttl = "1h"
# The fixture states no lifetime, so without this the rule's ttl would be a fallback rather than
# the policy — and the test would be measuring whatever the dummy happened to send.
respect_origin_headers = false
TOML
    mkdir -p "$D/$tag-sock"
}

write_config "$PORT_A" "$STATUS_A" a
write_config "$PORT_B" "$STATUS_B" b

# A parse/validation failure is reported before anything binds, so a broken config reads as a
# configuration problem rather than as a server that never came up.
if ! "$VOLUCER" check -c "$CFG/a.toml" >"$LOG/check.log" 2>&1; then
    echo "FATAL: the configuration does not validate:" >&2
    sed -n '1,20p' "$LOG/check.log" >&2
    exit 1
fi
note "configuration validates ($(grep -c . "$LOG/check.log") lines of report)"

rcli FLUSHALL >/dev/null

start() { # tag port
    "$VOLUCER" serve -c "$CFG/$1.toml" >"$LOG/$1.log" 2>&1 &
    echo $!
}

PID_A="$(start a "$PORT_A")"
PID_B="$(start b "$PORT_B")"

wait_code() { # port [pid]
    local i code
    for i in $(seq 1 120); do
        code="$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "http://127.0.0.1:$1/text" 2>/dev/null)"
        [ "$code" = "200" ] && { echo "$code"; return 0; }
        # **Give up as soon as the process is gone.** The bug this script was written for was a
        # startup panic, so the absence of the process *is* the answer — and waiting the full 30 s
        # for a server that has already died turns a clear failure into a hang.
        if [ -n "${2:-}" ] && [ "$i" -gt 8 ] && ! kill -0 "$2" 2>/dev/null; then
            echo "${code:-000}"
            return 0
        fi
        sleep 0.25
    done
    echo "${code:-000}"
}

CODE_A="$(wait_code "$PORT_A" "$PID_A")"
CODE_B="$(wait_code "$PORT_B" "$PID_B")"

# **A dead instance is reported with its log rather than as a timeout**, because the bug this
# script was written to catch was a startup panic — and "A never answered" would have hidden it.
dead_server() { # tag pid port
    if ! kill -0 "$2" 2>/dev/null; then
        echo "FATAL: instance $1 exited before answering (port $3):" >&2
        sed -n '1,15p' "$LOG/$1.log" >&2
        return 0
    fi
    return 1
}
STARTED=1
if dead_server a "$PID_A" "$PORT_A"; then STARTED=0; fi
if dead_server b "$PID_B" "$PORT_B"; then STARTED=0; fi
[ "$CODE_A" = "200" ] || { fail "instance A never answered /text (got $CODE_A)"; STARTED=0; }
[ "$CODE_B" = "200" ] || { fail "instance B never answered /text (got $CODE_B)"; STARTED=0; }

# Nothing below can say anything true about invalidation with an instance that is not serving, so the
# remaining arms are skipped rather than run against closed ports — each would fail for a reason that
# has nothing to do with the claim, and the first failure is the one worth reading.
if [ "$STARTED" -eq 0 ]; then
    echo
    echo "=== FAIL: an instance did not start, so the propagation arms were not run"
    exit 1
fi

# The diagnostic header, which is only present when `diagnostic = true`.
outcome() { # port
    curl -sD - -o /dev/null --max-time 5 "http://127.0.0.1:$1/text" 2>/dev/null \
        | tr -d '\r' | awk 'BEGIN{IGNORECASE=1} /^x-volucer-cache:/{print $2}'
}

# One request, and the word it ended on. Called twice per instance before an assertion so the first
# (cold) answer is not mistaken for the steady state.
settled() { # port
    outcome "$1" >/dev/null
    outcome "$1"
}

epoch_value() { rcli GET "$EPOCH_KEY"; }

# ---------------------------------------------------------------------------------------------
echo
echo "=== warm both instances independently"
# ---------------------------------------------------------------------------------------------
A_WARM="$(settled "$PORT_A")"
B_WARM="$(settled "$PORT_B")"

expect "A holds its own copy" "$A_WARM" "HIT"
expect "B holds its own copy" "$B_WARM" "HIT"
# **The shared counter starts empty.** If it did not, a later `HIT` could be a stale key rather than
# a surviving entry, and the whole test would pass for the wrong reason.
expect "the fleet has no invalidation yet" "$(epoch_value)" ""
EXPECTED_EPOCH=1

# ---------------------------------------------------------------------------------------------
echo
echo "=== a purge on A reaches B"
# ---------------------------------------------------------------------------------------------
PURGE="$(curl -s --max-time 5 -XPOST -H 'Content-Type: application/json' \
    -d '{"url": "http://127.0.0.1:'"$PORT_A"'/text"}' \
    "http://127.0.0.1:$STATUS_A/cache/purge")"
note "purge answered: ${PURGE:-<nothing>}"

if printf '%s' "$PURGE" | grep -q '"matched":1'; then
    ok "the purge named the entry A had"
else
    fail "the purge matched nothing in A: ${PURGE:-<nothing>}"
fi

# The counter moving is the mechanism, so it is asserted separately from the effect: an epoch that
# never left this process and one that left but arrived nowhere look the same from B's header.
expect "the fleet's counter moved" "$(epoch_value)" "$EXPECTED_EPOCH"

# **The window is 200ms above, so this is generous rather than tight.** Waiting exactly
# `epoch_refresh` would make the test measure the scheduler.
sleep 0.6

A_AFTER="$(outcome "$PORT_A")"
B_AFTER="$(outcome "$PORT_B")"

# A hard purge *removes*, so A is a miss. B cannot remove what it never had a record of — its copy
# is served as a refresh, and that asymmetry is the documented design rather than a gap.
case "$A_AFTER" in
    MISS | REFRESH) ok "A stopped serving the purged entry ($A_AFTER)" ;;
    *) fail "A still served the purged entry: ${A_AFTER:-<no header>}" ;;
esac
# **`REFRESH` is the pass, not `HIT`.** An entry past the fleet's counter is served from the copy
# while one request revalidates it — the stale path, reused rather than re-invented — so B answers
# at once and then re-fetches. A `HIT` here means B never heard of the purge.
case "$B_AFTER" in
    REFRESH | STALE | MISS) ok "B stopped serving the purged entry ($B_AFTER)" ;;
    HIT) fail "B kept serving the purged entry after A purged it: $B_AFTER" ;;
    *) fail "B answered neither a hit nor a refresh: ${B_AFTER:-<no header>}" ;;
esac

# And the refresh settles back into hits on both, which is what makes the purge cheap: one origin
# request per URL rather than a herd.
expect "A is warm again" "$(settled "$PORT_A")" "HIT"
expect "B is warm again" "$(settled "$PORT_B")" "HIT"

# ---------------------------------------------------------------------------------------------
echo
echo "=== a clear on A reaches B"
# ---------------------------------------------------------------------------------------------
CLEAR="$(curl -s --max-time 5 -XPOST -H 'Content-Type: application/json' -d '{"confirm": true}' \
    "http://127.0.0.1:$STATUS_A/cache/clear")"
note "clear answered: ${CLEAR:-<nothing>}"

EXPECTED_EPOCH=$((EXPECTED_EPOCH + 1))
expect "the counter moved again" "$(epoch_value)" "$EXPECTED_EPOCH"
sleep 0.6
# Both empty their own heap, so both are a miss — and on a shared epoch B's entries are also past
# the counter, so either answer is a correct one here.
for pair in "A:$PORT_A" "B:$PORT_B"; do
    name="${pair%%:*}"; port="${pair#*:}"
    word="$(outcome "$port")"
    case "$word" in
        MISS | REFRESH | STALE) ok "$name stopped serving after the clear ($word)" ;;
        *) fail "$name kept serving after a clear on A: ${word:-<no header>}" ;;
    esac
done

# ---------------------------------------------------------------------------------------------
echo
echo "=== a local epoch stays local, which is the control"
# ---------------------------------------------------------------------------------------------
# Without this arm the test would pass for a build that broadcast every purge regardless of the
# setting, and a deployment that chose `local` would be told it had isolation it did not have.
PORT_L="${PORT_L:-18903}"
STATUS_L="${STATUS_L:-18913}"
# An explicit mapping rather than a rewrite of the whole file, because the two instances differ in
# four places and a `sed` that missed one would produce an instance fighting over a port — which
# reads as a broken test rather than as the control it is meant to be.
sed -e 's/^epoch = "shared"$/epoch = "local"/' \
    -e "s|$PORT_B|$PORT_L|" \
    -e "s|$STATUS_B|$STATUS_L|" \
    -e "s|$D/b-sock|$D/b-local-sock|" \
    "$CFG/b.toml" >"$CFG/b-local.toml"
mkdir -p "$D/b-local-sock"

PID_L="$("$VOLUCER" serve -c "$CFG/b-local.toml" >"$LOG/b-local.log" 2>&1 & echo $!)"
CODE_L="$(wait_code "$PORT_L" "$PID_L")"
if [ "$CODE_L" = "200" ]; then
    ok "a local-epoch instance starts beside them (port $PORT_L)"
    L_WARM="$(settled "$PORT_L")"
    expect "the local instance warms its own copy" "$L_WARM" "HIT"

    BEFORE="$(epoch_value)"
    curl -s --max-time 5 -XPOST -H 'Content-Type: application/json' \
        -d '{"url": "http://127.0.0.1:'"$PORT_A"'/text"}' \
        "http://127.0.0.1:$STATUS_A/cache/purge" >/dev/null
    AFTER="$(epoch_value)"
    expect "A's purge still publishes to the fleet" "$AFTER" "$((BEFORE + 1))"

    sleep 0.6
    L_AFTER="$(outcome "$PORT_L")"
    # **A shared counter is read by every instance whose pool asked for it**, and this one asked for
    # `local` — so it does not consult the counter and keeps its copy. That is the documented
    # behaviour ("`local` is correct for one node and silently narrow for two"), asserted rather
    # than assumed, because a build that ignored the setting would otherwise look correct.
    expect "the local-epoch instance never heard of it" "$L_AFTER" "HIT"
    kill -TERM "$PID_L" 2>/dev/null
else
    fail "the local-epoch instance never answered /text on $PORT_L (got $CODE_L)"
    sed -n '1,10p' "$LOG/b-local.log" 2>/dev/null
fi

# ---------------------------------------------------------------------------------------------
echo
if [ "$FAILED" -eq 0 ]; then
    echo "=== PASS: one purge reached both instances, and the local epoch did not"
else
    echo "=== FAIL: $FAILED check(s) did not hold"
fi
echo "    logs: $LOG"
exit "$([ "$FAILED" -eq 0 ] && echo 0 || echo 1)"
