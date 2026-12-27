#!/usr/bin/env python3
"""Turn matrix.tsv + memory.tsv into the tables the matrix exists to produce.

The raw rows are one per (arm, workers, opcache, conc, round) and one per
(arm, workers, opcache, phase, conc). Nothing here re-measures or smooths:
each cell is the MEDIAN over rounds, and the spread across rounds is printed
beside it, because a median with no error bar cannot distinguish a 3% effect
from a host that drifted while the arms ran.

Three tables are the point of the run:

  throughput   one table per concurrency: rows are (arm, opcache), columns are
               the worker counts. This is the answer to "how many workers".
  memory       PSS and RSS of the whole process tree, boot and after load.
               Both, because RSS charges a shared page once per process and so
               penalises 24 spawned PHP processes against an embedded runtime;
               PSS is the honest cross-model figure and the difference between
               the two is itself a finding about the process model.
  opcache      the ON/OFF ratio at each configuration, which is the other axis:
               what compiled-script reuse is worth when the framework boots per
               request (cold arms) versus once (warm arms).

Usage:
  python3 scripts/matrix-report.py [matrix.tsv] [memory.tsv] [--out report.md]
"""

import argparse
import os
import statistics
import sys
from collections import defaultdict


def read_tsv(path):
    rows = []
    with open(path, encoding="utf-8") as fh:
        header = None
        for line in fh:
            line = line.rstrip("\n")
            if not line:
                continue
            cells = line.split("\t")
            if header is None:
                header = cells
                continue
            rows.append(dict(zip(header, cells)))
    return rows


def num(value):
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


def ms(value):
    """wrk writes latencies with a unit suffix (`689.00us`, `1.40ms`, `1.10s`).

    They are compared across arms, so everything is normalised to milliseconds;
    a raw float would make `1.40ms` and `689us` look like 1.4 and 689 of the same
    thing, which is a 1000x error in the direction of whichever arm happened to
    land either side of the unit boundary.
    """
    if value is None:
        return None
    text = str(value).strip()
    if not text or text == "?":
        return None
    for suffix, scale in (("us", 0.001), ("ms", 1.0), ("s", 1000.0)):
        if text.endswith(suffix):
            try:
                return float(text[: -len(suffix)]) * scale
            except ValueError:
                return None
    return num(text)


def med(values):
    vals = [v for v in values if v is not None]
    return statistics.median(vals) if vals else None


def spread(values):
    vals = [v for v in values if v is not None]
    if len(vals) < 2:
        return None
    return min(vals), max(vals)


def fmt(value, digits=0):
    if value is None:
        return "—"
    if digits == 0:
        return f"{value:,.0f}"
    return f"{value:,.{digits}f}"


def path_of(row):
    """The page a row measured.

    Absent from a single-endpoint run written before the column existed, and
    absent is not the same as empty: an older `matrix.tsv` has one path, so its
    rows belong to whichever endpoint the run used and grouping by them must
    yield one group rather than several blanks.
    """
    return str(row.get("path", "") or "").strip() or "<unrecorded>"


PATH_ORDER = ["/echo", "/", "/api/items", "/api/items-fast", "/items", "/items-fast"]


def path_sort(paths):
    """Measured paths in a stable order: the framework floor first, then pages.

    A path nobody listed sorts last, so an endpoint added to the harness and not
    here still appears in the report instead of being silently dropped.
    """
    def key(p):
        return (PATH_ORDER.index(p) if p in PATH_ORDER else len(PATH_ORDER), p)
    return sorted(paths, key=key)


# The competition each route answers, as `results/competitions.tsv` declares it.
#
# Read rather than restated here, because the same registry feeds the landing page
# and the published report: a route named `C4 — HTML Items` on one page and
# "the ORM page" on another is how a reader concludes the two are different
# measurements. The keys are routes; the values are that route's row.
COMPETITIONS = {}


def load_competitions(path=None):
    """Read the registry of competitions each route answers.

    Missing is not fatal: the callers fall back to the route path, which is what
    this report printed before the registry existed. An optional input should
    degrade to the previous behaviour rather than refuse to run.
    """
    global COMPETITIONS
    if path is None:
        here = os.path.dirname(os.path.abspath(__file__))
        path = os.path.join(here, "..", "results", "competitions.tsv")
    rows = {}
    try:
        with open(path, encoding="utf-8") as fh:
            header = None
            for line in fh:
                line = line.strip()
                if not line or line.startswith("#"):
                    continue
                cells = [c.strip() for c in line.split("\t")]
                if header is None:
                    header = cells
                    continue
                if len(cells) < 4:
                    continue
                rows[cells[0]] = {"slug": cells[1], "label": cells[2], "note": cells[3]}
    except OSError:
        return COMPETITIONS
    COMPETITIONS = rows
    return rows


def competition_of(path):
    """A route's competition entry, or an empty one when nothing names it."""
    return COMPETITIONS.get(path, {})


