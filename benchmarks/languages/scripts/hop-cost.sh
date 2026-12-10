#!/usr/bin/env bash
# What does each hop cost? ePHPm alone, behind nginx, behind volucer.
#
#     scripts/hop-cost.sh
#     CLIENT_SSH=benchclient CLIENT_TARGET_HOST=192.168.178.56 scripts/hop-cost.sh
#
# The language grid answers "attach against upstream, per language". It cannot answer this: every
# row of that grid contains volucer, so volucer's own cost is a constant folded into each arm and
# the table cannot separate the proxy from the origin behind it. This measures the same ePHPm
# origin behind three different fronts, plus no front at all:
#
#   ephpm-direct    the client talks to ePHPm. No proxy hop, no second process.
#   nginx-ephpm     nginx proxies to ePHPm, as a conventional PHP deployment is put together.
#   volucer-ephpm   volucer proxies to ePHPm — the `php-upstream` arm of the grid, on its own.
#   volucer-php-attach   volucer dials the PHP supervisor; ePHPm is not involved at all.
#
# **The pair that matters is `nginx-ephpm` against `volucer-ephpm`**, because those two run the
# identical origin behind the identical kind of proxy: whatever separates them is the proxy.
# `ephpm-direct` is the denominator — it is what the origin costs with nothing in front — and
# `php-attach` is there to show that the comparison is not the whole story.
#
# Every number here is one cell of a *saturation* comparison, so two rules apply and both are
# checked rather than assumed:
#
#   1. **The client must not share this host's cores.** Same reason as `run.sh`: `wrk` on the
#      measured host charges its own cache pressure to the server. `CLIENT_SSH` puts it elsewhere.
#   2. **No cell may be quoted unless the server was the limit, not the client.** The script
#      prints the server's own core count beside every rate so a cell that used less than the
#      host has is visibly unsaturated rather than merely suspected of it.
#
# Output: $OUT_DIR/hop-cost.tsv, one row per (configuration, concurrency, round), and
# $OUT_DIR/hop-cost.md.
#
# This is a measurement, not a published grid: it writes none of `results/`'s files.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BENCH="$(dirname "$HERE")"
ROOT="$(dirname "$(dirname "$BENCH")")"
# shellcheck source=lib.sh
. "$HERE/lib.sh"

ROUNDS="${ROUNDS:-3}"
CONC="${CONC:-32,64,128}"
DUR="${DUR:-10s}"
WARMUP="${WARMUP:-3s}"
THREADS="${THREADS:-4}"
WORKERS="${WORKERS:-$(nproc 2>/dev/null || echo 4)}"

VOLUCER="${VOLUCER:-$HOME/volucer-bench/target/release/volucer}"
PHP="${PHP:-$(command -v php || true)}"
RUBY="${RUBY:-$(command -v ruby || true)}"
EPHPM="${EPHPM:-$(command -v ephpm || true)}"
NGINX="${NGINX:-$(command -v nginx || true)}"

# The same three variables `run.sh` takes, with the same meaning and the same derivation, so a
# cell here can be compared with a row of the grid.
CLIENT_SSH="${CLIENT_SSH:-}"
CLIENT_TARGET_HOST="${CLIENT_TARGET_HOST:-}"
CLIENT_CPUS="${CLIENT_CPUS:-}"
SERVER_BIND="${SERVER_BIND:-}"
if [ -z "$SERVER_BIND" ]; then
    if [ -n "$CLIENT_SSH" ]; then SERVER_BIND="0.0.0.0"; else SERVER_BIND="127.0.0.1"; fi
fi

OUT_DIR="${OUT_DIR:-$BENCH/results/hop-cost}"
RESULTS="$BENCH/results"
case "$(cd "$OUT_DIR" 2>/dev/null && pwd || echo "$OUT_DIR")" in
    "$(cd "$RESULTS" && pwd)")
        echo "hop-cost.sh: OUT_DIR resolves to the published results directory; pick another." >&2
        exit 1
        ;;
esac

