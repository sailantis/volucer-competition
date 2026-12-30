#!/usr/bin/env python3
"""Generate a Markdown benchmark report and SVG charts from committed results.

Usage:
    python3 scripts/bench-report.py                      # every view
    python3 scripts/bench-report.py --view=throughput    # one view
    python3 scripts/bench-report.py --list               # list the views
    python3 scripts/bench-report.py --out=<dir>          # somewhere else
    python3 scripts/bench-report.py --publish=volucer    # write into volucer/docs
    python3 scripts/bench-report.py --homepage=<dir>     # product-page charts
    python3 scripts/bench-report.py --homepage-partial=<file>
                                                         # the homepage's section

Output (default ``results/bench-report/``):
    <view>.md              the Markdown fragment, ready to publish
    svg/<view>/*.svg       the charts

The report follows these rules:

- Missing measurements are shown as ``-``, not as zero.
- Charts identify the host, method, date, and measured software versions.
- Repeated measurements are summarized by their median and, where available,
  their observed spread.
"""

from __future__ import annotations

import argparse
import hashlib
import os
import re
import statistics
import sys
import tempfile
from collections import defaultdict
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from svgchart import (  # noqa: E402
    grouped_bars,
    range_bars,
    ranked_bars,
    throughput_dots,
    write,
)

ROOT = Path(__file__).resolve().parent.parent
RESULTS = ROOT / "results"

# The arms the five-way comparison uses, in the order a page reads them.
ARMS = {
    "P": ("volucer", "worker (warm, pipe)"),
    "R": ("RoadRunner", "worker (warm, pipe)"),
    "F": ("nginx + php-fpm", "cold, unix socket"),
    "T": ("volucer", "spawn_cgi (cold, TCP)"),
    "U": ("volucer", "spawn_cgi (cold, unix)"),
}

# One colour per server, so an arm is the same colour in every chart on the page.
# Defined in `SERVER_COLORS` below, next to `SERVER_ARMS`; this block used to hold a
# second per-arm colour table keyed by single letters, which nothing read and which
# kept a stale hue for one volucer shape beside the live one.
CONCURRENCIES = [1, 4, 8, 16, 32]


def load_provenance() -> dict:
    """The host and method a run was measured on, read from ``results/report.md``.

    Read from the report rather than kept in a constant here: a constant is a
    second copy of the facts, and the second copy is the one that goes stale.
    Every chart stamps this, because a throughput number with no host beside it
    is not a measurement a reader can weigh.

    The header block wraps across lines, so a value runs until the next
    ``**Marker:**`` or a blank line — reading a single physical line would
    truncate the host halfway through its software list.
    """
    path = RESULTS / "report.md"
    provenance = {"host": "", "method": "", "date": ""}
    if not path.exists():
        return provenance

    lines = path.read_text(encoding="utf-8").splitlines()[:30]
    current: str | None = None
    collected: dict[str, list[str]] = {"host": [], "method": []}

    for line in lines:
        stripped = line.strip()
        if not stripped:
            if current:
                break
            continue
        matched = False
        for key, prefix in (("host", "**Host:**"), ("method", "**Method:**")):
            if stripped.startswith(prefix):
                current = key
                collected[key].append(stripped[len(prefix):].strip())
                matched = True
                break
        if matched:
            continue
        if current and not stripped.startswith("**"):
            collected[current].append(stripped)
        elif current:
            break

    for key, chunks in collected.items():
        text = " ".join(" ".join(chunks).split()).rstrip(".")
        if key == "method":
            # The method line runs to several sentences; the first names the
            # harness and its parameters, which is what a chart caption holds.
            # The endpoint list is dropped there because each chart is about one
            # endpoint and the caption must not claim otherwise.
            text = text.split(". ")[0].split(", endpoints")[0]
        provenance[key] = text
    return provenance


def read_tsv(path: Path) -> list[list[str]]:
    """Read a TSV into a list of rows, skipping the header."""
    rows: list[list[str]] = []
    with path.open(encoding="utf-8") as handle:
        for index, line in enumerate(handle.read().splitlines()):
            if not line.strip():
                continue
            if index == 0 and "\t" in line:
                header = line.split("\t")
                if header and header[0] in ("arm", "shape", "metric"):
                    continue
            rows.append(line.split("\t"))
    return rows


def read_dict_tsv(path: Path) -> list[dict]:
    """Read a *headered* TSV into a list of dicts.

    The matrix files carry a header row, so they are read by name rather than by
    position. Reading a matrix row by position would work right up to the day
    somebody adds a column in the middle, and the reader would keep working
    while reporting a column of the wrong numbers — a silent wrong answer, which
    is the one failure mode this whole repository is written to avoid.
    """
    rows: list[dict] = []
    with path.open(encoding="utf-8") as handle:
        header: list[str] | None = None
        for line in handle.read().splitlines():
            if not line.strip():
                continue
            cells = line.split("\t")
            if header is None:
                header = [cell.strip() for cell in cells]
                continue
            rows.append(dict(zip(header, cells)))
    return rows


def fmt_number(value: float) -> str:
    """A number, with a thousands separator."""
    if value is None:
        return "-"
    if abs(value) >= 100:
        return f"{value:,.0f}"
    if abs(value) >= 1:
        return f"{value:,.2f}".rstrip("0").rstrip(".")
    return f"{value:.3f}".rstrip("0").rstrip(".")


def median_or_none(values: list[float]) -> float | None:
    """The median, or ``None`` when there is nothing to take a median of."""
    if not values:
        return None
    return statistics.median(values)


# --------------------------------------------------------------------------
# The matrix format
# --------------------------------------------------------------------------
#
# `scripts/matrix.sh` writes a different shape of result than `scripts/bench.sh`
# does, and the two are not interchangeable:
#
#   matrix.tsv   one row per (arm, workers, opcache, conc, round, threads)
#   memory.tsv   one row per (arm, workers, opcache, phase, conc)
#   meta.txt     the provenance: host, kernel, interpreter, arms, grid
#
# The matrix is the *newer* measurement, it sweeps the axes an operator turns
# (workers, opcache) rather than one configuration, and it runs every arm
# through one harness — so every ratio it reports is a ratio between two
# measurements made the same way.
#
# It is also the only one of the two that is measured on PHP 8.5, which matters
# because FrankenPHP's release binary embeds 8.5 and no 8.3 build of it exists:
# an 8.3 run compares a 8.5 server against 8.3 servers and the ratio then
# measures the interpreter as much as the server.

MATRIX_DIRS = {
    "servers": "matrix-0.10.0-rc.3/full-20-arms",
    "servers_root": "run85-scale-root",
    "homepage": "matrix-0.10.0-rc.3/full-20-arms",
}

# The declaration of which run feeds which published destination.
#
# Everything a published output needs to know about its data source lives here
# rather than in a constant, because the choice is a *decision about data* that
# has to be reviewable next to the data. The first version of this file named a
# run in three constants and nineteen test assertions, so re-pointing one page
# meant editing code in several places and discovering afterwards which other
# page had silently changed with it.
MANIFEST_PATH = RESULTS / "benchmarks.tsv"

MANIFEST_COLUMNS = ("destination", "run", "endpoints", "mode", "required", "note")


def load_manifest(path: Path | None = None) -> dict[str, dict]:
    """Read `results/benchmarks.tsv` into one dict per destination.

    The file is the source of truth for which run a page is built from. It is
    kept in the results tree rather than beside the generator so that the
    declaration travels with the rows it points at: a run cannot be deleted
    without the manifest row that names it becoming obviously stale.

    A missing file falls back to `MATRIX_DIRS`, so a checkout that predates the
    manifest still generates. That fallback is what lets the manifest be adopted
    without re-running anything.
    """
    path = path or MANIFEST_PATH
    if not path.exists():
        return {}

    rows: dict[str, dict] = {}
    header: list[str] | None = None
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        cells = [cell.strip() for cell in line.split("\t")]
        if header is None:
            header = cells
            continue
        if len(cells) < len(MANIFEST_COLUMNS):
            raise SystemExit(
                f"{path}:{number}: expected {len(MANIFEST_COLUMNS)} tab-separated "
                f"columns ({', '.join(MANIFEST_COLUMNS)}), got {len(cells)}"
            )
        record = dict(zip(header, cells))
        destination = record.get("destination", "")
        if not destination:
            raise SystemExit(f"{path}:{number}: no destination")
        if destination in rows:
            raise SystemExit(f"{path}:{number}: {destination} is declared twice")
        rows[destination] = record
    return rows


def manifest_entry(destination: str, default_run: str,
                   default_endpoints: str) -> dict:
    """One destination's data source: from the manifest, or the given fallback.

    Validates the three things that silently produce a wrong chart: a run that is
    not in the repository, a pooled destination naming several endpoints, and a
    run that does not contain an endpoint the destination draws.
    """
    declared = load_manifest().get(destination)
    if declared is None:
        return {
            "destination": destination,
            "run": default_run,
            "endpoints": default_endpoints,
            "mode": "on",
            "required": "yes",
            "note": "fallback: results/benchmarks.tsv does not declare this destination",
        }

    endpoints = [e for e in declared["endpoints"].split(",") if e.strip()]
    declared["endpoints"] = ",".join(endpoints)

    run_dir = RESULTS / declared["run"]
    if declared.get("required", "yes") == "yes" and not (
            (run_dir / "matrix.tsv").exists() and (run_dir / "memory.tsv").exists()):
        raise SystemExit(
            f"results/benchmarks.tsv points {destination} at {declared['run']}, "
            f"but {run_dir} is missing matrix.tsv or memory.tsv"
        )

    # `endpoints_of_run` reads meta.txt first, so a single-endpoint run is checked
    # against the page it actually measured rather than accepted for any name.
    #
    # Both sides go through `published_path()`: a manifest row names the route its
    # page publishes, while a run records the route it asked for, and for the one
    # pair that differs (`PUBLISHED_PATH_ALIASES`) an unmapped comparison would
    # reject the correct row — or, worse, accept a row that names a route whose work
    # the run never did. Comparing names rather than raw paths keeps the alias in
    # one place and makes the mistake impossible rather than merely undocumented.
    available = endpoints_of_run(declared["run"])
    if available:
        recorded = recorded_paths(matrix_all_rows(declared["run"]))
        measured = {published_path(e, recorded) for e in available}
        missing = [e for e in endpoints if published_path(e, recorded) not in measured]
        if missing:
            raise SystemExit(
                f"results/benchmarks.tsv points {destination} at {declared['run']}, "
                f"but that run measured {', '.join(available)} and not "
                f"{', '.join(missing)}"
            )
    return declared

# The arms of the server comparison, in the order a page reads them.
#
# The model string says what the arm *is*, not how it was configured: the
# configuration a cell ran at is read from the data and printed with it, so
# the table cannot claim a shape the run did not measure.
SERVER_ARMS = {
    "volucer-worker": ("volucer", "worker (warm, pipe)"),
    "volucer-unix": ("volucer", "worker (warm, unix socket)"),
    "volucer-attach": ("volucer", "attach (warm, unix relay)"),
    "volucer-attach-cache": ("volucer", "attach + HTTP cache (warm, disk, 85/15 hit)"),
    "volucer-tcp": ("volucer", "worker (warm, loopback port)"),
    "volucer-fastcgi": ("volucer", "spawn_cgi (cold, unix, 1/slot)"),
    "volucer-prefork": ("volucer", "spawn_cgi (cold, unix, children)"),
    "volucer-prefork-cache": (
        "volucer", "spawn_cgi (cold, unix, children) + cache (disk, 85/15 hit)"),
    "swoole-upstream": ("volucer -> Swoole", "upstream (warm origin, HTTP hop)"),
    "swoole-upstream-cache": (
        "volucer -> Swoole", "upstream + HTTP cache (warm, disk, 85/15 hit)"),
    "rr": ("RoadRunner", "worker (warm, pipe)"),
    "frankenphp": ("FrankenPHP", "worker (warm, embedded)"),
    "fpm": ("nginx + php-fpm", "cold, unix socket"),
    "fpm-cache": ("nginx + php-fpm", "cold, unix socket, fastcgi_cache (85/15 hit)"),
    "nginx-swoole": ("nginx -> Swoole", "proxy_pass (warm origin, HTTP hop)"),
    "nginx-swoole-cache": ("nginx -> Swoole", "proxy_cache (warm origin, 85/15 hit)"),
    "volucer-embedded": ("volucer", "embedded_language (warm, in-process, lanes)"),
    "volucer-embedded-cache": (
        "volucer", "embedded_language + HTTP cache (warm, disk, 85/15 hit)"),
    "volucer-embedded-prefork": (
        "volucer", "embedded_prefork (warm, in-process, forked)"),
    "volucer-embedded-prefork-cache": (
        "volucer", "embedded_prefork + HTTP cache (per worker, disk, 85/15 hit)"),
    "volucer-embedded-per-request": (
        "volucer", "embedded_language, per_request (cold, in-process, lanes)"),
    "volucer-embedded-per-request-cache": (
        "volucer", "embedded_language, per_request + HTTP cache (disk, 85/15 hit)"),
    "volucer-embedded-prefork-per-request": (
        "volucer", "embedded_prefork, per_request (cold, in-process)"),
    "volucer-embedded-prefork-per-request-cache": (
        "volucer", "embedded_prefork, per_request + HTTP cache (per worker, disk, 85/15 hit)"),
    "ephpm-per-request": ("ePHPm", "per_request (cold, one PHP thread per request)"),
    "ephpm-worker": ("ePHPm", "worker (warm, one boot per worker)"),
}

# The name printed at the head of a chart row, which is a shorter thing than the
# `server` column of the table: a chart has no model column beside it to tell two
# arms of the same server apart, so the shape moves into the name. Four rows of
# the chart used to read "volucer" and nothing else, which is how a reader could
# not tell `attach` from `prefork` from `attach + cache` — all three rows carried
# the same word and the difference was two lines of small print below it.
CHART_LABELS = {
    "volucer-worker": "volucer - worker",
    "volucer-unix": "volucer - worker",
    "volucer-attach": "volucer - attach",
    "volucer-attach-cache": "volucer - attach",
    "volucer-tcp": "volucer - worker",
    "volucer-fastcgi": "volucer - spawn_cgi",
    "volucer-prefork": "volucer - prefork",
    "volucer-prefork-cache": "volucer - prefork",
    "swoole-upstream": "volucer -> Swoole",
    "swoole-upstream-cache": "volucer -> Swoole",
    "rr": "RoadRunner",
    "frankenphp": "FrankenPHP",
    "fpm": "nginx + php-fpm",
    "fpm-cache": "nginx + php-fpm",
    "nginx-swoole": "nginx -> Swoole",
    "nginx-swoole-cache": "nginx -> Swoole",
    "volucer-embedded": "volucer - embedded",
    "volucer-embedded-cache": "volucer - embedded",
    "volucer-embedded-prefork": "volucer - embedded prefork",
    "volucer-embedded-prefork-cache": "volucer - embedded prefork",
    "volucer-embedded-per-request": "volucer - embedded (per-request)",
    "volucer-embedded-per-request-cache": "volucer - embedded (per-request)",
    "volucer-embedded-prefork-per-request": "volucer - embedded prefork (per-request)",
    "volucer-embedded-prefork-per-request-cache": "volucer - embedded prefork (per-request)",
    "ephpm-per-request": "ePHPm (per-request)",
    "ephpm-worker": "ePHPm",
}

# The second line of a chart row: how the arm is shaped, with the cache on this
# line so an uncached row and its cached twin differ right where the reader is
# comparing them.
SHORT_MODELS = {
    "volucer-worker": "worker, warm, pipe",
    "volucer-unix": "worker, warm, unix socket",
    "volucer-attach": "attach, warm, unix relay",
    "volucer-attach-cache": "attach + cache, warm, unix relay",
    "volucer-tcp": "worker, warm, loopback port",
    "volucer-fastcgi": "spawn_cgi, cold, one per slot",
    "volucer-prefork": "spawn_cgi, cold, children",
    "volucer-prefork-cache": "spawn_cgi + cache, cold",
    "swoole-upstream": "upstream, warm origin",
    "swoole-upstream-cache": "upstream + cache, warm origin",
    "rr": "worker, warm, pipe",
    "frankenphp": "worker, warm, embedded",
    "fpm": "cold, unix socket",
    "fpm-cache": "cold, unix socket, fastcgi_cache",
    "nginx-swoole": "proxy_pass, warm origin",
    "nginx-swoole-cache": "proxy_cache, warm origin",
    "volucer-embedded": "embedded, warm, lanes",
    "volucer-embedded-cache": "embedded + cache, warm",
    "volucer-embedded-prefork": "embedded prefork, warm, forked",
    "volucer-embedded-prefork-cache": "embedded prefork + cache, warm",
    "volucer-embedded-per-request": "embedded, per-request, lanes",
    "volucer-embedded-per-request-cache": "embedded + cache, per-request, lanes",
    "volucer-embedded-prefork-per-request": "embedded prefork, per-request",
    "volucer-embedded-prefork-per-request-cache": "embedded prefork + cache, per-request",
    "ephpm-per-request": "per-request, PHP threads",
    "ephpm-worker": "worker, warm, PHP threads",
}


def chart_label(arm: str) -> str:
    """The bold left-hand name one arm carries in a report chart."""
    return CHART_LABELS.get(arm, SERVER_ARMS.get(arm, (arm, ""))[0])


def chart_version(svg: str) -> str:
    """A short content hash of a chart, for its URL's `?v=` query.

    The charts are static files served with a long cache lifetime, so a
    regenerated chart with the same filename keeps being served from the
    browser's cache until the URL changes. Hashing the SVG itself ties the URL
    to the bytes: any change to the drawing changes the query, and an unchanged
    chart keeps its cached copy. Ten hex digits is the convention the homepage's
    other chart images already use.
    """
    return hashlib.sha256((svg + "\n").encode("utf-8")).hexdigest()[:10]


def chart_version_of(path: Path) -> str:
    """The version query for a chart already written to disk."""
    return hashlib.sha256(path.read_bytes()).hexdigest()[:10]


def chart_link(svg_dir: Path, chart: str) -> str:
    """A Markdown image link to one built chart, with its `?v=` version."""
    return f"svg/benchmarks/{chart}?v={chart_version_of(svg_dir / chart)}"

# The arms the one page compares, in the order a reader meets them.
#
# The grid measures four things side by side, and each `-cache` arm puts the
# same HTTP cache in front of the same origin at a fixed hit/origin mix, so a
# cached arm is read against the uncached arm above it and against the other
# server's cache at the same layer:
#
#   attach -> attach + cache      volucer's own server, with and without the
#                                 `[server.cache]` layer in front of it
#   swoole-upstream -> + cache   the same cache in front of a Swoole BASE
#                                 origin, which isolates the origin
#   prefork -> prefork + cache    the cold `spawn_cgi` pool, same question
#   fpm -> fpm-cache              nginx's `fastcgi_cache` at the same mix — the
#                                 reverse-proxy cache layer Volucer is compared
#                                 against
#   nginx-swoole -> + cache       the same Swoole origin behind nginx instead
#                                 of Volucer, with nginx's `proxy_cache`
#   rr, frankenphp                the warm servers the origin shapes are
#                                 measured against
#
# The warm `worker` and `unix` shapes and the older `tcp` and `fastcgi` arms
# stay listed at the end so an older run that measured them still renders; the
# 0.10.0-rc.2 grid replaced them with the cache and Swoole arms.
COMPARISON_ARMS = (
    "volucer-attach",
    "volucer-attach-cache",
    "volucer-prefork",
    "volucer-prefork-cache",
    "volucer-embedded",
    "volucer-embedded-cache",
    "volucer-embedded-prefork",
    "volucer-embedded-prefork-cache",
    "volucer-embedded-per-request",
    "volucer-embedded-per-request-cache",
    "volucer-embedded-prefork-per-request",
    "volucer-embedded-prefork-per-request-cache",
    "swoole-upstream",
    "swoole-upstream-cache",
    "rr",
    "frankenphp",
    "fpm",
    "fpm-cache",
    "nginx-swoole",
    "nginx-swoole-cache",
    "ephpm-per-request",
    "ephpm-worker",
    "volucer-worker",
    "volucer-unix",
)