def competition_name(path):
    """How a report should name one route: `C4 — HTML Items`, or the path itself."""
    entry = competition_of(path)
    slug, label = entry.get("slug", ""), entry.get("label", "")
    if slug and label:
        return f"{slug} — {label}"
    return label or path


def path_note(path):
    """What the request makes the server do: the registry's note, else the old prose."""
    return competition_of(path).get("note", "") or PATH_NOTE.get(path, "measured endpoint")


PATH_NOTE = {
    "/echo": "a routed 5-byte reply: router, dispatcher, both middlewares, then nothing. "
             "The framework's floor, and the closest this application gets to no work.",
    "/": "the landing page, rendered through a template.",
    "/api/items": "a JSON list from SQLite through the query builder.",
    "/items": "the same list rendered as a template.",
    "/items-fast": "the same page as `/items` with the identity map removed: `->objects()` "
                   "instead of `->entities()`, so the only difference between the two rows is "
                   "hydration. Byte-identical output, verified.",
}


def ordered(values):
    """Worker counts / concurrencies in numeric order, regardless of input order."""
    seen = []
    for v in values:
        if v not in seen:
            seen.append(v)
    return sorted(seen, key=lambda x: int(x))


ARM_ORDER = [
    "volucer-worker",
    "volucer-unix",
    "volucer-tcp",
    "volucer-attach",
    "volucer-attach-cache",
    "volucer-attach-cache-memory",
    "volucer-fastcgi",
    "volucer-prefork",
    "volucer-prefork-cache",
    "volucer-prefork-cache-memory",
    "swoole-upstream",
    "swoole-upstream-cache",
    "swoole-upstream-cache-memory",
    "rr",
    "frankenphp",
    "fpm",
    "fpm-cache",
    "nginx-swoole",
    "nginx-swoole-cache",
    "volucer-embedded",
    "volucer-embedded-cache",
    "volucer-embedded-prefork",
    "volucer-embedded-prefork-cache",
    "volucer-embedded-per-request",
    "volucer-embedded-per-request-cache",
    "volucer-embedded-prefork-per-request",
    "volucer-embedded-prefork-per-request-cache",
    "ephpm-per-request",
    "ephpm-worker",
]
ARM_NAME = {
    "volucer-worker": "volucer worker (warm, pipe)",
    "volucer-unix": "volucer worker (warm, unix socket)",
    "volucer-tcp": "volucer worker (warm, loopback TCP port)",
    "volucer-attach": "volucer attach (warm, unix relay)",
    "volucer-attach-cache": "volucer attach + HTTP cache (disk, hit/origin mix)",
    "volucer-attach-cache-memory": "volucer attach + HTTP cache (memory, hit/origin mix)",
    "volucer-fastcgi": "volucer spawn_cgi (cold, unix, 1/slot)",
    "volucer-prefork": "volucer spawn_cgi children (cold, unix)",
    "volucer-prefork-cache": "volucer spawn_cgi children + HTTP cache (disk, hit/origin mix)",
    "volucer-prefork-cache-memory": "volucer spawn_cgi children + HTTP cache (memory, hit/origin mix)",
    "swoole-upstream": "volucer upstream -> Swoole BASE (warm origin)",
    "swoole-upstream-cache": "volucer upstream -> Swoole BASE + HTTP cache (disk, hit/origin mix)",
    "swoole-upstream-cache-memory": "volucer upstream -> Swoole BASE + HTTP cache (memory, hit/origin mix)",
    "rr": "RoadRunner worker (warm, pipe)",
    "frankenphp": "FrankenPHP worker (warm, embedded)",
    "fpm": "nginx + php-fpm (cold, unix)",
    "fpm-cache": "nginx fastcgi_cache + php-fpm (hit/origin mix)",
    "nginx-swoole": "nginx -> Swoole BASE (warm origin, HTTP proxy)",
    "nginx-swoole-cache": "nginx proxy_cache -> Swoole BASE (hit/origin mix)",
    "volucer-embedded": "volucer embedded PHP (no hop, lanes)",
    "volucer-embedded-cache": "volucer embedded PHP + HTTP cache (disk, hit/origin mix)",
    "volucer-embedded-prefork": "volucer embedded NTS prefork (no hop, forked workers)",
    "volucer-embedded-prefork-cache": "volucer embedded NTS prefork + HTTP cache (memory per worker, hit/origin mix)",
    "volucer-embedded-per-request": "volucer embedded PHP, per_request mode (full lifecycle per request)",
    "volucer-embedded-per-request-cache": "volucer embedded PHP, per_request + HTTP cache (disk, hit/origin mix)",
    "volucer-embedded-prefork-per-request": "volucer embedded NTS prefork, per_request mode",
    "volucer-embedded-prefork-per-request-cache": "volucer embedded NTS prefork, per_request + HTTP cache (memory per worker, hit/origin mix)",
    "ephpm-per-request": "ePHPm per_request (one PHP thread per request)",
    "ephpm-worker": "ePHPm worker (warm, one boot per worker)",
}