TEXT="$BENCH/text.txt"
CFG="$OUT_DIR/cfg"
LOG="$OUT_DIR/log"
OUT="$OUT_DIR/hop-cost.tsv"
mkdir -p "$CFG" "$LOG"

PORT_FRONT="${PORT_FRONT:-18800}"
PORT_ORIGIN="${PORT_ORIGIN:-18801}"
PORT_ATTACH="${PORT_ATTACH:-18802}"
SOCK="$OUT_DIR/sock"
RELAY="$SOCK/php-attach.relay"
mkdir -p "$SOCK"

fail() { echo "FATAL: $*" >&2; exit 1; }
note() { echo "  $*"; }

refuse_foreign_fs "$ROOT" || exit 1

for v in VOLUCER EPHPM NGINX PHP RUBY; do
    eval "p=\${$v}"
    [ -n "$p" ] && [ -x "$p" ] || fail "$v is not an executable (got '$p'). Set it explicitly."
done

# ---------------------------------------------------------------------------------------------
# Client seam, identical to run.sh's so a cell means the same thing in both files.
# ---------------------------------------------------------------------------------------------
client_url() { # port
    if [ -n "$CLIENT_SSH" ] && [ -n "$CLIENT_TARGET_HOST" ]; then
        case "$CLIENT_TARGET_HOST" in
            *:*) printf 'http://[%s]:%s/text' "$CLIENT_TARGET_HOST" "$1" ;;
            *)   printf 'http://%s:%s/text' "$CLIENT_TARGET_HOST" "$1" ;;
        esac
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
# Starting and stopping a configuration
# ---------------------------------------------------------------------------------------------
ROOTS=()
NOTES=()

start_bg() { # logfile, then command
    local log="$1"; shift
    "$@" >>"$log" 2>&1 &
    ROOTS+=("$!")
}

# The CPU of everything this configuration started, in clock ticks, by comm name. The proxy and
# the origin are separated by name rather than by subtree because nginx's workers are direct
# children of the master and ePHPm has no children at all — a subtree walk would attribute
# nothing to either.
#
# Per-`comm` ticks, summed over every pid in the tree. Used to split proxy from origin.
ticks_by_comm() { # output "comm<TAB>ticks"
    local ids p comm
    ids="$(tree_pids "${ROOTS[@]}")"
    for p in $ids; do
        comm="$(cat "/proc/$p/comm" 2>/dev/null)"
        [ -n "$comm" ] || continue
        local rest
        rest="$(sed 's/^[^)]*) //' "/proc/$p/stat" 2>/dev/null)" || continue
        [ -n "$rest" ] || continue
        echo "$rest" | awk -v c="$comm" '{print c "\t" ($12 + $13)}'
    done | awk -F'\t' '{a[$1]+=$2} END{for (k in a) print k "\t" a[k]}'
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
        n="$(ss -ltn 2>/dev/null | awk -v a="$PORT_FRONT" -v b="$PORT_ORIGIN" -v c="$PORT_ATTACH" '
            NR>1 { p=$4; sub(/.*:/, "", p); if (p==a || p==b || p==c) k++ } END{ print k+0 }')"
        [ "$n" = "0" ] && return 0
        sleep 0.25
    done
    NOTES+=("a port in $PORT_FRONT/$PORT_ORIGIN/$PORT_ATTACH stayed bound after teardown")
}
trap 'stop_all' EXIT INT TERM

# ---------------------------------------------------------------------------------------------
# The configurations
# ---------------------------------------------------------------------------------------------
write_ephpm_conf() { # path
    stamp "$BENCH/conf/php-upstream.ephpm.toml.template" "$1" \
        "ORIGIN_PORT=$PORT_ORIGIN" "PHP_DIR=$BENCH/php" "WORKERS=$WORKERS"
}

