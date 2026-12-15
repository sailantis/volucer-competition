# The hop, measured nine ways

`run-hop.sh` answers one question: **what does it cost to put a PHP request outside the process that
owns the socket?**

It exists because `volucer/docs/02-BACKENDS.md` answered it with a pair of numbers that were not the
pair they were labelled as. The detail is in that document's *"Why Volucer does not fork itself
instead"* section and in the script's own header; the short version is that 151,735 and 155,468 are
both `embedded_language` **modes** — no transport in either — and the first is ePHPm's, not this
project's. Quoting them as "the hop, over a pipe" against "no hop" priced a transport that neither
number contains.

## The arms

| arm | what it is | hop? |
|---|---|---|
| `ephpm-direct` | ePHPm serving HTTP itself. The denominator. | none |
| `worker` | volucer `kind = "worker"`: one PHP process per slot, reached over a socket or pipe | yes, **per request** |
| `attach` | volucer `kind = "attach"`: a plain **CLI** PHP supervisor forks per connection from one booted heap | yes, per request on a socket |
| `serve` | `attach` again, but the master is `volucer-php-host --serve`: an **embedded NTS engine** forks per connection, re-entering PHP per HTTP request | yes, per request |
| `serve-resident` | the same host, but each child holds **one resident PHP request** and loops over its connection | yes, per request |
| `embedded` | volucer `kind = "embedded_language"`: the interpreter inside volucer's process | none |
| `swoole-base` | `SWOOLE_BASE`: each worker `accept()`s and serves in-process (control) | **none** |
| `swoole-process` | `SWOOLE_PROCESS`: reactors `accept()` and pass the **fd** to a worker (control) | one handover **per connection** |
| `swoole-upstream` | `swoole-base` behind volucer, `kind = "upstream"` (control) | one volucer hop, per request |

All arms serve the same application (`../php/`), the same route and the same 59-byte body, and every
arm is gated on the **bytes** it returns — not on a 200. An arm that answered with PHP's source or
with a different payload fails the gate rather than being timed.

The two `serve` arms are the point of the directory: same backend, same transport, same
fork-per-connection shape, differing only in **where the application boot lands**. `serve` re-enters
PHP per request, so the bootstrap runs every time; `serve-resident` boots once per child and the
entrypoint loops. On the rig that is 54,147 against 90,793 rps at `c=384` — the same code, 68% apart,
and the reason `resident` became the default.

They are not in the default arm set because they need a `volucer-php-host` built with
`--features host,serve` against an **NTS** SDK, and it refuses to start under a ZTS one by design
(`fork_requires_nts`). Making them defaults would turn a missing prerequisite into a missing row in a
table that otherwise looks complete. `run-hop.sh` pins `--serve-mode` explicitly on both arms for the
same reason: a mode left to default would silently measure whatever the default happened to be, which
is the failure this whole directory exists to avoid.

The three `swoole` arms are **controls, not candidates**: a Swoole server owns its listening socket, so
the volucer equivalent is `kind = "upstream"` and it pays the hop. See
[`RESULTS-swoole.md`](RESULTS-swoole.md) — the short version is that they show a warm, multi-process
server reaching `embedded_language`'s throughput without an in-process interpreter, and that Swoole's
`PROCESS` mode is **not** a per-request hop: the master passes the connection's file descriptor to a
worker once, which is why it does not pay what `worker` pays.

## The cache arms, and why they are variants rather than arms

`CACHE_ON=1` adds two rows: `attach-cache` and `upstream-cache`. Each is the arm it is named for
**with `[server.cache]` in front of it and nothing else changed** — same backend, same application,
same `/text`, same pool of worker processes. That is deliberate: a cache is not an arm, it is a
multiplier on one, and two rows whose baselines also differed would be a comparison between two
things rather than a cost.

| arm | is | compared against |
|---|---|---|
| `attach-cache` | volucer `attach`, fork, with a cache in front | `attach` |
| `upstream-cache` | `swoole-base` behind a caching volucer | `swoole-upstream` |

**`/text` is the honest route, not a convenient one.** `TextController::indexAction` re-renders the
same constant through the framework's router and dispatcher on every request — no database, no I/O —
so these arms price a *warm application that is still doing its work*. It is the cheapest origin here,
which makes the reported saving a **floor**: a real page that reads a database gains more. A static
file would have measured the filesystem instead, and a cached static file is the easiest number in
this area to make look good.

