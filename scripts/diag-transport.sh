#!/bin/bash
# What the socket transport costs, and where it costs it.
#
# `volucer-worker` (pipe) and `volucer-unix` (unix socket) are the same server,
# the same warm process model and the same SDK call, with only the address
# changed. The matrix measures the socket 8-14% behind the pipe at w=32 over
# c=32/64/96, on every route, which is far more than a transport should cost and
# is therefore worth naming rather than shrugging at. There are exactly three
# places it can live:
#
#   (a) the Rust front-end        accept, parse, drive the connection
#   (b) the PHP worker's read loop how many times it goes to the kernel
#   (c) the kernel                 what a socket wakeup costs against a pipe one
#
# A wall-clock number cannot tell these apart. Two things can:
#
#   CPU per request, attributed per process in the arm's tree. That splits (a)
#   from (b): if the front-end's cost is unchanged and the worker's rose, the
#   extra work is in PHP or in what PHP waits for.
#
#   strace -c on one worker of each arm. That splits (b) from (c): the syscalls
#   are counted, so "the socket arm makes more calls" and "the socket arm's calls
#   are more expensive" stop being the same guess.
#
# What it found, on this host, at w=32/c=96:
#
#   pipe    per request:  read() 0.98   write() 0.98   vcsw 0.98
#   socket  per request:  recvfrom 1.98  sendto 0.99  poll 0.99   (+12k EAGAIN)
#
#   and per frame, ~5.6 us more, INDEPENDENT of payload size (160 B .. 4 KiB).
#
# That is the answer: the socket arm makes ~three kernel calls where the pipe arm
# makes two, because PHP's stream wrapper for a socket goes through `poll` before
# every read (`php_sockop_read` waits for readiness), and the pipe wrapper does
# not (`php_stdiop_read` blocks in `read` directly). A constant per-round-trip
# cost, not a per-byte one, which is why the ratio is the same on a 5-byte `/echo`
# as on a 1.5 KB ORM page.
#
# The size-independence is what makes it diagnosable at all: a per-byte copy cost
# would grow with the frame and would be fixable by buffering, and a fixed cost
# cannot be.
#
# Usage:
#   bash scripts/diag-transport.sh              # both arms, w=32, c=96
#   ARMS=volucer-unix CONC=32 bash scripts/diag-transport.sh
#
# Needs `strace` and, on a host with `kernel.yama.ptrace_scope=1`, permission to
# ptrace a process it did not start -- the script says so and skips that half
# rather than reporting an empty table.
set -uo pipefail
export LC_ALL=C

ARMS="${ARMS:-volucer-worker,volucer-unix}"
CONC="${CONC:-96}"
DUR="${DUR:-10s}"
WORKERS="${WORKERS:-32}"
PORT_BASE="${PORT_BASE:-19900}"

BIN="${BIN:-$HOME/volucer-bench/target/release/volucer}"
ROOT="${ROOT:-$HOME/volucer-competition}"
HZ="$(getconf CLK_TCK)"
DIR="$(mktemp -d /tmp/diag-transport.XXXXXX)"
mkdir -p "$DIR/cfg" "$DIR/log" "$DIR/sock"
chmod 0755 "$DIR/sock"

cleanup() {
    [ -n "${VPID:-}" ] && kill -TERM "$VPID" 2>/dev/null
    [ -n "${SPID:-}" ] && kill -INT "$SPID" 2>/dev/null
    wait 2>/dev/null
    rm -rf "$DIR"
}
trap cleanup EXIT

[ -x "$BIN" ] || { echo "no volucer binary at $BIN (set BIN)" >&2; exit 1; }
[ -d "$ROOT/vendor" ] || { echo "no checkout at $ROOT (set ROOT)" >&2; exit 1; }
command -v strace >/dev/null 2>&1 || STRACE=""
STRACE="${STRACE-$(command -v strace || true)}"

# The same wrapper the matrix uses, so this measures the interpreter the published
# numbers came from rather than the host's CLI defaults.
scan=""
[ -n "${INI_SCAN_DIR:-}" ] && scan="env PHP_INI_SCAN_DIR=$INI_SCAN_DIR"
printf '#!/bin/sh\nexec %s %s -d opcache.enable_cli=1 -d opcache.validate_timestamps=0 -d memory_limit=512M "$@"\n' \
    "$scan" "$(command -v php)" > "$DIR/cfg/php-worker"
chmod +x "$DIR/cfg/php-worker"

