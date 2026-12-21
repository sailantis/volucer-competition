#!/bin/bash
# Where does the server process's CPU actually go, on the arms that are the targets?
#
# Wall clock says which server is faster; it cannot say whose CPU the difference is.
# This script profiles one server process under the same load with two instruments:
#
#   perf stat   syscalls and context switches per request (what the code does)
#   perf record flat symbol report (where the CPU is spent)
#
# It also prints the server's own CPU per request (from /proc/PID/stat, all threads)
# and the client's p50/p99, so one run gives CPU/req, rps and tail latency together.
#
# Arms:
#   P                   volucer `worker` (warm, pipe) -- the original control
#   T                   volucer `spawn_cgi` (cold, TCP)
#   R                   RoadRunner worker
#   S|swoole-upstream   volucer `upstream` -> Swoole BASE (uncached proxy target)
#   N|nginx-swoole      nginx `proxy_pass` -> Swoole BASE (the proxy baseline)
#   A|volucer-attach    volucer `attach` -> PHP supervisor (unix relay; PHP backend target)
#   F|fpm               nginx + php-fpm (PHP backend baseline, separate nginx and fpm pids)
#
# Usage:
#   bash diag-profile.sh                      # volucer worker P at c=32
#   ARM=S ENDPOINT=/echo CONC=128 bash diag-profile.sh   # volucer -> Swoole
#   ARM=N ENDPOINT=/echo CONC=128 bash diag-profile.sh   # nginx -> Swoole
#   ARM=A ENDPOINT=/echo CONC=128 bash diag-profile.sh   # volucer attach
#   ARM=F ENDPOINT=/echo CONC=128 bash diag-profile.sh   # nginx + php-fpm
#
# ENDPOINT defaults to /items; the matrix's own pages are /echo, /, /api/items-fast
# and /items-fast. SAVE_PERF=<dir> keeps perf.data, wrk output and server logs for
# later inspection (TAG names the files).
#
# `perf record -e cpu-clock` is the event that records on the reference VM; the default
# `task-clock:ppp` needs PEBS and silently produces zero samples there.

set -u

ROOT="${ROOT:-$HOME/volucer-competition}"
BIN="${BIN:-$HOME/volucer-bench/target/release/volucer}"
RR="${RR:-$HOME/bin/rr}"
if [ -z "${NGINX:-}" ]; then
    if [ -x "$HOME/bin/nginx" ]; then NGINX="$HOME/bin/nginx"; else NGINX="$(command -v nginx || true)"; fi
fi
if [ -z "${PHP_FPM:-}" ]; then
    PHP_FPM="$(command -v php-fpm8.5 || command -v php-fpm8.4 || command -v php-fpm || true)"
fi
ARM="${ARM:-P}"
ENDPOINT="${ENDPOINT:-/items}"
SAVE_PERF="${SAVE_PERF:-}"
CONC="${CONC:-32}"
THREADS="${THREADS:-12}"
DUR="${DUR:-8s}"
WORKERS="${WORKERS:-12}"
PORT="${PORT:-19790}"
ORIGIN_PORT="${ORIGIN_PORT:-19791}"
CLIENT_SSH="${CLIENT_SSH-root@192.168.9.139}"
CLIENT_TARGET_HOST="${CLIENT_TARGET_HOST-192.168.9.138}"
CLIENT_CPUS="${CLIENT_CPUS:-}"
SERVER_BIND="${SERVER_BIND:-}"
if [ -z "$SERVER_BIND" ]; then
    if [ -n "$CLIENT_SSH" ]; then SERVER_BIND="0.0.0.0"; else SERVER_BIND="127.0.0.1"; fi
fi
if [ -n "$CLIENT_SSH" ]; then
    CLIENT_HOST="$CLIENT_TARGET_HOST"
else
    CLIENT_HOST="127.0.0.1"
fi
HZ="$(getconf CLK_TCK 2>/dev/null || echo 100)"

PHP="$(command -v php)"
PHP_CGI="$(command -v php-cgi)"
DIR="$(mktemp -d /tmp/diag-prof.XXXXXX)"
ROOTS=()

