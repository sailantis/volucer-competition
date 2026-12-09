#!/usr/bin/env bash
# One worker, many connections: what a single serving process does as the client count climbs.
#
#   bash scripts/serial-arms.sh
#   ARMS=php-attach CONC=1,10,50,100,200 bash scripts/serial-arms.sh
#   CONC=1,100 DUR=5s ROUNDS=1 bash scripts/serial-arms.sh    # quick pass
#
# Environment:
#   CONC       client connections, **starting at 1**   [1,10,50,100]
#   DUR        per cell                                [8s]
#   ROUNDS     rounds per arm                          [2]
#   ARMS       comma list                              [all eight]
#   OUT_DIR    where this run's files go               [results/serial]
#
# **Two independent axes, and this script holds one at 1.** The volucer benchmark's `w=` (workers)
# and `c=` (connections) are exactly this harness's `WORKERS` and `CONC`:
#
#   WORKERS   the *server* side. On `attach`, how many times volucer dials the relay — and so how
#             many children the supervisor forks, one per accepted connection. On `upstream`, the
#             origin's own worker count. This script pins it to **1**: one dial, one child, one
#             origin worker.
#   CONC      the *client* side. How many concurrent connections `wrk` opens. This script makes it
#             the variable.
#
# So `WORKERS=1 CONC=100` is one serving process and a hundred clients queued behind it — the shape
# that separates "what one process can do" from "what a hundred clients can make it do". Raising
# `WORKERS` instead raises the *ceiling*; raising `CONC` measures how close to that ceiling one
# process already is. The published grid varies `WORKERS`; this varies `CONC` at `WORKERS=1`, and
# the two questions are different on purpose.
#
# **Why this is a script and not just `WORKERS=1 CONC=1,100 run.sh`.** Two reasons, and the first
# one is a data-loss hazard:
#
#   1. `run.sh` writes `languages.tsv` and `meta.txt` into `$RUNDIR` and **truncates both** on
#      every invocation. Run at the default `RUNDIR` it replaces the published grid with a
#      one-worker run, and the earlier numbers are gone — no error, no backup, just a different
#      table under the same name. This script therefore keeps its own `OUT_DIR` and never touches
#      `results/languages.tsv`.
#   2. `WORKERS=1` is not by itself "serial". The published ladder starts at `c=4`, so the
#      single-connection case has never been measured, and that is the one that answers "what does
#      one request at a time cost". `CONC` here starts at 1.
#
# **What "one worker" actually means, per arm — which is why the census is printed.**
#
# `WORKERS=1` means one *serving* process, not one *process*. The attach arms are three (volucer,
# the master, one forked child); a gunicorn arbiter makes two and sits in the data path; a Node
# `--cluster reuseport` master makes two. A table of "single process throughput" that did not print
# the census would be describing three different deployments with one number, so every row carries
# the count, read from `/proc` rather than assumed.
#
# **The ladder is the point of the second half of each row.** At `c=1` the figure is
# `1 / latency` — a single client waiting for one complete request — which is a *different quantity*
# from throughput, and is why it is reported beside `p50` rather than instead of it. Raising `c`
# against one serving process measures how much a queue buys.
#
# **Measured shape on this host (`php-attach`, `WORKERS=1`), which is what the ladder is for:**
#
#     c=1    2,079 rps   p50  0.46 ms    <- one request at a time, ~2160 = 1/p50
#     c=10   4,336 rps   p50  2.27 ms    <- 2.1x, and the ceiling is reached by c=10
#     c=50   4,259 rps   p50 11.14 ms    <- flat rate, latency scaling with the queue
#     c=100  4,366 rps   p50 21.84 ms    <- flat rate, 21x the c=1 latency
#     c=200  4,292 rps   p50 44.24 ms    <- flat rate, latency still growing linearly
#
# The rate saturates at about 4,300 rps while `p50` grows in direct proportion to `c`: that is a
# single serial worker with a queue in front of it, and it is the evidence that "one worker" is a
# throughput ceiling and not merely a process count. The 2.1x gain from `c=1` to `c=10` is the
# interesting part — it means one request was leaving CPU idle, so ~52% of the single-connection
# latency was not compute.
#
# It reuses `run.sh` for preflight, stamping, gating and teardown rather than re-implementing them,
# for the same reason `worker-ceiling.sh` does: a second harness is a second place for the body gate
# to drift from the one that is tested.

