# The language benchmark

What does `attach` cost against `upstream`, per language, on one page?

One route, one constant body, nine arms. The comparison this supports is the **within-language
pair**: for Python and Ruby the same framework, the same page and the same process count, served
by a forked worker pool and by an HTTP origin. Everything else here is reported so that pair can
be read, not as a separate claim.

```bash
cd benchmarks/languages

# which origin server won, and why
bash scripts/sweep-origins.sh

# does every arm start, serve the right bytes and stop?
bash scripts/run.sh --smoke

# the published grid
bash scripts/run.sh
python3 scripts/report.py

# which configuration buys the most work when the CPU is actually the limit
SERVER_CPUS=0-9 CLIENT_CPUS=10-11 CONC=128,256,512 bash scripts/saturate.sh
```

## Saturation: `rps` against `rps/core`

The grid above answers "what do these two deployments do against N clients". It does **not**
answer "which is cheaper per unit of CPU", and the difference matters because `rps` is a property
of how many cores the host gave the server while `rps/core` is a property of the server.

`scripts/saturate.sh` measures the second. Three things are required and each one was learned by
getting it wrong first:

1. **The client gets its own cores.** `wrk` runs on the same host as the server in the ordinary
   grid, so at every level the two compete. A run reporting "46% CPU" reads like the host had
   capacity spare when in fact the client held the other half, and `c` — not the CPU — becomes the
   limit. `SERVER_CPUS`/`CLIENT_CPUS` (a `taskset` list) pin the arm's tree and `wrk`
   to disjoint sets, and the split is recorded in `meta.txt` because a table without it cannot be
   read as a saturation result.
2. **One row per concurrency level, never a median across them.** The sweep deliberately includes
   levels that are *not* saturated — that is what the ladder is for — so a median over the ladder
   reports a rate no configuration produced. `sat-cell.py` emits one row per `c`, and the row whose
   `cpu_pct` is near 100 is the ceiling.
3. **CPU is folded by per-pid maximum, not by a before/after subtraction.** `attach` forks and
   reaps children while serving, so the pid set after a run differs from the one before it and
   `after - before` comes out at or below zero. The old subtraction clamped that to `0.00`, which
   does not look like a failure — it looks like an arm that used no CPU, and it inflated
   `rps/core` from ~9,300 to 22,148. `lib.sh`'s `cpu_watch_start` samples *during* the run and
   keeps each pid's maximum cumulative ticks instead.

Two measurements that motivate all of it, both on the 12-core VM with granian `w=12 bt=2`, the
same client and the same page:

| | rps | cores | rps/core |
|---|---:|---:|---:|
| granian **direct** (no volucer) | 254,920 | 10.68 (89%) | **24,022** |
| granian **behind volucer** | 93,751 | 8.23 | 11,394 |

Granian alone saturates the box; behind volucer the backend idles at ~0.29 cores per worker. So
the 2.4x is the front-end, and it is the front-end that a saturation run must be read as measuring.

**It is not a thread-count problem, and that is checkable rather than arguable.** Sampling
`/proc/PID/task/*/stat` during the load shows the 12 `tokio-rt-worker` threads at **0.41–0.51 cores
each** — evenly loaded, none pegged — with **1.15 voluntary context switches per request**, which
is ordinary async I/O rather than lock contention. A pool that is the wrong size is either starved
(threads at 1.0) or thrashing (many switches); half-busy threads mean the *work* is expensive, not
the pool. In CPU terms, re-measured with the server and client pinned to disjoint cores: granian
direct costs **23.2 µs/req** and granian via volucer **67.7 µs/req**, so the front-end adds
**~44 µs per request**. (The earlier 41.9/81.3 µs pair was measured unpinned, with the generator
contending for the same cores, which inflated both sides.) No knob removes per-request work.

### The descriptor limit is not a server property

A sweep that reports non-2xx responses at high `c` has usually found the host, not the server. Each
in-flight request holds a **client socket and an origin socket**, and the stock soft limit is
`1024` on an Ubuntu login shell. The accept path then returns `Too many open files (os error 24)`,
drops the connection, and the client records an error. Measured on the VM at `c=768`: **256
non-2xx with the limit at 1024, and zero at 65536, at the same throughput** — so the rate was
never the problem, and the "failure" would have been published as a server limitation.

Both `run.sh` and `saturate.sh` therefore take `FD_LIMIT` (`run.sh` records it in `meta.txt`),
`saturate.sh` defaults it to 65536, and `run.sh` **fails** if the ask is not granted rather than
measuring a lower ceiling than it reports. `run.sh` cannot raise the shell's limit for its caller,
so the number in `meta.txt` is the one the run actually got.

### What volucer's front-end is sized by, since it has no `threads` setting

It has exactly one concurrency knob, and it is not obvious:

| knob | default | what it does |
|---|---|---|
| `[server] max_connections` | **512** | concurrent client connections; `0` = no ceiling. Enforced on the accept path. |
| `--max-connections N` | — | the same, as a flag |

There is no worker-thread count to set: the HTTP front-end builds a
`tokio::runtime::Builder::new_multi_thread()` with no `worker_threads`
(`crates/volucer-http/src/listener.rs`), so tokio sizes itself to the logical CPU count. On a
12-core host that is 12 `tokio-rt-worker` threads, and a thread census shows exactly that — **and
the same count at `c=512`**, so connections are awaited, not given a thread each. The `attach`
supervisor's `FastCGI` front-end is the thread-per-connection one, and it is not on this path.

That census is the check to run before blaming a knob: `ls /proc/$PID/task | wc -l` and
`for t in /proc/$PID/task/*/comm; do cat $t; done | sort | uniq -c`. A count that grows with `c`
means blocking I/O; a count that does not means the limit is elsewhere.

### The one knob that was silently capping every arm

`[server] max_connections` defaults to **512**, and above it the accept path **refuses** rather
than queues:

```
WARN refusing an HTTP connection: at the limit active=513 refused=1
```

A refusal is an immediate RST to a client that then retries, so the run completes with **zero
non-2xx responses and no errors** while quietly losing throughput. Measured on the VM with the
server pinned and both trees sampled, `c=768`, same origin, same page, only this key differing:

| `max_connections` | rps | µs/req |
|---|---:|---:|
| `512` (the default) | 113,582 | 72.1 |
| `0` (no ceiling) | 125,925 | 66.7 |

**9.8% of throughput, and nothing in a `languages.tsv` row would have shown it.** The `errors`
column is zero because a refused connection is not a request. Every template therefore sets
`max_connections = 0`, and a reader who copies a template must copy that line too.