# The process tiers the page publishes.
#
# Every tier the run measured is published, because a tier left out is a
# claim about where the measurements stop rather than a scope decision. The
# 0.10.0-rc.2 grid sweeps each arm where it is relevant rather than where every
# arm fits: the 12-process tier is where the cache and Swoole arms peak (one
# master with 12 forked children for `prefork`), the 32-process tier is the one
# most deployments of this application would run and carries both cold pools,
# the 64-process tier is where the warm and `php-fpm` arms are still gaining,
# and the 4- and 8-thread tiers are FrankenPHP's own axis — it oversubscribes
# the host above 8 threads and was measured only there.
#
# A run that measured beyond the published tiers has those rows in the
# repository and the memory section publishes them; `tier_notes()` says on the
# page when the run went further.
PUBLISHED_TIERS = (4, 8, 10, 12, 16, 24, 32, 64)

# The arms whose serving-process count is `workers × children`: one listening
# slot with `children` PHP processes behind it.
PREFORK_ARMS = ("volucer-prefork", "volucer-prefork-cache")

# The order the documentation page publishes its routes in: the amount of
# application work behind the request, ascending.
#
# The page is the reference, so its order is an argument rather than a
# preference. `/echo` is the whole HTTP path with a constant handler; `/` is the
# same path with one template rendered and no database; the two data routes add
# the query, and `/api` comes before `/items` because it is the narrower question
# — the same data work with no page to render.
#
# `/` second is the part that is easy to get wrong, and it was missing from the
# page before it was added here: without it, the jump from a constant handler to a
# database query hides what a page render costs, and `/` is also the route where
# the ranking changes most. A page that showed only the two ends of that range
# would leave the reader unable to see which step cost what.
#
# The manifest row in `results/benchmarks.tsv` names the routes in this order, and
# `DataSourceTest` asserts it. This constant exists so that assertion names the
# rule once instead of restating the order inside the test.
DOCS_ROUTE_ORDER: tuple[str, ...] = ("/echo", "/", "/api/items-fast", "/items-fast")

# Every serving-process count the rows were measured at, ascending.
#
# Read from the data rather than from a constant, because a constant is a claim
# about a run: when the run's axes change, a table built from the constant keeps
# printing a column for a size nobody measured, filled with dashes that look like
# failed cells rather than like a stale assumption. The memory section uses this to
# decide its columns, which is why it is derived rather than declared.
#
# The published throughput comparison is narrower on purpose — see
# `PUBLISHED_TIERS` — so this can legitimately return a count the comparison does
# not print, and `tier_notes()` says so on the page when it does.
def measured_process_counts(rows: list[dict]) -> list[int]:
    """Every serving-process count the rows were measured at, ascending.

    `spawn_cgi` with `children` puts several processes behind one slot, so its
    process count is not its worker count; `php_process_count` knows the
    difference and is the one place that does.
    """
    found: set[int] = set()
    for row in rows:
        workers = row.get("workers", "")
        children = (row.get("children") or "").strip()
        if not workers.isdigit():
            continue
        count = php_process_count(
            row.get("arm", ""), int(workers),
            int(children) if children.isdigit() else 0)
        if count > 0:
            found.add(count)
    return sorted(found)

# One colour per server, so an arm keeps its colour across every chart.
SERVER_COLORS = {
    "volucer-worker": "#2563eb",
    "volucer-unix": "#38bdf8",
    "volucer-attach": "#2F87F9",
    "volucer-attach-cache": "#1e40af",
    "volucer-tcp": "#7dd3fc",
    "volucer-fastcgi": "#94a3b8",
    "volucer-prefork": "#c2410c",
    "volucer-prefork-cache": "#9a3412",
    "swoole-upstream": "#0891b2",
    "swoole-upstream-cache": "#155e75",
    "rr": "#0d9488",
    "frankenphp": "#a855f7",
    "fpm": "#64748b",
    "fpm-cache": "#475569",
    "nginx-swoole": "#db2777",
    "nginx-swoole-cache": "#9d174d",
    "volucer-embedded": "#0369a1",
    "volucer-embedded-cache": "#075985",
    "volucer-embedded-prefork": "#7c3aed",
    "volucer-embedded-prefork-cache": "#5b21b6",
    "volucer-embedded-per-request": "#0ea5e9",
    "volucer-embedded-per-request-cache": "#0284c7",
    "volucer-embedded-prefork-per-request": "#8b5cf6",
    "volucer-embedded-prefork-per-request-cache": "#6d28d9",
    "ephpm-per-request": "#65a30d",
    "ephpm-worker": "#4d7c0f",
}

def load_meta(directory: str) -> dict:
    """Read a matrix run's ``meta.txt`` into a flat dict.

    The file is a list of ``key: value`` lines indented under a header, plus
    free text further down (the skipped cells, the teardown count). Only the
    ``key: value`` lines are read; the free text is left where it is, because
    it belongs to the report, not to a machine-readable summary.

    A key is everything before the first colon, and it may contain spaces
    (``opcache on``, ``ini scan``). The value is everything after it, so a
    line that carries several facts — ``concurrency: 16,32,48,64   wrk threads:
    tc t12   duration: 5s   rounds: 3`` — keeps all of them.
    """
    path = RESULTS / directory / "meta.txt"
    meta: dict[str, str] = {}
    if not path.exists():
        return meta

    for line in path.read_text(encoding="utf-8").splitlines():
        if ":" not in line:
            continue
        key, _, value = line.partition(":")
        key = key.strip()
        value = value.strip()
        if not key or not value:
            continue
        # `setdefault`, so the first occurrence of a key wins: the file states
        # the versions in a header block, and a later line that happens to
        # repeat a key should not overwrite it.
        meta.setdefault(key, value)
    return meta


# --------------------------------------------------------------------------
# View: versions — what was measured, exactly
# --------------------------------------------------------------------------

# The version line of each participant, in the order the page lists them.
#
# Read out of `meta.txt`, not written here: a version written into the
# generator is a second copy of a fact that the run recorded, and the second
# copy is the one that goes stale. The run's own header block is the record,
# and the page quotes it.
#
# The key is the `meta.txt` key, the value is the label the page shows.
VERSION_SOURCES = (
    ("php", "PHP (CLI)"),
    ("php-cgi", "PHP (CGI)"),
    ("php-fpm", "PHP (FPM)"),
    ("volucer", "Volucer"),
    ("volucer ref", "Volucer commit"),
    ("ephpm", "ePHPm"),
    ("swoole", "Swoole"),
    ("roadrunner", "RoadRunner"),
    ("frankenphp", "FrankenPHP"),
    ("nginx", "nginx"),
    ("app ref", "Bench app commit"),
)


def shorten_version(value: str) -> str:
    """One version number out of a full version string.

    `PHP 8.5.11 (cli) (built: Sep 24 2026 13:49:29) (NTS)` is what the run
    recorded, and it is more than a table cell wants: the build date and the
    SAPI are the run's own business, and a reader comparing two runs wants
    the number. The full string stays in the run's `meta.txt`, which the
    table links to.
    """
    # The build stamp and the SAPI are both parenthesised, and dropping them
    # is what leaves `PHP 8.5.11 (cli)`.
    text = value.split(" (built:")[0].strip()
    return text


def shorten_tool_version(value: str, label: str) -> str:
    """The version number of a tool, without the rest of its version line.

    `rr version 2025.1.15 (build time: ..., go1.26.4), OS: linux, arch:
    amd64` names the build and the platform as well as the version. The
    platform is the host's, and the build time is not a property of the
    version — so what is left is the number a reader compares against the
    release they would install.
    """
    if value.startswith("rr version "):
        rest = value[len("rr version "):]
        return rest.split(",")[0].split(" (")[0].strip()

    if value.startswith("FrankenPHP v"):
        # `FrankenPHP v1.13.0 PHP 8.5.11 Caddy v2.11.7 h1:...` — the
        # FrankenPHP version, then the PHP it embeds, then the Caddy under
        # it. The first is the version being compared; the PHP is already a
        # row of its own, so it is dropped here rather than repeated.
        parts = value.split()
        if len(parts) >= 2:
            return parts[1]
        return value

    if value.startswith("nginx version: "):
        return value[len("nginx version: "):].strip()

    if value.startswith("Swoole "):
        # `Swoole 6.2.3` — the label already names the extension; the number is
        # the version.
        return value.split()[1]

    if value.startswith("ephpm "):
        # `ephpm 0.20.1` — the label already names the program; the number is
        # the version.
        return value.split()[1]

    return value


# The version of the *program* each arm runs.
#
# The arms are the measurement; the program behind them is what a reader has to
# install to reproduce it, and the same program backs several arms — four of
# them are volucer in four shapes. So the chart's version line names volucer
# once rather than once per arm.
ARM_VERSIONS = {
    "volucer-worker": ("volucer",),
    "volucer-unix": ("volucer",),
    "volucer-attach": ("volucer",),
    "volucer-attach-cache": ("volucer",),
    "volucer-tcp": ("volucer",),
    "volucer-fastcgi": ("volucer",),
    "volucer-prefork": ("volucer",),
    "volucer-prefork-cache": ("volucer",),
    "swoole-upstream": ("volucer", "swoole"),
    "swoole-upstream-cache": ("volucer", "swoole"),
    "rr": ("roadrunner",),
    "frankenphp": ("frankenphp",),
    "fpm": ("nginx",),
    "fpm-cache": ("nginx",),
    "nginx-swoole": ("nginx", "swoole"),
    "nginx-swoole-cache": ("nginx", "swoole"),
    "volucer-embedded": ("volucer",),
    "volucer-embedded-cache": ("volucer",),
    "volucer-embedded-prefork": ("volucer",),
    "volucer-embedded-prefork-cache": ("volucer",),
    "volucer-embedded-per-request": ("volucer",),
    "volucer-embedded-per-request-cache": ("volucer",),
    "volucer-embedded-prefork-per-request": ("volucer",),
    "volucer-embedded-prefork-per-request-cache": ("volucer",),
    "ephpm-per-request": ("ephpm",),
    "ephpm-worker": ("ephpm",),
}

# The order the version line names the programs: the server under test, then
# the origin and what it is measured against, then the interpreter they all run
# on.
VERSION_ORDER = ("volucer", "ephpm", "swoole", "roadrunner", "frankenphp", "nginx")

VERSION_LABELS = dict(VERSION_SOURCES)


def version_value(meta: dict, key: str) -> str:
    """The version of one participant, as a table cell or a chart line prints it."""
    value = meta.get(key, "").strip()
    if not value:
        return ""
    if key in ("roadrunner", "frankenphp", "nginx", "swoole", "ephpm"):
        return shorten_tool_version(value, VERSION_LABELS.get(key, key))
    return shorten_version(value)


def versions_line(meta: dict, arms) -> str:
    """The one-line build stamp of every program in a chart.

    A chart is embedded as an image and gets copied or linked on its own, so it
    has to name the builds it measured without relying on the table beside it —
    the table is where a reader checks the versions, and the chart is where they
    read the numbers. Both come from the run's own ``meta.txt``, so neither can
    drift from the other.

    Only the programs the chart actually measured are named: a version line that
    listed RoadRunner under a chart of volucer alone would describe a run that
    is not the one on the card. A program the run measured but did not record a
    version for is printed as ``unknown`` rather than dropped — an absent name
    reads as "not in this chart", while "unknown" states honestly that the
    chart measured it and cannot name its build.
    """
    parts: list[str] = []
    for key in VERSION_ORDER:
        if not any(key in ARM_VERSIONS.get(arm, ()) for arm in arms):
            continue
        label = VERSION_LABELS.get(key, key)
        value = version_value(meta, key)
        if not value:
            parts.append(f"{label} unknown")
            continue

        if key == "volucer":
            # `volucer 0.1.0` repeats the label; the number is what is left.
            number = value[len("volucer "):] if value.startswith("volucer ") else value
            text = f"{label} {number}"
            # A version number does not say which source produced the binary,
            # so the commit is what makes the row reproducible.
            ref = meta.get("volucer ref", "").strip()
            if ref and not ref.startswith("("):
                text += f" ({ref})"
            parts.append(text)
        elif key == "nginx":
            # `nginx/1.24.0 (Ubuntu)`: the label names the program already, and
            # the distribution suffix is the host's, not the build's.
            number = value[len("nginx/"):] if value.startswith("nginx/") else value
            parts.append(f"{label} {number.split(' (')[0]}")
        else:
            parts.append(f"{label} {value}")

    php = meta.get("php", "").strip()
    if php:
        # `PHP 8.5.11 (cli) (built: ...) (NTS)`: the number is what a reader
        # compares against the build they would install.
        words = php.split()
        parts.append(" ".join(words[:2]) if len(words) >= 2 else php)

    return " · ".join(parts)


def view_versions(meta: dict) -> list[str]:
    """The versions the run was measured with, as a table.

    A throughput number is a fact about a *version* of a program, and a
    reader who cannot see which version cannot tell whether the number
    applies to the one they would install. The charts carry a short stamp for
    that reason; this is the long form of the same fact, in one place, for
    every participant in the comparison.

    The rows come from the run's own `meta.txt`, so they are the versions the
    run recorded rather than the versions a later release happens to be.
    """
    lines: list[str] = []
    rows: list[tuple[str, str]] = []

    for key, label in VERSION_SOURCES:
        value = meta.get(key, "")
        if not value:
            continue
        if key == "volucer ref":
            # The commit is already in the `volucer` row's version string
            # only as a version number; the commit is what says which source
            # produced the binary, so it is a row of its own.
            value = value.strip()
        elif key == "app ref":
            value = value.strip()
        elif key in ("roadrunner", "frankenphp", "nginx", "swoole", "ephpm"):
            value = shorten_tool_version(value, label)
        else:
            value = shorten_version(value)
        rows.append((label, value))

    if not rows:
        return lines

    lines.append("## What was measured")
    lines.append("")
    lines.append(
        "These are the software versions recorded for this benchmark run. "
        "Results may differ with other versions or builds. The values come "
        "from the run metadata and raw measurements in "
        "[`volucer-competition`](https://github.com/sailantis/volucer-competition)."
    )
    lines.append("")
    lines.append("| what | version |")
    lines.append("|---|---|")
    for label, value in rows:
        lines.append(f"| {label} | {value} |")
    lines.append("")
    lines.append(
        "Each chart also identifies the host, measurement method, and software "
        "versions, so it can be understood independently of this page."
    )
    lines.append("")
    return lines


def meta_stamp(meta: dict) -> str:
    """The conditions a chart's numbers were measured under.

    The host, the kernel and the method — the three facts that make a number
    comparable with another one. They are stamped on every chart because a
    throughput figure with no host beside it is not a measurement a reader can
    weigh: the same number on another host, or with another client, is another
    number.

    The builds are the other half of that provenance and they are drawn as a
    line of their own (see :func:`versions_line`): a reader scanning a chart
    looks for "which version", and a version buried in a sentence about the
    host is a version they have to hunt for.
    """
    parts: list[str] = []

    host = meta.get("host", "").strip()
    if host:
        parts.append(host)

    kernel = meta.get("kernel", "").strip()
    if kernel:
        parts.append(kernel)

    method = meta_method(meta)
    if method:
        parts.append(method)

    return " · ".join(parts)


def meta_method(meta: dict) -> str:
    """The measurement method in one clause: the grid, the client and the repeats.

    The `concurrency` line carries several facts at once
    (``16,32,48,64   wrk threads: tc t12   duration: 5s   rounds: 3``), so it
    is read out piece by piece rather than printed whole.
    """
    line = meta.get("concurrency", "")
    pieces: list[str] = []

    levels = line.split("   ")[0].strip()
    if levels:
        pieces.append(f"c={levels}")

    for needle, label in (("duration:", "per cell"), ("rounds:", "repeats")):
        if needle in line:
            value = line.split(needle, 1)[1].split("   ")[0].strip()
            if value:
                pieces.append(f"{value} {label}")

    threads = meta.get("wrk threads", "")
    if threads:
        pieces.append(f"wrk threads {threads}")

    return ", ".join(pieces)



def _guard_single_path(path, rows: list[dict]) -> list[dict]:
    """Refuse a run that measured several pages.

    Every figure in this module is pooled over rows that share
    ``arm/workers/opcache/conc`` and differ only by round. A multi-endpoint run
    would satisfy that key for four *different* pages, so the median would be the
    middle of four amounts of work — not an error, a number describing no page.

    `matrix-report.py` is the report for a multi-endpoint run; it splits by path
    instead of pooling. Failing here rather than guessing keeps a published chart
    from being quietly wrong.

    ``memory.tsv`` records ``*`` for its path, because a worker's footprint is a
    property of the configuration rather than of the page, so ``*`` is not a
    second endpoint.
    """
    paths = {str(r.get("path", "") or "").strip() for r in rows}
    paths.discard("")
    paths.discard("*")
    if len(paths) > 1:
        raise SystemExit(
            f"{path} measured {len(paths)} endpoints ({', '.join(sorted(paths))}). "
            "This report pools rows by configuration and cannot describe several "
            "pages at once; use scripts/matrix-report.py, which splits by path."
        )
    return rows


def matrix_rows(directory: str, endpoint: str | None = None) -> list[dict]:
    """The matrix rows of one run, or an empty list.

    A run may measure one page or several. Without ``endpoint`` the rows are
    guarded to a single page, because every pooled figure in this module keys on
    ``arm/workers/opcache/conc`` and a multi-endpoint run would satisfy that key
    for four *different* pages — the median would then describe no page at all.

    The product page does not pool: it reads one page by name, so it passes
    ``endpoint`` and gets exactly those rows.
    """
    path = RESULTS / directory / "matrix.tsv"
    if not path.exists():
        return []
    rows = read_dict_tsv(path)
    if endpoint is None:
        return _guard_single_path(path, rows)
    return _rows_for_endpoint(rows, endpoint)


def matrix_all_rows(directory: str) -> list[dict]:
    """Every row of a run, including a run that measured several pages.

    Unlike `matrix_rows()`, this does not pool and therefore does not refuse a
    multi-endpoint run. It is for callers that split by page themselves — the
    product page does, and so does `endpoints_in()` — so the guard lives in the
    function that actually pools rather than in the file reader.
    """
    path = RESULTS / directory / "matrix.tsv"
    if not path.exists():
        return []
    return read_dict_tsv(path)


# Routes whose measured rows are published under a different route than the one
# the run recorded.
#
# `/api/items` on the `matrix-jit-5r` grid was measured while the application
# answered it without hydrating — the controller called `select()->toArray()`,
# which fetches associative arrays and builds no model. The applications in the
# comparison now hydrate on that route, so the unhydrated path is a route of its
# own (`/api/items-fast`) and those rows describe it. This is not a rename of
# `/api/items`: it is what the rows measured, and `/api/items` keeps its own name
# and gets a re-measurement.
#
# The mapping is SELF-EXPIRING: it applies only while the run has not recorded the
# target route. A run that measured both has no ambiguity to resolve — `/api/items`
# then means `/api/items` — so the alias stops applying the moment the harness is
# re-run, and nobody has to remember to delete this entry. That property is why the
# lookup takes the run's recorded paths rather than being a bare dictionary get.
#
# It lives in code rather than in `results/benchmarks.tsv` because it describes the
# data rather than one page: every destination that draws `/api/items-fast` from
# that run has to read the same rows, or two pages would disagree about one number.
PUBLISHED_PATH_ALIASES: dict[str, str] = {
    "/api/items": "/api/items-fast",
}


