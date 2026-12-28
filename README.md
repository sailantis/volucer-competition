# volucer-competition

Twenty-two arms serving **one page over a network**, measured identically.

The first twelve are the cache, Swoole and nginx comparisons; the rest are the
in-process Volucer interpreters (`embedded_language`, `embedded_prefork`, their
per-request modes and their cached twins) and ePHPm, both the cold `per_request`
and warm `worker` shapes. The `rc.8` grid has all twenty-two arms, including the
two `volucer-embedded*-per-request-cache` twins first measured in that run.

The page is `GET /items` (and the published grid measures `/echo`, `/`, `/api/items-fast`
and `/items-fast`): one SQLite query through the azera ORM, rendered by a
ClarityEngine template, through a controller with middleware. It is the cheapest
route that still boots the framework container — and that is the point. On a handler
that returns a few dozen bytes every deployment model lands within ~10% of every
other, because a trivial request has nothing to keep warm. The gap appears in
proportion to what the application has to boot.

```bash
composer install
php seed.php
bash scripts/bench.sh                     # five arms, one at a time
bash scripts/run-full-matrix.sh           # the published grid
python3 scripts/bench-report.py           # the report and its charts
```

### The setup: client → network → server

The benchmark runs on two machines, not one:

| role | VM | what runs there |
|---|---|---|
| server | `192.168.9.138` (12 cores, 11 GiB) | the server under test (Volucer, RoadRunner, FrankenPHP, nginx + php-fpm or nginx `fastcgi_cache` + php-fpm) and all its PHP workers |
| client | `192.168.9.139` (12 cores, 8 GiB) | `wrk`, driven over SSH by `matrix.sh` (`CLIENT_SSH=root@192.168.9.139`) |

`matrix.sh` sends `wrk` to the client VM over SSH and points it at the server VM's
address (`CLIENT_TARGET_HOST=192.168.9.138`); the server arms bind `0.0.0.0` so the
client can reach them. Set `CLIENT_SSH=` (empty) to run `wrk` locally on the server
host instead.

**This makes the throughput numbers lower than the earlier same-host benchmarks.**
Every request now crosses a real network hop between the two VMs, and the load
generator no longer shares the server host's cores with the servers. That is the
deliberate trade: it is a more realistic deployment scenario than running `wrk` on
the same 12 cores as the server under test, and it keeps the load generator's CPU
from being charged to the server. **Absolute rps from earlier same-host runs are
therefore not comparable with the current ones; the ratios between arms measured in
the same run are what survive.**

The published grid (`results/matrix-0.10.0-rc.8/full-22-arms`, five interleaved rounds
of 10 s per cell at c=64/128/256/384, opcache and JIT on) is the 22-arm run. The twelve
arms of `matrix-0.10.0-rc.2` are joined by the embedded and ePHPm arms (including the
cached per-request twins), so the same
harness puts the in-process interpreters and ePHPm beside the cache, Swoole and nginx
comparisons. The configuration list below is the published grid (`run-full-matrix.sh`);
the peak and scaling notes that follow it are from the confirmation runs (two
interleaved rounds on `/echo` and `/items-fast`, opcache on):

- `volucer-attach` at `32,64`; `volucer-attach-cache` at `12`
- `volucer-prefork` (one master, `children = 12,32,64`); `volucer-prefork-cache`
  (`children = 12,32,64`)
- `volucer-embedded` at `12`; `volucer-embedded-cache` at `8`
- `volucer-embedded-prefork` at `10`; `volucer-embedded-prefork-cache` at `10`
- `volucer-embedded-per-request` at `12,16`;
  `volucer-embedded-per-request-cache` at `12,16`;
  `volucer-embedded-prefork-per-request` at `12,16`;
  `volucer-embedded-prefork-per-request-cache` at `12,16`
- `swoole-upstream` at `12`; `swoole-upstream-cache` at `12,32`
- `nginx-swoole` at `12`; `nginx-swoole-cache` at `12,32`
- `rr` at `12,32`; `frankenphp` at `4,8`; `fpm` at `32,64`; `fpm-cache` at `32,64`
- `ephpm-per-request` at `16,24`; `ephpm-worker` at `16,24`
- concurrency: `64,128,256,384`

The cache arms use an **85 % hit / 15 % origin** mix (`CACHE_MISS_PERCENT=15`;
the earlier confirmation runs quoted below used 90/10, so their absolute cache rps
are not directly comparable with the 85/15 grid). The Volucer cache arms are flat
or best at 12, `fpm-cache` peaks at 32, the warm arms gain up to 64, and
`rr`/`fpm`/`prefork` plateau by 32–64; 96 added nothing on any arm and inflated `rr`
memory (2.4 GiB PSS at w=96 against 0.9 GiB at w=32).
`volucer-attach-cache` loses 7–9% going 12 → 32, `swoole-upstream` peaks at 12 (32
loses ~3–8%), and `rr` peaks at 32 (w=12 loses ~15% on `/items-fast`).
`frankenphp` was re-swept at 4/8/12/16 with JIT on: it peaks at 4–8 threads (72k
`/echo`, 19.5k `/items-fast`), loses ~35% by 12, and at w=12 stalled to zero
requests in three cells again — the same instability recorded in the historical
run. On `/items-fast` the cache arms need enough origin capacity:
`prefork-cache` at `children = 12` is ~20% behind `children = 32` (64k against 77k).

**A second benchmark lives in [`benchmarks/languages/`](benchmarks/languages/README.md)** and is
not part of any grid above: six arms, one constant page, answering what volucer's `attach` costs
against its `upstream` per language — PHP, Python and Ruby on the worker channel, Python, Ruby and
Node.js behind an HTTP origin. It has its own harness, its own origin-server sweep and its own
report, and it touches nothing in this file's tables.

This repository measures; it does not argue. Where a number appears in prose it is a
median of interleaved rounds on one server host (with `wrk` on the separate client
host), and the rows behind it are committed beside it. **Absolute throughput is a
property of the host and the setup; every conclusion here is a ratio** — between two
arms in the same round, or between two configurations of one arm. Ratios survive a
host change; absolute figures do not, and the same-host numbers predate the
client → network → server setup described above.

## The arms

| arm | server | model | transport |
|---|---|---|---|
| `volucer-attach` | volucer `attach` | warm — booted once | unix relay + fork |
| `volucer-attach-cache` | volucer `attach` + `[server.cache]` (disk driver) | warm — booted once | unix relay + fork, 85 % hit / 15 % origin |
| `volucer-prefork` | volucer `spawn_cgi` | cold — booted per request | unix, one master + `children` |
| `volucer-prefork-cache` | volucer `spawn_cgi` + `[server.cache]` (disk driver) | cold — booted per request | unix, one master + `children`, 85 % hit / 15 % origin |
| `swoole-upstream` | volucer `upstream` → Swoole BASE | warm origin behind volucer | HTTP hop |
| `swoole-upstream-cache` | volucer `upstream` → Swoole BASE + `[server.cache]` (disk driver) | warm origin behind volucer | HTTP hop, 85 % hit / 15 % origin |
| `rr` | RoadRunner `worker` | warm — booted once | pipe |
| `frankenphp` | FrankenPHP | warm — **PHP embedded** | in-process |
| `fpm` | nginx + php-fpm | cold — booted per request | unix socket |
| `fpm-cache` | nginx `fastcgi_cache` + php-fpm | cold origin, cache hits at nginx | unix socket, 85 % hit / 15 % origin |
| `nginx-swoole` | nginx → Swoole BASE | warm origin behind nginx | HTTP proxy |
| `nginx-swoole-cache` | nginx `proxy_cache` → Swoole BASE | warm origin, cache hits at nginx | HTTP proxy, 85 % hit / 15 % origin |
| `volucer-embedded` | volucer `embedded_language` | warm — interpreter in-process, `lanes` | in-process |
| `volucer-embedded-cache` | volucer `embedded_language` + `[server.cache]` (disk driver) | warm — interpreter in-process | in-process, 85 % hit / 15 % origin |
| `volucer-embedded-prefork` | volucer `embedded_prefork` | warm — forked NTS interpreter | in-process |
| `volucer-embedded-prefork-cache` | volucer `embedded_prefork` + `[server.cache]` (default scope `scope = "worker"`, disk driver, one cache per worker) | warm — forked NTS interpreter | in-process, 85 % hit / 15 % origin |
| `volucer-embedded-per-request` | volucer `embedded_language`, `mode = "per_request"` | cold — full PHP lifecycle per request | in-process |
| `volucer-embedded-per-request-cache` | volucer `embedded_language`, `mode = "per_request"` + `[server.cache]` (disk driver) | cold origin, cache hits in Volucer | in-process, 85 % hit / 15 % origin |
| `volucer-embedded-prefork-per-request` | volucer `embedded_prefork`, `mode = "per_request"` | cold — per-request lifecycle, NTS interpreter per forked worker | in-process |
| `volucer-embedded-prefork-per-request-cache` | volucer `embedded_prefork`, `mode = "per_request"` + `[server.cache]` (default scope `scope = "worker"`, disk driver, one cache per worker) | cold origin, cache hits in Volucer | in-process, 85 % hit / 15 % origin |
| `ephpm-per-request` | ePHPm `mode = "per_request"` | cold — one PHP thread per in-flight request | in-process |
| `ephpm-worker` | ePHPm `mode = "worker"` | warm — boots `public/ephpm-worker.php` once per worker | in-process |