It is worth being precise about which runs this could have hit, because the committed grid is
narrower than the ceiling: `run.sh`'s default ladder is `CONC=4,8,16,32,64` and `saturate.sh`'s is
`64,128,256,512`, so **no published row exceeds the cap and the committed numbers stand**. The cap
only bites on a run whose concurrency passes 512 — which is exactly what the saturation
investigation did (`c=768`, `c=1024`), so the earlier exploratory runs above 512 were reading a
clamped front-end and not the server. Setting the key makes that impossible to repeat.

This is the general shape of the hazard: a limit the *host* enforces reads as a property of the
server. The descriptor limit above is the same class of bug, and both were found only by
measuring one variable at a time.

### What the ~44 µs per request actually is

The front-end's cost was measured against two controls rather than reasoned about, and the
controls moved the answer twice.

**Control 1 — the same two-hop topology with nginx instead of volucer.** If a proxy's cost were
just "one extra TCP hop", nginx would cost about what volucer costs. It does not:

| arm | topology | rps | µs/req (both trees) |
|---|---|---:|---:|
| granian direct | 1 hop | 370,573 | 23.2 |
| nginx `proxy_pass`, keepalive upstream | 2 hops | 198,211 | 45.0 |
| volucer `upstream` | 2 hops | 122,555 | 67.7 |

So the topology accounts for ~22 µs and volucer-specific work for the other ~22 µs. Volucer costs
about **2× what nginx costs** for the same job — real, and half the gap rather than all of it.

**Control 2 — a profile of volucer's own process under the same load** (`perf record -e cpu-clock`,
which is the only event that records on this VM; the default `task-clock:ppp` needs PEBS and
silently produces zero samples):

| bucket | share |
|---|---:|
| kernel | 42.7% |
| `volucer_http` (its own code) | 18.2% |
| `tokio` | 8.6% |
| `bytes` | 4.2% |
| `hyper` | 3.6% |
| jemalloc | 3.0% |
| `volucer_upstream` | 1.3% |

Two notes on reading that table, both learned by getting them wrong first. The `bytes` and `hyper`
rows are **self time in symbols those crates define**. Rust's legacy mangling writes a type
parameter as `NtNt<hash>_5bytes5bytes5Bytes`, so a `grep` for the crate name reports
`hyper::client::legacy::Client<…, UnsyncBoxBody<Bytes, io::Error>>` as if it were `bytes` code — that
mistake inflates `bytes` from 3.8% to 13.7% and is easy to make, because most of the interesting
symbols do carry a `Bytes` in their name. Counting only definitions the crate owns gives 3.8%, of
which the refcount functions are 3.3%.

The largest single symbol is `_raw_spin_unlock_irqrestore` at **13.7%**, and its caller tree is
`tcp_push → __tcp_transmit_skb → __local_bh_enable_ip`: the loopback transmit path, not
application code. The rest of the kernel share is receive-side — `net_rx_action`,
`tcp_rcv_established`, `__inet_lookup_established`, `__fdget` — which is the *origin's* packets
arriving on volucer's core, not volucer doing something avoidable with them.

**Three hypotheses were measured and are all too small to matter**, which is why they are written
down here rather than left as plausible explanations:

| hypothesis | measured cost | verdict |
|---|---:|---|
| `tokio::time::timeout` wrapping every request (`request_timeout_ms`) | **0.8 µs/req** (2% of the added cost), +1.7% rps when omitted | not the cause |
| the origin hop over loopback TCP instead of a unix socket | **2.3 µs/req** (3.5%) | not the cause |
| thread handoff / context switching (the "async is cheap" assumption) | **0.03 voluntary + 0.08 involuntary switches per request** | no handoff at all |

The last one is worth stating plainly, because it means the front-end is already doing the thing
async is for: 1.37 M requests produced 44,760 voluntary context switches, so requests are not
being handed between threads, and the cost is work rather than scheduling.

**A fourth hypothesis — "the response body handoff is refcounted, so stop refcounting it" — was
also measured, and it is real but smaller than the bucket it was attributed to, and it is not the
response body at all.**

The `bytes` row above (4.2%) looks like an ownership-design cost, and the obvious reading is that
the origin's response is being cloned or re-boxed between `volucer-upstream` and `volucer-http`.
That reading is wrong, and the profile names the right one:

- `shared_v_clone` and `shared_v_drop` are the **`BytesMut` → `Bytes` vtable**. Their recorded
  callers are `TcpStream::poll_write_vectored_priv` and `tcp_sendmsg` — a **read buffer being
  frozen and handed to the write half**. That is `hyper`'s I/O design: a body read from a
  connection is a `Bytes` view onto the connection's buffer, so the refcount is what lets a socket
  buffer be written while the read half still owns it. No application-level change reaches it.
- The **response body itself is moved, never cloned**: `UpstreamBody` and `ResponseBody` are the
  same type (`UnsyncBoxBody<Bytes, io::Error>`) and there is exactly one `boxed_unsync` on the
  path. `compress_upstream` early-returns before touching the body when compression is off.

What *was* there: `UpstreamClient::send` cloned the response's `HeaderMap` before dropping the
response. A `HeaderValue` is `Bytes`-backed (`http::HeaderValue { inner: Bytes }`), so that clone is
an atomic increment per value plus a decrement when the clone dies. Moving the map out of the
abandoned response with `into_parts` removes both. Measured, same arm, same concurrency, the two
binaries interleaved:

| | before | after |
|---|---:|---:|
| that `HeaderMap::clone` instantiation | 0.11% of front-end CPU | absent |
| all `bytes` refcount traffic (clone + drop) | 3.28% | 2.78% |
| throughput, 5 interleaved rounds at c=128 | 59,564 rps | 59,865 rps (**+0.5%**) |

So the honest summary is that the refcount cost is **0.5% throughput, not 4.2%**, and the part that
is left is in hyper's socket plumbing rather than in volucer's ownership decisions. That is worth
writing down for the same reason the other three dropped hypotheses are: the plausible-sounding
explanation was not the explanation.

The `to_cgi` translation is *not* on this path at all — `prepare` returns through the `upstream`
branch before it — so the 4.1 µs it measures in its own release-mode allocation test
(`volucer-http/tests/to_cgi_allocations.rs`) is a cost the `attach` arms pay and the `upstream`
arms do not. That asymmetry is real and already published in the tables; it is not part of the
~44 µs.

## The page