def recorded_paths(rows: list[dict]) -> set[str]:
    """The route paths a run's rows carry, verbatim and unmapped."""
    paths = {str(r.get("path", "") or "").strip() for r in rows}
    paths.discard("")
    paths.discard("*")
    return paths


def published_path(path: str, recorded: set[str] | None = None) -> str:
    """The route a run's rows are published under: `/api/items` -> `/api/items-fast`.

    `recorded` is the set of paths the run itself carries. When it is given and
    already contains the target, no mapping happens: the run measured both routes,
    so there is nothing ambiguous left to resolve and the alias has expired.

    Passing `None` forces the mapping unconditionally, which is only right for
    describing the historical dataset — see `PUBLISHED_PATH_ALIASES`.
    """
    path = (path or "").strip()
    target = PUBLISHED_PATH_ALIASES.get(path)
    if target is None:
        return path
    if recorded is not None and path in recorded and target in recorded:
        return path
    return target


def matrix_rows_from(rows: list[dict], endpoint: str) -> list[dict]:
    """One page's rows out of an already-loaded run.

    The same selection `matrix_rows()` does, but for a caller that has the rows in
    hand — the product page, and the tests that describe it. Refuses a name the
    run does not contain, because a chart labelled with a route it did not measure
    is wrong in a way nothing in the output shows.
    """
    return _rows_for_endpoint(rows, endpoint)


def endpoints_in(rows: list[dict]) -> list[str]:
    """The pages a run measured, or an empty list if it measured one unnamed page.

    An empty result means the rows carry no ``path`` column at all, which is what
    a single-endpoint run looks like. That is not the same as "no data", and the
    caller has to treat the two differently, so it is reported rather than hidden.

    The names are the ones the rows are *published* under, not the ones the run
    recorded, so a caller comparing against a manifest or a page's list compares
    like with like. See `published_path()`.
    """
    recorded = recorded_paths(rows)
    paths = {published_path(path, recorded) for path in recorded}
    paths.discard("")
    paths.discard("*")
    return sorted(paths)


def endpoints_of_run(directory: str) -> list[str]:
    """The pages a run measured, including a run whose rows carry no ``path``.

    A single-endpoint run has no ``path`` column, so the rows cannot say which
    page they are. `meta.txt` can: the harness writes the endpoint list it ran.
    Reading it here is what keeps a manifest row from pointing a destination at
    the wrong page silently — without this, `/echo` on a path-less run would be
    accepted and the chart would draw `/items` numbers under an `/echo` label.

    Mapped through `published_path()` for the same reason `endpoints_in()` is: a
    destination asks for the route it publishes, and this has to answer in that
    vocabulary or a correct manifest row would look wrong.
    """
    rows = matrix_all_rows(directory)
    recorded = recorded_paths(rows)
    listed = load_meta(directory).get("endpoint", "")
    if listed:
        pages = [published_path(p, recorded) for p in listed.split(",") if p.strip()]
        if pages:
            return pages
    return endpoints_in(rows)


def _rows_for_endpoint(rows: list[dict], endpoint: str) -> list[dict]:
    """The rows of one page, refusing a name the run does not contain.

    Failing loudly is the point: a run that measured ``/items`` in an earlier
    configuration and ``/items-fast`` in this one would otherwise render a chart
    labelled with the wrong page, and nothing in the output would show it.
    """
    available = endpoints_in(rows)
    if not available:
        # A single-endpoint run has no path column; it is whatever it is.
        return rows
    recorded = recorded_paths(rows)
    wanted = published_path(endpoint, recorded)
    selected = [r for r in rows
                if published_path(str(r.get("path", "") or ""), recorded) == wanted]
    if not selected:
        raise SystemExit(
            f"the run measured {', '.join(available)} but {wanted} was asked for. "
            "Declare routes that run measured in the homepage row of "
            "results/benchmarks.tsv."
        )
    return selected


def matrix_memory(directory: str) -> list[dict]:
    """The memory samples of one run, or an empty list."""
    path = RESULTS / directory / "memory.tsv"
    if not path.exists():
        return []
    return _guard_single_path(path, read_dict_tsv(path))


def cell_median(rows: list[dict], key_fields: dict, field: str,
                transform=None) -> float | None:
    """The median of ``field`` over the rows matching ``key_fields``.

    A row whose value cannot be read is dropped rather than counted as zero.
    """
    transform = transform or (lambda value: float(value))
    values: list[float] = []
    for row in rows:
        if any(row.get(name) != value for name, value in key_fields.items()):
            continue
        raw = row.get(field, "")
        if raw in ("", "FAIL", "?"):
            continue
        try:
            values.append(transform(raw))
        except (TypeError, ValueError):
            continue
    return median_or_none(values)


def php_process_count(arm: str, workers: int, children: int) -> int:
    """The number of PHP processes that execute the application.

    The same rule `scripts/matrix.sh` applies when it decides whether a cell
    fits the host's process cap, restated here so the published page and the
    harness agree on what a configuration costs — with one difference, and the
    difference is the whole point of the comparison.

    The harness counts *every* PHP process, which for a forked slot includes
    the master that supervises the children. The master does not serve
    requests; the children do. So the harness's number is the cost and this
    one is the work: `workers × children` for a forked slot, against `workers`
    for one process per slot.

    The `pids` column of `memory.tsv` cannot be used for either: it counts
    every process in the tree, the server and the supervisor included.

    FrankenPHP is the exception, and the reason every label reads its unit from
    `proc_unit()` rather than from this function's name: its `num` is a count of
    worker *threads* inside one OS process. The number is the same integer and
    the comparison on it is still the right one — what the host pays for — but
    calling it a process count would describe a server that does not exist. The
    harness records that in the `proc_kind` column of `matrix.tsv`.
    """
    if arm in PREFORK_ARMS and children > 1:
        return workers * children
    return workers


# What an arm's sizing number counts. FrankenPHP's `num` is threads, not
# processes; every other arm's is processes of some shape.
PROC_UNITS = {
    "frankenphp": "threads",
    "volucer-embedded": "lanes",
    "volucer-embedded-cache": "lanes",
    "volucer-embedded-per-request": "lanes",
    "volucer-embedded-per-request-cache": "lanes",
    "ephpm-per-request": "threads",
    "ephpm-worker": "threads",
}

# The unit a column or a bar label should use, plural, for one arm.
#
# A page that printed "FrankenPHP · 8 procs" would describe a server nobody can
# run: FrankenPHP is one OS process, and `num` sets how many worker threads it
# starts. The number and the comparison it supports are unchanged — it is still
# what the host pays for — so this is a question of naming, and it belongs in one
# function rather than in every f-string that prints a count.
#
# Read from `PROC_UNITS` rather than from the rows' `proc_kind` column because the
# memory rows carry no such column, and the two charts beside each other must not
# disagree about what their shared number is. `matrix.sh`'s `proc_kind()` is the
# authority this mirrors.
def proc_unit(arm: str) -> str:
    """The plural noun for one arm's sizing number: 'threads' or 'processes'."""
    return PROC_UNITS.get(arm, "processes")


def _unit_hint(arm: str) -> str:
    """A unit suffix for a cell whose table header counts processes.

    `" threads"` for an arm whose number is not a process count, and `""` for every
    other arm — so a table whose header already says "processes" stays readable and
    the one exceptional arm names itself. Repeating "processes" in all seven rows
    to justify the eighth would be noise, and noise is what makes an exception
    invisible.
    """
    unit = proc_unit(arm)
    return "" if unit == "processes" else f" {unit}"


# How an arm reaches a PHP process: whether each process paid its own boot, or
# whether one boot was forked into many.
#
# This is the variable the memory comparison holds everything else equal around,
# so it is declared here rather than inferred at the call site. The names are the
# two halves of the argument, and they are what a reader sees on the chart.
ONE_BOOT_PER_PROCESS = "one boot per process"
ONE_BOOT_FORKED = "one boot, forked"

# Which arms belong to which half. Both halves are lists rather than one arm
# each, because several arms answer the same question and a run may measure any
# of them: `worker` and `unix` are the same process model over two transports,
# `fastcgi` and `rr` and `fpm` the same "boot per process" shape, and `attach` and
# `prefork` the two ways to fork.
BOOT_SHAPES = {
    "volucer-worker": ONE_BOOT_PER_PROCESS,
    "volucer-unix": ONE_BOOT_PER_PROCESS,
    "volucer-fastcgi": ONE_BOOT_PER_PROCESS,
    "rr": ONE_BOOT_PER_PROCESS,
    "fpm": ONE_BOOT_PER_PROCESS,
    "volucer-attach": ONE_BOOT_FORKED,
    "volucer-prefork": ONE_BOOT_FORKED,
}

# The pair the memory chart draws when the run has it: the same server over the
# same protocol, so the fork is the only thing between the two bars.
#
# It is deliberately the *warm* pair. `volucer-fastcgi` vs `volucer-prefork` was
# the original pair and it measures less: a spawned warm worker and a forked one
# reach 99 MiB and 715 MiB at 32 processes (7.2x), where one process per cold slot
# and many children of one slot reach 94 MiB and 99 MiB (1.05x). Both are honest;
# only one of them is the argument for the fork.
#
# The list is in preference order: `worker` against `attach` is the pair where
# the transport is held equal by construction, `unix` against `attach` is the
# same pair on the socket. A grid that measured neither (`0.10.0-rc.2` dropped
# the warm `worker`/`unix` shapes for the cache arms) has no pair that holds
# the boot model equal and the chart is not drawn — `fpm` against `prefork` is
# the cold head-to-head, not a boot-model pair: both pools fork their children.
PREFERRED_MEMORY_PAIRS = (
    ("volucer-worker", "volucer-attach"),
    ("volucer-unix", "volucer-attach"),
)


def same_process_count_comparison(post_rows: list[dict],
                                  pair: tuple[str, str] | None = None) -> list[dict]:
    """The memory of two arrangements that hold the PHP process count equal.

    One question: for the same number of PHP processes serving the same requests,
    is a pool that forked one boot cheaper than one that booted per process? The
    comparison has to hold the process count equal, or it is comparing two
    different amounts of server — and a page that reported "the forked shape uses
    less memory" without saying "for the same 32 processes" would be claiming
    something the data does not support.

    Only pairs whose PHP process counts are equal are returned, so the comparison
    is between like and like. `pair` narrows the result to two named arms, which
    is what the chart wants; without it every arm on each side is returned, which
    is what the table wants.
    """
    # Group the samples by (arm, workers, children) and keep the PHP process
    # count, which is the quantity the comparison has to hold equal.
    groups: dict[tuple[str, str, str], list[float]] = defaultdict(list)

    for row in post_rows:
        key = (row.get("arm", ""), row.get("workers", ""), (row.get("children") or "").strip())
        pss = row.get("pss_mb", "")
        if pss in ("", "?"):
            continue
        try:
            groups[key].append(float(pss))
        except ValueError:
            continue

    # The candidate pairs, keyed by the number of serving processes.
    spawned: dict[int, list[tuple[str, str, str]]] = defaultdict(list)
    forked: dict[int, list[tuple[str, str, str]]] = defaultdict(list)

    for key in groups:
        arm, workers, children = key
        if not workers.isdigit():
            continue
        shape = BOOT_SHAPES.get(arm)
        if shape is None:
            continue
        # `children = 1` is the same thing as one process per slot, so it is not a
        # member of the forked side of the comparison. The key can be absent for an
        # arm that reaches the process count another way (`attach` forks one child
        # per connection), and an absent key is not a `children = 1`.
        if arm in PREFORK_ARMS and children in ("", "1"):
            continue
        if pair is not None and arm not in pair:
            continue
        count = php_process_count(
            arm, int(workers), int(children) if children.isdigit() else 0
        )
        if count <= 0:
            continue
        (spawned if shape == ONE_BOOT_PER_PROCESS else forked)[count].append(key)

    entries: list[dict] = []
    for count in sorted(set(spawned) & set(forked)):
        # Every arrangement that reaches the same serving count, on both sides,
        # not just the most favourable one. The arrangements differ in transport
        # and in how many masters they carry, and picking one of several would be
        # a cherry-pick.
        for keys, shape in ((spawned[count], ONE_BOOT_PER_PROCESS),
                            (forked[count], ONE_BOOT_FORKED)):
            for key in sorted(keys, key=lambda k: (k[0], int(k[1]), k[2] or "0")):
                values = groups[key]
                workers = int(key[1])
                children = int(key[2]) if key[2].isdigit() else 0
                entries.append({
                    "arm": key[0],
                    "label": shape_label(key[0], workers, children),
                    "shape": shape,
                    "processes": count,
                    "median": statistics.median(values),
                    "min": min(values),
                    "max": max(values),
                })

    return entries


def shape_label(arm: str, workers: int, children: int) -> str:
    """What one arrangement is called on the chart and in the table.

    Named by the arm rather than by its shape, because two arms can reach the same
    process count by the same shape and the reader needs to know which bar is
    which — `volucer-worker` and `volucer-unix` are both "one boot per process" and
    are not the same deployment.
    """
    if arm == "volucer-attach":
        slots = f"{workers} slot{'s' if workers > 1 else ''}"
        return f"attach — {slots}, forked"
    if arm in PREFORK_ARMS:
        slots = f"{workers} slot{'s' if workers > 1 else ''}"
        name = "prefork + cache" if arm == "volucer-prefork-cache" else "prefork"
        return f"{name} — {slots} × {children} children"
    if arm == "volucer-worker":
        return "worker — spawned, pipe"
    if arm == "volucer-unix":
        return "unix — spawned, socket"
    if arm == "volucer-fastcgi":
        return "fastcgi — one per slot"
    return f"{arm} — spawned"


def memory_side_label(arm: str) -> str:
    """The legend name of one arm on the memory chart: which arm, which boot model."""
    shape = BOOT_SHAPES.get(arm, ONE_BOOT_PER_PROCESS)
    server, model = SERVER_ARMS.get(arm, (arm, ""))
    if arm == "volucer-attach":
        name = "volucer attach"
    elif arm == "volucer-worker":
        name = "volucer worker"
    elif arm == "volucer-prefork":
        name = "volucer spawn_cgi"
    elif arm == "volucer-fastcgi":
        name = "volucer fastcgi"
    elif arm == "volucer-unix":
        name = "volucer unix"
    else:
        name = server
    if shape == ONE_BOOT_FORKED:
        return f"{name} — one boot, forked"
    return f"{name} — one boot per process"


def configuration_at_process_count(rows: list[dict], arm: str, procs: int,
                                   conc: int, mode: str | None = None,
                                   threads: str | None = None) -> dict:
    """The configuration of one arm that serves with exactly ``procs`` processes.

    The comparison on the servers page is only fair between arms that serve
    with the same number of PHP processes, because that is what the host pays
    for. `volucer-fastcgi` serves with one process per slot, so its process
    count is its worker count; `volucer-prefork` serves with `children`
    processes behind each socket, so its count is the product; and `fpm` runs
    one child per worker. They are different expressions of the same idea, and
    this function is the one place that knows the difference.

    Where an arm has more than one configuration at the same process count —
    `1 slot x 16 children` and `4 slots x 4 children` both serve 16 — the one
    with the higher throughput is returned. That is the configuration an
    operator would choose, and choosing the *worst* of them would understate
    the arm for no reason.

    A configuration with no successful repeat is skipped rather than counted
    as zero.
    """
    best: dict = {"rps": None, "workers": None, "children": ""}

    configs: set[tuple[str, str]] = set()
    for row in rows:
        if row.get("arm") != arm or row.get("conc") != str(conc):
            continue
        if mode is not None and row.get("opcache") != mode:
            continue
        if threads is not None and row.get("threads") != threads:
            continue
        configs.add((row.get("workers", ""), (row.get("children") or "").strip()))

    for worker, children in configs:
        count = php_process_count(
            arm,
            int(worker) if worker.isdigit() else 0,
            int(children) if children.isdigit() else 0,
        )
        if count != procs:
            continue
        key = {"arm": arm, "workers": worker, "conc": str(conc)}
        if mode is not None:
            key["opcache"] = mode
        if threads is not None:
            key["threads"] = threads
        if children:
            key["children"] = children
        rps = cell_median(rows, key, "rps")
        if rps is None:
            continue
        if best["rps"] is None or rps > best["rps"]:
            best = {
                "rps": rps,
                "workers": int(worker) if worker.isdigit() else worker,
                "children": children,
            }
    return best