tree_pids() {
    [ "$#" -gt 0 ] || return 0
    ps -eo pid=,ppid= | awk -v roots="$*" '
        { pid[NR] = $1; ppid[NR] = $2; n = NR }
        END {
            k = split(roots, r, " ")
            for (j = 1; j <= k; j++) if (r[j] != "") sel[r[j]] = 1
            changed = 1
            while (changed) {
                changed = 0
                for (i = 1; i <= n; i++) {
                    if (sel[pid[i]] || pid[i] == "") continue
                    if (sel[ppid[i]]) { sel[pid[i]] = 1; changed = 1 }
                }
            }
            for (i = 1; i <= n; i++) if (sel[pid[i]]) print pid[i]
        }'
}

cleanup() {
    local pids=("${ROOTS[@]}")
    [ -n "${PID:-}" ] && pids+=("$PID")
    local all=""
    [ "${#pids[@]}" -gt 0 ] && all="$(tree_pids "${pids[@]}")"
    if [ -n "$all" ]; then
        printf '%s\n' $all | xargs -r kill -TERM 2>/dev/null
        sleep 0.5
        printf '%s\n' $all | xargs -r kill -KILL 2>/dev/null
    fi
    pkill -f "$DIR/rr.yaml" 2>/dev/null
    pkill -f "$DIR/cfg.toml" 2>/dev/null
    pkill -f "$DIR/nginx.conf" 2>/dev/null
    pkill -f "$DIR/fpm.conf" 2>/dev/null
    pkill -f "unix:$DIR/relay" 2>/dev/null
    wait 2>/dev/null
    if [ -n "${SAVE_PERF:-}" ] && [ -s "$DIR/perf.data" ]; then
        mkdir -p "$SAVE_PERF"
        local tag="${TAG:-$ARM}"
        sudo cp "$DIR/perf.data" "$SAVE_PERF/$tag-perf.data" 2>/dev/null || true
        if [ -f "$SAVE_PERF/$tag-perf.data" ]; then
            sudo chown "$(id -u):$(id -g)" "$SAVE_PERF/$tag-perf.data" 2>/dev/null || true
        fi
        cp "$DIR/wrk.txt" "$SAVE_PERF/$tag-wrk.txt" 2>/dev/null || true
        cp "$DIR/server.log" "$SAVE_PERF/$tag-server.log" 2>/dev/null || true
        cp "$DIR/nginx.log" "$SAVE_PERF/$tag-nginx.log" 2>/dev/null || true
        cp "$DIR/swoole.log" "$SAVE_PERF/$tag-swoole.log" 2>/dev/null || true
        cp "$DIR/supervisor.log" "$SAVE_PERF/$tag-supervisor.log" 2>/dev/null || true
    fi
    rm -rf "$DIR"
}
trap cleanup EXIT

start_bg() { # logfile cmd...
    local log="$1"; shift
    "$@" >>"$log" 2>&1 &
    ROOTS+=("$!")
}

cat > "$DIR/php-worker-bench" <<WRAPPER
#!/bin/sh
exec $PHP -d opcache.enable_cli=1 -d opcache.validate_timestamps=0 \\
    -d xdebug.mode=off -d memory_limit=512M "\$@"
WRAPPER
cat > "$DIR/php-cgi-bench" <<WRAPPER
#!/bin/sh
exec $PHP_CGI -d opcache.enable_cli=1 -d opcache.validate_timestamps=0 \\
    -d xdebug.mode=off -d memory_limit=512M "\$@"
WRAPPER
cat > "$DIR/php-swoole-bench" <<WRAPPER
#!/bin/sh
exec $PHP -d opcache.enable_cli=1 -d opcache.validate_timestamps=0 \\
    -d xdebug.mode=off -d memory_limit=512M "\$@"
WRAPPER
chmod +x "$DIR/php-worker-bench" "$DIR/php-cgi-bench" "$DIR/php-swoole-bench"