```
GET /text  ->  200
               Content-Type: text/plain; charset=utf-8
               <the bytes of text.txt>
```

[`text.txt`](text.txt) is the single copy of the payload. Every application reads it once **at
boot** and keeps it in memory, so no arm pays a `file_get_contents` / `Path.read_bytes` /
`File.binread` / `fs.readFileSync` per request that another arm does not.

`Content-Length` is set by the server in front: volucer computes it for an `attach` backend and
forwards the origin's for an `upstream` one. No arm pays for a header the others do not send.

**Every arm names `Content-Type` itself rather than reading it back from its framework.** Falcon is
told `resp.content_type`, Roda assigns `response['Content-Type']`, Fastify uses
`.header('Content-Type', …)`, and the PHP arm uses one constant instead of
`Response::getHeaders()`. The field is a property of the page, so no arm needs its framework's
opinion — and leaving the decision to four frameworks would make the header a fifth variable,
especially as Azera ≥ 0.5 returns `array<string, list<string>>` where an older one returned a flat
map. PHP's `smoke.php` checks the constant against `Response::text()->getHeaders()` so the two
cannot drift apart unnoticed.

Nothing else is implemented. Readiness is a 200 on `/text` with the right bytes, and a 404 on
anything else — which the smoke tests assert separately, because an application that answered the
payload for every path would satisfy the first check and be measuring a file server.

## The nine arms

| arm | language | model | what serves the request |
|---|---|---|---|
| `php-attach` | PHP | `attach` | Azera router + dispatcher in a child forked from `Volucer\Supervisor` |
| `python-attach` | CPython | `attach` | `falcon.App` through `wsgi.call` in a child forked from `supervisor.serve` |
| `ruby-attach` | Ruby | `attach` | a frozen Roda app through `Volucer::Rack` in a child forked from `Volucer::Supervisor` |
| `php-upstream` | PHP | `upstream` | **ePHPm**, Zend linked in via FFI, `[php] mode = "worker"` |
| `python-upstream` | CPython | `upstream` | the sweep's winner, serving Falcon |
| `ruby-upstream` | Ruby | `upstream` | the sweep's winner, serving Roda |
| `node-upstream` | Node.js | `upstream` | Fastify, N processes, `SO_REUSEPORT` |
| `python-serial-upstream` | CPython | `upstream`, serial | gunicorn `sync`, **one request per worker** serving Falcon — the control |
| `ruby-serial-upstream` | Ruby | `upstream`, serial | puma `-t 0:1`, **one request per worker** serving Roda — the control |

PHP now has both cells, which makes the PHP pair the one language where the same framework, the
same page and the same execution count are measured on both sides of the transport:

| | processes | concurrency | memory |
|---|---|---|---|
| `php-attach` | 1 supervisor + `WORKERS` forked children | one request per child | one interpreter, shared by fork |
| `php-upstream` | **one** `ephpm` binary | `WORKERS` PHP execution threads | one interpreter, in that process |

**ePHPm is the origin because it is the PHP equivalent of what the other arms have.** Fastify,
Falcon and Roda each run their own loop inside a process that serves HTTP directly; ePHPm does the
same for PHP by linking Zend in rather than proxying to PHP-FPM, so the web-server-to-PHP hop is
gone by construction. Its `[php] mode = "worker"` boots the framework once per thread and keeps it,
which is the only mode comparable with the other three — the default `per_request` mode builds a
fresh request context every time and would make PHP the one arm paying its boot per request.

Two consequences worth stating, because they are not obvious from the table:

- **`concurrency` is stamped from `WORKERS`, not inferred.** Left unset, ePHPm derives it from host
  parallelism and **clamps to `[2, 32]`** — it agreed with the other arms here by coincidence
  (6 cores) and would silently disagree on a 48-core host (32 against 48).
- **The process count is not comparable, and is not meant to be.** ePHPm is one process with
  `WORKERS` PHP threads; every other origin is `WORKERS` processes. What is held equal is the
  number of PHP executions, which is what an `attach` child count also is.
- **PHP has no serial control and cannot have one**, because that would need ePHPm to run `N`
  processes each serving one request, and it is a single binary by design. The `php` pair is a
  deployment comparison; its transport cost is the backend µs column.