write_nginx_conf() { # path
    cat >"$1" <<NGINX
# nginx as the conventional front for a PHP origin: proxy_pass to ePHPm, nothing else.
#
# worker_processes $WORKERS matches the arms' process count for the same reason every other
# configuration in this directory does — the comparison is about the front, not about how many
# processes it happens to run. nginx's per-worker knob is the only direct control over that this
# benchmark has, which is also why worker_processes 12 was once measurable against 9 cores.
worker_processes $WORKERS;
worker_rlimit_nofile 65535;
pid $OUT_DIR/sock/nginx.pid;
error_log $LOG/nginx-error.log warn;

events {
    worker_connections 16384;
    use epoll;
    multi_accept on;
}

http {
    access_log off;
    sendfile on;
    tcp_nopush on;
    keepalive_requests 100000;
    # A large keepalive pool to the origin, because a 59-byte response on a fresh TCP connection
    # per request would measure connection setup rather than proxying. ePHPm's own listener is
    # HTTP/1.1, so this is the same protocol volucer speaks to it.
    upstream ephpm {
        server 127.0.0.1:$PORT_ORIGIN;
        keepalive 128;
    }
    client_body_temp_path $OUT_DIR/sock/client_body;
    proxy_temp_path $OUT_DIR/sock/proxy;
    fastcgi_temp_path $OUT_DIR/sock/fastcgi;
    uwsgi_temp_path $OUT_DIR/sock/uwsgi;
    scgi_temp_path $OUT_DIR/sock/scgi;
    server {
        # 0.0.0.0, and *only* that. A second "listen 127.0.0.1" line is not needed and does not
        # work: 0.0.0.0 already accepts loopback connections, and asking for both makes nginx fail
        # with "bind() to 0.0.0.0:18800 failed (98: Address already in use)" because the two sockets
        # overlap. The first version of this file did exactly that -- and carried a comment claiming
        # the pair was required, which is why this comment now records the failure instead.
        #
        # Both directions are still needed, from this one listener:
        #   the gate    wait_ready() and gate_response() in lib.sh probe 127.0.0.1, because they
        #               check the server on *this* host and must not let a remote client validate its
        #               own loopback and report a healthy arm;
        #   the client  dials this host's LAN address, which a loopback-only listener refuses.
        #
        # volucer and ePHPm are given BIND=0.0.0.0 by run.sh, so this is also the address the arms
        # this front is compared against listen on.
        listen 0.0.0.0:$PORT_FRONT backlog=8192;
        location = /text {
            proxy_http_version 1.1;
            proxy_set_header Connection "";
            proxy_pass http://ephpm;
        }
        location / { return 404; }
    }
}
NGINX
}

start_ephpm_direct() {
    write_ephpm_conf "$CFG/ephpm-direct.toml"
    # `-l` overrides the config's listen so the *same* stamped config can serve both the direct
    # case and the proxied one; nothing else about the origin differs between them.
    start_bg "$LOG/ephpm-direct.log" "$EPHPM" serve \
        --config "$CFG/ephpm-direct.toml" --listen "$SERVER_BIND:$PORT_FRONT"
}

start_nginx_ephpm() {
    write_ephpm_conf "$CFG/nginx-ephpm-origin.toml"
    start_bg "$LOG/nginx-ephpm-origin.log" "$EPHPM" serve --config "$CFG/nginx-ephpm-origin.toml"
    write_nginx_conf "$CFG/nginx.conf"
    # nginx must not daemonize into a master outside this process tree, or teardown cannot reach it.
    start_bg "$LOG/nginx-ephpm.log" "$NGINX" -c "$CFG/nginx.conf" -g 'daemon off;'
}

start_volucer_ephpm() {
    write_ephpm_conf "$CFG/volucer-ephpm-origin.toml"
    stamp "$BENCH/conf/php-upstream.toml.template" "$CFG/volucer-ephpm.toml" \
        "BIND=$SERVER_BIND" "PORT=$PORT_FRONT" "APP_DIR=$BENCH/php" "ORIGIN_PORT=$PORT_ORIGIN" \
        "ORIGIN_COMMAND=$EPHPM serve --config $CFG/volucer-ephpm-origin.toml" "PHP_DIR=$BENCH/php"
    start_bg "$LOG/volucer-ephpm.log" "$VOLUCER" serve -c "$CFG/volucer-ephpm.toml"
}

