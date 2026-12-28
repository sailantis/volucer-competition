#!/bin/bash
# The worker-count x opcache x concurrency matrix, for the servers this
# repository compares, on one server host, with memory measured alongside.
#
# By default `wrk` runs on a separate client host (`CLIENT_SSH`, the rig's
# client -> network -> server setup), so the numbers are lower than an earlier
# same-host run but include the real network and let the server keep its cores.
#
# `bench.sh` answers "how fast is each deployment" at one configuration, and
# `ab-perf.sh` answers "did this change move the needle" by interleaving variants
# inside a round. Neither sweeps the two knobs an operator actually turns:
#
#     workers      how many PHP processes/threads serve the site
#     opcache      whether compiled scripts survive between requests
#
# and neither reports memory, which is the cost side of the first knob. This
# script exists for that grid:
#
#     for arm in <default arms>:
#       for workers in 12,32,64,96:
#         for opcache in on,off:
#           start the server at that configuration
#           for round in 1..ROUNDS:
#             for conc in 64,128,256,384:
#               wrk -> rps, p50, p99, errors
#             sample PSS + RSS of the whole process tree
#
# The arms are these servers, with the same application:
#
#     volucer-worker   volucer `worker` backend       warm, pipe
#     volucer-unix     volucer `worker` backend       warm, unix socket
#     volucer-tcp      volucer `worker` backend       warm, loopback TCP port
#     volucer-attach   volucer `attach` backend       warm, unix relay, one boot forked
#     volucer-fastcgi  volucer `spawn_cgi` backend    cold, unix socket, 1 process/slot
#     volucer-prefork  volucer `spawn_cgi` backend    cold, unix socket, n children/slot
#     volucer-attach-cache   volucer attach + HTTP cache, disk driver (mixed hit/origin)
#     volucer-attach-cache-memory  same cache, memory driver instead of disk
#     volucer-prefork-cache  volucer spawn_cgi children + HTTP cache, disk driver (mixed hit/origin)
#     volucer-prefork-cache-memory same cache, memory driver instead of disk
#     swoole-upstream  volucer `upstream` -> Swoole BASE  warm origin, one HTTP hop
#     swoole-upstream-cache volucer upstream -> Swoole BASE + HTTP cache, disk driver (mixed hit/origin)
#     swoole-upstream-cache-memory same cache, memory driver instead of disk
#     rr               RoadRunner `worker`            warm, pipe
#     frankenphp       FrankenPHP worker mode         warm, embedded (PHP 8.5)
#     fpm              nginx + php-fpm                cold, unix socket
#     fpm-cache        nginx fastcgi_cache + php-fpm  cold origin, cache hit/origin mix
#     nginx-swoole     nginx -> Swoole BASE (warm origin, HTTP proxy)
#     nginx-swoole-cache nginx proxy_cache -> Swoole BASE (cache hit/origin mix)
#     volucer-embedded volucer `embedded_language` (no hop, interpreter in-process)
#     volucer-embedded-cache same backend + HTTP cache, disk driver (mixed hit/origin)
#     volucer-embedded-prefork volucer `embedded_prefork` (no hop, NTS interpreter per forked worker)
#     volucer-embedded-prefork-cache same backend + HTTP cache, scope = worker, disk driver (per worker)
#     volucer-embedded-per-request volucer `embedded_language`, mode = per_request (full lifecycle per request)
#     volucer-embedded-per-request-cache same backend + HTTP cache, disk driver (mixed hit/origin)
#     volucer-embedded-prefork-per-request volucer `embedded_prefork`, mode = per_request
#     volucer-embedded-prefork-per-request-cache same backend + HTTP cache, scope = worker, disk driver (per worker)
#     ephpm-per-request ePHPm `per_request` (one ZTS process, `concurrency` threads)
#     ephpm-worker     ePHPm `worker` (same process and threads, one boot per worker)
#
# `volucer-embedded` needs a PHP interpreter module (EMBEDDED_MODULE, default
# `$HOME/volucer-php-plugin/target/release/libvolucer_php.so`) built against a
# ZTS embed SDK (the engine runs as one interpreter thread per lane inside the
# server process). It is opt-in and not in the default ARMS: a run that does not
# have one must fail as a missing arm, not silently lose a row.
#
# The embedded arms' prerequisites are checked before anything starts: the
# module file must exist, and `volucer version` must list the backend the arm
# names (`embedded_language` / `embedded_prefork`). The benchmark rig carries an
# older build in `~/volucer-bench` (0.8.0, no embedded backends) beside the
# current checkout in `~/volucer`; a run that picked the old one up recorded a
# cell of FAIL rows per arm instead of refusing. BIN prefers `~/volucer` and
# falls back to `~/volucer-bench`, and a binary without the backend an arm names
# is refused here.
#
# `volucer-embedded-prefork` needs a *non-thread-safe* module
# (EMBEDDED_PREFORK_MODULE, default
# `$HOME/volucer-php-plugin/nts/libvolucer_php.so`) built against an NTS embed
# SDK: a PHP-free supervisor binds the listener, a manager starts the engine
# once and forks `processes` workers, and each worker serves HTTP itself. The
# module path is separate from `EMBEDDED_MODULE` because the two engines are
# different ABIs built from the same source tree. Its cache arms run
# `scope = "worker"` (the default: one cache per worker process) with the disk
# driver on a per-cell directory, the same file-backed footing as every other
# cache arm.
#
# Its `ini` block is the only php.ini the engine sees, so the JIT mode there
# must match what the NTS arms get from the host's conf.d; assert_mode_live
# reads both back and refuses a run where they differ. The two `-per-request`
# arms are the same backends in `mode = "per_request"`: each HTTP request runs a
# full PHP request lifecycle and executes the script its URL names (through the
# front controller), so the framework boot is paid per request and that mode is
# measured next to the resident `mode = "worker"` one.
#
# `ephpm-per-request` and `ephpm-worker` put ePHPm itself in front of the same
# application: one process with a PHP thread pool whose size is `concurrency`
# (the `workers` column). `ephpm-worker` boots the application once per worker
# (`public/ephpm-worker.php`, the entrypoint); `ephpm-per-request` runs
# `public/index.php` per request. ePHPm has no HTTP cache, so these two have no
# cached twin. They need the ephpm binary (EPHPM, default
# `$HOME/ephpm-dist/ephpm` when present) and are opt-in, not in default ARMS.
#
# The per-request arms that *do* have a cache carry `[server.cache]` in front of
# the same `mode = "per_request"` backend: `volucer-embedded-per-request-cache`
# (disk driver) and `volucer-embedded-prefork-per-request-cache` (worker scope,
# disk driver), and `volucer-prefork-cache` and `fpm-cache` already cover
# the spawned and FPM cold pools. The mix is the same bypass header as every
# other cache arm, so a hit never reaches PHP.
#
# The default ARMS is the measured matrix:
# volucer-attach, volucer-attach-cache, volucer-prefork, volucer-prefork-cache,
# swoole-upstream, swoole-upstream-cache, rr, frankenphp, fpm, fpm-cache,
# nginx-swoole, nginx-swoole-cache.
#
# The Volucer cache arms use `[server.cache] driver = "disk"` with a per-cell directory,
# matching nginx's file-backed fastcgi_cache/proxy_cache rather than giving Volucer a
# heap-cache advantage. The `*-cache-memory` arms are the same servers with
# `driver = "memory"`; they are available through ARMS=... and are not in the default
# list, so a run can compare the two storage drivers directly.
#
# The volucer arms are one server in several shapes, so a difference between
# them is the shape and nothing else:
#
#     unix  vs worker    the transport alone: same process model, same SDK call
#     attach vs worker   the memory model alone: fork() shares one OPcache instead
#                        of mapping one per worker; `workers` stays the connection
#                        count, and the supervisor forks exactly that many
#     prefork vs fastcgi the process model inside a slot: `children` forks under one
#                        listening socket, so a slot serves that many at once
#
# `volucer-external` (volucer in front of a php-fpm pool) was removed from the
# matrix: it was a decomposition, not a candidate deployment, and on the
# client->network->server rig it tracked `fpm` within a few percent while costing
# a second php-fpm pool and a second volucer per cell.
#
# Two of them cannot be swept over `workers` the way the others are:
#
#     attach    `workers` is the number of connections volucer dials, and the
#               supervisor has already forked a fixed number of children. A value
#               that differs from the fork count is either idle children or
#               requests queued behind a connection nobody reads, so this arm
#               starts `$n` children *and* dials `$n` — one number, both sides.
#     prefork   one master per socket, with `children` processes behind it. The
#               default is one slot (`workers = 1`) whose children are WORKERS_LIST,
#               so at w=64 it is one master and 64 children - the same process
#               shape as `attach` at w=64. CHILDREN_LIST overrides the children
#               axis; the total is still capped by MAX_PHP_PROCESSES.
#
# Three things about the setup are deliberate and are the difference between a
# matrix and a table of numbers that only look comparable:
#
#  1. Every arm runs as this user, from a dedicated config, with no sudo.
#     `bench.sh` installs a pool into /etc/php/8.3/fpm/pool.d and reloads the
#     host's service; that is right on a machine dedicated to one run and wrong
#     for a matrix that restarts 40 times, because it also restarts whatever else
#     the host's php-fpm is serving. Here php-fpm is started directly with `-y`
#     against a generated pool and nginx with `-p`/`-c` against a private prefix,
#     so the host's services are never touched and a failed cell cannot take them
#     down.
#
#  2. The worker count means the same thing everywhere. volucer `workers`,
#     RoadRunner `num_workers`, FrankenPHP `num`, FPM `pm.max_children` and the
#     `spawn_cgi` pool are all set to the same N, and FPM is `pm = static` for the
#     same reason the others are static: a spawn burst is process management, not
#     a request.
#
#  3. The ini is pinned per arm and then READ BACK from inside the server.
#     Hazard 28 in the volucer plan is a difference of ini mistaken for a
#     difference of server, and `opcache.enable` on this axis IS the variable
#     under test, so an arm that silently ignores it would produce a plausible
#     table of nothing. Every cell proves its mode:
#       - worker arms: the wrapper's own php reports whether opcache is active
#       - frankenphp:  the worker logs the ini its thread ended up with
#       - fpm:         a probe request through nginx reports it from inside the pool
#       - nginx-swoole: nginx config is checked for proxy_pass/proxy_cache and
#                      the Swoole origin runs through the verified php-swoole wrapper
#
# Memory is reported two ways because neither alone is honest across process
# models, which the repository already learned once (the PSS/RSS table in
# README.md): summed PSS charges a shared page once, summed RSS charges it once
# per process and therefore penalises an arm with 24 spawned PHP processes
# against an arm whose interpreter is one set of threads. Both are recorded so the
# difference stays visible instead of being argued about.
#
# Usage:
#   bash scripts/matrix.sh
#   ARMS=volucer-attach,fpm WORKERS_LIST=12 CONC=64 ROUNDS=1 DUR=3s bash scripts/matrix.sh
#
# Environment (defaults in brackets):
#   ARMS          comma list of arms                      [the measured matrix]
#   WORKERS_LIST  worker counts to sweep                  [12,32,64,96]
#                 For prefork arms this is the number of children behind its one
#                 master; for attach it is the number of dialled connections and
#                 forked children.
#   ARM_WORKERS   per-arm override of WORKERS_LIST        [empty]
#                 arm=count[,count] pairs, arms separated
#                 by `;`. On `volucer-prefork` `workers`
#                 counts listening sockets; it defaults to 1 (one master).
#                 e.g. ARM_WORKERS="volucer-prefork=1"
#   CHILDREN_LIST processes per spawn_cgi slot, volucer-prefork [WORKERS_LIST]
#                 A second axis, because `workers` there is sockets and this is
#                 processes per socket. Cells whose product exceeds
#                 MAX_PHP_PROCESSES are skipped and recorded in meta.txt, rather
#                 than starting 512 PHP processes on a 12-core host.
#   MAX_PHP_PROCESSES  cap for the product above          [128]
#   OPCACHE_MODES on,off                                  [on,off]
#   CONC          concurrency levels                      [64,128,256,384]
#   DUR           wrk duration per cell                   [5s]
#   ROUNDS        repeats per cell                        [3]
#   THREADS       wrk threads, FIXED across cells         [12]
#   THREADS_LIST  sweep the client instead of fixing it   [empty]
#                 e.g. `tc,t12`: `tc` sets -t$conc, `t12`
#                 holds it. Recorded as a `threads` column,
#                 so one run can answer "is the tail the
#                 server's or the load generator's?".
#   ENDPOINT      the page measured                       [/items]
#   ENDPOINTS     pages measured, comma-separated        [$ENDPOINT]
#                 Overrides ENDPOINT. Each page is a
#                 separate section in the report, because
#                 four pages are four amounts of work and
#                 pooling them would describe none of them.
#   WARMUP        unmeasured load before each cell        [2s]
#   CLIENT_SSH    ssh target running wrk                  [root@192.168.9.139]
#                 Set it to empty (`CLIENT_SSH=`) to run wrk
#                 locally. When set, every server arm binds
#                 SERVER_BIND (default 0.0.0.0) so the client
#                 VM can reach it; readiness probes stay on
#                 loopback on this host.
#   CLIENT_TARGET_HOST  address the client uses for the server  [192.168.9.138]
#   CLIENT_CPUS   optional taskset cpu list on the client  [empty]
#   SERVER_BIND   bind address for arm listeners           [0.0.0.0 remote / 127.0.0.1 local]
#   SERVER_THREADS  `[server] threads` for every volucer arm [unset = Volucer's default]
#                 Unset writes no key, so the arms run whatever the binary
#                 defaults to (half the cores, rounded up; a `TOKIO_WORKER_THREADS`
#                 in the environment overrides it). A number pins the HTTP
#                 runtime's worker threads on every volucer arm so a grid can
#                 measure the front-end/backend core split.
#   CACHE_TTL     lifetime of the cache arms' rule         [1m]
#                 Kept long so the mix comes from the bypass
#                 ratio below, not from expiry storms.
#   The Volucer cache arms use `[server.cache] driver = "disk"` with a fresh
#   directory under `$RUNDIR/cache/` per cell; `*-cache-memory` is the opt-in
#   memory-driver twin.
#   NGINX_CACHE_TTL  nginx fastcgi_cache_valid TTL       [$CACHE_TTL]
#                 nginx's time parser has no milliseconds; use
#                 seconds or larger. The hit/origin mix still
#                 comes from CACHE_MISS_PERCENT, not the TTL.
#   CACHE_MISS_PERCENT  percentage of requests bypassing the cache [15]
#                 The cache arms then serve (100-M)% requests
#                 from cache and send M% to the backend,
#                 e.g. 15 = 85% cached / 15% origin, 10 = 90/10.
#                 0 sends no bypass header (a pure hit run).
#                 Implemented with [server.cache.bypass]
#                 headers_present and a wrk Lua script on the
#                 client; the Lua script uses an accumulator so
#                 any integer percentage is exact over a run.
#   CACHE_BYPASS_EVERY  legacy 1-in-N spelling; if set it wins and
#                 is converted to the nearest integer percentage.
#   BIN           volucer binary  [$HOME/volucer/target/release/volucer, else
#                 $HOME/volucer-bench/target/release/volucer]
#   REQUIRE_TAG   set to 1 to require the binary's checkout to be at an exact
#                 release tag, whose name must match the version the binary
#                 reports. The published grid (`run-full-matrix.sh`) sets it.
#                 Off by default: the checkout must only be clean and on
#                 `main` or `origin/main`.
#   ALLOW_DIRTY   set to 1 to measure a checkout with uncommitted changes
#   ALLOW_UNMERGED  set to 1 to measure a commit on neither `main` nor
#                 `origin/main` and not a tag
#   ALLOW_UNRELEASED  set to 1 to measure an untagged commit under REQUIRE_TAG,
#                 or a binary whose version does not match its tag
#   ALLOW_UNTRACKED  set to 1 to measure a binary with no git checkout beside it
#                 The ALLOW_* overrides are for development sweeps and are
#                 recorded in meta.txt; a published run must not use them.
#   RR / FP       RoadRunner, FrankenPHP binaries
#   EPHPM         ePHPm binary, needed only for the `ephpm-*` arms
#                 [default: $HOME/ephpm-dist/ephpm if present]
#   PHP / PHP_CGI / PHP_FPM  the interpreter, per SAPI    [distro default]
#   INI_SCAN_DIR  PHP_INI_SCAN_DIR for every PHP process  [unset]
#                 Lets a run exclude a conf.d entry without
#                 editing /etc (see RUNNING ON 8.5 below).
#   RUNDIR        configs, logs, rows                     [$HOME/matrix-run]
#   TLS           "on" serves every arm over HTTPS        [off]
#                 A self-signed certificate is generated once per run for
#                 `bench.local` and the listener address, and the client dials
#                 `https://`. The internal hops (volucer -> attach relay,
#                 spawn_cgi socket, nginx -> fpm, nginx -> Swoole, volucer ->
#                 Swoole origin) stay as they are: what is measured is the
#                 client-facing TLS front end, which is the one an operator
#                 exposes. All arms share one certificate and one protocol
#                 configuration (TLS 1.2+, h2 + http/1.1 where the server
#                 offers it), so a difference between arms is the server, not
#                 the cipher list.
#   TLS_CERT / TLS_KEY  an existing certificate to use instead of generating one
#                 For a CA-signed pair, or to pin a specific one across runs.
#   EMBEDDED_MODULE  the PHP interpreter module for `volucer-embedded`
#                 [default: $HOME/volucer-php-plugin/target/release/libvolucer_php.so]
#   EMBEDDED_PREFORK_MODULE  the NTS PHP interpreter module for
#                 `volucer-embedded-prefork`
#                 [default: $HOME/volucer-php-plugin/nts/libvolucer_php.so]
#
# RUNNING ON 8.5
#   PHP=/usr/bin/php8.5 PHP_CGI=/usr/bin/php-cgi8.5 \
#   PHP_FPM=/usr/sbin/php-fpm8.5 INI_SCAN_DIR=/path/to/conf.d \
#       bash scripts/matrix.sh
#
#   `INI_SCAN_DIR` is not a nicety on this host. A stock php8.5 loads xdebug
#   3.5 (mode=develop) and an internal `psr` extension whose
#   `LoggerInterface::emergency()` is UNTYPED, which fatals this
#   repository's bench app: its MemoryLogger implements the composer
#   interface with typed signatures and PHP rejects the mismatch. Every
#   8.5 arm therefore runs from a conf.d copy with `20-xdebug.ini` and
#   `15-psr.ini` removed - i.e. it measures PHP 8.5, not PHP 8.5 plus a
#   debugger. FrankenPHP needs none of this: its embedded 8.5 is built
#   without either extension (scripts/probe-franken-php.sh proves it).
#
# Output:
#   $RUNDIR/matrix.tsv   one row per (arm, workers, opcache, conc, round)
#   $RUNDIR/memory.tsv   one row per (arm, workers, opcache, phase, conc)
#   $RUNDIR/meta.txt     versions, host, effective ini, skipped cells
#
# `scripts/matrix-report.py` reads the two TSVs and writes the markdown tables.
set -uo pipefail

# The rows are TAB-separated numbers other tools read back; a comma-decimal
# locale would write `1,000` where the reader expects `1.000`.
export LC_ALL=C

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="${ROOT:-$(dirname "$SCRIPT_DIR")}"
# The binary under test. The published runs build the current checkout at
# `~/volucer`, which is what `run-full-matrix.sh` pins; `~/volucer-bench` on the
# rig is an older 0.8.0 build without the embedded backends and is only a
# fallback. A binary that lacks a backend an arm names is refused in the
# preflight below, not measured as FAIL rows.
if [ -z "${BIN:-}" ]; then
    if [ -x "$HOME/volucer/target/release/volucer" ]; then
        BIN="$HOME/volucer/target/release/volucer"
    else
        BIN="$HOME/volucer-bench/target/release/volucer"
    fi
fi
RR="${RR:-$HOME/bin/rr}"
FP="${FP:-$HOME/bin/frankenphp}"
# The ephpm binary for the `ephpm-*` arms. It is not on PATH on the benchmark rig
# (it lives beside the checkout), so a private build is preferred when present.
EPHPM="${EPHPM:-}"
if [ -z "$EPHPM" ]; then
    if [ -x "$HOME/ephpm-dist/ephpm" ]; then EPHPM="$HOME/ephpm-dist/ephpm"
    else EPHPM="$(command -v ephpm || true)"; fi
fi
PHP="${PHP:-$(command -v php || true)}"
PHP_CGI="${PHP_CGI:-$(command -v php-cgi || true)}"
# `PHP_FPM` is matched to the CLI major.minor when the caller did not name one,
# so `PHP=/usr/bin/php8.5 bash matrix.sh` cannot silently measure FPM on 8.3.
# Falls back to whatever php-fpm exists, which is what a single-version host has.
default_fpm() {
    local ver fpm
    ver="$("$PHP" -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;' 2>/dev/null)"
    fpm="$(command -v "php-fpm${ver}" 2>/dev/null)"
    [ -n "$fpm" ] || fpm="$(command -v php-fpm8.3 || command -v php-fpm || true)"
    echo "$fpm"
}
PHP_FPM="${PHP_FPM:-$(default_fpm)}"
# Prefer a private nginx build (nginx.org stable) when present, so the benchmark
# does not depend on the distro's older nginx. Fall back to PATH.
if [ -z "${NGINX:-}" ]; then
    if [ -x "$HOME/bin/nginx" ]; then NGINX="$HOME/bin/nginx"
    else NGINX="$(command -v nginx || true)"; fi
fi
RUNDIR="${RUNDIR:-$HOME/matrix-run}"
# The load generator lives on the sibling VM when CLIENT_SSH is set (the rig's
# default). It used to run on the server host, which charges every arm the load
# generator's CPU and makes the ranking a measurement of how well each server
# tolerates sharing cores with wrk. Set CLIENT_SSH= (empty) for a local run.
CLIENT_SSH="${CLIENT_SSH-root@192.168.9.139}"
CLIENT_TARGET_HOST="${CLIENT_TARGET_HOST-192.168.9.138}"
CLIENT_CPUS="${CLIENT_CPUS:-}"
SERVER_BIND="${SERVER_BIND:-}"
SERVER_THREADS="${SERVER_THREADS:-}"
if [ -z "$SERVER_BIND" ]; then
    if [ -n "$CLIENT_SSH" ]; then SERVER_BIND="0.0.0.0"; else SERVER_BIND="127.0.0.1"; fi
fi
# Readiness probes run on this host. A listener bound to 0.0.0.0 is reachable
# on loopback too; a listener bound to one specific address is only reachable
# on that address.
case "$SERVER_BIND" in
    0.0.0.0|127.0.0.1) PROBE_HOST="127.0.0.1" ;;
    *)                 PROBE_HOST="$SERVER_BIND" ;;
esac