The arms are opt-in because they roughly double a run, and because a deployment that has never written
`[server.cache]` is the one this directory has always measured. `CACHE_POOL_BYTES` (default `64MiB`)
sizes the pool against a 59-byte page, so a run cannot silently become a test of the eviction path.

**Their coroutines stay off, and that is a correctness setting rather than a tuning one.** A warm
framework container is process-scoped state — `AppContext::instance()` is a static, rebuilt by
`bootstrap()` once per worker and mutated per request — which is only safe while nothing yields inside
a request. Measured with `SWOOLE_COROUTINE=1` on the dispatch loop's own object: no yield inside the
request gives 400/400 correct answers, a 2 ms yield gives **0 correct out of 25 that returned, the
rest fatal**, each having read a different request's container entry. `GET /text` does no I/O, so the
gate cannot see this; `RESULTS-swoole.md` has the table and the three ways out.

## Running it

```bash
CLIENT_SSH=root@192.168.9.139 CLIENT_TARGET_HOST=192.168.9.138 \
ROUNDS=3 CONC=384 DUR=10s WORKERS=48 \
  bash benchmarks/languages/hop/run-hop.sh
```

Adding the `serve` arm — it needs its own host binary and the library its engine links against:

```bash
ARMS_ONLY=attach,serve \
SERVE_HOST=~/vpp-serve/target/release/volucer-php-host \
PHP_LIB_DIR=~/phpbuild/sdk-8.5.13-nts/lib \
  bash benchmarks/languages/hop/run-hop.sh
```

The NTS engine is not a by-product of the ZTS one: `--enable-zts` and `--disable-zts` change the ABI
every extension is compiled against. Build it with the plugin's own script, which asserts the result
rather than trusting configure:

```bash
scripts/build-php-sdk.sh ~/php-8.5.13 ~/phpbuild/sdk-8.5.13-nts shared nts
```

| variable | meaning |
|---|---|
| `CLIENT_SSH`, `CLIENT_TARGET_HOST` | put `wrk` on another machine. Without it the generator shares the measured host and charges its own cache pressure to every arm. |
| `WORKERS` | processes for `worker`/`attach`. `SWOOLE_WORKERS` defaults to it, so the Swoole arms are sized identically and the comparison is not a worker-count comparison. |
| `EMBED_LANES` | `lanes` for `embedded`. **Not the same number as `WORKERS`** — see below. |
| `WORKER_TRANSPORT` | `pipe` (default) or `socket` — see below, the trade is host-specific |
| `ARMS_ONLY` | e.g. `worker,embedded`, so one arm's curve does not cost four arms' runtime |
| `OUT_DIR` | where the TSV, the report and the per-arm logs go |
| `MODULE` | path to `libvolucer_php.so`; default is the plugin's `target/release` |
| `SERVE_HOST`, `PHP_LIB_DIR` | the `--serve` host binary and the `lib` directory of the NTS engine it links |
| `SWOOLE_ON` | add `swoole-base` and `swoole-process` |
| `SWOOLE_UPSTREAM_ON` | add `swoole-upstream` (separate flag: it is a different question) |
| `SWOOLE_PHP` | the interpreter that loads the extension; defaults to `PHP` |
| `SWOOLE_WORKERS` | Swoole worker processes; defaults to `WORKERS` |
| `SWOOLE_COROUTINE` | `1` turns Swoole's coroutines on. **Breaks this application** — a warm container is process-scoped state and cannot survive a yield; see `RESULTS-swoole.md`. |
| `PHP_INI_SCAN_DIR_ARM` | a scan dir **without** `swoole.so`, applied to the `attach` baseline so an unused extension cannot inflate it |
| `CGROUP_ROOT` | where cgroup v2 lives, `/sys/fs/cgroup` by default — see the CPU note below |

## Two measurements that are easy to get wrong, and are wrong by default

**Memory is PSS, not RSS.** `attach` and `serve` fork their children from one heap, so most of their
pages are shared copy-on-write. Summing RSS over the tree counts the interpreter and the OPcache
segment once per child, which makes the two arms whose entire reason for existing is shared memory
look like the two most expensive ones in the table. The harness sums `Pss` from each pid's
`smaps_rollup`, so a shared page is divided among its sharers and the total is the footprint the arm
actually costs.