def parse_latency(value: str) -> float | None:
    """A wrk latency in milliseconds.

    wrk writes ``689.00us``, ``1.40ms`` or ``1.10s``. They are compared across
    arms, so everything is normalised to milliseconds: a raw float would make
    ``1.40ms`` and ``689us`` look like 1.4 and 689 of the same thing, which is
    a 1000x error in the direction of whichever arm happened to land either
    side of the unit boundary.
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
    try:
        return float(text)
    except ValueError:
        return None


def threads_for(rows: list[dict], conc: int | str) -> str:
    """The client thread count the run used at this concurrency level.

    The thread count is a property of the CELL, not of the run: `wrk` refuses
    `-c` below `-t`, so the harness clamps the thread count to the concurrency
    level whenever the level is below the requested one. A run that measured
    c=8 therefore has c=8 rows at `-t8` and c=16/32/64 rows at `-t12`.

    So the thread count to use is resolved PER CONCURRENCY LEVEL, not once for
    the whole run. Resolving it once - which is what the report did before -
    finds no single count that covers every row, falls back to "the most
    common", and then every row whose thread count differs is invisible: the
    c=8 cells were measured, and the page printed none of them. A level that
    is missing from the page because of a bookkeeping detail in the report is
    indistinguishable from a level that was never measured, and the second is
    a claim while the first is a bug.
    """
    level = str(conc)
    candidates = {r.get("threads", "") for r in rows if r.get("conc") == level}
    if not candidates:
        return ""
    # The most common one at this level. A level measured once per
    # configuration has exactly one; a level measured twice (the `-t$conc` and
    # the fixed `-t12` convention) has two, and the fixed one is the
    # comparable one - the same reason the run-wide fallback preferred it.
    fixed = [c for c in candidates
             if sum(1 for r in rows if r.get("threads") == c) == len(rows)]
    if fixed:
        return sorted(fixed, key=lambda v: int(v) if v.isdigit() else 0)[-1]
    return max(candidates,
               key=lambda v: sum(1 for r in rows if r.get("threads") == v))


def by_round(rows: list[dict], key: dict, field: str = "rps") -> dict[str, float]:
    """The value of one field for one configuration, keyed by the round.

    The round is the unit of simultaneity in an interleaved run: both arms
    were measured once per round, so a round holds a ratio of the two taken
    under the same conditions rather than tens of minutes apart.

    A row whose value cannot be read is dropped rather than counted as zero,
    and a configuration that was measured in no round at all is an empty
    mapping.
    """
    found: dict[str, float] = {}
    for row in rows:
        if any(row.get(name) != value for name, value in key.items()):
            continue
        raw = row.get(field, "")
        if raw in ("", "FAIL", "?"):
            continue
        try:
            found[row.get("round", "")] = float(raw)
        except (TypeError, ValueError):
            continue
    return found


def round_paired_ratios(rows: list[dict], key_a: dict, key_b: dict,
                         field: str = "rps") -> list[float]:
    """The ratios of one field between two configurations, paired by round.

    Each configuration is measured once per round, and the rounds are
    interleaved across the arms — so a round is the smallest unit in which
    two arms were measured under the same conditions, minutes apart rather
    than tens of minutes apart.

    Pairing by round is what makes a range worth drawing. A host that drifts
    over the run moves *every* arm in the same direction within a round, so
    the ratio inside a round is far steadier than either arm's own spread.
    The alternative — a range from one arm's minimum to its maximum — charges
    the whole of the host's drift to one arm, and produces a whisker that is
    wide for the wrong reason.

    A configuration with no successful repeat contributes nothing rather than
    a zero, and a round in which only one of the two was measured is not
    paired at all: there is no ratio in it.
    """
    values_a = by_round(rows, key_a, field)
    values_b = by_round(rows, key_b, field)
    if not values_a or not values_b:
        return []

    ratios: list[float] = []
    for round_id in sorted(set(values_a) & set(values_b)):
        denominator = values_b[round_id]
        if denominator <= 0:
            continue
        ratios.append(values_a[round_id] / denominator)
    return ratios


def ratio_with_spread(rows: list[dict], key_a: dict, key_b: dict,
                      field: str = "rps") -> dict:
    """A ratio of two configurations, with the spread of the paired rounds.

    The centre is the ratio of the two medians — the same number the table
    beside the chart prints, so a reader can check the arithmetic. The low and
    high are the extremes of the round-paired ratios.

    The whisker is widened to contain the centre. A whisker that did not
    contain the dot would be a chart contradicting its own table, and the
    honest response to that is to widen the whisker, not to move the dot. On
    the committed data the widening never fires, and the test suite pins
    that: the whisker is the measurement, and the dot is the summary of it.
    """
    centre = cell_median(rows, key_a, field)
    baseline = cell_median(rows, key_b, field)
    if centre is None or baseline is None or baseline <= 0:
        return {"centre": None, "low": None, "high": None, "rounds": 0}

    ratio = centre / baseline
    paired = round_paired_ratios(rows, key_a, key_b, field)
    if not paired:
        return {"centre": ratio, "low": ratio, "high": ratio, "rounds": 0}

    low = min(min(paired), ratio)
    high = max(max(paired), ratio)
    return {"centre": ratio, "low": low, "high": high, "rounds": len(paired)}



# --------------------------------------------------------------------------
# View: benchmarks — the one page: the servers side by side, and their cost
# --------------------------------------------------------------------------

def view_benchmarks(out_dir: Path) -> dict:
    """The whole benchmark: the servers side by side, and what they cost.

    One page, one run, one data source.

    The run is the one `results/benchmarks.tsv` declares for this destination,
    and every figure on the page comes from it: every arm, at every serving
    process count it measured, at every load level it measured, in one
    interleaved pass over one host. Every ratio the page prints is therefore a
    ratio between two measurements made the same way, in the same round, on the
    same host — which is the property the page's factor column depends on, and
    the reason the page reads from one run alone rather than pooling runs
    measured on different hosts.

    The page has two parts. The first is the comparison: the servers, side by
    side, at the number of PHP processes each of them is given. The second is
    the cost: the resident memory of the same deployments, because throughput
    alone is half the answer to "which server should I run".

    A run that measured several pages gets one of these sections per page. The
    figures here are pooled by configuration, which is only meaningful within a
    single page — four pages sharing a configuration key describe four different
    amounts of work, and their median describes none of them.
    """
    svg_dir = out_dir / "svg" / "benchmarks"
    svg_dir.mkdir(parents=True, exist_ok=True)

    directory = manifest_entry("docs", MATRIX_DIRS["servers"], "/items")["run"]
    declared = manifest_entry("docs", MATRIX_DIRS["servers"], "/items")["endpoints"]
    all_rows = matrix_all_rows(directory)
    if not all_rows:
        return {"pages": 0, "files": []}

    # A run may have measured one page or several. This page pools every figure over
    # rows sharing `arm/workers/opcache/conc/threads`, so it must be built one page at
    # a time: pooling four pages would satisfy that key for four different amounts of
    # work, and the median would describe none of them. So the page is a section per
    # page, each from its own rows — the same rule `matrix_rows()` enforces by
    # refusing to hand out pooled rows from a multi-endpoint run.
    endpoints = [e for e in (declared or "").split(",") if e.strip()]
    if not endpoints:
        endpoints = endpoints_of_run(directory) or ["/items"]

    meta = load_meta(directory)
    # The conditions every chart was measured under: the host, the kernel and
    # the method. The builds are a line of their own, because they differ per
    # chart - a chart of two servers must not name a third.
    stamp = meta_stamp(meta)

    files: list[str] = []
    lines: list[str] = []
    settings = _settings_prose(meta)
    if settings:
        lines.append(settings)
        lines.append("")
    for index, endpoint in enumerate(endpoints):
        rows = _rows_for_endpoint(all_rows, endpoint)
        if not rows:
            continue
        section = _benchmarks_section(
            rows, endpoint, meta, stamp, svg_dir, files,
            first=index == 0, directory=directory,
        )
        if section:
            lines.extend(section)

    if not lines:
        return {"pages": 0, "files": []}

    # --- What was measured: the versions, in one place. ---
    #
    # The charts carry a one-line stamp for the same reason. This is the long
    # form, and it is last on the page because it is the answer to "what do
    # I have to install to get these numbers" rather than part of the
    # comparison itself.
    lines.extend(view_versions(meta))

    return {"pages": 1, "files": files, "body": "\n".join(lines)}


def _benchmarks_section(rows: list[dict], endpoint: str, meta: dict, stamp: str,
                        svg_dir: Path, files: list[str], first: bool,
                        directory: str) -> list[str]:
    """One page's comparison, as the lines of the published report.

    Split out of `view_benchmarks()` so that a run which measured several pages
    produces a section per page rather than one pooled section. Everything here
    already keys on `arm/workers/opcache/conc`, which is only meaningful within one
    page — a figure pooled across pages describes no page at all.

    The name in the heading, the chart titles and the chart filenames is the route
    the rows are *published* under, which is not always the one the run recorded
    (`published_path()` says why). `rows` has already been selected with it, so
    naming it here is what keeps the label and the numbers in agreement.
    """
    lines: list[str] = []

    endpoint = published_path(endpoint, recorded_paths(rows))

    arms = [arm for arm in COMPARISON_ARMS
            if any(r.get("arm") == arm for r in rows)]
    if not arms:
        return []

    # The opcache axis. A run with both modes compares them; a run with one
    # mode has no axis to compare, and printing an empty table of both would
    # read like a failed measurement.
    modes = sorted({r.get("opcache", "") for r in rows})
    opcache_modes = modes if len(modes) > 1 else [modes[0]] if modes else ["on"]
    # The heading names an axis only when the run compared both values. A
    # single-mode run states its configuration once in the page's settings
    # paragraph, and repeating "OPcache on" above every route's charts names
    # nothing that is not already true of the whole page.
    compare_modes = len(opcache_modes) > 1

    concurrencies = sorted({int(r["conc"]) for r in rows if r.get("conc", "").isdigit()})

    # The serving-process count each arm was measured at.
    #
    # `spawn_cgi` with `children` puts several processes behind one listening
    # socket, so its process count is not its worker count. Fixing the
    # serving-process count is what makes two rows comparable, and the
    # function that knows the difference is `php_process_count`.
    def tiers_of(arm: str) -> list[int]:
        found: set[int] = set()
        for row in rows:
            if row.get("arm") != arm:
                continue
            workers = row.get("workers", "")
            children = (row.get("children") or "").strip()
            if not workers.isdigit():
                continue
            count = php_process_count(
                arm, int(workers), int(children) if children.isdigit() else 0)
            if count > 0:
                found.add(count)
        return sorted(found)

    # The process tiers the page publishes. See `PUBLISHED_TIERS` for what each
    # one says about the comparison; a tier the run did not measure is dropped
    # rather than printed empty.
    published_tiers = [tier for tier in PUBLISHED_TIERS
                       if any(tier in tiers_of(arm) for arm in arms)]
    if not published_tiers:
        return []

    # The heading names the competition as well as the route, because a reader
    # arriving from a chart title or a switch tab is looking for the name they saw
    # there. The route stays because the competition name is shared by the two
    # identity-map variants.
    slug = competition(endpoint).get("slug", "")
    label = competition(endpoint).get("label", "")
    named = f"{slug} — {label}" if slug and label else endpoint
    lines.append(f"## {named} — `GET {endpoint}`")
    lines.append("")

    # What the route makes the server do, from the shared registry. The heading
    # names the competition and the route; neither says what the request is, and
    # a reader who has just been given two routes called "HTML Items" cannot tell
    # from their names what the difference is. The note is one sentence from
    # `results/competitions.tsv`, which is also what the landing page prints
    # beside the same route, so the two pages describe one measurement the same
    # way instead of each doing it in its own words.
    summary = endpoint_summary(endpoint)
    if summary:
        lines.append(summary)
        lines.append("")

    # What the run is, stated before the numbers rather than after them.
    lines.append(
        "Measurements were interleaved across server arms, sizing numbers, and "
        "load levels on the same host. The order rotated between rounds to "
        "reduce ordering effects. **PHP procs** is how many PHP processes serve "
        "requests, and it provides a resource-use context for each result."
    )
    lines.append("")
    lines.append(
        "With `spawn_cgi` and `children`, multiple PHP processes serve through "
        "one slot. The sizing column makes this configuration comparable with "
        "other arms that use one process per slot."
    )
    lines.append("")
    lines.append(
        "One row's number is not a process count: FrankenPHP runs a single OS "
        "process, so its value is how many worker *threads* that process starts. "
        "The row names its own unit. The two are compared because both are what "
        "the host pays for."
    )
    lines.append("")

    # How to read the charts, stated once, because a chart that needs a
    # paragraph in the reader's head to be read is a chart that will be
    # misread. These paragraphs explain the ENCODING only: which mark is which
    # number, and what a range on a bar means. No figure from this run appears
    # in them, so a re-measurement cannot leave a sentence behind claiming the
    # previous run's result.
    lines.append(
        "Each chart shows request rate in requests per second, with bars that "
        "start at zero for direct visual comparison."
    )
    lines.append("")
    lines.append(
        "The label on each bar is its throughput factor relative to the fastest "
        "server in that chart. The dashed line marks that reference. For example, "
        "`x2.5` means the server handled about 1/2.5 of the reference's requests "
        "per second. The reference can differ between charts."
    )
    lines.append("")
    lines.append(
        "The range is the spread of the comparison: the minimum and maximum of "
        "the round-paired throughput ratios, converted back to requests per "
        "second. Pairing measurements from the same round helps account for host "
        "variation during the run; the range describes the comparison rather "
        "than either server alone."
    )
    lines.append("")
    lines.append(
        "If a factor range includes 1.0, the measured range includes equal "
        "throughput. The table marks that result **tie** to distinguish it from "
        "a comparison whose observed range stays above or below 1.0."
    )
    lines.append("")

    for mode in opcache_modes:
        mode_title = ("OPcache on" if mode == "on"
                      else "OPcache off" if mode == "off"
                      else f"OPcache {mode}")
        if compare_modes:
            lines.append(f"### {mode_title}")
            lines.append("")

        for conc in concurrencies:
            threads = threads_for(rows, conc)

            # The rows of this chart: one per (arm, process tier) that was
            # measured at this concurrency.
            #
            # An arm can be measured at more than one process count, and the
            # process count is what the rows are compared on, so a row is an
            # (arm, tier) pair and not an arm.
            entries: list[dict] = []
            for arm in arms:
                for tier in published_tiers:
                    if tier not in tiers_of(arm):
                        continue
                    best = configuration_at_process_count(
                        rows, arm, tier, conc, mode=mode, threads=threads)
                    if best["rps"] is None:
                        continue
                    entries.append({"arm": arm, "tier": tier, "best": best})

            if len(entries) < 2:
                continue

            # The baseline: the fastest row in the chart.
            #
            # The baseline is the **fastest row**, not a fixed arm. A fixed
            # reference would put a label on every bar that means something
            # different in every chart, and the reader would have to look it
            # up. The fastest server in the group is the natural yardstick:
            # it is 1.0x, and every other bar is labelled with its share of it.
            #
            # It is found from the data, per concurrency. It is not assumed to
            # be the same arm at every load, because it is not: a cold
            # deployment overtakes a warm one as the host saturates, and a
            # chart that kept naming the same baseline would be claiming a
            # winner the measurement does not have.
            reference = max(entries, key=lambda e: e["best"]["rps"])
            reference_best = reference["best"]
            reference_key = {
                "arm": reference["arm"],
                "workers": str(reference_best["workers"]),
                "opcache": mode,
                "conc": str(conc),
                "threads": threads,
            }
            if reference_best["children"]:
                reference_key["children"] = reference_best["children"]

            chart_rows: list[dict] = []
            ratios: dict[tuple[str, int], dict] = {}

            for entry in entries:
                arm = entry["arm"]
                tier = entry["tier"]
                best = entry["best"]
                server, model = SERVER_ARMS[arm]
                short = SHORT_MODELS.get(arm, model)

                # The chart's left-hand column has room for a name and a
                # model, not a sentence. The model carries the sizing number
                # here, because the chart has no column for it and two rows of
                # the same arm at different sizes would otherwise be two
                # identical labels.
                #
                # The noun comes from the arm: FrankenPHP's `num` is worker
                # threads, so `8 procs` would name a server nobody can run. The
                # other arms keep the short word, because a column of "8
                # processes" would be wider than the names beside it.
                chart_model = (f"{short} · {tier} procs"
                               if proc_unit(arm) == "processes"
                               else f"{short} · {tier} {proc_unit(arm)}")

                row = {
                    "name": chart_label(arm),
                    "model": chart_model,
                    "color": SERVER_COLORS.get(arm, "#94a3b8"),
                    "rps": best["rps"],
                    "low": None,
                    "high": None,
                    "factor": None,
                    "reference": entry is reference,
                }

                key = {"arm": arm, "workers": str(best["workers"]),
                       "opcache": mode, "conc": str(conc), "threads": threads}
                if best["children"]:
                    key["children"] = best["children"]

                if entry is reference:
                    # The baseline against itself is 1.0 by definition, and it
                    # has no range: it is the yardstick, and a yardstick with a
                    # range on it is not a yardstick.
                    spread = {"centre": 1.0, "low": 1.0, "high": 1.0,
                              "rounds": 0}
                else:
                    # How many times slower this row is than the baseline: the
                    # baseline divided by the row. It is the reciprocal of the
                    # share, because "twice as slow" is how a reader thinks
                    # about the result - and the same number describes a
                    # comparison of times rather than rates.
                    spread = ratio_with_spread(rows, reference_key, key)
                ratios[(arm, tier)] = spread

                row["factor"] = spread["centre"]
                if spread["low"] is not None and spread["high"] is not None:
                    # The range in requests per second: the reference's rate
                    # divided by the factor, and by the factor's extremes. The
                    # row's own rate sits inside it, because the factor is
                    # measured from it.
                    row["low"] = reference_best["rps"] / spread["high"]
                    row["high"] = reference_best["rps"] / spread["low"]

                chart_rows.append(row)

            slug = _docs_slug(endpoint)
            chart = f"benchmarks-{slug}-{mode}-c{conc}.svg"
            chart_title = f"GET {endpoint} at c={conc}"
            if compare_modes:
                chart_title = f"GET {endpoint} — {mode_title} at c={conc}"

            write(svg_dir / chart, throughput_dots(
                rows=chart_rows,
                title=chart_title,
                note="Bars show requests per second. The label is the "
                     "throughput factor relative to the fastest server, marked "
                     "by the dashed line. Each range is the spread of the "
                     "comparison — the round-paired ratios, converted back to "
                     "requests per second — not the spread of the server alone; "
                     "a range that crosses the dashed line means the two could "
                     "not be told apart in this run.",
                stamp=stamp,
                versions=versions_line(meta, [entry["arm"] for entry in entries]),
            ))
            files.append(chart)

            alt = f"{mode_title} at c={conc}" if compare_modes else f"GET {endpoint} at c={conc}"
            lines.append(f"![{alt}]({chart_link(svg_dir, chart)})")

            # The table belongs to the highest concurrency the run was
            # measured at, which is the load the comparison is about: the
            # numbers above are the ones the table prints, and a table that
            # reported a different concurrency's numbers would contradict the
            # chart above it.
            if conc != concurrencies[-1]:
                continue

            lines.append("")
            lines.append(
                "The **factor** compares each row with the fastest server in "
                "the table (`x1.0`). A factor of `x2.5` means about 40% of the "
                "reference throughput. The range shows the round-paired "
                "comparison; **tie** marks a range that includes 1.0."
            )
            lines.append("")
            # The header says "procs" because every arm but FrankenPHP counts
            # processes; the one that counts threads says so in its own row. A
            # header that hedged for every row would make the exception harder to
            # spot, not easier.
            lines.append("| server | model | PHP procs | rps | p50 | p99 | factor (range) |")
            lines.append("|---|---|---:|---:|---:|---:|---:|")
            # The rows are ordered by throughput, fastest first - the same
            # order as the chart above them. A table whose rows are in a
            # different order from the chart beside it is a table the reader
            # has to re-sort in their head.
            for entry in sorted(entries, key=lambda e: -(e["best"]["rps"] or 0.0)):
                arm = entry["arm"]
                tier = entry["tier"]
                best = entry["best"]
                rps = best["rps"]
                server, model = SERVER_ARMS[arm]
                key = {"arm": arm, "workers": str(best["workers"]),
                       "opcache": mode, "conc": str(conc), "threads": threads}
                if best["children"]:
                    key["children"] = best["children"]
                p50 = cell_median(rows, key, "p50", parse_latency)
                p99 = cell_median(rows, key, "p99", parse_latency)
                spread = ratios[(arm, tier)]
                if entry is reference or not spread.get("centre"):
                    # The reference is 1.0 by definition. It is printed
                    # rather than left blank, because a blank cell in this
                    # column would read as "not measured" — and it is the one
                    # cell in the column that was measured beyond doubt.
                    factor = "x1.0"
                else:
                    factor = f"x{spread['centre']:.1f}"
                    # The range is printed beside the factor because the
                    # chart beside the table draws it, and a chart that shows
                    # a number the table does not is a number the reader has
                    # to trust rather than check. It is the range of the
                    # round-paired ratios - the spread of the comparison, not
                    # the spread of the server.
                    #
                    # Two decimals, while the factor itself has one. The
                    # factor is read as a scale - x1.1, x2.5 - and one decimal
                    # is enough for that. The range is read as evidence, and
                    # one decimal would round a range of 0.99 to 1.01 into
                    # "1.0 - 1.0": a range that visibly does not cross 1.0
                    # beside a row marked **tie**, which is exactly the
                    # contradiction the range exists to prevent.
                    low = spread.get("low")
                    high = spread.get("high")
                    if low is not None and high is not None:
                        factor += f" ({low:.2f}–{high:.2f})"
                    # A factor whose range reaches across 1.0 is not a
                    # difference - the two servers could not be told apart in
                    # this run. Printing it as a plain factor would claim a
                    # result the measurement does not support, and would
                    # contradict the chart beside it, which says so.
                    if low is not None and high is not None and low <= 1.0 <= high:
                        factor += " — tie"
                lines.append(
                    f"| {server} | {model} | {tier}{_unit_hint(arm)} | "
                    f"**{fmt_number(rps)}** | "
                    f"{fmt_number(p50) if p50 is not None else '-'} ms | "
                    f"{fmt_number(p99) if p99 is not None else '-'} ms | {factor} |"
                )
            lines.append("")

        # The tier story, told once the numbers are on the page.
        lines.extend(tier_notes(rows, arms, published_tiers,
                                modes[0] if modes else "on", concurrencies[-1]))

    # --- The cost: what the same deployments hold in memory. ---
    #
    # The memory section publishes every tier the run measured, which is the same
    # set the throughput comparison publishes. Memory is a cost argument rather than
    # a throughput claim: what a deployment holds while it serves is a fact about the
    # deployment at every size, and the forked pool's advantage grows with the
    # process count — which is the whole argument for it.
    memory = view_memory(rows, meta, stamp, arms, measured_process_counts(rows),
                         svg_dir, files, directory=directory, endpoint=endpoint)
    lines.extend(memory["lines"])
    files.extend(memory["files"])

    return lines


def tier_notes(rows: list[dict], arms: list[str], tiers: list[int],
               mode: str, conc: int | None = None) -> list[str]:
    """The table that reads the process tiers against each other.

    It is a comparison of the same run's cells, paired by the round they were
    measured in: each arm's larger tier against its smaller one. The prose
    around it only says what a column or a ratio means; the numbers stay in the
    cells, so a re-measured run needs no rewritten sentence here.

    ``conc`` is the load this table reads, and it has to be the load the
    throughput table above it printed — a tier story told at a concurrency the
    page does not draw would be a second, unstated experiment. It is passed in
    rather than assumed for that reason; the table used to read a hardcoded
    level, which stopped existing when the run's axes changed.
    """
    notes: list[str] = []
    if conc is None or not tiers:
        return notes
    conc = str(conc)
    threads = threads_for(rows, conc)

    def key_for(arm: str, tier: int, conc: str) -> dict:
        if arm in PREFORK_ARMS:
            return {"arm": arm, "workers": "1", "children": str(tier),
                    "opcache": mode, "conc": conc, "threads": threads}
        return {"arm": arm, "workers": str(tier), "opcache": mode,
                "conc": conc, "threads": threads}

    # What more processes buy, per arm, paired by round.
    #
    # One row per *step* between consecutive published tiers, not one row per
    # arm comparing the smallest tier with the largest. With three tiers a
    # smallest-to-largest row reports a net change and hides the shape: an arm
    # that peaks in the middle is drawn as a single factor that averages a rise
    # and a fall, and a reader cannot see that more processes made it slower.
    # A step row is a step, and a step below 1.0 says so.
    gains: list[str] = []
    for arm in arms:
        if len(tiers) < 2:
            break
        for low_tier, high_tier in zip(tiers, tiers[1:]):
            base_key = key_for(arm, low_tier, conc)
            tier_key = key_for(arm, high_tier, conc)
            base_rps = cell_median(rows, base_key, "rps")
            tier_rps = cell_median(rows, tier_key, "rps")
            if base_rps is None or tier_rps is None:
                continue
            spread = ratio_with_spread(rows, tier_key, base_key)
            if spread["centre"] is None:
                continue
            server, model = SERVER_ARMS[arm]
            factor = f"x{spread['centre']:.2f}"
            if spread["low"] is not None and spread["high"] is not None:
                factor += f" ({spread['low']:.2f}–{spread['high']:.2f})"
                # This table has its own prose telling the reader that "a range
                # including 1.0 means the measured rounds also include equal
                # throughput", so a range that includes it has to say so per row —
                # the same rule the factor table above follows. Compared on the
                # *printed* bounds, because those are what the reader sees: a range
                # printed as `0.98–1.00` crosses 1.0 on the page whether or not the
                # unrounded high sits at 1.0009, and a row that looks like a tie but
                # is not marked as one contradicts its own table's instructions.
                lo, hi = float(f"{spread['low']:.2f}"), float(f"{spread['high']:.2f}")
                if lo <= 1.0 <= hi:
                    factor += " — tie"
            gains.append(
                f"| {server} | {model} | "
                f"{low_tier} → {high_tier}{_unit_hint(arm)} | "
                f"{fmt_number(base_rps)} | {fmt_number(tier_rps)} | {factor} |"
            )

    if gains:
        notes.append(
            "This table compares each arm across each step between consecutive "
            "published sizing numbers, so an arm that peaks in the middle is "
            "visible as a step of its own. Ratios are paired by measurement round. "
            "A ratio above 1.0 indicates higher throughput at the larger number, "
            "and below 1.0 higher throughput at the smaller one; a range "
            "including 1.0 means the measured rounds also include equal throughput."
        )
        notes.append("")
        notes.append(
            "| server | model | step (PHP procs) | rps at smaller | "
            "rps at larger | larger/smaller (range) |"
        )
        notes.append("|---|---|---|---:|---:|---:|")
        notes.extend(gains)
        notes.append("")

    # The tiers the run measured but the throughput comparison stops before,
    # said out loud.
    #
    # A page that stops at the last tier without saying why looks like a page
    # that ran out of measurements. The run measured more than the throughput
    # table prints, the rows are in the repository, and the memory section
    # below publishes every tier - so the omission is a scope decision about
    # the throughput comparison, not a missing measurement. The set is read
    # from the rows rather than from a constant, because a constant would go
    # on claiming an omission after the run had stopped measuring that size.
    measured = set()
    for row in rows:
        workers = row.get("workers", "")
        children = (row.get("children") or "").strip()
        if not workers.isdigit():
            continue
        count = php_process_count(
            row.get("arm", ""), int(workers),
            int(children) if children.isdigit() else 0)
        if count > 0:
            measured.add(count)
    unpublished = sorted(measured - set(tiers))
    if unpublished:
        notes.append(
            f"The {', '.join(str(t) for t in unpublished)}-process tier was "
            "measured but is not included in the throughput comparison. Its "
            "memory measurements are included below."
        )
        notes.append("")

    return notes


def _docs_slug(endpoint: str) -> str:
    """A route as a filename fragment for the documentation charts."""
    return "root" if endpoint == "/" else endpoint.strip("/").replace("/", "-")


def view_memory(rows: list[dict], meta: dict, stamp: str, arms: list[str],
                tiers: list[int], svg_dir: Path, files: list[str],
                directory: str | None = None, endpoint: str = "") -> dict:
    """Report proportional and resident memory for each deployment."""
    lines: list[str] = []
    charts: list[str] = []

    # Memory is recorded once per configuration with path `*`, because a worker's
    # footprint is a property of the deployment rather than of the request. The run
    # to read it from is the one the throughput charts came from, so it is passed in
    # rather than looked up: a section built from one run and costed from another
    # would put numbers from two hosts on one page, and nothing in the output would
    # say so.
    mem_rows = matrix_memory(
        directory or manifest_entry("docs", MATRIX_DIRS["servers"], "/items")["run"])
    post = [r for r in mem_rows if r.get("phase") == "post"]
    if not post:
        return {"lines": lines, "files": charts}

    def samples_of(arm: str, tier: int, field: str) -> list[float]:
        """Every post-run sample of one arm at one process count."""
        key = {"arm": arm, "phase": "post"}
        if arm in PREFORK_ARMS:
            key["workers"] = "1"
            key["children"] = str(tier)
        else:
            key["workers"] = str(tier)
        values: list[float] = []
        for row in post:
            if any(row.get(name) != value for name, value in key.items()):
                continue
            raw = row.get(field, "")
            if raw in ("", "FAIL", "?"):
                continue
            try:
                values.append(float(raw))
            except (TypeError, ValueError):
                continue
        return values

    def memory_of(arm: str, tier: int) -> tuple[float | None, float | None]:
        """The median PSS and RSS of one arm at one process count."""
        pss = median_or_none(samples_of(arm, tier, "pss_mb"))
        rss = median_or_none(samples_of(arm, tier, "rss_mb"))
        return pss, rss

    lines.append("## What it costs in memory")
    lines.append("")
    lines.append(
        "Memory is measured after the run across the full process tree. The "
        "table reports **Proportional set size (PSS)** in MiB. PSS apportions "
        "each shared memory page among the processes that use it, making it "
        "useful for comparing deployments with different process models."
    )
    lines.append("")
    lines.append(
        "RSS is shown in parentheses for reference. Summed across processes, "
        "RSS counts shared pages once for every process that maps them, while "
        "PSS divides their contribution among those processes."
    )
    lines.append("")

    # --- Chart one: the memory of each deployment, as a ranked list. ---
    #
    # One row per deployment at one sizing number, not one bar per series in
    # a group per tier: twenty arms over eight tiers is the same chart a
    # reader can scan only in the table below it. Sorting the rows by PSS
    # makes the chart answer the question it asks — which deployment is
    # cheapest — at a glance, and keeps a row's name beside its own bar.
    chart_rows: list[dict] = []
    present_arms: set[str] = set()
    for arm in arms:
        for tier in tiers:
            samples = samples_of(arm, tier, "pss_mb")
            pss = median_or_none(samples)
            if pss is None:
                continue
            present_arms.add(arm)
            server, model = SERVER_ARMS[arm]
            short = SHORT_MODELS.get(arm, model)
            unit = "procs" if proc_unit(arm) == "processes" else proc_unit(arm)
            chart_rows.append({
                "name": chart_label(arm),
                "model": f"{short} · {tier} {unit}",
                "color": SERVER_COLORS.get(arm, "#94a3b8"),
                "rps": pss,
                "low": min(samples),
                "high": max(samples),
                "factor": None,
                "reference": False,
            })

    if chart_rows:
        smallest = min(row["rps"] for row in chart_rows)
        for row in chart_rows:
            row["factor"] = row["rps"] / smallest
            row["reference"] = row["rps"] == smallest

        # The chart is named after the page it is about, because a run that measured
        # several pages draws one of these per section and they would otherwise
        # overwrite one another — leaving one page's memory figure linked from every
        # page's section.
        chart = f"benchmarks-memory-{_docs_slug(endpoint)}.svg"
        write(svg_dir / chart, throughput_dots(
            rows=chart_rows,
            title="Proportional memory of each deployment, whole process tree",
            note="Proportional set size (PSS) of every process the arm started, "
                 "after the run: the server front, its PHP workers (or threads) "
                 "and any supervisor or child they fork. A composite arm counts "
                 "both sides — nginx or Volucer in front of its Swoole origin. "
                 "Each shared page is divided by the number of processes that map "
                 "it, so a page the children inherit counts once; kernel page "
                 "cache for disk files is not counted. Bars show the median PSS "
                 "of each deployment at one sizing number, smallest first; lower "
                 "is better. The label is the factor relative to the smallest "
                 "deployment, marked by the dashed line. Each range is the "
                 "minimum and maximum sample of that cell.",
            unit="MiB",
            stamp=stamp,
            versions=versions_line(meta, sorted(present_arms)),
            ascending=True,
            value_format=lambda value: f"{value:,.1f}",
        ))
        charts.append(chart)
        lines.append(f"![Proportional memory of each deployment, whole process tree]({chart_link(svg_dir, chart)})")
        lines.append("")
        lines.append("| server | model | " + " | ".join(
            f"{tier} procs" for tier in tiers) + " |")
        lines.append("|---|---|" + "---:|" * len(tiers))
        for arm in arms:
            if arm not in present_arms:
                continue
            server, model = SERVER_ARMS[arm]
            cells: list[str] = []
            for tier in tiers:
                pss, rss = memory_of(arm, tier)
                if pss is None:
                    cells.append("-")
                    continue
                if rss is None:
                    cells.append(f"{pss:.1f}")
                    continue
                cells.append(f"{pss:.1f} ({rss:,.0f})")
            if proc_unit(arm) != "processes":
                model = f"{model}, {proc_unit(arm)}"
            lines.append(f"| {server} | {model} | " + " | ".join(cells) + " |")
        lines.append("")
        lines.append(
            "Each value is PSS in MiB; RSS in MiB is shown in parentheses."
        )
        lines.append("")

    # --- Chart two: the same PHP processes, arranged two ways. ---
    #
    # The `children` key exists to answer one question: for the same number of
    # PHP processes, is a pool that forked one boot cheaper than one that booted
    # per process? The comparison has to hold the process count equal, or it is
    # comparing two different amounts of server.
    #
    # The chart draws one pair — the warm `worker` against `attach` — because two
    # bars per process count is what a grouped chart can say, and that pair is the
    # one where the fork is the only difference: same server, same protocol, same
    # application. The table below it carries every arm the run measured, so the
    # narrow chart does not hide the rest.
    same_processes = same_process_count_comparison(post)

    # The chart draws the first pair in `PREFERRED_MEMORY_PAIRS` the run
    # actually measured; a grid that dropped both warm `worker` and `unix`
    # shapes has no boot-model pair and draws no chart.
    chart_pair: list[dict] = []
    chart_members: tuple[str, str] = PREFERRED_MEMORY_PAIRS[0]
    for pair in PREFERRED_MEMORY_PAIRS:
        candidate = same_process_count_comparison(post, pair=pair)
        if candidate:
            chart_pair = candidate
            chart_members = pair
            break

    # The pairs the table compares, each one a question a reader can act on.
    #
    # A forked arm means very little on its own: the saving depends on what it is
    # forked *from*. So every row names both sides, and a pair whose second arm the
    # run did not measure is dropped rather than shown with a gap — the same rule
    # `matrix-report.py` applies to its shape pairs.
    measured_arms = {e["arm"] for e in same_processes}
    MEMORY_PAIRS = [
        ("warm pool: worker → attach", "volucer-worker", "volucer-attach"),
        ("warm pool: unix → attach", "volucer-unix", "volucer-attach"),
        ("cold pool: fastcgi → prefork", "volucer-fastcgi", "volucer-prefork"),
    ]
    memory_pair_rows = [(name, s, f) for name, s, f in MEMORY_PAIRS
                        if s in measured_arms and f in measured_arms]

    by_arm_count = {(e["arm"], e["processes"]): e for e in same_processes}

    if len(same_processes) >= 2:
        by_count: dict[int, list[dict]] = defaultdict(list)
        for entry in chart_pair:
            by_count[entry["processes"]].append(entry)

        counts = [tier for tier in tiers if tier in by_count]
        if counts:
            spawned_side: list[float | None] = []
            forked_side: list[float | None] = []
            for tier in counts:
                entries = by_count[tier]
                spawn = next((e for e in entries if e["shape"] == ONE_BOOT_PER_PROCESS), None)
                fork = next((e for e in entries if e["shape"] == ONE_BOOT_FORKED), None)
                spawned_side.append(spawn["median"] if spawn else None)
                forked_side.append(fork["median"] if fork else None)

            if any(v is not None for v in spawned_side) and any(v is not None for v in forked_side):
                chart = f"benchmarks-memory-same-processes-{_docs_slug(endpoint)}.svg"
                spawned_label = "one boot per process"
                forked_label = "one boot, forked"
                write(svg_dir / chart, grouped_bars(
                    categories=[f"{tier} processes" for tier in counts],
                    series={spawned_label: spawned_side, forked_label: forked_side},
                    colors={spawned_label: "#2563eb", forked_label: "#2F87F9"},
                    labels={
                        spawned_label: memory_side_label(chart_members[0]),
                        forked_label: memory_side_label(chart_members[1]),
                    },
                    title="The same PHP processes, arranged two ways",
                    value_suffix="MiB",
                    note="Proportional set size of the whole process tree, after "
                         "the run: each shared page is divided by the number of "
                         "processes that map it, so a page the children share "
                         "counts once. The same number of PHP processes serving "
                         "the same requests: once booted per process, once forked "
                         "from a single boot.",
                    stamp=stamp,
                    # Only the two arms on this card are named: a version line that
                    # listed RoadRunner under a chart of one server's shapes would
                    # describe a chart that is not the one on the card.
                    versions=versions_line(meta, list(chart_members)),
                    height=340,
                ))
                charts.append(chart)
                lines.append("### The same PHP processes, arranged two ways")
                lines.append("")
                lines.append(
                    "This comparison holds the number of serving PHP processes "
                    "constant and changes only how each process came to exist: one "
                    "boot per process, or one boot forked into every process."
                )
                lines.append("")
                lines.append(
                    f"![The same PHP processes, arranged two ways]({chart_link(svg_dir, chart)})"
                )
                lines.append("")
                lines.append("| pair | PHP processes | booted per process | forked | forked vs booted |")
                lines.append("|---|---:|---:|---:|---:|")
                for name, spawned_arm, forked_arm in memory_pair_rows:
                    for count in sorted({e["processes"] for e in same_processes}):
                        base = by_arm_count.get((spawned_arm, count))
                        fork = by_arm_count.get((forked_arm, count))
                        if base is None or fork is None:
                            continue
                        ratio = base["median"] / fork["median"]
                        if ratio >= 1:
                            verdict = f"**{ratio:.1f}× less**"
                        else:
                            verdict = f"{1 / ratio:.1f}× more"
                        label = name if count == sorted(
                            {e["processes"] for e in same_processes})[0] else ""
                        lines.append(
                            f"| {label} | {count} | {base['median']:.1f} | "
                            f"**{fork['median']:.1f}** | {verdict} |"
                        )
                lines.append("")
                lines.append(
                    "Both columns are PSS in MiB for the same number of serving PHP "
                    "processes. The **forked vs booted** value is the booted median "
                    "divided by the forked one, so `more` means forking *cost* memory "
                    "at that count rather than saving it."
                )
                lines.append("")
                lines.append(
                    "Forked children share memory pages inherited from their master, "
                    "and PSS accounts for that sharing — which is why two "
                    "arrangements with the same number of serving processes can have "
                    "very different totals. How much it saves is a property of the "
                    "*pair*: it grows with the process count above, because the boot "
                    "each booted process pays is a fixed cost and the forked pool pays "
                    "it once no matter how many children it has."
                )
                lines.append("")
                # The transport-controlled row is what makes the warm pair
                # single-variable in the way that matters, and it is a row rather than
                # a sentence: figures in prose are the copy that goes stale, so the
                # paragraph names the comparison and the table carries the numbers.
                if ("volucer-unix", 32) in by_arm_count and ("volucer-attach", 32) in by_arm_count:
                    lines.append(
                        "`worker` and `attach` differ in transport as well as in boot "
                        "model — a pipe against a socket — so the warm pair is not "
                        "single-variable by construction. It does not need to be, "
                        "because the transport's own contribution is measured beside "
                        "it: `unix` is the same server as `worker` over a socket, so "
                        "the gap between those two rows is the transport's share of the "
                        "footprint and the gap from `unix` to `attach` is the boot "
                        "model's. Read together, they are why the wire is not the "
                        "explanation — the second gap is larger than the first at every "
                        "process count."
                    )
                    lines.append("")

    return {"lines": lines, "files": charts}


# The largest process count the product page draws.
#
# The landing page follows the same ceiling as the published report, which also
# keeps a bar from being drawn at a size the page's own report does not compare.
# On the 0.10.0-rc.2 grid that ceiling is the report's largest published tier
# (64): `volucer-attach` is still fastest there, and the cache and Swoole arms
# peak at 12–32, well under it.
HOMEPAGE_MAX_PROCESSES = 64

# The pages the product page draws, when `results/benchmarks.tsv` does not say.
#
# Four routes, because one route answers a smaller question than a landing page is
# asking. `/echo` is the server with nothing left to do — a constant handler through
# the full HTTP path — so it is the floor a deployment model is judged against, and
# the least confounded way to compare servers. But a floor is flattering to whoever
# wins it: on `/echo` the gap to the next server is wider than it is once the request
# touches a database, because a warm worker's advantage is partly spent on work
# everybody has to do.
#
# `/` is the step between them, and it is the one the page was missing. It is the
# same HTTP path with one template rendered and no database, so it is the first route
# where the framework itself does anything, and reading it directly after `/echo` is
# what separates the cost of the HTTP path from the cost of building a page. It is
# also the route where the ranking changes most: a server that keeps up on a constant
# handler can fall to a third of the reference once it has a page to build, and a page
# that jumped straight from `/echo` to a query would attribute that to the database.
#
# `/api/items-fast` is the same query answered as a JSON API request with no page
# rendered and no rows hydrated, and `/items-fast` is the ORM page rendered by a
# template, so the four together show the ranking rather than one point on it.
#
# The API route is the *fast* one on purpose. It is the route the current grid
# measured (`PUBLISHED_PATH_ALIASES` explains what those rows were), and it is the
# like-for-like partner of `/items-fast`: both draw a page of rows with hydration
# off, so the difference between the two charts is the JSON serialization rather
# than hydration. Drawing the hydrating `/api/items` beside the unhydrated
# `/items-fast` would put two variables between the charts and call it one.
#
# `/items` is deliberately absent: it is `/items-fast` plus the ORM's identity map,
# which is a fact about the framework rather than about the server, and the
# documentation report is where the framework's own cost is the subject.
#
# Each route is drawn once per boot model (`HOMEPAGE_MODELS`) as a throughput chart,
# with the cached arms and the uncached arms as two sections inside it; memory is
# the report's subject and stays off the landing page, where the question is which
# server is fastest in each model rather than what each one held while serving.
#
# The order below is the page's READING order, not numeric: `/echo` is the floor,
# then `/` for the first template, then the JSON route, then the template that reads
# rows. The API route leads the two data tabs because it is the narrower question —
# the same data work with no template — so a reader who abandons the figure after one
# tab abandons it after the one that isolates the data path. The tabs therefore read
# C1, C2, C6, C5. Nothing asserts the slugs are monotonic; what must not happen is a
# reader inferring from the gap that a tab is missing, which is why the caption names
# every route.
#
# This is the same order `DOCS_ROUTE_ORDER` publishes, and deliberately so: the two
# pages are views of one run, and a reader who follows the link from a chart to the
# report should find that chart's route in the place they expect it. A test asserts
# the relationship rather than the literal tuple, so both remain edits in one place.
HOMEPAGE_THROUGHPUT_ENDPOINTS: tuple[str, ...] = ("/echo", "/", "/api/items-fast",
                                                 "/items-fast")

# Where the homepage serves these charts from.
#
# The partial's <img> tags need a URL, and the charts are written to a filesystem
# directory; conflating the two produced a section whose images pointed at a path
# on the machine that generated it. They are separate arguments for that reason.
HOMEPAGE_CHART_URL = "/assets/images/volucer/benchmarks"

# The card the ranked homepage charts are drawn in, in the partial's pixel space.
#
# The homepage's benchmark tiles are full-width stacked figures (one per boot
# model), so the chart gets the whole column rather than half a row: the page's
# `.container-lg` is 1140px wide and a chart drawn at 960 fits inside it at its
# natural size without the browser shrinking its type. A chart of up to ten bars
# with a name and a load line each is tall, not narrow: squeezing it into a
# half-width card would draw the labels at half scale, which is how an earlier
# chart became unreadable beside a caption.
HOMEPAGE_CHART_WIDTH = 960

# The competition each measured route answers, and the words to describe it.
# Read from `results/competitions.tsv`, which both generators share so that the
# landing page and the documentation tables name a route the same way.
COMPETITIONS_PATH = RESULTS / "competitions.tsv"


def load_competitions(path: Path | None = None) -> dict[str, dict[str, str]]:
    """Read `results/competitions.tsv` into `{endpoint: {slug, label, note}}`.

    The identity of a route is data rather than constants because it describes the
    application, not the report: a new route is a row here, and adding one does not
    mean editing two Python files. A missing file yields an empty map, and callers
    fall back to naming the bare route rather than inventing a name.

    `slug` (the `C4` a reader cites) and `label` (the words it stands for) are
    separate columns because prose needs them separately: "C4 — HTML Items (/items)"
    on a tab, "C4" in a cross-reference, and the label alone in a chart title where
    the slug is already there.
    """
    path = path or COMPETITIONS_PATH
    if not path.exists():
        return {}

    fields: dict[str, dict[str, str]] = {}
    seen_slugs: dict[str, str] = {}
    header: list[str] | None = None
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        cells = [cell.strip() for cell in line.split("\t")]
        if header is None:
            header = cells
            continue
        if len(cells) < 4:
            raise SystemExit(
                f"{path}:{number}: expected 'endpoint', 'slug', 'label' and 'note' "
                f"separated by tabs, got {len(cells)} column(s)"
            )
        endpoint, slug = cells[0], cells[1]
        # A duplicate slug would make two routes answer to the same name, and every
        # cross-reference to it would then be ambiguous with nothing to show for it.
        if slug in seen_slugs and seen_slugs[slug] != endpoint:
            raise SystemExit(
                f"{path}:{number}: {slug} is used for both {seen_slugs[slug]} and "
                f"{endpoint}; a slug stays with its route"
            )
        seen_slugs[slug] = endpoint
        fields[endpoint] = {"slug": slug, "label": cells[2], "note": cells[3]}
    return fields


def competition(endpoint: str) -> dict[str, str]:
    """One route's slug, label and note, or empty strings when nothing says."""
    return load_competitions().get(endpoint, {"slug": "", "label": "", "note": ""})