# Swoole BASE origin: one process that forks $WORKERS workers. `swoole-worker.php`
# is the benchmark origin every Swoole arm in the matrix starts, started here the
# same way (`WORKERS`, `MODE=base`) so the profile measures the same origin.
start_swoole_origin() { # port workers
    local port="$1" workers="$2"
    (
        cd "$ROOT" && exec env AZERA_SWOOLE_HOST=127.0.0.1 \
            AZERA_SWOOLE_PORT="$port" \
            AZERA_SWOOLE_WORKERS="$workers" \
            AZERA_SWOOLE_MODE=base \
            "$DIR/php-swoole-bench" "$ROOT/swoole-worker.php"
    ) >>"$DIR/swoole.log" 2>&1 &
    ROOTS+=("$!")
}

write_nginx_swoole_conf() { # file port origin_port
    cat > "$1" <<EOF
daemon off;
worker_processes $WORKERS;
worker_rlimit_nofile 65535;
error_log $DIR/nginx-error.log warn;
pid $DIR/nginx.pid;
events { worker_connections 16384; use epoll; multi_accept on; }
http {
    access_log off;
    client_body_temp_path $DIR/tmp/client;
    proxy_temp_path       $DIR/tmp/proxy;
    fastcgi_temp_path     $DIR/tmp/fastcgi;
    uwsgi_temp_path       $DIR/tmp/uwsgi;
    scgi_temp_path        $DIR/tmp/scgi;
    proxy_http_version 1.1;
    proxy_set_header Host \$host;
    proxy_set_header Connection "";
    proxy_read_timeout 30s;
    upstream swoole_origin {
        server 127.0.0.1:$3;
        keepalive 64;
    }
    server {
        listen $SERVER_BIND:$2;
        server_name bench.local;
        root $ROOT/public;
        location / {
            proxy_pass http://swoole_origin;
            proxy_set_header Host \$host;
            proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        }
    }
}
EOF
}

write_nginx_fpm_conf() { # file port fpm_socket
    cat > "$1" <<EOF
daemon off;
worker_processes $WORKERS;
worker_rlimit_nofile 65535;
error_log $DIR/nginx-error.log warn;
pid $DIR/nginx.pid;
events { worker_connections 16384; use epoll; multi_accept on; }
http {
    access_log off;
    client_body_temp_path $DIR/tmp/client;
    proxy_temp_path       $DIR/tmp/proxy;
    fastcgi_temp_path     $DIR/tmp/fastcgi;
    uwsgi_temp_path       $DIR/tmp/uwsgi;
    scgi_temp_path        $DIR/tmp/scgi;
    fastcgi_read_timeout 30s;
    fastcgi_send_timeout 30s;
    server {
        listen $SERVER_BIND:$2;
        server_name bench.local;
        root $ROOT/public;
        location / {
            include /etc/nginx/fastcgi_params;
            fastcgi_pass unix:$3;
            fastcgi_param SCRIPT_FILENAME $ROOT/public/index.php;
            fastcgi_param REQUEST_URI \$request_uri;
            fastcgi_param DOCUMENT_ROOT $ROOT/public;
        }
    }
}
EOF
}

write_fpm_conf() { # file socket
    cat > "$1" <<EOF
[global]
daemonize = no
error_log = $DIR/fpm-error.log
[bench]
listen = $2
pm = static
pm.max_children = $WORKERS
pm.max_requests = 0
catch_workers_output = yes
php_admin_value[memory_limit] = 512M
php_admin_value[date.timezone] = UTC
EOF
}

mkdir -p "$DIR/tmp/client" "$DIR/tmp/proxy" "$DIR/tmp/fastcgi" "$DIR/tmp/uwsgi" "$DIR/tmp/scgi"

case "$ARM" in
    P|T)
        if [ "$ARM" = "P" ]; then
            cat > "$DIR/cfg.toml" <<EOF
[server]
default_backend = "app"
http = "$SERVER_BIND:$PORT"
document_root = "$ROOT/public"
[server.static_files]
enabled = false
[backends.app]
kind = "worker"
command = "$DIR/php-worker-bench $ROOT/worker.php"
workers = $WORKERS
working_dir = "$ROOT"
max_requests = 0
EOF
        else
            cat > "$DIR/cfg.toml" <<EOF