nginx's built-in `fastcgi_cache` is the fair counterpart to Volucer's `[server.cache]`
and Swoole's cached arm. `fpm-cache` uses the same cache path as every other cache
arm in `matrix.sh`: a long TTL plus 15 % of requests carrying
`X-Bench-Cache-Bypass`, mapped to nginx's `fastcgi_cache_bypass` and `fastcgi_no_cache`
so the origin share is an exact 15 % (`CACHE_MISS_PERCENT=15`). nginx rejects millisecond TTLs (`fastcgi_cache_valid`
only accepts s/m/h/d/w/M/y); the TTL is long anyway, so the hit/origin mix comes from
the bypass ratio, not from expiry.

The server VM uses a private nginx 1.30.9 (nginx.org stable package, extracted to
`~/bin/nginx`); `matrix.sh` prefers that binary when present and falls back to the
distro's nginx otherwise. The Ubuntu 24.04 distro package is 1.24.0.

`nginx-swoole` puts nginx's `proxy_pass` in front of a standalone Swoole BASE
server, with `nginx-swoole-cache` adding nginx's `proxy_cache` at the same 85/15
bypass mix used by all the other cache arms. `workers` remains the Swoole worker
count; nginx uses the same `NGINX_WORKERS` setting as the `fpm` arms.

`volucer-worker` and `volucer-unix` (the warm `worker` shapes) remain runnable through
`ARMS=...` but are no longer in the default matrix; the default `ARMS` is the twenty-two
above.

### Embedded, per-request and ePHPm arms

These ten are in the published grid, all ten in `matrix-0.10.0-rc.8/full-22-arms`. They
exist to put the
in-process interpreters and the cold model of one server on the same tables:

| arm | server | model | needs |
|---|---|---|---|
| `volucer-embedded-per-request` | volucer `embedded_language`, `mode = "per_request"` | cold — full PHP lifecycle per request, interpreter in-process | `EMBEDDED_MODULE` |
| `volucer-embedded-per-request-cache` | volucer `embedded_language`, `mode = "per_request"` + `[server.cache]` (disk driver) | cold origin behind an HTTP cache, interpreter in-process | `EMBEDDED_MODULE` |
| `volucer-embedded-prefork-per-request` | volucer `embedded_prefork`, `mode = "per_request"` | cold — per-request lifecycle, NTS interpreter per forked worker | `EMBEDDED_PREFORK_MODULE` |
| `volucer-embedded-prefork-per-request-cache` | volucer `embedded_prefork`, `mode = "per_request"` + `[server.cache]` (default scope `scope = "worker"`, disk driver, one cache per worker) | cold origin behind an HTTP cache, NTS interpreter per forked worker | `EMBEDDED_PREFORK_MODULE` |
| `ephpm-per-request` | ePHPm `mode = "per_request"` | cold — one PHP thread per in-flight request | `EPHPM` binary |
| `ephpm-worker` | ePHPm `mode = "worker"` | warm — boots `public/ephpm-worker.php` once per worker | `EPHPM` binary |

The `volucer-embedded*-per-request` arms are the same backends as
`volucer-embedded` / `volucer-embedded-prefork` with `mode = "per_request"`: no
`entrypoint` is set, the script comes from each request's `SCRIPT_FILENAME` through
the front controller (`public/index.php`), and the framework boot is paid per request.
The harness proves the mode from `volucer check` (`per_request` in the resolved
configuration and `per-request reset: yes`) rather than assuming it. The two
`-per-request-cache` twins add `[server.cache]` in front of the same per-request
backend at the same 85 % hit / 15 % origin mix as every other cache arm; the prefork
twin uses `scope = "worker"` (the default: one cache per worker process) with the disk
driver, as its warm `volucer-embedded-prefork-cache` twin does. They give the
`per-request + cache` model four arms instead of two (`volucer-prefork-cache`,
`fpm-cache` plus these two).

`ephpm-per-request` and `ephpm-worker` put ePHPm in front of the same application:
`workers` in the table is ePHPm's `[php] concurrency` (PHP threads in one process).
`ephpm-worker` boots `public/ephpm-worker.php` once per worker and loops on
`\Ephpm\Worker\take_request()`; `max_requests = 0` disables ePHPm's 10 000-request
recycle. ePHPm has no HTTP cache, so neither has a cached twin. The effective OPcache
mode and JIT mode are read back per cell: for `ephpm-per-request` and the
`-per-request` embedded arms (cached and uncached) from a probe request
(`/bench-ini-probe.php`, a non-dot name because ePHPm's dotfile gate and volucer's router
refuse dot-paths before PHP), for `ephpm-worker` from the worker's boot line in its log.
ePHPm's segment sizes are pinned to PHP's own defaults (128 MB / 8 MB / 10000 files) —
the same values the NTS/FPM arms get from the host's conf.d — rather than its
serve-mode autotune.

```bash
ARMS=volucer-embedded-per-request,volucer-embedded-prefork-per-request,ephpm-per-request,ephpm-worker \
  WORKERS_LIST=12 CONC=64,128,256,384 ENDPOINTS=/echo,/,/api/items-fast,/items-fast \
  OPCACHE_MODES=on ROUNDS=2 DUR=3s bash scripts/matrix.sh
```

The cached per-request twins run the same way with `[server.cache]` in front:

```bash
ARMS=volucer-embedded-per-request-cache,volucer-embedded-prefork-per-request-cache \
  WORKERS_LIST=12 CONC=64,128,256,384 ENDPOINTS=/echo,/,/api/items-fast,/items-fast \
  OPCACHE_MODES=on ROUNDS=2 DUR=3s bash scripts/matrix.sh
```

### Cache storage: disk by default, memory as a twin

The default Volucer cache arms (`volucer-attach-cache`, `volucer-prefork-cache`,
`swoole-upstream-cache`, and the `volucer-embedded*` cache arms including the
`embedded_prefork` ones) use `[server.cache] driver = "disk"` with a per-cell directory
under `$RUNDIR/cache/` (cleared on start, like the nginx cache arms). That puts Volucer's
cache on the same file-backed footing as nginx's `fastcgi_cache`/`proxy_cache` instead
of giving it an in-heap cache advantage, and it is the driver a deployment sizes for
capacity (entries live in files, not in process memory). The `embedded_prefork` cache
arms also leave `scope` at its default (`worker`: one cache per worker process).

