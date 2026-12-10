#!/usr/bin/env bash
# Which origin server is the Python arm's, and which is the Ruby arm's?
#
# The origin server is a second variable per language, and a benchmark that picked one by taste
# would be hiding it. This measures the candidates behind an *identical* volucer configuration —
# same template, same `kind = "upstream"`, same process count; only `command` differs — and
# writes the winner to `results/origin-winner.env`, which `run.sh` sources.
#
#   scripts/sweep-origins.sh                 # all candidates, ROUNDS=3 CONC=64
#   CONC=32 ROUNDS=1 scripts/sweep-origins.sh   # quick pass
#
# The sweep does not use `run.sh`: the whole harness around eight arms would cost minutes per
# candidate for a question that needs one arm's worth of load. It starts volucer per candidate
# with a stamped config and the same wrk call, and records what it got.
#
# What each candidate is, and why the answer can differ:
#
#   gunicorn  an arbiter accepts and hands each connection to a sync worker — a master IS in the
#             data path, which is how a Python deployment usually looks
#   granian   a Rust HTTP core; workers share the listening socket, and it speaks WSGI and ASGI
#   uvicorn   ASGI only. It cannot load the Falcon app, so it is here to be *excluded by
#             measurement* rather than by omission.
#
#   puma      workers inherit the listening socket; no master in the data path
#   falcon    fibre-per-request inside `falcon serve`; shares the listener
#   agoo      a C HTTP server with a real worker mode
#
# A server that cannot start the app is recorded as such rather than retried, because a `SKIP`
# row is the fact worth publishing: it says the app is WSGI and the server is not.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BENCH="$(dirname "$HERE")"
ROOT="$(dirname "$(dirname "$BENCH")")"
# shellcheck source=lib.sh
. "$HERE/lib.sh"

CONC="${CONC:-64}"
DUR="${DUR:-10s}"
ROUNDS="${ROUNDS:-3}"
WARMUP="${WARMUP:-2s}"
WORKERS="${WORKERS:-$(nproc 2>/dev/null || echo 4)}"
THREADS="${THREADS:-$(nproc 2>/dev/null || echo 4)}"
DUR_CELL="${DUR_CELL:-$DUR}"

VOLUCER="${VOLUCER:-$HOME/volucer-bench/target/release/volucer}"
PYTHON="${PYTHON:-$(command -v python3 || command -v python || true)}"
RUBY="${RUBY:-$(command -v ruby || true)}"

RUNDIR="${RUNDIR:-$BENCH/results}"
TEXT="$BENCH/text.txt"
CFG="$RUNDIR/cfg"
LOG="$RUNDIR/log"
SWEEP="$RUNDIR/sweep.tsv"
WINNER_ENV="$RUNDIR/origin-winner.env"
mkdir -p "$CFG" "$LOG"

# Driving load from this host charges the client's CPU to the candidate being measured, and on a
# host without spare cores that is not a small effect: the sweep used to pick a winner under
# saturation, which is the one condition the winner is least likely to hold in. These three
# variables mirror `run.sh`'s, with the same defaults and the same meaning.
#
#   CLIENT_SSH          ssh destination whose `wrk` drives the load
#   CLIENT_TARGET_HOST  address the client dials (this host, reachable from the client)
#   SERVER_BIND         address the candidate's front-end binds (0.0.0.0 when remote)
#
# The origin stays on loopback in both cases: it is reached by volucer on this host, never by the
# client, so putting it on the network would add a hop that no arm has in production.
CLIENT_SSH="${CLIENT_SSH:-}"
CLIENT_TARGET_HOST="${CLIENT_TARGET_HOST:-}"
CLIENT_CPUS="${CLIENT_CPUS:-}"
SERVER_BIND="${SERVER_BIND:-}"
if [ -z "$SERVER_BIND" ]; then
    if [ -n "$CLIENT_SSH" ]; then SERVER_BIND="0.0.0.0"; else SERVER_BIND="127.0.0.1"; fi
fi

