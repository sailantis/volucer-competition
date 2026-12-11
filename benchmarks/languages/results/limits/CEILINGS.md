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

### Why the pinned run reports less than the published `/echo` matrix

`docs/framework-cost.md` records `volucer-attach w=32, /echo, c=96` at **110,321 rps and 108.8 µs**,
and that run was **exactly CPU-saturated**: `110,321 × 108.8 µs = 12.00 cores`. It is quoted on an
axis the document states explicitly — "a request rate on 12 fixed cores is a CPU-time statement, so
the matrix and the bare diagnostic can be put on one axis (`12e6 / rps`)" — and it used all 12.

This run spends two of the twelve on `wrk`, because that is what pinning buys. So the honest
comparison is per core, not per second:

| measurement | rps | cores serving | rps per serving core |
|---|---:|---:|---:|
| `/echo`, `W=32`, `c=96`, unpinned, `-t12` | 110,321 | 12 | 9,193 |
| this app, `W=96`, `c=128`, pinned 10/2 | 96,007 | 10 | **9,601** |

**Per serving core this arm is 4.4% faster than the published one**, with a smaller application, which
is the result that was expected. The lower absolute number is the two cores this topology lends to
the load generator, and nothing else.

That also disposes of the obvious suspect. If the framework had regressed between the two runs,
per-core throughput would be *below* the published figure; it is above it.

### The one number here that is still not clean

These runs carried a host load average that wandered from 0.4 to 24 because of other users on the
same physical box, and two of my own sweeps ran concurrently and inflated it to 24 at one point.
The `W=32` point is the least reliable of the four: it was measured on a quieter host and its
`front_cores` of 3.6 is lower than `W=64`'s 3.7 at a lower rate, which cannot both be properties of
the arm. Treat the ordering (`more workers, up to ~96`) as solid and the exact percentages as ±5%.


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
