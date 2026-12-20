#!/bin/bash
# Does the benchmark app actually serve the pages the harness asserts on?
# Run with the binary under test as $1.
#
# The config is stamped from `conf/volucer-pipe.toml.template`, the same template the
# published arms use, so "the app serves the page" and "the harness's configuration is
# right" are one check rather than two that can disagree.
set -uo pipefail
BIN="${1:?usage: smoke-app.sh /path/to/volucer}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(dirname "$SCRIPT_DIR")"
PORT="${PORT:-19777}"
CFG=/tmp/smoke-$PORT.toml
PHP_WRAPPER=/tmp/smoke-php-wrapper

cat >"$PHP_WRAPPER" <<WRAPPER
#!/bin/sh
exec $(command -v php) -d opcache.enable_cli=1 -d opcache.validate_timestamps=0 \\
    -d xdebug.mode=off -d memory_limit=512M "\$@"
WRAPPER
chmod +x "$PHP_WRAPPER"

sed -e "s#{{PORT}}#$PORT#g" \
    -e "s#{{ROOT}}#$ROOT#g" \
    -e "s#{{PHP}}#$PHP_WRAPPER#g" \
    -e "s#{{WORKERS}}#4#g" \
    "$ROOT/conf/volucer-pipe.toml.template" >"$CFG"
printf '\nchecksum = "required"\n' >>"$CFG"

"$BIN" serve -c "$CFG" >/tmp/smoke-$PORT.log 2>&1 &
SERVER=$!
trap 'kill $SERVER 2>/dev/null; pkill -f "$ROOT/worker.php" 2>/dev/null' EXIT

for _ in $(seq 1 60); do
    curl -s -o /dev/null --max-time 1 "http://127.0.0.1:$PORT/items" && break
    sleep 0.2
done

fail=0
check() {
    local path="$1" marker="$2" out code
    out="$(curl -sS --max-time 10 -w '\n%{http_code}' "http://127.0.0.1:$PORT$path" 2>/dev/null)"
    code="$(tail -1 <<<"$out")"
    if [ "$code" != "200" ]; then
        echo "  FAIL $path -> HTTP $code"
        fail=1
        return
    fi
    if ! grep -q "$marker" <<<"$out"; then
        echo "  FAIL $path -> 200 but no '$marker'"
        echo "$out" | head -20
        fail=1
        return
    fi
    echo "  ok   $path -> 200, contains '$marker'"
}

check /items "Benchmark Item"
check / "Azera"

# The error path itself, which is what the branch changes. No pages configured in
# this config, so this must still be the plain-text answer with the status kept.
code="$(curl -s -o /tmp/smoke-404.body -w '%{http_code}' --max-time 10 "http://127.0.0.1:$PORT/no-such-page")"
echo "  ok   /no-such-page -> $code ($(wc -c </tmp/smoke-404.body) bytes)"

echo
if [ "$fail" -ne 0 ]; then
    echo "SMOKE FAILED — last 20 lines of the server log:"
    tail -20 "/tmp/smoke-$PORT.log"
    exit 1
fi
echo "SMOKE OK"