def endpoint_summary(endpoint: str) -> str:
    """One sentence describing an endpoint, or empty if the data does not say."""
    return competition(endpoint).get("note", "")


def endpoint_label(endpoint: str) -> str:
    """The short name a tab can show for an endpoint.

    Falls back to the route path, because a tab has to say *something* and the path
    is at least true. A tab labelled with an invented name is worse than one
    labelled `/items-fast`.
    """
    return competition(endpoint).get("label", "") or endpoint


def endpoint_slug(endpoint: str) -> str:
    """The identifier a reader cites for an endpoint, or empty if unnamed."""
    return competition(endpoint).get("slug", "")


def endpoint_tab(endpoint: str) -> str:
    """The tab caption: the slug and its label, as a reader would say it."""
    slug = endpoint_slug(endpoint)
    label = endpoint_label(endpoint)
    return f"{slug} — {label}" if slug else label


def describe_competition(endpoint: str) -> str:
    """A competition named in running prose, with the route behind it once.

    The route is appended only when the label does not already contain it, so a
    sentence never prints the same thing twice — which is where a duplicated fact is
    most conspicuous.
    """
    tab = endpoint_tab(endpoint)
    return tab if endpoint in tab else f"{tab} ({endpoint})"


def endpoint_chart_name(endpoint: str) -> str:
    """How a chart names one competition: `C4 · HTML Items · /items`.

    The route is named even though the competition is, and it is the *only* thing
    separating two of them: `/items` and `/items-fast` are the same page, query and
    template producing the same result by a slightly different route through the
    ORM, so they share a label and are told apart by slug and route alone.

    The route is not appended twice, though: a label that already carries it would
    otherwise say the same thing on one line, and — measured — overflow the chart's
    title area into the card edge.
    """
    slug = endpoint_slug(endpoint)
    label = endpoint_label(endpoint)
    named = f"{slug} · {label}" if slug else endpoint
    return named if endpoint in named else f"{named} · {endpoint}"