Each Volucer cache arm also has a `-memory` twin: `volucer-attach-cache-memory`,
`volucer-prefork-cache-memory` and `swoole-upstream-cache-memory`, setting
`driver = "memory"`. Everything else — backend shape, rule, 85/15 bypass mix — is
identical, so a memory-vs-disk comparison is paired by arm in one run. They are not in
the default `ARMS` list; pass them explicitly, e.g.:

```bash
ARMS=volucer-attach-cache,volucer-attach-cache-memory \
  WORKERS_LIST=32 CONC=64,128,256,384 ENDPOINTS=/echo,/,/api/items-fast,/items-fast \
  OPCACHE_MODES=on ROUNDS=2 DUR=3s bash scripts/matrix.sh
```

A like-for-like paired run measured disk and memory within noise (disk/memory median
0.998 over 48 cells, 0.96–1.07), and a full 12-arm run with the disk driver reproduced
the same ranking as the earlier memory-cache runs. Earlier `results/` rows and their
reports predate this switch and were measured with the memory driver.

Other arms the earlier grid measured are gone from the default matrix:

- **`volucer-tcp`** — the loopback-port transport, replaced by `volucer-unix`. `tcp`
  exists because it is the only warm shape that also runs on Windows, where a pipe is
  not available; on Linux, which is what every published run measured, it is a
  transport nobody deploys. The socket transport a Linux deployment actually gets is
  `unix`, and it is the arm that pairs with `worker`.
- **`volucer-fastcgi`** — `spawn_cgi` at one process per slot. `volucer-prefork` is the
  same cold path with `children`, which is the shape it is deployed in and the one that
  competes; `fastcgi` was spending ~20 minutes on a configuration the report draws no
  throughput conclusion from.
- **`volucer-external`** — volucer in front of a real php-fpm pool. It was a
  decomposition — the front-end at the cold model — rather than a candidate
  deployment, and on the client → network → server rig it tracked `fpm` within a few
  percent while costing an extra php-fpm pool and front end per cell. It was removed
  from `matrix.sh`; `fpm` remains as the cold reference.

Twenty-two arms are not twenty-two questions. Each pair isolates one variable, and only a pair
answers anything:

- **`volucer-worker` vs `volucer-unix`** — the transport. Same server, same model,
  same SAPI, same SDK call. A difference here is the transport and nothing else — and
  it is not small: see [`scripts/diag-transport.sh`](scripts/diag-transport.sh), which
  attributes it to a fixed per-round-trip cost in PHP's socket stream wrapper rather
  than to the Rust front-end.
- **`volucer-attach` vs `volucer-worker`** — the fork shape. One booted master with N
  inherited children, against N spawned processes that each pay their own boot and
  their own OPcache. This pair mixes the wire with the memory model, so it cannot
  alone say which of the two `attach`'s lead comes from; `worker` vs `unix` is the
  transport half of it, and the memory section is the other.
- **`volucer-attach-cache` vs `volucer-attach`**, and **`volucer-prefork-cache` vs
  `volucer-prefork`** — the HTTP cache at a fixed 85 % hit / 15 % origin mix, with the
  origin left otherwise identical (the cache is a `[server.cache]` table in front of
  the same backend).
- **`*-cache-memory` vs `*-cache`** — the cache storage driver at the same cache policy,
  backend and mix: `driver = "memory"` against the default `driver = "disk"` (one mapped
  file per variant).
- **`swoole-upstream-cache` vs `swoole-upstream`**, and **`swoole-upstream-cache` vs
  `volucer-attach-cache`** — Swoole behind Volucer with the same cache in front, so
  the comparison between the two origins is made at the same cache layer rather than
  only warm vs cached.
- **warm vs cold** — what the framework boot costs when it is paid per request instead
  of once.
- **`fpm-cache` vs `fpm`** — nginx's `fastcgi_cache` at the same 85 % hit / 15 %
  origin mix, and **`fpm-cache` vs `volucer-attach-cache` / `swoole-upstream-cache` /
  `volucer-prefork-cache`** — the reverse-proxy cache layer against Volucer's own.
- **`nginx-swoole` vs `swoole-upstream`** — the same Swoole BASE origin behind nginx
  instead of Volucer, and **`nginx-swoole-cache` vs `swoole-upstream-cache`** — the
  same cached comparison with nginx's `proxy_cache` instead of Volucer's cache.
- **`fpm` vs `volucer-prefork`** — the server implementation at the same cold model,
  same SAPI, same transport, same process count.
- **`rr` vs `volucer-worker`** — the server implementation at the same warm model.
- **`frankenphp` vs the rest** — embedding against spawning. It is the only server here
  that runs PHP inside its own process. It is the alternative volucer rejects on
  principle, so it is the number that principle is traded against.

**One confound is stated rather than hidden:** the popular warm arm is both warm *and*
relayed, so warm-vs-cold mixes the model with the transport. That mixed comparison is
still the commercially interesting one — it is the two deployment models as they are
actually deployed — but a claim about the transport alone has to come from the pair
that holds the model equal.

## The result

Each arm at the configuration it measured **best**, as a factor against the fastest arm
in that column. This is the shape a benchmark page reports, and it is the honest one:
the programs do not peak together, so holding everything at one setting would show a
server at a configuration it measured worse than it can do.

### The current grid: `results/matrix-0.10.0-rc.8/full-22-arms`

Twenty-two arms — the twelve of `matrix-0.10.0-rc.2` (the warm `attach` and Swoole
shapes, the cold `spawn_cgi` pool, RoadRunner, FrankenPHP, nginx + php-fpm,
nginx → Swoole and their cache twins) plus the eight in-process embedded Volucer arms
(`embedded_language`, `embedded_prefork`, their cache twins and their cached and
uncached per-request modes) and the two ePHPm arms (`per_request` and `worker`) — over
`/echo`, `/`, `/api/items-fast` and `/items-fast`, c=64/128/256/384, five interleaved
10 s rounds, JIT on, every cache arm at a fixed **85 % hit / 15 % origin** mix (disk
driver, and the `embedded_prefork` cache arms at their default worker scope), Volucer
`0.10.0-rc.8` (`33d5117b`, tagged `v0.10.0-rc.8`), PHP 8.5.11, Swoole 6.2.3, RoadRunner 3.0.1,
FrankenPHP v1.13.4, nginx 1.30.9, ePHPm 0.20.1, on 12 cores. It is the run both the
published page and the landing page are built from. The two `-per-request-cache` twins
are measured for the first time in this grid, and two `swoole-upstream` w=12 c=64 cells
were re-measured and spliced after the first run's rounds drifted; see
`results/matrix-0.10.0-rc.8/swoole-c64-rerun/`.

Factor against the fastest arm **in that route** (so a cached route and an uncached
route are not in the same column — read the four columns independently; the fastest arm
differs per column because the arms peak differently):