def arm_sort(arms):
    return sorted(arms, key=lambda a: (ARM_ORDER.index(a) if a in ARM_ORDER else 99, a))


# The five volucer shapes the modes run measures. A run whose arms are a subset of
# this set is comparing *shapes of one server*, which is a different document from a
# run that puts several servers side by side.
MODES_ARMS = {
    "volucer-worker",
    "volucer-unix",
    "volucer-attach",
    "volucer-fastcgi",
    "volucer-prefork",
}


def child_of(row):
    """The `children` a row was measured at, as a string, or "".

    Only `volucer-prefork` has the axis. Older runs have no column at all, and the
    other arms genuinely have no setting, so "" is the truthful value rather than a
    default that would imply they were configured at one child.
    """
    return str(row.get("children", "") or "").strip()


def arm_label(arm, children):
    """The row label, with the second axis only where it exists.

    A `volucer-prefork` run at `workers = 16` is a different cell depending on
    whether four processes sit behind each listening socket or one, so the number
    belongs in the label rather than in a column that would be empty for seven of
    the eight arms.
    """
    name = ARM_NAME.get(arm, arm)
    return f"{name}, ch={children}" if children else name


def child_groups(rows):
    """`children` values per arm, in numeric order, as strings."""
    out = defaultdict(set)
    for r in rows:
        out[r["arm"]].add(child_of(r))
    return {arm: sorted(vals, key=lambda x: int(x) if x.isdigit() else -1)
            for arm, vals in out.items()}


def table_throughput(rows, metric, digits, concurrency, transform=None):
    transform = transform or num
    cells = defaultdict(list)
    arms, workers, modes = set(), set(), set()
    for r in rows:
        if r["conc"] != concurrency or r["rps"] == "FAIL":
            continue
        key = (r["arm"], child_of(r), r["opcache"], r["workers"])
        cells[key].append(transform(r[metric]))
        arms.add(r["arm"])
        workers.add(r["workers"])
        modes.add(r["opcache"])

    groups = child_groups(rows)
    out = []
    out.append(f"### {metric} at concurrency {concurrency}")
    out.append("")
    head = "| arm | opcache | " + " | ".join(f"w={w}" for w in ordered(workers)) + " |"
    out.append(head)
    out.append("|" + "---|" * (2 + len(workers)))
    for arm in arm_sort(arms):
        for children in groups.get(arm, [""]):
            for mode in sorted(modes):
                line = [arm_label(arm, children), mode]
                for w in ordered(workers):
                    vals = cells.get((arm, children, mode, w))
                    if not vals:
                        line.append("—")
                        continue
                    value = med(vals)
                    sp = spread(vals)
                    if sp and len(vals) > 1:
                        line.append(f"{fmt(value, digits)} ({fmt(sp[0], digits)}–{fmt(sp[1], digits)})")
                    else:
                        line.append(fmt(value, digits))
                out.append("| " + " | ".join(line) + " |")
    out.append("")
    return out


def table_memory(mem_rows, phase):
    cells = {}
    arms, workers, modes = set(), set(), set()
    for r in mem_rows:
        if r["phase"] != phase:
            continue
        key = (r["arm"], child_of(r), r["opcache"], r["workers"])
        # Several post-load samples per configuration (one per round); the median
        # describes the steady state rather than whichever round was busiest.
        cells.setdefault(key, {"pss": [], "rss": [], "pids": []})
        cells[key]["pss"].append(num(r["pss_mb"]))
        cells[key]["rss"].append(num(r["rss_mb"]))
        cells[key]["pids"].append(num(r["pids"]))
        arms.add(r["arm"])
        workers.add(r["workers"])
        modes.add(r["opcache"])

    groups = child_groups(mem_rows)
    label = "boot (before any request)" if phase == "boot" else "after load (peak concurrency)"
    out = [f"### Memory, {label}", ""]
    out.append("| arm | opcache | workers | processes | PSS MB | RSS MB | PSS/process |")
    out.append("|---|---|---|---|---|---|---|")
    for arm in arm_sort(arms):
        for children in groups.get(arm, [""]):
            for mode in sorted(modes):
                for w in ordered(workers):
                    c = cells.get((arm, children, mode, w))
                    if not c:
                        continue
                    pss = med(c["pss"])
                    rss = med(c["rss"])
                    pids = med(c["pids"])
                    per = (pss / pids) if (pss and pids) else None
                    out.append(
                        "| " + " | ".join(
                            [
                                arm_label(arm, children),
                                mode,
                                str(w),
                                fmt(pids),
                                fmt(pss, 1),
                                fmt(rss, 1),
                                fmt(per, 1),
                            ]
                        ) + " |"
                    )
    out.append("")

    # The marginal cost of one more worker is the number that generalises: the
    # totals carry a fixed base (the server binary, the master process), which a
    # deployment at a different worker count does not pay again.
    out.append("### Marginal PSS per worker")
    out.append("")
    out.append("| arm | opcache | PSS at min workers | PSS at max workers | Δ PSS MB | Δ workers | MB per worker |")
    out.append("|---|---|---|---|---|---|---|")
    for arm in arm_sort(arms):
        for children in groups.get(arm, [""]):
            for mode in sorted(modes):
                ws = [w for w in ordered(workers) if (arm, children, mode, w) in cells]
                if len(ws) < 2:
                    continue
                lo, hi = ws[0], ws[-1]
                p_lo = med(cells[(arm, children, mode, lo)]["pss"])
                p_hi = med(cells[(arm, children, mode, hi)]["pss"])
                d_w = int(hi) - int(lo)
                if p_lo is None or p_hi is None or d_w <= 0:
                    continue
                out.append(
                    "| " + " | ".join(
                        [
                            arm_label(arm, children),
                            mode,
                            f"{lo}: {fmt(p_lo, 1)}",
                            f"{hi}: {fmt(p_hi, 1)}",
                            fmt(p_hi - p_lo, 1),
                            str(d_w),
                            fmt((p_hi - p_lo) / d_w, 1),
                        ]
                    ) + " |"
                )
    out.append("")
    return out


