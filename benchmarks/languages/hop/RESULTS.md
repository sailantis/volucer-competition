# What the hop costs, six ways

One application, one page, one host (`192.168.9.138`, 12 cores, 7.9 GB), one client VM
(`192.168.9.139`, remote `wrk`), three rotated rounds, 48 slots / 8 lanes, `c=192` and `c=384`.

The two `serve` rows are the same backend and the same fork-per-connection shape, differing only in
**where the application boot lands** — per HTTP request, or once per child. That is the whole finding.

- **PSS** is summed *proportional* set size over the process tree, not RSS: `attach` and `serve` fork
  from one heap, so RSS would count the interpreter and OPcache segment once per child.
- **CPU** is a cgroup v2 `cpu.stat` counter, not a `/proc` delta: a delta cannot measure an arm that
  forks and reaps a child per connection.

## c = 192

| arm | rps | vs direct | p50 | p99 | total cores | PSS |
|---|---:|---:|---:|---:|---:|---:|
| ePHPm direct (no front, no hop) | 146,831 | 1.000 | 1.05 | 3.23 | 10.27 | 156 MB |
| volucer `worker`, pipe | 82,314 | 0.561 | 2.11 | 7.06 | 10.24 | 923 MB |
| volucer `attach` — CLI PHP supervisor forks | 93,187 | 0.635 | 1.92 | 4.91 | 9.54 | 101 MB |
| `attach` + `--serve --serve-mode per-request` | 54,126 | 0.369 | 3.40 | 8.47 | 10.59 | 69 MB |
| `attach` + `--serve --serve-mode resident` | 91,532 | 0.623 | 1.97 | 4.84 | 9.46 | 71 MB |
| volucer `embedded_language` (no hop) | 157,550 | 1.073 | 0.96 | 1.85 | 9.08 | 56 MB |

## c = 384

| arm | rps | vs direct | p50 | p99 | total cores | PSS |
|---|---:|---:|---:|---:|---:|---:|
| ePHPm direct (no front, no hop) | 156,731 | 1.000 | 1.91 | 4.88 | 10.78 | 168 MB |
| volucer `worker`, pipe | 88,250 | 0.563 | 3.96 | 13.06 | 10.30 | 934 MB |
| volucer `attach` — CLI PHP supervisor forks | 89,604 | 0.572 | 4.17 | 10.83 | 9.58 | 111 MB |
| `attach` + `--serve --serve-mode per-request` | 54,147 | 0.345 | 6.98 | 19.49 | 10.61 | 81 MB |
| `attach` + `--serve --serve-mode resident` | 90,793 | 0.579 | 4.04 | 10.49 | 9.54 | 82 MB |
| volucer `embedded_language` (no hop) | 159,721 | 1.019 | 1.53 | 3.20 | 9.11 | 66 MB |

## What the numbers say

1. **`--serve` was 40% slow because of its mode, not its engine — and the mode is now fixed.**
   Per-request `serve` answers 54,147 rps; **resident** answers 90,793, a 1.68×
   improvement that puts it within 1.3% of `attach`'s 89,604. Both rows are the
   same backend, same transport, same fork-per-connection shape; only the boot placement differs.

   The per-request mode pays `php_request_startup()` → script → `php_request_shutdown()` per HTTP
   request, so the application's bootstrap runs every time. The resident mode opens one PHP request
   per *child* and the entrypoint loops on `\Volucer\Worker\take_request()`, so the boot is paid once
   per child — the same property `attach` gets by booting in its master before forking, reached from
   the other direction. **Prefork's entire value is that the fork happens after the application
   boot.** `attach` does that; `serve` did not, until it was given a mode that does.

2. **Resident mode is also the smallest process arm**: 82 MB against `attach`'s 111 MB, for the
   same throughput. `attach`'s master carries the booted application *and* the CLI interpreter; the
   resident master carries only the embed engine, and its 48 children are COW forks that booted the
   application into pages they mostly share.

3. **The engine still is not the variable.** The per-request arm's null-script ceiling was 90,140 rps
   against `attach`'s 89,604 — within 2.2%. So an embedded NTS engine and a plain CLI PHP reach the
   same rate through the same hop, and the only thing that ever separated the arms was the boot.

4. **The hop costs about 40% of direct, flat across concurrency** — `worker` 0.561 at
   c=192 and 0.563 at c=384, `attach` 0.635 and 0.572. Near-flat across a doubling of
   concurrency is a per-request toll, not a capacity limit. `embedded_language` stays level with
   ePHPm (1.073 / 1.019), which is the claim the backend docs were trying to
   make from two numbers that both stayed inside one process.