| arm | `/echo` | `/` | `/api/items-fast` | `/items-fast` | best config (route-dependent) |
|---|---:|---:|---:|---:|---|
| `volucer-embedded-prefork-cache` | **1.00x** | **1.00x** | **1.00x** | **1.00x** | w=10, c=384 |
| `volucer-embedded-prefork` | 1.52x | 1.63x | 2.41x | 2.94x | w=10, c=256–384 |
| `volucer-embedded-cache` | 1.69x | 1.48x | 1.36x | 1.09x | w=8, c=256–384 |
| `swoole-upstream-cache` | 1.71x | 1.52x | 1.38x | 1.25x | w=12–32, c=256–384 |
| `volucer-attach-cache` | 1.87x | 1.72x | 1.66x | 1.69x | w=12, c=128–256 |
| `volucer-embedded` | 1.90x | 1.74x | 2.16x | 2.56x | w=12, c=256–384 |
| `volucer-embedded-per-request-cache` | 2.06x | 2.33x | 3.59x | 3.44x | w=12–16, c=384 |
| `volucer-embedded-prefork-per-request-cache` | 2.21x | 2.53x | 4.00x | 3.71x | w=12–16, c=256–384 |
| `nginx-swoole-cache` | 2.25x | 1.99x | 1.84x | 1.58x | w=12–32, c=128–256 |
| `volucer-prefork-cache` | 2.58x | 2.81x | 4.24x | 4.03x | w=1, c=128–256 |
| `ephpm-worker` | 2.62x | 2.46x | 2.79x | 3.01x | w=16–24, c=128–256 |
| `fpm-cache` | 2.69x | 3.07x | 4.38x | 4.10x | w=32, c=128–256 |
| `swoole-upstream` | 2.73x | 2.51x | 2.95x | 3.40x | w=12, c=256–384 |
| `nginx-swoole` | 2.82x | 2.56x | 2.64x | 3.19x | w=12, c=128–384 |
| `volucer-attach` | 3.74x | 3.73x | 4.44x | 5.02x | w=64, c=128 |
| `frankenphp` | 5.43x | 11.91x | 5.26x | 11.80x | w=4–8, c=256–384 |
| `volucer-embedded-per-request` | 6.46x | 8.14x | 16.01x | 16.11x | w=12–16, c=384 |
| `volucer-embedded-prefork-per-request` | 6.93x | 8.73x | 17.91x | 17.40x | w=12–16, c=128–256 |
| `rr` | 7.28x | 7.61x | 8.07x | 8.74x | w=32, c=384 |
| `ephpm-per-request` | 7.44x | 8.89x | 16.39x | 16.47x | w=24, c=128 |
| `volucer-prefork` | 9.15x | 10.56x | 19.99x | 19.44x | w=1, c=64–128 |
| `fpm` | 9.66x | 12.11x | 21.19x | 20.58x | w=64, c=128 |

What the grid says (rankings below are the absolute best cells, as printed in the table
above):

- **In-process Volucer is the fastest thing on the page.** `volucer-embedded-prefork-cache`
  leads every route — 396,229 on `/echo`, 316,403 on `/`, 292,600 on `/api/items-fast`,
  226,896 on `/items-fast` — with the uncached `volucer-embedded-prefork` second on
  `/echo` at 260,149 rps and first of the uncached arms on every route.
  `volucer-embedded-cache` and `swoole-upstream-cache` are the next cache arms across
  the routes.
- **The two new cached per-request arms land between the warm caches and the cold
  ones.** `volucer-embedded-per-request-cache` is 192,809 on `/echo` and
  `volucer-embedded-prefork-per-request-cache` 179,356 — both ahead of
  `volucer-prefork-cache` (153,560) and `fpm-cache` (147,074) on the same route, and
  2.1–4.0× the reference across the four routes.
- **Cache is still the dominant term, and the Swoole origin behind it is third.**
  `swoole-upstream-cache` is 1.25–1.71× the reference across the four routes,
  `volucer-attach-cache` 1.66–1.87×, `nginx-swoole-cache` 1.58–2.25×.
- **`ephpm-worker` is fast and small, but behind the Swoole and nginx caches.**
  2.46–3.01× the reference. `ephpm-per-request` is 7.4–16.5×, near the cold
  `spawn_cgi`/`fpm` pools.
- **The per-request shapes trail their warm backends by 2.8–7.4×.** `volucer-embedded`
  at 181,430 rps on `/` against `volucer-embedded-per-request` at 38,893, and
  `ephpm-worker` at 128,689 against `ephpm-per-request` at 35,595: paying the framework
  boot per request costs more than the transport does.
- **`frankenphp` still inverts between routes** — 5.43× on `/echo`, 11.91× on `/` — and
  its w=8 c=64 cell no longer fails (no `FAIL` rows in this run).
- **Memory (PSS, MiB, post-run):** `volucer-embedded-prefork-cache` 83.3 at 10,
  `volucer-embedded-cache` 68.7 at 8, `volucer-embedded` 83.2 at 12,
  `volucer-embedded-per-request-cache` 70.4 at 12 / 76.6 at 16,
  `volucer-embedded-prefork-per-request-cache` 68.3 at 12 / 75.6 at 16,
  `volucer-attach-cache` 93.9 at 12, `swoole-upstream-cache` 139.2 at 32,
  `volucer-attach` 159.1 at 64, `rr` 862.8 at 32, `frankenphp` 157.6 at 8,
  `ephpm-worker` 116.7 at 16 and 131.0 at 24. The full table is in the published page;
  the numbers here are a summary of the same committed `memory.tsv`.

### Earlier grids (historical)

The published run before the cache/Swoole grid, `results/run85-scale-items-2` — eight
arms, 16/32/64 serving PHP processes, c=8/16/32/64, interleaved rounds, PHP 8.5.11 for
every arm, 12 cores (kept because the ratio columns below are still cited):

| arm | `/items` | best config |
|---|---:|---|
| `volucer-attach` | **1.00x** | w=32, c=64 |
| `volucer-worker` | 1.07x | w=16, c=64 |
| `volucer-unix` | 1.08x | w=16, c=64 |
| `rr` | 1.24x | w=32, c=64 |
| `frankenphp` | 1.61x | w=16, c=16 |
| `fpm` | 2.74x | w=64, c=64 |
| `volucer-prefork` | 2.93x | w=1, c=64 |
| `volucer-fastcgi` | 3.51x | w=32, c=64 |

And the same grid on the landing page, `results/run85-scale-root`:

| arm | `/` | best config |
|---|---:|---|
| `volucer-attach` | **1.00x** | w=16, c=64 |
| `volucer-worker` | 1.03x | w=16, c=64 |
| `volucer-unix` | 1.11x | w=16, c=64 |
| `rr` | 1.19x | w=32, c=64 |
| `frankenphp` | 2.11x | w=64, c=8 |
| `fpm` | 2.30x | w=64, c=64 |
| `volucer-prefork` | 2.67x | w=1, c=64 |
| `volucer-fastcgi` | 3.23x | w=16, c=64 |

The previous multi-endpoint run, `results/matrix-warm-modes` — five rounds, JIT on,
c=32/64/96, 8 arms, 1440 cells with 4 failed (`frankenphp` at w=32, its own documented
oversubscription). JIT and c=32..96 make it **not comparable in absolute terms** with
the two tables above — `attach` reads ~2.5x its `/items` rate there, because the older
grid measured no JIT — and the ratios are what it is for. It was superseded by
`matrix-0.10.0-rc.2`, which dropped the `worker`/`unix` shapes and added the cache,
Swoole and nginx-swoole arms at a lower concurrency range; the 2×2 below is still the
explanation of the warm transport and boot-model costs it measured:

| arm | `/echo` | `/` | `/api/items-fast` | `/items-fast` |
|---|---:|---:|---:|---:|
| `volucer-attach` | **1.00x** | **1.00x** | **1.00x** | **1.00x** |
| `volucer-worker` | 1.14x | 1.16x | 1.15x | 1.11x |
| `volucer-unix` | 1.27x | 1.28x | 1.30x | 1.25x |
| `rr` | 1.48x | 1.62x | 1.51x | 1.54x |
| `frankenphp` | 1.56x | 3.07x | **1.17x** | 2.09x |
| `fpm` | 2.64x | 3.05x | 4.66x | 4.03x |
| `volucer-external` | 2.93x | 3.19x | 4.77x | 4.05x |
| `volucer-prefork` | 3.39x | 3.73x | 5.46x | 4.59x |