def table_opcache(rows, concurrency):
    """ON/OFF ratio per (arm, workers) at one concurrency — the axis's answer."""
    cells = defaultdict(dict)
    arms, workers = set(), set()
    for r in rows:
        if r["conc"] != concurrency or r["rps"] == "FAIL":
            continue
        key = (r["arm"], child_of(r), r["workers"])
        cells[key].setdefault(r["opcache"], []).append(num(r["rps"]))
        arms.add(r["arm"])
        workers.add(r["workers"])

    groups = child_groups(rows)
    out = [f"### opcache effect at concurrency {concurrency} (rps on / rps off)", ""]
    out.append("| arm | " + " | ".join(f"w={w}" for w in ordered(workers)) + " |")
    out.append("|" + "---|" * (1 + len(workers)))
    for arm in arm_sort(arms):
        for children in groups.get(arm, [""]):
            line = [arm_label(arm, children)]
            for w in ordered(workers):
                on = med(cells.get((arm, children, w), {}).get("on", []))
                off = med(cells.get((arm, children, w), {}).get("off", []))
                if on is None or off is None or off == 0:
                    line.append("—")
                    continue
                line.append(f"{on / off:.2f}×")
            out.append("| " + " | ".join(line) + " |")
    out.append("")
    return out


def table_headlines(rows):
    """Best cell per arm, and the per-worker scaling at the top concurrency.

    The tables above answer "what happened in each cell". These two answer the
    questions the matrix was run to settle — how many workers to configure, and
    what the best configuration is per server — so a reader does not have to scan
    a 10x4 grid to find the maximum.
    """
    cells = defaultdict(list)
    for r in rows:
        if r["rps"] == "FAIL":
            continue
        cells[(r["arm"], child_of(r), r["workers"], r["opcache"], r["conc"])].append(num(r["rps"]))

    arms = arm_sort({r["arm"] for r in rows})
    groups = child_groups(rows)
    workers = ordered({r["workers"] for r in rows})
    concs = ordered({r["conc"] for r in rows})
    modes = sorted({r["opcache"] for r in rows})

    out = ["## Headline readings", ""]
    out.append("### Best configuration per arm")
    out.append("")
    out.append("| arm | rps | workers | children | opcache | concurrency |")
    out.append("|---|---|---|---|---|---|")
    for arm in arms:
        for children in groups.get(arm, [""]):
            best = None
            for w in workers:
                for mode in modes:
                    for c in concs:
                        v = med(cells.get((arm, children, w, mode, c), []))
                        if v is not None and (best is None or v > best[0]):
                            best = (v, w, mode, c)
            if best:
                out.append(f"| {ARM_NAME.get(arm, arm)} | {fmt(best[0])} | {best[1]} | "
                           f"{children or '—'} | {best[2]} | {best[3]} |")
    out.append("")

    if len(workers) > 1 and concs:
        top = concs[-1]
        out.append(f"### Does another worker help? (concurrency {top}, opcache on)")
        out.append("")
        out.append("| arm | " + " | ".join(f"w={w}" for w in workers) + " | peak | change from w=%s |"
                   % workers[0])
        out.append("|" + "---|" * (3 + len(workers)))
        for arm in arms:
            for children in groups.get(arm, [""]):
                vals = [(w, med(cells.get((arm, children, w, "on", top), []))) for w in workers]
                present = {w: v for w, v in vals if v is not None}
                if len(present) < 2:
                    continue
                peak_w, peak_v = max(present.items(), key=lambda t: t[1])
                first = present.get(workers[0])
                change = f"{(peak_v / first - 1) * 100:+.1f}%" if first else "—"
                line = [arm_label(arm, children)]
                # A missing level is printed as a gap rather than skipped: these
                # rows have different measured ranges (`children` trades sockets
                # for processes, and the process cap ends some ladders early), and
                # a row that shifts left would line its numbers up under the wrong
                # worker count.
                line += [fmt(present[w]) if w in present else "—" for w in workers]
                line += [f"w={peak_w}", change]
                out.append("| " + " | ".join(line) + " |")
        out.append("")
    return out


