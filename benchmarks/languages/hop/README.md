# The hop, measured five ways

`run-hop.sh` answers one question: **what does it cost to put a PHP request outside the process that
owns the socket?**

It exists because `volucer/docs/02-BACKENDS.md` answered it with a pair of numbers that were not the
pair they were labelled as. The detail is in that document's *"Why Volucer does not fork itself
instead"* section and in the script's own header; the short version is that 151,735 and 155,468 are
both `embedded_language` **modes** — no transport in either — and the first is ePHPm's, not this
project's. Quoting them as "the hop, over a pipe" against "no hop" priced a transport that neither
number contains.

## The five arms

| arm | what it is | hop? |
|---|---|---|
| `ephpm-direct` | ePHPm serving HTTP itself. The denominator. | none |
| `worker` | volucer `kind = "worker"`: one PHP process per slot, reached over a socket or pipe | yes |
| `attach` | volucer `kind = "attach"`: a plain **CLI** PHP supervisor forks per connection from one booted heap | yes |
| `serve` | `attach` again, but the master is `volucer-php-host --serve`: an **embedded NTS engine** forks per connection | yes |
| `embedded` | volucer `kind = "embedded_language"`: the interpreter inside volucer's process | none |

All five serve the same application (`../php/`), the same route and the same 59-byte body, and every
arm is gated on the **bytes** it returns — not on a 200. An arm that answered with PHP's source or
with a different payload fails the gate rather than being timed.

`serve` is the arm that answers "would an embedded NTS PHP that forks beat a plain CLI PHP that
forks?" It is not in the default arm set because it needs a `volucer-php-host` built with
`--features host,serve` against an **NTS** SDK, and it refuses to start under a ZTS one by design
(`fork_requires_nts`). Making it a default would turn a missing prerequisite into a missing row in a
table that otherwise looks complete.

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
| `WORKERS` | processes for `worker`/`attach` |
| `EMBED_LANES` | `lanes` for `embedded`. **Not the same number as `WORKERS`** — see below. |
| `WORKER_TRANSPORT` | `pipe` (default) or `socket` — see below, the trade is host-specific |
| `ARMS_ONLY` | e.g. `worker,embedded`, so one arm's curve does not cost four arms' runtime |
| `OUT_DIR` | where the TSV, the report and the per-arm logs go |
| `MODULE` | path to `libvolucer_php.so`; default is the plugin's `target/release` |
| `SERVE_HOST`, `PHP_LIB_DIR` | the `--serve` host binary and the `lib` directory of the NTS engine it links |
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
| ePHPm direct | 149,085 | 155,278 | 1.90 ms | 4.88 ms | 10.72 | 169 MB |
| `worker` (pipe) | 83,888 | 87,913 | 3.94 ms | 13.10 ms | 10.24 | 930 MB |
| `attach` (fork from CLI PHP) | 94,525 | 93,249 | 4.02 ms | 10.61 ms | 9.60 | 107 MB |
| `serve` (fork from embedded NTS) | 55,709 | 55,105 | 6.85 ms | 19.06 ms | 10.69 | 75 MB |
| `embedded_language` | **156,518** | **152,710** | **1.36 ms** | **3.16 ms** | 8.76 | 61 MB |

Four things worth keeping:

- **The hop costs roughly half the throughput — not 2.4%.** The cleanest isolation is the same
  server with and without a transport: `worker` / `embedded` is 0.536 at `c=192` and 0.576 at
  `c=384`. Divided by ePHPm direct instead it is 0.563 / 0.566, so "about half" holds either way.
  `embedded_language` is level with ePHPm and marginally ahead, which is the claim the docs were
  trying to support.
- **The `worker` arm is capped by its transport, not by the application.** A null entrypoint — no
  boot, no dispatch, a constant answer — reached 50,661 rps against 47,525 for the real one, so the
  application is ~6% of that arm's cost and the frame round trip is the rest.
- **An embedded NTS engine that forks does not beat a plain CLI PHP that forks.** `serve` is 40%
  *slower* than `attach` — and the engine is not the reason. With a null script `serve` reaches
  **90,140 rps**, within 2.2% of `attach`'s 93,249, so the transport is identical and the whole gap
  is the boot. `attach` boots the application in the master and then forks, so its children inherit a
  built container; `--serve` forks from a master that never ran the application script, and the embed
  SAPI gives a script no state that outlives one request — a global, a `function_exists` definition
  and a class static all reset on every request in the same child. So it pays one framework boot per
  request. **A design that forked the application state, rather than only the interpreter, would not
  have this cost — that is not the design implemented.**
- **`attach`'s memory advantage is the reason to choose it.** 8.7× less PSS than `worker`: a
  `worker` slot is a whole PHP process with its own OPcache segment (19 MB each), while an `attach`
  child is a fork of one booted heap. Against `embedded` it is 1.74× *more*, so `attach` buys
  isolation and a real SAPI for 46 MB over the in-process mode and saves 823 MB against the
  per-slot-process mode. `serve` is smallest (75 MB) because it keeps one shared engine — and pays
  for that in every other row.

`attach` and `worker` are within 6% of each other at `c=384` (93,249 against 87,913). That is not a
win for either: the two differ in boot model *and* in that an `attach` child inherits a booted engine
and an OPcache segment. **Neither closes the gap to `embedded_language`, and that gap is the
transport** — which is also why `serve` cannot close it by changing which engine does the forking.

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
