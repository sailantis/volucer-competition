# The bench VM: host, client, and what had to be installed

Two Xen guests on one physical machine. The server samples its own `/proc`, so it must run
*here*; `wrk` must not, or the client competes for the cores it is measuring.

| | |
|---|---|
| server | `competition@192.168.9.138` — 12 vCPU, 7.9 GB, Ubuntu 24.04.5 |
| client | `root@192.168.9.139` — 8 vCPU, has `wrk` |
| link | 0.2 ms RTT |

Only the `wrk` command line and its output cross the ssh connection, never the load.

## Why this host and not the laptop

The 6-core laptop throttles: under sustained all-core load it fell from 3,939 MHz to 2,940
MHz over 150 s (−25%) and took 2.5 minutes to settle, at 89 °C. A 30-minute grid then
measures a different clock in every round — which is exactly the −7% round-3 drift visible
in the committed laptop grid. This guest showed 0.0000% steal across a 90 s all-core burn.

## Co-tenancy does not interfere

Both guests share the physical box, so this was measured rather than assumed:

- fixed CPU workload on the server: 2,998 ms idle, 2,995 ms while the client pushed
  405,043 rps at it.
- client ceiling against a static probe: 309,176 rps. Fastest arm measured: 105,775.

## Pinned versions

| | |
|---|---|
| volucer | `cf800ee`, built here: `~/volucer/target/release/volucer` |
| repo | `~/volucer-competition` |
| PHP | 8.5.11, opcache present, no xdebug |
| Python | 3.12.3, venv at `~/volucer-competition/.venv` |
| Ruby | **3.3.14**, built at `~/ruby-3.3.14` (distro 3.2.3 cannot satisfy `falcon`) |
| Node | 22.24.0 (distro 18 fails `engines: >=23`) |
| ePHPm | 0.20.1 + php8.5.13, at `~/ephpm-dist/ephpm` |

`~/bench-env.sh` exports all of these plus `CLIENT_SSH`/`CLIENT_TARGET_HOST`.

## Provisioning notes, in the order they bit

1. **`composer install --no-dev` is required.** Without it `php-attach` and `php-upstream`
   die in `bootstrap.php` on a missing `vendor/autoload.php`, and the arm is skipped.
2. **Ruby 3.3 is not optional.** `apt` gives 3.2.3 and the `ruby-build` package was from
   2022 (no 3.3 definitions). Clone `rbenv/ruby-build` and `sudo ./install.sh`, then
   `ruby-build 3.3.14 ~/ruby-3.3.14`. The brightbox PPA has no Noble release.
3. **Node 22, not the distro's 18.** `benchmarks/languages/node/package.json` declares
   `engines: node >= 23`; `npm ci` warns and then `fastify` misbehaves.
4. **Re-run `scripts/sweep-origins.sh` on this host.** `results/origin-winner.env` is
   *tracked*, and the committed copy names the laptop's interpreter paths
   (`/home/christian/...`), so `run.sh` refuses to start until it is regenerated. This is
   a wart: a per-host artifact should not be committed.
5. **`run.sh` truncates `languages.tsv` in its `RUNDIR`**, and reads `origin-winner.env`
   from the same place — so a fresh `RUNDIR` silently falls back to the template default
   (gunicorn, ~24k, instead of granian, ~59k). Copy the winner env in.
6. **A stray `run.sh` corrupts a grid.** Two instances appending to one TSV produce
   duplicate `(arm,conc,round)` keys with different rates, and when they disagree about the
   running arm, an arm vanishes. `scripts/limits.sh` takes a `flock` for this reason.

## Running

```bash
source ~/bench-env.sh
cd ~/volucer-competition
bash benchmarks/languages/scripts/run.sh --smoke        # 9 arms, gate, teardown
bash /home/competition/run-limits.sh                    # WORKERS x CONC limits grid
```

The grid itself:

```bash
CONC=64,128,256,384 ROUNDS=3 DUR=10s WORKERS=32 \
  bash benchmarks/languages/scripts/run.sh
```

`WORKERS` is added to `CONC` automatically if absent, because `c = WORKERS` is the only
rung where all three concurrency models have the same number of requests in flight.