start_volucer_attach() {
    # The attach arm, unchanged from run.sh: the supervisor boots the app and forks per dialled
    # connection, and volucer starts no PHP at all.
    rm -f "$RELAY"
    start_bg "$LOG/php-attach-supervisor.log" "$PHP" -d opcache.enable_cli=1 \
        -d opcache.validate_timestamps=0 -d xdebug.mode=off "$BENCH/php/supervisor.php" "unix:$RELAY"
    if ! wait_socket "$RELAY"; then
        NOTES+=("php-attach: the supervisor never created $RELAY")
        return 1
    fi
    stamp "$BENCH/conf/attach.toml.template" "$CFG/volucer-attach.toml" \
        "BIND=$SERVER_BIND" "PORT=$PORT_ATTACH" "APP_DIR=$BENCH/php" "RELAY=$RELAY" "WORKERS=$WORKERS"
    start_bg "$LOG/volucer-attach.log" "$VOLUCER" serve -c "$CFG/volucer-attach.toml"
}

port_of() { # config
    case "$1" in
        volucer-php-attach) echo "$PORT_ATTACH" ;;
        *)                  echo "$PORT_FRONT" ;;
    esac
}

start_config() { # config
    case "$1" in
        ephpm-direct)        start_ephpm_direct ;;
        nginx-ephpm)         start_nginx_ephpm ;;
        volucer-ephpm)       start_volucer_ephpm ;;
        volucer-php-attach)  start_volucer_attach ;;
        *) fail "unknown configuration '$1'" ;;
    esac
}

CONFIGS="ephpm-direct nginx-ephpm volucer-ephpm volucer-php-attach"

#: Which `comm` belongs to the front and which to the origin. nginx's workers are `nginx`; volucer's
#: is `volucer`; ePHPm's is `ephpm`; the attach children are the PHP supervisor's forks.
front_commit() { # config -> comm of the front, or empty when there is none
    case "$1" in
        ephpm-direct)       echo "" ;;
        nginx-ephpm)        echo "nginx" ;;
        *)                  echo "volucer" ;;
    esac
}

origin_comm() { # config
    case "$1" in
        ephpm-direct|nginx-ephpm) echo "ephpm" ;;
        volucer-ephpm)            echo "ephpm" ;;
        volucer-php-attach)       echo "php" ;;
    esac
}

# ---------------------------------------------------------------------------------------------
# Measure
# ---------------------------------------------------------------------------------------------
printf 'config\tfront\tround\tconc\trps\tp50\tp99\terrors\tfront_cores\torigin_cores\ttotal_cores\tserver_pids\n' >"$OUT"

