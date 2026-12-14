# What the hop costs, five ways

One application, one page, one host (`192.168.9.138`, 12 cores, 7.9 GB), one client VM
(`192.168.9.139`, remote `wrk`), three rotated rounds, 48 slots / 8 lanes, `c=192` and `c=384`.

`ephpm-direct` is the denominator. `worker` and `attach` are the two ways volucer can put a request
outside its own process; `embedded` is the way it does not. **`serve`** is `attach` with the master
replaced by the embedded engine — the arm that tests whether an embedded NTS PHP that forks beats a
plain CLI PHP that forks.

Two columns need a note:

- **PSS** is summed *proportional* set size over the whole process tree, not RSS. `attach` and
  `serve` fork their children from one heap, so summing RSS would count the interpreter and the
  OPcache segment once per child — making the two arms whose reason for existing is shared memory
  look like the most expensive ones in the table.
- **CPU** is read from a cgroup v2 `cpu.stat`, not differenced from `/proc`. A `/proc` delta over
  "the tree as it is now" cannot measure `serve`: it forks a child per accepted connection and
  reaps it, so pids leave the tree mid-cell and the second sum can be smaller than the first. That
  method printed `2.19 cores` next to `54,399 rps` — a number that, divided, makes the slowest arm
  look the most efficient. `cpu.stat` is a group counter, so a reaped child still counts. The
  `front` / `interp` split is still `/proc`-derived and is therefore approximate; the total is not.

## c = 192

| arm | rps | vs direct | p50 | p99 | front | interp | total cores | PSS |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| ePHPm direct (no front, no hop) | 149,085 | 1.000 | 1.05 | 2.99 | 0.00 | 10.42 | 10.42 | 153 MB |
| volucer `worker`, pipe (the hop) | 83,888 | 0.563 | 2.10 | 6.91 | 5.46 | 4.89 | 10.23 | 919 MB |
| volucer `attach` — fork from CLI PHP (the hop) | 94,525 | 0.634 | 1.92 | 4.74 | 5.25 | 4.22 | 9.51 | 97 MB |
| volucer `attach` + `--serve` — fork from embedded NTS (the hop) | 55,709 | 0.374 | 3.30 | 8.23 | 3.00 | 6.59 | 10.65 | 64 MB |
| volucer `embedded_language` (no hop) | 156,518 | 1.050 | 0.94 | 1.80 | 8.99 | 0.00 | 8.99 | 52 MB |

## c = 384

| arm | rps | vs direct | p50 | p99 | front | interp | total cores | PSS |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| ePHPm direct (no front, no hop) | 155,278 | 1.000 | 1.90 | 4.88 | 0.00 | 10.72 | 10.72 | 169 MB |
| volucer `worker`, pipe (the hop) | 87,913 | 0.566 | 3.94 | 13.10 | 5.64 | 4.72 | 10.24 | 930 MB |
| volucer `attach` — fork from CLI PHP (the hop) | 93,249 | 0.601 | 4.02 | 10.61 | 5.30 | 4.11 | 9.60 | 107 MB |
| volucer `attach` + `--serve` — fork from embedded NTS (the hop) | 55,105 | 0.355 | 6.85 | 19.06 | 3.05 | 2.70 | 10.69 | 75 MB |
| volucer `embedded_language` (no hop) | 152,710 | 0.983 | 1.36 | 3.16 | 8.76 | 0.00 | 8.76 | 61 MB |

## What the numbers say

1. **The hop costs about 40–45% of direct, and it is a fixed per-request cost.** `worker` reaches
   0.563 of ePHPm at c=192 and 0.566 at c=384; `attach` 0.634 and 0.601.
   Near-flat across a doubling of concurrency is the signature of a per-request toll, not a
   capacity limit. `embedded` is *level with ePHPm* (1.050 / 0.983), which is the
   claim the docs were trying to make from two numbers that had no transport in them.

2. **An embedded NTS engine that forks does not beat plain CLI PHP that forks — it loses by 40%.**
   `serve` answers 55,105 rps against `attach`'s 93,249. **The engine is not the cause:**
   with a null script (no PHP boot, no dispatch, a constant 59 bytes) `serve` reaches **90,140 rps**,
   within 2.2% of `attach`'s 93,249. The transport is the same on both sides, as it should be —
   they speak the same worker protocol to the same front end.

   What differs is the boot. `attach` boots the application in the master, *then* forks, so its
   children inherit a built container and a warm OPcache. `--serve` forks from a master that never
   ran the application script, and the embed SAPI gives a script **no state that outlives one
   request** — probed directly, a global, a `function_exists` definition and a class static all
   reset on every request in the same child. So `serve` pays one framework boot *per request*:
   55,105 against the 90,140 ceiling is almost exactly that boot.

   This is a property of the mode, not of the engine, and a script cannot work around it. An NTS
   embed engine that **forked its application state** — the thing `--serve` does not do — would not
   have this cost. That is a different design from the one implemented.

3. **`attach`'s memory advantage is real, large, and the reason to choose it.** Against `worker`:
   8.7× less PSS. A `worker` slot is a whole PHP process with its own OPcache
   segment (19 MB each); an `attach` child is a fork of one booted heap.
   Against `embedded` it is 1.74× more — so `attach` buys isolation and a real SAPI for
   46 MB more than the in-process mode, and saves
   823 MB against the per-slot-process mode. `serve` is smallest
   (75 MB) because it keeps one shared engine, and pays for it in every other row.