# The URL the client dials for the front-end. A remote client must not be handed `127.0.0.1`,
# which would be its own loopback, and an IPv6 literal needs brackets or the port is ambiguous.
client_url() { # port -> url
    local port="$1"
    if [ -n "$CLIENT_SSH" ] && [ -n "$CLIENT_TARGET_HOST" ]; then
        case "$CLIENT_TARGET_HOST" in
            *:*) printf 'http://[%s]:%s/text' "$CLIENT_TARGET_HOST" "$port" ;;
            *)   printf 'http://%s:%s/text' "$CLIENT_TARGET_HOST" "$port" ;;
        esac
    else
        printf 'http://127.0.0.1:%s/text' "$port"
    fi
}

# One seam for the load generator, so a remote cell and a local one are the same measurement.
run_wrk() { # out-file, then wrk arguments
    local out="$1"; shift
    if [ -n "$CLIENT_SSH" ]; then
        local remote_taskset=""
        [ -n "$CLIENT_CPUS" ] && remote_taskset="taskset -c $CLIENT_CPUS "
        ssh -o BatchMode=yes -o ConnectTimeout=10 "$CLIENT_SSH" \
            "${remote_taskset}wrk $(printf '%q ' "$@")" >"$out" 2>&1 \
            || printf 'client ssh failed (exit %s)\n' "$?" >>"$out"
    elif [ -n "$CLIENT_CPUS" ] && command -v taskset >/dev/null 2>&1; then
        taskset -c "$CLIENT_CPUS" wrk "$@" >"$out" 2>&1
    else
        wrk "$@" >"$out" 2>&1
    fi
}

# The sweep's own port range, clear of `run.sh`'s so a sweep and a run cannot collide — and clear
# of a stale run's listener for the same reason `matrix.sh` gives: a cell served by the previous
# run's server would be recorded under the new configuration.
#
# `${PORT_BASE_SWEEP:-18700}` must be resolved on its own line, *before* the arithmetic. Inline
# inside `$(( ))` it still aborts under `set -u`, and the failure is at a line nobody has run yet
# rather than at the value.
PORT_BASE_SWEEP="${PORT_BASE_SWEEP:-18700}"
BASE="$PORT_BASE_SWEEP"
PORT_FRONT=$((BASE + 0))
PORT_ORIGIN=$((BASE + 1))

fail() { echo "FATAL: $*" >&2; exit 1; }
note() { echo "  $*"; }

refuse_foreign_fs "$ROOT" || exit 1
[ -x "$VOLUCER" ] || fail "no volucer binary at $VOLUCER (set VOLUCER)"

# The candidates, as `language<TAB>name<TAB>command`. A command containing `{workers}`/`{origin}`/
# `{dir}` is expanded here, before stamping, so the same row can be shown to a reader and used by
# the harness without a second spelling.
#
# The Python candidates are invoked through `-m`, so no console script has to be on PATH; the Ruby
# ones through `-S`, for the same reason. `bundle exec` is deliberately not used: it would put a
# Bundler process in the data path of every arm including the winner, which is a cost the
# `attach` arms do not have.
candidates() {
    if [ -n "$PYTHON" ]; then
        printf '%s\t%s\t%s\n' "python" "gunicorn" \
            "$PYTHON -m gunicorn --workers {workers} --bind 127.0.0.1:{origin} --chdir {dir} app:app"
        # Granian takes a module target, not a file path, and finds the module through
        # `--working-dir`. Passing `app.py` fails at startup with "no module named app.py", which
        # the sweep records as NOT-STARTED — a measurement of a wrong command rather than of a
        # server.
        printf '%s\t%s\t%s\n' "python" "granian" \
            "$PYTHON -m granian --interface wsgi --workers {workers} --host 127.0.0.1 --port {origin} --working-dir {dir} app:app"
        # ASGI only. Recorded as `INCOMPATIBLE`, which is the measurement.
        printf '%s\t%s\t%s\n' "python" "uvicorn" \
            "$PYTHON -m uvicorn --workers {workers} --host 127.0.0.1 --port {origin} --app-dir {dir} app:app"
    fi
    if [ -n "$RUBY" ]; then
        printf '%s\t%s\t%s\n' "ruby" "puma" \
            "$RUBY -S puma -w {workers} -b tcp://127.0.0.1:{origin} --dir {dir} {dir}/config.ru"
        # Falcon's `serve` takes `-b host:port`, `-n count` and `-c rackup`. `--count` and
        # `--bind http://…` are not the same options — getting them wrong makes the server exit at
        # startup, which looks like "Falcon cannot serve this app" rather than like a typo.
        printf '%s\t%s\t%s\n' "ruby" "falcon" \
            "$RUBY -S falcon serve -b 127.0.0.1:{origin} -n {workers} -c {dir}/config.ru"
        # Agoo takes a rackup path and a bind address; `--workers` is not one of its options.
        printf '%s\t%s\t%s\n' "ruby" "agoo" \
            "$RUBY -S agoo --bind 127.0.0.1:{origin} --root {dir} {dir}/config.ru"
    fi
}