def thread_values(rows):
    """Distinct `threads` values, in numeric order.

    Older runs have no such column: they are the fixed-thread runs, and a single
    "all cells" group is the right reading for them.
    """
    vals = {r.get("threads", "") for r in rows if r.get("threads", "")}
    return sorted(vals, key=lambda x: int(x) if str(x).isdigit() else 0)


def table_threads(rows, concurrency):
    """Is the p99 the server's, or the load generator's?

    `wrk -t$conc` gives every concurrent request its own client thread, so nothing
    queues in the client. At c=64 on a 12-core host that is also 64 busy threads
    competing for the cores the server is being measured on, so the tail may be
    the client's. Holding `-t12` makes the client cost constant and moves the
    question to the server. Both are measured; this is the table that says whether
    the choice mattered.
    """
    cells = defaultdict(list)
    arms, workers, modes, tvals = set(), set(), set(), set()
    for r in rows:
        if r["conc"] != concurrency or r["rps"] == "FAIL":
            continue
        cells[(r["arm"], child_of(r), r["opcache"], r["workers"], r["threads"])].append(r)
        arms.add(r["arm"])
        workers.add(r["workers"])
        modes.add(r["opcache"])
        tvals.add(r["threads"])

    groups = child_groups(rows)
    out = [
        f"### wrk thread count at concurrency {concurrency} "
        f"(rps | p50 ms | p99 ms)",
        "",
    ]
    out.append("| arm | opcache | workers | " + " | ".join(f"t={t}" for t in thread_values(rows)) + " |")
    out.append("|" + "---|" * (3 + len(tvals)))
    for arm in arm_sort(arms):
        for children in groups.get(arm, [""]):
            for mode in sorted(modes):
                for w in ordered(workers):
                    line = [arm_label(arm, children), mode, str(w)]
                    for t in thread_values(rows):
                        got = cells.get((arm, children, mode, w, t))
                        if not got:
                            line.append("—")
                            continue
                        rps = med([num(x["rps"]) for x in got])
                        p50 = med([ms(x["p50"]) for x in got])
                        p99 = med([ms(x["p99"]) for x in got])
                        line.append(f"{fmt(rps)} ({fmt(p50, 2)} / {fmt(p99, 2)})")
                    out.append("| " + " | ".join(line) + " |")
    out.append("")
    out.append("Each cell is `rps (p50 / p99)`. Where the columns differ, the choice of")
    out.append("thread count was a variable and not a constant.")
    out.append("")
    return out


def fmt_pct(value):
    return "—" if value is None else f"{value:+.1f}%"


def table_by_total_processes(rows, mem_rows, concs):
    """The only cross-arm view that is honest about what `workers` means.

    Comparing arms down a `workers` column compares different quantities: threads
    against spawned processes against php-fpm children against prefork's sockets,
    where a socket carries a master as well as its children. The quantity an
    operator sizes a host from is the number of PHP processes actually running, so
    that is the axis here — read from the measured `pids` of each arm's process
    tree rather than computed from the configuration, because the configuration is
    exactly what disagrees.

    Rows that share a process count are the comparable ones. An em dash is an arm
    that was not measured at that count, not a zero.
    """
    if not mem_rows:
        return []

    # Measured process count per configuration, and the throughput samples per
    # (configuration, concurrency).
    procs: dict[tuple[str, str, str], int] = {}
    for m in mem_rows:
        child = m.get("children", "") or ""
        try:
            procs[(m["arm"], m["workers"], child)] = int(m["pids"])
        except (KeyError, TypeError, ValueError):
            continue

    samples: dict[tuple[str, str, str, str], list[float]] = {}
    for r in rows:
        if r["rps"] == "FAIL":
            continue
        child = r.get("children", "") or ""
        key = (r["arm"], r["workers"], child)
        if key not in procs:
            continue
        v = num(r["rps"])
        if v is None:
            continue
        samples.setdefault(key + (r["conc"],), []).append(v)

    # process count -> arm -> (config label, {conc: samples key}). Concurrency keys
    # stay the strings the TSV carries, which is what `concs` below iterates.
    table: dict[int, dict[str, tuple[str, dict[str, tuple]]]] = {}
    for key in samples:
        arm, workers, child, conc = key
        n = procs[(arm, workers, child)]
        label = f"w={workers}" + (f" ch={child}" if child else "")
        entry = table.setdefault(n, {}).setdefault(arm, (label, {}))
        entry[1][conc] = key

    shared = {n: v for n, v in table.items() if len(v) >= 2}
    if not shared:
        return []

    out = ["## At equal PHP process counts", ""]
    out.append("`workers` is not one quantity across arms (see the note above), so this is")
    out.append("the axis on which the arms can be read against each other. The count is the")
    out.append("measured `pids` of each arm's process tree, not the configured value, and the")
    out.append("parenthesised config is what produced it.")
    out.append("")
    for n in sorted(shared):
        arms = shared[n]
        out.append(f"**{n} PHP processes**")
        out.append("")
        out.append("| arm (config) | " + " | ".join(f"c={c}" for c in concs) + " |")
        out.append("|---|" + "---|" * len(concs))
        for arm in arm_sort(arms):
            label, by_conc = arms[arm]
            row = []
            for c in concs:
                key = by_conc.get(c)
                row.append(f"{med(samples[key]):,.0f}" if key in samples else "—")
            out.append(f"| {ARM_NAME.get(arm, arm)} ({label}) | " + " | ".join(row) + " |")
        out.append("")
    return out


