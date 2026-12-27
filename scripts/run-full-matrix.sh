#!/bin/bash
# The published matrix: 12/32/64/96 workers, four endpoints, five rounds.
#
# Arms: attach (+ cache), prefork (+ cache), Swoole behind Volucer (+ cache),
# RoadRunner, FrankenPHP, nginx + php-fpm (plain and fastcgi_cache), nginx
# in front of Swoole BASE (plain and proxy_cache), the volucer embedded arms
# (worker and per-request modes, uncached and cached), and ePHPm (per_request
# and worker). The matrix runs with `wrk` on the
# separate client VM (CLIENT_SSH, client -> network -> server), so the numbers
# are lower than earlier same-host runs but include the network and leave the
# server's cores to the server.
#
# The per-arm worker lists are the reduced grid confirmed at c=64..384: warm
# arms want 32-64, cache arms / Swoole / FrankenPHP want 12-32, prefork's one
# master forks 12/32/64 children, and fpm wants 32-64. Running every arm at
# every count just spends time on configurations that were already flat.
# `volucer-attach-cache` peaks at 12 and loses 7-9% at 32; `swoole-upstream`
# peaks at 12; `frankenphp` peaks at 4-8 threads (72k /echo at w=4, 47k at w=12,
# and w=12 stalls to 0 requests); `rr` peaks at 32 (and 96 costs 2.4 GiB PSS);
# `fpm-cache` peaks at 32. The cache arms, including `fpm-cache`, take the same
# bypass mix (15 % of requests hit php-fpm; 85 % are cache hits).
#
# The embedded/ePHPm arms were swept on their own (echo + items-fast, c=128/256):
# `volucer-embedded` peaks at 12 lanes, `volucer-embedded-cache` at 8,
# `volucer-embedded-prefork` and its cache twin at 10 processes,
# `volucer-embedded-per-request` at 12-16 lanes, `volucer-embedded-per-request-cache`
# at 12-16 lanes, its prefork twin at 12-16 processes, its prefork cache twin at
# 12-16 processes, `ephpm-per-request` at 16-24 threads (still rising at 24 on
# /items-fast) and `ephpm-worker` at 16-24 (flat beyond). The per-request cache
# arms take the same bypass mix (15 % of requests reach the per-request origin;
# 85 % are cache hits).
#
# INI_SCAN_DIR is deliberately NOT set: the host's PHP 8.5 SAPI conf.d already
# loads JIT (99-jit.ini) and has no xdebug/psr, and overriding the scan dir with
# a partial directory drops pdo_sqlite/mbstring from every PHP arm.
#
# prefork is pinned to one listening socket (w=1, default in matrix.sh) with one
# master and the swept number of children: w=96 means one master + 96 children,
# the same total process shape as attach at w=96.
#
# Four endpoints, and `/api/items-fast` is the API route: it is the *unhydrated*
# path, which is the one every other arm in the comparison measures (hydration is a
# framework property, not a server property, so drawing a hydrating route beside an
# unhydrated one would put a second variable between two server measurements).
# `/items-fast` is its template twin, so the pair differs only in JSON versus
# template. The hydrating routes `/api/items` and `/items` are the framework's own
# cost and belong to the documentation page, not here.
cd "$HOME/volucer-competition" || exit 1

rm -rf "$HOME/matrix-warm-modes"

# REQUIRE_TAG=1 is what makes this the published grid rather than an
# unpublished sweep: the Volucer checkout that built $BIN must be at an exact
# release tag, clean, and the tag has to match the version the binary reports.
# A commit ahead of the last tag (or a stray branch, as with the inline prefork
# reactor that was measured as rc.3) is refused before a single cell runs.
# `matrix.sh` documents the ALLOW_* overrides for development sweeps; a
# published run must not carry one.
BIN="${BIN:-$HOME/volucer/target/release/volucer}" \
REQUIRE_TAG=1 \
ARMS=volucer-attach,volucer-attach-cache,volucer-prefork,volucer-prefork-cache,swoole-upstream,swoole-upstream-cache,rr,frankenphp,fpm,fpm-cache,nginx-swoole,nginx-swoole-cache,volucer-embedded,volucer-embedded-cache,volucer-embedded-prefork,volucer-embedded-prefork-cache,volucer-embedded-per-request,volucer-embedded-per-request-cache,volucer-embedded-prefork-per-request,volucer-embedded-prefork-per-request-cache,ephpm-per-request,ephpm-worker \
ENDPOINTS="/echo,/,/api/items-fast,/items-fast" \
WORKERS_LIST=12,32,64,96 \
ARM_WORKERS="volucer-attach=32,64;volucer-attach-cache=12;volucer-prefork=1;volucer-prefork-cache=1;swoole-upstream=12;swoole-upstream-cache=12,32;rr=12,32;frankenphp=4,8;fpm=32,64;fpm-cache=32,64;nginx-swoole=12;nginx-swoole-cache=12,32;volucer-embedded=12;volucer-embedded-cache=8;volucer-embedded-prefork=10;volucer-embedded-prefork-cache=10;volucer-embedded-per-request=12,16;volucer-embedded-per-request-cache=12,16;volucer-embedded-prefork-per-request=12,16;volucer-embedded-prefork-per-request-cache=12,16;ephpm-per-request=16,24;ephpm-worker=16,24" \
CHILDREN_LIST="12,32,64" \
CONC=64,128,256,384 \
OPCACHE_MODES=on \
ORDER=interleaved \
ROUNDS=5 \
DUR=10s WARMUP=2s THREADS=12 \
RUNDIR="$HOME/matrix-warm-modes" \
bash scripts/matrix.sh > "$HOME/matrix-warm-modes.log" 2>&1

echo "EXIT=$?"
echo "rows: $(grep -c '' "$HOME/matrix-warm-modes/matrix.tsv" 2>/dev/null)"
