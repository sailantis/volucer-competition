# `embedded_prefork` reactor across the four published routes

Does the `reactor` setting ever help? Same binary (`v0.10.0-rc.5`, `d0b2314`), one
config key apart:

| arm | `reactor` key | layout per forked worker |
|---|---|---|
| `rc5-inline` | `reactor = "inline"` | one thread: runtime driven from `take_request` while PHP waits |
| `rc5-threaded` | `reactor = "threaded"` | HTTP runtime thread + interpreter lane |

`scripts/ab-prefork-reactor.sh` with `ARMS="rc5-inline rc5-threaded"`,
`ENDPOINTS="/echo,/,/api/items-fast,/items-fast"`, `processes = 10`,
`mode = "worker"`, static files off, opcache on with tracing JIT, wrk on the
client host (12 threads), `CONC=64,128,256,384`, 10 s per cell, 5 rounds,
interleaved and rotated by round. 160 cells, 0 failures, 0 non-2xx / socket
errors.

Raw rows: `ab.tsv`. Memory/threads: `memory.tsv`. Header: `meta.txt`.

## Throughput, median of 5 rounds (rps) and paired within-round ratio

A positive ratio means inline is faster; a negative one means threaded is.

| route | conc | inline | threaded | inline vs threaded (paired median) | sign, 5 rounds |
|---|---|---|---|---|---|
| `/echo` | 64 | 168,679 | 151,111 | **+12.1%** | + + + + + |
| `/echo` | 128 | 208,879 | 206,859 | 0.0% | mixed |
| `/echo` | 256 | 214,579 | 249,527 | **-13.1%** | - - - - - |
| `/echo` | 384 | 214,291 | 257,306 | **-18.3%** | - - - - - |
| `/` | 64 | 134,901 | 122,202 | **+10.4%** | + + + + + |
| `/` | 128 | 162,009 | 158,209 | +2.4% | + + + + + |
| `/` | 256 | 165,135 | 186,768 | **-11.2%** | - - - - - |
| `/` | 384 | 164,988 | 191,340 | **-15.3%** | - - - - - |
| `/api/items-fast` | 64 | 99,315 | 96,475 | +2.5% | mostly + |
| `/api/items-fast` | 128 | 101,758 | 113,446 | **-9.4%** | - - - - - |
| `/api/items-fast` | 256 | 101,303 | 118,574 | **-14.3%** | - - - - - |
| `/api/items-fast` | 384 | 102,254 | 121,718 | **-16.0%** | - - - - - |
| `/items-fast` | 64 | 65,217 | 67,390 | **-2.3%** | - - - - - |
| `/items-fast` | 128 | 66,664 | 73,309 | **-8.2%** | - - - - - |
| `/items-fast` | 256 | 66,129 | 73,525 | **-9.8%** | - - - - - |
| `/items-fast` | 384 | 66,079 | 73,239 | **-9.8%** | - - - - - |

## What the routes say

- **Inline is useful only at low concurrency on the light routes.** On `/echo` and
  `/` at c=64 it wins 10-12% in every round, and on `/` still slightly at c=128
  (+2.4%). That is the per-request thread handoff the threaded layout pays and
  inline removes.
- **It stops being useful around c=128 and loses clearly at c=256/384.** On `/echo`
  -13% and -18%; on `/` -11% and -15%; on `/api/items-fast` -14% and -16%. Inline
  cannot overlap HTTP parsing and response draining with PHP execution, and once
  workers are saturated that overlap is worth more than the handoff.
- **On `/items-fast` — the heaviest template route — threaded wins at every
  concurrency**, including c=64 (-2.3%, negative in all 5 rounds). This is the
  route the previous run measured; its numbers reproduce here within ~1%
  (inline 65.2k / 66.7k / 66.1k / 66.1k against 64.8k / 66.8k / 66.3k / 66.5k).
- **Latency:** inline's tail is tighter at high load (p99 c=384: `/echo` 3.33 ms vs
  4.40 ms; `/items-fast` 8.24 ms vs 10.96 ms) while its p50 is higher where
  threaded wins throughput, because threaded's queueing sits in front of a faster
  server.
- **Threads confirm the layout:** 12 processes carried ~20 threads for `rc5-inline`
  (1 manager + 10 workers, one runtime thread each) against ~30 for `rc5-threaded`.
  PSS was the same within noise (~52 MB both).

## Net

Neither reactor is unconditionally better. Inline is the better default for
idle/low-concurrency deployments on routing/rendering-light pages; threaded is
the better default for throughput under load, and on the heavier routes it wins
everywhere. The previous full grid measured inline, so its `embedded_prefork`
bars are the inline shape — on `/items-fast` the threaded shape is roughly 8-10%
higher, `/api/items-fast` 9-16%, `/` 11-15% at c>=256, `/echo` 13-18% at c>=256.