The two serial arms are not another deployment model. They exist because **the pair alone cannot
isolate transport**: an `attach` *child* serves one request at a time, and every measured origin's
worker serves many, so holding the process count equal does not hold the number of requests in
flight equal. The controls are the same applications on the same process count behind a server
pinned to one request per process, which is the same per-process concurrency contract an `attach`
child has. See [the transport comparison](#the-transport-comparison) for which cell to read.

**Node has no `attach` arm**, because there is no Node worker SDK, and no serial control: its
single obvious server is one event loop per process, so a serial Node origin would be a different
*application*, not a different concurrency model. An arm the run did not measure is dropped from
the report rather than drawn as an empty bar.

### Installing ePHPm
There is no distro package, so `run.sh` requires `EPHPM` to be set explicitly rather than falling
back to whatever is on `PATH` — a machine with a *different* PHP application server must not
silently serve an arm named after this one.

```bash
# Pin both the release and the PHP patch: the binary embeds its own Zend build, so upgrading one
# without the other changes the interpreter under the arm.
version=0.20.1 phpver=8.5.13
curl -sL -o ephpm.tar.gz \
  "https://github.com/ephpm/ephpm/releases/download/v$version/ephpm-v$version+php$phpver-linux-x86_64.tar.gz"
tar xzf ephpm.tar.gz
export EPHPM="$PWD/ephpm-v$version+php$phpver-linux-x86_64/ephpm"
```

`run.sh` prints `ephpm: <version>` in its preflight and records it in `meta.txt`, beside the
`php:` line — they are two different Zend builds and can differ.

## Why these frameworks

One framework per language, chosen so that the *same application object* can be served both ways.
That constraint decides the list:

| language | framework | why it can be in both models |
|---|---|---|
| Python | **Falcon** | a plain WSGI callable, so `wsgi.call(app)` serves it; the SDK is WSGI-only — `volucer_worker/wsgi.py` states that ASGI is not a small extension |
| Ruby | **Roda** | an ordinary Rack app, so `Volucer::Rack.handler` serves it |
| Node.js | **Fastify** | there is only one Node model, so only the server choice matters |
| PHP | **Azera** | a framework in every other arm; a bare `match` here would be the one arm with no router to pay for, and would make the PHP column incomparable with `docs/12-BENCHMARKS.md` |

An ASGI framework (FastAPI, Starlette) cannot appear here at all: the Python worker SDK is WSGI,
so an ASGI arm could not be served by `attach`, and a framework present in only one of the two
models cannot answer the question this benchmark asks. That is why the fastest *available* Python
framework is Falcon rather than the fastest HTTP framework.

## The origin server is chosen by measurement

The HTTP server behind an `upstream` arm is a second variable, so it is not chosen by taste.
`scripts/sweep-origins.sh` measures the candidates behind an **identical** volucer config — same
template, same `kind = "upstream"`, same process count, only `command` differs — and writes the
winner to `results/origin-winner.env`, which `run.sh` sources.

| language | candidates | what differs |
|---|---|---|
| Python | `gunicorn`, `granian`, `uvicorn` | gunicorn's arbiter **is** in the data path; granian's workers share the socket; uvicorn is ASGI-only and **cannot load this app** |
| Ruby | `puma`, `falcon`, `agoo` | puma's workers inherit the listener; falcon's fibres are a different concurrency model; agoo is a C server |

`uvicorn` is in the list to be *excluded by measurement*: the sweep records it as `INCOMPATIBLE`
rather than quietly omitting it, because "we did not try it" and "it cannot run the application"
are different facts.

A server that cannot start the app is recorded as `NOT-STARTED` with the origin's own error
message, never retried into a plausible-looking zero.

The winner is re-derivable: delete `results/origin-winner.env` and run the sweep again. No
template is hand-edited, so a config cannot drift away from the measurement that justified it.

## Two environments

`attach` needs `fork()`: `os.fork()` for Python and `Process.fork` for Ruby. Both SDKs refuse to
run a supervisor on Windows rather than silently degrading to one process, so:

| | where | what for |
|---|---|---|
| **lint + logic** | any machine with the interpreters | `php -l`, `node --check`, `python -m py_compile`, `ruby -c`, and the four `smoke.*` scripts |
| **smoke** | WSL2 Ubuntu 24.04 | `run.sh --smoke`: start all nine arms, gate every body, count every pool, stop. One round only. **Numbers never published.** |
| **publish** | the 6-core bare-metal laptop, load generated from a second machine | the sweep, the published grid, the committed rows |

### The published grid is measured with the load generator on another machine

**`run.sh` and `sweep-origins.sh` take `CLIENT_SSH` and `CLIENT_TARGET_HOST`, and the committed
grid was produced with both set.** This is the single most important fact about the numbers in
`results/`, because the difference is not small:

| | generator on the measured host | generator on another machine |
|---|---:|---:|
| `php-attach` | 26,025 rps | **47,223 rps** |
| `python-upstream` | 21,700 rps | **42,355 rps** |
| front-end µs/request (`php-attach`, `c=64`) | 99.6 | **36.6** |

Both columns are real measurements; only the second is a measurement of the *server*. When `wrk`
runs on the host under test it competes for the same cores, the same LLC and the same memory
controller as the arms, so the front-end's CPU per request carries the client's cache pressure.
Splitting them changed the front-end figure by **1.3× to 2.7×** depending on the arm — larger than
any difference between the arms the table exists to compare.

Both columns are medians across the three rounds, at `c=64`. **Comparing a peak against a median
is the mistake this table used to make**: it quoted 238 µs, which is not a front-end figure at all
— it is the *backend* column of `php-attach` at `c=12`, a different cell of a different run.

Two caveats on the comparison, because they are properties of the two runs rather than of the
client's position:

- **The host is the same in both columns** (the 6-core laptop), but `WORKERS` is not: the local run
  used 12 workers, the remote run 6. Absolute rps is therefore *not* the clean part of this table;
  the front-end µs is, because it is per request.
- **`ruby-attach` barely moves** (161 → 125 µs, 1.28×) while every other arm moves 1.9× or more.
  That is not the client going easy on Ruby: that arm is front-end bound at 4k rps, so `wrk` on the
  same host was never competing hard enough to distort it. The arms that gain most are the ones
  whose rate was high enough for the client's cache footprint to matter — which is the effect.

```bash
# On the machine under test. `benchclient` is any ssh destination whose PATH has wrk; only the
# wrk command line and its output cross that connection, never the load.
CLIENT_SSH=benchclient CLIENT_TARGET_HOST=192.168.178.56 \
    bash benchmarks/languages/scripts/sweep-origins.sh

CLIENT_SSH=benchclient CLIENT_TARGET_HOST=192.168.178.56 \
    bash benchmarks/languages/scripts/run.sh
```

`SERVER_BIND` is derived from `CLIENT_SSH` (`0.0.0.0` when remote, `127.0.0.1` otherwise) so the
two cannot disagree — a remote client and a loopback bind is never a configuration anyone wants,
and the failure it produces looks exactly like a broken arm. `meta.txt` records which mode was
used, because a reader looking only at `host: 6 cores` has no way to tell the two runs apart.

Two consequences worth stating:

- **The client must not be the ceiling.** `wrk` on the second machine reached 93k rps against a
  59-byte response over the 1 Gb link, and the fastest arm here is 52k, so the generator has
  headroom. Check it before quoting a remote run: a client that cannot carry the rate measures the
  cable. A WiFi link topped out at ~40k that way, below every rate in this table.
- **`WORKERS` is still this host's core count**, so a 6-core host gives every arm 6 workers. That
  is why the committed grid has 6 workers where an earlier one had 12 — compare it per worker, not
  per run, or the two runs are not comparable at all.

### Provisioning WSL2 (once)

```bash
sudo apt-get update
sudo apt-get install -y build-essential curl git wrk
curl -fsSL https://deb.nodesource.com/setup_24.x | sudo -E bash -
sudo apt-get install -y nodejs ruby-full
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
# then, in a fresh shell:
cargo build --release          # for the binary under test
```

The three installs:

```bash
composer install --no-dev
python -m venv .venv && .venv/bin/pip install -r benchmarks/languages/python/requirements.txt
BUNDLE_GEMFILE=benchmarks/languages/ruby/Gemfile bundle install
npm --prefix benchmarks/languages/node ci
```

### Two things the harness refuses, and why

- **A checkout on `/mnt/e` or any network filesystem.** WSL's 9p bridge makes every `require` and
  `import` in every boot path a VM round trip. On a constant page that is not a rounding error; it
  is a per-request cost charged to all nine arms. Copy the checkout into the distro's own
  filesystem (`~/volucer-competition`) and run it there. `refuse_foreign_fs` in
  [`scripts/lib.sh`](scripts/lib.sh) enforces this.
- **xdebug in PHP.** This repository measured it as roughly a 2× difference, which reads as a
  server result. `run.sh` refuses to start.

WSL2 numbers are a smoke screen, never a result: they prove the nine arms start, serve the right
bytes and tear down. Only rows from the bench VM are committed.

## Running

```bash
bash scripts/run.sh                  # ROUNDS=3 CONC=4,8,16,32,64 DUR=10s
bash scripts/run.sh --smoke          # start, gate, count, stop
ROUNDS=1 CONC=32 DUR=3s bash scripts/run.sh    # a quick real run
```

| variable | default | what it is |
|---|---|---|
| `ROUNDS` | `3` | timed rounds per arm |
| `CONC` | `4,8,16,32,64` | wrk concurrency levels |
| `DUR` | `10s` | per cell |
| `WARMUP` | `2s` | first touch, discarded |
| `THREADS` | `nproc` | wrk threads, fixed across cells, clamped to `-c` |
| `WORKERS` | `nproc` | processes per arm: dialled connections *and* forked children on `attach`, origin workers on `upstream` |
| `PHP_JIT` | `on` | whether the PHP arms run with OPcache's JIT compiler — see below |
| `PHP_JIT_MODE` | `tracing` when on, `disable` when off | `opcache.jit`; override to pin a mode |
| `PHP_JIT_BUFFER` | `64M` when on, `0` when off | `opcache.jit_buffer_size` |
| `VOLUCER` | `$HOME/volucer-bench/target/release/volucer` | the binary under test |
| `ARMS` | all nine | a comma list, for measuring one pair or one language |
| `ROUND_ROBIN` | `1` | interleave arms and rotate which goes first |
| `RUNDIR` | `benchmarks/languages/results` | TSV, meta, logs, stamped configs |

### `PHP_JIT`, and why the default changed

`PHP_JIT` is `on` by default so that a languages run is comparable with the published `/echo`
matrix, which runs with JIT on. The two harnesses had silently diverged: `matrix.sh` uses
`opcache.enable_cli=1` plus `PHP_INI_SCAN_DIR`, while this one set `opcache.enable_cli=0` for the
attach supervisor — and with opcache off, the JIT buffer is never initialised, so every forked child
ran interpreted. `PHP_JIT=off` reproduces a pre-JIT run; the supervisor wrapper's probe fails the run
if the requested state did not take effect, because a JIT flag that silently does nothing is invisible
in every column of `results/languages.tsv`.

The size of the effect depends on how much application work a page does, and both halves are measured
in [`results/limits/CEILINGS.md`](results/limits/CEILINGS.md):

| page | JIT off | JIT on | effect |
|---|---:|---:|---:|
| `/text` (this benchmark: one route, constant body) | 82,927 | 83,242 | **+0.4%** |
| `/echo` (`apps/azera`: 119 routes, full framework boot) | 84,218 | 98,837 | **+17.4%** |

A one-route constant-body page has no loop for tracing to compile, so JIT cannot help it. That is
also why this benchmark's own rows are *not* invalidated by the change: for `/text` the difference is
inside the round-to-round spread. It matters when a languages row is compared against a published
`/echo` figure, which is the case that motivated the default.

On `/text` the change is mostly visible in the backend column rather than the rate: backend CPU drops
from ~51.8 µs to ~33.7 µs per request, so the arm is genuinely cheaper per request even where the
rate does not move.


`WORKERS` is added to `CONC` if it is not already there, because `c = WORKERS` is the only cell
where all three concurrency models have the same number of requests in flight. A run cannot
produce a table with no like-for-like cell.

### `w` and `c` are two axes, and they are independent

The same distinction the volucer benchmark draws between `w=` and `c=` is here as `WORKERS` and
`CONC`, and they measure different things:

| | this harness | volucer benchmark | what it controls |
|---|---|---|---|
| **server side** | `WORKERS` | `w=` | dialled connections / forked children (`attach`), origin worker count (`upstream`) |
| **client side** | `CONC` | `c=` | concurrent connections `wrk` opens |

`WORKERS=1 CONC=100` is therefore already a valid, supported run: one dialled connection and one
forked child, with a hundred clients queued behind it. `run.sh` does not clamp either axis.

`WORKERS` raises the **ceiling**; `CONC` measures how close one process gets to it. Both are
worth having, and they answer different questions — `WORKERS` is the deployment question, `CONC`
at `WORKERS=1` is the single-process question.

### One worker, many connections

[`scripts/serial-arms.sh`](scripts/serial-arms.sh) runs every arm at `WORKERS=1` with a client
ladder starting at `c=1`:

```bash
bash scripts/serial-arms.sh                       # CONC=1,10,50,100 DUR=8s ROUNDS=2
ARMS=php-attach CONC=1,10,50,100,200 bash scripts/serial-arms.sh
```

Measured on this host for `php-attach` — the shape the script exists to show:

| `c` | rate | `p50` | `p99` | `1/p50` bound |
|---:|---:|---:|---:|---:|
| 1 | 2,079 rps | 0.46 ms | 0.86 ms | 2,160 |
| 10 | 4,336 rps | 2.27 ms | 5.12 ms | 440 |
| 50 | 4,259 rps | 11.14 ms | 32.17 ms | 90 |
| 100 | 4,366 rps | 21.84 ms | 63.30 ms | 46 |
| 200 | 4,292 rps | 44.24 ms | 110.43 ms | 23 |

Three things to read from it:

1. **The rate saturates at about 4,300 rps while `p50` grows with `c`.** That is one serial worker
   with a queue in front of it: after `c=10` the rate is flat and every extra client only buys
   latency (`0.46 ms` at `c=1` against `44.24 ms` at `c=200`). A worker serving concurrently would
   keep climbing instead.
2. **The 2.1x gain from `c=1` to `c=10` is the useful number.** It means one request was leaving
   the CPU idle — roughly half the single-connection latency was not compute — so a queue helps up
   to the point the worker is busy and not past it.
3. **At `c=1` the rate is `1 / latency`, not a throughput.** `2,079 rps` against a `1/p50` bound of
   `2,160` is a single client waiting for one complete request. `report.py` checks that bound and
   fails the table if a rate exceeds it, because a `us`/`ms` mix-up there would otherwise publish a
   1000x error as a plausible-looking latency.

**It never writes to `results/`.** `run.sh` truncates `languages.tsv` and `meta.txt` wherever it is
pointed, so a serial run at the default `RUNDIR` would replace the published grid with a
one-worker one, silently. `serial-arms.sh` keeps its own `results/serial/` and refuses an `OUT_DIR`
that resolves to the published directory.

### The ceiling is the number of children

The most misread fact in this benchmark, so it is measured rather than asserted.
[`scripts/worker-ceiling.sh`](scripts/worker-ceiling.sh) runs one arm at a fixed concurrency across
several worker counts:

| `WORKERS` | children | pool processes | rate at `c=64` | `p50` |
|---:|---:|---:|---:|---:|
| 1 | 1 | 3 | 4,267 rps | 13.98 ms |
| 4 | 4 | 6 | 15,485 rps | 3.73 ms |
| 12 | 12 | 14 | 26,084 rps | 2.15 ms |

Two things follow, and both are the point:

1. **`workers = 1` is three processes, not one.** volucer, the master, and one child the master
   forked. The child count is exactly `workers`: the master forks **one child per accepted
   connection** ([Supervisor.php](/E:/Sailantis/volucer-php-sdk/src/Supervisor.php:192)), and
   volucer dials exactly `workers` times. The three census columns above are that identity —
   `workers + 1` pool processes, so `workers` children.
2. **Throughput follows the child count**, 4.3k → 15.5k → 26.1k rps as children go 1 → 4 → 12, a
   **6.11x** rise. A pool limited to one request in total would not move. Where the climb stops is
   the host's cores, not the model.

So "`attach` serves one request per child" is a statement about the **unit**, never a ceiling of
one. Concurrency is `workers`, because `workers` dialled connections means `workers` forked children.

**`children:` is a cap, not a spawn count.** `Supervisor::serve($relay, $handler, int $children = 0)`
takes the third argument as a *limit* on concurrently live children — `0` is uncapped, and
`$limit = $children > 0 ? $children : null` guards the accept loop at
[Supervisor.php](/E:/Sailantis/volucer-php-sdk/src/Supervisor.php:346). It never creates a child;
the fork happens on accept. So `workers = 1, children: 64` is one dialled connection, one child,
and one request at a time — the cap never engages, because the master only ever accepts one
connection. Raising the cap cannot raise concurrency; raising `workers` is the only thing that
does, which is what the table above measures. The docblock's own warning points the same way:
"do not set it below the server's worker count, or some startup connections will remain unaccepted."

Note the measurement subtlety this exposes: `backend_pids` counts the master *and* its children, so
the child count is that minus one. Reporting the raw number as "children" would overstate every row
by one and hide the fact that it is exactly `workers + 1` — which is itself the evidence that
volucer dialled `workers` times and the master forked once per connection.

### The concurrency ladder, and why one level is not enough

The rung at `c = WORKERS` is the apples-to-apples cell. The rungs above it correct an intuition
that sounds right and is wrong:

**An `attach` arm does not plateau at `c = WORKERS`.** Its rate plateaus at
`children / service_time` — a *rate*, not a client count — which is only reached once `c` is large
enough that a queue always exists. On a fast page that is `c` many times the child count. Below it,
a child that goes idle between requests is idle work, and the aggregate rate still rises as more
clients queue behind it.

What the ladder shows is the *shape* difference, which is the more useful fact:

- **`attach`** climbs with a **rising `p99`**, because a client at `c = 64` is queueing behind
  `workers` children. Measured here from `c=12` to `c=64`: `php-attach` `p99` 1.64 → 5.51 ms
  (3.36x), `python-attach` 2.45 → 8.17 ms (3.33x), `ruby-attach` 8.48 → 27.50 ms (3.24x).
- **A measured origin** grows `p99` by a similar factor — 2.79x to 3.43x here — so latency growth
  alone is **not** the discriminator, and an earlier draft of this section wrongly said it was.
  What separates them is that the origin *keeps buying rate* with those clients (`python-upstream`
  1.92x, `node-upstream` 1.73x from `c=12` to `c=64`) while `attach` is already near its ceiling
  (1.17x to 1.45x). The queue costs both models latency; only one of them converts the queue into
  throughput.

The transport comparison prices the difference in rate; the ladder prices it in latency, and the
latency is what a deployment actually feels.

### But five of nine arms never reached their ceiling

The shape above is measured; the **conclusion** drawn from it is not always available, and the
report now says so per arm. An arm whose rate is still rising at the top rung has not been
saturated, so its "best rate" is where the *ladder* stopped rather than where the *arm* peaked.

Growth from `c=32` to `c=64`, per round, in the published grid:

| arm | growth | verdict |
|---|---:|---|
| `php-attach` | +4.2% | saturated |
| `python-attach` | +0.9% | saturated |
| `ruby-attach` | +0.1% | saturated |
| `python-serial-upstream` | −1.2% | saturated |
| `ruby-serial-upstream` | +13.6% | **still climbing** |
| `ruby-upstream` | +23.7% | **still climbing** |
| `php-upstream` | +34.2% | **still climbing** |
| `python-upstream` | +41.3% | **still climbing** |
| `node-upstream` | +56.8% | **still climbing** |

**This is why a cross-model rate comparison in this grid has to be read by model, not by arm.**
Every `attach` arm is saturated by `c=64` and every measured origin is not, so "`php-attach` is
faster than `python-upstream`" is a statement about a ceiling against a truncation — and it flips
depending on which estimator is used:

| | `php-attach` | `python-upstream` | winner |
|---|---:|---:|---|
| peak round | 50,079 | 45,386 | PHP by 10% |
| median of rounds | 40,470 | 41,098 | **Python** by 1.5% |

A 1.5% gap between a saturated arm and one still climbing 41% per doubling is not an ordering at
all. `hop-cost.sh` says the same thing from outside the grid: it reaches **56,773 rps** for
`php-attach` at `c=64`, above this grid's *peak* for the same arm, because it warms differently and
runs its own process lifecycle.

The honest reading is the within-language pair (same model on both sides, so saturation cancels)
and, for cross-model questions, `scripts/saturate.sh` — which exists to answer exactly this and
takes `SERVER_CPUS`/`CLIENT_CPUS` so the client cannot be the limit.

The run is **interleaved**: every arm is measured once per round, with the start rotating each
round. A blocked order measures one arm's whole grid and then the next, so a host that drifts
charges the drift to whichever arm ran last — a mistake this repository has published before.

## What is measured, per cell

`results/languages.tsv`, one row per (arm, concurrency, round):

| column | what it is |
|---|---|
| `rps`, `p50`, `p99`, `errors` | `wrk --latency` |
| `backend_cpu_us`, `frontend_cpu_us` | CPU per request for each half, from `/proc/PID/stat` deltas over the same interval |

The CPU split is the column worth reading. Every arm's tree holds exactly one `volucer` process
and everything else is the application, so the front-end is summed by process name and the backend
is the difference. That turns "8% slower" into "3× the CPU per request", which is how this
repository's largest finding was made.

`results/memory.tsv` carries PSS and RSS separately for the same reason `scripts/matrix.sh` does:
RSS counts a fork-shared page once per process and would flatter exactly the arms this benchmark
is about. PSS charges it once.

## Two things that will bite you

**`{origin}` must never sit inside a `${VAR:-default}`.** The origin command carries a `{origin}`
placeholder so the sweep can write a winner without baking in a port. Bash ends `${…}` at the
first unescaped `}`, and `{origin}` contains one — so

```bash
cmd="${ORIGIN_COMMAND_PYTHON:-$PYTHON -m gunicorn --bind 127.0.0.1:{origin} app:app}"
```

closes the expansion at the `}` of `{origin}` and **appends the rest of the default** to whatever
the variable already held. The observed result was granian being handed gunicorn's arguments
(`… app:app --chdir …/python app:app}`), exiting 2, and the arm recording a startup failure that
looks exactly like a broken server. `origin_command()` resolves each variable into a local first.

**The gate reads one GET, never a `HEAD`.** `curl -I` sends HEAD, and none of these applications
route HEAD: Falcon answers 405 with an `application/json` error body, Roda answers 404 with
`text/html`. Gating the content type from `-I` therefore checks the *error page's* header, and the
failure looks like a wrong framework default. Both the body and the header come from the same GET.

Two more that the harness already guards, listed because they cost a run each when they were not:

- **A body hashed with `$(...)` is short by its trailing newlines.** `text.txt` ends with `\n`, so
  every arm — including correct ones — failed the gate at 58 bytes against 59. Hash the file.
- **A config directory is cleared before stamping.** A config stamped by an older version once
  survived into a run and made an arm fail on a `command` line no template contained.

## Reading the report

```bash
python3 scripts/report.py
```

The report prints, in order: the per-language pair at one concurrency, the transport comparison
against the serial control, any caveats the data itself raises, the concurrency ladder with its
gain and `p99` tables, a proof that `attach` children are serial, every arm at its best
concurrency, and memory at peak.

- **A `FAIL` row is never a zero.** A cell whose retries all produced nothing is a failure; a zero
  would be averaged as a real measurement of an arm that never ran.
- **The ratio is the finding.** Absolute throughput is a property of the host; the attach↔upstream
  factor and the CPU-per-request column survive a host change.
- **Cross-language rows are framework + runtime + server.** Not a runtime comparison, and the
  report says so beside the table rather than hoping a reader knows.
- **Caveats are computed, not written down.** A pair ratio at or above 1.0 in a language whose
  origin won on raw throughput, a round-to-round spread wider than a gap, an arm sampled at two
  different process counts — each is a statement about *this* run, so each is derived from the data
  and printed rather than hardcoded into the prose where it would eventually be false.

### The transport comparison

Two ratios, and they answer different questions. Both are in the report; conflating them is the
mistake this benchmark exists to avoid.

| table | compares | answers |
|---|---|---|
| **the pair**, at `c = WORKERS` | `attach` against the *measured* origin, same process count, same client load | "what do these two **deployments** do against N clients" |
| **the transport comparison**, at `c = WORKERS` | `attach` against the *serial* origin, one request per process on both | "what does the **transport** cost" |

The first is the honest answer to a deployment question, and its ratio is dominated by concurrency:
`attach` forks one child per dialled connection and each **child** serves one request at a time, so
`N` connections with one child each is `N` requests in flight; Granian runs an event loop per
worker, Puma serves several threads per worker, Fastify is one loop per process — each serves
several requests per worker. On a constant page that gap is most of the result, and a reader who
took it as "the transport is 2-4× slower" would be reading it wrong.

Note the asymmetry in what "one request at a time" applies to: an `attach` **child** is serial, an
origin **worker** is not. That is why the same process count is not the same in-flight count.

The serial control removes it. `gunicorn --worker-class sync` and `puma -t 0:1` are the same two
applications, the same process count, pinned to one request per process — the same concurrency
contract `attach` has. At `c = WORKERS` neither side can be deeper than `WORKERS`, so what is left
in that ratio is transport, front-end cost and process cost.

**But the control is only as good as its server, and that differs by language.** Puma's serial mode
is the same server that won the Ruby sweep, so the Ruby control isolates transport. Granian won the
Python sweep and has no usable serial mode — its WSGI path runs each request on a blocking thread,
and `--blocking-threads 1` measured *faster*, so it cannot be pinned — which makes the Python
control gunicorn's `sync` worker instead: a different, and measurably weaker, server. On this
host it ran at 0.45x the measured Python origin, so the Python `attach / serial` figure mostly
measures the weaker control and only `attach / measured` is quotable there. The report computes
that ratio and says so, because a reader who took 2.4x as "the Python transport is 2.4x slower"
would be reading a server comparison.

The caveat on the CPU columns, stated because it is easy to over-read them: CPU per request is
*measured total CPU / requests served*. The front end has a fixed per-second cost, and on the slower
arm that fixed cost is divided by fewer requests, which inflates the figure. Read the CPU column
within a model across concurrency levels, not as a transport verdict on its own.

### What the pair isolates cleanly, regardless of concurrency

**Memory per served process.** An `attach` pool boots the application once and forks, so one
interpreter, one framework image and one bytecode cache are shared across every worker; an origin
pays for each of them once per process. That comparison does not depend on how many requests a
process serves at once, which is why it leads the memory table's summary line.

### The serial premise is checked, not assumed

The whole comparison rests on "an `attach` child serves one request at a time", so the report proves
it from the run: at a concurrency well above the worker count, if the children are serial the pool
is saturated, and the rate should stop rising while `p50` grows in proportion to the queue. A model
that served several requests per child would show a flat `p50` and a rate still climbing. Both
halves are asserted, because either alone is ambiguous.

Measured on this host at `WORKERS=12`: `ruby-attach` moved from 4,122 to 4,809 rps (**1.17x**) between
`c=12` and `c=64`, while its `p50` rose from 2.60 ms to 11.95 ms (**4.60x**). That is a queue, and it
is what "one request per **child**" means in practice. The same check on the other two:
`php-attach` 17,970 → 26,025 rps (1.45x) with a `p50` rise of 3.48x; `python-attach` 12,872 →
16,766 (1.30x) with 3.95x. Rate nearly flat relative to latency, latency multiplying roughly with
`c/children` — the same signature.

The `WORKERS=1` row of the ceiling table is the sharpest form of the same evidence: one child, `c=64`,
4,267 rps and a `p50` of 13.98 ms against 2.15 ms at twelve children. A single child is a single
request at a time, and the queue in front of it is the latency.

Note what this check does **not** say. It says a pool of `N` children serves `N` requests at once
and queues the rest; it does not say the pool is capped at one, or that raising the worker count
would not help. The [ceiling measurement](#the-ceiling-is-the-number-of-children) is the one that
answers that, and it answers it with a rising rate.

### The winner's confounds are printed, not hidden

Which origin server won, and whether its master is in the data path. A Python-vs-Ruby difference on
the upstream side cannot be read as a runtime difference without meeting that line first, and the
sweep file records what lost and why.

## Where the money goes: `scripts/hop-cost.sh`

The grid cannot say what the proxy costs, because volucer is in every row — its cost is a constant
folded into each arm. `hop-cost.sh` answers it by putting the **same** ePHPm origin behind no front,
behind nginx, and behind volucer, with the `attach` arm beside them for scale.

```bash
CLIENT_SSH=benchclient CLIENT_TARGET_HOST=192.168.178.56 scripts/hop-cost.sh
```

Measured on the 6-core host, medians of 3 rounds, generator on another machine:

| configuration | c=64 rps | front cores | origin cores | p50 |
|---|---:|---:|---:|---:|
| `ephpm-direct` | 44,622 | — | 2.88 | 0.62 ms |
| `nginx-ephpm` | 42,460 | **1.02** | 2.86 | 0.66 ms |
| `volucer-ephpm` | 39,018 | **1.32** | 2.68 | 0.73 ms |
| `volucer-php-attach` | 56,773 | 1.82 | 1.93 | 0.54 ms |

Three things this measures that the grid cannot:

1. **The origin's share of the CPU is the same behind either proxy** (2.86 against 2.68), so the
   difference between the two proxies is genuinely the proxy: **nginx spends 1.02 cores where
   volucer spends 1.32**, about 0.30 cores per 40k requests.
2. **One request per process is not the only way to be fast.** `attach` beats every proxied
   configuration here including direct ePHPm access, because it has no origin hop at all — the
   request reaches PHP in the process volucer already has open.
3. **`ephpm-direct` is not the ceiling.** At `c=128` it reaches 57,509 rps on 3.42 cores, while
   `attach` reaches 53,843 on 3.63 — the two are within the noise of each other, and the box is
   not saturated in either case.

The script prints `front_cores` and `origin_cores` per cell for the reason `run.sh` records
`frontend_cores`: **a cell well below the host's core count is limited by the client, not the
server**, and a rate quoted from one is a measurement of the generator. On a 6-core host with a
remote `wrk` this matters — every cell above used 3–4.4 of the 6.

## What this run measured

WSL2, 12 cores, `WORKERS=12`, three rounds, `c = 4,12,32,64`. **These numbers are a smoke screen and
are not a published result** — they are here so the shape is on the page, not so a reader quotes
them.

| | attach | upstream |
|---|---:|---:|
| median total PSS (the Python+Ruby pairs) | **84 MB** | **269 MB** (3.19x) |
| best rate, PHP | 26,025 rps | — |
| best rate, Python | 16,766 rps | 21,700 rps |
| best rate, Ruby | 4,809 rps | 17,525 rps |
| rate at `c=12`, Python | 12,872 rps | 11,306 rps |
| rate at `c=12`, Ruby | 4,122 rps | 10,130 rps |

The clean result is **memory**, and it is the one the pair supports without a concurrency argument:
`attach` shares one interpreter, one framework image and one bytecode cache across the whole pool;
an origin pays for each of them once per process. 84 MB against 269 MB at the same process count.

The rate comparison needs the caveats above, and the honest summary is: `attach` is not a slow
transport. Its **child** is serial, which makes `N` children `N` requests deep — measured as a
6.11x rise when the child count went 1 → 12. Per request it is competitive: PHP `attach` beat every
origin arm here, and Python `attach` beat its measured origin at `c=12`. What attach cannot do is
serve more requests than it has children, which shows up as a latency curve rather than a rate gap,
and which raising `WORKERS` addresses until the host's cores run out.

The round-to-round spread **within a cell** is 1.06x median (worst 1.70x on `php-attach` at `c=12`),
so a ratio needs to clear roughly that much to mean anything. Anything worth publishing still needs
the quiet host, which is the whole reason for the VM.

## Layout

```
text.txt              the payload — the one copy of the bytes
php/                  Azera app, attach supervisor, ePHPm worker entry, smoke.php
python/               Falcon app, attach entry, requirements.txt, smoke.py
ruby/                 Roda app, config.ru, attach entry, Gemfile, smoke.rb
node/                 Fastify server (3 cluster modes), package.json, smoke.js
conf/                 attach + four upstream TOML templates (+ the ePHPm side of the PHP arm)
scripts/lib.sh        tree/PSS/CPU helpers, stamping, the body gate
scripts/run.sh        the harness
scripts/sweep-origins.sh   which origin server, by measurement
scripts/worker-ceiling.sh  does the rate follow the child count? (separate experiment)
scripts/report.py     TSV -> the tables
scripts/hop-cost.sh   what each hop costs: ePHPm direct, behind nginx, behind volucer
results/              languages.tsv, memory.tsv, meta.txt, sweep.tsv, origin-winner.env,
                      worker-ceiling.tsv, report.md
```

Every file is under this directory. `apps/hello/`, `scripts/arms.sh`, `scripts/matrix.sh` and
`scripts/bench-report.py` are untouched, so this benchmark cannot move a published number.

## Smoke tests

Each arm's real logic without a server. They all assert the status, the bytes against `text.txt`
by sha256, the content type, and a 404 for a path that is not `/text`:

```bash
php    benchmarks/languages/php/smoke.php
python benchmarks/languages/python/smoke.py
ruby   benchmarks/languages/ruby/smoke.rb
node   benchmarks/languages/node/smoke.js
```

Their output is the same line, so a mismatch between two arms is visible immediately:

```
SMOKE OK: GET /text -> 200, 59 bytes, sha256 f810546d7ab444a9
```