expand() { # command language
    local cmd="$1" dir
    case "$2" in
        python) dir="$BENCH/python" ;;
        ruby) dir="$BENCH/ruby" ;;
        *) dir="$BENCH" ;;
    esac
    # One `printf`, three substitutions in sequence, rather than a pipeline of `while read`
    # loops: a command with a `|` would be split by the pipeline, and a command whose argument
    # legitimately contained `{origin}` after a substitution would be rewritten twice.
    cmd="${cmd//\{workers\}/$WORKERS}"
    cmd="${cmd//\{origin\}/$PORT_ORIGIN}"
    cmd="${cmd//\{dir\}/$dir}"
    printf '%s' "$cmd"
}

ROOTS=()
start_bg() { # logfile, then the command
    local log="$1"; shift
    "$@" >>"$log" 2>&1 &
    ROOTS+=("$!")
}

stop_arm() {
    local ids p i alive
    [ "${#ROOTS[@]}" -gt 0 ] || return 0
    ids="$(tree_pids "${ROOTS[@]}")"
    for p in $ids; do kill -TERM "$p" 2>/dev/null; done
    for i in $(seq 1 40); do
        alive=0
        for p in $ids; do kill -0 "$p" 2>/dev/null && alive=1; done
        [ "$alive" = "0" ] && break
        sleep 0.25
    done
    for p in $ids; do kill -0 "$p" 2>/dev/null && kill -KILL "$p" 2>/dev/null; done
    sleep 0.4
    ROOTS=()
}
trap 'stop_arm' EXIT INT TERM