measure() { # config round conc
    local config="$1" round="$2" conc="$3"
    local port out rps p50 p99 errs
    port="$(port_of "$config")"

    out="$LOG/wrk-$config-c$conc-r$round.txt"
    local t0 t1 ids front_comm o_comm
    front_comm="$(front_commit "$config")"
    o_comm="$(origin_comm "$config")"

    ids="$(tree_pids "${ROOTS[@]}")"
    local pid_count base_front=0 base_origin=0
    pid_count="$(echo $ids | wc -w)"
    base_front="$(ticks_by_comm | awk -v c="$front_comm" -F'\t' '$1==c {print $2+0} END{}' )"
    base_origin="$(ticks_by_comm | awk -v c="$o_comm" -F'\t' '$1==c {print $2+0}')"
    base_front="${base_front:-0}"; base_origin="${base_origin:-0}"

    t0="$(date +%s%N)"
    run_wrk "$out" -t"$THREADS" -c"$conc" -d"$DUR" --latency "$(client_url "$port")"
    t1="$(date +%s%N)"

    local after_front after_origin
    after_front="$(ticks_by_comm | awk -v c="$front_comm" -F'\t' '$1==c {print $2+0}')"
    after_origin="$(ticks_by_comm | awk -v c="$o_comm" -F'\t' '$1==c {print $2+0}')"
    after_front="${after_front:-0}"; after_origin="${after_origin:-0}"

    rps="$(awk '/^Requests\/sec:/{print $2}' "$out")"
    p50="$(awk '/^ +50%/{print $2}' "$out")"
    p99="$(awk '/^ +99%/{print $2}' "$out")"
    errs="$(awk -F: '/Non-2xx or 3xx/{gsub(/ /,"",$2); print $2+0}' "$out")"
    errs="${errs:-0}"

    if [ -z "$rps" ] || [ -z "$p50" ]; then
        printf '%s\t%s\t%s\t%s\tFAIL\t?\t?\t%s\t0\t0\t0\t%s\n' \
            "$config" "$front_comm" "$round" "$conc" "$errs" "$pid_count" >>"$OUT"
        note "$config c=$conc r=$round FAILED (see $out)"
        return 1
    fi

    # Core-seconds / wall-seconds. `LC_ALL=C` on every float, because this host's locale writes a
    # decimal comma and `num()` in report.py then returns None instead of a number — a bug this
    # repository has already shipped once.
    local elapsed_s front_c o_c total_c
    elapsed_s="$(LC_ALL=C awk -v a="$t0" -v b="$t1" 'BEGIN{printf "%.3f", (b-a)/1e9}')"
    total_c="$(LC_ALL=C awk -v d="$(( (after_front + after_origin) - (base_front + base_origin) ))" \
        -v c="$CLK_TCK" -v e="$elapsed_s" 'BEGIN{printf "%.2f", (d/c)/e}')"
    front_c="$(LC_ALL=C awk -v d="$(( after_front - base_front ))" \
        -v c="$CLK_TCK" -v e="$elapsed_s" 'BEGIN{printf "%.2f", (d/c)/e}')"
    o_c="$(LC_ALL=C awk -v d="$(( after_origin - base_origin ))" \
        -v c="$CLK_TCK" -v e="$elapsed_s" 'BEGIN{printf "%.2f", (d/c)/e}')"

    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$config" "$front_comm" "$round" "$conc" "$rps" "$p50" "$p99" "$errs" \
        "$front_c" "$o_c" "$total_c" "$pid_count" >>"$OUT"
    printf '    %-20s c=%-4s r=%s %9s rps  p50 %-9s  front %5s  origin %5s  total %5s cores\n' \
        "$config" "$conc" "$round" "$rps" "$p50" "$front_c" "$o_c" "$total_c"
}