def endpoint_chart_title(endpoint: str, prefix: str, suffix: str = "") -> str:
    """A chart title: what is plotted, and which competition and route it is.

    ``suffix`` names the boot model when a route is drawn more than once, so the
    two charts for one route say which model each of them ranks.
    """
    title = f"{prefix} — {endpoint_chart_name(endpoint)}"
    return f"{title} · {suffix}" if suffix else title

# The product page's bar colours as (light theme, dark theme). The volucer blue is
# the brand's; the other three keep the report's hues, lifted on a dark card.
#
# The volucer bars share one hue in several values: they are the same server, so a
# second family of colour would say they were several competitors. `attach` keeps
# the brand blue because it is the shape that wins, its cached twin takes the
# report's darker blue, and the Swoole-origin pair takes the report's teal — a
# reader who follows the link to the report finds each bar the colour it was on the
# page.
#
# The cached and uncached arm of a pair are drawn in different shades, not the same
# colour. They used to be separate charts, where the pair could share one; now they
# are two sections of one chart, and one colour on two bars would read as one server
# measured twice rather than as an origin and the cache in front of it.
HOMEPAGE_COLOURS = {
    "volucer-attach": ("#2F87F9", "#43BDFA"),
    "volucer-attach-cache": ("#1e40af", "#60a5fa"),
    "volucer-prefork": ("#c2410c", "#fb923c"),
    "volucer-prefork-cache": ("#9a3412", "#fdba74"),
    "swoole-upstream": ("#0891b2", "#22d3ee"),
    "swoole-upstream-cache": ("#155e75", "#67e8f9"),
    "volucer-worker": ("#2563eb", "#60a5fa"),
    "volucer-unix": ("#93c5fd", "#bfdbfe"),
    "rr": ("#0d9488", "#2dd4bf"),
    "frankenphp": ("#a855f7", "#c084fc"),
    "fpm": ("#64748b", "#94a3b8"),
    "fpm-cache": ("#475569", "#cbd5e1"),
    "nginx-swoole": ("#db2777", "#f472b6"),
    "nginx-swoole-cache": ("#9d174d", "#f9a8d4"),
    "volucer-embedded": ("#0369a1", "#38bdf8"),
    "volucer-embedded-cache": ("#075985", "#7dd3fc"),
    "volucer-embedded-prefork": ("#7c3aed", "#a78bfa"),
    "volucer-embedded-prefork-cache": ("#5b21b6", "#8b5cf6"),
    "volucer-embedded-per-request": ("#0ea5e9", "#7dd3fc"),
    "volucer-embedded-per-request-cache": ("#0284c7", "#38bdf8"),
    "volucer-embedded-prefork-per-request": ("#8b5cf6", "#c4b5fd"),
    "volucer-embedded-prefork-per-request-cache": ("#6d28d9", "#a78bfa"),
    "ephpm-per-request": ("#65a30d", "#a3e635"),
    "ephpm-worker": ("#4d7c0f", "#bef264"),
}

# How a bar is named on the product page.
#
# Separate from `SERVER_ARMS` because that mapping is the *report*'s and is
# shaped for a table: every volucer arm sits under "volucer" because the model
# column beside it tells the rows apart. A bar chart has no model column, so a
# bar's name has to carry the program, the deployment shape and the cache layer
# on its own.
#
# The label is split in two lines on the chart: the name above (`volucer -
# attach`, `volucer -> Swoole`, `nginx -> Swoole`, with `+ cache` kept for the
# cached arms) and a shape line below it (`unix relay`, `in-process, lanes`,
# `forked pool`, `PHP threads`, `HTTP origin`), then the load it was measured at.
# The split is what lets the bars be told apart at a glance — the first homepage
# chart had two bars called "swoole upstream" and "swoole + cache" without saying
# they were served by Volucer, and four Volucer shapes are indistinguishable when
# every one of them is just "volucer".
HOMEPAGE_ARM_LABELS = {
    "volucer-attach": "volucer - attach",
    "volucer-attach-cache": "volucer - attach + cache",
    "volucer-prefork": "volucer - prefork",
    "volucer-prefork-cache": "volucer - prefork + cache",
    "swoole-upstream": "volucer -> Swoole",
    "swoole-upstream-cache": "volucer -> Swoole + cache",
    "nginx-swoole": "nginx -> Swoole",
    "nginx-swoole-cache": "nginx -> Swoole + cache",
    "volucer-worker": "volucer - worker",
    "volucer-unix": "volucer - worker (unix)",
    "rr": "RoadRunner",
    "frankenphp": "FrankenPHP",
    "fpm": "nginx + php-fpm",
    "fpm-cache": "nginx + php-fpm + cache",
    "volucer-embedded": "volucer - embedded",
    "volucer-embedded-cache": "volucer - embedded + cache",
    "volucer-embedded-prefork": "volucer - embedded prefork",
    "volucer-embedded-prefork-cache": "volucer - embedded prefork + cache",
    "volucer-embedded-per-request": "volucer - embedded (per-request)",
    "volucer-embedded-per-request-cache": "volucer - embedded + cache (per-request)",
    "volucer-embedded-prefork-per-request": "volucer - embedded prefork (per-request)",
    "volucer-embedded-prefork-per-request-cache": "volucer - embedded prefork + cache (per-request)",
    "ephpm-per-request": "ePHPm (per-request)",
    "ephpm-worker": "ePHPm",
}

# The second line under a bar: how the arm is shaped *within* its model.
#
# The boot model and the cache layer are on the chart's heading and title now, so
# repeating them under every bar (`+ cache`, `no cache`, `per-request`) would be a
# third copy of the same distinction and would read as if two bars in one chart were
# different models. What is left to say is the shape the model leaves open: which
# transport a warm arm uses, whether an in-process arm runs lanes or forked
# processes, and which server is proxied or forked.
HOMEPAGE_ARM_SHAPES = {
    "volucer-attach": "unix relay",
    "volucer-attach-cache": "unix relay",
    "volucer-prefork": "forked pool",
    "volucer-prefork-cache": "forked pool",
    "swoole-upstream": "HTTP origin",
    "swoole-upstream-cache": "HTTP origin",
    "nginx-swoole": "proxy_pass",
    "nginx-swoole-cache": "proxy_pass",
    "volucer-worker": "pipe",
    "volucer-unix": "unix socket",
    "rr": "pipe",
    "frankenphp": "embedded",
    "fpm": "unix socket",
    "fpm-cache": "unix socket",
    "volucer-embedded": "in-process, lanes",
    "volucer-embedded-cache": "in-process, lanes",
    "volucer-embedded-prefork": "in-process, forked",
    "volucer-embedded-prefork-cache": "in-process, forked",
    "volucer-embedded-per-request": "in-process, lanes",
    "volucer-embedded-per-request-cache": "in-process, lanes",
    "volucer-embedded-prefork-per-request": "in-process, forked",
    "volucer-embedded-prefork-per-request-cache": "in-process, forked",
    "ephpm-per-request": "PHP threads",
    "ephpm-worker": "PHP threads",
}

# The two boot models the product page draws, in reading order, and the arms of
# each split by whether a cache sits in front of the origin.
#
# Throughput does not rank one list of servers. A resident worker and a pool that
# boots PHP on every request are answering different questions, so ranking them
# together would put two different experiments on one axis. Each route is
# therefore drawn once per *boot model*.
#
# `cold` and `per-request` name the same effect, not two of them: the harness
# writes `cold` for the CGI and FPM pools (`spawn_cgi`, `php-fpm`) and
# `mode = "per_request"` for the embedded and ePHPm arms, and every one of them
# boots the application for each request. Ranking them separately would split one
# model in two. The page calls the combined model `per-request` in the titles and
# says `cold` beside it, so either word a reader has seen in the report finds the
# chart.
#
# Inside one boot model the cached arms and the uncached arms are two *sections*
# of the same chart — `HOMEPAGE_SECTIONS` below — rather than two charts: a cache
# is a layer in front of the origin it sits behind, and a reader comparing them
# needs to see the origin and the cache on the same axis. The sections are ranked
# separately and read in order (cached first), so a cache never competes with the
# origin it sits in front of; the chart's one reference line is the fastest arm
# anywhere in it.
#
# `cache` and `uncached` are a partition of `COMPARISON_ARMS` across both models
# together, which a test asserts: a new arm cannot be quietly ranked in two places
# or in none.
#
# A run that measured fewer arms or fewer routes still draws: unmeasured arms are
# simply absent from the ranking, and a boot model left with fewer than two
# measured arms draws no chart rather than a chart of one bar.
HOMEPAGE_MODELS: tuple[dict, ...] = (
    {
        "key": "warm",
        "label": "warm",
        "heading": "Warm",
        "mode": "PHP boots once per worker",
        "cache": (
            "volucer-attach-cache",
            "volucer-embedded-cache",
            "volucer-embedded-prefork-cache",
            "swoole-upstream-cache",
            "nginx-swoole-cache",
        ),
        "uncached": (
            "volucer-attach",
            "volucer-embedded",
            "volucer-embedded-prefork",
            "swoole-upstream",
            "nginx-swoole",
            "ephpm-worker",
            "rr",
            "frankenphp",
            "volucer-worker",
            "volucer-unix",
        ),
    },
    {
        "key": "per-request",
        "label": "per-request",
        "heading": "Per-request",
        "mode": "cold \u2014 PHP boots on every request",
        "cache": (
            "volucer-prefork-cache",
            "volucer-embedded-per-request-cache",
            "volucer-embedded-prefork-per-request-cache",
            "fpm-cache",
        ),
        "uncached": (
            "volucer-prefork",
            "volucer-embedded-per-request",
            "volucer-embedded-prefork-per-request",
            "fpm",
            "ephpm-per-request",
        ),
    },
)

# The two cache sections of a boot model's chart, in reading order.
#
# A section names its members by the key on `HOMEPAGE_MODELS`: `model["cache"]`
# for this one and `model["uncached"]` for the other. The heading is what the
# chart prints above the section's first row; the label is what prose calls it.
HOMEPAGE_SECTIONS: tuple[dict, ...] = (
    {
        "key": "cache",
        "label": "behind an HTTP cache",
        "heading": "Behind an HTTP cache",
    },
    {
        "key": "uncached",
        "label": "uncached",
        "heading": "Uncached",
    },
)


def section_arms(model: dict, section: dict) -> tuple[str, ...]:
    """The arms one section of one boot model's chart ranks."""
    return tuple(model.get(section["key"], ()))


def homepage_arms() -> tuple[str, ...]:
    """Every arm the product page draws, once, in the models' reading order."""
    found: list[str] = []
    for model in HOMEPAGE_MODELS:
        for section in HOMEPAGE_SECTIONS:
            for arm in section_arms(model, section):
                if arm not in found:
                    found.append(arm)
    return tuple(found)


HOMEPAGE_ARMS: tuple[str, ...] = homepage_arms()

# How many bars one section of one chart draws: the fastest `HOMEPAGE_TOP` arms
# of that section. The cache sections are smaller than the uncached ones, so the
# cap is a ceiling rather than a quota: a section with two measured arms draws
# two bars.
HOMEPAGE_TOP = 5


def homepage_label(arm: str) -> str:
    """The full name of one arm on the product page: program, shape and cache.

    The full label is kept whole — `volucer - embedded prefork + cache` — because
    the chart no longer puts the cache layer in its title: the section heading
    says "Behind an HTTP cache" and the bar says which arm it is, and a bar that
    dropped the `+ cache` would be indistinguishable from the uncached arm two
    rows below it.
    """
    return HOMEPAGE_ARM_LABELS.get(arm, SERVER_ARMS.get(arm, (arm, ""))[0])


def homepage_shape(arm: str) -> str:
    """The line printed under the bar's name: how the arm is shaped in its model."""
    return HOMEPAGE_ARM_SHAPES.get(arm, "")


def homepage_top(rows: list[dict], limit: int = HOMEPAGE_TOP,
                 arms: tuple[str, ...] | list[str] | None = None
                 ) -> list[tuple[str, dict]]:
    """The fastest arms of one section on one route, fastest first.

    ``rows`` is already narrowed to one route by the caller, for the same reason
    `homepage_peak()` requires it: a median across different amounts of work
    describes no route in particular. ``arms`` narrows the ranking to one cache
    section of one boot model, so a cached arm is never ranked against the origin
    it sits in front of and a pool that boots PHP per request is never ranked
    against a resident worker.
    """
    candidates = HOMEPAGE_ARMS if arms is None else arms
    ranked: list[tuple[float, str, dict]] = []
    for arm in candidates:
        peak = homepage_peak(rows, arm)
        if peak["rps"] is None:
            continue
        ranked.append((peak["rps"], arm, peak))
    ranked.sort(key=lambda item: (-item[0], item[1]))
    return [(arm, peak) for _, arm, peak in ranked[:limit]]


