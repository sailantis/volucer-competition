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