`attach` wins every route at w=32, and the three warm shapes rank
`attach` < `worker` < `unix` on all four — the ordering the 2×2 below predicts, and the
reason `worker` is in the grid at all. The previous run (`results/matrix-jit-5r`) could
not show it: it measured `tcp` instead of `unix` and `fastcgi` instead of `worker`, so
the only warm comparison in it was `attach` against a transport nobody deploys.

What those ratios say, and what they do not:

- **The cold/cold gap widens with the work the request does.** Against `fpm`,
  `attach` is 2.64x on a handler that returns a constant and 4.03x on the ORM page.
  What a cold SAPI pays is the framework boot, so the cost scales with the framework,
  not with the response size.
- **The warm arms do not cluster, and there are two separate effects in them.**
  `worker` (pipe) and `unix` (socket) are the same server, the same process model and
  the same SDK call, and the socket is **8–14% behind the pipe** at w=32 over the
  published grid's c=32/64/96, on every one of the four routes — consistently, in every
  round. `attach` is a further 8–20% ahead of `worker`, and it uses the *socket*. So
  one number cannot describe the warm arms at all; the three of them form a 2×2 that
  has to be read as two axes:

  | arm | transport | interpreter/OPcache | PHP CPU per request |
  |---|---|---|---:|
  | `volucer-worker` | pipe | one per worker | 46.2 µs |
  | `volucer-unix` | unix socket | one per worker | **56.8 µs** |
  | `volucer-attach` | unix socket | **one, forked** | **35.0 µs** |

  Reading down each column gives one effect each:

  * **the transport is worth ~10.6 µs per request** (`worker` vs `unix`, memory model
    held equal). Reproduced in isolation, off the server entirely, as a *fixed* cost
    — 5.6 µs per round trip at every payload size from 160 B to 4 KiB
    (`scripts/diag-transport.sh`). A fixed cost is a round trip rather than a copy, and
    the syscall counts say which: PHP's socket wrapper calls `poll` before each read,
    so a socket request makes three kernel calls where a pipe makes two.
  * **the memory model is worth ~21.8 µs per request** (`unix` vs `attach`, transport
    held equal — both are sockets). This is the larger of the two and it is not
    obvious from the throughput alone: 32 separately booted workers each map and fault
    their own copy of the interpreter and of the OPcache segment (621 MiB PSS at boot,
    716 MiB under load), where the forked pool holds one of each (81 MiB, 100 MiB).
    The bill for that is paid in cache misses on the request path.

  The consequence for the earlier reading of this grid: "the transport is not what
  separates the warm arms" was half right. The transport is *a* real cost, and it is
  the *smaller* half — `attach` is the fastest arm despite using the slower transport,
  which is exactly what the 2×2 predicts and what the previous three-arm comparison,
  missing `worker`, could not show.

  The worker-CPU column is `scripts/diag-transport.sh` at w=32/c=96: summed
  `utime + stime` over the arm's whole process tree between two samples, divided by the
  requests `wrk` served in the same window. It is a *proportion* of one host's
  per-request cost, not a constant — the ratios are what survive a host change, and
  they are the reason the two rows above can be attributed at all.
- **`frankenphp` inverts.** It is the second-fastest arm on the API route at 1.17x
  and nearly the slowest on `/` at 3.07x. It is also non-monotonic in workers: a single OS
  process at every setting whose `num` is worker *threads*, so above 12 it
  oversubscribes this host, and its best config is w=8 here and w=16 or w=64 in earlier
  runs. A single "FrankenPHP factor" would be a fiction — and the arm is genuinely
  unstable at w=32, where 4 of its 96 cells returned zero requests and one more quoted a
  median only one of five rounds supported. That instability is the arm's own measured
  property, not noise in the harness: p50/p99 stay flat across the collapsing rounds, so
  fewer requests were issued rather than answered more slowly.
- **`volucer-external` was removed from the matrix.** In earlier runs it sat with
  `fpm`, not with the warm arms: it owns no PHP, so it pays the cold boot too, and it
  is a decomposition (what the front-end costs when PHP is held constant) rather than
  a candidate deployment.

The published page — with the absolute numbers, the round-paired ranges and the memory
section — is `12-BENCHMARKS.md` in the volucer repository, generated from those exact
rows by `scripts/bench-report.py`. It is the only place the figures live: a table
copied into this file is a second copy, and the second copy is the one that goes stale.

That page draws **all four** routes the grid measured, one section each, in the order
`/echo`, `/`, `/api/items-fast`, `/items-fast`. The order is the amount of application
work behind the request: a constant handler through the full HTTP path, then one
rendered template with no database, then the same two data routes the landing page
draws. `/` sits second because it is the first route where the framework does anything
— reading it straight after `/echo` is what separates the cost of the HTTP path from
the cost of building a page — and because it is the route where the ranking changes
most, which the column for it above shows and a single-route page could not.

The **landing page** draws the same four routes — `/echo`, `/`, `/items-fast` and
`/api/items-fast` — as two throughput charts each, one per boot model, and a
switch above them showing one route at a time. Four routes rather than one because the
servers do not rank the same way on all of them: the gap is widest on a constant handler,
narrows once a template has to be rendered, and narrows again once the request touches a
database, and publishing only the wide end would be choosing the flattering number over
the representative one. `HOMEPAGE_THROUGHPUT_ENDPOINTS` carries the same order as
`DOCS_ROUTE_ORDER`, so a reader following the link from a landing-page chart to the
report finds that route in the place they expect it. `/items` and `/api/items` are left
to the documentation page, where the framework's own cost is the subject.

The data routes on the landing page are the *unhydrated* ones, and that is deliberate:
hydration is a property of the framework, not of the server, so drawing a hydrating
route beside an unhydrated one would put a second variable between two charts that are
supposed to compare servers. `/api/items-fast` and `/items-fast` differ only in JSON
serialization versus a template.

The two boot models are `HOMEPAGE_MODELS` in `scripts/bench-report.py`, and the two cache
sections inside each of them are `HOMEPAGE_SECTIONS`:

| boot model | cached section | uncached section | what it means |
| --- | --- | --- | --- |
| `warm` | `volucer-attach-cache`, `volucer-embedded-cache`, `volucer-embedded-prefork-cache`, `swoole-upstream-cache`, `nginx-swoole-cache` | `volucer-attach`, `volucer-embedded`, `volucer-embedded-prefork`, `swoole-upstream`, `nginx-swoole`, `ephpm-worker`, `rr`, `frankenphp`, the older `volucer-worker`/`volucer-unix` | PHP boots once per worker and every request is served from that built state — cached or uncached |
| `per-request` | `volucer-prefork-cache`, `volucer-embedded-per-request-cache`, `volucer-embedded-prefork-per-request-cache`, `fpm-cache` | `volucer-prefork`, `volucer-embedded-per-request`, `volucer-embedded-prefork-per-request`, `fpm`, `ephpm-per-request` | PHP boots on every request — the harness calls these `cold` for the CGI/FPM pools and `per_request` for the embedded/ePHPm arms; both are the same effect, so the page ranks them together and calls the model `per-request`, saying `cold` beside it |

Inside a chart the cached arms are one section and the uncached arms another, drawn one
above the other — "Behind an HTTP cache" then "Uncached" — and each section ranks only its
own arms. A single ranking across both sections would put a cache beside the origin it
sits in front of and make the cache read as a faster server rather than as a layer in
front of the same server; a single chart across both boot models would rank a pool that
boots PHP per request against a resident worker. The two sections share one axis and one
dashed reference line, and the reference is the fastest arm anywhere in the chart —
cached or uncached. There are **no memory charts on the landing page**; memory is the
report's subject, where it is drawn as a ranked list with the factor against the smallest
deployment.

