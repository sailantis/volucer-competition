# `embedded_prefork` reactor: what the published charts measured

The 20-arm grid that produced the prefork bars ran a binary built from `2f97ff2c`
(the inline reactor, working tree modified) while its config carried no `reactor`
key — so the inline reactor was that build's default. `2f97ff2c` was reverted in
`0acf895`, which leaves three configurations that can be measured:

| arm | binary | `reactor` key | layout per forked worker |
|---|---|---|---|
| `reverted` | `0acf895` | absent (refused as an unknown field) | HTTP runtime thread + interpreter lane |
| `rc5-inline` | `v0.10.0-rc.5` (`d0b2314`) | `reactor = "inline"` | one thread: runtime driven from `take_request` |
| `rc5-threaded` | `v0.10.0-rc.5` (`d0b2314`) | `reactor = "threaded"` | HTTP runtime thread + interpreter lane |

Measured with `scripts/ab-prefork-reactor.sh`: `/items-fast`, `processes = 10`,
`mode = "worker"`, static files off, opcache on with tracing JIT, wrk on the client
host (12 threads), 10 s per cell, 5 rounds, interleaved and rotated by round.
60 cells, 0 failures, 0 non-2xx / socket errors.

Raw rows: `ab.tsv`. Memory/threads: `memory.tsv`. Header: `meta.txt`.

## Medians of 5 rounds (rps)

| conc | reverted | rc5-threaded | rc5-inline | inline vs threaded | reverted vs threaded |
|---|---|---|---|---|---|
| 64 | 67,693 | 67,951 | 64,829 | **-4.6%** | -0.4% |
| 128 | 73,178 | 74,678 | 66,757 | **-10.6%** | -2.0% |
| 256 | 75,037 | 74,630 | 66,256 | **-11.2%** | +0.5% |
| 384 | 76,563 | 75,521 | 66,485 | **-12.0%** | +1.4% |

## Paired within-round ratios (the estimator the interleaving exists for)

| conc | inline/threaded median | min | max | rounds negative | reverted/threaded median |
|---|---|---|---|---|---|
| 64 | -3.5% | -4.9% | -0.3% | 5 of 5 | +1.3% |
| 128 | -10.0% | -10.6% | -8.5% | 5 of 5 | -1.3% |
| 256 | -10.4% | -12.7% | -10.1% | 5 of 5 | +1.6% |
| 384 | -12.5% | -14.3% | -11.5% | 5 of 5 | +0.7% |

Latency medians (p50 / p99): inline trades tail for throughput at the low end —
c=64: inline 0.89 ms / 1.89 ms vs threaded 0.83 ms / 2.28 ms; c=384: inline
5.91 ms / 9.06 ms vs threaded 4.62 ms / 10.77 ms.

## What the three arms prove

- **The inline reactor is slower on `/items-fast`, at every concurrency.** The
  paired ratio is negative in all 20 round cells and grows with load, from about
  -3.5% at c=64 to -12.5% at c=384. The published prefork bars (64.4k at c=64,
  66.5k at c=128, 65.7k at c=256, 65.3k at c=384) sit on the inline arm, not on
  the threaded one (68.0k / 74.7k / 74.6k / 75.5k).
- **The revert changed the layout and nothing else that shows here.** `reverted`
  and `rc5-threaded` are the same two-thread layout from two revisions, and their
  per-round ratio stays inside ±2% with no consistent sign — well inside the
  round-to-round spread of a single arm.
- **Threads follow the layout.** 12 processes (1 manager + 10 workers) carried
  38-41 threads for `reverted` and `rc5-threaded` but 24-28 for `rc5-inline`.
  Memory tells the same story at a smaller scale: ~61 MB PSS for the two-thread
  arms against ~56 MB for inline.

## Caveat on the number itself

`rc5-inline` and `rc5-threaded` share one binary, so that comparison is one
config key. `reverted` is a different binary (it is `v0.10.0-rc.5` with the
inline reactor undone), which is why the `reverted` vs `rc5-threaded` column is
reported: it is the control that says the two binaries are the same shape.