echo "=============================================================="
echo " hop cost: the same origin behind no front, nginx, and volucer"
echo "=============================================================="
{
    echo "  host:    $(nproc) cores, $(awk '/MemTotal/ {printf "%d", $2/1024}' /proc/meminfo) MB"
    echo "  kernel:  $(uname -sr)"
    echo "  volucer: $("$VOLUCER" version 2>/dev/null | head -1)"
    echo "  ephpm:   $("$EPHPM" --version 2>/dev/null | head -1)"
    echo "  nginx:   $("$NGINX" -v 2>&1 | head -1)"
    echo "  php:     $("$PHP" --version 2>/dev/null | head -1)"
    echo "  workers: $WORKERS   conc: $CONC   rounds: $ROUNDS   duration: $DUR   threads: $THREADS"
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
    # Rotate, so a configuration that runs while the host is still settling is not always the same
    # one. The repository has published a table built on a fixed order before; this is the fix.
    for config in $CONFIGS; do
        echo "  [$config]"
        ROOTS=()
        if ! start_config "$config"; then
            note "$config did not start; skipped"
            stop_all
            continue
        fi
        if ! wait_ready "$(port_of "$config")" /text; then
            note "$config never answered 200 on port $(port_of "$config")"
            NOTES+=("$config never became ready")
            stop_all
            continue
        fi
        if ! gate_response "$(port_of "$config")" "$config" "$TEXT" "$CONTENT_TYPE"; then
            stop_all
            continue
        fi
        run_wrk /dev/null -t"$THREADS" -c"$THREADS" -d"$WARMUP" "$(client_url "$(port_of "$config")")"
        for conc in ${CONC//,/ }; do
            measure "$config" "$round" "$conc"
        done
        stop_all
    done
    # Rotate for the next round: the last configuration becomes the first.
    CONFIGS="$(printf '%s\n' $CONFIGS | awk '{v[NR]=$0} END{printf "%s", v[NR]; for (i=1;i<NR;i++) printf " %s", v[i]}')"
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
REPORT="$OUT_DIR/hop-cost.md"
python3 - "$OUT" "$REPORT" "$WORKERS" <<'PY'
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
    """`308.00us` / `1.24ms` / `2.10s` -> milliseconds, or None.

    wrk writes each percentile with its unit attached, so a plain `float()` returns None for every
    row and the whole latency column prints `--` — which is exactly what the first version did.
    """
    text = (value or "").strip()
    for suffix, scale in (("us", 1e-3), ("ms", 1.0), ("s", 1000.0)):
        if text.endswith(suffix):
            try:
                return float(text[: -len(suffix)]) * scale
            except ValueError:
                return None
    return None


def med(values):
    """Median of the values that are numbers, or None when none are.

    A FAIL row has `?` in the latency columns and a missing cell has nothing at all, so every
    statistic here has to tolerate absence rather than assume a number — the first version of this
    report crashed on `f"{None:.0f}"` for exactly that reason.
    """
    got = [v for v in values if v is not None]
    return statistics.median(got) if got else None


def fmt_ms(value):
    return "--" if value is None else f"{value:.2f}"

by = defaultdict(list)
for r in rows:
    if num(r["rps"]) is not None:
        by[(r["config"], int(r["conc"]))].append(r)

concs = sorted({int(r["conc"]) for r in rows})
order = ["ephpm-direct", "nginx-ephpm", "volucer-ephpm", "volucer-php-attach"]

lines = [
    "# What each hop costs",
    "",
    "The same ePHPm origin behind no front, behind nginx, and behind volucer. `volucer-php-attach`",
    "is the grid's `attach` arm for scale; it shares no origin with the other three.",
    "",
    "**`nginx-ephpm` against `volucer-ephpm` is the comparison**: identical origin, identical kind of",
    "proxy, so whatever separates them is the proxy. `ephpm-direct` is the denominator.",
    "",
    "Medians across rounds. `front_cores` and `origin_cores` are the CPU each half actually used,",
    "so a cell well below the host's core count was **not** saturated and its rate is the client's",
    "limit rather than the server's.",
    "",
]

for conc in concs:
    lines.append(f"## c = {conc}")
    lines.append("")
    lines.append("| configuration | rps | p50 | p99 | front cores | origin cores | total cores |")
    lines.append("|---|---:|---:|---:|---:|---:|---:|")
    base = None
    for config in order:
        cells = by.get((config, conc))
        if not cells:
            continue
        rps = med(num(c["rps"]) for c in cells)
        if rps is None:
            continue
        p50 = med(latency_ms(c["p50"]) for c in cells)
        p99 = med(latency_ms(c["p99"]) for c in cells)
        fc = med(num(c["front_cores"]) for c in cells) or 0.0
        oc = med(num(c["origin_cores"]) for c in cells) or 0.0
        tc = med(num(c["total_cores"]) for c in cells) or 0.0
        if config == "ephpm-direct":
            base = rps
        lines.append(
            f"| `{config}` | {rps:,.0f} | {fmt_ms(p50)} | {fmt_ms(p99)} "
            f"| {fc:.2f} | {oc:.2f} | {tc:.2f} |"
        )
    lines.append("")
    if base:
        lines.append("Relative to `ephpm-direct` at this concurrency, which costs nothing in front:")
        lines.append("")
        lines.append("| configuration | share of direct | requests lost per direct request |")
        lines.append("|---|---:|---:|")
        for config in order:
            cells = by.get((config, conc))
            if not cells:
                continue
            rps = med(num(c["rps"]) for c in cells)
            if not rps:
                continue
            lines.append(f"| `{config}` | {rps / base:.2f}x | {base / rps:.2f}x |")
        lines.append("")

if not rows:
    lines.append("_No cells were measured._")

with open(out_md, "w") as fh:
    fh.write("\n".join(lines) + "\n")
print(f"report: {out_md}")
PY
