#!/usr/bin/env bash
# Finding each arm's limit, in two phases, because the two axes cost different amounts
# and the attach arms are already known to be flat in one of them.
#
# PHASE 1 -- the worker axis at a fixed, high concurrency.
#   `attach` is serial per child, so its rate follows WORKERS and is invariant to `c`
#   above `c = WORKERS`: measured at 16 workers, python-attach went 30,136 / 30,088 /
#   30,388 / 29,595 rps across c=64/128/256/384, while its p50 grew 6.2x. Spending
#   the ladder on that arm measures a queue, not a capacity. Sweeping WORKERS at
#   c=384 costs one concurrency per worker count and answers "where does it stop
#   following the process count" directly.
#
# PHASE 2 -- the concurrency ladder on the arms that are actually still climbing.
#   The measured origins gain monotonically with `c`, so they need the ladder; and
#   only at their own WORKERS, because phase 1 already said which worker count is
#   their best.
set -o pipefail
# `BENCH_ENV` exports VOLUCER/PYTHON/RUBY/NODE/EPHPM, the gem bin dir, and CLIENT_SSH/
# CLIENT_TARGET_HOST. `REPO` defaults to the checkout this script lives in.
source "${BENCH_ENV:-$HOME/bench-env.sh}"
REPO="${REPO:-$(cd "$(dirname "$0")/../../.." && pwd)}"
cd "$REPO" || exit 1

LOCK=${LIMITS_LOCK:-/tmp/limits.lock}
exec 9>"$LOCK"
if ! flock -n 9; then
    echo "another limits run holds $LOCK; refusing to corrupt its grid" >&2
    exit 1
fi

check() { # rundir
    local f="$1/languages.tsv" n d
    n=$(awk 'NR>1{print $1}' "$f" | sort -u | wc -l)
    d=$(awk 'NR>1{print $1"/"$5"/"$6}' "$f" | sort | uniq -d | wc -l)
    echo "  integrity: $n arms, $d duplicate cells"
    [ "$d" -eq 0 ] || { echo "FAIL: $d duplicate cells in $f" >&2; exit 1; }
}

export ROUNDS=3
export DUR=10s
export WARMUP=3s
export THREADS=8
export CONC=384

echo "##################################################"
echo " PHASE 1: WORKERS 16/32/64 at c=384 (all nine arms)"
echo "##################################################"
for W in 16 32 64; do
    OUT="$PWD/benchmarks/languages/results/limits/p1-w$W"
    rm -rf "$OUT"; mkdir -p "$OUT"
    cp benchmarks/languages/results/origin-winner.env "$OUT/origin-winner.env"
    echo "--- WORKERS=$W"
    RUNDIR="$OUT" WORKERS=$W bash benchmarks/languages/scripts/run.sh || exit 1
    check "$OUT"
done

echo "##################################################"
echo " PHASE 2: concurrency ladder on the climbing arms, at their best WORKERS"
echo "##################################################"
export CONC=64,128,192,256,384
export ARMS=php-upstream,python-upstream,ruby-upstream,node-upstream,ruby-serial-upstream
for W in 32 64; do
    OUT="$PWD/benchmarks/languages/results/limits/p2-w$W"
    rm -rf "$OUT"; mkdir -p "$OUT"
    cp benchmarks/languages/results/origin-winner.env "$OUT/origin-winner.env"
    echo "--- WORKERS=$W  ARMS=$ARMS"
    RUNDIR="$OUT" WORKERS=$W bash benchmarks/languages/scripts/run.sh || exit 1
    check "$OUT"
done
echo "ALL DONE"
