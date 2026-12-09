#!/usr/bin/env bash
# Which configuration produces the most work when the CPU is actually saturated?
#
# The question this answers is not "which is faster at c=64" — the throughput tables already say
# that, and they say it about a host where the client and the server are fighting over the same
# cores. It is: **with the server given a fixed CPU budget and enough concurrency to peg it, how
# many requests per second does each configuration buy, and how many rps does each core buy?**
#
# Three things make this a different measurement from `run.sh`'s grid, and all three are required:
#
#   1. **The client gets its own cores.** `SERVER_CPUS`/`CLIENT_CPUS` pin the arm's tree and `wrk`
#      to disjoint sets. Without this the server's `cores` figure is its share of a contended box,
#      "46% CPU" reads as spare capacity it never had, and `c` — not the CPU — is what limits the
#      run. That is exactly how the first attempt at this sweep failed to saturate anything.
#   2. **`CONC` is high and constant.** Below saturation a queue-depth difference looks like a rate
#      difference and gets misread as efficiency. The ladder exists to confirm the ceiling was
#      reached, not to find the best-looking number.
#   3. **`rps/core` is the headline, not `rps`.** `rps` is a property of how many cores the host
#      happened to give the server; `rps/core` is a property of the server. Only the second one
#      survives a change of machine or of core count.
#
# Usage:
#   bash scripts/saturate.sh                 # php-attach and granian, full ladder
#   ARMS_HERE="php-attach" bash scripts/saturate.sh
#   SERVER_CPUS=0-9 CLIENT_CPUS=10-11 CONC=256 bash scripts/saturate.sh
#
# Output: $OUT_DIR/saturate.tsv (one row per configuration) and, under it, one directory per cell
# holding the cell's own languages.tsv/memory.tsv/logs — so every summary row can be traced back to
# the raw wrk output that produced it.

set -u

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BENCH="$(dirname "$HERE")"

OUT_DIR="${OUT_DIR:-$BENCH/results/saturation}"
# The published grid lives at $BENCH/results; a saturation run must not overwrite it. `run.sh`
# truncates `languages.tsv`/`meta.txt` in whatever RUNDIR it is given, so a mistyped OUT_DIR would
# silently destroy the committed table rather than adding a second one.
if [ "$(cd "$OUT_DIR" 2>/dev/null && pwd)" = "$(cd "$BENCH/results" 2>/dev/null && pwd)" ]; then
    echo "saturate.sh: OUT_DIR resolves to the published results directory; pick another." >&2
    exit 1
fi

NPROC="$(nproc)"
CONC="${CONC:-64,128,256,512}"
DUR="${DUR:-8s}"
ROUNDS="${ROUNDS:-2}"
THREADS="${THREADS:-}"

# Default: most cores to the server, a small dedicated set to the client. `wrk` sustains well over
# Default: most cores to the server, a small dedicated set to the client. `wrk` sustains well over
# 100k rps on two threads, so the client does not need a share proportional to its importance.
#
# Both lists must be DISJOINT and each must be a range. The first version of this built the client
# list inside the parameter expansion, which appended a stray brace and produced `9-11-11}`: every
# cell then died with `taskset: cannot parse CPU list`, which reads like a host problem. On 12
# cores the split is server `0-9`, client `10-11`.
if [ "$NPROC" -ge 4 ]; then
    SERVER_CPUS="${SERVER_CPUS:-0-$((NPROC - 3))}"
    CLIENT_CPUS="${CLIENT_CPUS:-$((NPROC - 2))-$((NPROC - 1))}"
else
    SERVER_CPUS="${SERVER_CPUS:-0}"
    CLIENT_CPUS="${CLIENT_CPUS:-$((NPROC - 1))}"
fi
# wrk threads are pinned, so they must not exceed the client's cores or the threads would contend
# with each other on a set they cannot all occupy.
if [ -z "$THREADS" ]; then
    CLIENT_N=$(awk -F, '{ n=0; for (i=1;i<=NF;i++) { split($i,a,"-"); n += (a[2]=="" ? 1 : a[2]-a[1]+1) } print n }' <<<"$CLIENT_CPUS")
    THREADS=$(( CLIENT_N > 0 ? CLIENT_N : 1 ))
fi

ARMS_HERE="${ARMS_HERE:-php-attach python-upstream}"

# A saturation sweep drives hundreds of concurrent connections, and each in-flight request holds a
# client socket plus an origin socket. The stock soft limit is 1024, which the sweep reaches easily:
# at `c=768` that produced 256 non-2xx responses on the VM and **zero** once the limit was raised,
# at identical throughput. Raised here by default and recorded in `meta.txt` by `run.sh`, because a
# descriptor shortage is indistinguishable from a server that cannot take the load.
FD_LIMIT="${FD_LIMIT:-65536}"
export FD_LIMIT

