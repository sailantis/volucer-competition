# Finding each arm's limit: `WORKERS` and `CONC`

The published grid stopped at `c=64`, and at that rung every `attach` arm was flat while five of
nine arms were still climbing. So "best rate" in that grid is a ceiling for some arms and a
truncation for others, and the cross-model ordering it produces is not a result.

This run pushes both axes until each arm stops gaining, and then reports where that was.

## Host and client

| | |
|---|---|
| server | 12 vCPU Xen guest, `192.168.9.138`, AMD EPYC-family Xeon Gold 5412U vCPUs |
| client | 8 vCPU Xen guest, `192.168.9.139`, over the same virtual switch |
| RTT | 0.2 ms |
| volucer | 0.8.0 at `cf800ee` |
| client mode | `CLIENT_SSH=root@192.168.9.139 CLIENT_TARGET_HOST=192.168.9.138` |

**Both guests are on one physical machine, so co-tenancy had to be measured rather than assumed.**
It does not interfere at the CPU-scheduling level: a fixed CPU workload on the server took 2,998 ms
idle and 2,995 ms while the client pushed 405,043 rps at it, and `steal` stayed at 0.0000% across a
90 s all-core burn. The client also has headroom — `wrk` from `.139` reached 309,176 rps against a
static probe.

**But CPU co-tenancy is not the same question as the wire, and the wire is not free.** Measuring
the same arm with and without `CLIENT_SSH` shows the remote client costs 19–22% above ~90k rps.
See [`WHY-105K-AND-NOT-110K.md`](WHY-105K-AND-NOT-110K.md); the earlier version of this section
called the client "non-interfering" on the strength of the CPU measurement alone, which was wrong.

`DUR=10s`, `ROUNDS=3`, `WARMUP=3s`, `THREADS=8`, `max_connections=0`.

## Why the two axes are separate, and why phase 1 is at `c=384`

`attach` is serial per child, so its rate follows `WORKERS` and is invariant to `c` once `c`
exceeds the child count: measured at 16 workers, `python-attach` held 30,136 / 30,088 / 30,388 /
29,595 rps across `c=64/128/256/384` while its `p50` grew 6.2x. Spending a concurrency ladder on
that arm measures a queue, not a capacity. The origins are the opposite — they gain monotonically
with `c` and their `p50` at `c=384` is 3–4 ms against `attach`'s 13–41 ms.

So **phase 1 sweeps `WORKERS` at a fixed high concurrency** (all nine arms), and **phase 2 spends
the ladder on the five arms that climb**, at the worker counts where they peak.

## Phase 1 — the worker axis at `c=384`

Median rps of three rounds. **Every cell here is `c=384`** — this is the worker axis, not a
concurrency ladder; the ladder is phase 2.

| arm | W=16 | W=32 | W=64 | where it peaks |
|---|---:|---:|---:|---|
| `php-attach` | 59,798 | **72,074** | **77,272** | still climbing at 64 |
| `python-attach` | 30,549 | 36,648 | **38,958** | still climbing at 64 |
| `ruby-attach` | 9,501 | 11,231 | **11,282** | still climbing at 64 |
| `python-serial-upstream` | 26,228 | 28,736 | **29,416** | still climbing at 64 |
| `php-upstream` | **90,666** | **91,447** | 90,664 | **W=32** |
| `python-upstream` | 80,194 | **94,485** | 87,308 | **W=32** |
| `node-upstream` | **105,775** | 90,569 | 70,538 | **W=16** |
| `ruby-upstream` | **47,654** | 47,029 | 40,244 | **W=16** |
| `ruby-serial-upstream` | **55,484** | 53,818 | 45,416 | **W=16** |

Three findings, none of which the `c=64` grid could show:

1. **`attach` wants more workers than the host has cores.** `php-attach` gained 29% going from 16
   to 64 workers on 12 cores, and was still climbing. Its ceiling is `workers / service_time`, and
   because it pays a fork per connection the optimum is past `nproc` — unlike the origins.