base="$PORT_BASE"
cfg_for() { # arm port
    local arm="$1" port="$2" extra="" sock=""
    if [ "$arm" = "volucer-unix" ]; then
        extra="transport = \"socket\""
        sock="socket = \"unix:$DIR/sock/worker\""
    fi
    cat > "$DIR/cfg/$arm.toml" <<EOF
[server]
default_backend = "app"
http = "127.0.0.1:$port"
document_root = "$ROOT/public"

[server.static_files]
enabled = false

[backends.app]
kind = "worker"
command = "$DIR/cfg/php-worker $ROOT/worker.php"
workers = $WORKERS
$extra
$sock
working_dir = "$ROOT"
max_requests = 0
EOF
}

tree() {
    ps -eo pid=,ppid= 2>/dev/null | awk -v root="$1" '
        { pid[NR]=$1; ppid[NR]=$2; n=NR }
        END { sel[root]=1; changed=1
              while (changed) { changed=0
                for (i=1;i<=n;i++){ if (sel[pid[i]]) continue
                  if (sel[ppid[i]]) { sel[pid[i]]=1; changed=1 } } }
              for (i=1;i<=n;i++) if (sel[pid[i]]) print pid[i] }'
}
cpu_of() { awk '{print $14+$15}' "/proc/$1/stat" 2>/dev/null || echo 0; }
sum_cpu() { local t=0 p; for p in $(tree "$1"); do t=$((t + $(cpu_of "$p"))); done; echo "$t"; }

echo "=== the transport, per request ==="
echo "  arm / concurrency / what each side costs, and the syscalls behind it"
echo

port="$base"
for arm in $(echo "$ARMS" | tr ',' ' '); do
    cfg_for "$arm" "$port"

    "$BIN" serve -c "$DIR/cfg/$arm.toml" > "$DIR/log/$arm.log" 2>&1 &
    VPID=$!
    for _ in $(seq 1 240); do
        [ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "http://127.0.0.1:$port/echo")" = "200" ] && break
        sleep 0.25
    done
    # Unmeasured warm-up so the CPU window is the measured window.
    wrk -t12 -c12 -d2s "http://127.0.0.1:$port/echo" >/dev/null 2>&1

    wpid="$(pgrep -P "$VPID" -n -f worker.php || true)"

    # The strace half: one worker, so 32 traced processes cannot perturb what they
    # measure. Attached by PID, which needs ptrace permission.
    stracefile="$DIR/log/strace-$arm.txt"
    if [ -n "$STRACE" ] && [ -n "$wpid" ]; then
        "$STRACE" -f -c -p "$wpid" -o "$stracefile" 2>"$DIR/log/strace-$arm.err" &
        SPID=$!
        sleep 0.6
    fi

    c0="$(sum_cpu "$VPID")"
    out="$(wrk -t12 -c"$CONC" -d"$DUR" --latency "http://127.0.0.1:$port/echo" 2>&1)"
    c1="$(sum_cpu "$VPID")"

    if [ -n "${SPID:-}" ]; then
        kill -INT "$SPID" 2>/dev/null
        wait "$SPID" 2>/dev/null
        SPID=""
    fi

    rps="$(echo "$out" | awk '/^Requests\/sec:/{print $2; exit}')"
    reqs="$(echo "$out" | awk '/requests in/{print $1; exit}')"
    awk -v arm="$arm" -v c="$CONC" -v rps="$rps" -v n="$reqs" -v d="$((c1 - c0))" -v hz="$HZ" '
        BEGIN { if (n > 0) printf "%-16s c=%-3s  %9.0f rps   server CPU %6.1f us/req\n",
                       arm, c, rps, (d/hz)/n*1e6 }'

    if [ -s "$stracefile" ]; then
        echo "    syscalls of one worker, per request (n=$reqs):"
        # The counters are the whole point: a per-request count says whether the
        # cost is "more calls" or "dearer calls".
        awk -v n="$reqs" '
            /^[[:space:]]*[0-9]/ && NF >= 4 {
                call = $NF; cnt = $(NF-2) + 0
                if (call ~ /^(read|write|sendto|recvfrom|poll|ppoll|select|pselect6)$/ && cnt > 0)
                    printf "      %-10s %6.2f\n", call, cnt/n
            }' "$stracefile"
    elif [ -s "$DIR/log/strace-$arm.err" ]; then
        echo "    (no syscall counts: $(head -1 "$DIR/log/strace-$arm.err"))"
    fi

    kill -TERM "$VPID" 2>/dev/null
    wait "$VPID" 2>/dev/null
    VPID=""
    sleep 1
    port=$((port + 1))
done

echo
echo "A constant per-request delta that does not grow with the payload is a"
echo "round-trip cost, not a copy cost: the socket wrapper polls before each read."