Each section draws the **five fastest arms of that section on that route**, ranked by
requests per second — `HOMEPAGE_TOP` in `scripts/bench-report.py`. The ranking is per
route and per section because the order is not the same everywhere:
`volucer-embedded` leads the warm uncached section on the data routes while
`volucer-embedded-prefork` leads it on `/echo` and `/`, and both cache sections change
order once the query touches a database. That is why the page draws a handful of bars per
chart rather than a fixed program list: the landing page is the answer, not the grid — the
report compares all its measured arms at every size, which is what the link underneath the
charts is for. A boot model with fewer than two measured arms on a route draws no chart,
and a section with fewer than `HOMEPAGE_TOP` measured arms draws the ones it has:
`per-request`'s cached section has four arms measured in `rc.8` (the two
`-per-request-cache` embedded twins plus `volucer-prefork-cache` and `fpm-cache`) and
draws all four. The bars are drawn full width and stacked, one boot model at a time per route, and every
chart is drawn at the full column width so the labels stay legible.

Each chart is a ranked list of horizontal bars, the shape the report uses: a bar from
zero on a shared axis, the rate printed beside it, the factor relative to the chart's
fastest arm, and a whisker for the arm's own stretch across its rounds — slowest to
fastest, with the dot at the median — so a narrow range reads as a stable arm and the
reference gets the same whisker as everyone else. The arm's title on the left is
drawn in the arm's own colour, nudged toward black or white until it clears the WCAG AA
contrast ratio on its card, so a row reads as one thing and the two shades of a cache
pair stay distinguishable. The chart carries a light and a dark style block and follows
the reader's colour scheme, the way the product illustration does.

Each bar is labelled in three lines: the program and shape on one line
(`volucer - attach`, `volucer - embedded`, `volucer -> Swoole`, `nginx -> Swoole`), the
shape within its model under it (`unix relay`, `in-process, lanes`, `forked pool`,
`PHP threads`, `HTTP origin`), and the load it was measured at under that
(`12 procs at c=256`, or `32 children at c=256` for a forked `spawn_cgi` pool). The boot
model and the cache layer are on the chart's heading and title rather than repeated under
every bar, so two bars in one chart never look like different models. Splitting the label
that way is what makes the bars tellable apart — the earlier chart had `swoole upstream`
and `swoole + cache` without showing that Volucer served them, and four Volucer shapes
would have all been "volucer". An arm the run did not measure is dropped rather than drawn
empty, so a grid that stops measuring an arm still publishes a correct page.

