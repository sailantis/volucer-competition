# Why this grid shows 105k where `/echo` showed 110k

You remembered `volucer-attach w=32, /echo, c=96` at **110,321 rps** from
[`docs/framework-cost.md`](../../../../docs/framework-cost.md). That number is real, and it was
measured on **this same 12-core VM**. This grid's best `php-attach` cell is **94,179**. The
difference is methodology — with one exception, and that exception is a defect in this grid.

## The two setups, side by side

| | `/echo` matrix | this grid |
|---|---|---|
| application | `apps/azera`, full framework, **119-route table** | `benchmarks/languages/php`, **one route**, same framework |
| response | `Response::text('bench')` | `Response::text(TEXT)`, 59 bytes from one file |
| volucer | 0.6.0 at `132f560` | 0.8.0 at `cf800ee` |
| `WORKERS` | 32 | 16 / 32 / 64 |
| `CONC` | 32, 64, **96** | 64 … 384 |
| `wrk` | **on this host**, `-t12` | **on a sibling guest**, `-t8` |
| cores used | **12.00 of 12** | 8.81 of 12 |
| result | **110,321 rps**, 108.8 µs/req | **94,179 rps**, 93.5 µs/req |

### The concurrency in the table you quoted

`WORKERS=16/32/64` was the **worker** axis. Every cell is at **`c=384`**, the highest rung of
phase 1 — not at 96 and not at 16. `node-upstream`'s 105,775 is `W=16, c=384`.

## Cause 1 — the remote client costs up to 22% on the fast arms

Measured by running the same arm, same `WORKERS`, same `c`, with and without `CLIENT_SSH`:

| arm | `WORKERS` | remote client | local client | penalty |
|---|---:|---:|---:|---:|
| `node-upstream` | 16 | 106,665 | **132,095** | **−19%** |
| `php-attach` | 96 | 73,451 | **94,179** | **−22%** |
| `php-attach` | 32 | 86,986 | 87,574 | −0.7% |
| `ruby-attach` | 16 | 9,575 | 9,987 | −4% |

**The penalty scales with rate.** Below ~90k the wire is not the constraint and the two agree to
within a percent; above it the server pays transmit and ACK processing on cores the loopback path
does not need at all.

The 4% on `ruby-attach` is a different mechanism — CPU contention, not bandwidth. A local `wrk` at
`-t12` competes for the `attach` children's cores even at 9.5k rps; its front-end µs/request is 88
remote against 81 local for that reason.

## Cause 2 — `php-attach` was capped by children, not cores

`attach` serves one request per child, so its rate follows `WORKERS`. With the **local** client at
`c=384`:

| `WORKERS` | rps | cores used |
|---|---:|---:|
| 32 | 86,986 | 8.5 |
| 64 | 91,037 | 8.9 |
| **96** | **94,179** | **8.8** |

Still climbing at 96 children on 12 cores, still using only 8.8. The grid's `W=16/32/64` never
reached this arm's best cell — but 96 children bought only 8% over 32, so the ceiling here is the
client, not the child count.

## Cause 3 — the app is not the reason, and it is 15 µs *cheaper*

| | µs of CPU per request |
|---|---:|
| `/echo` through 119 routes (matrix) | 108.8 |
| `/text` through one route (this grid) | **93.5** |

A route costs ~0.6–0.9 µs to register and the 119-route table also pays more router walking, so the
single-route app should be — and is — cheaper. **On equal footing this grid's app is faster per
request**, so it cannot explain the lower rate.

At 93.5 µs/request the CPU ceiling on 12 cores is `12e6 / 93.5` = **128,342 rps**. The grid measured
94,179 with 8.8 cores busy. The gap is the remote client and the 3.2 cores it leaves idle.

## What this does to the published table

| arm | grid (`c=384`) | µs/req | cores used | CPU ceiling from its own µs |
|---|---:|---:|---:|---:|
| `node-upstream` W=16 | 105,775 | 95.4 | 10.09 | 125,786 |
| `php-upstream` W=32 | 91,447 | 113.5 | 10.29 | 105,690 |
| `python-upstream` W=32 | 94,485 | 137.4 | 11.02 | 87,355 |
| `php-attach` W=16 | 59,798 | 124.4 | 7.44 | 96,455 |

Read the last two columns together. `python-upstream` at 11.02 cores is genuinely near its ceiling
and a local client would buy it little. `node-upstream` at 10.09 has headroom, and the local-client
run reached **132,095** — above that ceiling estimate, because the estimate is taken at a rate the
client was limiting.

**So `node-upstream` is the arm most wrong in this grid**, and it is the one that looks best — the
worst place for an error of this shape.

## The fix, and the genuine trade-off

`saturate.sh` already has the right topology: `SERVER_CPUS`/`CLIENT_CPUS` take `taskset` lists and
pin both sides on **one host**, which is what the `/echo` matrix did by running `wrk` locally with
`-t12`. Above ~90k that is the only way to keep the wire out of the measurement.

Both of these are true, and a report has to respect both:

- **front-end µs/request is trustworthy only with a remote client.** A local `wrk` shares the LLC
  and the memory controller, which inflated the front-end figure by up to 2.7x on the slow arms in
  earlier work in this repository.
- **peak rps above ~90k is reachable only with a local client.** The wire costs 19–22% there.

An arm at 90k+ therefore needs **both** runs: local for the ceiling, remote for the per-request CPU.
This grid published the remote half only.

## Reproducing

```bash
source ~/bench-env.sh
cd ~/volucer-competition

# local client, which is what the /echo matrix did
env -u CLIENT_SSH -u CLIENT_TARGET_HOST \
  ARMS=php-attach CONC=384 ROUNDS=3 DUR=10s THREADS=12 \
  RUNDIR=/tmp/local WORKERS=96 bash benchmarks/languages/scripts/run.sh
```

`RUNDIR` must be short: the relay is a unix socket with a 107-byte path limit, and a directory
nested under `results/limits/` trips the harness's own guard.