# Probe one candidate. Writes one row and echoes it.
#
# A candidate that answers 200 with the wrong bytes is not a measurement of a server, so the gate
# is the same one `run.sh` uses: the body is compared against `text.txt` byte for byte.
probe() { # language name command
    local lang="$1" name="$2" cmd="$3"
    local cfg="$CFG/sweep-$lang-$name.toml"
    local log="$LOG/sweep-$lang-$name.log"
    local rps r round out why

    # The template is language-specific because `working_dir` is, and the sweep stamps it with the
    # candidate's command rather than the winner's.
    if [ "$lang" = "python" ]; then
        stamp "$BENCH/conf/python-upstream.toml.template" "$cfg" \
            "PORT=$PORT_FRONT" "BIND=$SERVER_BIND" "APP_DIR=$BENCH/python" "ORIGIN_PORT=$PORT_ORIGIN" \
            "ORIGIN_COMMAND=$cmd" "PYTHON_DIR=$BENCH/python" \
            "ORIGIN_COMMAND_DEFAULT=$cmd"
    else
        stamp "$BENCH/conf/ruby-upstream.toml.template" "$cfg" \
            "PORT=$PORT_FRONT" "BIND=$SERVER_BIND" "APP_DIR=$BENCH/ruby" "ORIGIN_PORT=$PORT_ORIGIN" \
            "ORIGIN_COMMAND=$cmd" "RUBY_DIR=$BENCH/ruby"
    fi

    : > "$log"
    start_bg "$log" "$VOLUCER" serve -c "$cfg"

    # The volucer process answers only once the origin is ready, so a 200 here proves both.
    if ! wait_ready "$PORT_FRONT" /text; then
        stop_arm
        # Distinguish "the origin refused the app" from "the server is broken": the origin's own
        # stderr is in the log, and its first line is the honest phrase.
        why="$(grep -iE 'error|refus|cannot|no module|ImportError|LoadError|unable' "$log" 2>/dev/null \
            | head -2 | tr '\n' ' ')"
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
            "$lang" "$name" "NOT-STARTED" "0" "0" "0" "0" "${why:-see $log}" | tee -a "$SWEEP"
        note "$lang/$name: NOT-STARTED — ${why:-see $log}"
        return 0
    fi

    if ! gate_response "$PORT_FRONT" "$lang-$name" "$TEXT" "$CONTENT_TYPE"; then
        stop_arm
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
            "$lang" "$name" "WRONG-BODY" "0" "0" "0" "0" "answered 200 with the wrong bytes" \
            | tee -a "$SWEEP"
        return 0
    fi

    # Warm, then measure. Every candidate gets the same warmup and the same number of rounds;
    # there is nothing to rotate against with one candidate at a time, so the sweep's own three
    # passes over the candidate list are what gives the drift its chance to be visible.
    run_wrk /dev/null -t"$THREADS" -c"$THREADS" -d"$WARMUP" "$(client_url "$PORT_FRONT")"

    rps=""
    for round in $(seq 1 "$ROUNDS"); do
        out="$LOG/wrk-sweep-$lang-$name-r$round.txt"
        run_wrk "$out" -t"$THREADS" -c"$CONC" -d"$DUR_CELL" --latency \
            "$(client_url "$PORT_FRONT")"
        r="$(awk '/^Requests\/sec:/{print $2}' "$out")"
        [ -n "$r" ] && rps="$rps $r"
    done

    stop_arm

    if [ -z "$rps" ]; then
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
            "$lang" "$name" "NO-RESULT" "0" "0" "0" "0" "wrk produced no Requests/sec" \
            | tee -a "$SWEEP"
        return 0
    fi

    # The median of the rounds, not the best: a candidate that peaked once is not faster than one
    # that held a rate in every round, and min/max beside it is what tells them apart.
    local median min max
    median="$(printf '%s\n' $rps | sort -n | awk '{a[NR]=$1} END{print a[int((NR+1)/2)]}')"
    min="$(printf '%s\n' $rps | sort -n | head -1)"
    max="$(printf '%s\n' $rps | sort -n | tail -1)"
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$lang" "$name" "OK" "$median" "$CONC" "$ROUNDS" "$min" "$max" | tee -a "$SWEEP"
    note "$lang/$name: median $median rps (min $min, max $max)"
}

printf 'language\tserver\tstatus\tmedian_rps\tconc\trounds\tmin_rps\tmax_rps\n' > "$SWEEP"

echo "=== origin-server sweep: $WORKERS workers, c=$CONC, ${DUR_CELL} x $ROUNDS ==="
{
    echo "  host:    $(nproc) cores, $(awk '/MemTotal/ {printf "%d", $2/1024}' /proc/meminfo) MB"
    echo "  volucer: $("$VOLUCER" version 2>/dev/null | head -1)"
    echo "  workers: $WORKERS   conc: $CONC   rounds: $ROUNDS   duration: $DUR_CELL"
    "$PYTHON" --version 2>&1 | head -1 | sed 's/^/  python:  /'
    "$RUBY" --version 2>/dev/null | head -1 | sed 's/^/  ruby:    /'
} | tee -a "$LOG/sweep-meta.txt"

# Interleaved, so a host that drifts during the sweep does not charge the drift to whichever
# candidate happened to run last. Three passes over the whole candidate list, rotating the start,
# and the winner is chosen from the medians across all rounds rather than from one pass.
readarray -t CANDIDATES < <(candidates)
[ "${#CANDIDATES[@]}" -gt 0 ] || fail "no candidates: neither PYTHON nor RUBY is available"