set -uo pipefail
export LC_ALL=C

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BENCH="$(dirname "$HERE")"

CONC="${CONC:-1,10,50,100}"
DUR="${DUR:-8s}"
ROUNDS="${ROUNDS:-2}"
ARMS="${ARMS:-php-attach,python-attach,ruby-attach,python-upstream,ruby-upstream,node-upstream,python-serial-upstream,ruby-serial-upstream}"

OUT_DIR="${OUT_DIR:-$BENCH/results/serial}"
WORK="$OUT_DIR/work"
# The measured arms' interpreter and the binary under test are properties of the host, not of this
# script, so they default to the same values `run.sh` uses and can be overridden the same way. The
# binary's default differs between this checkout's two host layouts: the repository's own
# `volucer-bench` target dir, and the `volucer-target` dir the WSL development box was built with.
VOLUCER="${VOLUCER:-}"
if [ -z "$VOLUCER" ]; then
    for candidate in "$HOME/volucer-bench/target/release/volucer" "$HOME/volucer-target/release/volucer"; do
        if [ -x "$candidate" ]; then VOLUCER="$candidate"; break; fi
    done
fi
export VOLUCER

fail() { echo "FATAL: $*" >&2; exit 1; }
[ -x "$HERE/run.sh" ] || fail "no run.sh beside $HERE"

# `arm_slug` comes from lib.sh and is the single mapping used for both the relay basename and this
# script's per-arm run directory. Sourced rather than copied: a second copy is how the two drift
# apart and the socket path silently exceeds its 107-byte limit again.
# shellcheck source=lib.sh
. "$HERE/lib.sh"

# The published grid must survive this. `run.sh` truncates whatever `RUNDIR` it is given, so the
# guard is explicit rather than a comment: a serial run that resolves to the published directory is
# refused before it can destroy the numbers it is meant to sit beside.
PUBLISHED="$(cd "$BENCH/results" && pwd -P)"
mkdir -p "$OUT_DIR"
if [ "$(cd "$OUT_DIR" && pwd -P)" = "$PUBLISHED" ]; then
    fail "OUT_DIR resolves to $PUBLISHED, the published run directory.
       run.sh truncates languages.tsv and meta.txt there, which would replace the published grid
       with a one-worker run. Leave OUT_DIR at its default (results/serial)."
fi
mkdir -p "$WORK"

CONC="$(printf '%s\n' ${CONC//,/ } | sort -n | uniq | awk 'NR>1{printf ","} {printf "%s", $0}')"
case ",$CONC," in
    *,1,*) : ;;
    *) fail "CONC must include 1: the single-connection cell is what this script exists to measure
       (got CONC=$CONC). A ladder starting at 4 measures a queue, not one request at a time." ;;
esac

# **The origin server must be the one the published run used.** `run.sh` sources
# `results/origin-winner.env` from its own `$RUNDIR`, and this script gives it a different one, so
# without this the upstream arms would silently fall back to the template defaults — a different
# server from the published grid, under a table presented as comparable to it.
#
# Copied into each arm's own run directory (below) rather than sourced once here, so a winner
# recorded on the fly can never leak into the published directory.
PUBLISHED_RESULTS="$BENCH/results"
if [ ! -f "$PUBLISHED_RESULTS/origin-winner.env" ]; then
    echo "  NOTE: no $PUBLISHED_RESULTS/origin-winner.env — upstream arms will use the template"
    echo "        defaults rather than the sweep's winner. Run scripts/sweep-origins.sh first if"
    echo "        these numbers are meant to sit beside the published grid."
fi

ACC="$OUT_DIR/languages.tsv"
ACC_MEM="$OUT_DIR/memory.tsv"
META="$OUT_DIR/meta.txt"