The report's own charts use the same program-and-shape split on the left (`volucer -
attach`, `volucer - prefork`, `nginx -> Swoole`, …) with the model and process count on
the line below, because a chart has no model column to tell two rows of the same server
apart — the table beside it still carries the long server name. Its memory chart uses
the same ranked-row layout as a throughput chart: one row per deployment and sizing
number, smallest PSS first, with the factor against the smallest deployment and a
range of the cell's samples. That replaced a grouped chart of one bar per arm at every
tier, which at twenty arms was a wall of adjacent colour swatches rather than a
ranking.

Every chart URL carries a `?v=<hash>` query: a ten-hex SHA-256 prefix of the SVG's own
bytes, appended by the generator to the report's Markdown links and to the homepage
partial's `<img src>`. The charts are static files served with long cache lifetimes, so
without a query that changes with the bytes a regenerated chart would keep being served
from a browser's cache under the same filename.

The section works without JS. Every panel is rendered visible and only script hides
one, so a failed bundle leaves the routes stacked — the layout the page had before the
switch — rather than one pair surrounded by blank boxes.

Which run feeds each destination is `results/benchmarks.tsv`. Which **competition**
each route answers is `results/competitions.tsv` — one registry, read by both
`bench-report.py` (the published report and the landing page) and `matrix-report.py`
(the raw per-run report), because the two are views of one set of measurements and
two names for one route is how a reader concludes they are looking at different
numbers.

A registry row carries three things per route: a `slug` (`C4`) that a reader cites
and that never moves, a short `label` for a tab, and a one-sentence `note` for the
paragraph beside its charts. The note starts with a capital and ends with a period
because it stands alone — it used to be a lowercase clause interpolated mid-sentence,
and the punctuation is asserted rather than applied in CSS, since `text-transform`
would capitalise every word and would leave the copyable text lowercase regardless.

`/items` and `/items-fast` share one label on purpose, and so do `/api/items` and
`/api/items-fast`. Each pair is the same page from the same query through the same
template (or the same JSON serializer), producing the same result by a slightly
different route through the ORM, so each pair is one competition measured two ways —
the label does not pretend otherwise. What tells a reader which chart is which is the
slug on the tab (`C3` vs `C6`, `C4` vs `C5`) and the route on the title, both of which
stay.

The API pair exists because the single route was ambiguous. Five of the six
applications hydrate on their JSON list endpoint, Azera did not, and one route name
could not say which of the two it had measured. So the hydrating route kept the name
(`/api/items`, `C3`) and the unhydrated path became a route of its own
(`/api/items-fast`, `C6`). Both return byte-identical JSON; only the row shape differs.
The `matrix-jit-5r` grid was measured before the split, so its `/api/items` rows *are*
the unhydrated path — `PUBLISHED_PATH_ALIASES` in `scripts/bench-report.py` publishes
them as `C6`, and the alias expires on its own once a run records both routes. The
current run, `matrix-0.10.0-rc.8/full-22-arms`, records `/api/items-fast` directly, so
it publishes under its own name and the alias no longer applies to it.

**Why a ratio and not a rate.** `ddaada7` read 1-3% below `841c963` in every cell, and
the only change between them was four micro-optimizations whose own measurements
claimed no throughput. Re-derived from the two committed files: every arm fell *except*
the one the commits touched. Read as a ratio against a control arm — which cancels
whatever the host did underneath both — those four commits *improved* volucer's lead by
5.3% on `/`. A ratio that moves further than its own spread is the thing worth
explaining; a throughput delta of the same size is not.

## What the harness refuses to do

Every one of these is a wrong number this project published first:

- **No arm is measured until a real request succeeds** — HTTP 200 *and* rendered rows.
  A server that starts and answers 500 would otherwise publish a plausible figure for
  an arm that never ran the application. A cell that cannot be measured is `FAIL`,
  never a zero; and a cell whose retries all return zero is a failure, not a zero.
- **Every arm runs the same PHP.** `opcache.enable_cli` is read by php-cgi and ignored
  by php-fpm, so both are wrapped. This is not hypothetical: removing xdebug from this
  host's CLI package roughly **doubled** the two warm arms while the cold arms did not
  move — a difference of ini mistaken for a difference of server, on the one pair
  nobody had wrapped. `matrix.sh` refuses to start if xdebug or `psr` is loaded.
- **A freshly modified checkout is waited out.** `opcache.file_update_protection`
  defaults to 2 s and opcache declines to cache a newer file, which looks exactly like
  an opcache that does not persist. `filemtime()` is worse: PHP caches its own stat
  result, so a long-lived worker needs `clearstatcache()`.
- **RoadRunner is stopped by config path, not binary path.** Its argv is `./rr serve`,
  so a `pkill` on the resolved binary matches nothing and the worker survives into the
  next run holding its port.
- **Leftovers are caught per arm.** One host accumulated 68 orphans, each holding a
  port. The guard matches `-b` as its own word via `ps -eww` — the `-ww` is
  load-bearing, since without it a long wrapper command line is truncated — which never
  matches php-fpm's `php-fpm: pool www` children, so a host serving its own sites is
  neither counted nor reaped.
- **`max_requests = 0` means never recycle.** Reading it as "recycle after every
  request" is a mistake this project made, and it silently turns every warm arm cold.
- **The order is recorded.** Blocked order measures one arm's whole grid and then the
  next, so a host that drifts charges the drift to whichever arm ran last. The
  published runs are interleaved with a rotating start, and `meta.txt` states it,
  because it cannot be recovered from the rows by a reader who does not know the
  harness.
- **The Volucer binary must be a clean, traceable checkout — and for a published run,
  a release tag.** The binary lives in `target/release` and the checkout beside it is
  read before any cell runs: uncommitted changes, an untracked binary, a commit on
  neither `main` nor `origin/main` and not a tag, or (with `REQUIRE_TAG=1`, which
  `run-full-matrix.sh` sets) an untagged commit or a tag whose version disagrees with
  `volucer version` all refuse the run. `meta.txt` records the commit, tag and branch.
  This was a published wrong number first: the 20-arm grid was measured against
  `2f97ff2c`, the inline prefork reactor that had been reset out of `main` and lived
  only on an untracked VM branch, and was captioned as rc.3; the dropped change was
  later lifted back into `main`, released as rc.4 and reverted. `ALLOW_DIRTY`,
  `ALLOW_UNMERGED`, `ALLOW_UNRELEASED` and `ALLOW_UNTRACKED` exist for development
  sweeps and are recorded in `meta.txt` as `source guard: overrides in force`.

**When a ratio surprises you, measure whose CPU it is before theorising.** That is how
the largest finding here was made: a 10% throughput gap between two servers was a 3x
difference in *server* CPU per request, invisible in wall clock, and fixing it moved
the result more than any configuration change in the history of the harness.

### Runtime threads

Volucer's `[server] threads` default is now **half the cores, rounded up** — 6 on the
12-core server VM, for every Volucer arm. `matrix.sh` does not write `threads`, so every
Volucer arm runs that default, and `volucer check` prints the resolved value and where
it came from. Set `SERVER_THREADS=N` to pin a count for a sweep, or set
`TOKIO_WORKER_THREADS` to override the absent key.

The half-cores default was measured on the same rig in the operations guide's
[Sizing the runtime](https://github.com/sailantis/volucer/blob/main/docs/11-OPERATIONS.md#sizing-the-runtime)
section: with 12 `attach` workers and `/echo`, 6 threads answered 71–74k rps against
58k at one-per-core, and half the cores was best or within noise across 8–64 workers.
Two threads collapses `attach`, so the default is a midpoint on the plateau.

Two further caveats worth stating rather than leaving to be discovered. **There is one
runtime per listener**, so `TOKIO_WORKER_THREADS=4` on a deployment with `http` and
`https` together is eight front-end threads, and the per-pool runtimes (`attach`, socket
transport) are sized 2–4 from their slot count regardless of the variable. And the
`volucer-attach` arm — the fastest in every table here — is precisely the shape where
shrinking the runtime was measured *harmful*, because that front-end is CPU-bound rather
than waiting.

## Layout

```
BenchApp.php            the application: bootstrap once, dispatch, cleanup
public/index.php        the COLD entry point (the cold arms)
public/ephpm-worker.php the WARM entry point (ePHPm worker arm)
embedded-worker.php     the WARM entry point (volucer embedded arms)
worker.php              the WARM entry point (volucer warm arms)
roadrunner-worker.php   the WARM entry point (RoadRunner)
frankenphp-worker.php   the WARM entry point (FrankenPHP), PHP embedded in the server
seed.php                creates data/bench.sqlite
apps/azera/             the application, copied from azera-competition
conf/                   one stamped config per arm
```

The harness, in the order a reader needs it:

| script | what it is |
|---|---|
| `run-full-matrix.sh` | the published grid: arms, endpoints, process counts, concurrency |
| `matrix.sh` | the grid itself: workers x opcache x concurrency, with memory sampling |
| `matrix-report.py` | reads a matrix: medians, spread, opcache ratios, PSS/RSS tables |
| `bench.sh` | five arms one at a time (`P`, `T`, `U`, `R`, `F`) — the original sweep |
| `arms.sh` | the arm definitions every script sources |
| `ab-perf.sh` / `ab-report.py` | interleaved warm-arm pass: every arm inside one round |
| `ab-prefork-reactor.sh` | three-way A/B of `embedded_prefork`'s `reactor` key: reverted, `rc5-inline`, `rc5-threaded` |
| `bench-report.py` | the published page and its charts |
| `matrix_cells.py` | groups matrix rows into cells without merging two configurations |
| `compare_runs.py` | two sweeps side by side, cell by cell and ratio by ratio |

`bench.sh` predates the fork and embedded arms: it measures `P` (worker/pipe), `T`
(`spawn_cgi`/TCP), `U` (`spawn_cgi`/unix), `R` (RoadRunner), `F` (nginx + php-fpm) and
nothing else. `attach`, `prefork`, the cache arms, `swoole-upstream` and `frankenphp`
are `matrix.sh` arms, so a claim about any of them comes from the matrix, not from
`bench.sh`.

Two of the warm shapes are no longer in the published grid, and the reason is worth
keeping straight because the arms still exist and old runs still contain them:
`volucer-tcp` is the loopback-port transport, which is meaningful only on Windows —
where a socket is the default and a pipe is not available — and `volucer-fastcgi` is
`spawn_cgi` at one process per slot, which `volucer-prefork` supersedes on the published
page. Both remain runnable and both remain in `SERVER_ARMS` in `bench-report.py`, so a
run that measured them still renders; `run-full-matrix.sh` says why the current grid
does not.

Diagnostics, kept because each one settled a question that was otherwise argued:

| script | the question it answers |
|---|---|
| `diag-split.sh` | server CPU versus PHP-worker CPU, per arm |
| `diag-transport.sh` | what the socket transport costs, and whether it is a round trip or a copy |
| `diag-profile.sh` | `perf record`/`perf stat` on the server process, per-arm (`P`, `T`, `R`, `S` volucer→Swoole, `N` nginx→Swoole, `A` volucer-attach, `F` nginx+php-fpm), flat symbol report plus front/origin CPU per request, rps and p99 |
| `diag-slots.sh` | the pool's own slot-wait histogram against the client's p99 |
| `diag-checksum.sh` | what the checksum cost, in CPU per request, across three builds |
| `diag-fpm-memory.sh` | per-child PSS vs RSS vs private: is opcache shared or copied? |
| `diag-opcache-sharing.sh` | do exec'd workers share OPcache, in the same segment? |

Behaviour, measured against a real server rather than a unit test:

| script | what it demonstrates |
|---|---|
| `fork-demo.php` | exec vs fork, one host, one run: what `fork()` saves |
| `fork-relay.php` | the forking-worker design at load: one boot, N children, one listener |
| `fork-worker-demo.sh` | the same against real volucer: transport, liveness, teardown |
| `recycle-cost.sh` | what replacing a worker costs, which every other number sets to zero |
| `verify-fixes.sh` | the socket transport, a SIGKILLed server's children, `kind = "attach"` |
| `verify-stall.sh` | does a stalled backend end the request, or hold the slot for ever? |
| `verify-idle-fix.sh` | the read-deadline fix, in the shape that reproduced a mass death |
| `verify-keepalive-rescue.sh` | does `idle_ping_ms` rescue a worker that reads a deadline as a close? |
| `verify-shared-epoch.sh` | does one cache purge reach a second instance sharing a Redis epoch? |
| `probe-franken-php.sh` | which interpreter does FrankenPHP actually execute? |

## The framework-boot investigation

`docs/framework-cost.md` answers **"if php-fpm is this fast without a framework, what is
volucer for?"** — the premise being that removing the framework lifts php-fpm from
~27,900 to ~104,300 rps, which as CPU per request on 12 fixed cores is 427 us framed
against 72 us bare. Three findings, in cost order:

1. **Rebuilding the route table** — 121 us of the cold boot, fixed by a compiled table
   (121 us to ~1 us, worth +57% on the cold path). This is the framework's route cache.
2. **Re-asserting `journal_mode = WAL`** — 61 us, and idempotent: the mode is in the
   file header, so the second connection onwards re-sets a property that cannot have
   changed. Dropping it takes the cold connect from 112 us to 24 us.
3. **Rebuilding the container and its 12 feature routes** — 40 us together.

None of them change the ranking; they change how large the gap is. Run the whole
investigation in order:

```bash
bash scripts/probe-framework-cost.sh
```

The probes it drives (`probe-boot-cost.php`, `probe-route-cost.php`,
`probe-route-encodings.php`, `probe-route-serialisation.php`, `probe-boot-profile.sh`,
`probe-phases.sh`, `probe-static.sh`, `probe-cold-dispatch.php`, `probe-db-connect.php`,
`probe-db-first-statement.php`) are each a question the previous one raised, and
`docs/framework-cost.md` has the table of which is which.

## Reading the results

`bench.sh` writes `results.tsv` (every repeat) and prints a summary of medians. A
superseded sweep is kept beside the current one rather than overwritten, so
`compare_runs.py` prints both tables and the ratio change between them:

```bash
python3 scripts/compare_runs.py results/raw-ddaada7.tsv results/raw.tsv
```

| path | what it is |
|---|---|
| `results/matrix-0.10.0-rc.8/full-22-arms/` | **the current multi-endpoint run**: 22 arms (the 20 of `matrix-0.10.0-rc.7/full-20-arms` plus the two cached per-request twins `volucer-embedded-per-request-cache` and `volucer-embedded-prefork-per-request-cache`), `/echo`, `/`, `/api/items-fast`, `/items-fast`, c=64/128/256/384, 5 rounds, JIT on, 85/15 hit/origin (disk driver; the `embedded_prefork` cache arms at default `scope = "worker"`), Volucer 0.10.0-rc.8 (`v0.10.0-rc.8`, `33d5117b`). Two `swoole-upstream` w=12 c=64 cells (the two data routes) were re-measured and spliced after the first run's rounds drifted (46.5% spread); see `results/matrix-0.10.0-rc.8/swoole-c64-rerun/` |
| `results/matrix-0.10.0-rc.7/full-20-arms/` | the previous 20-arm run: the 12 of `matrix-0.10.0-rc.2` plus `volucer-embedded`, `volucer-embedded-cache`, `volucer-embedded-prefork`, `volucer-embedded-prefork-cache`, `volucer-embedded-per-request`, `volucer-embedded-prefork-per-request`, `ephpm-per-request`, `ephpm-worker`, the same four routes and grid, Volucer 0.10.0-rc.7 (`v0.10.0-rc.7`, `caecbebb`). Two `swoole-upstream` w=12 c=64 cells (the two data routes) were re-measured and spliced; see `results/matrix-0.10.0-rc.7/swoole-c64-rerun/`. Superseded by `matrix-0.10.0-rc.8/full-22-arms` |
| `results/matrix-0.10.0-rc.6/full-20-arms/` | the 20-arm run on Volucer 0.10.0-rc.6 (`v0.10.0-rc.6`, `19c0dc60`), the release that removed the inline `embedded_prefork` reactor; same arms, routes and grid as rc.7. Not referenced by the manifest or the published pages — the rc.7 grid supersedes it — and its `embedded_prefork` rows are the two-thread layout only, since rc.6 is the release without the inline reactor |
| `results/matrix-0.10.0-rc.3/full-20-arms/` | the earlier 20-arm run: same arms and grid as rc.7, Volucer 0.10.0-rc.3 (`2f97ff2c` + working tree). Superseded by `matrix-0.10.0-rc.7/full-20-arms` |
| `results/matrix-0.10.0-rc.3/prefork-reactor-ab/` and `prefork-reactor-routes/` | the A/B that settled the `embedded_prefork` `reactor` setting: `reverted` (`0acf895`), `rc5-inline` and `rc5-threaded` on `v0.10.0-rc.5` (`d0b2314`), measured with `scripts/ab-prefork-reactor.sh`, 5 interleaved rounds. The evidence behind rc.6 removing the inline reactor and rc.7 making it the `per_request` default (the volucer CHANGELOG quotes these rows) |
| `results/matrix-0.10.0-rc.2/` | the earlier multi-endpoint run: 12 arms (attach, attach-cache, prefork, prefork-cache, swoole-upstream, swoole-upstream-cache, rr, frankenphp, fpm, fpm-cache, nginx-swoole, nginx-swoole-cache), the same four routes, c=64/128/256/384, 5 rounds, JIT on, disk cache at 85/15 hit/origin, Volucer 0.10.0-rc.2. Superseded by `matrix-0.10.0-rc.3/full-20-arms` and `matrix-0.10.0-rc.7/full-20-arms` |
| `results/matrix-warm-modes/` | the earlier multi-endpoint run: `attach`/`worker`/`unix` + 5 others, the same four routes, c=32/64/96, 5 rounds, JIT on. Superseded by `matrix-0.10.0-rc.2` |
| `results/run85-scale-items-2/` | the earlier single-endpoint grid: 8 arms x 16/32/64 processes, `/items`, c=8-64, no JIT |
| `results/run85-scale-items/` | the first pass of that grid, kept because its artefact is why the second exists |
| `results/run85-scale-root/` | the same grid on the landing page `/` |
| `results/matrix-jit-5r/` | the earlier multi-endpoint run: `/echo`, `/`, `/api/items`, `/items-fast`, 5 rounds, JIT on. Superseded by `matrix-warm-modes`, which replaces its `tcp` and `fastcgi` arms with `worker` and `unix` |
| `results/matrix85/` | the 8.5 grid: which arms, how many workers, on one interpreter |
| `results/matrix85-volucer-modes/` | one server in five shapes |
| `results/matrix85-opcache/` | opcache on/off, and the wrk thread count as a variable |
| `results/matrix/` | the original 8.3 grid: 5 arms x worker counts x opcache x concurrency |
| `results/matrix-0.4.1-reval60/` | `bare-echo.tsv`: framed vs bare, the premise of the boot investigation |
| `results/ab-perf*.tsv` | the interleaved warm-arm pass, current and superseded |
| `results/cpu-per-request.tsv` | the same three builds, attributed per process |
| `results/raw*.tsv` | the full sweeps, current and superseded |
| `results/frankenphp.md` | what the embedded runtime is worth, and why it is not CPU-bound |
| `results/prefork-vs-slots.md` | forked children vs one process per slot |
| `results/reload-cost-ab*.tsv` | what the reload indirection costs when nothing reloads |
| `results/tls-off-ab*.tsv` | what TLS costs on a deployment that never negotiates it |
| `results/slot-waits*.tsv` | the pool's own account of how long requests waited for a slot |

`-noise` files are A-vs-A controls: they set the resolution a null result is bounded
by, which is what makes "no measurable difference" a statement rather than a hope.

## Why the application is azera

The application is copied from `azera-competition` unchanged, because the published
figures there are the reference this repository's numbers are read against. Changing
the app would make the two datasets incomparable for no gain.

Its dependencies are pinned to exact commits rather than to a branch, and
`composer.lock` is **tracked** — the opposite of a library's convention, and deliberate:
the lock is an *input to the measurement*. Eleven dependencies are floating ranges,
including `spiral/roadrunner`, which *is* the RoadRunner arm. An unlocked
`composer install` a month from now would benchmark a different RoadRunner against the
same volucer and quietly produce an incomparable number. If a run needs a newer
RoadRunner, move the lock on purpose and say so in the results.

`data/` is not committed: it is 5 MB of generated rows, and a stale copy silently
changes what every arm measures.

## A note on history

This repository used to carry every script and every row that produced every
intermediate answer, which is why an earlier revision was 159 scripts and 2,300 lines of
chronological narrative. That is a search problem, not an archive: a reader looking for
"how do I measure this" had to skip past forty investigations that had already
concluded. The scripts kept here are the ones that produce a published number, answer a
question the documentation still makes, or verify behaviour against a real server. The
rest are in the git history, where the commit that introduced each one says what it was
for.
