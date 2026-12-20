#!/bin/bash
# Is the configured page actually being served on the path the error-path A/B
# measures? If the 404 comes from the *backend*, `[server.error_pages]` does not
# apply to it (that is documented: a backend's own error response is the
# application's page), and the A/B would be measuring two identical code paths.
#
# The check is the body: the page is a known string, so its presence proves the
# substitution ran.
set -uo pipefail
HEAD="$HOME/volucer-perf-after/target/release/volucer"
BEFORE="$HOME/volucer-perf-before/target/release/volucer"
DIR="$HOME/volucer-page-check"
ROOT="$HOME/volucer-competition"
PATH_UNDER_TEST="/definitely-not-a-page"
PAGE="<!doctype html><h1>not found</h1>"

mkdir -p "$DIR"
printf '%s\n' "$PAGE" >"$DIR/404.html"

PHP_WRAPPER="$DIR/php-wrapper"
cat >"$PHP_WRAPPER" <<WRAPPER
#!/bin/sh
exec $(command -v php) -d opcache.enable_cli=1 -d opcache.validate_timestamps=0 \\
    -d xdebug.mode=off -d memory_limit=512M "\$@"
WRAPPER
chmod +x "$PHP_WRAPPER"

probe() {
    local bin name port with_page cfg
    bin="$1"; name="$2"; port="$3"; with_page="$4"
    cfg="$DIR/$name.toml"
    sed -e "s#{{PORT}}#$port#g" -e "s#{{ROOT}}#$ROOT#g" \
        -e "s#{{PHP}}#$PHP_WRAPPER#g" -e "s#{{WORKERS}}#4#g" \
        "$ROOT/conf/volucer-pipe.toml.template" >"$cfg"
    printf '\nchecksum = "required"\n' >>"$cfg"
    if [ "$with_page" = "yes" ]; then
        printf '\n[server.error_pages]\n"404" = "%s"\n' "$DIR/404.html" >>"$cfg"
    fi

    "$bin" serve -c "$cfg" >"$DIR/$name.log" 2>&1 &
    local pid=$!
    local _
    for _ in $(seq 1 60); do
        curl -s -o /dev/null --max-time 1 "http://127.0.0.1:$port$PATH_UNDER_TEST" && break
        sleep 0.2
    done
    local code body
    code="$(curl -s -o "$DIR/$name.body" -w '%{http_code}' --max-time 10 "http://127.0.0.1:$port$PATH_UNDER_TEST")"
    body="$(cat "$DIR/$name.body")"
    if [ "$body" = "$PAGE" ]; then
        echo "  $name: HTTP $code, body IS the configured page ($(wc -c <"$DIR/$name.body") bytes)"
    else
        echo "  $name: HTTP $code, body is NOT the configured page ($(wc -c <"$DIR/$name.body") bytes)"
        echo "         body: $(head -c 120 "$DIR/$name.body")"
    fi
    kill "$pid" 2>/dev/null
    wait "$pid" 2>/dev/null
    pkill -f "php.*$ROOT/worker.php" 2>/dev/null
    sleep 1
}

echo "path $PATH_UNDER_TEST"
probe "$BEFORE" "before-no-page" 19870 "no"
probe "$BEFORE" "before-with-page" 19871 "yes"
probe "$HEAD" "head-no-page" 19872 "no"
probe "$HEAD" "head-with-page" 19873 "yes"