ARMS="${ARMS:-volucer-attach,volucer-attach-cache,volucer-prefork,volucer-prefork-cache,swoole-upstream,swoole-upstream-cache,rr,frankenphp,fpm,fpm-cache,nginx-swoole,nginx-swoole-cache}"
WORKERS_LIST="${WORKERS_LIST:-12,32,64,96}"
# `WORKERS_LIST` applies to every arm, and on most arms it means one thing: the
# number of PHP processes serving the site. It cannot mean that everywhere.
#
# On `volucer-prefork` `workers` counts *listening sockets*, and `children`
# counts the processes behind each socket - so the number of PHP processes is
# the product, and `workers` on its own does not describe the amount of server.
# One master per socket means `workers=16` with `children=32` asks the host for
# 16 x (32 + 1) = 528 processes, which is over the cap and skipped.
#
# Both prefork arms default to *one* socket (one master) with `children` taken
# from WORKERS_LIST, matching `volucer-attach`: at w=64 attach is one supervisor
# master and 64 forked children, and prefork is one php-cgi master and 64
# children. `CHILDREN_LIST` overrides the children axis for a sweep of its own.
#
# `ARM_WORKERS` gives one arm its own worker list, so a run can hold the other
# arms at a fixed worker count and still measure prefork at the shape it is
# actually best at. It is a per-arm override of `WORKERS_LIST`, nothing more:
# an arm not named here keeps the shared list, and an arm named here is the
# only one whose `workers` changes.
#
#   ARM_WORKERS=volucer-prefork=1        one socket, many children
#   ARM_WORKERS="volucer-prefork=1,2,4"  three socket counts
#   ARM_WORKERS="volucer-prefork=1;volucer-attach=2"   two arms
ARM_WORKERS="${ARM_WORKERS:-}"
# `children` is a second axis and not a second worker list: on `volucer-prefork`
# `workers` counts listening sockets and `children` counts processes behind each,
# so sweeping both freely would ask this host for 32x64 processes. The product is
# capped below, per cell, and a skipped cell is recorded rather than silently
# started.
CHILDREN_LIST="${CHILDREN_LIST:-}"
MAX_PHP_PROCESSES="${MAX_PHP_PROCESSES:-128}"
OPCACHE_MODES="${OPCACHE_MODES:-on,off}"
# Lifetime of the cache arms' rule and the cache mixture ratio.
#
# A TTL alone cannot make a meaningful mixture at benchmark rates: at ~300k rps a
# 200 ms entry is expired and refilled a handful of times per second (measured ~5
# origin refreshes/s out of 709k requests), so the arm measures almost pure cache
# hits. The mixture is therefore explicit: CACHE_MISS_PERCENT% of requests carry
# the bypass header configured in [server.cache.bypass], which skips both lookup
# and fill for that request while leaving the cached copy fresh for the others.
# The TTL is long (1m) so expiry does not add a second, uncontrolled source of
# origin work.
CACHE_TTL="${CACHE_TTL:-1m}"
# nginx's fastcgi_cache_valid accepts s/m/h/d/w/M/y, not ms. Keep a separate
# value so the Volucer arms can still be pinned to a sub-second TTL if asked.
NGINX_CACHE_TTL="${NGINX_CACHE_TTL:-$CACHE_TTL}"
case "$NGINX_CACHE_TTL" in
    *ms)
        echo "FATAL: NGINX_CACHE_TTL must use nginx time units (e.g. 1s or 1m); nginx does not accept milliseconds" >&2
        exit 1
        ;;
esac
# CACHE_MISS_PERCENT% of requests carry the bypass header and go to the origin.
# 15 = an 85% hit / 15% origin mixture, the band a reverse-proxy cache serving
# cacheable pages actually lives in (a typical CDN/proxy hit ratio is 80-95%);
# 10 was the earlier 90/10 setting. 0 is a pure hit run. Validated below after
# `fail` is defined. CACHE_BYPASS_EVERY is kept as a legacy 1-in-N spelling.
CACHE_MISS_PERCENT="${CACHE_MISS_PERCENT:-}"
CACHE_BYPASS_EVERY="${CACHE_BYPASS_EVERY:-}"
if [ -n "$CACHE_BYPASS_EVERY" ]; then
    case "$CACHE_BYPASS_EVERY" in
        ''|*[!0-9]*) echo "FATAL: CACHE_BYPASS_EVERY must be a non-negative integer (got '$CACHE_BYPASS_EVERY')" >&2; exit 1 ;;
        0) CACHE_MISS_PERCENT=0 ;;
        *) CACHE_MISS_PERCENT=$(( 100 / CACHE_BYPASS_EVERY )) ;;
    esac
fi
CACHE_MISS_PERCENT="${CACHE_MISS_PERCENT:-15}"
case "$CACHE_MISS_PERCENT" in
    ''|*[!0-9]*) echo "FATAL: CACHE_MISS_PERCENT must be an integer 0..100 (got '$CACHE_MISS_PERCENT')" >&2; exit 1 ;;
esac
[ "$CACHE_MISS_PERCENT" -le 100 ] || { echo "FATAL: CACHE_MISS_PERCENT must be 0..100 (got '$CACHE_MISS_PERCENT')" >&2; exit 1; }
CACHE_BYPASS_HEADER="X-Bench-Cache-Bypass"
# Path the client's wrk uses for the cache-mix script; empty means "run wrk
# without a script" (pure hit run, or no bypass asked for).
CACHE_LUA_REMOTE=""
# Whether the client-facing listeners speak TLS. Off by default so every
# existing invocation and the committed results stay plaintext; `TLS=on` serves
# every arm over HTTPS on the same ports, and the client dials `https://`.
TLS="${TLS:-off}"
case "$TLS" in
    on|off) ;;
    *) echo "FATAL: TLS must be 'on' or 'off' (got '$TLS')" >&2; exit 1 ;;
esac
TLS_CERT="${TLS_CERT:-}"
TLS_KEY="${TLS_KEY:-}"
if [ "$TLS" = "on" ] && { [ -n "$TLS_CERT" ] || [ -n "$TLS_KEY" ]; } &&
   { [ -z "$TLS_CERT" ] || [ -z "$TLS_KEY" ]; }; then
    echo "FATAL: set both TLS_CERT and TLS_KEY, or neither" >&2
    exit 1
fi
CONC="${CONC:-64,128,256,384}"
DUR="${DUR:-5s}"
ROUNDS="${ROUNDS:-3}"
# wrk's thread count is FIXED rather than `-t$conc`. Every harness in this
# repository used `-t$c`, which makes concurrency the CLIENT's thread count too:
# `diag-slots.sh` measured that as a p99 artifact once concurrency exceeds the
# server's worker count, and at c=64 it would put 64 busy client threads on 12
# cores. Holding it constant keeps the client's own cost constant across every arm
# and every concurrency level, which is what a cross-arm comparison needs.
THREADS="${THREADS:-12}"
# Empty means "one fixed thread count", which is the default and what the
# committed 8.3 run used. Set it to sweep the CLIENT instead, which is a
# different question: `-t$conc` gives every concurrent request its own client
# thread, so nothing queues in the load generator - and at c=64 that is 64 busy
# threads on 12 cores once `-c` exceeds the worker count, so the tail may be the
# client's. Both are recorded side by side rather than argued about.
THREADS_LIST="${THREADS_LIST:-}"
# Normalise the thread sweep to a list. Empty => the single fixed THREADS, which
# keeps every existing invocation and the committed 8.3 run identical. This is
# after THREADS on purpose: under `set -u`, expanding THREADS before its default
# is an error, and the error would only appear for a caller that left
# THREADS_LIST unset - i.e. the ordinary case.
TLIST="${THREADS_LIST//,/ }"
[ -n "$TLIST" ] || TLIST="$THREADS"
# How many nginx worker processes the `fpm` arm runs.
#
# Deliberately separate from `workers`: in that arm `workers` is php-fpm's
# `pm.max_children` and says nothing about the front end. Fixed at 4 like every
# published run, `auto` for one per logical CPU, or an explicit count.
NGINX_WORKERS="${NGINX_WORKERS:-4}"
[ "$NGINX_WORKERS" = "auto" ] && NGINX_WORKERS="$(nproc)"

# The PHP interpreter module the `volucer-embedded` arms load. Built against a
# ZTS PHP embed SDK; the arm is opt-in and fails as a missing prerequisite when
# the file is not there, rather than recording a cell under a name that never ran.
EMBEDDED_MODULE="${EMBEDDED_MODULE:-$HOME/volucer-php-plugin/target/release/libvolucer_php.so}"
# The NTS engine module for `volucer-embedded-prefork`. A separate path, because a ZTS module
# and an NTS module are different ABIs built from one source tree and the loader refuses the
# wrong one by name.
EMBEDDED_PREFORK_MODULE="${EMBEDDED_PREFORK_MODULE:-$HOME/volucer-php-plugin/nts/libvolucer_php.so}"

ENDPOINT="${ENDPOINT:-/items}"
# Endpoints to measure, comma-separated. A single `ENDPOINT` is still honoured and
# is what a one-page run should pass, but a matrix that compares servers on one
# page cannot tell "slower at the work" from "slower at the request". The four
# endpoints below are measured in one run so those two can be told apart:
#
#     /echo        routed 5-byte reply: router, dispatcher, middles, nothing else
#     /            the landing page through a template
#     /api/items   the SQLite list as JSON
#     /items       the same list through a template
#
# `/echo` is the control: it carries the framework's floor and no DB or view, so
# a server that trails on `/api/items` but matches on `/echo` is paying for the
# work, and one that trails on both is paying for the request.
ENDPOINTS="${ENDPOINTS:-$ENDPOINT}"
WARMUP="${WARMUP:-2s}"
# Passed straight through to every PHP process this script starts. Unset means
# the host's conf.d, which is the normal case; setting it is how a run excludes
# a conf.d entry (xdebug, psr) without editing /etc.
INI_SCAN_DIR="${INI_SCAN_DIR:-}"

PORT_BASE="${PORT_BASE:-18500}"
PORT_W=$((PORT_BASE + 0))
PORT_T=$((PORT_BASE + 1))
PORT_R=$((PORT_BASE + 3))
PORT_Z=$((PORT_BASE + 4))
PORT_F=$((PORT_BASE + 5))
# The three new volucer shapes get their own ports for the same reason the first
# two did: a cell that fails to stop must not be reachable from the next cell's
# URL, because every request would then be served by a stale pool at the wrong
# configuration and recorded as the new one.
PORT_U=$((PORT_BASE + 6))
# The loopback-transport arm is a second volucer with its own pool and its own
# listener, so it needs its own HTTP port for the same reason: a stale listener
# left on a shared port would answer the next cell's URL at the wrong shape.
PORT_Q=$((PORT_BASE + 10))
PORT_A=$((PORT_BASE + 7))
PORT_P=$((PORT_BASE + 8))
# `PORT_BASE + 9` was `volucer-external`, removed from the matrix.
# The two cache arms are separate servers from the arms they multiply, and
# `swoole-upstream` owns a listening socket of its own (like frankenphp) — same
# rule: each gets its own port so a stale listener cannot answer a later cell's
# URL.
PORT_AC=$((PORT_BASE + 13))
PORT_PC=$((PORT_BASE + 14))
# Swoole behind volucer: the arm's HTTP front and the origin Swoole listens on
# each need their own port, and the cached variant is a separate server config
# for the same rule every other cache arm follows.
PORT_SU=$((PORT_BASE + 15))
PORT_SUO=$((PORT_BASE + 16))
PORT_SC=$((PORT_BASE + 17))
PORT_SCO=$((PORT_BASE + 18))
# nginx + php-fpm with fastcgi_cache. Its own port, like every other arm.
PORT_FC=$((PORT_BASE + 19))
# nginx + Swoole BASE: the nginx HTTP front and the Swoole origin each need
# their own port, and the cached variant is a separate nginx config and cache.
PORT_NS=$((PORT_BASE + 20))
PORT_NSO=$((PORT_BASE + 21))
PORT_NSC=$((PORT_BASE + 22))
PORT_NSCO=$((PORT_BASE + 23))
# Memory-driver cache variants: one front port per arm, plus the Swoole origin port.
PORT_ACM=$((PORT_BASE + 24))
PORT_PCM=$((PORT_BASE + 25))
PORT_SCM=$((PORT_BASE + 26))
PORT_SCOM=$((PORT_BASE + 27))
# The embedded interpreter arm, uncached and cached. Same rule as every other
# arm: its own port, so a stale listener cannot answer a later cell's URL.
PORT_E=$((PORT_BASE + 28))
PORT_EC=$((PORT_BASE + 29))
# The embedded_prefork arms: the same rule, one port each (uncached and cached).
PORT_EP=$((PORT_BASE + 30))
PORT_EPC=$((PORT_BASE + 31))
# The per-request embedded arms, cached and uncached, and the ePHPm arms: one
# port each, same rule. The cached per-request arms are separate servers from
# the uncached ones for the same reason every other cache arm is.
PORT_EPR=$((PORT_BASE + 32))
PORT_EPPR=$((PORT_BASE + 33))
PORT_EM=$((PORT_BASE + 34))
PORT_EMW=$((PORT_BASE + 35))
PORT_EPRC=$((PORT_BASE + 36))
PORT_EPPRC=$((PORT_BASE + 37))
# One past the last port above, so the preflight and teardown checks cover every arm.
PORT_RANGE_END=$((PORT_BASE + 38))

CFG="$RUNDIR/cfg"
LOG="$RUNDIR/log"
SOCK="$RUNDIR/sock"
NGX="$RUNDIR/nginx"
RESULTS="$RUNDIR/matrix.tsv"
MEMFILE="$RUNDIR/memory.tsv"
META="$RUNDIR/meta.txt"

fail() { echo "FATAL: $*" >&2; exit 1; }

# Which ALLOW_* overrides let a run start, if any. Recorded in meta.txt so a
# sweep of an unpublished or modified tree is never mistaken for a release run.
GUARD_OVERRIDES=""
record_guard_override() { GUARD_OVERRIDES="${GUARD_OVERRIDES:+$GUARD_OVERRIDES }$1"; }

[ -x "$BIN" ] || fail "no volucer binary at $BIN (set BIN)"
[ -f "$ROOT/composer.json" ] || fail "no checkout at $ROOT (set ROOT)"
[ -d "$ROOT/vendor" ] || fail "$ROOT/vendor is missing - run: composer install"
[ -f "$ROOT/data/bench.sqlite" ] || fail "$ROOT/data/bench.sqlite is missing - run: php seed.php"
[ -n "$PHP" ] || fail "no php on PATH"
[ -n "$PHP_CGI" ] || fail "no php-cgi on PATH"
[ -n "$PHP_FPM" ] || fail "no php-fpm on PATH"
[ -n "$NGINX" ] || fail "no nginx on PATH"
# The ephpm binary is a prerequisite of the ephpm arms only, and it is not on
# PATH on this host: failing here keeps a run that names an ephpm arm from
# recording FAIL rows for a binary that was never there.
case ",$ARMS," in
    *,ephpm-per-request,*|*,ephpm-worker,*)
        [ -n "$EPHPM" ] && [ -x "$EPHPM" ] ||
            fail "no ephpm binary at '${EPHPM:-<unset>}' (the ephpm-* arms need it; set EPHPM)" ;;
esac
# The embedded arms need a module file that exists and a binary whose
# `version` lists the backend they run. The rig has an old build (0.8.0) beside
# the current checkout; starting a run on it answers every embedded cell as FAIL
# rows instead of naming the missing prerequisite. Checked here, before anything
# starts, the same way the ephpm binary is.
volucer_backends() {
    "$BIN" version 2>/dev/null | sed -n 's/^[[:space:]]*backends:[[:space:]]*//p' | head -1
}
volucer_version() {
    "$BIN" version 2>/dev/null | sed -n 's/^volucer //p' | head -1
}
# The git checkout the binary was built in. The binary lives in a cargo target
# directory, so the checkout is the `target/release` two levels up - the same
# rule `volucer_ref` uses when it writes meta.txt. A binary built elsewhere, or
# a prebuilt release archive, has no checkout and is refused unless the caller
# opts out. This exists because an untracked VM branch with a dropped commit
# (`2f97ff2c`, the inline prefork reactor) was measured as if it were rc.3:
# the run recorded `2f97ff2c (working tree modified)` only after the fact, and
# the commit was not on any branch of the repository. The guard makes that a
# refusal before a single cell runs, not a footnote in meta.txt.
volucer_checkout_dir() {
    (cd "$(dirname "$BIN")/../.." 2>/dev/null && pwd)
}
# A checkout that is clean, traced to a commit that is part of main/origin/main
# or an exact tag, and - for a published run (REQUIRE_TAG=1) - at a release tag
# whose name matches the version the binary reports.
require_volucer_source() { # release(0|1)
    local release="${1:-0}" dir ref tag on_main version tag_version porcelain
    dir="$(volucer_checkout_dir)"
    # `.git` is a directory in a normal clone and a FILE in a linked worktree
    # (`git worktree add`), so the existence test has to be `-e` rather than `-d`
    # or a binary built in a worktree reads as "no checkout beside it".
    if [ -z "$dir" ] || [ ! -e "$dir/.git" ]; then
        [ "${ALLOW_UNTRACKED:-0}" = "1" ] || fail "no git checkout beside $BIN (looked in '${dir:-?}'); a binary that cannot be traced to a commit cannot be reproduced. Build from the Volucer checkout at \$HOME/volucer, or set ALLOW_UNTRACKED=1 to measure it anyway."
        record_guard_override ALLOW_UNTRACKED
        return 0
    fi

    porcelain="$(git -C "$dir" status --porcelain 2>/dev/null)"
    if [ -n "$porcelain" ]; then
        if [ "${ALLOW_DIRTY:-0}" != "1" ]; then
            local summary
            summary="$(printf '%s\n' "$porcelain" | head -5 | tr '\n' ';' | sed 's/;$//')"
            fail "the Volucer checkout at $dir has uncommitted changes ($summary). Commit and rebuild, or set ALLOW_DIRTY=1 for a development sweep (recorded in meta.txt)."
        fi
        record_guard_override ALLOW_DIRTY
    fi

    ref="$(git -C "$dir" rev-parse --short HEAD 2>/dev/null)"
    tag="$(git -C "$dir" describe --tags --exact-match HEAD 2>/dev/null || true)"
    version="$(volucer_version)"

    if [ -n "$tag" ]; then
        # A commit can carry more than one tag (a release tag and a moving tag);
        # the version has to match at least one tag on HEAD, not whichever
        # `describe` happened to pick.
        local matched=0 t
        for t in $(git -C "$dir" tag --points-at HEAD 2>/dev/null); do
            [ "${t#v}" = "$version" ] && matched=1 && break
        done
        if [ -n "$version" ] && [ "$matched" = "0" ]; then
            if [ "${ALLOW_UNRELEASED:-0}" != "1" ]; then
                fail "the binary at $BIN reports volucer $version but its checkout is tagged $tag (tags on HEAD: $(git -C "$dir" tag --points-at HEAD | tr '\n' ' ')); the tag and the version have to agree. Rebuild after the version bump, or set ALLOW_UNRELEASED=1."
            fi
            record_guard_override ALLOW_UNRELEASED
        fi
        return 0
    fi

    if [ "$release" = "1" ]; then
        if [ "${ALLOW_UNRELEASED:-0}" != "1" ]; then
            fail "REQUIRE_TAG=1 needs the Volucer checkout at an exact release tag, but $ref ($dir) has none - a commit ahead of the last tag is not what a reader can install. Tag a release and rebuild, or set ALLOW_UNRELEASED=1 for an unpublished sweep (recorded in meta.txt)."
        fi
        record_guard_override ALLOW_UNRELEASED
    fi

    on_main=""
    git -C "$dir" merge-base --is-ancestor HEAD main 2>/dev/null && on_main=main
    [ -n "$on_main" ] || { git -C "$dir" merge-base --is-ancestor HEAD origin/main 2>/dev/null && on_main=origin/main; }
    if [ -z "$on_main" ]; then
        # A commit on neither main nor origin/main and not a tag is an
        # experiment or a dropped branch (like the inline reactor): it cannot
        # be shown to be part of a release. Refetch and check the branch; only
        # a deliberate A/B may bypass.
        if [ "${ALLOW_UNMERGED:-0}" != "1" ]; then
            fail "$ref in $dir is on neither main nor origin/main and is not a tag. Fetch origin and check out the branch to measure; set ALLOW_UNMERGED=1 for a deliberate sweep (recorded in meta.txt)."
        fi
        record_guard_override ALLOW_UNMERGED
    fi
    return 0
}
require_embedded_module() { # arm label module_var module_path
    [ -n "$3" ] && [ -f "$3" ] ||
        fail "no PHP module for the $1 arm at '${3:-<unset>}' (set $2 or build volucer-php-plugin)"
}
require_volucer_backend() { # arm backend
    local backends
    backends="$(volucer_backends)"
    case "$backends" in
        *"$2"*) ;;
        *) fail "the binary at $BIN does not list $2 among its backends (got '${backends:-none}'); the $1* arms need a build with it (set BIN)" ;;
    esac
}
case ",$ARMS," in
    *,volucer-embedded,*|*,volucer-embedded-cache,*|*,volucer-embedded-per-request,*|*,volucer-embedded-per-request-cache,*)
        require_embedded_module "volucer-embedded" EMBEDDED_MODULE "$EMBEDDED_MODULE"
        require_volucer_backend volucer-embedded embedded_language
        ;;
esac
case ",$ARMS," in
    *,volucer-embedded-prefork,*|*,volucer-embedded-prefork-cache,*|*,volucer-embedded-prefork-per-request,*|*,volucer-embedded-prefork-per-request-cache,*)
        require_embedded_module "volucer-embedded-prefork" EMBEDDED_PREFORK_MODULE "$EMBEDDED_PREFORK_MODULE"
        require_volucer_backend volucer-embedded-prefork embedded_prefork
        ;;
esac
require_volucer_source "${REQUIRE_TAG:-0}"
case "$SERVER_THREADS" in
    '') ;;
    *[!0-9]*) fail "SERVER_THREADS must be a positive integer or empty (got '$SERVER_THREADS')" ;;
    0) fail "SERVER_THREADS=0 would give Volucer's runtime no worker threads; leave it empty for the default" ;;
esac
if [ -n "$CLIENT_SSH" ]; then
    [ -n "$CLIENT_TARGET_HOST" ] ||
        fail "CLIENT_SSH is set but CLIENT_TARGET_HOST is empty; the client needs an address to reach this host"
    ssh -o BatchMode=yes -o ConnectTimeout=10 "$CLIENT_SSH" 'command -v wrk >/dev/null' \
        || fail "no wrk on the client host '$CLIENT_SSH' (or ssh to it failed)"
else
    command -v wrk >/dev/null 2>&1 || fail "no wrk on PATH"
fi

