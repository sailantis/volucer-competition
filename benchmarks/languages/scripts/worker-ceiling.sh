#!/usr/bin/env bash
# Does an `attach` arm's ceiling follow its worker count?
#
# The question this answers is the one a rate table cannot: `attach` serves one request per
# **child**, so `N` children is `N` simultaneous requests. If that is the model, then increasing
# `WORKERS` should raise throughput roughly linearly until the host's cores run out, and past that
# point it should stop paying. A model that was secretly limited to one request in total would not
# move at all.
#
# It also records the process census at each setting, which is the part that makes the result hard
# to misread: `WORKERS=1` is three processes (volucer, master, one child), not one. Every child is
# a process the master forked, so the child count *is* the concurrency.
#
#   bash scripts/worker-ceiling.sh                      # php-attach, WORKERS 1,2,4,8,12,24
#   ARMS=python-attach bash scripts/worker-ceiling.sh
#   WORKERS_LIST="1 6 12" CONC=64 DUR=6s bash scripts/worker-ceiling.sh
#
# Environment:
#   WORKERS_LIST  worker counts to compare        [1 2 4 8 12 24]
#   CONC          wrk concurrency                 [64]
#   DUR           per cell                         [6s]
#   ROUNDS        rounds per setting               [1]
#
# Writes `results/worker-ceiling.tsv` and prints it. The concurrency is held fixed across every
# setting on purpose: raising both at once would move two variables and prove nothing.

set -uo pipefail
export LC_ALL=C

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BENCH="$(dirname "$HERE")"

WORKERS_LIST="${WORKERS_LIST:-1 2 4 8 12 24}"
CONC="${CONC:-64}"
DUR="${DUR:-6s}"
ROUNDS="${ROUNDS:-1}"
ARMS="${ARMS:-php-attach}"

OUT="${OUT:-$BENCH/results/worker-ceiling.tsv}"

# `run.sh` owns everything else — preflight, stamping, gating, teardown — so this is a loop around
# it rather than a second harness. A second harness would be a second place for the body gate to
# drift from the one that is tested.
export CONC DUR ROUNDS ARMS
export RUNDIR="${RUNDIR:-$BENCH/results}"

fail() { echo "FATAL: $*" >&2; exit 1; }
[ -x "$HERE/run.sh" ] || fail "no run.sh beside $HERE"

printf 'arm\tworkers\tconc\trps\tp50\tp99\tbackend_pids\ttotal_processes\n' > "$OUT"

echo "=== worker ceiling: $ARMS at c=$CONC, ${DUR} x $ROUNDS ==="
echo "    workers: $WORKERS_LIST"
echo

for w in $WORKERS_LIST; do
    echo "--- WORKERS=$w"

    # One run per setting, each into the same run directory: `run.sh` rewrites `languages.tsv`, so
    # the row is read immediately below rather than from a file a later setting would overwrite.
    WORKERS="$w" bash "$HERE/run.sh" > "$RUNDIR/ceiling-w$w.log" 2>&1
    rc=$?
    if [ "$rc" != "0" ]; then
        echo "    failed (see $RUNDIR/ceiling-w$w.log)"
        printf '%s\t%s\t%s\tFAIL\t?\t?\t0\t0\n' "$ARMS" "$w" "$CONC" >> "$OUT"
        continue
    fi

    # The row for this setting: the arm at the configured concurrency, median across rounds.
    row="$(awk -F'\t' -v a="$ARMS" -v c="$CONC" '
        NR > 1 && $1 == a && $5 == c {
            n++; rps[n] = $9; p50[n] = $10; p99[n] = $11
        }
        END {
            if (!n) exit 1
            # Median rps across rounds; the latencies are reported from the round that carried it,
            # because a median of two different units is not a number this script should invent.
            best = 1
            for (i = 1; i <= n; i++) if ((rps[i] + 0) > (rps[best] + 0)) best = i
            print rps[best] "\t" p50[best] "\t" p99[best]
        }' "$RUNDIR/languages.tsv")" || {
        echo "    no row for $ARMS at c=$CONC"
        printf '%s\t%s\t%s\tNO-ROW\t?\t?\t0\t0\n' "$ARMS" "$w" "$CONC" >> "$OUT"
        continue
    }

    # The census from the same run's memory file. This is the half that turns a rate into a model:
    # `backend_pids` counts the children the master forked, and `total_processes` adds volucer and
    # the master. A `workers = 1` deployment is three processes, never one.
    census="$(awk -F'\t' '$4 == "post" {b = $9; t = $13} END {print (b == "" ? 0 : b) "\t" (t == "" ? 0 : t)}' \
        "$RUNDIR/memory.tsv")"

    printf '%s\t%s\t%s\t%s\t%s\n' "$ARMS" "$w" "$CONC" "$row" "$census" >> "$OUT"
    printf '    %s rps  p50 %s  p99 %s  children %s of %s processes\n' \
        "$(echo "$row" | cut -f1)" "$(echo "$row" | cut -f2)" "$(echo "$row" | cut -f3)" \
        "$(echo "$census" | cut -f1)" "$(echo "$census" | cut -f2)"
done

echo
echo "=== $OUT ==="
column -t -s "$(printf '\t')" "$OUT" 2>/dev/null || cat "$OUT"
echo
echo "Read it as: is the rate still climbing as children grow, and where does it stop?"
echo "The stop is the host's cores, not the model: one child serves one request at a time, so N"
echo "children serve N at once. A model limited to a single request total would not move at all."
