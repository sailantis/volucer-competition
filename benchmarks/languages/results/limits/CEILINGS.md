# True ceilings: server and client pinned on one host, `c=384`

The limits grid put the load generator on a sibling guest, which costs 19–22% above ~90k rps
(see [`WHY-105K-AND-NOT-110K.md`](WHY-105K-AND-NOT-110K.md)). This run removes the wire: the
server is pinned to cores `0-9` and `wrk` to `10-11` on the **same** host, with `-t2` matching the
client's two cores. That is the topology `docs/framework-cost.md`'s `/echo` matrix used.

| | |
|---|---|
| host | 12 vCPU Xen guest, `192.168.9.138` |
| pinning | `SERVER_CPUS=0-9`, `CLIENT_CPUS=10-11` |
| client | local `wrk`, `-t2`, `c=384` |
| volucer | 0.8.0 at `cf800ee` |
| PHP | 8.5.11, opcache + JIT (tracing, 64M) |
| azera | v0.8.0-rc.2 |
| `DUR`/`ROUNDS`/`WARMUP` | 10s / 3 / 3s |

## Results

Median of three rounds, `c=384`.

| arm | `WORKERS=16` | `WORKERS=96` | remote-client grid (`W`, `c=384`) | understatement |
|---|---:|---:|---:|---:|
| `node-upstream` | **135,411** | 108,684 | 105,775 (W=16) | **+28%** |
| `php-upstream` | 107,170 | 101,012 | 91,447 (W=32) | +17% |
| `python-upstream` | 96,957 | **105,915** | 94,485 (W=32) | +12% |
| `php-attach` | 68,917 | **91,170** | 59,798 (W=16) | +52% |

**Every arm is higher, and `node-upstream` clears 135k.** The previous grid's 105,775 was the
remote client's ceiling, not the server's — which is what `docs/framework-cost.md` said all along
at 110,321 for a heavier app.

## What the pinning costs, and why these are still not apples-to-apples with `/echo`

The server only gets **10 of 12 cores** here, because `wrk` needs the other two. The `/echo` matrix
ran unpinned with `-t12` and let both sides share all 12. So:

- `node-upstream` at 135,411 on 10 cores is `13,541` per core.
- The `/echo` matrix's `volucer-attach` at 110,321 on 12 shared cores is `9,193` per core.

Per core, this run is ahead — but the comparison is not clean either way, because the shared-core
run has both workloads competing for LLC and the pinned run does not.

## The worker optima move with the client

| arm | best here | best in the remote grid |
|---|---|---|
| `node-upstream` | W=16 | W=16 |
| `php-upstream` | W=16 | W=32 |
| `python-upstream` | W=96 | W=32 |
| `php-attach` | W=96 | (never reached; W=64 was the top) |

`node-upstream` is the only arm whose optimum is stable. `python-upstream` prefers **96** workers
once the client stops competing, which inverts the remote grid's conclusion that it peaks at 32 —
so "the origin wants fewer workers than cores" was partly an artifact of the client sharing them.

`php-attach` gains most from both changes (+52%): it was capped by children *and* throttled by the
wire, and neither showed at `W=16, c=384` behind a remote client.

## `W=32` is *not* `php-attach`'s ceiling — this arm wants 96 or more

**A correction.** An earlier version of this section concluded that `W=32` was the ceiling, from a
sweep that stopped at `W=32` and read 85,820 at `c=128` as a plateau. It was not a plateau: `W=32`
is simply too few children, and the arm keeps climbing for another factor of three.

Swept at the same pinned topology (`SERVER_CPUS=0-9`, `CLIENT_CPUS=10-11`, `THREADS=2`), `c=128`,
`DUR=10s`:

| `WORKERS` | rps | backend µs | front µs | total µs | total cores used |
|---|---:|---:|---:|---:|---:|
| 32 | 85,820 | 49.6 | 42.5 | 92.1 | 7.9 |
| 64 | 92,635 | 51.1 | 39.9 | 91.0 | 8.4 |
| 96 | 96,007 | 51.3 | 37.8 | 89.1 | 8.6 |
| 128 | 95,250 | 52.3 | 37.1 | 89.4 | 8.5 |

`php-attach` does not saturate until roughly **three children per core**. That is the opposite of
what an `attach` pool is usually assumed to want, and it is worth stating why: a child serves one
request at a time, so `W` children is `W` requests in flight, but a request's *wall* time is mostly
waiting — the dial, the frame round trip, the write. Three children per core is what keeps every
core's run queue long enough that the front-end never waits on a child that is mid-round-trip.

`W=96` and `W=128` are the same number within noise (95,250 against 96,007), which is where a real
plateau looks different from the `W=32` mistake: two points 33% apart in worker count and 0.8%
apart in rate, rather than a single point read as flat.

## The core count is the real anomaly, and it is not this arm's fault

Rates alone hide what the CPU columns say. Taking each arm's best row from `p1-w64` and
multiplying its cost per request by its rate:

| arm | rps | backend µs | front µs | total µs | cores used of 12 |
|---|---:|---:|---:|---:|---:|
| `python-upstream` | 89,135 | 77.0 | 50.0 | 127.0 | **11.32** |
| `ruby-serial-upstream` | 45,625 | 183.5 | 45.3 | 228.8 | 10.44 |
| `ruby-upstream` | 40,547 | 212.1 | 45.5 | 257.6 | 10.44 |
| `php-upstream` | 90,846 | 67.6 | 46.9 | 114.5 | 10.40 |
| `node-upstream` | 71,872 | 94.1 | 49.5 | 143.7 | 10.33 |
| `python-serial-upstream` | 29,521 | 243.2 | 103.6 | 346.8 | 10.24 |
| `php-attach` | 77,365 | **72.8** | 53.7 | 126.5 | **9.79** |
| `python-attach` | 39,416 | 220.6 | 54.4 | 275.1 | 10.84 |
| `ruby-attach` | 11,428 | 345.2 | 58.8 | 404.0 | 4.62 |

`php-attach` is the only arm near the top of the table that sits at **9.79 cores rather than 10.4**,
and the cause is its *backend* cost, not its front-end: `php-attach` spends **72.8 µs** of backend
CPU per request where `php-upstream` — the same Azera page, the same framework, the same interpreter
— spends **67.6 µs**. A 7.7% backend gap between two arms that differ only in transport is the thing
to explain, and it points at PHP work that happens per request in the fork model but not in the
origin.

The front-end is *not* the difference: 53.7 µs (attach) against 46.9 µs (upstream) is a larger gap
in percentage, but the front-end has to run a forked child's whole answer through a worker channel
where the upstream path proxies a socket, so it is not comparable without controlling the origin.

**Two things this investigation ruled out, by measurement rather than argument:**

- **`opcache.enable_cli=0` in the fork model.** `run.sh` sets it deliberately — a forked child
  inherits the master's bytecode, so opcache in a child only pays to write a segment it never reads.
  Measured with it on and off at the exact `/echo` cell: 84,191 / 84,553 (on) against
  83,951 / 83,192 (off). No effect, and the flag is doing what its comment claims.
- **JIT, for *this* application.** Interleaved A/B/C, three rounds each, at `W=32 c=96 t=12`, so
  drift cancels: `opcache.enable_cli=0` 82,927 / 82,555 / 83,637 rps, `enable_cli=1` without JIT
  82,782 / 83,177 / 83,053, and `enable_cli=1` with `opcache.jit=tracing` + 64 MB
  83,242 / 83,000 / 84,592. A 0.4% spread across all three: JIT is worth nothing on a one-route,
  constant-body page, because tracing never finds a loop worth compiling.

**But that null result is *not* general, and an earlier version of this section wrongly implied it
was.** The same experiment on the `/echo` endpoint, same host, same interleaving, is emphatic:

| `/echo`, `volucer-attach`, `W=32 c=96 t=12` | r1 | r2 | r3 | median |
|---|---:|---:|---:|---:|
| `PHP_INI_SCAN_DIR=…/jit-off` | 84,218 | 83,858 | 84,954 | **84,218** |
| `PHP_INI_SCAN_DIR=…/jit-on` | 98,837 | 98,740 | 99,100 | **98,837** |

**JIT is worth +17.4% there, and 0.13 ms of p50** (1.06 ms → 0.90 ms). The difference is the amount
of application work: `/echo` is served by `apps/azera`'s `BenchApp`, which boots the full framework
per process and dispatches through a 119-route table, and that is enough for tracing to compile.

## The 110k comparison was measured against the wrong configuration

`docs/framework-cost.md`'s `110,321 rps` row came from a **JIT-on** run —
`PHP_INI_SCAN_DIR=/home/competition/jit-on`, per that document's own "two settings that are easy to
get wrong". Every number in this file above was **JIT-off**, because `run.sh` sets
`opcache.enable_cli=0` for the attach supervisor and JIT cannot run without opcache.

So the 110k → 84k "regression" was partly a configuration comparison, not a performance one. At the
same settings, `/echo` still reaches **98,837**, and the remaining gap to 110,321 is **10.4%**.

That residue is **version drift, and it is now bisected.** The 110k run was `volucer 0.4.1` with
`azera 0.3.1`; this is `volucer 0.8.0` with `azera 0.8.0-rc.2`.

The earlier version of this section said the bisect was impossible because installing
`azera v0.3.1` makes `apps/azera/Bootstrap.php` fail to boot. That is true of a *dependency
downgrade*, and it is the wrong instrument. What works is holding the **application** fixed and
swapping only the framework sources under the same composer autoloader: the app tree is a copy of
this checkout with `vendor/sailantis/azera-framework` and `vendor/sailantis/clarity-engine` replaced
by symlinks to per-tag clones. `BenchApp`, `Bootstrap`, the route table, the autoloader and the
data are then identical in every cell, and the framework version is the only variable.