# A stray listener from an earlier run occupies the port an arm is about to bind,
# and the failure it produces is a whole cell of FAIL rows rather than an error
# anyone attributes to the stray: measured, after an aborted run left a volucer on
# 18510, the next run's cell failed with `Address already in use` and recorded
# eight FAIL rows.
#
# Checked before the run starts, so a stale process is a message and not a lost
# cell. It cannot be checked per cell by `stop_arm` alone: that only knows about
# processes this run started.
check_ports_free() {
    local bound
    bound="$(ss -ltn 2>/dev/null | awk -v base="$PORT_BASE" -v end="$PORT_RANGE_END" '
        NR > 1 {
            port = $4
            sub(/.*:/, "", port)
            if (port >= base && port < end) print $4
        }')"
    [ -z "$bound" ] && return 0
    echo "FATAL: a listener is already bound on the benchmark port range (base $PORT_BASE):" >&2
    echo "$bound" | sed 's/^/  /' >&2
    echo "Start the run once nothing is holding those ports (a killed run can leave a" >&2
    echo "volucer behind: check with \`ss -ltnp | grep -E ':185[0-9][0-9]'\`)." >&2
    return 1
}
# `|| true`: a host without `ss` must still run, and the per-cell wait in
# `stop_arm` covers the same ground once the run is going.
if command -v ss >/dev/null 2>&1; then
    check_ports_free || fail "ports are occupied (see above)"
fi
mkdir -p "$CFG" "$LOG" "$SOCK" "$NGX" "$RUNDIR/cache"
CACHE_ROOT="$(cd "$RUNDIR/cache" && pwd)"
mkdir -p "$NGX/tmp/client" "$NGX/tmp/proxy" "$NGX/tmp/fastcgi" "$NGX/tmp/uwsgi" "$NGX/tmp/scgi"
chmod 0755 "$SOCK"

# The scheme the load generator dials, and the URL the local probes use. The
# probes stay on loopback on this host; the scheme is the same the client uses,
# because with TLS on the listener refuses cleartext.
client_scheme() { [ "$TLS" = "on" ] && echo https || echo http; }

# `curl -k` when the run serves a self-signed certificate; nothing extra when a
# CA-signed pair was passed in TLS_CERT/TLS_KEY.
probe_curl_flags() { [ "$TLS" = "on" ] && printf '%s' '-k'; }

# The URL a local probe dials: loopback on this host, the same port the client
# reaches.
probe_url() { # port path
    printf '%s://%s:%s%s' "$(client_scheme)" "$PROBE_HOST" "$1" "$2"
}

# One certificate for the whole run, generated before any arm starts.
#
# One, not one per arm: a per-arm certificate would make the handshake differ
# between arms for a reason that has nothing to do with the server. The SAN
# covers the name a browser-style Host would use and the addresses the client
# dials, so the certificate is valid for the exact request the harness sends.
write_tls_cert() {
    [ "$TLS" = "on" ] || return 0
    if [ -n "$TLS_CERT" ]; then
        [ -f "$TLS_CERT" ] || fail "TLS_CERT '$TLS_CERT' does not exist"
        [ -f "$TLS_KEY" ] || fail "TLS_KEY '$TLS_KEY' does not exist"
        TLS_CERT="$(cd "$(dirname "$TLS_CERT")" && pwd)/$(basename "$TLS_CERT")"
        TLS_KEY="$(cd "$(dirname "$TLS_KEY")" && pwd)/$(basename "$TLS_KEY")"
        return 0
    fi
    command -v openssl >/dev/null 2>&1 ||
        fail "TLS=on needs openssl to generate a certificate (or set TLS_CERT and TLS_KEY)"
    local dir="$RUNDIR/tls" san="DNS:bench.local,IP:127.0.0.1"
    [ -n "$CLIENT_TARGET_HOST" ] && san="$san,IP:$CLIENT_TARGET_HOST"
    mkdir -p "$dir"
    TLS_CERT="$dir/cert.pem"
    TLS_KEY="$dir/key.pem"
    openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes \
        -keyout "$TLS_KEY" -out "$TLS_CERT" -days 2 \
        -subj "/CN=bench.local" -addext "subjectAltName=$san" >/dev/null 2>&1 ||
        fail "could not generate the benchmark certificate with openssl"
    chmod 600 "$TLS_KEY"
}
write_tls_cert

# Which arms carry `[server.cache]` and therefore take the cache-mix script.
is_cache_arm() { # arm
    case "$1" in
        *-cache|*-cache-memory) return 0 ;;
        *) return 1 ;;
    esac
}

# The URL the load generator dials. The client VM sees the server by its own
# address; a local run dials loopback.
client_url() { # port path
    local host="127.0.0.1"
    [ -n "$CLIENT_SSH" ] && host="$CLIENT_TARGET_HOST"
    printf '%s://%s:%s%s' "$(client_scheme)" "$host" "$1" "$2"
}