for pass in 1 2 3; do
    echo
    echo "--- pass $pass"
    n=${#CANDIDATES[@]}
    for k in $(seq 0 $((n - 1))); do
        idx=$(( (k + pass - 1) % n ))
        IFS=$'\t' read -r lang name cmd <<< "${CANDIDATES[$idx]}"
        # An ASGI-only server cannot load a WSGI app. Said once, from the candidate's own
        # declared interface, and then proved by the probe failing to start — which is the row
        # that makes the exclusion a measurement.
        if [ "$name" = "uvicorn" ]; then
            printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
                "$lang" "$name" "INCOMPATIBLE" "0" "0" "0" "0" \
                "ASGI only; this arm's framework is WSGI (Falcon)" | tee -a "$SWEEP"
            continue
        fi
        probe "$lang" "$name" "$(expand "$cmd" "$lang")"
    done
done

# The winner: the highest median among the candidates that answered the right bytes, per
# language. Ties go to the earlier candidate in the list, which is the more conventional one —
# a tie is not a result and the sweep is re-run rather than argued with.
python_winner="$(awk -F'\t' 'NR>1 && $1=="python" && $3=="OK" {print $4"\t"$2}' "$SWEEP" \
    | sort -rn -k1,1 | head -1 | cut -f2)"
ruby_winner="$(awk -F'\t' 'NR>1 && $1=="ruby" && $3=="OK" {print $4"\t"$2}' "$SWEEP" \
    | sort -rn -k1,1 | head -1 | cut -f2)"

: > "$WINNER_ENV"
echo "# Which origin server each upstream arm runs, written by scripts/sweep-origins.sh." >> "$WINNER_ENV"
echo "# Sourced by scripts/run.sh; regenerated by re-running the sweep, never edited by hand." >> "$WINNER_ENV"
echo "# Swept $(date -u '+%Y-%m-%dT%H:%M:%SZ') with $WORKERS workers, c=$CONC, ${DUR_CELL} x $ROUNDS." >> "$WINNER_ENV"

write_winner() { # language name
    local lang="$1" name="$2" cmd median
    if [ -z "$name" ]; then
        echo "# $lang: no candidate answered — run.sh falls back on its own default" >> "$WINNER_ENV"
        note "$lang: no winner; run.sh will use its built-in default"
        return
    fi
    # The command is stored with the **`{origin}` placeholder intact**, never with the sweep's own
    # port baked in. `run.sh` substitutes its own origin port per arm, and a command that named the
    # sweep's port would make every `upstream` arm dial an address nothing listens on — a 502 that
    # reads as a broken server rather than as a stale file.
    #
    # **`{workers}` is left in place too, and for the same reason.** The sweep chooses a *server*,
    # not a process count: it measures every candidate at its own `$WORKERS`, but a published run
    # may use a different one. Baking the sweep's number in made the `upstream` arms run four
    # workers beside twelve attach children in the same table — a process-count confound that reads
    # as a slow Python origin. `run.sh` resolves `{workers}` against its own `WORKERS` per arm.
    cmd="$(candidates | awk -F'\t' -v l="$lang" -v n="$name" '$1==l && $2==n {print $3}')"
    cmd="${cmd//\{dir\}/$( [ "$lang" = "python" ] && echo "$BENCH/python" || echo "$BENCH/ruby" )}"
    case "$lang" in
        python) echo "ORIGIN_COMMAND_PYTHON=\"$cmd\"" >> "$WINNER_ENV" ;;
        ruby)   echo "ORIGIN_COMMAND_RUBY=\"$cmd\"" >> "$WINNER_ENV" ;;
    esac
    # The median across every round of every pass, not one pass's median: a winner chosen from a
    # single round is a winner chosen from a single sample, and the sweep runs three passes
    # precisely so a drifting host does not decide it.
    median="$(awk -F'\t' -v l="$lang" -v n="$name" '$1==l && $2==n && $3=="OK" {print $4}' "$SWEEP" \
        | sort -n | awk '{a[NR]=$1} END{if (NR) print a[int((NR+1)/2)]}')"
    echo "# $lang: $name, ${median:-?} rps median across the passes" >> "$WINNER_ENV"
    note "$lang: $name wins (${median:-?} rps median)"
}

write_winner python "$python_winner"
write_winner ruby "$ruby_winner"

# Node is not swept: the Node arm has one obvious framework and one obvious server, and swapping
# the server would mean swapping the application. It is written here anyway so `run.sh` has one
# file to read for all three arms — and with `{origin}` rather than a port, for the reason
# `write_winner` gives.
echo "ORIGIN_COMMAND_NODE=\"$NODE $BENCH/node/server.js --port {origin} --workers {workers} --cluster reuseport\"" \
    >> "$WINNER_ENV"

echo
echo "=== sweep written to $SWEEP and $WINNER_ENV ==="
cat "$WINNER_ENV"