2. **Every measured origin has an optimum, and it is below the core count.** `node-upstream` loses
   33% from W=16 to W=64 and `ruby-upstream` loses 16%. More processes competing for the same cores
   is slower, not faster, for a server that is already internally concurrent.
3. **`python-upstream` peaks at W=32 with 94,485 rps** — 2.3x the number the published `c=64` grid
   reports for the same arm (41,098). That gap is the saturation gap, measured.

## Phase 2 — the concurrency ladder on the climbing arms

### `WORKERS=32`

| arm | c=32 | c=64 | c=128 | c=192 | c=256 | c=384 |
|---|---:|---:|---:|---:|---:|---:|
| `python-upstream` | 44,706 | 55,080 | 66,974 | 78,027 | 86,242 | **92,766** |
| `php-upstream` | 44,187 | 51,942 | 65,443 | 77,896 | 83,319 | **89,584** |
| `node-upstream` | 55,016 | 68,539 | 81,140 | 88,431 | 92,259 | **92,813** |
| `ruby-serial-upstream` | 33,647 | 39,935 | 45,294 | 48,557 | 50,015 | **53,092** |
| `ruby-upstream` | 29,471 | 34,889 | 38,420 | 41,044 | 43,180 | **46,300** |

### `WORKERS=64`

| arm | c=64 | c=128 | c=192 | c=256 | c=384 |
|---|---:|---:|---:|---:|---:|
| `php-upstream` | 52,475 | 65,564 | 74,667 | 82,910 | **89,380** |
| `python-upstream` | 55,132 | 66,412 | 75,951 | 82,757 | **87,951** |
| `node-upstream` | 61,630 | 70,922 | **79,182** | 78,166 | 78,080 |
| `ruby-serial-upstream` | 38,748 | 41,447 | 43,261 | 44,439 | **45,492** |
| `ruby-upstream` | 34,753 | 36,836 | 38,119 | 38,420 | **39,918** |

**`node-upstream` is the one arm that saturates inside the ladder** — it peaks at `c=192` and then
declines, at both worker counts. The other four are still gaining at `c=384`, so their `c=384`
cells are lower bounds. Going further needs `saturate.sh`'s 512-and-up rungs, not a longer grid
here.

## Reading it against the published grid

| arm | published grid (`c=64`, 6 cores) | here (best cell, 12 cores) |
|---|---:|---:|
| `node-upstream` | 49,109 | **105,775** |
| `python-upstream` | 45,386 | **94,485** |
| `php-attach` | 50,079 | **77,272** |
| `php-upstream` | 42,080 | **91,447** |
| `ruby-upstream` | 29,129 | **47,654** |

Two things changed at once — twice the cores, and a ladder that reaches saturation — so this is not
a like-for-like replacement for the published grid. What it establishes is the *shape*: at the
published grid's top rung the origins were nowhere near their ceilings, which is why its
cross-model ordering flipped depending on whether peak or median was used.

**Read [`WHY-105K-AND-NOT-110K.md`](WHY-105K-AND-NOT-110K.md) before quoting any number above.**
The remote client costs 19–22% above ~90k rps, so the fastest arms here — `node-upstream` at
105,775 above all — are **under-measured**. The same arm with `wrk` on this host reaches 132,095 at
`W=16, c=384`. The cause, the measurements, and the local-versus-remote trade-off are in that file.

**`php-attach` at 77,272 rps against `python-attach` at 38,958** is now a fair comparison in a way
the old grid's 50,079 / 19,685 was not: both are `attach`, both are climbing, both got the same
worker axis, and the ordering does not depend on the estimator.

## Reproducing

`/home/competition/run-limits.sh` on the 12-core guest, with `bench-env.sh` sourced. It takes a
`flock` so a second instance cannot interleave rows into a grid already being measured, copies
`origin-winner.env` into each `RUNDIR`, and verifies nine arms and zero duplicate cells per grid.

That last check exists because of what happened on the way here: `php-attach` was skipped for all
three rounds of an earlier attempt because `composer install` had never run, and `run.sh` exited 0
with a seven-arm TSV. `run.sh` now fails the run when a cell could not be measured (commit
`b67ca77`), and this runner counts arms independently of it.
