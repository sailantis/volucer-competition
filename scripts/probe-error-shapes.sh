#!/bin/bash
# Which statuses does VOLUCER generate itself, and on which of them does a
# configured page substitute?
#
# The distinction matters and the first attempt at this got it wrong: a 404 the
# PHP application returns is passed through untouched — `error_pages` applies only
# to errors *this server* produces (a refusal, a dispatch failure, a static-layer
# miss). So a path that reaches the app cannot be used to measure the feature: both
# arms would be measuring the app's own bytes.
#
# This probes the candidates and reports status + body length for each arm, so the
# error-path A/B can be pointed at a shape that actually takes the new code.
set -uo pipefail
HEAD="$HOME/volucer-perf-after/target/release/volucer"
BEFORE="$HOME/volucer-perf-before/target/release/volucer"
DIR="$HOME/volucer-shape-probe"
ROOT="$HOME/volucer-competition"
PAGE_TEXT="PROBE-CONFIGURED-PAGE"

mkdir -p "$DIR"
printf '%s\n' "$PAGE_TEXT" >"$DIR/page.html"

PHP_WRAPPER="$DIR/php-wrapper"
cat >"$PHP_WRAPPER" <<WRAPPER
#!/bin/sh
exec $(command -v php) -d opcache.enable_cli=1 -d opcache.validate_timestamps=0 \\
    -d xdebug.mode=off -d memory_limit=512M "\$@"
WRAPPER
chmod +x "$PHP_WRAPPER"

# $1 bin  $2 name  $3 port  $4 shape  $5 configure-page(yes/no)
probe() {
    local bin name port shape with_page cfg pid code len has
    bin="$1"; name="$2"; port="$3"; shape="$4"; with_page="$5"
    cfg="$DIR/$name.toml"

    {
        # TOML tables are positional: every bare key after `[server]` belongs to it,
        # so `default_backend` has to be written *before* any sub-table opens.
        printf '[server]\nhttp = "127.0.0.1:%s"\ndocument_root = "%s/public"\n' "$port" "$ROOT"
        case "$shape" in
            # A backend name nothing answers: dispatch fails and the SERVER answers 502.
            no-backend) printf 'default_backend = "ghost"\n' ;;
            denied) printf 'default_backend = "app"\n' ;;
        esac
        printf '[server.static_files]\nenabled = false\n'
        case "$shape" in
            no-backend)
                printf '[backends.app]\nkind = "worker"\ncommand = "%s %s/worker.php"\nworkers = 2\nworking_dir = "%s"\nchecksum = "required"\n' \
                    "$PHP_WRAPPER" "$ROOT" "$ROOT"
                ;;
            # A refused client: `[server.access]` answers 403 before any backend.
            denied)
                printf '[backends.app]\nkind = "worker"\ncommand = "%s %s/worker.php"\nworkers = 2\nworking_dir = "%s"\nchecksum = "required"\n' \
                    "$PHP_WRAPPER" "$ROOT" "$ROOT"
                printf '[server.access]\ndefault = "deny"\nrules = []\n'
                ;;
        esac
        if [ "$with_page" = "yes" ]; then
            printf '[server.error_pages]\n'
            case "$shape" in
                no-backend) printf '"502" = "%s"\n' "$DIR/page.html" ;;
                denied) printf '"403" = "%s"\n' "$DIR/page.html" ;;
            esac
        fi
    } >"$cfg"

    "$bin" serve -c "$cfg" >"$DIR/$name.log" 2>&1 &
    pid=$!
    for _ in $(seq 1 60); do
        curl -s -o /dev/null --max-time 1 "http://127.0.0.1:$port/" 2>/dev/null && break
        sleep 0.2
    done
    code="$(curl -s -o "$DIR/$name.body" -w '%{http_code}' --max-time 10 "http://127.0.0.1:$port/x" 2>/dev/null)"
    len="$(wc -c <"$DIR/$name.body" 2>/dev/null || echo 0)"
    if grep -q "$PAGE_TEXT" "$DIR/$name.body" 2>/dev/null; then has="PAGE"; else has="not-page"; fi
    printf '  %-22s %-11s HTTP %-4s %5s bytes  %s\n' "$name" "$shape" "$code" "$len" "$has"
    kill "$pid" 2>/dev/null
    wait "$pid" 2>/dev/null
    pkill -f "php.*$ROOT/worker.php" 2>/dev/null
    sleep 0.5
}

echo "which server-generated statuses take a configured page?"
echo
for bin_name in before head; do
    case "$bin_name" in
        before) bin="$BEFORE" ;;
        head) bin="$HEAD" ;;
    esac
    echo "$bin_name ($(md5sum "$bin" | cut -d' ' -f1 | head -c 8))"
    probe "$bin" "$bin_name-nobackend-nopage" 19880 no-backend no
    probe "$bin" "$bin_name-nobackend-page" 19881 no-backend yes
    probe "$bin" "$bin_name-denied-nopage" 19882 denied no
    probe "$bin" "$bin_name-denied-page" 19883 denied yes
    echo
done