Two instruments, two questions. In-process (one warmed boot, N dispatches of `GET /echo`, no
server, no transport) says *where in the framework* the cost is; the real harness says *how much
survives transport*.

**In-process, `GET /echo` through the real `BenchApp::dispatch()`:**

| framework | ns/request | `Dispatcher` | header ctor |
|---|---:|---:|---:|
| v0.4.0 | 3,613 | — | — |
| v0.4.2 | 3,583 | 3,388 | 65 |
| **v0.5.0** | **4,970** | **4,761** | 191 |
| v0.6.0 | 4,884 | — | 189 |
| v0.7.0 | 4,843 | — | 188 |
| v0.8.0-rc.2 | 4,924 | 5,055 | 189 |

**The entire regression is `v0.4.2 → v0.5.0`, +39%, and nothing after it moves.** `v0.6.0` through
`rc.2` are flat within noise. Two commits in that range carry it, both in `v0.5.0`:

- `caa998e` — the cookie refactor. Adds `Response::finalize()` to `dispatch()`, which resolves the
  per-request `Cookies` jar and merges it onto every response.
- `05abc69` — store response headers by field name. The constructor begins lowercasing every field
  and building `$headerIndex`.

**`Dispatcher` is the cost centre, not headers.** 3,388 → 4,761 ns is +1,373 of the ~1,390 ns step;
`Request` construction adds 61 ns and the header constructor 126 ns. The `finalizeResponse()` cookie
merge was measured by removing it entirely: **5,770 → 5,724 ns, i.e. nothing**, because the bench app
never creates a jar, so `serviceInstances[Cookies::class]` is never populated and the merge is
skipped by the `!== null` guard. What is left is the two-stage middleware pipeline and the per-route
context activation those commits introduced.

**Through the real harness** (`php-attach`, W=32, c=96, t=12, JIT on, 3 rounds per cell), the same
three trees:

| framework | rps | vs `v0.4.2` |
|---|---:|---:|
| v0.4.2 | 104,250 | — |
| v0.5.0 | 101,250 | −3.0% |
| v0.8.0-rc.2 | 101,000 | −4.1% |

So the in-process 39% is **diluted to 4.1%** by transport, which is exactly why the arm-level
regression read as unexplained. It is not a mystery and it is not volucer: it is one minor release
of the framework, and it is dispatch work.

**A cheaper header representation exists and is not worth much.** `v0.8.0-rc.2`'s constructor builds
a lowercased index that a constructed-and-read response never uses. Making the index lazy and
normalising with `(array)` alone drops a one-header response's constructor from **150 ns to 99 ns**
(measured in a single file so both variants share one JIT state — separate files do *not* compare,
because the JIT compiles them differently and produced 8,400 ns for byte-identical code). At HTTP
level that is **100,943 against 101,273 rps, inside the 2% spread**: 50 ns is 0.05% of the request.
It is committed in the framework because it is strictly less work for an identical result, not
because it recovers anything.

**One measurement trap worth recording.** `PHP_INI_SCAN_DIR=/home/competition/jit-on` — the directory
`docs/framework-cost.md` names as JIT's source — **did not exist** on this host. A reproduction that
sets it silently runs JIT-off and reports the 84k figure as if it were the 110k one. It has since
been recreated with `opcache.jit=tracing` and a 64 MB buffer, beside a `jit-off` twin, so the two
cells above are reproducible as written.

## Where a routed request's `dispatch()` goes, and what is recoverable

The bisect above says the regression is `Dispatcher` work. Breaking one `dispatch()` apart answers
which part of it, and separates what can be recovered from what is the arm's own design.

**First, the pipeline machinery was rebuilt per request.** `buildPipeline()` normalised the global
middleware list and re-wrapped the chain on every dispatch, for a chain that cannot change. Caching
it per (controller class, action, groups) — with route-variable routes excluded so the map stays
bounded, and both registration methods invalidating — gives:

| at `php-attach`, W=32, c=96, t=12, JIT on | rps |
|---|---:|
| `v0.8.0-rc.2` | 97,536 / 99,291 / 98,754 |
| chain cached (now in the framework) | 99,742 / 99,273 / 100,049 |
| **delta** | **+1.0% to +1.6%** |

In-process the same change is 4,940 → 4,290 ns of `dispatch()` (**−13%**), and a route with two
global middleware 3,683 → 2,022 ns. The HTTP number is smaller because transport dilutes it, which
is the same dilution seen throughout this file.

**Second, and larger: this arm pays for middleware its page never uses.** `apps/azera/Bootstrap.php`
installs two global middleware, as a realistic full-stack app would:

- `SecurityHeadersMiddleware` — sets five response headers.
- `RequestContextMiddleware` — parses `Accept-Language` and `User-Agent`, runs two `preg_match`
  calls, and stamps three view variables.

`/echo` reads neither. Removing both from the same framework build:

| at `php-attach`, W=32, c=96, t=12, JIT on | rps |
|---|---:|
| with both middleware | 99,709 / 99,907 |
| with neither | **104,084 / 104,664** |
| **delta** | **+4.5% to +4.8%** |

That is the single largest recoverable item found, and it is a **benchmark-design** decision rather
than a framework one: an arm that measures "the framework floor" should not pay for security headers
and locale detection on a constant-body page, while an arm that measures "a realistic application"
should. Either is defensible; publishing it without saying which is not. The `/echo` row is currently
the framework floor and pays for both.

**What is *not* worth recovering, measured rather than assumed:**

| candidate | cost | verdict |
|---|---:|---|
| the route's `contexts` check (`?? []` + compare) | **17 ns** of 4,946 | keep it |
| `finalizeResponse()`'s cookie merge | 5,770 → 5,724 ns when removed | keep it; free |
| per-request `Request` construction | 412 → 473 ns since v0.4.2 (+61 ns) | minor |

**And the two-stage pipeline itself is not the problem.** With the chain cached, wrapping two no-op
middleware costs **+520–619 ns**, against **+508 ns** for the single-stage pipeline on `v0.4.2` — the
same number. The stage split is now free; it exists so group middleware can reject before the
controller is constructed, which is a correctness property
(`testGroupMiddlewareRejectsWithoutConstructingTheController`), not a performance one. Collapsing it
would save the closure indirection of a chain that is built once, which these numbers put in the
noise.

**But a header-setting middleware is genuinely more expensive than it was**, and that is the real
cost inside those +1,700 ns:

| in-process, single tree, `phases3.php` | v0.4.2 | rc.2 (+ chain cache) |
|---|---:|---:|
| `SecurityHeadersMiddleware` (5 × `setHeader`) | +458 ns | **+1,176 … +1,343 ns** |
| `RequestContextMiddleware` | +641 ns | +896 … +1,100 ns |

`v0.4.2` kept a flat `name => value` map, so `setHeader` was one array assignment. `v0.5.0` moved to
`name => list<string>` to support repeated fields, so `setHeader` now lowercases the name, looks up
the stored spelling and writes a nested array. **That ~800 ns is the price of the multi-value model —
and it is the price of cookies**, which cannot be expressed any other way without a lossy join (see
below).

## The framework floor, and why the languages benchmark is not a faster version of it

`/echo` in this grid and `/text` in `benchmarks/languages/` are both "one route, one constant body",
so it is tempting to expect the languages benchmark to post a *higher* number. This section
previously claimed it posted a lower one. **That was wrong, and the comparison behind it was
invalid**, so both the number and the explanation are replaced.

In-process, same framework build, same instrument:

| app | route | framework cost |
|---|---|---:|
| `benchmarks/languages/php` | `/text`, no middleware | **2,150–2,330 ns** |
| `apps/azera` | `/echo`, `SecurityHeaders` only (now) | 4,242–4,434 ns |
| `apps/azera` | `/echo`, both middleware (before) | 4,902–5,092 ns |

The languages app is **~1.9× cheaper in framework terms** and has no middleware at all. Its route
table is also uncached, but a one-route table matches in **180 ns**, so that is not the difference
either.

**Served back to back, on the pinned recipe, the two are the same number:**

| `CONC=96`, `WORKERS=96`, `SERVER_CPUS=0-9`, `CLIENT_CPUS=10-11`, `THREADS=2` | pass 1 | pass 2 |
|---|---:|---:|
| languages `/text` (languages `run.sh`, `supervisor.php`) | 112,691 | 112,337 |
| `apps/azera` `/echo` (`matrix.sh`, `worker.php`) | 112,176 | 112,932 |

**What went wrong before.** The 96,400 / 106,772 and 112,968 figures came from *different
harnesses run at different times*, and they were compared as though they were one experiment. Two
things followed, and both were wrong:

- The apparent 6% gap was attributed to the languages arm's smaller worker pool. It is not a
  property of the applications; it is the difference between two harness invocations.
- The claim that "the backend cost is 33.7 µs for both apps" was comparing `worker.php`, which sends
  a hardcoded `Content-Type` and **never reads the framework's headers**, against `supervisor.php`,
  which did. They were not doing the same work.

**The real result is that the two configurations are indistinguishable**, which is what theory
predicts: a ~2,000 ns framework difference is ~2% of a request that the transport dominates, so it
sits inside this host's round-to-round spread. The languages app is not slower, and it is not
faster.

**The conclusion stands, for a better reason.** Framework cost is not what this benchmark measures.
Its question is "what does `attach` cost against `upstream`, per language", and for that the app has
to be *identical across languages* rather than *minimal*. That is why the languages app has no
middleware: a middleware stack would have to be reimplemented in Falcon, Roda and Fastify and
matched line for line, and the first thing it would do is make four arms less comparable in order to
make one number bigger. The framework floor is measured here, in this grid, where every arm is the
same application.