**CPU is a cgroup counter, not a `/proc` delta.** Differencing `utime+stime` over "the tree as it is
now" is sound for `worker` and `attach`, whose 48 processes live for the whole cell, and for the
single-process arms. It cannot measure `serve`: that arm forks a child per accepted connection and
reaps it when the connection retires, so pids leave the tree mid-cell and the second sum can be
*smaller* than the first. Measured that way this harness printed

```
serve   c=384   54,399 rps   front 3.07   interp -0.88   total 2.19 cores
```

— a negative charge, and a `total` that, divided into the rate, makes the slowest arm in the table
look like the most efficient one. Sampling the tree instead of differencing it fixes the arithmetic
and corrupts the measurement: polled every 0.2 s the process arms lost ~6% of throughput, because the
polling is CPU the arms are charged for.

So each arm runs inside its own cgroup v2 and the cost is the group's `cpu.stat` `usage_usec`
before and after the cell. A group counter cannot lose a reaped child, and reading it twice per cell
costs nothing. The `front` / `interp` split is still `/proc`-derived and is labelled approximate; the
total is not. If the `cpu` controller is unavailable the harness falls back to the delta method, says
so in `meta.txt`, and leaves the column out for `serve` rather than printing a number it cannot
defend.

**cgroup membership is inherited, but not retroactively.** Writing one pid to `cgroup.procs` moves
that thread group and nothing else — a child that already exists stays where it was. An arm that
forks all of its workers in its first few milliseconds therefore *races* the admission, and when the
fork wins, the workers are outside the measured group. This surfaced as `swoole-base` reporting
`interp 4.95 cores` from `/proc` (which walks the tree, so it cannot miss a worker) beside
`total 2.45 cores` from the cgroup in one round and `5.19` in the next: a column disagreeing with
itself by 2× across rounds is a race, not noise.

`attach` and `serve` never showed it because they fork from an *already admitted* master, so
inheritance covers them; Swoole forks before anybody admits anything. The harness now calls
`cgroup_admit_tree` after the arm is ready and its fork storm is over, which is why a `total` that
disagrees with `front + interp` is a bug to investigate rather than a rounding artefact.

## Three settings that are not free choices

**`lanes` is not `workers`.** A `worker` slot is a process — a scheduler entity the kernel can park,
where 96 of them on 12 cores is oversubscribed but survivable. An `embedded_language` lane is a
*thread inside the measured process*, and volucer warns at 96 that "the interpreter's threads and the
HTTP runtime's threads contend for the same cores", recommending roughly half the core count. The
default here is half the cores, and the value is printed beside every number.

**`transport = "pipe"`, and it is measured rather than inherited.** `scripts/arms.sh` records the
socket winning on front-end CPU — 45.6 µs against a pipe's 56.4 µs, at 96 workers on a different host
— and the mechanism is real: a pipe has no descriptor a runtime can register, so a pipe slot parks an
*exchange thread* on it while a socket slot is awaited. Re-measured here at 48 workers and `c=384`,
two interleaved pairs per transport, the ordering reverses:

| transport | rps | front-end cores | p50 |
|---|---:|---:|---:|
| `pipe` | 82,160 / 82,128 | 5.51 / 5.52 | 4.26 / 4.28 ms |
| `socket` | 75,221 / 75,835 | 4.49 / 4.47 | 4.94 / 4.88 ms |

The socket does exactly what it promises — about one core less of front-end CPU — and still loses 9%
here, because the exchange thread it saves costs less than the syscall it replaces. **"Prefer the
socket" is a statement about a slot count and a host, not a rule**, so this is parameterised rather
than defaulted silently in either direction.

**`CLIENT_SSH` is strongly preferred.** `run.sh` and `hop-cost.sh` both put `wrk` on a sibling VM for
the same reason. Every row here prints the server's own core count so a cell that used fewer cores
than the host has is visibly unsaturated rather than merely suspected of it.

## What it found

The committed run is `RESULTS.md` (the report), `RESULTS.tsv` (one row per arm/concurrency/round)
and `RESULTS-meta.txt` (host, versions and every setting). `RESULTS.md` is generated from the TSV,
so the two cannot drift.

On the 12-core rig, one client VM, medians of three rotated rounds, 48 slots and 8 lanes:

| arm | rps @c=192 | rps @c=384 | p50 @c=384 | p99 @c=384 | total cores | PSS |
|---|---:|---:|---:|---:|---:|---:|
| ePHPm direct | 146,831 | 156,731 | 1.91 ms | 4.88 ms | 10.78 | 168 MB |
| `worker` (pipe) | 82,314 | 88,250 | 3.96 ms | 13.06 ms | 10.30 | 934 MB |
| `attach` (fork from CLI PHP) | 93,187 | 89,604 | 4.17 ms | 10.83 ms | 9.58 | 111 MB |
| `serve` (per-request) | 54,126 | 54,147 | 6.98 ms | 19.49 ms | 10.61 | 81 MB |
| `serve-resident` | 91,532 | **90,793** | 4.04 ms | 10.49 ms | 9.54 | **82 MB** |
| `embedded_language` | **157,550** | **159,721** | **1.53 ms** | **3.20 ms** | 9.11 | 66 MB |
Four things worth keeping:

- **`--serve` was 40% slow because of its *mode*, and the mode is now fixed.** Per-request answers
  54,147 rps; **resident** answers **90,793**, a 68% improvement that puts it within 1.3% of
  `attach`. Same backend, same transport, same fork-per-connection shape — only the boot placement
  differs: per-request re-enters PHP's lifecycle for every HTTP request, so the bootstrap runs 100,000
  times; resident opens one PHP request per *child* and the entrypoint loops, so it runs 48 times.
- **The engine was never the variable.** The per-request arm's null-script ceiling was 90,140 rps —
  within 2.2% of `attach` — and `resident` lands in the same place. So an embedded NTS engine and a
  plain CLI PHP reach the same rate through the same hop, and the only thing that ever separated the
  arms was where the boot sat. **Prefork's whole value is that the fork follows the application
  boot**; `attach` does that in its master, `resident` does it in its child, `per-request` did neither.
- **`serve-resident` is the smallest process arm and matches the fastest of them.** 82 MB summed PSS
  against `attach`'s 111 MB at the same rate, because its master holds only the embed engine while
  its 48 children are COW forks sharing the application pages they booted. `attach`'s master must hold
  the booted application for its children to inherit it, which is the same memory seen from the other
  side. Against `worker` either is ~8.4× lighter: a `worker` slot is a whole PHP process with its own
  OPcache segment (19 MB each). Neither reaches `embedded_language` (66 MB), which is in-process.
- **The hop costs about 40% of direct, and it is a fixed per-request cost.** `worker` is 0.561 of
  ePHPm at `c=192` and 0.563 at `c=384`; `attach` 0.635 and 0.572. Near-flat across a doubling of
  concurrency is the signature of a per-request toll, not a capacity limit — and the docs' old claim
  of "2.4%" was comparing two numbers with no transport in either.

`attach` and `worker` land within 6% of each other at `c=384`, which is worth stating plainly rather
than reading as a win for either: they differ in boot model as well as in memory. **None of the three
process arms closes the gap to `embedded_language`, and that gap is the transport** — which is also why
`serve` could not close it by changing which engine does the forking.
## Reproducing the null-script isolation

The two claims above that depend on *why* an arm is slow, rather than on how slow, come from pointing
the same arm at a script that does nothing. The `serve` one:

```bash
HOP=benchmarks/languages/hop
LD_LIBRARY_PATH=~/phpbuild/sdk-8.5.13-nts/lib \
  ~/vpp-serve/target/release/volucer-php-host --serve \
    --listen unix:/tmp/null.relay \
    --script "$PWD/$HOP/null/index.php" \
    -i opcache.enable=1 -i opcache.enable_cli=1
```

then point an `attach` config at `/tmp/null.relay` with `document_root = $PWD/$HOP/null`. `null/index.php`
returns the benchmark's own 59 bytes including the CRLF terminator, so the byte gate accepts it and the
run is comparable to a real one. It reached 90,140 rps against 55,105 for the real application, which
is the measurement that puts the distance between `serve` and `attach` in the boot rather than in the
engine.

## A cross-check that the harness is not the finding

`scripts/hop-cost.sh` predates this directory and measures a different set of arms. Running both on
the same host at `c=384`, `WORKERS=48` gave the `attach` arm **90,433 rps in both** — recorded here
as the matched observation it was, not as the value in the table above (which is a three-round median
of a different run, 93,249, and differs by the 3% these two runs differ by on anything). Two
independent harnesses producing the same number for the same arm in a matched run is the reason to
trust the `worker` row, which is where they share no code.
