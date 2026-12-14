# Swoole: the hop, measured on somebody else's server

`RESULTS.tsv` has been extended with three arms that are not volucer's code at all. They exist to
answer a question the six volucer-written arms can only *support*, never *test*: is the gap between
`embedded_language` and the forking arms a property of **volucer**, or a property of **sending a
request to another process**?

Raw rows in `RESULTS-swoole.tsv`, run parameters in `RESULTS-swoole-meta.txt`. Same host
(`192.168.9.138`, 12 cores, 7.9 GB), same remote client (`192.168.9.139`), same application
(`../php/`), same 59-byte body, three rotated rounds, 48 slots / 8 lanes.

## The arms

| arm | what it is | hop? |
|---|---|---|
| `swoole-base` | `SWOOLE_BASE`: every worker process `accept()`s and serves in-process | **none** |
| `swoole-process` | `SWOOLE_PROCESS`: master reactor threads `accept()` and pass the connection to a worker | one `SCM_RIGHTS` per **connection** |
| `swoole-upstream` | `SWOOLE_BASE` behind volucer, `kind = "upstream"` | one volucer hop, per request |

`PROCESS` is Swoole's default. Measuring only the default is how a vendor gets blamed for an arm
that was really measuring somebody else's transport — the same mistake `02-BACKENDS.md` had to be
corrected for. Both are here.

## c = 384 (median of 3)

| arm | rps | vs `ephpm` | cores | µs/req | p50 | p99 | PSS |
|---|---:|---:|---:|---:|---:|---:|---:|
| `embedded` | 157,271 | 1.013 | 9.09 | 57.8 | 1.58 | 3.29 | 64 MB |
| `swoole-process` | 158,932 | **1.024** | 8.04 | 50.6 | 1.19 | 2.92 | 78 MB |
| `ephpm-direct` | 155,236 | 1.000 | 10.78 | 69.4 | 1.90 | 4.81 | 169 MB |
| `swoole-base` | 151,140 | 0.974 | **4.92** | **32.6** | 1.24 | 2.82 | 78 MB |
| `swoole-upstream` | 110,001 | 0.709 | 9.27 | 84.3 | 3.23 | 7.00 | 122 MB |
| `attach` | 90,983 | 0.586 | 9.56 | 105.1 | 4.12 | 10.75 | 108 MB |
| `worker` | 87,949 | 0.567 | 10.32 | 117.3 | 4.00 | 13.33 | 1,040 MB |

`c = 192` is in the TSV and is the same ordering with the same ratios.

## What this says, including the part that contradicts what I expected

**A warm multi-process PHP server reaches `embedded_language` without being `embedded_language`.**
`SWOOLE_BASE` hits 151–158k at `c=384` from 48 ordinary forked processes with an extension installed
by `apt`. That is the same band as volucer's in-process interpreter (151–161k), so "the interpreter
must be inside the server process" was never the reason `embedded` is fast.

**`SWOOLE_PROCESS` is not a hop in the sense `worker` is, and I predicted it would be.** I expected
90–110k. It measured **142–159k**, level with `BASE`. The mechanism, established rather than assumed:
with a diagnostic twin of the entrypoint reporting `getmypid()`, **20 requests on one kept-alive
connection were answered 20 times by the *same* worker**, in both modes. The master hands over the
**file descriptor** once per connection (`SCM_RIGHTS`); it does not relay each request over a
socketpair. `worker` pays a pipe round-trip **per request**; Swoole's `PROCESS` mode pays an fd
handover **per connection**, and a benchmark with keep-alive has ~48 of those in a whole run.

That distinction — **per-request relay vs per-connection handover** — is the actual variable this
directory has been circling. It is not "multi-process vs in-process", and it is not "the hop". It is
how many times the request crosses a process boundary.

**The handover is not free; it is just not per-request.** `PROCESS` burns 7.7–8.1 cores for the same
throughput that `BASE` reaches on 4.7–5.1 — about **60% more CPU** — because the reactors plus the
handover cost real work. `BASE` at 32.6 µs/req is the cheapest arm in the entire table, cheaper per
request than `embedded` (57.8) and less than half of `ephpm-direct` (69.4). The rps of `BASE` and
`PROCESS` are within noise of each other; their CPU is not.

**Volucer's hop is more expensive than Swoole's handover, and that is the actionable finding.**
`swoole-upstream` pays volucer's per-request hop on a `BASE` origin and lands at 110k (0.709 of
`ephpm-direct`). `attach` — the *same application*, volucer's own backend — lands at 91k (0.586).
So a volucer front-end costs ~30% on an origin that would otherwise do 151k, and the backends that
avoid the front-end entirely are the ones that reach 150k+. This is the measurement that argues
`embedded_language` and `attach` are not the same decision: one is 1.7× the other.

**Memory does not follow throughput.** `swoole-base` is 78 MB, `swoole-process` 78 MB, `attach` 108 MB,
`embedded` 64 MB, `worker` 1,040 MB. Note that Swoole's workers boot **after** the fork (in
`onWorkerStart`), so they do *not* get `attach`'s copy-on-write sharing — yet they are 30 MB lighter,
because an `apt` extension carries no volucer runtime and no SDK.

## What this does not say

- **Not a candidate backend.** A Swoole server owns its listening socket, so the volucer equivalent is
  `kind = "upstream"` — the `swoole-upstream` row — and that pays the hop. `swoole-base` and
  `swoole-process` are controls, not deployments behind volucer.
- **Not a PHP-threading result.** All three Swoole arms are NTS PHP. Nothing here says anything about
  ZTS, and `embedded_language`'s 8 lanes are threads in volucer's process, not PHP threads.
- **Not apples-to-apples on concurrency model.** `enable_coroutine => false` keeps one request per
  worker at a time, matching `worker`/`attach`. With coroutines on, Swoole multiplexes and this table
  would be measuring something else.
- **One host, one Xen guest.** `--serve` was never load-tested outside it either; the absolute numbers
  move on bare metal and the ratios are what travel.

## Reproducing

```bash
# the extension, opt-in, and harmless if you skip it
sudo apt-get install -y php8.5-swoole

# a scan dir without swoole, so `attach`/`worker` baselines stay clean
mkdir -p /tmp/noswoole-conf.d
cp /etc/php/8.5/cli/conf.d/*.ini /tmp/noswoole-conf.d/ && rm -f /tmp/noswoole-conf.d/*swoole*.ini

CLIENT_SSH=root@192.168.9.139 CLIENT_TARGET_HOST=192.168.9.138 \
SWOOLE_ON=1 SWOOLE_UPSTREAM_ON=1 PHP_INI_SCAN_DIR_ARM=/tmp/noswoole-conf.d \
ROUNDS=3 CONC=192,384 DUR=10s WORKERS=48 EMBED_LANES=8 \
  bash benchmarks/languages/hop/run-hop.sh
```

`SWOOLE_ON` and `SWOOLE_UPSTREAM_ON` are separate flags on purpose: the standalone rows and the
proxied row answer different questions, and a default set containing both would invite a reader to
compare a server with no front against one with.