**What this grid changed as a result.** `RequestContextMiddleware` was running globally even though
it only stamps view variables, so `/echo` was paying for two header reads and two `preg_match` calls
it never used. It is now scoped to the routes that render a view (`view-context` group), which is
**+2.4% on `/echo`** — 98,444 → 100,885 rps — with the pages verified unchanged. `SecurityHeaders`
stays global, because every page needs its response headers.

**One thing deliberately not done.** The 100-route filler table exists so `Router::match()` pays a
realistic search cost, and it is cached through `cached()`. Making `/echo` use a one-route table
would add a few thousand rps and would measure a router nobody ships.

### The languages app stopped calling `getHeaders()`

`/echo` sends a constant `Content-Type` and never asks the framework what it produced — `BenchResult`
carries status and body only. The languages arm used to call `Response::getHeaders()` and hand the
result to the SDK, which made it the only arm doing that work.

It no longer does: `App::HEADERS` is one constant, in Azera's `name => list<string>` shape, and
`dispatch()` uses it instead of reading the framework. That matches what the other two attach arms
already did — Falcon is told `resp.content_type`, Roda assigns `response['Content-Type']`, and
neither reads a framework's decided headers back.

**Measured on the same pinned recipe, interleaved A/B, 5 rounds per cell, 3 passes:**

| | pass 1 | pass 2 | pass 3 |
|---|---:|---:|---:|
| `getHeaders()` (before) | 112,211 · 33.6 µs | 111,422 · 33.7 µs | 111,326 · 33.7 µs |
| constant (after) | 112,499 · 33.2 µs | 112,270 · 33.5 µs | 111,204 · 34.1 µs |

**No measurable effect**, and that is the honest finding rather than a disappointing one: one
`getHeaders()` call on a response with a single header is a few tens of nanoseconds against a 33 µs
request. The change is justified because it stops one arm doing work the others do not, not because
it buys throughput.

**A broken check was fixed with it.** `smoke.php` compared `Content-Type` against a bare string,
which passed only because the local `vendor/` still held azera **v0.4.0** (a flat map) while
`composer.json` asked for **v0.8.0-rc.2** (`list<string>`). Against rc.2 the assertion failed with
`Content-Type is (absent)`. It now reads the first value of either shape *and* checks the constant
against `Response::text()->getHeaders()`, so it fails if the two ever drift — verified by flipping
the constant and watching both assertions fire.


## A header change that measured worse, and was reverted

`v0.8.0-rc.2`'s `Response` constructor lowercases every field and builds a lookup index that a
constructed-and-read response never uses. Making that index lazy looks like an obvious win, and it
is — **on the wrong path**. The three representations, in one file so they share a JIT state:

| constructor + five `setHeader` (what `SecurityHeadersMiddleware` does) | rc.2 eager | **lazy index** | lowercase-keyed |
|---|---:|---:|---:|
| cost of the middleware | **+465 ns** | **+866 ns** | +619 ns |
| plain `ctor` + `getHeaders` (no middleware) | 182 ns | 133 ns | 231 ns |

The lazy index is cheapest when a response is only built and read, and **~400 ns/request more
expensive** on the path this arm actually takes, because a middleware that sets five headers pays
for the index build and then five times for keeping it coherent. It was committed on the strength of
the plain-path number alone and **reverted** (`aa7ced3`) once the middleware path was measured. The
lesson is the measurement, not the code: the lifecycle a change is priced on has to be the lifecycle
the workload performs.

**The lesson for anything else tried here.** The remaining ~900 ns is not a single call. `echo.php`
now reports 3,533–3,688 ns (`v0.4.2`), 4,916–5,116 (`rc.2`) and 4,475–4,582 (chain cached), so
**~940 ns is still spread across `ResolvedRoute` construction and per-route context activation** —
each small, none dominant, which is why it took a per-phase instrument to see at all.

### About the `JIT is incompatible with third party extensions` warning

It is **not about these arms, and nothing in this stack overrides `zend_execute_ex`.** It comes from
`php-cgi`, which the harness probes while printing its header because the `spawn_cgi` and fpm arms
need it:

```
/etc/php/8.5/cgi/conf.d/20-xdebug.ini  ->  zend_extension=xdebug.so
```

The CLI SAPI — which is what every `attach` and `worker` arm actually runs under — has **no xdebug**,
reports `JIT => On`, and lists `Zend OPcache` as its only Zend extension. So the warning was
cosmetic for these rows, and reading it as "JIT is off in our measurement" would have been wrong in
both directions: it was the wrong SAPI, and the right SAPI was already using JIT.

Two things follow that are worth knowing before reproducing any JIT figure:

- **The two harnesses differ on opcache for the attach arm.** `matrix.sh`'s `on` mode uses
  `opcache.enable_cli=1`; `run.sh` uses `opcache.enable_cli=0` for the supervisor. With opcache off,
  JIT cannot run at all — so a JIT-on comparison has to override the wrapper, as the measurement
  above does. On this build `-d opcache.jit=tracing` alone is enough; `-d opcache.enable_cli=1` is
  what makes it take effect, and `jit-on` is only needed because `run.sh`'s wrapper overrides it.