[server]
default_backend = "cgi"
http = "$SERVER_BIND:$PORT"
document_root = "$ROOT/public"
[server.static_files]
enabled = false
[backends.cgi]
kind = "spawn_cgi"
binary = "$DIR/php-cgi-bench"
workers = $WORKERS
bind_host = "127.0.0.1"
base_port = $((ORIGIN_PORT))
max_requests = 0
EOF
        fi
        "$BIN" serve -c "$DIR/cfg.toml" > "$DIR/server.log" 2>&1 &
        PID=$!
        ;;
    R)
        cat > "$DIR/rr.yaml" <<EOF
version: "3"
server:
  command: "$DIR/php-worker-bench $ROOT/roadrunner-worker.php"
  relay: pipes
http:
  address: "$SERVER_BIND:$PORT"
  pool:
    num_workers: $WORKERS
    max_jobs: 0
logs:
  mode: production
  level: warn
EOF
        ( cd "$ROOT" && "$RR" serve -c "$DIR/rr.yaml" > "$DIR/server.log" 2>&1 ) &
        PID=$!
        ;;
    S|swoole-upstream)
        start_swoole_origin "$ORIGIN_PORT" "$WORKERS"
        cat > "$DIR/cfg.toml" <<EOF
[server]
default_backend = "app"
http = "$SERVER_BIND:$PORT"
document_root = "$ROOT/public"
[server.static_files]
enabled = false
[backends.app]
kind = "upstream"
origin = "http://127.0.0.1:$ORIGIN_PORT"
request_timeout = "10s"
EOF
        "$BIN" serve -c "$DIR/cfg.toml" > "$DIR/server.log" 2>&1 &
        PID=$!
        ;;
    N|nginx-swoole)
        start_swoole_origin "$ORIGIN_PORT" "$WORKERS"
        write_nginx_swoole_conf "$DIR/nginx.conf" "$PORT" "$ORIGIN_PORT"
        "$NGINX" -p "$DIR" -c "$DIR/nginx.conf" > "$DIR/nginx.log" 2>&1 &
        PID=$!
        ;;
    A|volucer-attach)
        rm -f "$DIR/relay"
        ( cd "$ROOT" && exec "$DIR/php-worker-bench" "$ROOT/worker.php" --prefork "unix:$DIR/relay" ) \
            > "$DIR/supervisor.log" 2>&1 &
        SUP=$!
        ROOTS+=("$SUP")
        for _ in $(seq 1 240); do [ -S "$DIR/relay" ] && break; sleep 0.25; done
        cat > "$DIR/cfg.toml" <<EOF
[server]
default_backend = "app"
http = "$SERVER_BIND:$PORT"
document_root = "$ROOT/public"
[server.static_files]
enabled = false
[backends.app]
kind = "attach"
relay = "unix:$DIR/relay"
workers = $WORKERS
EOF
        "$BIN" serve -c "$DIR/cfg.toml" > "$DIR/server.log" 2>&1 &
        PID=$!
        ;;
    F|fpm)
        rm -f "$DIR/fpm.sock"
        write_fpm_conf "$DIR/fpm.conf" "$DIR/fpm.sock"
        "$PHP_FPM" -y "$DIR/fpm.conf" -F -d opcache.enable=1 -d opcache.validate_timestamps=0 \
            > "$DIR/fpm.log" 2>&1 &
        FPM_PID=$!
        ROOTS+=("$FPM_PID")
        write_nginx_fpm_conf "$DIR/nginx.conf" "$PORT" "$DIR/fpm.sock"
        "$NGINX" -p "$DIR" -c "$DIR/nginx.conf" > "$DIR/nginx.log" 2>&1 &
        PID=$!
        ;;
    *)
        echo "unknown ARM=$ARM (known: P, T, R, S|swoole-upstream, N|nginx-swoole, A|volucer-attach, F|fpm)" >&2
        exit 1
        ;;
esac

for _ in $(seq 1 200); do
    curl -sf -o /dev/null "http://127.0.0.1:$PORT$ENDPOINT" 2>/dev/null && break
    sleep 0.25
done