def table_shape_pairs(rows, mem_rows, concurrency):
    """The questions the run exists to answer, as ratios between matched rows.

    Each pair differs in exactly one thing, and the ratio is taken at the same
    worker count and the same concurrency, so the number is that thing:

      unix / worker        the transport, with the process model held constant
      attach / worker      the memory model: fork() shares one OPcache segment
      prefork ch=1 / fastcgi   the control: the same config expressed through the
                           new key must measure the same, or `children = 1` is a
                           silent behaviour change rather than an alias
      prefork ch=N / prefork ch=1   what prefork itself buys inside a slot

    A ratio is only printed where both cells exist; the process cap ends the
    prefork ladders early, and inventing a comparison against a missing cell
    would be the one number in this file that is not measured.
    """
    by = {}
    for r in rows:
        if r["conc"] != concurrency or r["rps"] == "FAIL":
            continue
        key = (r["arm"], child_of(r), r["workers"], r["opcache"])
        by.setdefault(key, []).append(num(r["rps"]))
    rps = {k: med(v) for k, v in by.items()}

    mem = {}
    for r in mem_rows:
        if r["phase"] != "post":
            continue
        mem.setdefault((r["arm"], child_of(r), r["workers"], r["opcache"]), []).append(num(r["pss_mb"]))
    pss = {k: med(v) for k, v in mem.items()}

    workers = ordered({r["workers"] for r in rows})
    # Only the pairs whose two arms are BOTH in this run. A control arm that the run
    # did not measure is not a "missing comparison" -- it is a comparison this run
    # never set up, and printing a row of empty cells for it reads as a failure.
    #
    # `children=1 vs plain spawn_cgi` is the case that matters: it compares `prefork`
    # against `volucer-fastcgi`, and `fastcgi` was dropped from the published arm list
    # (the reason is in `run-full-matrix.sh`). Left unconditional, every published
    # run would carry a permanently blank pair.
    measured = {r["arm"] for r in rows}
    candidate_pairs = [
        ("transport: unix vs pipe", "volucer-unix", "", "volucer-worker", ""),
        ("memory model: attach vs pipe", "volucer-attach", "", "volucer-worker", ""),
        ("control: children=1 vs plain spawn_cgi", "volucer-prefork", "1", "volucer-fastcgi", ""),
    ]
    pairs = [p for p in candidate_pairs if p[1] in measured and p[3] in measured]
    for ch in sorted({child_of(r) for r in rows
                      if r["arm"] == "volucer-prefork" and child_of(r)},
                     key=lambda x: int(x) if x.isdigit() else 0):
        if ch != "1":
            pairs.append((f"prefork: children={ch} vs children=1", "volucer-prefork", ch,
                          "volucer-prefork", "1"))

    out = [
        f"### Shape comparisons at concurrency {concurrency}",
        "",
        "Each row is one arm divided by another at the same worker count, so the ratio",
        "is the single thing that differs between them. `PSS` is the same ratio for",
        "summed PSS after load.",
        "",
    ]
    out.append("| comparison | metric | " + " | ".join(f"w={w}" for w in workers) + " |")
    out.append("|" + "---|" * (2 + len(workers)))
    for label, a_arm, a_ch, b_arm, b_ch in pairs:
        cells, memcells = [], []
        for w in workers:
            a = rps.get((a_arm, a_ch, w, "on"))
            b = rps.get((b_arm, b_ch, w, "on"))
            cells.append(fmt_pct((a / b - 1) * 100) if a and b else "—")
            am = pss.get((a_arm, a_ch, w, "on"))
            bm = pss.get((b_arm, b_ch, w, "on"))
            memcells.append(fmt_pct((am / bm - 1) * 100) if am and bm else "—")
        out.append("| " + " | ".join([label, "rps"] + cells) + " |")
        out.append("| " + " | ".join(["", "PSS"] + memcells) + " |")
    out.append("")
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("matrix", nargs="?", default=None)
    ap.add_argument("memory", nargs="?", default=None)
    ap.add_argument("--out", default=None)
    args = ap.parse_args()

    load_competitions()

    here = os.path.dirname(os.path.abspath(__file__))
    run = os.environ.get("RUNDIR", os.path.expanduser("~/matrix-run"))
    matrix_path = args.matrix or os.path.join(run, "matrix.tsv")
    mem_path = args.memory or os.path.join(run, "memory.tsv")
    if not os.path.isfile(matrix_path):
        sys.exit(f"no matrix rows at {matrix_path} (pass the path, or set RUNDIR)")

    rows = [r for r in read_tsv(matrix_path)]
    mem_rows = read_tsv(mem_path) if os.path.isfile(mem_path) else []
    if not rows:
        sys.exit(f"no rows in {matrix_path}")

    # A run over several endpoints measures several *pages*, and a page is not a
    # round: medians over rows that differ only by path would average four
    # different amounts of work into a number that describes none of them. So each
    # path is reported on its own, and the pages are never pooled.
    paths = path_sort({path_of(r) for r in rows})
    multi = len(paths) > 1

    sections = []
    for path in paths:
        sections.append(path_section(rows, mem_rows, path, multi, matrix_path, mem_path))

    head = []
    if multi:
        head.append(f"# {len(paths)} endpoints, {len({r['arm'] for r in rows})} arms, PHP 8.5")
        head.append("")
        head.append("Every arm measured on the same four pages, one server host (wrk on a separate client")
        head.append("host when `CLIENT_SSH` is set), one harness. The pages are")
        head.append("not comparable with each other — they are four different amounts of work — so")
        head.append("each has its own tables below, and a number from one section says nothing")
        head.append("about the same arm in another.")
        head.append("")
        head.append("| competition | route | what it measures |")
        head.append("|---|---|---|")
        for path in paths:
            head.append(f"| {competition_name(path)} | `{path}` | {path_note(path)} |")
        head.append("")
        head.append("Reading the sections together is the point of the run: a server whose")
        head.append("`/echo` is level with another's but whose `/api/items` is behind is losing")
        head.append("on the *work* rather than on the request, and a server that is behind on")
        head.append("`/echo` is paying for the request itself.")
        head.append("")

    text = "\n".join(head) + "\n".join(sections)
    if args.out:
        with open(args.out, "w", encoding="utf-8") as fh:
            fh.write(text + "\n")
        print(f"wrote {args.out}")
    else:
        print(text)