## `php-attach` against `php-upstream`, and the three variables that are not the transport

Asked to compare the two PHP arms again. **They are not a clean transport comparison**, and the
reasons are measurable rather than arguable.

Both at the same cell — `c=384`, `W=96`, `SERVER_CPUS=0-9`, `CLIENT_CPUS=10-11`, `THREADS=2`,
interleaved, 5 rounds per cell, 3 passes:

| arm | pass 1 | pass 2 | pass 3 | backend µs | front µs | cores |
|---|---:|---:|---:|---:|---:|---:|
| `php-attach` | 113,576 | 114,807 | 113,609 | **34.4** | 40.0 | 8.45 |
| `php-upstream` | 102,339 | 102,848 | 103,284 | **50.7** | 29.3 | 8.25 |

Median of the three passes' medians: **113,609 against 102,848, which is 10.5%.**

`php-attach` is **~10.5% ahead**, and both gates pass with identical bytes.

### `c=96` flatters `attach` and must not be used for this pair

At `c=96` the same arms read 111.6k against 67.0k — a 40% gap that is an artifact. `php-upstream`
there used **6.4 of 10 cores** with `p50 = 1.3 ms`, and Little's law on 96 origin workers gives
`96 / 0.0013 ≈ 73,800`, which is the measured rate. It was limited by in-flight requests, not by
CPU. `attach` does not show this because its rate follows its *children* (1 request each, 96
children) rather than its origins. **A pair where one arm is concurrency-limited and the other is
not is not a measurement of either.**

### Variable 1 — the origin's JIT is off, and the attach child's is on

`conf/php-upstream.ephpm.toml.template` stamps `opcache_jit = "disable"`, while the attach child
runs `opcache.jit=tracing` with a 64 MB buffer. The template's own comment says this must not
happen — *"opcache has to be on for `attach` and on here, or the two PHP arms differ by a setting
rather than by a model"* — and then the setting underneath contradicts it.

Measured at `c=384, W=96`, 3 rounds, two passes:

| origin `opcache_jit` | pass 1 rps | pass 2 rps | backend µs |
|---|---:|---:|---:|
| `disable` (current) | 101,519 | 102,580 | 51.2 |
| `function` | 105,960 | 103,332 | 49.5 |
| `tracing` (matches attach) | 107,513 | 102,710 | 48.6 |

**~2–4% of the gap, not all of it.** Worth fixing on principle; not the explanation.

### Variable 2 — two different PHP builds

| | PHP |
|---|---|
| attach child (`$PHP`) | **8.5.11** |
| ePHPm's linked Zend (`ephpm 0.20.1`) | **8.5.13** |

Neither arm is "the PHP arm" of a single build. This is not adjusted for, and should be read as a
caveat on the µs columns rather than a correction to them.

### Variable 3 — the backend µs measure different things

The 16.3 µs gap (34.4 → 50.7) is where the answer is, and it is not simply "ePHPm is slower":

- **`attach`'s backend µs is the forked child's own CPU** — fork overhead, the frame round trip, and
  the `to_cgi`-free path a child takes.
- **`upstream`'s is the ePHPm origin's**, which parses a real HTTP request, runs `parse_url` on the
  URI, and re-serialises a response — while the proxy's own HTTP handling is charged to *front*
  (29.3 µs against attach's 40.0 µs, since attach's front does the relay and the frame work).

So the two columns are not two prices for one thing; they are two different splits of the same
request. Summing them gives 74.4 µs (attach) against 80.0 µs (upstream), which is the honest
per-request comparison and is a **7.5% difference**, not 10.5% — the rest of the rate gap is the
slightly lower core utilisation on the upstream side.

### The meta line that hid all of this

`preflight` printed `php jit: … jit-on` for **every** run, including a `php-upstream`-only run
whose origin was JIT-disabled. `JIT_STATE` comes from the attach supervisor wrapper's probe — a
process a `php-upstream` run never starts — and nothing said so. It is now labelled `(attach child;
…)`, and an `ephpm jit: … (origin; …)` line was added beside it, so the two states cannot be
mistaken for one another again.

## `nginx` + ePHPm against `volucer` + `attach`

Asked how nginx fronting ePHPm compares. **ePHPm has no FastCGI listener** — its only modes are
`worker` and `per_request`, and the binary contains no FCGI accept path — so nginx cannot
`fastcgi_pass` to it. The stack measured here is therefore nginx **reverse-proxying HTTP** to
ePHPm (`proxy_pass` + `keepalive 128` in an `upstream` block), which is the only nginx+ePHPm stack
that exists.

That shape also gives a clean decomposition, because it shares its origin with `php-upstream`:

| | front-end | origin |
|---|---|---|
| 1 | nginx | ePHPm |
| 2 | volucer | ePHPm |
| 3 | volucer | attach |