# CPU ticks of a process tree over all its threads, from /proc/PID/stat (utime + stime).
# The whole tree matters for the nginx/fpm arms: nginx's workers are children of the
# master, php-fpm's `pm = static` children are children of the fpm master.
tree_ticks() {
    local pids="$1" p rest u s total=0
    for p in $pids; do
        rest="$(sed 's/^[^)]*) //' "/proc/$p/stat" 2>/dev/null)" || continue
        [ -n "$rest" ] || continue
        u="$(echo "$rest" | awk '{print $12}')"
        s="$(echo "$rest" | awk '{print $13}')"
        total=$(( total + ${u:-0} + ${s:-0} ))
    done
    echo "$total"
}

# Ticks by executable name in a process tree, so "front" and "backend" can be
# split without guessing which pid is which. $2 is optional (e.g. nginx, php-fpm8.5).
ticks_by_comm() {
    local pids="$1" want="${2:-}" p comm rest u s
    for p in $pids; do
        comm="$(cat "/proc/$p/comm" 2>/dev/null)"
        [ -n "$comm" ] || continue
        [ -z "$want" ] || [ "$comm" = "$want" ] || continue
        rest="$(sed 's/^[^)]*) //' "/proc/$p/stat" 2>/dev/null)" || continue
        [ -n "$rest" ] || continue
        u="$(echo "$rest" | awk '{print $12}')"
        s="$(echo "$rest" | awk '{print $13}')"
        echo $(( ${u:-0} + ${s:-0} ))
    done | awk '{n+=$1} END{print n+0}'
}

run_wrk() {
    local url="$1"; shift
    if [ -n "$CLIENT_SSH" ]; then
        local pre=""
        [ -n "$CLIENT_CPUS" ] && pre="taskset -c $CLIENT_CPUS "
        ssh -o BatchMode=yes -o ConnectTimeout=10 "$CLIENT_SSH" \
            "${pre}wrk -t$THREADS -c$CONC $* \"$url\""
    else
        wrk -t"$THREADS" -c"$CONC" "$@" "$url"
    fi
}

duration_seconds() {
    LC_ALL=C awk -v d="${1:-}" 'BEGIN{
        ms = 0; mult = 1
        if (d ~ /ms$/)     { sub(/ms$/, "", d); mult = 0.001 }
        else if (d ~ /s$/) { sub(/s$/,  "", d) }
        else if (d ~ /m$/) { sub(/m$/,  "", d); mult = 60 }
        n = d + 0
        if (n <= 0 && d !~ /^[0-9.]+$/) { print "0"; exit }
        printf "%.3f", n * mult
    }'
}

URL="http://$CLIENT_HOST:$PORT$ENDPOINT"

echo "=============================================================="
echo " ARM $ARM, endpoint $ENDPOINT, conc $CONC, threads $THREADS, $DUR    server pid $PID"
echo " client: $CLIENT_SSH (${CLIENT_HOST})"
echo "=============================================================="

# An unmeasured warm-up first, so the profile is steady state and not boot.
run_wrk "$URL" -d3s >/dev/null 2>&1

# The process tree whose CPU we charge: the front end (volucer, or nginx and its
# workers) and, when the arm has an origin of its own, the origin (Swoole, the PHP
# supervisor and its children, php-fpm and its children). For the nginx arms the
# measured pid is the master, which does no per-request work: the workers are its
# children, so the whole tree is what counts. Captured after the warm-up because
# attach children and php-fpm workers exist only once a request has arrived.
case "$ARM" in
    N|nginx-swoole|F|fpm) FRONT_PIDS="$(tree_pids "$PID")" ;;
    *) FRONT_PIDS="$PID" ;;
esac
case "$ARM" in
    S|swoole-upstream|N|nginx-swoole|A|volucer-attach) BACK_PIDS="$(tree_pids "${ROOTS[@]}")" ;;
    F|fpm) BACK_PIDS="$(tree_pids "$FPM_PID")" ;;
    *) BACK_PIDS="" ;;
esac
PROFILE_PIDS="$(printf '%s\n' $FRONT_PIDS | awk 'NF' | paste -sd, -)"
echo " profile pids: $PROFILE_PIDS"
if [ -n "$BACK_PIDS" ]; then
    echo " origin pids: $(printf '%s\n' $BACK_PIDS | awk 'NF' | paste -sd, -)"
fi
echo "=============================================================="