# Run wrk either on the client VM or locally, writing its output to a file.
# `$1` is the output file, the rest are wrk arguments.
run_wrk() {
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

# Build the cache-mix wrk script and put it where wrk will run it.
#
# CACHE_MISS_PERCENT% of requests carry the bypass header; the others do not.
# That gives an exact, controlled origin share for the whole cell (the TTL is
# long, so expiry contributes nothing). The client runs one Lua VM per thread,
# so each thread has its own accumulator; with a fixed thread count the ratio is
# CACHE_MISS_PERCENT% per thread, which is the ratio overall. An accumulator
# (add percent per request, fire when >= 100) keeps the ratio exact for any
# integer percentage, not only 1/N.
write_cache_lua() {
    local percent="$CACHE_MISS_PERCENT"
    [ "$percent" -gt 0 ] || return 0
    local local_lua="$CFG/cache-mix.lua"
    cat > "$local_lua" <<EOF
-- $percent% of requests bypass the cache; the rest are served from it.
-- The header is named in [server.cache.bypass] headers_present, so a bypassed
-- request skips both the lookup and the fill, leaving the cached copy fresh
-- for the other requests.
local percent = $percent
local acc = 0

function request()
    acc = acc + percent
    if acc >= 100 then
        acc = acc - 100
        return wrk.format(nil, nil, { ["$CACHE_BYPASS_HEADER"] = "1" })
    end
    return wrk.format()
end
EOF
    if [ -n "$CLIENT_SSH" ]; then
        CACHE_LUA_REMOTE="/tmp/volucer-matrix-cache-mix-$PORT_BASE.lua"
        ssh -o BatchMode=yes -o ConnectTimeout=10 "$CLIENT_SSH" "cat > $CACHE_LUA_REMOTE" \
            < "$local_lua" \
            || fail "could not copy the cache-mix wrk script to $CLIENT_SSH"
    else
        CACHE_LUA_REMOTE="$local_lua"
    fi
}
write_cache_lua

# ---------------------------------------------------------------------------
# The ini wrappers. One per (SAPI, mode), so an arm's mode is a file name rather
# than a `-d` list assembled at the call site and easy to get wrong in one arm.
#
#   opcache.enable_cli   what the CLI SAPI (both warm arms) reads
#   opcache.enable       what the CGI/FPM SAPI (cold arms, FPM pool) reads
#
# `validate_timestamps = 0` belongs to the ON mode only: with opcache off there is
# nothing to validate, and setting it would imply the setting mattered.
# ---------------------------------------------------------------------------
write_wrappers() {
    local mode cli_flag cgi_flag scan
    # `env` before the interpreter, so the scan dir reaches the process the
    # wrapper execs; an empty INI_SCAN_DIR means "leave it alone".
    scan=""
    [ -n "$INI_SCAN_DIR" ] && scan="env PHP_INI_SCAN_DIR=$INI_SCAN_DIR"
    for mode in ${OPCACHE_MODES//,/ }; do
        if [ "$mode" = "on" ]; then
            cli_flag="-d opcache.enable_cli=1 -d opcache.validate_timestamps=0"
            cgi_flag="-d opcache.enable=1 -d opcache.validate_timestamps=0"
        else
            cli_flag="-d opcache.enable_cli=0 -d opcache.enable=0"
            cgi_flag="-d opcache.enable=0"
        fi
        printf '#!/bin/sh\nexec %s %s %s -d memory_limit=512M -d date.timezone=UTC -d display_errors=0 "$@"\n' \
            "$scan" "$PHP" "$cli_flag" > "$CFG/php-worker-$mode"
        printf '#!/bin/sh\nexec %s %s %s -d memory_limit=512M -d date.timezone=UTC -d display_errors=0 "$@"\n' \
            "$scan" "$PHP_CGI" "$cgi_flag" > "$CFG/php-cgi-$mode"
        # The Swoole arms run through the same CLI wrapper, so the opcache mode applies identically.
        printf '#!/bin/sh\nexec %s %s %s -d memory_limit=512M -d date.timezone=UTC -d display_errors=0 "$@"\n' \
            "$scan" "$PHP" "$cli_flag" > "$CFG/php-swoole-$mode"
        chmod +x "$CFG/php-worker-$mode" "$CFG/php-cgi-$mode" "$CFG/php-swoole-$mode"
    done
}

# Prove the wrapper's mode from the outside, once, and refuse to run a matrix
# whose "off" is not off. The arms that cannot be probed offline (frankenphp, fpm)
# are proved from inside their own process instead - see assert_mode_live.
verify_wrapper_modes() {
    local mode want got
    # php-cgi has no -r (its argument parser rejects it), so the CGI wrapper is
    # asked through a file and the CLI wrapper inline.
    printf '<?php echo @opcache_get_status(false) ? 1 : 0;\n' > "$CFG/ocprobe.php"
    for mode in ${OPCACHE_MODES//,/ }; do
        want=$([ "$mode" = "on" ] && echo 1 || echo 0)
        got="$("$CFG/php-worker-$mode" -r 'echo @opcache_get_status(false) ? 1 : 0;' 2>/dev/null)"
        [ "$got" = "$want" ] ||
            fail "worker wrapper '$mode' reports opcache active=$got, expected $want"
        got="$("$CFG/php-cgi-$mode" "$CFG/ocprobe.php" 2>/dev/null | tr -dc '01')"
        [ "$got" = "$want" ] ||
            fail "cgi wrapper '$mode' reports opcache active=$got, expected $want"
        got="$("$CFG/php-swoole-$mode" -r 'echo @opcache_get_status(false) ? 1 : 0;' 2>/dev/null)"
        [ "$got" = "$want" ] ||
            fail "swoole wrapper '$mode' reports opcache active=$got, expected $want"
        echo "  opcache $mode: cli wrapper active=$want, cgi wrapper active=$want, swoole wrapper active=$want" | tee -a "$META"
    done
    # Whether the JIT is active in the ON wrapper, and the mode it actually ran.
    # `opcache.jit` is PHP_INI_SYSTEM, so it arrives from the host's conf.d (or an
    # INI_SCAN_DIR) or not at all, and the run should say which rather than leave
    # a reader to infer it from the path.
    #
    # `WRAPPER_JIT` carries `mode|on|kind` to assert_mode_live: that is the
    # reference the embedded arm's own effective JIT is compared against, because
    # its engine is started from the config's `ini` block instead of the host's
    # scan dir and a drift there is a difference of JIT mode, not of server.
    jit="off"
    WRAPPER_JIT="|false|"
    if [ -x "$CFG/php-worker-on" ]; then
        WRAPPER_JIT="$("$CFG/php-worker-on" -r 'echo ini_get("opcache.jit"), "|", (opcache_get_status(false)["jit"]["on"] ? "true" : "false"), "|", opcache_get_status(false)["jit"]["kind"];' 2>/dev/null)"
        got="$(printf '%s' "$WRAPPER_JIT" | cut -d'|' -f2)"
        [ "$got" = "true" ] && jit="on"
    fi
    echo "  jit:         $jit" | tee -a "$META"
}

# ---------------------------------------------------------------------------
# Process-tree accounting.
#
# Every server is a plain background job, so `$!` is the server itself and every
# PHP process it spawns descends from it. Selecting by PPID descent is what makes
# the arm's footprint its own: `ps` also lists the host's php-fpm pools and nginx
# workers, and counting those would attribute someone else's memory to whatever
# arm happens to be running. `setsid` is deliberately not used - it forks when the
# caller is already a group leader, which makes `$!` the short-lived setsid rather
# than the server, and leaves the arm untrackable.
# ---------------------------------------------------------------------------
tree_pids() {
    [ "$#" -gt 0 ] || return 0
    ps -eo pid=,ppid= 2>/dev/null | awk -v roots="$*" '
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

# Summed PSS and summed RSS over the tree, plus the process count. PSS needs
# smaps_rollup (Linux 4.14+); RSS comes from /proc/PID/status.
mem_sample() {
    local pids pss=0 rss=0 n=0 p s r
    pids="$(tree_pids "$@")"
    for p in $pids; do
        n=$((n + 1))
        s="$(awk '/^Pss:/{print $2; exit}' "/proc/$p/smaps_rollup" 2>/dev/null)"
        r="$(awk '/^VmRSS:/{print $2; exit}' "/proc/$p/status" 2>/dev/null)"
        pss=$((pss + ${s:-0}))
        rss=$((rss + ${r:-0}))
    done
    echo "$pss $rss $n"
}

record_mem() { # arm workers mode phase conc [children]
    local arm="$1" n="$2" mode="$3" phase="$4" conc="$5"
    local children="${6:-${CHILDREN:-}}"
    local pss rss pids
    read -r pss rss pids <<< "$(mem_sample "${ROOTS[@]}")"
    # `*` and not a path: a worker's footprint is a property of the configuration,
    # not of the page measured. Sampling it once per endpoint would write the same
    # figure four times and invite the reader to compare four identical rows.
    printf '*\t%s\t%s\t%s\t%s\t%s\t%.1f\t%.1f\t%s\t%s\n' \
        "$arm" "$n" "$mode" "$phase" "${conc:-0}" \
        "$(awk -v k="${pss:-0}" 'BEGIN{printf "%.1f", k/1024}')" \
        "$(awk -v k="${rss:-0}" 'BEGIN{printf "%.1f", k/1024}')" \
        "${pids:-0}" "${children}" >> "$MEMFILE"
}

# ---------------------------------------------------------------------------
# Start / stop.
# ---------------------------------------------------------------------------
ROOTS=()

start_bg() { # logfile, then the command
    local log="$1"; shift
    "$@" >>"$log" 2>&1 &
    ROOTS+=("$!")
}

# Readiness is a 200 on the measured endpoint, not "the port answers": both
# php-cgi and nginx can accept a connection before the application is reachable,
# and a 502 arriving mid-cell would be recorded as a throughput number.
wait_ready() { # port [path]
    local path="${2:-$ENDPOINT}"
    for _ in $(seq 1 240); do
        code="$(curl -s $(probe_curl_flags) -o /dev/null -w '%{http_code}' --max-time 2 \
            "$(probe_url "$1" "$path")" 2>/dev/null)"
        [ "$code" = "200" ] && return 0
        sleep 0.25
    done
    return 1
}

# A 200 is not evidence the right page was served: an nginx `try_files` mistake in
# this repository's history served the front controller's SOURCE with a happy 200.
sanity_page() { # port [path]
    local path="${2:-$ENDPOINT}"
    local body marker
    body="$(curl -sS $(probe_curl_flags) --max-time 20 "$(probe_url "$1" "$path")" 2>/dev/null)"
    # The marker is a property of the page, not of the harness. `/items` renders
    # a list of items, `/` renders the landing page and `/api/items` renders a JSON
    # array, so the check follows the endpoint rather than insisting on one page's
    # marker - otherwise a run against a different endpoint is refused for
    # rendering the wrong page correctly.
    #
    # `/api/items` used to fall through to the `/items` marker and pass only
    # because the seeded titles contain the same words. That is luck, not
    # validation: a JSON endpoint that answered with the list's *template* would
    # satisfy it too. It is matched on the JSON shape instead.
    case "$path" in
        /)              marker="<title>" ;;
        /api/*)         marker='[{"' ;;
        # `/echo` answers the fixed token `bench`. Matching the body exactly is what
        # makes it useful: an arm that fell through to a front controller for a
        # different page would answer something longer, and a marker that any page
        # contains would accept that.
        /echo)          marker="^bench$" ;;
        *)              marker="Benchmark Item" ;;
    esac
    if [ "$marker" = "^bench$" ]; then
        # An anchored match has to be exact rather than a substring, or `/echo`
        # would also accept `/` (which contains no "bench" but would accept any body
        # ending in it) and a 5-byte wrong page could pass.
        if [ "$body" = "bench" ]; then return 0; fi
        case "$body" in
            "") echo "  sanity FAILED: empty body" >&2; return 1 ;;
            *"<?php"*) echo "  sanity FAILED: got PHP SOURCE (a file server served the script)" >&2 ;;
            *) echo "  sanity FAILED: 200 but body is not the echo token (${#body} bytes)" >&2 ;;
        esac
        echo "  body: $(echo "$body" | head -c 200)" >&2
        return 1
    fi
    case "$body" in
        *"$marker"*) return 0 ;;
        "") echo "  sanity FAILED: empty body" >&2; return 1 ;;
    esac
    case "$body" in
        *"<?php"*) echo "  sanity FAILED: got PHP SOURCE (a file server served the script)" >&2 ;;
        *) echo "  sanity FAILED: 200 but no '$marker' (${#body} bytes)" >&2 ;;
    esac
    echo "  body: $(echo "$body" | head -c 200)" >&2
    return 1
}

stop_arm() {
    local ids p i alive
    [ "${#ROOTS[@]}" -gt 0 ] || return 0
    # Collect the tree BEFORE signalling: a child re-parented to init after its
    # parent dies no longer has a PPID link back to this arm, so a tree walked
    # afterwards would miss exactly the processes that leaked.
    ids="$(tree_pids "${ROOTS[@]}")"
    for p in $ids; do kill -TERM "$p" 2>/dev/null; done
    for i in $(seq 1 60); do
        alive=0
        for p in $ids; do kill -0 "$p" 2>/dev/null && alive=1; done
        [ "$alive" = "0" ] && break
        sleep 0.25
    done
    # A pool that ignores SIGTERM must not survive into the next cell: a leaked
    # php-cgi holds a port and competes for the cores under test (hazard 28).
    for p in $ids; do kill -0 "$p" 2>/dev/null && kill -KILL "$p" 2>/dev/null; done
    sleep 0.4
    ids="$(tree_pids "${ROOTS[@]}")"
    if [ -n "${ids// /}" ]; then
        echo "  LEAK: $(echo $ids | wc -w) process(es) survived SIGKILL: $ids" | tee -a "$META" >&2
    fi
    ROOTS=()
    # The PROCESS being gone is not the same as its LISTENER being gone, and the gap
    # between them costs a whole cell rather than a request.
    #
    # Measured: an aborted run left a volucer holding 18510; the next run's cell
    # found it, failed with `cannot bind 127.0.0.1:18510: Address already in use`,
    # and recorded eight FAIL rows -- correctly, since serving behind another
    # run's listener would have been worse. `kill -0` had already said the process
    # was gone by then; it was the socket that lingered.
    #
    # Bounded, and it only waits when the port is actually still bound, so the
    # ordinary path pays one `ss` per cell.
    wait_port_free
}

# Block until no benchmark listener is still bound, for at most ~15 s.
#
# A port here is an arm's HTTP listener. Anything still bound after its owner has
# exited is either a TIME_WAIT (harmless, and bindable again because volucer sets
# SO_REUSEADDR) or a live process this harness failed to reap -- and the second is
# what must not reach the next cell.
wait_port_free() {
    local i bound
    for i in $(seq 1 60); do
        bound="$(ss -ltn 2>/dev/null | awk -v base="$PORT_BASE" -v end="$PORT_RANGE_END" '
            NR > 1 {
                port = $4
                sub(/.*:/, "", port)
                if (port >= base && port < end) n++
            }
            END { print n + 0 }')"
        [ "$bound" = "0" ] && return 0
        sleep 0.25
    done
    echo "  LISTENERS: $bound benchmark port(s) still bound after teardown (base $PORT_BASE)" \
        | tee -a "$META" >&2
    ss -ltn 2>/dev/null | awk -v base="$PORT_BASE" -v end="$PORT_RANGE_END" '
        NR > 1 {
            port = $4
            sub(/.*:/, "", port)
            if (port >= base && port < end) print "    " $4
        }' >&2
    return 1
}

# The `children` values to sweep for an arm.
#
# Only `volucer-prefork` has the second axis: its `workers` counts listening
# sockets and its `children` counts processes behind each, so sweeping `workers`
# alone would conflate "more sockets" with "more processes per socket". Every other
# arm gets the single sentinel `-`, which is what keeps the loop uniform: an empty
# word would be no iteration at all, and those arms would silently vanish from the
# grid rather than being measured once with no `children` setting.
children_list_for() { # arm
    if [ "$1" = "volucer-prefork" ] || [ "$1" = "volucer-prefork-cache" ] || [ "$1" = "volucer-prefork-cache-memory" ]; then
        # Space-separated, because the caller iterates it with an unquoted
        # expansion: echoing the comma list verbatim produced one "value"
        # `1,4,8,16,24,32`, which went into the TOML as a single integer and made
        # every prefork cell fail to parse. The comma form stays the input
        # convention because it matches WORKERS_LIST.
        #
        # Default to the shared worker list so one master forks the swept
        # worker count (w=64 -> one master + 64 children), the same total
        # process shape as attach. CHILDREN_LIST overrides it.
        echo "${CHILDREN_LIST:-$WORKERS_LIST}" | tr ',' ' '
    else
        echo "-"
    fi
}

# The worker counts to sweep for one arm.
#
# `ARM_WORKERS` overrides the shared `WORKERS_LIST` for the arms it names, so a
# run can hold the other arms at one worker count and still measure a shape
# whose worker count means something else. The override is per arm and per
# sweep: `ARM_WORKERS=volucer-prefork=1,2` sweeps prefork at one and two
# sockets while every other arm stays at the shared list.
#
# The arms are separated by a semicolon, not a comma, because a comma already
# separates the *counts* inside one arm's list. With a comma between the arms
# too, `volucer-prefork=1,2,4` parsed as three entries - one arm, then two
# nameless ones - and the arm kept only its first count. A comma-separated
# value is therefore a count list, and a semicolon-separated value is the set
# of arms.
#
#   ARM_WORKERS="volucer-prefork=1"        one socket, many children
#   ARM_WORKERS="volucer-prefork=1,2,4"    three socket counts
#   ARM_WORKERS="volucer-prefork=1;volucer-attach=2"   two arms
#
# What `workers` defaults to for one arm. Prefork arms count listening sockets
# there, and their shape is one master per socket with `children` processes
# behind it (the children axis defaults to WORKERS_LIST, so one master forks
# the swept worker count - the same process shape as attach). Every other arm
# sweeps WORKERS_LIST directly.
workers_default_for() { # arm
    case "$1" in
        volucer-prefork|volucer-prefork-cache|volucer-prefork-cache-memory) echo 1 ;;
        *) echo "$WORKERS_LIST" | tr ',' ' ' ;;
    esac
}

workers_list_for() { # arm
    if [ -z "$ARM_WORKERS" ]; then
        # Comma to space, like the shared list has always been expanded. The
        # caller iterates with an unquoted expansion, which splits on
        # whitespace only: a `1,16` left intact is one token, not two, and an
        # arm configured with a worker count of "1,16" fails in a way that
        # reads as a server problem rather than a list problem.
        workers_default_for "$1"
        return
    fi
    local entry rest name value
    rest="$ARM_WORKERS"
    while [ -n "$rest" ]; do
        entry="${rest%%;*}"
        rest="${rest#*;}"
        [ "$rest" = "$entry" ] && rest=""
        name="${entry%%=*}"
        value="${entry#*=}"
        [ "$name" = "$entry" ] && continue
        if [ "$name" = "$1" ]; then
            echo "$value" | tr ',' ' '
            return
        fi
    done
    workers_default_for "$1"
}

# The value to record in the TSVs: empty when the arm has no such setting.
#
# `-` is a loop sentinel, not a measurement. Writing it into the column would make
# seven arms look like they were configured at some children value instead of like
# the key not existing for them.
recorded_children() { # children
    [ "$1" = "-" ] && echo "" || echo "$1"
}

# How many PHP processes this cell will start, for the cap in the grid.
#
# `attach` is the exception and the reason this cannot be `workers` times
# something: volucer starts no PHP there at all, and the supervisor forks one child
# per connection volucer dials, so the count is `workers` — plus the master, which
# is one more, and the same for the preforked `spawn_cgi` slots.
# What this arm's `workers` column COUNTS, written into every row.
#
# The column is not the same quantity across arms, and that ambiguity cost a real
# misreading: a prefork row at `workers = 32, children = 4` is 161 PHP processes,
# not 32, because every slot carries a master as well as its children
# (`workers * (children + 1)`); an `attach` row counts dialled connections against
# a supervisor someone else forked; a `worker` row counts spawned processes each
# with its own interpreter and its own OPcache segment; and an `fpm` row counts
# php-fpm's `pm.max_children`.
#
# Recording the kind beside the number is what stops a reader — or a report — from
# putting two different quantities in one column and calling the difference a
# finding.
proc_kind() { # arm
    case "$1" in
        volucer-prefork|volucer-prefork-cache|volucer-prefork-cache-memory)  echo "slots+children" ;;
        volucer-attach|volucer-attach-cache|volucer-attach-cache-memory)    echo "connections" ;;
        fpm|fpm-cache)    echo "fpm-children" ;;
        volucer-embedded|volucer-embedded-cache|volucer-embedded-per-request|volucer-embedded-per-request-cache) echo "lanes" ;;
        volucer-embedded-prefork|volucer-embedded-prefork-cache|volucer-embedded-prefork-per-request|volucer-embedded-prefork-per-request-cache) echo "processes" ;;
        frankenphp)       echo "threads" ;;
        ephpm-per-request|ephpm-worker) echo "threads" ;;
        nginx-swoole|nginx-swoole-cache) echo "processes" ;;
        *)                echo "processes" ;;
    esac
}

# The Volucer cache arms are the four arms with [server.cache], and `fpm-cache`
# is nginx's fastcgi_cache in front of the same php-fpm pool. Everything they
# multiply shares its process shape: attach-cache is attach (a supervisor forks
# the children), prefork-cache is prefork, swoole-upstream-cache is the
# upstream front plus Swoole's own workers, and fpm-cache is fpm.
cache_arm_shape() { # arm
    case "$1" in
        volucer-attach-cache|volucer-attach-cache-memory)       echo "volucer-attach" ;;
        volucer-prefork-cache|volucer-prefork-cache-memory)      echo "volucer-prefork" ;;
        swoole-upstream-cache|swoole-upstream-cache-memory)      echo "swoole-upstream" ;;
        volucer-embedded-cache)                                 echo "volucer-embedded" ;;
        volucer-embedded-prefork-cache)                         echo "volucer-embedded-prefork" ;;
        volucer-embedded-per-request-cache)                     echo "volucer-embedded" ;;
        volucer-embedded-prefork-per-request-cache)             echo "volucer-embedded-prefork" ;;
        fpm-cache)                  echo "fpm" ;;
        nginx-swoole-cache)         echo "nginx-swoole" ;;
        *)                          echo "$1" ;;
    esac
}

# The directory a Volucer cache arm stores its files in for one cell, unless the arm
# is a `*-cache-memory` twin. Wiped before every start, the same way the nginx cache
# arms wipe `$NGX/cache` before every start.
cache_disk_path_for() { # arm workers mode [children]
    local slug="$1-$2-$3"
    [ -n "${4:-}" ] && slug="$slug-ch$4"
    printf '%s/%s\n' "$CACHE_ROOT" "$slug"
}

cache_driver_for() { # arm
    case "$1" in
        *-cache-memory) echo "memory" ;;
        *)              echo "disk" ;;
    esac
}

php_processes() { # arm workers children
    case "$1" in
        volucer-prefork|volucer-prefork-cache|volucer-prefork-cache-memory)
            # `children = 0` and `1` both mean one process per socket, and the pool
            # maps them to PHP_FCGI_CHILDREN=0 for that reason; anything above adds
            # one master plus `children` per socket.
            if [ "${3:-0}" -gt 1 ]; then
                echo $(( $2 * $3 + $2 ))
            else
                echo $(( $2 ))
            fi
            ;;
        volucer-fastcgi) echo $(( $2 )) ;;
        volucer-attach|volucer-attach-cache|volucer-attach-cache-memory) echo $(( $2 + 1 )) ;;
        # Swoole upstream arms: volucer starts ONE origin process that itself forks
        # N Swoole workers. Both sides are PHP, so the count is N.
        swoole-upstream|swoole-upstream-cache|swoole-upstream-cache-memory) echo $(( $2 )) ;;
        # nginx in front of Swoole BASE: `workers` is the Swoole worker count;
        # nginx's own workers are the separate NGINX_WORKERS, as on `fpm`.
        nginx-swoole|nginx-swoole-cache) echo $(( $2 )) ;;
        # The embedded interpreter is one process with `lanes` interpreter threads;
        # the count that matters for the cap is the lanes.
        volucer-embedded|volucer-embedded-cache|volucer-embedded-per-request|volucer-embedded-per-request-cache) echo $(( $2 )) ;;
        # embedded_prefork forks `processes` workers (each one NTS interpreter); the
        # manager holds the warm engine image and is one more process.
        volucer-embedded-prefork|volucer-embedded-prefork-cache|volucer-embedded-prefork-per-request|volucer-embedded-prefork-per-request-cache) echo $(( $2 + 1 )) ;;
        # ePHPm is one process with `concurrency` PHP threads in either mode.
        ephpm-per-request|ephpm-worker) echo $(( $2 )) ;;
        *)               echo $(( $2 )) ;;
    esac
}

# Wait for a unix socket the measured server only *dials*.
#
# `attach` is the one arm where the server under test is not the first process
# started: volucer only dials, so if it starts first its pool fails on a missing
# socket and the cell is recorded as "attach does not work" rather than as "the
# harness started the two sides in the wrong order". Existence is enough here and
# connecting would not be: an extra connect is an extra connection for the
# supervisor to fork a child for, which is a probe that perturbs the thing it
# measures. `wait_ready` is what proves the pair actually serves.
wait_socket() { # path
    for _ in $(seq 1 240); do
        [ -S "$1" ] && return 0
        sleep 0.25
    done
    return 1
}

# ---------------------------------------------------------------------------
# Config generation. Every parameter of the matrix is a placeholder here, and the
# reason for each setting sits with the value.
# ---------------------------------------------------------------------------

# The `[server] threads` line every volucer config carries when SERVER_THREADS
# is set, and nothing at all when it is not. Unset leaves every config as it was
# before the knob existed, which is what keeps it off the default path.
#
# The knob exists because the default can oversubscribe the host: Volucer's
# HTTP runtime defaults to `available_parallelism()` threads, and the `attach`
# / `worker` arms put one PHP process per `workers` on the same cores. On a
# 12-core rig with 12 attach workers, `threads = 4` measured ~25-28 % more rps
# than the default and ~5 % less CPU per request — but at 48 workers it was
# slower, so it is a measurement to make per arm, not a constant.
# Emitted directly after `default_backend = "app"`, so it renders as a new line
# when set and as nothing at all when unset.
server_threads_line() {
    [ -n "$SERVER_THREADS" ] && printf '\nthreads = %s' "$SERVER_THREADS"
    return 0
}

# The `[server.tls]` table every volucer config carries when TLS=on.
#
# Its presence is what turns TLS on: the listener keeps its `http =` line and
# TLS wraps it (tested — `https =` alone is refused for an `upstream` backend
# because no cleartext `http` listener would remain to reach the origin over;
# `http =` plus `[server.tls]` serves HTTPS on that port and nothing cleartext).
server_tls_block() {
    [ "$TLS" = "on" ] || return 0
    printf '\n[server.tls]\ncertificate = "%s"\nkey = "%s"\n' "$TLS_CERT" "$TLS_KEY"
}

cfg_volucer_worker() { # file port workers mode
    cat > "$1" <<EOF
# volucer + resident worker: warm model, pipe transport.
[server]
default_backend = "app"$(server_threads_line)

http = "$SERVER_BIND:$2"
document_root = "$ROOT/public"$(server_tls_block)

# Off, so this arm consults no document root: every other arm here runs PHP for
# every request, including one for a file that exists.
[server.static_files]
enabled = false

[backends.app]
kind = "worker"
command = "$CFG/php-worker-$4 $ROOT/worker.php"
workers = $3
working_dir = "$ROOT"
max_requests = 0
EOF
}

cfg_volucer_cgi() { # file port workers mode
    cat > "$1" <<EOF
# volucer + spawn_cgi: the cold CGI SAPI reset php-fpm performs, in a pool volucer
# supervises, over the unix-socket transport.
[server]
default_backend = "cgi"$(server_threads_line)

http = "$SERVER_BIND:$2"
document_root = "$ROOT/public"$(server_tls_block)

[server.static_files]
enabled = false

[backends.cgi]
kind = "spawn_cgi"
binary = "$CFG/php-cgi-$4"
workers = $3
socket = "unix:$SOCK/cgi"
max_requests = 0
EOF
}

cfg_volucer_unix() { # file port workers mode
    cat > "$1" <<EOF
# volucer + resident worker over a unix socket: the same warm process model as
# volucer-worker, with the address changed and nothing else. \`transport\` keeps its
# existing meaning ("not a pipe"); \`socket\` is what decides *where* the worker
# listens, and it is a PREFIX — slot i binds <prefix>.<i>.sock, which is what keeps
# each slot recyclable and individually readable.
[server]
default_backend = "app"$(server_threads_line)

http = "$SERVER_BIND:$2"
document_root = "$ROOT/public"$(server_tls_block)

[server.static_files]
enabled = false

[backends.app]
kind = "worker"
command = "$CFG/php-worker-$4 $ROOT/worker.php"
workers = $3
transport = "socket"
socket = "unix:$SOCK/worker"
working_dir = "$ROOT"
max_requests = 0
EOF
}

cfg_volucer_tcp() { # file port workers mode
    cat > "$1" <<EOF
# volucer + resident worker over a LOOPBACK TCP PORT: the portable warm arm.
#
# This is the only warm volucer arm that does not need unix sockets, so it is the
# one that also runs on Windows. \`transport = "socket"\` selects the socket
# transport and the ABSENCE of a \`socket\` key is what makes it a loopback port:
# the key takes a unix socket path prefix, so writing an address there is a
# startup error ("the loopback transport picks its own ephemeral port"). The
# server binds an ephemeral port per slot and hands the worker the address, so
# nothing here names a port and two slots can never collide.
#
# It is deliberately NOT \`transport = "pipe"\`, which is the faster default on
# Linux: this arm exists to measure the transport a Windows deployment gets, and
# on Windows the default is already \`socket\` for a measured reason (~8 ms vs
# ~0.09 ms median for a blocking read on a pipe, PHP's stream layer).
[server]
default_backend = "app"$(server_threads_line)

http = "$SERVER_BIND:$2"
document_root = "$ROOT/public"$(server_tls_block)

[server.static_files]
enabled = false

[backends.app]
kind = "worker"
command = "$CFG/php-worker-$4 $ROOT/worker.php"
workers = $3
transport = "socket"
working_dir = "$ROOT"
max_requests = 0
EOF
}

cfg_volucer_attach() { # file port workers mode
    cat > "$1" <<EOF
# volucer + attach: volucer starts no PHP and dials a relay that a prefork
# supervisor listens on. The supervisor boots the application once and forks, so
# the interpreter and the OPcache segment exist once for the whole pool — the
# memory model, measured, not the process count.
#
# \`workers\` is the number of connections volucer dials and has no default: a
# supervisor has already forked a specific number, and a connection count that
# differs is either idle children or requests queued behind a child that is not
# there. The harness therefore passes the same $3 to both sides.
[server]
default_backend = "app"$(server_threads_line)

http = "$SERVER_BIND:$2"
document_root = "$ROOT/public"$(server_tls_block)

[server.static_files]
enabled = false

[backends.app]
kind = "attach"
relay = "unix:$SOCK/relay"
workers = $3
EOF
}

# The `[server.cache]` table every cache arm shares: one pool, one catch-all
# rule, and the bypass header the client sends on CACHE_MISS_PERCENT% of requests.
#
# The mixture is controlled by the bypass header, not by the TTL. Measured, a
# 200 ms TTL at benchmark rates serves ~99.9% hits (709k requests -> 21
# revalidated) because an entry lives many thousands of requests, so TTL-driven
# expiry cannot hold a meaningful origin share. The bypass table makes the share
# exact: a bypassed request skips lookup and fill (no hit, no miss, no collapse
# wait) and goes straight to the backend, and the cached entry is left untouched
# and still fresh for the next request.
cache_config_block() { # ttl [disk_path] [scope]
    local ttl="$1" disk_path="${2:-}" scope="${3:-}"
    echo "[server.cache]"
    echo "enabled = true"
    if [ -n "$scope" ]; then
        echo "scope = \"$scope\""
    fi
    if [ -n "$disk_path" ]; then
        echo "driver = \"disk\""
        echo "path = \"$disk_path\""
    else
        echo "driver = \"memory\""
    fi
    echo "max_bytes = \"64MiB\""
    echo "max_object_bytes = \"1MiB\""
    echo "diagnostic = false"
    echo
    if [ "$CACHE_MISS_PERCENT" -gt 0 ]; then
        echo "[server.cache.bypass]"
        echo "headers_present = [\"$CACHE_BYPASS_HEADER\"]"
        echo
    fi
    echo "[[server.cache.rules]]"
    echo "name = \"bench-all\""
    echo "description = \"Every benchmark route, cached; the client bypasses $CACHE_MISS_PERCENT%\""
    echo "paths = [\"/*\"]"
    echo "ttl = \"$ttl\""
    echo "respect_origin_headers = false"
}

# `attach` with `[server.cache]` in front of it: the same backend, the same
# supervisor, the same workers — one table added.
cfg_volucer_attach_cache() { # file port workers mode ttl [disk_path]
    local ttl="${5:-$CACHE_TTL}" disk_path="${6:-}"
    cat > "$1" <<EOF
# volucer + attach, behind \`[server.cache]\`: the cache arm's baseline.
[server]
default_backend = "app"$(server_threads_line)

http = "$SERVER_BIND:$2"
document_root = "$ROOT/public"$(server_tls_block)

[server.static_files]
enabled = false

[backends.app]
kind = "attach"
relay = "unix:$SOCK/relay"
workers = $3

$(cache_config_block "$ttl" "$disk_path")
EOF
}

# `prefork` with `[server.cache]` in front of it: the same `spawn_cgi` pool, one
# table added. The pool is the expensive origin here (a cold CGI reset per
# request), so it is where the cache has the most to save.
cfg_volucer_prefork_cache() { # file port workers mode children ttl [disk_path]
    local ttl="${6:-$CACHE_TTL}" disk_path="${7:-}"
    cat > "$1" <<EOF
# volucer + spawn_cgi with \`children\`, behind \`[server.cache]\`.
[server]
default_backend = "cgi"$(server_threads_line)

http = "$SERVER_BIND:$2"
document_root = "$ROOT/public"$(server_tls_block)

[server.static_files]
enabled = false

[backends.cgi]
kind = "spawn_cgi"
binary = "$CFG/php-cgi-$4"
workers = $3
children = $5
socket = "unix:$SOCK/cgi-prefork"
max_requests = 0

$(cache_config_block "$ttl" "$disk_path")
EOF
}

# `swoole-upstream`: volucer `upstream` in front of a standalone Swoole BASE
# server running the same application.
#
# This is the complete configuration the earlier Swoole arms were a control for:
# Swoole on its own answers "what does that server reach", and this answers "what
# does volucer in front of it reach", which is a deployment someone can actually
# run. The origin is started by volucer's `command`, split without a shell, so
# the environment goes through `env` and every path is absolute. Swoole listens
# on loopback on its own port; the client only ever reaches volucer.
cfg_volucer_swoole_upstream() { # file port origin_port workers mode [cache|plain] [disk_path]
    local cache_mode="${6:-plain}" disk_path="${7:-}"
    local cache=""
    if [ "$cache_mode" = "cache" ]; then
        cache="

$(cache_config_block "$CACHE_TTL" "$disk_path")"
    fi
    cat > "$1" <<EOF
# volucer \`upstream\` -> Swoole BASE (standalone origin).
[server]
default_backend = "app"$(server_threads_line)

http = "$SERVER_BIND:$2"
document_root = "$ROOT/public"$(server_tls_block)

[server.static_files]
enabled = false

[backends.app]
kind = "upstream"
origin = "http://127.0.0.1:$3"
command = "env AZERA_SWOOLE_HOST=127.0.0.1 AZERA_SWOOLE_PORT=$3 AZERA_SWOOLE_WORKERS=$4 AZERA_SWOOLE_MODE=base $CFG/php-swoole-$5 $ROOT/swoole-worker.php"
working_dir = "$ROOT"
ready_timeout = "30s"
request_timeout = "10s"$cache
EOF
}

# `embedded_language`: the interpreter loaded into volucer's own process, with no
# transport and no second process — the `mod_php` shape. `lanes` is the
# concurrency ceiling (one interpreter thread per lane), and `mode = "worker"`
# makes the entrypoint boot once per lane and loop, so the warm model matches
# `attach`/`worker`: the boot is paid once per lane, not per request.
#
# `mode = "per_request"` is the same engine with PHP's whole request lifecycle
# run for every HTTP request: the script comes from the request's
# `SCRIPT_FILENAME` (the front controller `index.php` under `document_root`), so
# `entrypoint` must not be set and `embedded-worker.php` never runs. The cold
# lifecycle the `fpm` and `spawn_cgi` arms pay per request is paid here too —
# inside the server process, with no socket hop.
#
# The per-request `opcache=off` mode is written into the `ini` block, because
# there is no wrapper process to pass `-d` to — the engine is started with these
# lines and never sees an ini change afterwards. `opcache.enable=1` is the
# *system* directive here (embed SAPI), not the CLI spelling.
cfg_volucer_embedded() { # file port workers opcache_mode [cache|plain] [disk_path] [worker|per_request]
    local cache_mode="${5:-plain}" disk_path="${6:-}" serve_mode="${7:-worker}"
    local mode_block
    if [ "$serve_mode" = "per_request" ]; then
        mode_block='mode = "per_request"'
    else
        mode_block="mode = \"worker\"
entrypoint = \"$ROOT/embedded-worker.php\""
    fi
    local oc jit_ini ini_log
    oc=$([ "$4" = "on" ] && echo 1 || echo 0)
    if [ "$4" = "on" ]; then
        # The same mode the NTS arms get from the host's conf.d (`99-jit.ini`
        # sets tracing). It has to be written here because the engine is started
        # with this ini string and never reads the host's scan dir.
        jit_ini="opcache.jit=tracing
opcache.jit_buffer_size=64M"
    else
        jit_ini="opcache.jit=disable"
    fi
    # The mode probe's `error_log()` line lands here, not in the server's stderr:
    # the embed SAPI routes log lines into the per-request buffer, and `error_log`
    # in the ini block is the one sink the worker can write to.
    ini_log="$LOG/$(basename "${1%.toml}")-ini.log"
    rm -f "$ini_log"
    local cache=""
    if [ "$cache_mode" = "cache" ]; then
        cache="

$(cache_config_block "$CACHE_TTL" "$disk_path")"
    fi
    cat > "$1" <<EOF
# volucer \`embedded_language\`: the interpreter inside volucer's process, no hop.
[server]
default_backend = "app"$(server_threads_line)

http = "$SERVER_BIND:$2"
document_root = "$ROOT/public"$(server_tls_block)

[server.static_files]
enabled = false

[backends.app]
kind = "embedded_language"
module = "$EMBEDDED_MODULE"
request_timeout = "30s"
lanes = $3
$mode_block

ini = '''
opcache.enable=$oc
opcache.validate_timestamps=0
$jit_ini
memory_limit=512M
date.timezone=UTC
display_errors=0
error_log=$ini_log
'''$cache
EOF
}

# `embedded_prefork`: an NTS interpreter started once in a manager, forked into
# `processes` workers, each serving HTTP itself in a current-thread runtime.
# There is no `lanes` key on this kind — concurrency is `processes`, and writing
# `lanes` is refused rather than ignored.
#
# `processes` is the number of forked workers; the supervisor and the manager are
# two more processes. The module is the NTS build, on its own path, because the
# loader refuses a thread-safe module by name.
#
# The `ini` block is the only php.ini the engine sees, exactly as for
# `embedded_language`, so the JIT mode is written here and read back by
# `assert_mode_live` from the same per-cell log sink.
#
# `mode = "per_request"` runs a full PHP request lifecycle per HTTP request in
# each forked worker (the script resolved through the front controller), with no
# `entrypoint`; see `cfg_volucer_embedded` for the same mode on the ZTS engine.
cfg_volucer_embedded_prefork() { # file port workers opcache_mode [cache|plain] [disk_path] [worker|per_request]
    local cache_mode="${5:-plain}" disk_path="${6:-}" serve_mode="${7:-worker}"
    local mode_block
    if [ "$serve_mode" = "per_request" ]; then
        mode_block='mode = "per_request"'
    else
        mode_block="mode = \"worker\"
entrypoint = \"$ROOT/embedded-worker.php\""
    fi
    local oc jit_ini ini_log
    oc=$([ "$4" = "on" ] && echo 1 || echo 0)
    if [ "$4" = "on" ]; then
        jit_ini="opcache.jit=tracing
opcache.jit_buffer_size=64M"
    else
        jit_ini="opcache.jit=disable"
    fi
    ini_log="$LOG/$(basename "${1%.toml}")-ini.log"
    rm -f "$ini_log"
    local cache=""
    if [ "$cache_mode" = "cache" ]; then
        # `scope` is left at its default (`worker`: one cache per worker process); `disk_path`
        # selects the disk driver on a per-cell directory, like every other cache arm.
        cache="

$(cache_config_block "$CACHE_TTL" "$disk_path")"
    fi
    cat > "$1" <<EOF
# volucer \`embedded_prefork\`: NTS interpreter, forked workers, no hop.
#
# \`[server] threads\` is deliberately NOT written here: the front-end is one
# current-thread runtime per forked worker, not a thread pool, so the key would
# be a no-op and the row's \`workers\` column already is the concurrency.
[server]
default_backend = "app"

http = "$SERVER_BIND:$2"
document_root = "$ROOT/public"$(server_tls_block)

[server.static_files]
enabled = false

[backends.app]
kind = "embedded_prefork"
module = "$EMBEDDED_PREFORK_MODULE"
request_timeout = "30s"
processes = $3
$mode_block

ini = '''
opcache.enable=$oc
opcache.validate_timestamps=0
$jit_ini
memory_limit=512M
date.timezone=UTC
display_errors=0
error_log=$ini_log
'''$cache
EOF
}

# The `[server.tls]` table ePHPm carries when TLS=on. Same certificate as every
# other arm (the harness generates one per run); the key names are ePHPm's
# (`cert`/`key`, not `certificate`/`key`).
ephpm_tls_block() {
    [ "$TLS" = "on" ] || return 0
    printf '\n[server.tls]\ncert = "%s"\nkey = "%s"\n' "$TLS_CERT" "$TLS_KEY"
}

# The `[php]` block ePHPm's arms share, in either mode.
#
# `concurrency` is the PHP thread count (the row's `workers` column).
# `opcache.enable` is set through `ini_overrides` rather than a table key
# because it is the switch the opcache axis varies and ePHPm has no per-mode
# opcache switch; the probe reads the effective value back per cell.
#
# The segment sizes are pinned to PHP's own defaults (128 MB / 8 MB / 10000
# files) — the same values the NTS/FPM arms get from the host's php.ini and the
# embedded arms from their `ini` block — so ePHPm's serve-mode autotune (which
# would pick 512 MB / 32 MB / 20000 on this host) does not hand one arm a
# different OPcache size than every other arm in the same table.
#
# `env_allowlist` widens ePHPm's scrubbed environment by `BENCH_BARE`, because
# the other arms' SAPIs pass the harness environment through and the bare-mode
# diagnostic reads `BENCH_BARE` from `getenv()`.
cfg_ephpm_php_block() { # mode concurrency oc jit
    local mode="$1" concurrency="$2" oc="$3" jit="$4"
    cat <<EOF

[php]
mode = "$mode"
concurrency = $concurrency
memory_limit = "512M"
opcache_memory_consumption = 128
opcache_interned_strings_buffer = 8
opcache_max_accelerated_files = 10000
opcache_validate_timestamps = false
opcache_jit = "$jit"
opcache_jit_buffer_size = 64
ini_overrides = [["opcache.enable", "$oc"]]
env_allowlist = ["PATH", "TZ", "LANG", "LC_*", "BENCH_BARE"]
EOF
}

# `ephpm-per-request`: ePHPm's default mode — one PHP thread per in-flight
# request, `public/index.php` (the front controller) executed with a full
# request lifecycle each time. That is the same cold model the `fpm` arm runs,
# inside ePHPm's own process with no socket hop.
cfg_ephpm_per_request() { # file port workers opcache_mode
    local oc jit
    oc=$([ "$4" = "on" ] && echo 1 || echo 0)
    jit=$([ "$4" = "on" ] && echo tracing || echo disable)
    cat > "$1" <<EOF
# ePHPm: per-request mode, one PHP thread per request, no hop.
[server]
listen = "$SERVER_BIND:$2"
document_root = "$ROOT/public"
index_files = ["index.php"]$(ephpm_tls_block)
EOF
    cfg_ephpm_php_block per_request "$3" "$oc" "$jit" >> "$1"
}

# `ephpm-worker`: ePHPm's resident worker mode — `concurrency` workers that each
# boot `public/ephpm-worker.php` once and then loop over
# `\Ephpm\Worker\take_request()`, the same warm model as `volucer-embedded`
# (worker mode). `max_requests = 0` disables ePHPm's default 10 000-request
# recycle, matching `max_requests = 0` / `pm.max_requests = 0` on every other arm.
#
# ePHPm resolves the worker script under `document_root`, so the script lives in
# `public/` with the front controller and requires the app as `dirname(__DIR__)`.
cfg_ephpm_worker() { # file port workers opcache_mode
    local oc jit
    oc=$([ "$4" = "on" ] && echo 1 || echo 0)
    jit=$([ "$4" = "on" ] && echo tracing || echo disable)
    cat > "$1" <<EOF
# ePHPm: resident worker mode, one boot per worker, no hop.
[server]
listen = "$SERVER_BIND:$2"
document_root = "$ROOT/public"
index_files = ["index.php"]$(ephpm_tls_block)
EOF
    cfg_ephpm_php_block worker "$3" "$oc" "$jit" >> "$1"
    cat >> "$1" <<EOF

[php.worker]
script = "ephpm-worker.php"
max_requests = 0
EOF
}

cfg_volucer_prefork() { # file port workers mode children
    cat > "$1" <<EOF
# volucer + spawn_cgi with \`children\`: one listening socket per slot, and
# \`children\` php-cgi processes behind it, forked from one master that inherited
# the listening descriptor and the OPcache segment. This is the only shape that
# serves more than one request at a time out of a cold slot without paying a
# second interpreter and a second OPcache.
#
# \`children\` counts children, not processes: php-cgi forks them *in addition to
# itself*, and the pool maps 0 and 1 to PHP_FCGI_CHILDREN=0 so that 1 means one
# process rather than a hidden second one.
[server]
default_backend = "cgi"$(server_threads_line)

http = "$SERVER_BIND:$2"
document_root = "$ROOT/public"$(server_tls_block)

[server.static_files]
enabled = false

[backends.cgi]
kind = "spawn_cgi"
binary = "$CFG/php-cgi-$4"
workers = $3
children = $5
socket = "unix:$SOCK/cgi-prefork"
max_requests = 0
EOF
}

cfg_rr() { # file port workers mode
    local scan=""
    [ -n "$INI_SCAN_DIR" ] && scan="env PHP_INI_SCAN_DIR=$INI_SCAN_DIR "
    # RoadRunner v3 serves HTTPS from an `ssl:` table with its OWN address (an
    # `address:` inside `ssl` defaults to `:443` and needs root). With TLS on,
    # the plain `address:` is dropped rather than left listening: an arm that
    # still answered cleartext on another port would be two listeners for one
    # measurement. `redirect: false` because there is no plain listener to
    # redirect from.
    local rr_http
    if [ "$TLS" = "on" ]; then
        rr_http="  ssl:
    address: \"$SERVER_BIND:$2\"
    cert: $TLS_CERT
    key: $TLS_KEY
    redirect: false"
    else
        rr_http="  address: \"$SERVER_BIND:$2\""
    fi
    cat > "$1" <<EOF
version: "3"

server:
  command: "${scan}$CFG/php-worker-$4 $ROOT/roadrunner-worker.php"
  relay: pipes

http:
$rr_http
  pool:
    num_workers: $3
    max_jobs: 0

logs:
  mode: production
  level: warn
EOF
}

cfg_franken() { # file port workers mode
    local oc jit; oc=$([ "$4" = "on" ] && echo 1 || echo 0)
    jit=$([ "$4" = "on" ] && echo tracing || echo disable)
    # `https://` and an explicit `tls` pair when TLS is on. `auto_https
    # disable_redirects` is required: Caddy otherwise also opens :80 for an
    # HTTP->HTTPS redirect, which cannot bind as this user and fails the whole
    # site. The catch-all `https://:$port` site (no hostname) is what lets wrk
    # dial the IP directly; with a named site Caddy only listens for that SNI.
    local franken_site franken_tls=""
    if [ "$TLS" = "on" ]; then
        franken_site="https://:$2"
        franken_tls="
	auto_https disable_redirects"
    else
        franken_site="http://:$2"
    fi
    cat > "$1" <<EOF
{
	admin off$franken_tls

	frankenphp {
		num_threads 1
		max_requests 0

		php_ini memory_limit 512M
		php_ini opcache.enable $oc
		php_ini opcache.validate_timestamps 0
		php_ini opcache.jit $jit
		php_ini opcache.jit_buffer_size 64M
		php_ini display_errors Off
		php_ini date.timezone UTC
	}
}

$franken_site {
	bind $SERVER_BIND$([ "$TLS" = "on" ] && printf '\n\ttls %s %s' "$TLS_CERT" "$TLS_KEY")
	root * $ROOT/public

	# No encode, no file_server: the other arms run PHP for every request.
	php_server {
		worker {
			file $ROOT/frankenphp-worker.php
			num $3
			# Without \`match\`, php_server serves the worker only for .php paths and
			# every other path silently takes the COLD handler - a correct 200 from
			# a server wearing the warm arm's name.
			match /*
		}
	}
}
EOF
}

cfg_fpm() { # file workers mode socket [tag]
    # `tag` separates the log files per arm, kept for callers that may run more
    # than one pool beside this one.
    local tag="${5:-fpm}"
    # opcache is a zend_extension whose enable flag is read at STARTUP. Measured on
    # this host, `php_admin_flag[opcache.enable] = 0` in the pool sets ini_get() to
    # '0' while opcache stays ACTIVE (it is applied after the extension has already
    # decided), so the pool cannot express the OFF mode. The mode is therefore
    # passed to the php-fpm master as `-d`, which the children inherit — verified
    # through a request, per cell, by assert_mode_live.
    #
    # `clear_env` defaults to yes, which starts every worker with an EMPTY
    # environment. That is invisible until something depends on an inherited
    # variable: `BENCH_BARE` would then reach the volucer arms and not the fpm
    # ones, so half the run would be bare and half framed while every row claimed
    # the same configuration. Only the variables a run actually sets are passed
    # through, so this does not leak the whole shell into the pool.
    local env_pass="" name value
    for name in BENCH_BARE; do
        value="$(printenv "$name" 2>/dev/null || true)"
        if [ -n "$value" ]; then
            env_pass="$env_pass
env[$name] = $value"
        fi
    done
    local FPM_ENV_PASS="clear_env = no$env_pass"
    cat > "$1" <<EOF
; php-fpm started directly (-y -F): no systemd service, no pool.d, no sudo, so the
; host's own pools are never restarted by this matrix.
[global]
daemonize = no
error_log = $LOG/$tag-error.log

[bench]
listen = $4
pm = static
pm.max_children = $2
pm.max_requests = 0

catch_workers_output = yes
php_admin_value[error_log] = $LOG/$tag-worker-error.log
php_admin_flag[log_errors] = on

php_admin_value[memory_limit] = 512M
php_admin_value[date.timezone] = UTC
${FPM_ENV_PASS}
EOF
}

cfg_nginx() { # file port socket [cache_dir]
    local cache_dir="${4:-}" cache_path="" cache_location=""
    local nginx_tls="" listen_ssl=""
    if [ "$TLS" = "on" ]; then
        nginx_tls="
    ssl_certificate $TLS_CERT;
    ssl_certificate_key $TLS_KEY;
    ssl_protocols TLSv1.2 TLSv1.3;"
        listen_ssl=" ssl"
    fi
    if [ -n "$cache_dir" ]; then
        cache_path="    fastcgi_cache_path $cache_dir levels=1:2 keys_zone=bench:64m max_size=64m inactive=10m;"
        cache_location="
            fastcgi_cache bench;
            fastcgi_cache_key \"\$scheme\$request_method\$host\$request_uri\";
            fastcgi_cache_valid 200 $NGINX_CACHE_TTL;
            fastcgi_cache_bypass \$http_x_bench_cache_bypass;
            fastcgi_no_cache \$http_x_bench_cache_bypass;"
    fi
    cat > "$1" <<EOF
# A private nginx instance (-p/-c), not the host's: this matrix restarts the FPM
# arm eight times and must not reload a server that is serving something else.
daemon off;
# The front end's own parallelism, and it is NOT a detail when this arm is
# compared with a volucer one. nginx serving FastCGI is an event loop per worker;
# volucer is one thread group. Leaving nginx at 4 while volucer runs 12 compares
# 4 event loops against 12 and calls the result "nginx vs volucer", which is the
# mistake this knob exists to prevent.
#
# Default kept at 4 because that is what every published table was measured with,
# and changing it silently would make those incomparable. Override it to match the
# front-end under test:
#   NGINX_WORKERS=12   matched against volucer's thread count
#   NGINX_WORKERS=auto one per logical CPU
worker_processes $NGINX_WORKERS;
error_log $NGX/error.log warn;
pid $NGX/nginx.pid;

events { worker_connections 4096; }

http {
    access_log off;

    client_body_temp_path $NGX/tmp/client;
    proxy_temp_path       $NGX/tmp/proxy;
    fastcgi_temp_path     $NGX/tmp/fastcgi;
    uwsgi_temp_path       $NGX/tmp/uwsgi;
    scgi_temp_path        $NGX/tmp/scgi;

    fastcgi_read_timeout 30s;
    fastcgi_send_timeout 30s;
$cache_path$nginx_tls

    server {
        listen $SERVER_BIND:$2$listen_ssl;
        server_name bench.local;
        root $ROOT/public;

        # Everything to the front controller, including a path that names a file:
        # the other arms route everything through the application too.
        location / {
            # An absolute path: with \`-p \$NGX\` the prefix is the run directory, so a
            # bare \`include fastcgi_params\` would look inside it and fail.
            include /etc/nginx/fastcgi_params;
            fastcgi_pass unix:$3;
            fastcgi_param SCRIPT_FILENAME $ROOT/public/index.php;
            fastcgi_param REQUEST_URI \$request_uri;
            fastcgi_param DOCUMENT_ROOT $ROOT/public;$cache_location
        }

        # Diagnostic only: the pool's EFFECTIVE ini, read by a request rather than
        # trusted from the file. \`php_admin_flag[opcache.enable]\` is the value this
        # matrix claims to vary, so it is proved per cell.
        location = /.bench-ini-probe.php {
            include /etc/nginx/fastcgi_params;
            fastcgi_pass unix:$3;
            fastcgi_param SCRIPT_FILENAME $ROOT/public/.bench-ini-probe.php;
        }
    }
}
EOF
}

cfg_nginx_swoole() { # file port origin_port workers mode [cache|plain]
    local cache_mode="${6:-plain}" cache_path="" cache_location=""
    local nginx_tls="" listen_ssl=""
    if [ "$TLS" = "on" ]; then
        nginx_tls="
    ssl_certificate $TLS_CERT;
    ssl_certificate_key $TLS_KEY;
    ssl_protocols TLSv1.2 TLSv1.3;"
        listen_ssl=" ssl"
    fi
    if [ "$cache_mode" = "cache" ]; then
        cache_path="    proxy_cache_path $NGX/cache-ns levels=1:2 keys_zone=bench:64m max_size=64m inactive=10m;"
        cache_location="
            proxy_cache bench;
            proxy_cache_key \"\$scheme\$request_method\$host\$request_uri\";
            proxy_cache_valid 200 $NGINX_CACHE_TTL;
            proxy_cache_bypass \$http_x_bench_cache_bypass;
            proxy_no_cache \$http_x_bench_cache_bypass;"
    fi
    cat > "$1" <<EOF
# A private nginx instance in front of Swoole BASE. Same nginx front as the
# fpm/fpm-cache arms, with proxy_pass instead of fastcgi_pass.
daemon off;
worker_processes $NGINX_WORKERS;
error_log $NGX/error.log warn;
pid $NGX/nginx.pid;

events { worker_connections 4096; }

http {
    access_log off;

    client_body_temp_path $NGX/tmp/client;
    proxy_temp_path       $NGX/tmp/proxy;
    fastcgi_temp_path     $NGX/tmp/fastcgi;
    uwsgi_temp_path       $NGX/tmp/uwsgi;
    scgi_temp_path        $NGX/tmp/scgi;

    proxy_http_version 1.1;
    proxy_set_header Host \$host;
    proxy_set_header Connection "";
    proxy_read_timeout 30s;
$cache_path$nginx_tls

    upstream swoole_origin {
        server 127.0.0.1:$3;
        keepalive 64;
    }

    server {
        listen $SERVER_BIND:$2$listen_ssl;
        server_name bench.local;
        root $ROOT/public;

        location / {
            proxy_pass http://swoole_origin;
            proxy_set_header Host \$host;
            proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;$cache_location
        }
    }
}
EOF
}

# ---------------------------------------------------------------------------
# Per-arm start. Each records the pids it started in ROOTS.
# ---------------------------------------------------------------------------
start_arm() { # arm workers mode
    local arm="$1" n="$2" mode="$3"
    ROOTS=()
    case "$arm" in
        volucer-worker)
            cfg_volucer_worker "$CFG/$arm-$n-$mode.toml" "$PORT_W" "$n" "$mode"
            start_bg "$LOG/$arm-$n-$mode.log" "$BIN" serve -c "$CFG/$arm-$n-$mode.toml"
            ;;
        volucer-fastcgi)
            cfg_volucer_cgi "$CFG/$arm-$n-$mode.toml" "$PORT_T" "$n" "$mode"
            start_bg "$LOG/$arm-$n-$mode.log" "$BIN" serve -c "$CFG/$arm-$n-$mode.toml"
            ;;
        volucer-unix)
            cfg_volucer_unix "$CFG/$arm-$n-$mode.toml" "$PORT_U" "$n" "$mode"
            start_bg "$LOG/$arm-$n-$mode.log" "$BIN" serve -c "$CFG/$arm-$n-$mode.toml"
            ;;
        volucer-tcp)
            cfg_volucer_tcp "$CFG/$arm-$n-$mode.toml" "$PORT_Q" "$n" "$mode"
            start_bg "$LOG/$arm-$n-$mode.log" "$BIN" serve -c "$CFG/$arm-$n-$mode.toml"
            ;;
        volucer-attach)
            rm -f "$SOCK/relay"
            cfg_volucer_attach "$CFG/$arm-$n-$mode.toml" "$PORT_A" "$n" "$mode"
            # The supervisor first, because volucer only dials: starting it second
            # would make the pool's boot fail on a socket that is not there yet,
            # which looks like an attach bug and is an ordering bug in the harness.
            #
            # `workers` is the number of connections volucer dials, and the
            # supervisor forks one child per connection it accepts, so the two
            # sides agree by construction — no second number to keep in sync. The
            # supervisor creates the listener before it serves, which is what
            # wait_socket below proves rather than assumes.
            start_bg "$LOG/$arm-$n-$mode-supervisor.log" \
                "$CFG/php-worker-$mode" "$ROOT/worker.php" --prefork "unix:$SOCK/relay"
            if ! wait_socket "$SOCK/relay"; then
                echo "  $arm: the supervisor never created $SOCK/relay" | tee -a "$META" >&2
                tail -4 "$LOG/$arm-$n-$mode-supervisor.log" 2>/dev/null | sed 's/^/    /' >&2
                return 1
            fi
            start_bg "$LOG/$arm-$n-$mode.log" "$BIN" serve -c "$CFG/$arm-$n-$mode.toml"
            ;;
        volucer-prefork)
            cfg_volucer_prefork "$CFG/$arm-$n-$mode.toml" "$PORT_P" "$n" "$mode" "$(recorded_children "${CHILDREN:-0}")"
            start_bg "$LOG/$arm-$n-$mode.log" "$BIN" serve -c "$CFG/$arm-$n-$mode.toml"
            ;;
        volucer-embedded)
            cfg_volucer_embedded "$CFG/$arm-$n-$mode.toml" "$PORT_E" "$n" "$mode"
            start_bg "$LOG/$arm-$n-$mode.log" "$BIN" serve -c "$CFG/$arm-$n-$mode.toml"
            ;;
        volucer-embedded-cache)
            local disk_path; disk_path="$(cache_disk_path_for "$arm" "$n" "$mode")"
            rm -rf "$disk_path"
            cfg_volucer_embedded "$CFG/$arm-$n-$mode.toml" "$PORT_EC" "$n" "$mode" cache "$disk_path"
            start_bg "$LOG/$arm-$n-$mode.log" "$BIN" serve -c "$CFG/$arm-$n-$mode.toml"
            ;;
        volucer-embedded-prefork)
            cfg_volucer_embedded_prefork "$CFG/$arm-$n-$mode.toml" "$PORT_EP" "$n" "$mode"
            start_bg "$LOG/$arm-$n-$mode.log" "$BIN" serve -c "$CFG/$arm-$n-$mode.toml"
            ;;
        volucer-embedded-prefork-cache)
            local disk_path; disk_path="$(cache_disk_path_for "$arm" "$n" "$mode")"
            rm -rf "$disk_path"
            cfg_volucer_embedded_prefork "$CFG/$arm-$n-$mode.toml" "$PORT_EPC" "$n" "$mode" cache "$disk_path"
            start_bg "$LOG/$arm-$n-$mode.log" "$BIN" serve -c "$CFG/$arm-$n-$mode.toml"
            ;;
        volucer-embedded-per-request)
            cfg_volucer_embedded "$CFG/$arm-$n-$mode.toml" "$PORT_EPR" "$n" "$mode" plain "" per_request
            start_bg "$LOG/$arm-$n-$mode.log" "$BIN" serve -c "$CFG/$arm-$n-$mode.toml"
            ;;
        volucer-embedded-prefork-per-request)
            cfg_volucer_embedded_prefork "$CFG/$arm-$n-$mode.toml" "$PORT_EPPR" "$n" "$mode" plain "" per_request
            start_bg "$LOG/$arm-$n-$mode.log" "$BIN" serve -c "$CFG/$arm-$n-$mode.toml"
            ;;
        volucer-embedded-per-request-cache)
            local disk_path; disk_path="$(cache_disk_path_for "$arm" "$n" "$mode")"
            rm -rf "$disk_path"
            cfg_volucer_embedded "$CFG/$arm-$n-$mode.toml" "$PORT_EPRC" "$n" "$mode" cache "$disk_path" per_request
            start_bg "$LOG/$arm-$n-$mode.log" "$BIN" serve -c "$CFG/$arm-$n-$mode.toml"
            ;;
        volucer-embedded-prefork-per-request-cache)
            local disk_path; disk_path="$(cache_disk_path_for "$arm" "$n" "$mode")"
            rm -rf "$disk_path"
            cfg_volucer_embedded_prefork "$CFG/$arm-$n-$mode.toml" "$PORT_EPPRC" "$n" "$mode" cache "$disk_path" per_request
            start_bg "$LOG/$arm-$n-$mode.log" "$BIN" serve -c "$CFG/$arm-$n-$mode.toml"
            ;;
        ephpm-per-request)
            cfg_ephpm_per_request "$CFG/$arm-$n-$mode.toml" "$PORT_EM" "$n" "$mode"
            start_bg "$LOG/$arm-$n-$mode.log" "$EPHPM" serve -c "$CFG/$arm-$n-$mode.toml"
            ;;
        ephpm-worker)
            cfg_ephpm_worker "$CFG/$arm-$n-$mode.toml" "$PORT_EMW" "$n" "$mode"
            start_bg "$LOG/$arm-$n-$mode.log" "$EPHPM" serve -c "$CFG/$arm-$n-$mode.toml"
            ;;
        volucer-attach-cache|volucer-attach-cache-memory)
            local cache_port="$PORT_AC" disk_path=""
            if [ "$arm" = "volucer-attach-cache-memory" ]; then
                cache_port="$PORT_ACM"
            else
                disk_path="$(cache_disk_path_for "$arm" "$n" "$mode")"
                rm -rf "$disk_path"
            fi
            rm -f "$SOCK/relay"
            cfg_volucer_attach_cache "$CFG/$arm-$n-$mode.toml" "$cache_port" "$n" "$mode" "$CACHE_TTL" "$disk_path"
            # Same supervisor start as `volucer-attach`, from the same helper shape: the
            # cache is in front of the same fork, and starting a second copy of this
            # sequence by hand is how the non-caching arm was once left with no supervisor.
            start_bg "$LOG/$arm-$n-$mode-supervisor.log" \
                "$CFG/php-worker-$mode" "$ROOT/worker.php" --prefork "unix:$SOCK/relay"
            if ! wait_socket "$SOCK/relay"; then
                echo "  $arm: the supervisor never created $SOCK/relay" | tee -a "$META" >&2
                tail -4 "$LOG/$arm-$n-$mode-supervisor.log" 2>/dev/null | sed 's/^/    /' >&2
                return 1
            fi
            start_bg "$LOG/$arm-$n-$mode.log" "$BIN" serve -c "$CFG/$arm-$n-$mode.toml"
            ;;
        volucer-prefork-cache|volucer-prefork-cache-memory)
            local cache_port="$PORT_PC" disk_path=""
            if [ "$arm" = "volucer-prefork-cache-memory" ]; then
                cache_port="$PORT_PCM"
            else
                disk_path="$(cache_disk_path_for "$arm" "$n" "$mode" "$(recorded_children "${CHILDREN:-0}")")"
                rm -rf "$disk_path"
            fi
            cfg_volucer_prefork_cache "$CFG/$arm-$n-$mode.toml" "$cache_port" "$n" "$mode" "$(recorded_children "${CHILDREN:-0}")" "$CACHE_TTL" "$disk_path"
            start_bg "$LOG/$arm-$n-$mode.log" "$BIN" serve -c "$CFG/$arm-$n-$mode.toml"
            ;;
        swoole-upstream)
            cfg_volucer_swoole_upstream "$CFG/$arm-$n-$mode.toml" "$PORT_SU" "$PORT_SUO" "$n" "$mode"
            start_bg "$LOG/$arm-$n-$mode.log" "$BIN" serve -c "$CFG/$arm-$n-$mode.toml"
            ;;
        swoole-upstream-cache|swoole-upstream-cache-memory)
            local cache_port="$PORT_SC" origin_port="$PORT_SCO" disk_path=""
            if [ "$arm" = "swoole-upstream-cache-memory" ]; then
                cache_port="$PORT_SCM" origin_port="$PORT_SCOM"
            else
                disk_path="$(cache_disk_path_for "$arm" "$n" "$mode")"
                rm -rf "$disk_path"
            fi
            cfg_volucer_swoole_upstream "$CFG/$arm-$n-$mode.toml" "$cache_port" "$origin_port" "$n" "$mode" cache "$disk_path"
            start_bg "$LOG/$arm-$n-$mode.log" "$BIN" serve -c "$CFG/$arm-$n-$mode.toml"
            ;;
        rr)
            cfg_rr "$CFG/$arm-$n-$mode.yaml" "$PORT_R" "$n" "$mode"
            # RoadRunner resolves the worker command relative to its CWD.
            ( cd "$ROOT" && exec "$RR" serve -c "$CFG/$arm-$n-$mode.yaml" ) \
                >>"$LOG/$arm-$n-$mode.log" 2>&1 &
            ROOTS+=("$!")
            ;;
        frankenphp)
            cfg_franken "$CFG/$arm-$n-$mode.caddyfile" "$PORT_Z" "$n" "$mode"
            start_bg "$LOG/$arm-$n-$mode.log" "$FP" run \
                --config "$CFG/$arm-$n-$mode.caddyfile" --adapter caddyfile
            ;;
        fpm)
            rm -f "$SOCK/fpm.sock"
            cfg_fpm "$CFG/$arm-$n-$mode.conf" "$n" "$mode" "$SOCK/fpm.sock"
            cfg_nginx "$CFG/nginx-$n-$mode.conf" "$PORT_F" "$SOCK/fpm.sock"
            # See cfg_fpm: the opcache mode has to reach the master, not the pool.
            local oc; oc=$([ "$mode" = "on" ] && echo 1 || echo 0)
            # `env` (not a bare assignment) because start_bg runs this in the
            # background and the scan dir must apply to the master itself.
            local env_scan=()
            [ -n "$INI_SCAN_DIR" ] && env_scan=(env "PHP_INI_SCAN_DIR=$INI_SCAN_DIR")
            start_bg "$LOG/$arm-$n-$mode-fpm.log" "${env_scan[@]}" "$PHP_FPM" \
                -y "$CFG/$arm-$n-$mode.conf" -F \
                -d opcache.enable="$oc" -d opcache.validate_timestamps=0
            # nginx may start before the socket exists; it fails per request until
            # then, and wait_ready below is what proves the pair works.
            start_bg "$LOG/$arm-$n-$mode-nginx.log" "$NGINX" -p "$NGX" -c "$CFG/nginx-$n-$mode.conf"
            ;;
        fpm-cache)
            rm -f "$SOCK/fpm.sock"
            rm -rf "$NGX/cache"
            mkdir -p "$NGX/cache"
            cfg_fpm "$CFG/$arm-$n-$mode.conf" "$n" "$mode" "$SOCK/fpm.sock" "$arm"
            cfg_nginx "$CFG/nginx-$arm-$n-$mode.conf" "$PORT_FC" "$SOCK/fpm.sock" "$NGX/cache"
            local oc; oc=$([ "$mode" = "on" ] && echo 1 || echo 0)
            local env_scan=()
            [ -n "$INI_SCAN_DIR" ] && env_scan=(env "PHP_INI_SCAN_DIR=$INI_SCAN_DIR")
            start_bg "$LOG/$arm-$n-$mode-fpm.log" "${env_scan[@]}" "$PHP_FPM" \
                -y "$CFG/$arm-$n-$mode.conf" -F \
                -d opcache.enable="$oc" -d opcache.validate_timestamps=0
            start_bg "$LOG/$arm-$n-$mode-nginx.log" "$NGINX" -p "$NGX" -c "$CFG/nginx-$arm-$n-$mode.conf"
            ;;
        nginx-swoole|nginx-swoole-cache)
            local origin_port cache_mode="plain"
            if [ "$arm" = "nginx-swoole-cache" ]; then
                origin_port="$PORT_NSCO"; cache_mode="cache"
            else
                origin_port="$PORT_NSO"
            fi
            rm -rf "$NGX/cache-ns"
            mkdir -p "$NGX/cache-ns"
            cfg_nginx_swoole "$CFG/$arm-$n-$mode.conf" "$(port_of "$arm")" "$origin_port" "$n" "$mode" "$cache_mode"
            ( cd "$ROOT" && exec env AZERA_SWOOLE_HOST=127.0.0.1 AZERA_SWOOLE_PORT="$origin_port" \
                AZERA_SWOOLE_WORKERS="$n" AZERA_SWOOLE_MODE=base \
                "$CFG/php-swoole-$mode" "$ROOT/swoole-worker.php" ) \
                >>"$LOG/$arm-$n-$mode-swoole.log" 2>&1 &
            ROOTS+=("$!")
            start_bg "$LOG/$arm-$n-$mode-nginx.log" "$NGINX" -p "$NGX" -c "$CFG/$arm-$n-$mode.conf"
            ;;
        *) fail "unknown arm '$arm'" ;;
    esac
}

port_of() {
    case "$1" in
        volucer-worker)  echo "$PORT_W" ;;
        volucer-unix)    echo "$PORT_U" ;;
        volucer-tcp)     echo "$PORT_Q" ;;
        volucer-attach)  echo "$PORT_A" ;;
        volucer-attach-cache) echo "$PORT_AC" ;;
        volucer-attach-cache-memory) echo "$PORT_ACM" ;;
        volucer-fastcgi) echo "$PORT_T" ;;
        volucer-prefork) echo "$PORT_P" ;;
        volucer-prefork-cache) echo "$PORT_PC" ;;
        volucer-prefork-cache-memory) echo "$PORT_PCM" ;;
        swoole-upstream) echo "$PORT_SU" ;;
        swoole-upstream-cache) echo "$PORT_SC" ;;
        swoole-upstream-cache-memory) echo "$PORT_SCM" ;;
        rr)              echo "$PORT_R" ;;
        frankenphp)      echo "$PORT_Z" ;;
        fpm)             echo "$PORT_F" ;;
        fpm-cache)       echo "$PORT_FC" ;;
        nginx-swoole)    echo "$PORT_NS" ;;
        nginx-swoole-cache) echo "$PORT_NSC" ;;
        volucer-embedded) echo "$PORT_E" ;;
        volucer-embedded-cache) echo "$PORT_EC" ;;
        volucer-embedded-prefork) echo "$PORT_EP" ;;
        volucer-embedded-prefork-cache) echo "$PORT_EPC" ;;
        volucer-embedded-per-request) echo "$PORT_EPR" ;;
        volucer-embedded-per-request-cache) echo "$PORT_EPRC" ;;
        volucer-embedded-prefork-per-request) echo "$PORT_EPPR" ;;
        volucer-embedded-prefork-per-request-cache) echo "$PORT_EPPRC" ;;
        ephpm-per-request) echo "$PORT_EM" ;;
        ephpm-worker) echo "$PORT_EMW" ;;
    esac
}

# ---------------------------------------------------------------------------
# Prove the TLS run is actually TLS.
#
# With `TLS=on` every arm's client-facing listener must refuse cleartext and
# answer HTTPS: an arm whose TLS wiring silently fell back to HTTP would still
# produce a row, and the row would be a plaintext number under a TLS heading.
# The probe is the same on every arm (a cleartext GET must fail, an HTTPS GET
# must be 200 with `%{http_version}` 1.1 or 2), so the assertion says the
# listener is encrypted, not which library encrypted it.
# ---------------------------------------------------------------------------
assert_tls_live() { # arm workers mode
    local arm="$1" n="$2" mode="$3"
    [ "$TLS" = "on" ] || return 0
    local port; port="$(port_of "$arm")"
    local probe_path="${ENDPOINTS%%,*}"
    local plain https
    plain="$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 \
        "http://$PROBE_HOST:$port$probe_path" 2>/dev/null)"
    # A TLS-only listener that receives cleartext either drops the connection
    # (`000`) or answers `400` (Caddy and RoadRunner do the latter). What it must
    # never do is serve the page (`200`): that is an arm whose TLS wiring fell
    # back to plaintext.
    if [ "$plain" = "200" ]; then
        echo "  tls check [$arm]: cleartext HTTP answered 200 on a TLS=on run" |
            tee -a "$META" >&2
        return 1
    fi
    https="$(curl -s $(probe_curl_flags) -o /dev/null -w '%{http_code} %{http_version}' --max-time 5 \
        "https://$PROBE_HOST:$port$probe_path" 2>/dev/null)"
    case "$https" in
        "200 1.1"|"200 2") ;;
        *)
            echo "  tls check [$arm]: https answered '$https' (want '200 1.1' or '200 2')" |
                tee -a "$META" >&2
            return 1
            ;;
    esac
}

# ePHPm's log is written by a tracing subscriber that styles field names with
# ANSI escapes even when redirected to a file, so a line cannot be matched on
# its text until the escapes are gone: `mode="worker"` arrives as
# `\e[3mmode\e[0m\e[2m=\e[0m"worker"`.
strip_ansi() {
    sed -e 's/\x1b\[[0-9;]*[A-Za-z]//g'
}

# The effective JIT mode a line reported by an engine with its own php.ini must
# equal the one the NTS wrapper resolved from the host's conf.d.
#
# **The JIT mode is part of the claim.** The NTS arms take `opcache.jit` from
# the host's conf.d; the embedded engines and ePHPm are started from a config's
# `ini` block/keys and never see that file. A run that gave one arm a weaker mode
# (the embedded arm once ran `function` while everyone else ran `tracing`)
# compares a JIT setting, not a server — so the effective mode is read back and
# refused when it differs from what the NTS wrapper reports. `$3` is the text
# carrying `jit=... jit_on=... jit_kind=...` (the embedded worker's `error_log`
# line, or the probe's response body).
assert_jit_matches_nts() { # arm mode text
    local arm="$1" mode="$2" text="$3"
    [ "$mode" = "on" ] || return 0
    local jit eon ekind wjit won wkind
    jit="$(printf '%s' "$text" | grep -oE 'jit=[^ ]+' | cut -d= -f2)"
    eon="$(printf '%s' "$text" | grep -oE 'jit_on=[^ ]+' | cut -d= -f2)"
    ekind="$(printf '%s' "$text" | grep -oE 'jit_kind=[^ ]+' | cut -d= -f2)"
    wjit="$(printf '%s' "${WRAPPER_JIT:-}" | cut -d'|' -f1)"
    won="$(printf '%s' "${WRAPPER_JIT:-}" | cut -d'|' -f2)"
    wkind="$(printf '%s' "${WRAPPER_JIT:-}" | cut -d'|' -f3)"
    if [ -z "$eon" ]; then
        echo "  mode check [$arm/$mode]: FAILED - no jit line to compare (got '${text}')" |
            tee -a "$META" >&2
        return 1
    fi
    if [ "$eon" != "$won" ] || { [ "$won" = "true" ] && [ "$ekind" != "$wkind" ]; }; then
        echo "  mode check [$arm/$mode]: FAILED - jit mismatch: arm $jit on=$eon kind=$ekind, NTS wrapper $wjit on=$won kind=$wkind" |
            tee -a "$META" >&2
        return 1
    fi
    return 0
}

# ---------------------------------------------------------------------------
# Prove the opcache mode INSIDE the running server.
#
# This is the check that keeps the matrix honest: `opcache.enable` is the
# independent variable, and every mechanism that sets it (the Caddyfile's
# `php_ini`, the pool's `php_admin_flag`, a wrapper's `-d`) can be silently
# misapplied while the arm still serves a correct 200. The warm arms are proved
# offline by verify_wrapper_modes; these two are proved live.
# ---------------------------------------------------------------------------
assert_mode_live() { # arm workers mode
    local arm="$1" n="$2" mode="$3" want active log
    want=$([ "$mode" = "on" ] && echo 1 || echo 0)
    case "$arm" in
        ephpm-worker)
            # The worker logs its effective ini when it boots (one line per
            # worker, before the request loop), the same way the embedded worker
            # mode does. The probe path cannot be used here: in worker mode ePHPm
            # hands the request to the worker loop instead of running the script
            # it names, so the probe would never execute as a PHP script.
            log="$LOG/$arm-$n-$mode.log"
            local line clean
            clean="$(strip_ansi < "$log" 2>/dev/null)"
            line="$(printf '%s\n' "$clean" | grep -oE '\[ephpm-worker\].*' | head -1)"
            active="$(printf '%s' "$line" | grep -oE 'opcache=(true|false)' | cut -d= -f2)"
            if [ -z "$active" ]; then
                echo "  mode check [$arm/$mode]: FAILED - the ephpm worker logged no ini line" |
                    tee -a "$META" >&2
                return 1
            fi
            if [ "$active" != "$([ "$want" = "1" ] && echo true || echo false)" ]; then
                echo "  mode check [$arm/$mode]: FAILED - the ephpm worker reports opcache=$active" |
                    tee -a "$META" >&2
                return 1
            fi
            assert_jit_matches_nts "$arm" "$mode" "$line"
            ;;
        ephpm-per-request|volucer-embedded-per-request|volucer-embedded-per-request-cache|volucer-embedded-prefork-per-request|volucer-embedded-prefork-per-request-cache)
            # These run PHP's own request lifecycle per request, so there is
            # no resident worker to log its ini at boot: the effective mode is
            # asked of a probe script through the live listener instead - the same
            # question `fpm` asks, over the same probe file. ePHPm's dotfile gate
            # returns 403 for the dot-named probe, so the probe is reached under
            # the non-dot name `bench-ini-probe.php`, which only exists while the
            # run goes and is removed by the trap.
            local body probe_port
            probe_port="$(port_of "$arm")"
            body="$(curl -sS $(probe_curl_flags) --max-time 20 "$(probe_url "$probe_port" /bench-ini-probe.php)" 2>/dev/null)"
            case "$body" in
                *"active=1"*) active=1 ;;
                *"active=0"*) active=0 ;;
                *)
                    echo "  mode check [$arm/$mode]: FAILED - the probe returned '$body'" |
                        tee -a "$META" >&2
                    return 1
                    ;;
            esac
            if [ "$active" != "$want" ]; then
                echo "  mode check [$arm/$mode]: FAILED - the server reports active=$active" |
                    tee -a "$META" >&2
                return 1
            fi
            assert_jit_matches_nts "$arm" "$mode" "$body"
            ;;
        volucer-embedded|volucer-embedded-cache|volucer-embedded-prefork|volucer-embedded-prefork-cache)
            log="$LOG/$arm-$n-$mode-ini.log"
            local line
            line="$(grep -oE '\[embedded-worker\].*' "$log" 2>/dev/null | head -1)"
            active="$(printf '%s' "$line" | grep -oE 'opcache=(true|false)' | cut -d= -f2)"
            if [ -z "$active" ]; then
                echo "  mode check [$arm/$mode]: FAILED - the embedded worker logged no ini line" |
                    tee -a "$META" >&2
                return 1
            fi
            if [ "$active" != "$([ "$want" = "1" ] && echo true || echo false)" ]; then
                echo "  mode check [$arm/$mode]: FAILED - the embedded worker reports opcache=$active" |
                    tee -a "$META" >&2
                return 1
            fi
            assert_jit_matches_nts "$arm" "$mode" "$line"
            ;;
        frankenphp)
            log="$LOG/$arm-$n-$mode.log"
            active="$(grep -oE 'opcache=(true|false)' "$log" 2>/dev/null | head -1 | cut -d= -f2)"
            if [ -z "$active" ]; then
                echo "  mode check [$arm/$mode]: FAILED - the worker logged no ini line" |
                    tee -a "$META" >&2
                return 1
            fi
            if [ "$active" != "$([ "$want" = "1" ] && echo true || echo false)" ]; then
                echo "  mode check [$arm/$mode]: FAILED - the worker reports opcache=$active" |
                    tee -a "$META" >&2
                return 1
            fi
            ;;
        fpm|fpm-cache)
            local body probe_port
            if [ "$arm" = "fpm-cache" ]; then probe_port="$PORT_FC"; else probe_port="$PORT_F"; fi
            body="$(curl -sS $(probe_curl_flags) --max-time 10 "$(probe_url "$probe_port" /.bench-ini-probe.php)" 2>/dev/null)"
            case "$body" in
                *"active=1"*) active=1 ;;
                *"active=0"*) active=0 ;;
                *)
                    echo "  mode check [$arm/$mode]: FAILED - the probe returned '$body'" |
                        tee -a "$META" >&2
                    return 1
                    ;;
            esac
            if [ "$active" != "$want" ]; then
                echo "  mode check [$arm/$mode]: FAILED - the pool reports active=$active" |
                    tee -a "$META" >&2
                return 1
            fi
            ;;
        *) return 0 ;;   # proved offline by verify_wrapper_modes
    esac
}

# ---------------------------------------------------------------------------
# Prove the arm's own SHAPE, from the config it is actually running on.
#
# Three of the eight arms are new and each one is a different claim about what was
# measured: a unix socket rather than a pipe, a fork rather than 16 execs, and
# `children` rather than one process per slot. A cell whose config silently fell
# back to the default would still answer 200 and still produce a throughput number
# under the new arm's name — the same failure mode `assert_mode_live` exists to
# prevent for opcache. `volucer check` resolves the configuration, so it is the
# right question to ask of the file the live server was started from.
# ---------------------------------------------------------------------------
assert_arm_shape() { # arm workers mode children
    local arm="$1" n="$2" mode="$3" children="$4"
    case "$arm" in
        volucer-unix|volucer-tcp|volucer-attach|volucer-prefork|volucer-attach-cache|volucer-prefork-cache|volucer-attach-cache-memory|volucer-prefork-cache-memory|swoole-upstream|swoole-upstream-cache|swoole-upstream-cache-memory) ;;
        volucer-embedded|volucer-embedded-cache|volucer-embedded-per-request|volucer-embedded-per-request-cache)
            # The arm's claim is that the interpreter runs in this process as
            # `lanes` threads, in worker mode (or, for `-per-request`, in
            # per_request mode with a full lifecycle per request). A config that
            # silently fell back to another backend would still answer 200.
            local ecfg="$CFG/$arm-$n-$mode.toml" eout want_mode="worker" want_reset="no (application-scoped worker)"
            case "$arm" in
                volucer-embedded-per-request|volucer-embedded-per-request-cache)
                    want_mode="per_request"; want_reset="yes (reset by the backend, per request)" ;;
            esac
            eout="$("$BIN" check -c "$ecfg" 2>&1)"
            case "$eout" in
                *"app: embedded-language (default)"*) ;;
                *) echo "  shape check [$arm]: the default backend is not embedded-language:" | tee -a "$META" >&2
                   echo "$eout" | sed -n '/backends:/,/routes:/p' | sed 's/^/    /' >&2
                   return 1 ;;
            esac
            case "$eout" in
                *"per-request reset: $want_reset"*) ;;
                *) echo "  shape check [$arm]: check does not report per-request reset: $want_reset" | tee -a "$META" >&2
                   echo "$eout" | grep -i 'per-request reset' | sed 's/^/    /' >&2
                   return 1 ;;
            esac
            if ! grep -qF "lanes = $n" "$ecfg"; then
                echo "  shape check [$arm]: config does not set lanes = $n" | tee -a "$META" >&2
                grep -E '^lanes =' "$ecfg" | sed 's/^/    /' >&2
                return 1
            fi
            if ! grep -qF "mode = \"$want_mode\"" "$ecfg"; then
                echo "  shape check [$arm]: config is not in $want_mode mode" | tee -a "$META" >&2
                grep -E '^mode =' "$ecfg" | sed 's/^/    /' >&2
                return 1
            fi
            ;;
        volucer-embedded-prefork|volucer-embedded-prefork-cache|volucer-embedded-prefork-per-request|volucer-embedded-prefork-per-request-cache)
            # The arm's claim is that NTS workers were forked and each runs the
            # front-end itself, in worker mode (or per_request for the
            # `-per-request` shape), with `processes` equal to the swept count. A
            # config that fell back to embedded_language would still answer 200,
            # so both the backend name and the counts are read back from
            # `volucer check` rather than assumed.
            local pcfg="$CFG/$arm-$n-$mode.toml" pout want_mode="worker" want_reset="no (application-scoped worker)"
            case "$arm" in
                volucer-embedded-prefork-per-request|volucer-embedded-prefork-per-request-cache)
                    want_mode="per_request"; want_reset="yes (reset by the backend, per request)" ;;
            esac
            pout="$("$BIN" check -c "$pcfg" 2>&1)"
            case "$pout" in
                *"app: embedded-prefork (default)"*) ;;
                *) echo "  shape check [$arm]: the default backend is not embedded-prefork:" | tee -a "$META" >&2
                   echo "$pout" | sed -n '/backends:/,/routes:/p' | sed 's/^/    /' >&2
                   return 1 ;;
            esac
            case "$pout" in
                *"per-request reset: $want_reset"*) ;;
                *) echo "  shape check [$arm]: check does not report per-request reset: $want_reset" | tee -a "$META" >&2
                   echo "$pout" | grep -i 'per-request reset' | sed 's/^/    /' >&2
                   return 1 ;;
            esac
            case "$pout" in
                *"processes:         $n forked worker(s)"*) ;;
                *) echo "  shape check [$arm]: check does not report $n forked workers:" | tee -a "$META" >&2
                   echo "$pout" | grep -i 'processes:' | sed 's/^/    /' >&2
                   return 1 ;;
            esac
            if ! grep -qF "processes = $n" "$pcfg"; then
                echo "  shape check [$arm]: config does not set processes = $n" | tee -a "$META" >&2
                grep -E '^processes =' "$pcfg" | sed 's/^/    /' >&2
                return 1
            fi
            if ! grep -qF "mode = \"$want_mode\"" "$pcfg"; then
                echo "  shape check [$arm]: config is not in $want_mode mode" | tee -a "$META" >&2
                grep -E '^mode =' "$pcfg" | sed 's/^/    /' >&2
                return 1
            fi
            case "$arm" in
                volucer-embedded-prefork-cache|volucer-embedded-prefork-per-request-cache)
                    # The prefork cache arms leave `scope` at its default: one cache per worker
                    # process, over the arm's per-cell disk directory (`driver = "disk"`). A config
                    # that picked up `scope = "shared"` would measure one pool for the deployment.
                    if grep -qF 'scope = "shared"' "$pcfg"; then
                        echo "  shape check [$arm]: prefork cache arm is scope = shared" | tee -a "$META" >&2
                        return 1
                    fi
                    case "$pout" in
                        *"scope:           worker ("*"one cache per worker process"*) ;;
                        *) echo "  shape check [$arm]: check does not report a per-worker pool:" | tee -a "$META" >&2
                           echo "$pout" | grep -i 'scope:' | sed 's/^/    /' >&2
                           return 1 ;;
                    esac
                    ;;
            esac
            ;;
        ephpm-per-request|ephpm-worker)
            # ePHPm is its own server with its own config language, so `volucer
            # check` cannot describe it; the claim is read back from the config
            # file and from the server's own log instead. The log line names the
            # mode, the concurrency the pool actually started with, and (for
            # worker mode) the worker script and the recycle policy - each of
            # which is a way the arm could silently be a different shape.
            local xcfg="$CFG/$arm-$n-$mode.toml" xlog="$LOG/$arm-$n-$mode.log"
            local xmode="per_request" want_line
            [ "$arm" = "ephpm-worker" ] && xmode="worker"
            if ! grep -qF "mode = \"$xmode\"" "$xcfg"; then
                echo "  shape check [$arm]: config does not set mode = $xmode" | tee -a "$META" >&2
                grep -E '^mode =' "$xcfg" | sed 's/^/    /' >&2
                return 1
            fi
            if ! grep -qF "concurrency = $n" "$xcfg"; then
                echo "  shape check [$arm]: config does not set concurrency = $n" | tee -a "$META" >&2
                grep -E '^concurrency =' "$xcfg" | sed 's/^/    /' >&2
                return 1
            fi
            want_line="php execution configured mode=\"$xmode\" concurrency=$n "
            # Matched against a variable rather than a `strip_ansi | grep -q`
            # pipeline: `set -o pipefail` turns grep's early exit into a SIGPIPE
            # failure of sed, which made this check fail on exactly the cells
            # where the line WAS there.
            local xclean
            xclean="$(strip_ansi < "$xlog" 2>/dev/null)"
            case "$xclean" in
                *"$want_line"*) ;;
                *)
                    echo "  shape check [$arm]: the server did not report '$want_line':" | tee -a "$META" >&2
                    printf '%s\n' "$xclean" | grep -i 'execution configured' | sed 's/^/    /' >&2
                    return 1
                    ;;
            esac
            if [ "$arm" = "ephpm-worker" ]; then
                case "$xclean" in
                    *recycle_policy=disabled*) ;;
                    *)
                        echo "  shape check [$arm]: the worker pool did not disable recycling:" | tee -a "$META" >&2
                        printf '%s\n' "$xclean" | grep -i 'worker pool started' | sed 's/^/    /' >&2
                        return 1
                        ;;
                esac
                case "$xclean" in
                    *"worker pool started worker_count=$n "*) ;;
                    *)
                        echo "  shape check [$arm]: the worker pool did not start $n workers:" | tee -a "$META" >&2
                        printf '%s\n' "$xclean" | grep -i 'worker pool started' | sed 's/^/    /' >&2
                        return 1
                        ;;
                esac
            fi
            return 0
            ;;
        nginx-swoole|nginx-swoole-cache)
            local ncfg="$CFG/$arm-$n-$mode.conf"
            local want_origin="server 127.0.0.1:"
            if [ "$arm" = "nginx-swoole-cache" ]; then want_origin="${want_origin}$PORT_NSCO"; else want_origin="${want_origin}$PORT_NSO"; fi
            if ! grep -qF "$want_origin" "$ncfg" 2>/dev/null || ! grep -q "proxy_pass http://swoole_origin;" "$ncfg" 2>/dev/null; then
                echo "  shape check [$arm]: nginx config does not proxy to the Swoole origin ($want_origin)" | tee -a "$META" >&2
                return 1
            fi
            if [ "$arm" = "nginx-swoole-cache" ] && ! grep -q "proxy_cache bench;" "$ncfg" 2>/dev/null; then
                echo "  shape check [$arm]: nginx config has no proxy_cache" | tee -a "$META" >&2
                return 1
            fi
            return 0
            ;;
        fpm-cache)
            local ncfg="$CFG/nginx-$arm-$n-$mode.conf"
            if ! grep -q "fastcgi_cache bench;" "$ncfg" 2>/dev/null || ! grep -q "fastcgi_cache_key" "$ncfg" 2>/dev/null; then
                echo "  shape check [$arm]: nginx config has no fastcgi_cache" | tee -a "$META" >&2
                return 1
            fi
            return 0
            ;;
        *) return 0 ;;
    esac

    local cfg="$CFG/$arm-$n-$mode.toml" out
    [ -f "$cfg" ] || { echo "  shape check [$arm]: no config at $cfg" | tee -a "$META" >&2; return 1; }
    out="$("$BIN" check -c "$cfg" 2>&1)"

    # A SERVER_THREADS pin is either in the config and resolved by `check`, or
    # it was lost — and a run that records the wrong thread count measures a
    # different front-end than every other row in the file without looking like one.
    #
    # `embedded_prefork` is exempt because its front-end is not a thread pool:
    # each forked worker runs one current-thread runtime, so the concurrency is
    # `processes` (one network thread and one PHP lane per worker), and
    # `[server] threads` has no effect there. The cell's `workers` column is
    # already that process count.
    if [ -n "$SERVER_THREADS" ]; then
        case "$arm" in
            volucer-embedded-prefork|volucer-embedded-prefork-cache|volucer-embedded-prefork-per-request|volucer-embedded-prefork-per-request-cache)
                ;;
            *)
                case "$out" in
                    *"http threads:     $SERVER_THREADS"*) ;;
                    *) echo "  shape check [$arm]: http threads is not $SERVER_THREADS:" | tee -a "$META" >&2
                       echo "$out" | grep -i 'http threads' | sed 's/^/    /' >&2
                       return 1 ;;
                esac
                ;;
        esac
    fi

    # The cache arms are checked under the shape of the arm they multiply, so the
    # backend claims (relay, connections, prefork counts) apply to them too.
    local shape; shape="$(cache_arm_shape "$arm")"
    case "$shape" in
        volucer-unix)
            case "$out" in
                *"transport:         socket on unix:"*) ;;
                *) echo "  shape check [$arm]: not a unix socket transport:" | tee -a "$META" >&2
                   echo "$out" | grep -i transport | sed 's/^/    /' >&2
                   return 1 ;;
            esac
            ;;
        volucer-tcp)
            # The point of the arm is that the transport is a loopback PORT and not
            # a pipe and not a unix socket: a pipe here would be the faster Linux
            # default and answer a different question, and a unix socket would
            # duplicate the `unix` arm.
            #
            # Matched on the WORDS rather than the whole line. An exact string held
            # for one word ("ephemeral") that I had guessed wrong, and would break
            # again on the next reword — which is exactly how a reworded prefork
            # line once cost that arm every cell of a run.
            local tline
            tline="$(echo "$out" | grep -i 'transport:' | head -1)"
            case "$tline" in
                *socket*loopback*port*) ;;
                *) echo "  shape check [$arm]: not a loopback-port transport:" | tee -a "$META" >&2
                   echo "    ${tline:-<no transport line>}" >&2
                   return 1 ;;
            esac
            case "$tline" in
                *unix:*) echo "  shape check [$arm]: transport is a unix socket, not a port:" | tee -a "$META" >&2
                         echo "    $tline" >&2
                         return 1 ;;
            esac
            case "$tline" in
                *pipe*) echo "  shape check [$arm]: transport is a pipe, not a port:" | tee -a "$META" >&2
                        echo "    $tline" >&2
                        return 1 ;;
            esac
            ;;
        volucer-attach)
            case "$out" in
                *"relay:             unix:$SOCK/relay"*) ;;
                *) echo "  shape check [$arm]: relay is not $SOCK/relay" | tee -a "$META" >&2
                   echo "$out" | grep -i relay | sed 's/^/    /' >&2
                   return 1 ;;
            esac
            # The dialled count and the forked count must be the same number, or
            # the arm measures a mismatch rather than the fork model.
            case "$out" in
                *"connections:       $n"*) ;;
                *) echo "  shape check [$arm]: connections != workers ($n)" | tee -a "$META" >&2
                   echo "$out" | grep -i connections | sed 's/^/    /' >&2
                   return 1 ;;
            esac
            ;;
        volucer-prefork)
            local want; want=$(( n * children + n ))
            # 0.5.0 reports the whole shape on one line:
            #     processes:         40 (workers 8 × (children 4+1))
            # It used to say "children = N per slot" and "(N PHP processes", and
            # this gate read those words. The rewording therefore cost the arm
            # EVERY cell of a run — `NOT MEASURED: the arm's own shape could not
            # be proved` — which is the same class of breakage as the
            # `default_backend` move in 0.3.0. Parse the NUMBERS, not the
            # sentence, so the next rewording is not a missing row.
            #
            # `LC_ALL=C` is set at the top of this script, so the `×` is two
            # bytes and `.` would match half of it; every pattern below anchors
            # on ASCII only.
            local got nw nc np
            got="$(echo "$out" | grep -E '\(workers [0-9]+ .*\(children [0-9]+' | head -1)"
            nw="$(echo "$got" | grep -oE 'workers [0-9]+' | grep -oE '[0-9]+')"
            nc="$(echo "$got" | grep -oE 'children [0-9]+' | grep -oE '[0-9]+')"
            np="$(echo "$out" | grep -oE 'processes: +[0-9]+' | head -1 | grep -oE '[0-9]+')"
            if [ -z "$got" ]; then
                echo "  shape check [$arm]: no 'workers W (children C' line in check output" |
                    tee -a "$META" >&2
                echo "$out" | sed -n '/backends:/,/routes:/p' | sed 's/^/    /' >&2
                return 1
            fi
            if [ "${nw:-}" != "$n" ] || [ "${nc:-}" != "$children" ]; then
                echo "  shape check [$arm]: running workers=$nw children=$nc, wanted $n/$children" |
                    tee -a "$META" >&2
                echo "$got" | sed 's/^/    /' >&2
                return 1
            fi
            # The process total is checked against the count rather than against
            # a phrase, because `volucer check` writes "1 slot" and "16 slots" —
            # the plural is the program's wording, not a property to depend on.
            if [ "${np:-}" != "$want" ]; then
                echo "  shape check [$arm]: expected $want PHP processes across $n slots, check reports ${np:-nothing}" |
                    tee -a "$META" >&2
                echo "$got" | sed 's/^/    /' >&2
                return 1
            fi
            ;;
        swoole-upstream)
            # The arm's claim is that volucer is in front of a Swoole origin,
            # started by volucer, on its own port. An arm that silently fell back
            # to another backend or another mode would still answer 200.
            case "$out" in
                *"app: upstream (default)"*) ;;
                *) echo "  shape check [$arm]: the default backend is not upstream:" | tee -a "$META" >&2
                   echo "$out" | grep -A4 "backends:" | sed 's/^/    /' >&2
                   return 1 ;;
            esac
            local origin_port="$PORT_SUO"
            case "$arm" in
                swoole-upstream-cache)        origin_port="$PORT_SCO" ;;
                swoole-upstream-cache-memory) origin_port="$PORT_SCOM" ;;
            esac
            local want_origin
            want_origin="origin = \"http://127.0.0.1:$origin_port\""
            if ! grep -qF "$want_origin" "$cfg"; then
                echo "  shape check [$arm]: config does not point at $want_origin" | tee -a "$META" >&2
                grep -E '^(origin|command) =' "$cfg" | sed 's/^/    /' >&2
                return 1
            fi
            if ! grep -qF 'AZERA_SWOOLE_MODE=base' "$cfg"; then
                echo "  shape check [$arm]: origin command does not use Swoole BASE:" | tee -a "$META" >&2
                grep -E '^command =' "$cfg" | sed 's/^/    /' >&2
                return 1
            fi
            ;;
    esac

    # The cache arms' whole claim is that a cache is in front of the backend. A
    # rule that silently failed to parse, or a cache that resolved disabled,
    # would still answer 200 and produce a number under this arm's name — the
    # same class of failure assert_mode_live guards against.
    if is_cache_arm "$arm"; then
        case "$out" in
            *"bench-all:"*) ;;
            *) echo "  shape check [$arm]: the cache rule is not resolved:" | tee -a "$META" >&2
               echo "$out" | sed -n '/cache:/,$p' | sed 's/^/    /' >&2
               return 1 ;;
        esac
        # `volucer check` renders durations in their largest unit (60s -> 1m), so
        # the literal CACHE_TTL may not be what the report prints. Match the
        # canonical form render_duration produces for it, by asking the binary
        # itself for it on a scratch config is overkill: accept either the
        # literal or the common m/s spellings.
        local ttl_alt
        ttl_alt="$(cache_ttl_rendered "$CACHE_TTL")"
        case "$out" in
            *"ttl $CACHE_TTL"*|*"ttl $ttl_alt"*) ;;
            *) echo "  shape check [$arm]: the rule's ttl is not $CACHE_TTL:" | tee -a "$META" >&2
               echo "$out" | grep -i "bench-all" | sed 's/^/    /' >&2
               return 1 ;;
        esac
        if [ "$CACHE_MISS_PERCENT" -gt 0 ]; then
            local bypass_lc; bypass_lc="$(echo "$CACHE_BYPASS_HEADER" | tr 'A-Z' 'a-z')"
            case "$out" in
                *"$bypass_lc"*) ;;
                *) echo "  shape check [$arm]: the bypass header $CACHE_BYPASS_HEADER is not in the bypass list:" | tee -a "$META" >&2
                   echo "$out" | grep -i "bypass" | sed 's/^/    /' >&2
                   return 1 ;;
            esac
        fi
        local want_driver; want_driver="$(cache_driver_for "$arm")"
        case "$out" in
            *"driver:          $want_driver"*) ;;
            *) echo "  shape check [$arm]: the cache driver is not $want_driver:" | tee -a "$META" >&2
               echo "$out" | grep -A6 -i "pool default" | sed 's/^/    /' >&2
               return 1 ;;
        esac
    fi
    return 0
}

# The canonical rendering `volucer check` uses for a duration (largest unit that
# divides exactly), so a TTL written as "60s" can be compared with "1m".
cache_ttl_rendered() { # ttl
    case "$1" in
        *ms) echo "$1" ;;
        *s)
            local n="${1%s}"
            if [ $((n % 60)) -eq 0 ]; then
                local m=$((n / 60))
                if [ $((m % 60)) -eq 0 ]; then echo "$((m / 60))h"; else echo "${m}m"; fi
            else
                echo "${n}s"
            fi
            ;;
        *) echo "$1" ;;
    esac
}

# ---------------------------------------------------------------------------
# One cell: wrk for DUR at a fixed concurrency, then the memory sample.
# ---------------------------------------------------------------------------
run_cell() { # arm workers mode conc round [threads] [children] [path]
    local arm="$1" n="$2" mode="$3" conc="$4" round="$5"
    local threads="${6:-$THREADS}"
    local children="${7:-${CHILDREN:-}}"
    local path="${8:-$ENDPOINT}"
    local port; port="$(port_of "$arm")"
    # The path is in the log filename as well as the row: two pages at the same
    # concurrency would otherwise overwrite each other's raw wrk output, and the
    # raw file is what a surprising number is checked against.
    local slug; slug="$(echo "$path" | sed 's|^/||; s|/|_|g')"
    [ -n "$slug" ] || slug="root"
    local out="$LOG/wrk-$arm-$n-$mode-t$threads-c$conc-r$round-$slug.txt"
    local rps p50 p99 p999 errs

    # `wrk` refuses `-c` below `-t` ("number of connections must be >= threads"),
    # and every concurrency level below the fixed 12 therefore failed outright
    # rather than measuring: c=8 wrote its usage text where a throughput number
    # belongs, which the harness recorded as "incomplete wrk output". Clamping the
    # thread count *per cell* keeps the low levels measurable and changes nothing
    # at c>=12, so the fixed-thread convention holds everywhere it can.
    if [ "$threads" -gt "$conc" ]; then
        threads="$conc"
    fi

    # A cell that records **zero requests** is not a measurement of anything, and
    # it must not become a row.
    #
    # Measured, in the 8/16/32 x 4-endpoint run: 18 of 108 `frankenphp` cells
    # reported `0 requests in 10.01s` with `Socket errors: connect 0, read 0,
    # write 0, timeout 0` and no non-2xx and no server-side error. The
    # connections were made and never served, which is a warmup gap rather than a
    # slow server -- and it clustered in the first round after a start, which is
    # exactly the burst `WARMUP` exists to absorb. It understated the arm's *best*
    # case, because this arm's optimum on a 12-core box is w=8 (its `num` is worker
    # threads, and 32 threads oversubscribe).
    #
    # Retried rather than dropped: a missing row silently narrows the sample and
    # a recorded 0 silently biases a median. A retry that also records 0 still
    # fails the cell loudly.
    # The cache arms run with the mix script: CACHE_MISS_PERCENT% of requests
    # carry the bypass header. A non-cache arm never gets it, because the header only has
    # meaning where [server.cache] is configured (elsewhere it is an inert
    # request header, and sending it would be a difference between arms that is
    # not the variable under test).
    local wrk_extra=()
    if is_cache_arm "$arm" && [ -n "$CACHE_LUA_REMOTE" ]; then
        wrk_extra=(-s "$CACHE_LUA_REMOTE")
    fi

    local attempt
    for attempt in 1 2 3; do
        run_wrk "$out" -t"$threads" -c"$conc" -d"$DUR" --latency \
            "${wrk_extra[@]}" "$(client_url "$port" "$path")"

        rps="$(awk '/^Requests\/sec:/{print $2; exit}' "$out")"
        # `wrk` prints `Requests/sec: 0.00` and also `0 requests in 10.01s`; the
        # second is the unambiguous one.
        local served
        served="$(awk '/^[[:space:]]*[0-9]+ requests in/{print $1; exit}' "$out")"
        [ -n "$served" ] && [ "$served" = "0" ] || break
        printf '    %-12s %-15s w=%-2s %-3s ch=%-2s t=%-3s c=%-3s r=%s  0 requests, retry %s/3\n' \
            "$path" "$arm" "$n" "$mode" "${children:--}" "$threads" "$conc" "$round" "$attempt" \
            | tee -a "$META"
        sleep 3
    done

    # A bounded pool converts a latency tail into a throughput number by shedding,
    # which looks exactly like the fix working. Record it rather than assume not.
    #
    # Counted before the zero-check below, because the FAIL row that check writes
    # records this column too -- and `set -u` makes reading it first fatal.
    errs="$(grep -cE 'Non-2xx or 3xx responses|Socket errors' "$out" 2>/dev/null)"

    # The loop above retries a zero, but exhausting the retries used to fall
    # through to the row writer with `Requests/sec: 0.00` still in `$rps` -- so an
    # all-retries-failed cell was recorded as a *measurement of zero* rather than
    # as a failure. Measured in the 8/16/32 run: two such rows
    # (`/echo frankenphp w=16 c=64 r=1`, `/items frankenphp w=32 c=32 r=3`) reached
    # matrix.tsv with `0.00` and `0.00us` latencies, and the report's
    # `rps != "FAIL"` filter let them into the median.
    #
    # A third of a three-round cell at 0 pulls the median down wherever it lands,
    # and it is not a number any server produced. It has to become a FAIL row, so
    # that the report names the cell as failed instead of averaging a stall into it.
    if [ -n "$served" ] && [ "$served" = "0" ]; then
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\tFAIL\t?\t?\t%s\t%s\t%s\n' \
            "$path" "$arm" "$n" "$mode" "$conc" "$round" "$threads" "$errs" "$children" \
            "$(proc_kind "$arm")" >> "$RESULTS"
        printf '    %-12s %-15s w=%-2s %-3s ch=%-2s t=%-3s c=%-3s r=%s  FAILED (0 requests after 3 attempts)\n' \
            "$path" "$arm" "$n" "$mode" "${children:--}" "$threads" "$conc" "$round"
        return 1
    fi

    p50="$(awk '/^[[:space:]]+50%/{print $2; exit}' "$out")"
    p99="$(awk '/^[[:space:]]+99%/{print $2; exit}' "$out")"

    if [ -z "$rps" ] || [ -z "$p50" ] || [ -z "$p99" ]; then
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\tFAIL\t?\t?\t%s\t%s\t%s\n' \
            "$path" "$arm" "$n" "$mode" "$conc" "$round" "$threads" "$errs" "$children" \
            "$(proc_kind "$arm")" >> "$RESULTS"
        printf '    %-12s %-15s w=%-2s %-3s ch=%-2s t=%-3s c=%-3s r=%s  FAILED (incomplete wrk output)\n' \
            "$path" "$arm" "$n" "$mode" "${children:--}" "$threads" "$conc" "$round"
        return 1
    fi

    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
        "$path" "$arm" "$n" "$mode" "$conc" "$round" "$threads" "$rps" "$p50" "$p99" "$errs" "$children" \
        "$(proc_kind "$arm")" >> "$RESULTS"
    printf '    %-12s %-15s w=%-2s %-3s ch=%-2s t=%-3s c=%-3s r=%s  %9s rps  p50 %8s  p99 %8s\n' \
        "$path" "$arm" "$n" "$mode" "${children:--}" "$threads" "$conc" "$round" "$rps" "$p50" "$p99"
}

# ---------------------------------------------------------------------------
# Header + preflight
# ---------------------------------------------------------------------------

# The commit the server under test was built from.
#
# `volucer version` prints the version, not the commit, and a version number
# does not say which source produced it. The binary lives in a cargo target
# directory, so the checkout that built it is found from the binary's own
# path - the `target/release/volucer` inside it.
#
# A run whose binary cannot be traced to a commit says so, rather than
# leaving the reader to assume one. An untraceable build is a measurement
# nobody can reproduce, and saying so is the honest record.
volucer_ref() {
    local dir
    dir="$(cd "$(dirname "$BIN")/../.." 2>/dev/null && pwd)"
    if [ -n "$dir" ] && [ -e "$dir/.git" ]; then
        local ref
        ref="$(cd "$dir" && git rev-parse --short HEAD 2>/dev/null)"
        local dirty
        dirty="$(cd "$dir" && git status --porcelain 2>/dev/null | head -1)"
        if [ -n "$ref" ]; then
            # A dirty checkout means the binary may not be the commit's code.
            [ -n "$dirty" ] && echo "$ref (working tree modified)" && return 0
            echo "$ref"
            return 0
        fi
    fi
    echo "(untraceable: no git checkout at $dir)"
}

# A run of one arm's own shapes is a different document from a run that puts
# several servers side by side, so the order each wants differs and the default
# follows the run rather than the harness.
#
# **Interleaved** (`ORDER=interleaved`) starts every arm inside every round
# and rotates which arm goes first, so a drift of *any* shape lands on every
# arm equally often. A cross-server ratio is a ratio, so it wants the
# interleaved order. The survey of one server's own shapes does not compare
# arms against each other, so it is happy either way - and blocked, because it
# makes one arm's memory profile a contiguous run rather than something
# interleaved with four others.
#
# Defaulted from the arm list rather than to a constant: a ten-arm comparison
# that silently ran blocked would charge host drift to whichever arm went last,
# which is exactly the artefact the interleaved order exists to remove.
#
# Resolved HERE, above the header, because the header reports it. It used to be
# assigned beside the cells, so under `set -u` the header aborted with
# `ORDER: unbound variable` and the meta file a published run is captioned from
# stopped halfway through.
ARMS_LIST=(${ARMS//,/ })
# Every arm that is not a volucer shape (volucer-worker, volucer-attach, the
# Swoole servers) makes this a cross-server comparison, which wants the
# interleaved order to spread host drift across arms.
if [ -z "$(printf '%s\n' "${ARMS_LIST[@]}" | grep -vE '^volucer-')" ]; then
    ORDER="${ORDER:-blocked}"
else
    ORDER="${ORDER:-interleaved}"
fi

# Every arm name must be one port_of knows. A typo in ARMS used to run a cell
# whose start_arm failed and whose port was the empty string: it recorded FAIL
# rows under a name nobody could reproduce, instead of refusing up front.
for arm in "${ARMS_LIST[@]}"; do
    if [ -z "$(port_of "$arm")" ]; then
        fail "unknown arm '$arm' (known: volucer-worker, volucer-unix, volucer-tcp, volucer-attach, volucer-attach-cache, volucer-attach-cache-memory, volucer-fastcgi, volucer-prefork, volucer-prefork-cache, volucer-prefork-cache-memory, swoole-upstream, swoole-upstream-cache, swoole-upstream-cache-memory, rr, frankenphp, fpm, fpm-cache, nginx-swoole, nginx-swoole-cache, volucer-embedded, volucer-embedded-cache, volucer-embedded-prefork, volucer-embedded-prefork-cache, volucer-embedded-per-request, volucer-embedded-per-request-cache, volucer-embedded-prefork-per-request, volucer-embedded-prefork-per-request-cache, ephpm-per-request, ephpm-worker)"
    fi
done

: > "$RESULTS"
: > "$MEMFILE"
: > "$META"

{
    echo "=== worker x opcache x concurrency matrix ==="
    echo "  host:        $(nproc) cores, $(awk '/MemTotal/ {printf "%d", $2/1024}' /proc/meminfo) MB"
    echo "  kernel:      $(uname -sr)"
    echo "  php:         $($PHP -v | head -1)"
    echo "  php-cgi:     $($PHP_CGI -v | head -1)"
    echo "  php-fpm:     $($PHP_FPM -v | head -1)"
    echo "  nginx:       $($NGINX -v 2>&1 | head -1) (worker_processes $NGINX_WORKERS)"
    # Swoole's version comes from the extension the Swoole arms actually load,
    # not from a binary: `php --ri swoole` prints it as `Version => X`.
    swoole_version="$($PHP --ri swoole 2>/dev/null | awk -F' => ' '/^Version =>/ {print "Swoole " $2; exit}')"
    [ -n "$swoole_version" ] && echo "  swoole:      $swoole_version"
    echo "  volucer:     $($BIN version 2>/dev/null | head -1)"
    # The commit the server under test was built from. `volucer version` prints
    # the version, not the commit, so the commit is read from the checkout the
    # binary was built in - and a run whose binary cannot be traced to a
    # commit says so, rather than leaving the reader to assume one.
    echo "  volucer ref: $(volucer_ref)"
    # The tag the checkout is at, when it is at a release tag, and the branch it
    # is on: a run that measured a maintenance branch is not a run of main.
    volucer_source="$(volucer_checkout_dir)"
    if [ -n "$volucer_source" ] && [ -e "$volucer_source/.git" ]; then
        volucer_tag="$(git -C "$volucer_source" describe --tags --exact-match HEAD 2>/dev/null || true)"
        [ -n "$volucer_tag" ] && echo "  volucer tag: $volucer_tag"
        echo "  volucer branch: $(git -C "$volucer_source" rev-parse --abbrev-ref HEAD 2>/dev/null || echo '(detached)')"
    fi
    # Which ALLOW_* overrides were in force for this run, if any. A result
    # measured with ALLOW_DIRTY or ALLOW_UNMERGED is a development sweep, not a
    # published grid, and the note here is what keeps the two apart.
    if [ -n "$GUARD_OVERRIDES" ]; then
        echo "  source guard: overrides in force: $GUARD_OVERRIDES (a development sweep, not a published grid)"
    fi
    # ePHPm is another server, not another volucer shape: its version is part of
    # the record for the same reason volucer's is.
    [ -n "$EPHPM" ] && [ -x "$EPHPM" ] && echo "  ephpm:       $("$EPHPM" --version 2>/dev/null | head -1)"
    echo "  roadrunner:  $($RR --version 2>/dev/null | head -1)"
    echo "  frankenphp:  $($FP version 2>/dev/null | head -1)"
    echo "  app:         $ROOT"
    echo "  app ref:     $(cd "$ROOT" && git rev-parse --short HEAD 2>/dev/null || echo '(no git)')"
    echo "  arms:        $ARMS"
    echo "  workers:     $WORKERS_LIST"
    # The per-arm worker override, when there is one. It changes what
    # `workers` means for that arm, so a reader who takes the shared line
    # above as the grid would misread that arm's shape.
    [ -n "$ARM_WORKERS" ] && echo "  arm workers: $ARM_WORKERS"
    echo "  opcache:     $OPCACHE_MODES"
    echo "  endpoint:    $ENDPOINTS"
    echo "  concurrency: $CONC   wrk threads: $TLIST   duration: $DUR   rounds: $ROUNDS"
    if [ -n "$CLIENT_SSH" ]; then
        echo "  client:      remote via '$CLIENT_SSH', load reaches this host at $CLIENT_TARGET_HOST"
    else
        echo "  client:      local (wrk on this host — the numbers include contention)"
    fi
    echo "  bind:        $SERVER_BIND (probe on $PROBE_HOST)"
    echo "  threads:     $([ -n "$SERVER_THREADS" ] && echo "$SERVER_THREADS (volucer arms pinned via [server] threads)" || echo "unset (volucer default: half the cores, rounded up)")"
    echo "  cache:       ttl $CACHE_TTL (nginx $NGINX_CACHE_TTL), $((100 - CACHE_MISS_PERCENT))% hit / $CACHE_MISS_PERCENT% origin$([ "$CACHE_MISS_PERCENT" -gt 0 ] && echo " via $CACHE_BYPASS_HEADER" || echo " (pure hits)")"
    if [ "$TLS" = "on" ]; then
        echo "  tls:         on (client-facing listeners; $TLS_CERT)"
    else
        echo "  tls:         off (cleartext client-facing listeners)"
    fi
    echo "  cache disk:  $CACHE_ROOT (per-cell directory for Volucer's disk cache arms)"
    # The order the cells ran in. A cross-arm ratio is a ratio between two
    # measurements made the same way, and the order is part of the method:
    # the blocked order measures one arm's whole grid and then the next, so a
    # host that drifts over the run charges the drift to whichever arm ran
    # last; the interleaved order rotates which arm goes first, so a drift of
    # any shape lands on every arm equally often.
    #
    # The order was not recorded by the earlier runs, and a reader cannot
    # recover it from the rows - the harness appends a row when a cell
    # finishes, so the FILE order is the execution order, but only someone
    # who knows the harness reads it that way. It is stated here instead.
    if [ "$ORDER" = "interleaved" ]; then
        echo "  order:       interleaved (rotating across rounds)"
    else
        echo "  order:       blocked (one arm's grid, then the next)"
    fi
    [ -n "$INI_SCAN_DIR" ] && echo "  ini scan:    $INI_SCAN_DIR (PHP_INI_SCAN_DIR overridden)"
} | tee "$META"

# A matrix is only worth its slowest arm if the interpreter under test is the one
# that actually loaded. On PHP 8.5 this is not academic: the distro build loads
# xdebug 3.5 (mode=develop, i.e. every request instrumented) and an internal `psr`
# extension whose untyped LoggerInterface fatals this bench app outright. Either
# one turns the run into a measurement of something else, so both are refused
# rather than reported. `INI_SCAN_DIR` is how the caller excludes them.
check_interpreter() {
    local out env_scan=()
    [ -n "$INI_SCAN_DIR" ] && env_scan=(env "PHP_INI_SCAN_DIR=$INI_SCAN_DIR")
    # php-cgi's argument parser rejects `-r` (it prints its usage instead), so the
    # probe is a file for both SAPIs. That is also what verify_wrapper_modes does,
    # for the same reason.
    printf '<?php printf("%%s xdebug=%%s psr=%%s", PHP_VERSION, extension_loaded("xdebug")?"1":"0", extension_loaded("psr")?"1":"0");' \
        > "$CFG/interp-probe.php"
    for probe in "$PHP" "$PHP_CGI"; do
        # php-cgi prefixes a `Content-type:` header, so the answer is extracted
        # rather than taken as the whole of stdout.
        out="$("${env_scan[@]}" "$probe" "$CFG/interp-probe.php" 2>/dev/null \
            | grep -oE '[0-9]+\.[0-9]+\.[0-9]+ xdebug=[01] psr=[01]' | head -1)"
        case "$out" in
            *"xdebug=1"*)
                fail "$probe reports $out - xdebug is loaded. A debugger in a
       benchmark measures the debugger. Set INI_SCAN_DIR to a conf.d without it,
       or use an interpreter that does not load it." ;;
            *"psr=1"*)
                fail "$probe reports $out - the internal 'psr' extension is loaded,
       and its untyped LoggerInterface fatals this checkout's bench app
       (App\\Azera\\Services\\MemoryLogger declares typed signatures). Exclude
       15-psr.ini via INI_SCAN_DIR." ;;
            *xdebug=*) ;;
            *)
                fail "$probe did not answer the interpreter probe (got '$out')" ;;
        esac
        echo "  interpreter: $out ($probe)" | tee -a "$META"
    done
}

write_wrappers
verify_wrapper_modes
check_interpreter

# opcache.file_update_protection defaults to 2 seconds and refuses to cache a file
# whose mtime is newer than that. A checkout touched immediately before the run
# would therefore miss the opcache on EVERY request by design - indistinguishable
# from opcache not surviving between requests, which is the ON mode's whole point.
newest="$(find "$ROOT" -name '*.php' -newermt '-3 seconds' -print -quit 2>/dev/null)"
if [ -n "$newest" ]; then
    echo "  a .php file was modified in the last 3s ($newest); waiting 3s"
    sleep 3
fi

# The ini probe file. It lives only for the duration of the run and is removed by
# the trap; `public/` is otherwise untouched.
#
# Two names, one script: `/.bench-ini-probe.php` for the arms that reach PHP
# through a front-end that serves dot-paths (`fpm`/`fpm-cache` through nginx),
# and `/bench-ini-probe.php` for the per-request arms whose front-end refuses a
# dot-path before PHP (ePHPm's static layer answers 403). The non-dot copy is
# only read by `assert_mode_live` for those arms; no measured endpoint names it.
cat > "$ROOT/public/.bench-ini-probe.php" <<'PROBE'
<?php
header('Content-Type: text/plain');
$st = @opcache_get_status(false);
printf("opcache_enable=%s active=%d validate=%s memory=%s jit=%s jit_on=%s jit_kind=%s\n",
    ini_get('opcache.enable'), $st ? 1 : 0,
    ini_get('opcache.validate_timestamps'), ini_get('memory_limit'),
    (string) ini_get('opcache.jit'),
    (($st['jit']['on'] ?? false) ? 'true' : 'false'),
    (string) ($st['jit']['kind'] ?? '-'));
PROBE
cp "$ROOT/public/.bench-ini-probe.php" "$ROOT/public/bench-ini-probe.php"

cleanup_probe() { rm -f "$ROOT/public/.bench-ini-probe.php" "$ROOT/public/bench-ini-probe.php"; }
trap 'stop_arm; cleanup_probe' EXIT

printf 'path\tarm\tworkers\topcache\tconc\tround\tthreads\trps\tp50\tp99\terrors\tchildren\tproc_kind\n' >> "$RESULTS"
printf 'path\tarm\tworkers\topcache\tphase\tconc\tpss_mb\trss_mb\tpids\tchildren\n' >> "$MEMFILE"

# ---------------------------------------------------------------------------
# The grid.
# ---------------------------------------------------------------------------
# Two orders are available, and the difference between them is the difference
# between a measurement and an artefact.
#
# **Blocked** (the default) measures one arm's whole grid, then the next
# arm's. That is the right layout for a survey of independent arms, and the
# wrong one for a *ratio* between them: a host that drifts monotonically over
# the twenty minutes the grid takes charges the drift to whichever arm ran
# last. This repository has already published a 22% "effect" that reversed
# sign when the same two binaries were interleaved instead of blocked
# (hazard 49), and the same trap caught the `worker_pool.rs` split, which read
# as -3.3% until the two binaries were alternated `A,B,B,A`.
#
# A run of one arm's own shapes is a different document from a run that puts
# several servers side by side, so the order each wants differs and the default
# follows the run rather than the harness. It is resolved above the header,
# which reports it — see the note there.
#
# **Interleaved** (`ORDER=interleaved`) starts every arm inside every round
# and rotates which arm goes first, so a drift of *any* shape lands on every
# arm equally often. A cross-server ratio is a ratio, so it wants the
# interleaved order. The survey of one server's own shapes does not compare
# arms against each other, so it is happy either way - and blocked, because it
# makes one arm's memory profile a contiguous run rather than something
# interleaved with four others.

# The cells, as (arm|workers|opcache|children). Built once, so the rotation
# has a stable order to work with.
declare -a CELLS=()
for arm in "${ARMS_LIST[@]}"; do
    for n in $(workers_list_for "$arm"); do
        for mode in ${OPCACHE_MODES//,/ }; do
            for children in $(children_list_for "$arm"); do
                CELLS+=("$arm|$n|$mode|$children")
            done
        done
    done
done
N_CELLS=${#CELLS[@]}
[ "$N_CELLS" -gt 0 ] || fail "no cells to measure"

ROUND_NOW=1

run_cell_blocked() { # arm n mode children
    local arm="$1" n="$2" mode="$3" children="$4"

    echo
    echo "=============================================================="
    echo " ARM $arm"
    echo "=============================================================="
    echo "--------------------------------------------------------------"
    echo " $arm  workers=$n  opcache=$mode  children=$children"
    echo "--------------------------------------------------------------"

    php_processes="$(php_processes "$arm" "$n" "$children")"
    if [ "$php_processes" -gt "$MAX_PHP_PROCESSES" ]; then
        echo "  NOT MEASURED: $php_processes PHP processes exceeds MAX_PHP_PROCESSES=$MAX_PHP_PROCESSES"
        echo "SKIP $arm w=$n $mode c=$children: $php_processes processes over the cap" >> "$META"
        return 0
    fi
    # `-` is the sentinel for "this arm has no children axis", so the value
    # that reaches a config or a TSV is `recorded_children`, never the
    # sentinel itself.
    CHILDREN="$(recorded_children "$children")"

    start_arm "$arm" "$n" "$mode"

    # Readiness and the page check are per-endpoint, and they have to happen
    # before the first measurement of *any* page: a cell whose `/echo` is fine and
    # whose `/api/items` is a 404 would otherwise spend the whole run recording a
    # not-found page as a throughput number. The first requested page gates the
    # arm; every other page is checked at its own warmup, which fails the cell
    # loudly rather than quietly measuring the wrong body.
    local path
    for path in ${ENDPOINTS//,/ }; do
        if ! wait_ready "$(port_of "$arm")" "$path"; then
            echo "  NOT MEASURED: never answered 200 on $(port_of "$arm")$path"
            tail -6 "$LOG/$arm-$n-$mode.log" 2>/dev/null | sed 's/^/    /'
            echo "SKIP $arm w=$n $mode: not ready on $path" >> "$META"
            stop_arm
            return 0
        fi
        if ! sanity_page "$(port_of "$arm")" "$path"; then
            echo "  NOT MEASURED: $path did not render"
            echo "SKIP $arm w=$n $mode: bad page $path" >> "$META"
            stop_arm
            return 0
        fi
        # First touch: compiles every file under the ON modes, wakes every worker
        # under the cold ones. Not part of any measurement.
        run_wrk /dev/null -t"$THREADS" -c"$THREADS" -d"$WARMUP" \
            "$(client_url "$(port_of "$arm")" "$path")"
    done
    if ! assert_tls_live "$arm" "$n" "$mode"; then
        echo "  NOT MEASURED: the arm's TLS listener could not be proved"
        stop_arm
        return 0
    fi
    if ! assert_mode_live "$arm" "$n" "$mode"; then
        echo "  NOT MEASURED: the opcache mode could not be proved"
        stop_arm
        return 0
    fi
    if ! assert_arm_shape "$arm" "$n" "$mode" "$CHILDREN"; then
        echo "  NOT MEASURED: the arm's own shape could not be proved"
        stop_arm
        return 0
    fi

    # Boot footprint: what this configuration costs before it serves
    # anything. That is the number a host is sized from.
    record_mem "$arm" "$n" "$mode" boot 0 "$CHILDREN"

    measure_arm_round "$arm" "$n" "$mode" "$children"
    finish_arm "$arm" "$n" "$mode" "$children"
}

# One round of one already-started cell: every concurrency level, then the memory
# sample. Split out of run_cell_blocked so the interleaved order can revisit a
# cell for its second round WITHOUT restarting the server.
measure_arm_round() { # arm n mode children
    local arm="$1" n="$2" mode="$3" children="$4"
    local conc tl threads path
    for path in ${ENDPOINTS//,/ }; do
        for conc in ${CONC//,/ }; do
            for tl in $TLIST; do
                # `tc` means "one client thread per concurrent request",
                # the historical harness convention; `tN` (or a bare `N`)
                # is a fixed count.
                if [ "$tl" = "tc" ]; then
                    threads="$conc"
                else
                    threads="${tl#t}"
                fi
                # `ROUND_NOW` is the round this invocation measures. The blocked
                # order runs the rounds inside one cell; the interleaved order
                # runs one round of every cell before the next, which is the
                # whole point of the interleaving.
                run_cell "$arm" "$n" "$mode" "$conc" "$ROUND_NOW" "$threads" "$CHILDREN" "$path"
            done
        done
    done
}

finish_arm() { # arm n mode children
    local arm="$1" n="$2" mode="$3" children="$4"
    # After the hardest cell of the round, not between cells: a sample
    # taken mid-round would describe a pool that is still warming.
    record_mem "$arm" "$n" "$mode" post \
        "$(echo "${CONC//,/ }" | awk '{print $NF}')" "$CHILDREN"

    stop_arm
    echo "  done: $arm workers=$n opcache=$mode children=$children"
}

if [ "$ORDER" = "interleaved" ]; then
    # The rotation: round r starts at cell (r-1) mod N, so no cell is always
    # first and no cell is always last.
    #
    # Each round STARTS every cell again, and that is not incidental — it is the
    # mechanism. Interleaving means round 1 measures one round of every cell before
    # round 2 measures the next round of any of them, and the only way to do that
    # without keeping every arm resident at once (which would cost the memory of
    # all of them and change what each one has to itself) is to start a cell, take
    # one round, and stop it.
    #
    # The cost is real and worth stating: a `static` php-fpm pool and a `children`
    # pool spawn their processes at start, so each cell pays a spawn burst per
    # round. That burst is what `WARMUP` exists to absorb, and it is why a run
    # that is going to be published wants ROUNDS >= 3 — the first round of a cell
    # is the one most likely to be carrying it.
    #
    # Blocked order does the opposite: one cell, all of its rounds, then the next.
    # Use blocked for a survey of one server's own shapes (it keeps a shape's
    # memory profile contiguous) and interleaved when a number will be compared
    # across servers.
    for round in $(seq 1 "$ROUNDS"); do
        echo
        echo "=============================================================="
        echo " ROUND $round of $ROUNDS (interleaved, $N_CELLS cells, rotating)"
        echo "=============================================================="
        for k in $(seq 0 $((N_CELLS - 1))); do
            index=$(( (k + round - 1) % N_CELLS ))
            IFS='|' read -r arm n mode children <<< "${CELLS[$index]}"
            ROUND_NOW="$round"
            run_cell_blocked "$arm" "$n" "$mode" "$children"
        done
    done
else
    for arm in "${ARMS_LIST[@]}"; do
        for n in $(workers_list_for "$arm"); do
            for mode in ${OPCACHE_MODES//,/ }; do
                for children in $(children_list_for "$arm"); do
                    for round in $(seq 1 "$ROUNDS"); do
                        ROUND_NOW="$round"
                        run_cell_blocked "$arm" "$n" "$mode" "$children"
                    done
                done
            done
        done
    done
fi
stop_arm
cleanup_probe

echo
echo "=============================================================="
echo " results"
echo "=============================================================="
echo "  raw:    $RESULTS"
echo "  memory: $MEMFILE"
echo "  meta:   $META"
strays="$(ps -eo pid=,args= | awk '/php-cgi/ && $0 !~ /awk/ { n++ } END { print n+0 }')"
echo "  stray php-cgi processes after teardown: $strays"
echo
echo "  report: python3 scripts/matrix-report.py $RESULTS $MEMFILE"