def homepage_key(arm: str, peak: dict, mode: str = "on") -> dict:
    """The cell a homepage bar is drawn at, as the key the rows are pooled on.

    `homepage_peak()` picks one (workers, concurrency, children) cell per arm;
    this is the same cell written as the dict `cell_median()` and
    `round_paired_ratios()` match rows against. `threads` is deliberately left out:
    a run's rows for one cell share a thread count that the homepage label does not
    print, and a key that named a thread count the label does not would be a
    comparison the page cannot describe.
    """
    key = {
        "arm": arm,
        "workers": str(peak["workers"]),
        "opcache": mode,
        "conc": str(peak["conc"]),
    }
    if (arm in PREFORK_ARMS and str(peak.get("children") or "").isdigit()
            and int(peak["children"]) > 1):
        key["children"] = str(peak["children"])
    return key


# The caption facts from the most recent `view_homepage()`, so the caller can
# render the prose beside the charts from the same run the bars came from.
_HOMEPAGE_CAPTION: dict = {}


def _jit_state(meta: dict) -> str:
    """Whether the JIT ran in the measured PHP, from the run's own record.

    A run current enough to have probed for it says so outright (`jit: on` or
    `jit: off` on the interpreter wrapper). Older runs did not record the line,
    and for those the only trace is the INI scan directory the run was pointed
    at — a directory named `jit-on` was the host's way of loading the JIT, and a
    path with no `jit` in it was not.
    """
    recorded = meta.get("jit", "").strip().lower()
    if recorded in ("on", "off"):
        return recorded
    return "on" if "jit" in meta.get("ini scan", "") else "off"


def _homepage_load(arm: str, shape: dict, conc: str | None = None) -> str:
    """The load line under one homepage bar: process count, and optionally load.

    A forked cold slot has `workers × children` PHP processes behind one
    listening socket. Printing the worker count alone would call a pool with 12
    children "1 proc", which is the count of slots, not of PHP processes.
    """
    if arm in PREFORK_ARMS:
        children = str(shape.get("children") or "")
        if children.isdigit() and int(children) > 1:
            count = f"{children} children"
        else:
            count = "1 proc"
    else:
        unit = "procs" if proc_unit(arm) == "processes" else proc_unit(arm)
        count = f"{shape['workers']} {unit}"
    return f"{count} at c={conc}" if conc else count


def homepage_provenance(directory: str) -> dict[str, str]:
    """The host, load and repeat count the charts' numbers were measured under.

    Read from the run's own `meta.txt` rather than typed into the page, for the
    same reason `load_provenance()` reads `results/report.md`: a constant is a
    second copy of the facts, and the second copy is the one that goes stale.
    The landing page's caption is the one place a reader is told what kind of
    machine the bars are a fact about, so it cannot describe a previous host.
    """
    meta = load_meta(directory)
    host = meta.get("host", "")
    kernel = meta.get("kernel", "")

    memory_mb = ""
    for token in host.split():
        if token.isdigit() and int(token) >= 512:
            memory_mb = token
            break

    concurrency = meta.get("concurrency", "")
    duration = ""
    rounds = ""
    threads = ""
    tokens = concurrency.split()
    for index, part in enumerate(tokens):
        part = part.strip()
        if part.startswith("duration:") or part.startswith("rounds:"):
            # The token carries the colon, so the value is the next one.
            inline = part.split(":", 1)[1].strip()
            value = inline or (tokens[index + 1] if index + 1 < len(tokens) else "")
            if part.startswith("duration:"):
                duration = value
            else:
                rounds = value
        elif part.endswith("threads:"):
            threads = tokens[index - 1] if index else ""

    return {
        "host": host,
        "kernel": kernel,
        "cores": host.split()[0] if host else "",
        "memory_mb": memory_mb,
        "duration": duration,
        "rounds": rounds,
        "threads": threads,
        "concurrency": concurrency.split("wrk")[0].strip().rstrip("wrk").strip(),
        "jit": _jit_state(meta),
        "cache_mix": _cache_mix(meta),
    }


def _cache_mix(meta: dict) -> str:
    """The hit / origin mix every cache arm was measured at, from the run's record.

    `meta.txt` carries the policy in one line, e.g. ``cache: ttl 1m (nginx 1m),
    85% hit / 15% origin via X-Bench-Cache-Bypass``. Only the percentages are
    quoted on the page; the header name is the harness's business.
    """
    line = meta.get("cache", "")
    match = re.search(r"(\d+%\s*hit\s*/\s*\d+%\s*origin)", line)
    return match.group(1) if match else ""


def _settings_prose(meta: dict) -> str:
    """The configuration every arm ran under, as one paragraph of prose.

    The route sections used to carry an "OPcache on" heading, which described an
    axis with a single value when the run measured only the ON mode. What a
    reader needs instead is the shared configuration stated once, before the
    numbers: whether OPcache and the JIT ran, whether Xdebug was loaded, how the
    cache arms were exercised, and whether the run used TLS.

    Every fact is read from the run's own `meta.txt`; a fact the run did not
    record is left out rather than assumed.
    """
    sentences: list[str] = []

    php: list[str] = []
    opcache_modes = [m.strip().lower() for m in meta.get("opcache", "").split(",")
                     if m.strip()]
    if opcache_modes == ["on"]:
        php.append("OPcache enabled")
    elif opcache_modes == ["off"]:
        php.append("OPcache disabled")

    php.append("the JIT enabled" if _jit_state(meta) == "on" else "the JIT disabled")

    if "xdebug=0" in meta.get("interpreter", ""):
        php.append("Xdebug disabled")

    if php:
        if len(php) > 1:
            joined = ", ".join(php[:-1]) + (", and " if len(php) > 2 else " and ") + php[-1]
        else:
            joined = php[0]
        sentences.append(f"All arms ran with the same PHP configuration: {joined}.")

    mix = _cache_mix(meta)
    if mix:
        kind = "disk-backed cache" if meta.get("cache disk", "").strip() else "cache"
        sentences.append(f"Cache arms ran behind a {kind} at a fixed {mix} mix.")

    tls = meta.get("tls", "").strip().lower()
    if tls.startswith("off"):
        sentences.append("TLS was off.")
    elif tls.startswith("on"):
        sentences.append("TLS was on.")

    return " ".join(sentences)


def homepage_chart_title(endpoint: str, model: dict) -> str:
    """A compact chart's title: the rate, the route, and which model it ranks."""
    return endpoint_chart_title(endpoint, "Requests per second", model["label"])


def view_homepage(out_dir: Path) -> list[str]:
    """The throughput charts the product page embeds, and nothing else.

    The documentation page argues; a landing page shows. So this view draws no
    page, no table and no memory charts: the reader who wants the reasoning
    follows the link to the report, which is where every one of these numbers is
    defended.

    Each route is drawn once per *boot model* (`HOMEPAGE_MODELS`): `warm`, where
    PHP boots once per worker, and `per-request`, where it boots on every request.
    Within a chart the cached arms and the uncached arms are two *sections*
    (`HOMEPAGE_SECTIONS`), cached first, ranked separately so a cache is never
    drawn against the origin it sits in front of. One ranking across both sections
    would have made the cache look like a faster server rather than a layer in
    front of the same server; one ranking across both boot models would have put
    two different experiments on one axis.

    The chart is a ranked list of horizontal bars, the shape the report uses: a
    bar from zero on a shared axis, the rate printed beside it, and — because a
    landing page chart is a claim a reader will check — the factor relative to the
    chart's fastest arm and a whisker for how far that arm's own rounds spread
    around its median. The reference is the fastest arm anywhere in the chart,
    cached or uncached, marked by one dashed line: it is the yardstick the factors
    are against, and the page's caption says so.

    The bars are the *programs*, each in the configuration the run measured it in.
    Volucer appears in several shapes — `attach` and its HTTP cache, the embedded
    and prefork forms, and the Swoole origin behind Volucer — because those are the
    shapes a reader choosing how to deploy it is actually choosing between. The
    other shapes stay on the report, which is where a per-shape comparison belongs.

    Every number is read from the committed run at build time, so a re-measurement
    updates the page by regenerating it rather than by editing it.

    Each bar is that program's *best measured cell*: the process count and the load
    at which it served the most requests in this run. That rule is the same for
    every bar, so no program is drawn at a size or a load that flattered somebody
    else's peak. The cost of it is that the bars no longer share their conditions —
    FrankenPHP peaks at 4 threads at c=384, the others at 12–32 processes at
    c=64–384 — so every bar carries its own load under its name, and the alternative
    text repeats it.

    No bar exceeds `HOMEPAGE_MAX_PROCESSES`, the ceiling the published report
    compares at; the page draws no bar at a tier the report publishes no throughput
    row for.

    A boot model left with fewer than two measured arms on a route draws no chart:
    one bar is not a comparison. A model that declares four cached arms but was
    measured with two, as `per-request + cache` was in `rc.7`, draws the two it has;
    the two `volucer-embedded*-per-request-cache` twins that bring it to four are
    wired for the next run.

    The run may have measured several pages, and this draws one set of charts per
    page the page declares rather than one pooled chart: pooling is exactly what the
    guard on `matrix_rows()` refuses, because a median across different amounts of
    work describes no page. Which pages those are comes from `results/benchmarks.tsv`,
    along with the run itself.
    """
    directory = manifest_entry("homepage", MATRIX_DIRS["homepage"],
                               ",".join(HOMEPAGE_THROUGHPUT_ENDPOINTS))["run"]
    all_rows = matrix_all_rows(directory)
    if not all_rows:
        return []

    available = endpoints_in(all_rows)
    endpoints = [e for e in HOMEPAGE_THROUGHPUT_ENDPOINTS if not available or e in available]
    if not endpoints:
        raise SystemExit(
            f"the run measured {', '.join(available)} but the product page needs one of "
            f"{', '.join(HOMEPAGE_THROUGHPUT_ENDPOINTS)}. Point the homepage row of "
            "results/benchmarks.tsv at a run that measured the routes the page "
            "declares, or declare the routes that run measured."
        )

    out_dir.mkdir(parents=True, exist_ok=True)
    charts: list[str] = []
    provenance = homepage_provenance(directory)

    _HOMEPAGE_CAPTION.clear()
    _HOMEPAGE_CAPTION.update({
        "host": provenance["host"],
        "cores": provenance["cores"],
        "memory_mb": provenance["memory_mb"],
        "kernel": provenance["kernel"],
        "duration": provenance["duration"],
        "rounds": provenance["rounds"],
        "threads": provenance["threads"],
        "jit": provenance["jit"],
        "cache_mix": provenance.get("cache_mix", ""),
        "endpoints": {},
        "versions": {},
    })

    for endpoint in endpoints:
        rows = _rows_for_endpoint(all_rows, endpoint)
        slug = _slug(endpoint)
        groups: list[dict] = []
        for model in HOMEPAGE_MODELS:
            sections: list[dict] = []
            for section in HOMEPAGE_SECTIONS:
                ranked = homepage_top(rows, arms=section_arms(model, section))
                if ranked:
                    sections.append(dict(section, ranked=ranked))

            # One reference for the whole chart: the fastest arm anywhere in it.
            candidates = [peak for section in sections for _, peak in section["ranked"]]
            if len(candidates) < 2:
                continue
            fastest = max(candidates, key=lambda peak: peak["rps"])
            reference_arm = next(
                arm for section in sections for arm, peak in section["ranked"]
                if peak is fastest)
            reference_key = homepage_key(reference_arm, fastest)

            chart_rows: list[dict] = []
            present: list[str] = []
            throughput: dict[str, float] = {}
            shapes: dict[str, dict] = {}
            for section in sections:
                for arm, peak in section["ranked"]:
                    label = homepage_label(arm)
                    present.append(arm)
                    throughput[arm] = peak["rps"]
                    shapes[arm] = dict(peak, arm=arm)

                    is_reference = arm == reference_arm
                    if is_reference:
                        factor = 1.0
                    else:
                        factor = ratio_with_spread(
                            rows, reference_key, homepage_key(arm, peak))["centre"]

                    # The whisker is this arm's own stretch across the rounds —
                    # its slowest to its fastest run in the cell the bar is
                    # drawn at — so its width reads as how stable the arm is.
                    # The dot stays the median of those rounds. The reference
                    # gets the same whisker as every other arm: it is the
                    # fastest bar, not a ruler, and its own stability is as
                    # worth seeing as anyone's.
                    stretch = by_round(rows, homepage_key(arm, peak))
                    low = min(stretch.values()) if stretch else None
                    high = max(stretch.values()) if stretch else None
                    row = {
                        "name": label,
                        "model": f"{homepage_shape(arm)} · "
                                 f"{_homepage_load(arm, peak, peak['conc'])}",
                        "color": HOMEPAGE_COLOURS.get(arm, ("#64748b", "#9aa6bd")),
                        "rps": peak["rps"],
                        "low": low,
                        "high": high,
                        "factor": factor,
                        "reference": is_reference,
                        "group": section["heading"].upper(),
                    }
                    chart_rows.append(row)

            name = f"benchmarks-homepage-throughput-{slug}-{model['key']}.svg"
            text = ranked_bars(
                rows=chart_rows,
                title=homepage_chart_title(endpoint, model),
                note=(
                    f"Each section ranks its own arms at their best measured load "
                    f"and size. The label is the factor relative to the fastest "
                    f"server in the chart, marked by the dashed line. Each bar is "
                    f"that arm's median across the rounds; its range is how far "
                    f"the rounds spread around it, slowest to fastest — a narrow "
                    f"range is a stable arm."
                ),
                width=HOMEPAGE_CHART_WIDTH,
                aria_label=rate_label(
                    [homepage_label(arm) for arm in present],
                    [throughput[arm] for arm in present],
                    [shapes[arm] for arm in present],
                    endpoint=endpoint, model=model["label"],
                    reference=homepage_label(reference_arm),
                    sections=[(section["label"], len(section["ranked"]))
                              for section in sections]),
            )
            if not text:
                continue
            write(out_dir / name, text)
            charts.append(name)
            _HOMEPAGE_CAPTION["versions"][name] = chart_version(text)
            groups.append({
                "key": model["key"],
                "label": model["label"],
                "heading": model["heading"],
                "mode": model["mode"],
                "chart": name,
                "endpoint": endpoint,
                "throughput": {homepage_label(arm): throughput[arm] for arm in present},
                "shapes": {homepage_label(arm): shapes[arm] for arm in present},
                "reference": homepage_label(reference_arm),
                "sections": [
                    {
                        "key": section["key"],
                        "label": section["label"],
                        "heading": section["heading"],
                        "arms": [homepage_label(arm) for arm, _ in section["ranked"]],
                    }
                    for section in sections
                ],
            })

        if groups:
            _HOMEPAGE_CAPTION["endpoints"][endpoint] = {
                "endpoint": endpoint,
                "groups": groups,
            }

    return charts


def prune_homepage_charts(out_dir: Path, written: list[str]) -> list[Path]:
    """Delete charts this run did not write, so a layout change leaves no orphans.

    The charts are static files in the homepage's asset tree, and nothing in the
    page refers to them by a wildcard: a chart left behind by an earlier layout is
    still served, still found by the site's search, and still shows numbers nobody
    regenerated. Removing them here rather than by hand means the asset tree is a
    function of the current run and the current layout.
    """
    keep = set(written)
    removed: list[Path] = []
    if not out_dir.is_dir():
        return removed
    for path in sorted(out_dir.glob("benchmarks-homepage-*.svg")):
        if path.name in keep:
            continue
        path.unlink()
        removed.append(path)
    return removed


def homepage_caption() -> dict:
    """The caption facts for the product page, from the last `view_homepage()`.

    The page's caption is text beside the charts, so it is not written by the
    chart renderer. It is still *read from the run* rather than typed into the
    template — the host, the load and the repeat count all come from `meta.txt`,
    because the one thing that must not happen is a caption describing the host
    a previous run was measured on.
    """
    return dict(_HOMEPAGE_CAPTION)


def homepage_caption_lines() -> list[str]:
    """The caption, as the sentences the product page should print.

    Each sentence names one fact and where it came from, so a reader can tell
    which page the bars are about, on what machine, at what load, and with which
    interpreter optimization — the four things that make a rate comparable.
    """
    facts = homepage_caption()
    if not facts:
        return ["no caption: run --homepage first"]

    lines: list[str] = []

    endpoints = list(facts.get("endpoints", {}))
    if endpoints:
        # The competitions are named here and described in their own panel, because
        # the section shows one at a time: a reader looking at one route's charts
        # needs the description beside them, not in a sentence listing three.
        #
        # Each entry is named by its competition and then, in parentheses, the route
        # behind it — a competition is a shape of work, and two of them differ by one
        # line of application code, so the route is what makes the name checkable.
        described = ", ".join(describe_competition(e) for e in endpoints[:-1])
        described += (" and " if len(endpoints) > 1 else "") + describe_competition(
            endpoints[-1])
        subject = "route" if len(endpoints) == 1 else "routes"
        opener = ("Each route below is drawn twice: once for a warm server and "
                  "once for a per-request one."
                  if len(endpoints) > 1 else "")
        lines.append(" ".join(x for x in (
            f"All servers ran the same {subject}: {described}.", opener) if x))

    rounds = facts.get("rounds", "")
    duration = facts.get("duration", "")
    load = f"Median of {rounds} {duration} runs" if rounds and duration else "Median"
    cores = facts.get("cores", "")
    memory = facts.get("memory_mb", "")
    host = (f"a {cores}-vcore VM with {int(memory):,} MB RAM"
            if cores and memory else "")
    ceiling = HOMEPAGE_MAX_PROCESSES
    conditions = ", ".join(x for x in (host, f"up to {ceiling} PHP processes") if x)
    lines.append(f"{load}, interleaved on {conditions}." if conditions else f"{load}, interleaved.")

    if facts.get("jit") == "on":
        lines.append("OPcache and the JIT are enabled.")
    else:
        lines.append("OPcache is enabled; the JIT is off.")

    # Each chart draws the fastest few arms of one model on its own route, never
    # the whole grid: the grid is the report's subject. Which arms those are is
    # read from the drawn bars rather than named in a sentence, because the order
    # differs between routes and a sentence naming a bar the chart does not draw
    # is the kind of stale copy this caption exists to prevent.
    drawn = facts.get("endpoints", {})
    mix = facts.get("cache_mix", "")

    lines.append(
        "Each route is drawn for the two boot models: "
        "warm (PHP boots once per worker) and per-request (cold — PHP boots "
        "on every request). Inside each chart the cached arms are one section and "
        "the uncached arms another, ranked separately so a cache is never drawn "
        "against the origin it sits in front of; one dashed line marks the fastest "
        "arm anywhere in the chart, and every factor is relative to it. Each "
        f"section draws up to the {HOMEPAGE_TOP} fastest arms of the route, by "
        "requests per second; the report compares all the arms at every size. "
        "“volucer -> Swoole” and “nginx -> Swoole” are a Swoole BASE origin behind "
        "Volucer or behind nginx, not a third server."
    )

    if mix:
        lines.append(
            f"Every cached section puts a cache in front of its own origin at a "
            f"fixed {mix} mix, on a disk-backed cache, so the cached figure is the "
            "cache layer's output rather than the origin's uncached rate."
        )

    units = set()
    for data in drawn.values():
        for group in data.get("groups", []):
            for shape in group.get("shapes", {}).values():
                unit = proc_unit(shape.get("arm", ""))
                if unit != "processes":
                    units.add(unit)
    unit_notes = []
    if "threads" in units:
        unit_notes.append("worker threads for FrankenPHP and ePHPm")
    if "lanes" in units:
        unit_notes.append("interpreter lanes for the embedded arms")
    thread_note = ("; the non-process counts are " + " and ".join(unit_notes)
                   if unit_notes else "")
    sizing = "sizing number" if unit_notes else "process count"
    lines.append(f"Each bar shows the load and {sizing} at which it was measured"
                 f"{thread_note}.")
    return lines