# The accumulated files are rebuilt from this run, so a partial earlier attempt cannot leave rows
# from a different worker count beside these.
printf 'arm\tlanguage\tmodel\tserial\tconc\tround\tthreads\trequests\trps\tp50\tp99\terrors\tbackend_cpu_us\tfrontend_cpu_us\n' > "$ACC"
printf 'path\tarm\tmodel\tphase\tconc\trequests\tbackend_pss_mb\tbackend_rss_mb\tbackend_pids\tfrontend_pss_mb\tfrontend_rss_mb\tfrontend_pids\tprocesses\n' > "$ACC_MEM"

{
    echo "=== serial arms: one serving process per arm, one client up ==="
    echo "  host:        $(nproc) cores, $(awk '/MemTotal/ {printf "%d", $2/1024}' /proc/meminfo) MB"
    echo "  kernel:      $(uname -sr)"
    echo "  volucer:     $("${VOLUCER:-$HOME/volucer-bench/target/release/volucer}" version 2>/dev/null | head -1)"
    echo "  workers:     1 (one dialled connection / one forked child on attach; one origin worker)"
    echo "  concurrency: $CONC   duration: $DUR   rounds: $ROUNDS"
    echo "  arms:        $ARMS"
    echo "  out:         $OUT_DIR"
} | tee "$META"

echo
echo "=============================================================="
echo " SERIAL: WORKERS=1, CONC starts at 1"
echo "=============================================================="