def path_section(all_rows, all_mem_rows, path, multi, matrix_path, mem_path):
    """The full set of tables for one measured path."""
    rows = [r for r in all_rows if path_of(r) == path]
    # A memory row records `*`: a worker's footprint is a property of the
    # configuration, not of the page, so one sample describes every endpoint.
    # An unrecorded path (a TSV from before the column) does too, because that run
    # measured exactly one page.
    mem_rows = [r for r in all_mem_rows if path_of(r) in (path, "*", "<unrecorded>")]
    concs = ordered({r["conc"] for r in rows if r["rps"] != "FAIL"})

    arms = sorted({r["arm"] for r in rows})
    modes_run = set(arms) <= MODES_ARMS

    out = []
    if multi:
        out.append(f"## {competition_name(path)}")
        out.append("")
        out.append(f"`{path}` — {path_note(path)}")
        out.append("")
    if modes_run:
        out.append("# Worker x children x concurrency matrix, PHP 8.5")
    else:
        out.append("# Worker / opcache / concurrency matrix")
    out.append("")
    if modes_run:
        n_shapes = len(arms)
        out.append(f"{n_shapes} volucer shapes, one server, one page, one server host. The point of the run is")
        out.append("that every row is the *same* server with one thing changed, so a difference")
        out.append("between two rows is that thing:")
        out.append("")
        out.append("| arm | transport | process model | what it isolates |")
        out.append("|---|---|---|---|")
        out.append("| `volucer-worker` | pipe | one `exec` per worker | the baseline |")
        out.append("| `volucer-unix` | unix socket | one `exec` per worker | the transport |")
        out.append("| `volucer-attach` | unix relay | one boot, `fork()` per connection | the memory model |")
        out.append("| `volucer-fastcgi` | unix socket | one `php-cgi` per slot | the SAPI reset per request |")
        out.append("| `volucer-prefork` | unix socket | `php-cgi` + `children` per slot | fork inside a cold slot |")
        out.append("")
    else:
        out.append("Every arm on one server host (the load generator runs on a separate client host")
        out.append("when `CLIENT_SSH` is set, client -> network -> server), through one harness, so")
        out.append("a difference between two rows is the server rather than the measurement:")
        out.append("")
        out.append("| arm | what it is |")
        out.append("|---|---|")
        for arm in arm_sort(arms):
            out.append(f"| `{arm}` | {ARM_NAME.get(arm, arm)} |")
        out.append("")
    out.append(f"Rows: `{matrix_path}`. Memory: `{mem_path}`.")
    out.append("")
    out.append("Every cell is the **median over the rounds**, with the min–max spread across")
    out.append("rounds in parentheses where there was more than one round. `p50` and `p99` are")
    out.append("each their own median across the rounds of that cell — not the percentile of")
    out.append("whichever round happened to have the median throughput.")
    out.append("")
    if any(child_of(r) for r in rows):
        out.append("`ch=N` marks the `children` axis, which only `volucer-prefork` has: there")
        out.append("`workers` counts listening sockets and `children` counts `php-cgi` processes")
        out.append("behind each, so `w=16 ch=4` is one master, four children, per socket. Every")
        out.append("other arm leaves it empty because it has no such setting.")
        out.append("")
        out.append("**A `workers` column is not one quantity across arms, so do not read it")
        out.append("down as if it were.** It is spawned processes for `rr` and the `spawn_cgi`")
        out.append("arms, connections into somebody else's supervisor for `attach`, php-fpm's")
        out.append("`pm.max_children` for `fpm`, Swoole's worker count for `nginx-swoole`")
        out.append("(nginx's own front workers are the separate `NGINX_WORKERS`), and")
        out.append("**threads** — not processes — for `frankenphp`, which is a single OS")
        out.append("process at every setting. `proc_kind` in `matrix.tsv` records which. The rows that are")
        out.append("actually comparable are the ones whose *total PHP process count* matches:")
        out.append("`prefork` costs `workers x (children + 1)` because every socket carries a")
        out.append("master as well as its children, so `w=1 ch=15` is 16 PHP processes and")
        out.append("equals `w=16` on any one-process-per-slot arm.")
        out.append("")

    out.append("## Throughput (requests/sec)")
    out.append("")
    tvals = thread_values(rows)
    for c in concs:
        # `wrk` refuses `-c` below `-t`, so a concurrency level under the fixed
        # thread count is measured at `-t{conc}` instead. That is a real variable,
        # but only at *that* level: splitting every table on it would add a mostly
        # empty column to five levels that were measured at one thread count. So
        # the split happens per level, where the variation exists.
        per_level = {r["threads"] for r in rows
                     if r["conc"] == c and r["rps"] != "FAIL"}
        if len(per_level) > 1:
            out += table_threads(rows, c)
        else:
            out += table_throughput(rows, "rps", 0, c)

    out += table_headlines(rows)

    out.append("## Latency, p50 (ms)")
    out.append("")
    for c in concs:
        out += table_throughput(rows, "p50", 3, c, transform=ms)

    out.append("## Latency, p99 (ms)")
    out.append("")
    for c in concs:
        out += table_throughput(rows, "p99", 3, c, transform=ms)

    # The opcache axis only exists when both modes were measured. A run that pins
    # `OPCACHE_MODES=on` — which is the right choice when the question is the
    # process model rather than the compiler — would otherwise print a table of
    # dashes that reads like a failed measurement.
    if len({r["opcache"] for r in rows}) > 1:
        out.append("## opcache")
        out.append("")
        for c in concs:
            out += table_opcache(rows, c)
    else:
        out.append("## opcache")
        out.append("")
        mode = sorted({r["opcache"] for r in rows})[0]
        out.append(f"Every cell in this run was measured with opcache **{mode}**, which is the")
        out.append("production case and the only one where a shared OPcache segment can exist —")
        out.append("so the ON/OFF ratio is not a column here.")
        if os.path.basename(os.path.dirname(os.path.abspath(matrix_path))) != "matrix85-opcache":
            out.append("The 8.5 pass that measured it (`results/matrix85-opcache/report.md`)")
            out.append("has the ON/OFF ratio for the arms both runs share.")
        out.append("")

    out.append("## Shape comparisons")
    out.append("")
    for c in concs:
        out += table_shape_pairs(rows, mem_rows, c)

    out += table_by_total_processes(rows, mem_rows, concs)

    out.append("## Memory")
    out.append("")
    if mem_rows:
        out += table_memory(mem_rows, "boot")
        out += table_memory(mem_rows, "post")
    else:
        out.append("_no memory samples recorded_")
        out.append("")

    errors = [r for r in rows if r["rps"] == "FAIL" or (num(r["errors"]) or 0) > 0]
    out.append("## Integrity checks")
    out.append("")
    if errors:
        out.append(f"**{len(errors)} cell(s) reported failures or dropped responses.** "
                   "A cell with `Non-2xx` responses is a pool shedding load, which is a")
        out.append("throughput number that looks like the fix working; it is listed here rather")
        out.append("than silently averaged in.")
        out.append("")
        out.append("| arm | workers | opcache | conc | round | rps | errors |")
        out.append("|---|---|---|---|---|---|---|")
        for r in sorted(errors, key=lambda r: (r["arm"], int(r["workers"]), r["opcache"],
                                               int(r["conc"]), int(r["round"]))):
            out.append(f"| {r['arm']} | {r['workers']} | {r['opcache']} | {r['conc']} | "
                       f"{r['round']} | {r['rps']} | {r['errors']} |")
    else:
        out.append("No failed cells and no dropped responses in any measured cell.")
    out.append("")

    return "\n".join(out) + "\n"


if __name__ == "__main__":
    main()