# granian, explicitly. `run.sh` falls back to gunicorn when a cell has no `origin-winner.env`, and a
# saturation sweep whose "granian" row was secretly gunicorn is worse than no row at all. The
# interpreter is the virtualenv's, because that is where granian is installed while `run.sh`'s
# `$PYTHON` is whatever `python3` resolves to.
GRANIAN_PYTHON="${GRANIAN_PYTHON:-}"
if [ -z "$GRANIAN_PYTHON" ]; then
    for cand in "$HOME/.venv-bench/bin/python" "$BENCH/../../.venv/bin/python" "$(command -v python3 || true)"; do
        if [ -n "$cand" ] && [ -x "$cand" ] && "$cand" -c 'import granian' 2>/dev/null; then
            GRANIAN_PYTHON="$cand"
            break
        fi
    done
fi
[ -n "$GRANIAN_PYTHON" ] || {
    echo "saturate.sh: no interpreter with granian installed; set GRANIAN_PYTHON." >&2
    exit 1
}

granian_command() { # [extra granian args]
    printf '%s -m granian --interface wsgi --workers {workers} %s --host 127.0.0.1 --port {origin} --working-dir %s app:app' \
        "$GRANIAN_PYTHON" "${1:-}" "$BENCH/python"
}

# php lanes are processes; granian's are worker processes too, but each serves many requests. The
# ladders therefore have to go past `nproc` on the php side: the point is to find where adding a
# lane stops buying rate, and on a fork-per-connection model that point is only visible once the
# host is oversubscribed.
PHP_WORKERS="${PHP_WORKERS:-1 2 4 6 8 12 16 24 32}"
GRAN_WORKERS="${GRAN_WORKERS:-1 2 4 8 12}"
GRAN_BT="${GRAN_BT:-}"   # e.g. GRAN_BT=2 to sweep granian's blocking-thread pool too

OUT="$OUT_DIR/saturate.tsv"
mkdir -p "$OUT_DIR"

# Anything left from a killed cell holds a port and competes for the pinned cores. A `timeout`-killed
# `run.sh` does not run its own teardown, so the check is on the process table and not only on the
# listeners — a live `run.sh` with no listener is exactly the state that wedged an earlier sweep.
ports_free() {
    ! ss -ltn 2>/dev/null | tail -n +2 | sed 's/.*://' |
        awk -v base="${PORT_BASE:-18600}" '$1 >= base && $1 < base + 20' | grep -q .
}

no_strays() {
    ! pgrep -f 'scripts/run\.sh|volucer serve|granian --interface|wrk -t' >/dev/null 2>&1
}

wait_ports() {
    local i
    for i in $(seq 1 120); do
        ports_free && no_strays && return 0
        sleep 0.5
    done
    # These are this script's own children by construction, so killing them cannot reach a process
    # the operator cares about.
    pkill -9 -f 'scripts/run\.sh' 2>/dev/null
    pkill -9 -f 'volucer serve' 2>/dev/null
    pkill -9 -f 'granian --interface' 2>/dev/null
    pkill -9 -f 'wrk -t' 2>/dev/null
    sleep 3
    ports_free && no_strays
}

