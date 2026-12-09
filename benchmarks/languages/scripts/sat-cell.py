"""Summarise a saturation cell: one row per concurrency level, with rps, server cores, rps/core.

    python3 sat-cell.py LANGUAGES.tsv MEMORY.tsv LABEL ARM WORKERS NPROC [SERVER_CPUS]

**One row per concurrency level, never a median across them.** A saturation sweep deliberately
includes a level that is *not* saturated — that is what the ladder is for — so medians across the
ladder report a rate no configuration ever produced. An earlier version of this did exactly that
and made granian `w=8` look like 73k when its saturated cell was 96k: the `c=64` rows were being
averaged into the ceiling.

The reader wants the row whose `cpu_pct` is near 100; that row's `rps` is the ceiling for that CPU
budget and its `rps_per_core` is the efficiency figure. Everything else is the approach to it.

Kept as a file rather than an inline heredoc because the quoting inside an `sh -c` string turned
`medms('p50')` into a NameError twice. A script that has to be escaped is a script that is wrong in
a way the author cannot see.

`server_cores` is `(backend_us + frontend_us) * rps / 1e6`, i.e. the CPU the *server* spent per
second, from `/proc` deltas taken over the same interval as the wrk run. The client is excluded by
construction: it is never in the arm's process tree, and `run.sh` pins it to its own cores when
`CLIENT_CPUS` is set, so it cannot be charged to the server either.

`cpu_pct` is that figure against the cores the *server* was allowed to use, not against `nproc`.
With `SERVER_CPUS` set those differ, and comparing against `nproc` would report a saturated run as
"50%" and invite the reader to keep adding workers.
"""

import csv
import statistics as st
import sys


def parse_ms(value: str) -> float:
    """`478.00us` / `1.55ms` / `2.43s` -> milliseconds."""
    value = value.strip()
    if value.endswith("us"):
        return float(value[:-2]) / 1000.0
    if value.endswith("ms"):
        return float(value[:-2])
    if value.endswith("s"):
        return float(value[:-1]) * 1000.0
    return float(value)


def cpu_list_size(spec: str, fallback: int) -> int:
    """Size of a `taskset -c` list like `0-7` or `0,2,4-6`."""
    if not spec:
        return fallback
    n = 0
    for part in spec.split(","):
        if "-" in part:
            lo, _, hi = part.partition("-")
            n += int(hi) - int(lo) + 1
        elif part.strip():
            n += 1
    return n or fallback


def main() -> int:
    if len(sys.argv) < 7:
        print(__doc__, file=sys.stderr)
        return 2

    lpath, mpath, label, arm, workers, nproc = sys.argv[1:7]
    server_cpus = sys.argv[7] if len(sys.argv) > 7 else ""
    allowed = cpu_list_size(server_cpus, int(float(nproc)))

    rows = [
        r
        for r in csv.DictReader(open(lpath, encoding="utf-8"), delimiter="\t")
        if r["rps"] != "FAIL"
    ]
    if not rows:
        print("\t".join([label, arm, workers, "-"] + ["FAIL"] * 6))
        return 0

    # Peak *resident* cost, not boot cost: the number a host is sized from. Backend and front-end
    # are summed because both are the arm's memory, even though only the backend is the app.
    peak = 0.0
    for row in csv.DictReader(open(mpath, encoding="utf-8"), delimiter="\t"):
        if row.get("arm") != arm:
            continue
        try:
            peak = max(peak, float(row["backend_pss_mb"]) + float(row["frontend_pss_mb"]))
        except (KeyError, ValueError):
            continue

    # Grouped by concurrency, so the rounds of one level become one row and the levels stay
    # separate. `sort` on the integer, because `"128" < "64"` as strings.
    by_conc: dict[int, list] = {}
    for r in rows:
        by_conc.setdefault(int(r["conc"]), []).append(r)

    for conc in sorted(by_conc):
        group = by_conc[conc]
        rps = st.median(float(r["rps"]) for r in group)
        backend = st.median(float(r["backend_cpu_us"]) for r in group)
        frontend = st.median(float(r["frontend_cpu_us"]) for r in group)
        cores = (backend + frontend) * rps / 1e6
        per_core = rps / cores if cores > 0 else 0.0

        print(
            "\t".join(
                [
                    label,
                    arm,
                    workers,
                    str(conc),
                    f"{rps:.0f}",
                    f"{cores:.2f}",
                    f"{per_core:.0f}",
                    f"{st.median(parse_ms(r['p50']) for r in group):.2f}",
                    f"{peak:.0f}",
                    f"{cores / allowed * 100:.0f}",
                    str(allowed),
                ]
            )
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