failures=0
for arm in ${ARMS//,/ }; do
    echo
    echo "--- $arm"

    # **A stale listener is the one failure that looks like a broken server.** An earlier arm's
    # origin — or an orphan from an interrupted run — holding this arm's origin port makes volucer
    # start an origin that cannot bind, and volucer then *hangs* waiting for it rather than
    # failing. Measured: a 528-second-old `puma` left by a `SIGKILL`ed run held the Ruby origin
    # port, and the next `ruby-upstream` arm sat in the ready-wait for its full timeout while the
    # same arm passed in isolation.
    #
    # Refused rather than cleaned up here: a process this script did not start is not this
    # script's to kill, and silently reusing a port after killing somebody's server is worse than
    # stopping. Checked before the run so the message names the cause.
    if bound="$(ss -ltn 2>/dev/null | awk 'NR > 1 {p = $4; sub(/.*:/, "", p); print p}')"; then
        held=""
        for p in $bound; do
            if [ "$p" -ge 18600 ] 2>/dev/null && [ "$p" -lt 18620 ] 2>/dev/null; then
                held="$held $p"
            fi
        done
        if [ -n "$held" ]; then
            echo "    SKIPPED: port(s)$held still bound in the benchmark range 18600-18619."
            echo "    A stale origin holds one of this arm's ports and volucer would hang on it"
            echo "    rather than fail. Find and stop it, then re-run:"
            echo "      ss -ltnp | grep -E ':186[0-9][0-9]'"
            failures=$((failures + 1))
            continue
        fi
    fi

    # **One run directory per arm, wiped before use.** `run.sh` reuses `$RUNDIR` for the stamped
    # config, the relay socket, the wrk output and the per-arm log, and a shared directory across
    # arms is not a tidiness problem — it is a correctness one. A full run failed exactly this way:
    # `ruby-upstream` reported "never answered 200" while the same arm passed in isolation, because
    # the previous arm's stamped config and relay socket were still in the directory `run.sh` then
    # reused. The failure is silent and per-arm, so it reads as a broken server.
    #
    # The directory is deliberately *short*: the relay is a unix socket and its path is capped at
    # 107 bytes, and the Python SDK's temporary name adds 13 more. `arm_slug` (in `lib.sh`) is the
    # one mapping, so the run directory and the relay basename cannot drift apart.
    armwork="$WORK/$(arm_slug "$arm")"
    rm -rf "$armwork"
    mkdir -p "$armwork"
    if [ -f "$PUBLISHED_RESULTS/origin-winner.env" ]; then
        cp "$PUBLISHED_RESULTS/origin-winner.env" "$armwork/origin-winner.env"
    fi

    # `WORKERS=1` is forced rather than defaulted: this script's whole claim is that every arm has
    # one serving process, and an inherited WORKERS would silently make it a different measurement
    # under the same title.
    #
    # **`timeout` because a hung arm must not hang the sweep.** Measured the hard way: on a long
    # sequential sweep `ruby-upstream` occasionally starts puma in a state where the cluster worker
    # never answers, and volucer then waits on it while `run.sh` waits on volucer — indefinitely.
    # The same arm passes in isolation immediately afterwards, so this is not a broken arm; it is a
    # startup that occasionally wedges. A sweep that stops at arm 5 of 8 produces no table at all,
    # which is strictly worse than one recorded `TIMEOUT` row that a reader can see and re-run.
    #
    # The budget is generous — a cell is `DUR` x levels x rounds plus boots — so a timeout means
    # wedged, not slow.
    budget=$(( $(echo "${DUR%[a-z]}" | awk '{print int($1)}') * $(echo "${CONC//,/ }" | wc -w) * ROUNDS + 240 ))
    if ! timeout --signal=TERM --kill-after=20 "$budget" \
        env WORKERS=1 ARMS="$arm" RUNDIR="$armwork" CONC="$CONC" DUR="$DUR" ROUNDS="$ROUNDS" \
        bash "$HERE/run.sh" > "$OUT_DIR/$arm.log" 2>&1; then
        rc=$?
        if [ "$rc" = "124" ] || [ "$rc" = "137" ]; then
            echo "    TIMEOUT after ${budget}s — the arm wedged rather than failed."
            echo "    Recorded as a failure; re-run this arm alone before believing it broken:"
            echo "      ARMS=$arm bash scripts/serial-arms.sh"
        else
            echo "    run.sh failed (see $OUT_DIR/$arm.log)"
        fi
        failures=$((failures + 1))
        # A wedged origin holds its port, which would make every later arm of the same language
        # fail on the guard below. Cleared here because these processes are this run's own.
        pkill -f "volucer serve -c $armwork/" 2>/dev/null
        pkill -f "$armwork" 2>/dev/null
        sleep 1
        continue
    fi

    # `run.sh` rewrites its own files per invocation, so both are read immediately and appended to
    # the accumulated copies. Reading them after the loop would read only the last arm.
    if [ -s "$armwork/languages.tsv" ]; then
        tail -n +2 "$armwork/languages.tsv" >> "$ACC"
    fi
    if [ -s "$armwork/memory.tsv" ]; then
        tail -n +2 "$armwork/memory.tsv" >> "$ACC_MEM"
    fi

    if ! grep -q "^$arm	" "$ACC"; then
        echo "    no rows recorded — the arm never served (see $OUT_DIR/$arm.log)"
        failures=$((failures + 1))
        continue
    fi

    # The census, read from the memory file rather than assumed. This is the column that keeps
    # "one process" honest: three processes on an attach arm (volucer, master, one forked child),
    # two on a gunicorn or Node-cluster origin (supervisor plus one worker).
    #
    # `backend_pids` counts the application-side processes, `processes` adds volucer.
    census="$(awk -F'\t' -v a="$arm" '
        $2 == a && $4 == "post" { b = $9; t = $13 }
        END { if (b == "") b = "?"; if (t == "") t = "?"; print b "\t" t }
    ' "$ACC_MEM")"
    printf '    %s serving process(es), %s total\n' "$(echo "$census" | cut -f1)" "$(echo "$census" | cut -f2)"
done

echo
echo "=============================================================="
echo " results"
echo "=============================================================="
echo "  rows:    $ACC"
echo "  memory:  $ACC_MEM"
echo "  meta:    $META"
echo "  logs:    $OUT_DIR/<arm>.log"
[ "$failures" -gt 0 ] && echo "  arms that never served: $failures (see their logs)"

echo
# The tables come from `report.py` so the estimators (median across rounds, the `us`/`ms`/`s` unit
# parse) are the same code the published report uses. A second copy here would be a second chance
# to get a unit wrong in the one column that decides whether a latency claim is real.
python3 "$HERE/report.py" --serial "$ACC" "$ACC_MEM" | tee "$OUT_DIR/report.md"

echo "Read each arm's row as: what one connection gets, and what queueing behind one process buys."
echo "A large gain means the single request was leaving the CPU idle; a small one means it was busy."