1 vs 2 isolates the **front-end** (same origin). 2 vs 3 isolates the **origin** (same front-end).

### Method, and two runs that were thrown away

Every round starts and stops both processes, so no rep inherits a warm origin or a listen queue.
Four reps, alternating, `c=768`, `wrk -t2` on cores 10-11, server on 0-9 — the recipe this file
already uses.

**Thrown away: a `c`-sweep that pinned the server to 8 cores and the client to 4 threads.** In it
nginx *fell* to 47k at `c=1536` while volucer rose to 186k. nginx has no such cliff, and that run
also counted only nginx's own CPU while ePHPm ran as a separate process — so its `us/req` was the
proxy's cost, not the stack's.

**Thrown away: three benches back-to-back on one origin.** `volucer -> ePHPm` read 107k / 162k /
178k at the same concurrency depending on which pass it was, an ordering effect from reusing an
origin across cells rather than a property of the stack.

### Results, `c=768`, four isolated reps

| stack | rep 1 | rep 2 | rep 3 | rep 4 | median | p50 |
|---|---:|---:|---:|---:|---:|---:|
| **`volucer-ephpm`** | 203,164 | 175,908 | 150,685 | 208,079 | **175,908** | 3.01–3.62 ms |
| `nginx-ephpm` | 163,341 | 166,411 | 162,237 | 166,076 | **163,341** | 3.96–4.14 ms |
| `volucer-attach` | 125,841 | 121,876 | 123,683 | 123,722 | **123,683** | 5.47–5.67 ms |

**nginx+ePHPm is not the fastest stack here, and neither is volucer+attach — volucer+ePHPm is.**
Two things follow that are worth separating:

- **nginx is not ahead of volucer as a front-end on this host.** Median 163k against 176k, and
  nginx's spread is the tighter of the two (162–166k against 151–208k). On a 59-byte proxied page
  both are front-end-light; the difference is inside the noise `volucer-ephpm` shows.
- **`attach` is the slowest of the three on this page**, by 20–30%. Its rate follows its children —
  one request per child — so 96 children is 96 requests in flight, and it stops climbing above
  ~768 client connections. That is the model, not a defect, but it is the reason this stack does
  not win here.

### What this does and does not say

- **Does:** on this 12-core VM, a 59-byte constant page, `c=768`, `volucer` fronting an ePHPm
  origin beats `nginx` fronting the same origin, and both beat `volucer` fronting an `attach` pool.
- **Does not:** say anything about nginx's advantage on static files, TLS, HTTP/2, compression or
  many-connection workloads. None of those are in this benchmark, and nginx is not configured for
  them here.
- **Not measured:** `us/req` for the nginx stack as a whole. ePHPm runs as a separate process
  there, so a per-stack CPU figure needs both trees summed; the previous attempt counted only one
  and was discarded rather than corrected.

### The origin's JIT is now on

`conf/php-upstream.ephpm.toml.template` stamped `opcache_jit = "disable"` under a comment saying the
two PHP arms must not differ by a setting — so they did. Measured at `c=384, W=96`, 3 rounds, two
passes: `disable` 102,050 rps / 51.2 µs backend, `function` 104,646 / 49.5, `tracing` 105,112 / 48.6.

It is now **`function`**, not `tracing`. ePHPm warns that PHP's tracing JIT (8.5.5+) dereferences a
freed `op_array` when it compiles a side trace in a later request and kills the process with no PHP
error. Measured over six 30-second rounds and two 20-second ones it did survive — 0 errors, 0 origin
restarts — but `function` is the same speed here (104,646 against 105,112, inside the spread) with no
crash mode, and this grid runs unattended. A crash that costs one cell is not worth 0.4% the spread
cannot resolve.

`opcache_jit_buffer_size` is set to `64` — ePHPm reads a bare integer as **megabytes** and refuses a
`"64M"` string (`invalid type: found string, expected u32`); PHP refuses anything above 2048 on
x86_64.

## Where `attach`'s cost actually is: not the fork, and not proven to be the SDK

The question this answers: `volucer-attach` and `volucer-ephpm` both have two hops, so why is
`attach` much slower? Measured by taking the proxy out entirely.

Seven stacks, `c=768`, `wrk -t2` on cores 10-11, server on 0-9, three alternating reps with every
process torn down between them:

| stack | rps | p50 | what it isolates |
|---|---:|---:|---|
| **ePHPm, worker mode, no proxy** | **245,013** | 2.80 ms | the origin alone |
| volucer → ePHPm | 205,289 | 3.27 ms | + one proxy hop |
| nginx → ePHPm (HTTP proxy) | 165,246 | 3.92 ms | + nginx instead |
| **volucer → attach** | **122,687** | 5.73 ms | + two hops, forked children |
| ePHPm `per_request` | 77,924 | 8.91 ms | per-request boot, no proxy |
| nginx → ePHPm `per_request` | 64,421 | 10.50 ms | + nginx on top of that |
| nginx → php-fpm (FastCGI) | 50,386 | 14.88 ms | the FastCGI comparison |