cell() { # label arm workers [origin-command-override]
    local label="$1" arm="$2" w="$3" override="${4:-}"
    local dir="$OUT_DIR/cells/$label"
    rm -rf "$dir"
    mkdir -p "$dir"

    if ! wait_ports; then
        printf '%s\t%s\t%s\t%s\tSKIP\t0\t0\t0\t0\t0\t0\n' "$label" "$arm" "$w" "-" >>"$OUT"
        echo "  $label: port range / process table never cleared"
        return 1
    fi

    if [ -n "$override" ]; then
        printf 'ORIGIN_COMMAND_PYTHON="%s"\n' "$override" >"$dir/origin-winner.env"
    fi

    local rc=0
    SERVER_CPUS="$SERVER_CPUS" CLIENT_CPUS="$CLIENT_CPUS" THREADS="$THREADS" \
        WORKERS="$w" ARMS="$arm" RUNDIR="$dir" CONC="$CONC" DUR="$DUR" ROUNDS="$ROUNDS" \
        timeout --signal=TERM --kill-after=30 900 bash "$HERE/run.sh" >"$dir/out.log" 2>&1
    rc=$?

    if [ "$rc" != 0 ] || ! grep -q 'gate ok' "$dir/out.log"; then
        printf '%s\t%s\t%s\t%s\tFAIL\t0\t0\t0\t0\t0\t0\n' "$label" "$arm" "$w" "-" >>"$OUT"
        echo "  $label: FAILED (exit=$rc)"
        grep -E 'FATAL|NOT MEASURED|SKIP ' "$dir/out.log" | head -2 | sed 's/^/      /'
        # `run.sh`'s teardown does not run when `timeout` kills it, and a failed cell that leaves a
        # server behind is the next cell's "random" port conflict.
        wait_ports || echo "  $label: WARNING, could not clear processes/ports"
        return 1
    fi

    python3 "$HERE/sat-cell.py" "$dir/languages.tsv" "$dir/memory.tsv" \
        "$label" "$arm" "$w" "$NPROC" "$SERVER_CPUS" >>"$OUT"

    # One line per concurrency level from this cell. The `*` marks the level that pegged the cores,
    # which is the row that is an actual ceiling rather than an approach to one.
    awk -F'\t' -v OFS=' ' '{
        mark = ($10 >= 90) ? "*" : " "
        printf "  %s %-16s w=%-3s c=%-5s %8s rps  %5s cores (%3s%% of %s)  %6s rps/core  p50 %6s ms\n",
               mark, $1, $3, $4, $5, $6, $10, $11, $7, $8
    }' <<<"$(tail -n +2 "$OUT" | grep -P "^$(printf '%s' "$label")\t")"

    wait_ports || true
}

echo "=== saturation sweep ==="
echo "  host:        $NPROC cores"
echo "  server cpus: $SERVER_CPUS"
echo "  client cpus: $CLIENT_CPUS ($THREADS wrk threads)"
echo "  concurrency: $CONC   duration: $DUR   rounds: $ROUNDS"
echo "  fd limit:    $FD_LIMIT"
echo "  arms:        $ARMS_HERE"
echo

printf 'label\tarm\tworkers\tconc\trps\tserver_cores\trps_per_core\tp50_ms\tpss_mb\tcpu_pct\tcores_allowed\n' >"$OUT"

for arm in $ARMS_HERE; do
    case "$arm" in
        php-attach)
            echo "--- php-attach: a lane is a process, each serving one request at a time ---"
            for w in $PHP_WORKERS; do
                cell "php-w$w" php-attach "$w" || true
            done
            ;;
        python-upstream)
            echo "--- python-upstream: granian, default blocking-thread pool ---"
            for w in $GRAN_WORKERS; do
                cell "gran-w$w" python-upstream "$w" "$(granian_command)" || true
            done
            if [ -n "$GRAN_BT" ]; then
                echo
                echo "--- python-upstream: granian --blocking-threads $GRAN_BT ---"
                for w in $GRAN_WORKERS; do
                    cell "granbt$GRAN_BT-w$w" python-upstream "$w" \
                        "$(granian_command "--blocking-threads $GRAN_BT")" || true
                done
            fi
            ;;
        *)
            echo "saturate.sh: unknown arm '$arm'" >&2
            exit 1
            ;;
    esac
    echo
done

echo "=== results: the saturated row per configuration (cpu_pct marks the ceiling) ==="
{
    # Only the pegged rows: the rest are the approach to that number, and mixing them into one
    # table is what made an earlier version quote an unsaturated rate as a ceiling.
    head -1 "$OUT"
    tail -n +2 "$OUT" | awk -F'\t' '$10 >= 90' | sort -t$'\t' -k6 -nr
} >"$OUT_DIR/saturate.sorted.tsv"

column -t -s$'\t' "$OUT_DIR/saturate.sorted.tsv" 2>/dev/null ||
    awk -F'\t' '{ printf "%-16s %-16s %4s %5s %9s %6s %8s\n", $1, $2, $3, $4, $5, $6, $7 }' \
        "$OUT_DIR/saturate.sorted.tsv"

# If nothing reached the budget, say so plainly rather than letting the reader pick a number out of
# a table of approaches.
if [ "$(tail -n +2 "$OUT_DIR/saturate.sorted.tsv" | grep -c .)" = "0" ]; then
    echo
    echo "  NO CONFIGURATION PEGGED ITS CORE BUDGET. No row here is a ceiling; the highest"
    echo "  rps/core is the best efficiency observed, not the best achievable. Re-run with a"
    echo "  narrower SERVER_CPUS or a higher CONC before quoting any of it."
fi

echo
echo "cpu_pct near 100 means that configuration pegged the cores it was given, so its rps is a"
echo "real ceiling for that CPU budget. rps_per_core is the figure that survives a change of host."
echo "raw: $OUT"