# The measured wrk run: rps, p50/p99 and the server's own CPU per request.
TICKS_BEFORE_F="$(tree_ticks "$FRONT_PIDS")"
TICKS_BEFORE_B="$(tree_ticks "$BACK_PIDS")"
run_wrk "$URL" -d"$DUR" --latency > "$DIR/wrk.txt" 2>&1
TICKS_AFTER_F="$(tree_ticks "$FRONT_PIDS")"
TICKS_AFTER_B="$(tree_ticks "$BACK_PIDS")"
RPS=$(awk '/^Requests\/sec:/{print $2; exit}' "$DIR/wrk.txt")
P50=$(awk '/^[[:space:]]+50%/{print $2; exit}' "$DIR/wrk.txt")
P99=$(awk '/^[[:space:]]+99%/{print $2; exit}' "$DIR/wrk.txt")
ELAPSED="$(duration_seconds "$DUR")"
TICKS_DELTA_F=$(( TICKS_AFTER_F - TICKS_BEFORE_F ))
TICKS_DELTA_B=$(( TICKS_AFTER_B - TICKS_BEFORE_B ))
echo
echo "--- run summary (wrk on client) ---"
echo "  throughput: ${RPS} rps   p50: ${P50}   p99: ${P99}"
if [ -n "$RPS" ] && [ "$RPS" != "0" ] && [ "$ELAPSED" != "0" ]; then
    awk -v tf="$TICKS_DELTA_F" -v tb="$TICKS_DELTA_B" -v hz="$HZ" -v r="$RPS" -v d="$ELAPSED" \
        'BEGIN{
            ff=tf/hz/d; fb=tb/hz/d
            total=ff+fb
            printf "  front CPU:  %.2f cores, %.1f us/request\n", ff, ff*1000000/r
            if (tb > 0) {
                printf "  origin CPU: %.2f cores, %.1f us/request\n", fb, fb*1000000/r
                printf "  total CPU:  %.2f cores, %.1f us/request\n", total, total*1000000/r
            }
        }'
fi

# `perf stat`: syscalls and context switches per request, which is where a per-request
# allocation or an extra read/write shows up as a count rather than as a symbol.
run_wrk "$URL" -d"$DUR" > "$DIR/wrk-stat.txt" 2>&1 &
WRK=$!
sleep 0.4
echo
echo "--- perf stat (front pids, syscalls, context switches) ---"
sudo perf stat -p "$PROFILE_PIDS" -e syscalls:sys_enter_read,syscalls:sys_enter_write,syscalls:sys_enter_recvfrom,syscalls:sys_enter_sendto,syscalls:sys_enter_sendmsg,syscalls:sys_enter_epoll_wait,syscalls:sys_enter_futex,syscalls:sys_enter_mmap,context-switches,cpu-migrations -- sleep 6 2>&1 \
    | grep -vE '^\s*$|^#|Performance counter'
wait "$WRK" 2>/dev/null
RPS_STAT=$(awk '/^Requests\/sec:/{print $2; exit}' "$DIR/wrk-stat.txt")
echo "  throughput during the run: ${RPS_STAT} rps"
[ -n "$RPS_STAT" ] && echo "  (divide the counts above by 6s x ${RPS_STAT} rps to get them per request)"

# Then the flat profile, on the event that works on the VM (cpu-clock; task-clock:ppp
# needs PEBS).
run_wrk "$URL" -d"$DUR" >/dev/null 2>&1 &
WRK=$!
sleep 0.4
cd "$DIR" || exit 1
sudo perf record -e cpu-clock -F 1999 -p "$PROFILE_PIDS" -o "$DIR/perf.data" -- sleep 6 >/dev/null 2>&1
wait "$WRK" 2>/dev/null

echo
echo "--- perf report, flat (self time, >= 0.8%) ---"
sudo perf report --stdio --no-children --percent-limit 0.8 -i "$DIR/perf.data" 2>/dev/null \
    | grep -vE '^#|^\s*$'

echo
echo "--- how many symbols resolved? ---"
sudo perf report --stdio --no-children -i "$DIR/perf.data" 2>/dev/null \
    | grep -cE '^\s+[0-9]+\.[0-9]+%' || true