**The proxy hop costs 245 → 205k (16%). The second hop in the `attach` model costs a further 40%**
— 205 → 123k. That is the number to explain, and it is not the application: both arms run the same
`App`, the same route and the same 59 bytes, and both are gated on identical bytes.

### Is it CPU-bound? Yes — which reframes the question

From the same harness run, `(backend + front) × rps`, on the 10 pinned cores:

| arm | conc | rps | backend us | front us | cores of 10 |
|---|---:|---:|---:|---:|---:|
| `php-attach` | 96 | 110,247 | 33.5 | 40.0 | **8.1** |
| `php-attach` | 768 | 108,683 | 35.5 | 42.0 | **8.4** |
| `php-upstream` | 768 | 197,315 | 14.3 | 31.3 | **9.0** |
| `php-nginx` | 768 | 154,102 | 42.9 | 17.4 | 9.3 |

`attach` sits at about **8.4 of 10 cores, and its rate does not move** between `c=96` and `c=768`
(110,247 against 108,683). It is not idle, and it is not scaling with concurrency either, so the
ceiling is the child-per-connection model — the same shape as `node-upstream`'s optimum at `W=16`
being a property of its process model rather than of the host.

**This weakens the "a C extension could close the gap" case rather than supporting it.** At 76 us of
CPU per request `attach` is spending most of what one request is allowed, so a cheaper PHP-side
serialiser would lower the cost per request — but the rate could then rise only until the children
stop being the binding constraint, and whether they are is not established here.

### The decisive test, which has not been run

**`python-attach` and `ruby-attach` on the same page at the same concurrency.** They share the
`attach` model and differ only in SDK and interpreter:

- If they land near `php-attach`'s 123k, the cost is the attach *model* and no PHP SDK rewrite
  touches it.
- If PHP is far behind them, the PHP SDK is implicated and the extension question is live.

That is one harness invocation and is the next thing to measure, not a conclusion to draw from the
numbers above.

### What it is not

- **Not the fork.** `attach` forks per accepted connection, once, at dial time. A child then serves
  its connection for thousands of requests and nothing forks again.
- **Not the relay.** A unix socket, where `volucer-ephpm`'s origin is reached over loopback TCP —
  the more expensive of the two.
- **Not the application.** Same `App`, same route, same 59-byte body.

### A defect in the same table

`php-upstream` reports **backend 60.5–61.9 us at `c=96` and 13.7–14.3 us at `c=768`** for the same
work — a 4.4x swing that cannot be real. At `c=96` its rate is only 67k with 6.3 cores busy, so that
cell is concurrency-limited and its CPU columns are not comparable with the saturated ones. **Only
the `c=768` rows of `php-upstream` are meaningful**, and the `c=96` backend figure should not be
quoted until that is explained.

### On `per_request` and php-fpm

Both are 2–5x slower than the worker-mode stacks, which is expected and is the point: they boot the
application per request. `nginx → php-fpm` at 50,386 is the slowest and is the reference a PHP
reader will have — a 59-byte page through the conventional deployment costs **4.86x** what ePHPm
worker mode costs with no proxy at all.

`nginx → ePHPm` over HTTP beats `volucer → ePHPm` in neither direction conclusively (165k against
205k, and nginx's spread is the tighter), so on a 59-byte proxied page the front-end is not where the
difference lives.

### A measurement defect found and fixed while doing this

`backend_cpu_us` subtracted the front-end's ticks by matching `/proc/<pid>/comm` against the literal
`volucer`, so for the nginx arms the entire stack — proxy *and* origin — was charged to the backend
column (`php-nginx` read 60 us where it should read 42). `cpu_watch_total` now takes a
comma-separated set of names and the arm picks `nginx` for those two.

### The two nginx arms are opt-in

`php-nginx` and `php-nginx-fpm` are in `ARMS_NGINX`, not in `ARMS_ALL`. They measure a third-party
proxy whose version, build flags and event behaviour differ per distribution, so a published row
would be a statement about this host's nginx. `meta.txt` records both versions beside the numbers.
## Reproducing

```bash
source ~/bench-env.sh
cd ~/volucer-competition
env -u CLIENT_SSH -u CLIENT_TARGET_HOST \
  SERVER_CPUS=0-9 CLIENT_CPUS=10-11 THREADS=2 \
  ARMS=node-upstream,php-attach,python-upstream,php-upstream \
  CONC=384 ROUNDS=3 DUR=10s WORKERS=96 \
  RUNDIR=/tmp/ceil bash benchmarks/languages/scripts/run.sh
```

`RUNDIR` must be short: the relay is a unix socket and its path has a 107-byte limit.

`c=768` is deliberately absent from these runs: it produced 186k–272k non-2xx responses, which is
the file-descriptor ceiling rather than the server, and `run.sh` reports it as such.