def homepage_caption_partial(chart_prefix: str = HOMEPAGE_CHART_URL) -> str:
    """The benchmark section's prose, as a Clarity partial the homepage includes.

    The prose beside the charts is generated for the same reason the charts are:
    every sentence here states a number or a condition that belongs to the run
    (which route, which host, how many rounds, which interpreter optimization), and
    a sentence typed into a template is a copy that survives the run it describes.

    The alt text is generated too, and for a sharper reason: it is the only
    description a reader using a screen reader has of the figure, so it has to be
    the same numbers the bars carry rather than a transcription of them.
    """
    facts = homepage_caption()
    if not facts:
        raise SystemExit("no caption available: run --homepage first")

    endpoints = facts.get("endpoints", {})
    intro = " ".join(homepage_caption_lines()[:1])

    # One panel per route, each holding that route's chart for every deployment
    # model it drew. Each model is a tile with its heading in live text above the
    # figure, so the model is distinguishable without reading the picture or its
    # title. The switch is progressive and deliberately dumb: if JS never runs,
    # every panel keeps rendering in sequence and the reader sees all the routes
    # stacked, which is the previous layout and not a broken one. `hidden` is only
    # ever set from script, so nothing here can hide a chart in the markup.
    panels: list[str] = []
    tabs: list[str] = []
    for index, (endpoint, data) in enumerate(endpoints.items()):
        panel_id = f"bench-{_slug(endpoint) or index}"
        summary = endpoint_summary(endpoint)
        tab = endpoint_tab(endpoint)
        # The tab carries the competition, not the route and not the sentence. A
        # route path is a URL fragment, which is a poor name for a chart; and a full
        # sentence wraps a tab strip into three uneven rows. The note goes inside the
        # panel, where it describes the charts the reader is looking at.
        tabs.append(
            f'          <button type="button" class="bench-tab" role="tab"\n'
            f'            id="{panel_id}-tab" aria-controls="{panel_id}"\n'
            f'            aria-selected="{"true" if index == 0 else "false"}">\n'
            f'            {_html(tab)}\n'
            f'          </button>'
        )

        versions = facts.get("versions", {})
        tiles = [_model_tile(chart_prefix, group, _group_aria_label(group),
                             versions.get(group["chart"], ""))
                 for group in data.get("groups", [])]
        # The route is named on the chart itself, so the lede can be the sentence
        # describing it — with its own capital and full stop, because it stands
        # alone rather than being interpolated into the paragraph above.
        lede = ""
        if summary:
            lede = (f'          <p class="text-center text-muted small mb-3">'
                    f"{_html(summary)}</p>\n")
        panels.append(
            f'        <div class="bench-panel" id="{panel_id}" role="tabpanel"\n'
            f'          aria-labelledby="{panel_id}-tab">\n'
            + lede +
            f'          <div class="row g-4 justify-content-center align-items-start">\n'
            + "\n".join(tiles) + "\n"
            f'          </div>\n'
            f'        </div>'
        )

    trailing = " ".join(homepage_caption_lines()[1:])
    switcher = ""
    if len(endpoints) > 1:
        switcher = (
            f'      <div class="bench-switch" role="tablist" aria-label="Benchmark route">\n'
            + "\n".join(tabs) + "\n"
            f'      </div>\n'
        )

    return (
        f"{{# Generated by volucer-competition scripts/bench-report.py --homepage-partial. #}}\n"
        f"{{# Do not edit: the numbers and conditions come from the run. #}}\n"
        f'      <p class="text-center text-muted mb-4 pb-2 mx-auto" style="max-width: 700px;">\n'
        f"        {_html(intro)}\n"
        f"      </p>\n"
        + switcher +
        f'      <div class="bench-panels" data-bench-panels>\n'
        + "\n".join(panels) + "\n"
        f"      </div>\n"
        f'      <p class="text-center text-muted smaller mt-4 mb-0">\n'
        f"        {_html(trailing)}\n"
        f"      </p>\n"
    )


def _slug(endpoint: str) -> str:
    """A route as an id fragment: `/api/items` becomes `api-items`.

    The root route has no segment to take, so it would otherwise slugify to the
    empty string — an id of `bench-`, a filename of `benchmarks-homepage-warm-.svg`,
    and (because the charts are keyed by name) charts that overwrote each other. It
    keeps the name the documentation charts already give it.
    """
    return _docs_slug(endpoint)


def _model_tile(chart_prefix: str, group: dict, alt: str, version: str = "") -> str:
    """One model's chart as a tile: heading, figure, and what the model means.

    Full width, stacked, rather than a pair of columns: the chart is drawn at
    `HOMEPAGE_CHART_WIDTH` and scaling it into half a row would shrink the bar
    labels with it. The heading and note are page furniture rather than chart
    content: the chart carries its own title, but it is an `<img>`, so a reader
    using a screen reader who reaches the surrounding text never sees it.
    Repeating the model's name and its meaning in live text above the figure is
    what makes two charts on the same route distinguishable without the picture.

    ``version`` is the chart's content hash, appended as `?v=`: the images are
    static files served with a long cache lifetime, so without a query that
    changes with the bytes a regenerated chart keeps being served from the
    browser's cache under the same filename.
    """
    query = f"?v={version}" if version else ""
    return (
        f'      <div class="col-12 bench-tile">\n'
        f'        <p class="bench-tile-title">{_html(group["heading"])} '
        f'<span class="bench-tile-mode">{_html(group["mode"])}</span></p>\n'
        f'        <img src="{chart_prefix}/{group["chart"]}{query}"\n'
        f'          class="img-fluid w-100"\n'
        f'          alt="{_html(alt)}"/>\n'
        f'      </div>'
    )


def _html(text: str) -> str:
    """Escape for an HTML attribute or text node, leaving the sentence readable."""
    return (text.replace("&", "&amp;").replace("<", "&lt;")
                .replace(">", "&gt;").replace('"', "&quot;"))


def _group_aria_label(group: dict) -> str:
    """The accessible name of one model's chart, from the facts it was drawn from."""
    names = list(group["throughput"])
    values = list(group["throughput"].values())
    shapes = [group["shapes"][name] for name in names]
    sections = [(section["label"], len(section["arms"]))
                for section in group.get("sections", [])]
    return rate_label(names, values, shapes, endpoint=group.get("endpoint"),
                      model=group.get("label", ""),
                      reference=group.get("reference", ""),
                      sections=sections)


def homepage_peak(rows: list[dict], arm: str, mode: str = "on") -> dict:
    """The cell in which one program served the most requests.

    "Cell" is one process count at one concurrency, and the value compared is
    the median of that cell's repeats — not the best single round, which would
    report whichever run caught the host in a good moment.

    The page draws each program at its own best cell rather than at one shared
    set of conditions, so that a program cannot be shown at a size or a load
    that undersold it. The price is paid openly: the load is printed on the bar.

    Cells above `HOMEPAGE_MAX_PROCESSES` are not considered, so the page never
    draws a deployment larger than the one the report compares.

    ``rows`` is already narrowed to one page by the caller, and it has to be: the
    median is taken per cell, so rows from several routes would mix different
    amounts of work into one figure — the pooling `matrix_rows()` refuses.
    """
    cells: set[tuple[int, int, str]] = set()
    for row in rows:
        if row.get("arm") != arm or row.get("opcache") != mode:
            continue
        workers, conc = row.get("workers", ""), row.get("conc", "")
        if not workers.isdigit() or not conc.isdigit():
            continue
        children = (row.get("children") or "").strip()
        count = (int(workers) * int(children)
                 if arm in PREFORK_ARMS and children.isdigit() else int(workers))
        if count > HOMEPAGE_MAX_PROCESSES:
            continue
        cells.add((int(workers), int(conc), children))

    best: dict = {"rps": None, "workers": None, "conc": None, "children": "", "procs": None}
    for workers, conc, children in cells:
        key = {"arm": arm, "workers": str(workers), "conc": str(conc), "opcache": mode}
        if arm in PREFORK_ARMS:
            key["children"] = children
        rps = cell_median(rows, key, "rps")
        if rps is None:
            continue
        if best["rps"] is None or rps > best["rps"]:
            best = {"rps": rps, "workers": workers, "conc": conc,
                    "children": children if children.isdigit() and int(children) > 1 else "",
                    "procs": (workers * int(children)
                              if arm in PREFORK_ARMS and children.isdigit()
                              else workers)}
    return best


def aria_shape(arm: str, shape: dict) -> str:
    """One bar's serving size, spoken: `12 PHP processes`, or `32 children`.

    A forked cold slot serves from a master with `children` PHP processes behind
    it, so the worker count alone would call a pool of 32 processes "1 PHP
    process". The alternative text states the count the chart actually drew at.
    """
    unit = proc_unit(arm)
    workers = shape.get("workers")
    children = str(shape.get("children") or "")
    if arm in PREFORK_ARMS and workers is not None:
        if children.isdigit() and int(children) > 1:
            return (f"{children} children ({shape.get('procs', children)} "
                    f"PHP processes)")
        return "1 PHP process"
    if unit == "processes":
        return f"{workers} PHP {'process' if workers == 1 else 'processes'}"
    return f"{workers} {unit}"


def rate_label(names: list[str], values: list[float], shapes: list[dict],
               endpoint: str | None = None,
               top: int | None = None,
               model: str = "",
               reference: str = "",
               sections: list[tuple[str, int]] | None = None) -> str:
    """The alternative text for a throughput chart: every bar, as a sentence.

    A reader who cannot see the bars has to be told the numbers they carry,
    because the numbers are the entire content of the figure. The load and the
    process count are printed per bar, because no two bars were measured under
    the same conditions. The route is named because a rate with no page beside
    it cannot be compared with a rate from somewhere else, and the boot model is
    named because the chart ranks only that model.

    The chart's two sections — behind an HTTP cache, then uncached — are named
    here even though a sighted reader reads them off the section headings: a
    reader who cannot see the figure is told which bars are behind a cache by
    their own names, and told where the dashed line sits by ``reference``,
    because the factor every bar carries is measured against it. ``sections`` is
    the (label, bar count) of each section in reading order, so the opening can
    say "the 5 fastest servers behind an HTTP cache and the 5 fastest uncached"
    rather than claiming ten servers were ranked together — they were not.

    The count is the number of bars the sentence is about to list, not
    `HOMEPAGE_TOP`: a two-bar chart announced as "the 5 fastest" would be
    describing a chart it is not.
    """
    parts = ", ".join(
        f"{name} {value:,.0f} with {aria_shape(shape['arm'], shape)} "
        f"at concurrency {shape['conc']}"
        for name, value, shape in zip(names, values, shapes)
    )
    of = f" in the {model} model" if model else ""
    subject = f"serving GET {endpoint}. " if endpoint else ""
    yardstick = (f" {reference} is the fastest and the factor of each bar is "
                 f"relative to it." if reference else "")
    if sections:
        opening = " and the ".join(
            (f"{count} fastest servers" if label == "uncached"
             else f"{count} fastest servers {label}")
            for label, count in sections)
        heading = f"The {opening}{of}"
    else:
        count = len(names) if top is None else top
        heading = f"The {count} fastest servers{of}"
    return (f"{heading} at their best measured load and "
            f"process count, {subject}Requests per second: {parts}.{yardstick}")


def build_homepage(target: str) -> list[str]:
    """Write the product page's charts into the homepage's asset tree.

    Writes are followed by a prune, so the asset tree holds exactly the charts the
    current run and layout produce. A retitled or re-paired chart otherwise leaves
    its predecessor behind — served, indexed, and never regenerated again.
    """
    directory = Path(target)
    charts = view_homepage(directory)
    if not charts:
        run = manifest_entry("homepage", MATRIX_DIRS["homepage"],
                             ",".join(HOMEPAGE_THROUGHPUT_ENDPOINTS))["run"]
        return [f"no chart written: no result files under results/{run}"]
    lines = [f"wrote {directory / chart}" for chart in charts]
    for stale in prune_homepage_charts(directory, charts):
        lines.append(f"removed {stale} (not part of this layout)")
    return lines


# --------------------------------------------------------------------------
# The manifest
# --------------------------------------------------------------------------

VIEWS = {
    "benchmarks": {
        "title": "Benchmarks",
        "description": "A comparison of Volucer, RoadRunner, FrankenPHP, ePHPm, "
                       "and nginx with PHP-FPM, plus Volucer and nginx in front of "
                       "a Swoole origin, using a shared benchmark harness. Results "
                       "include throughput, latency, and process-tree memory.",
        "build": view_benchmarks,
        "page": "12-BENCHMARKS.md",
    },
}

# The views that used to be published and are not any more.
#
# A published page that is no longer generated is worse than a page that was
# never written: it is still served, still indexed by the homepage's search,
# and still carrying a comparison the rest of the documentation no longer
# makes. So a retired view is named here, and publishing removes its page
# and its charts.
#
# The four pages this list holds were one comparison split four ways: the
# servers side by side, the same server in five shapes, the cold path against
# php-fpm, and what the preforked slot is worth. Every number in them is
# either in the one page now or was a re-statement of a number in it, and
# four pages that said the same thing four ways was four places for a reader
# to find an answer that disagreed with the others.
RETIRED_VIEWS: tuple[str, ...] = ("servers", "modes", "cold", "prefork")

PREAMBLE = """Every server runs the same small web application — the `azera` benchmark app
from `volucer-competition`: routed controllers with middleware, ClarityEngine templates,
and an `Item` model over SQLite — so the numbers compare the servers rather than the
applications. Each section below measures one route of it, and the sentence under each
heading says what that route makes the server do.

All values come from committed benchmark results in
[`volucer-competition`](https://github.com/sailantis/volucer-competition). Tables and
charts are generated from the same measurements. Missing successful measurements are
shown as `-`, not as zero. The repository includes the method, raw rows, and controls.

Measurements were interleaved on the same host using the same harness and PHP build.
Each chart identifies its host, method, and measured software versions.
"""


def build(out_dir: Path, only: str | None) -> list[dict]:
    """Build every view (or one) and write the markdown plus the charts."""
    out_dir.mkdir(parents=True, exist_ok=True)
    built = []

    for key, view in VIEWS.items():
        if only and key != only:
            continue
        result = view["build"](out_dir)
        if not result.get("pages"):
            continue

        body = result.get("body", "")
        markdown = f"# {view['title']}\n\n{view['description']}\n\n{PREAMBLE}\n{body}"
        target = out_dir / f"{key}.md"
        with target.open("w", encoding="utf-8", newline="\n") as handle:
            handle.write(markdown)

        built.append({
            "key": key,
            "title": view["title"],
            "description": view["description"],
            "page": view.get("page"),
            "markdown": target,
            "charts": result.get("files", []),
        })

    return built


def publish(built: list[dict], target: str) -> list[str]:
    """Copy a built view into the volucer repository's documentation.

    The page's name comes from the view, not from its key. The one page is
    `12-BENCHMARKS.md`, and it is the section's entry point as well as its
    content — there is no separate index page, because with a single page an
    index that links to it would be a page that links to a page.
    """
    if target != "volucer":
        return [f"unknown publish target: {target}"]

    docs = ROOT.parent / "volucer" / "docs"
    if not docs.is_dir():
        return [f"volucer docs not found at {docs}"]

    log: list[str] = []

    for view in built:
        page = view.get("page") or f"12-BENCHMARKS-{view['key'].upper()}.md"
        destination = docs / page
        # The Markdown is written against the build tree's layout, which puts
        # the charts in a sibling `svg/` directory. Publishing moves them under
        # `images/`, so the link the reader follows has to move with them — a
        # page whose images all 404 is a page that looks broken rather than one
        # that looks empty.
        published = view["markdown"].read_text(encoding="utf-8").replace(
            f"](svg/{view['key']}/",
            f"](images/benchmarks/{view['key']}/",
        )
        with destination.open("w", encoding="utf-8", newline="\n") as handle:
            handle.write(published)
        log.append(f"wrote docs/{destination.name}")

        images = docs / "images" / "benchmarks" / view["key"]
        images.mkdir(parents=True, exist_ok=True)
        source_dir = ROOT / "results" / "bench-report" / "svg" / view["key"]
        for chart in view["charts"]:
            source = source_dir / chart
            if source.exists():
                (images / chart).write_bytes(source.read_bytes())
                log.append(f"wrote docs/images/benchmarks/{view['key']}/{chart}")

        # The charts this view no longer draws are removed. A stale SVG in the
        # published tree is a file nothing links to any more, and it looks
        # exactly like a chart the page forgot to include.
        current = set(view["charts"])
        for stale in images.glob("*.svg"):
            if stale.name not in current:
                stale.unlink()
                log.append(f"removed docs/images/benchmarks/{view['key']}/{stale.name}")

    # A view that is no longer generated loses its published page and its
    # charts. A page left behind would still be served, and would still be
    # linked from the homepage's search index, and would carry a comparison
    # the rest of the documentation no longer makes.
    published_keys = {view["key"] for view in built}
    for retired in RETIRED_VIEWS:
        if retired in published_keys:
            continue
        page = docs / f"12-BENCHMARKS-{retired.upper()}.md"
        if page.exists():
            page.unlink()
            log.append(f"removed docs/{page.name}")
        images = docs / "images" / "benchmarks" / retired
        if images.is_dir():
            for chart in sorted(images.glob("*.svg")):
                chart.unlink()
                log.append(f"removed docs/images/benchmarks/{retired}/{chart.name}")
            images.rmdir()
            log.append(f"removed docs/images/benchmarks/{retired}/")

    return log


def main() -> int:
    parser = argparse.ArgumentParser(description="Generate the volucer benchmark report.")
    parser.add_argument("--out", default=str(RESULTS / "bench-report"))
    parser.add_argument("--view", default=None)
    parser.add_argument("--publish", default=None)
    parser.add_argument("--homepage", default=None,
                        help="Write the product page's compact charts into this "
                             "directory (the homepage's asset folder).")
    parser.add_argument("--homepage-url", default=HOMEPAGE_CHART_URL,
                        help="The URL prefix the partial's <img> tags use. Distinct "
                             "from --homepage, which is a filesystem path: pointing a "
                             "browser at a local directory yields broken images.")
    parser.add_argument("--homepage-caption", action="store_true",
                        help="Print the product page's caption, read from the run.")
    parser.add_argument("--homepage-partial", default=None,
                        help="Write the product page's benchmark section as a Clarity "
                             "partial, with the charts' alt text, into this file.")
    parser.add_argument("--list", action="store_true")
    args = parser.parse_args()

    if args.list:
        print("Views:")
        for key, view in VIEWS.items():
            print(f"  {key:<12} {view['description']}")
        return 0

    if args.homepage_partial:
        target = Path(args.homepage_partial).resolve()
        target.parent.mkdir(parents=True, exist_ok=True)
        # The partial carries prose and alt text, not the images themselves, so the
        # charts are drawn into a scratch directory only to populate the caption
        # facts and the `?v=` hashes from the same run.
        with tempfile.TemporaryDirectory(prefix="bench-partial-") as scratch:
            view_homepage(Path(scratch))
            text = homepage_caption_partial(chart_prefix=args.homepage_url)
        with target.open("w", encoding="utf-8", newline="\n") as handle:
            handle.write(text)
        print(f"wrote {target}")
        return 0

    if args.homepage:
        for line in build_homepage(args.homepage):
            print(line)
        if args.homepage_caption:
            for line in homepage_caption_lines():
                print(line)
        return 0

    if args.homepage_caption:
        view_homepage(Path(args.out).resolve())
        for line in homepage_caption_lines():
            print(line)
        return 0

    out_dir = Path(args.out).resolve()
    built = build(out_dir, args.view)
    if not built:
        print("nothing to build: no result files found")
        return 1

    for view in built:
        print(f"wrote {view['markdown']} ({len(view['charts'])} chart(s))")

    if args.publish:
        for line in publish(built, args.publish):
            print(line)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
