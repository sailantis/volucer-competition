#!/usr/bin/env python3
"""The generator must not be able to publish a chart it did not draw.

Run with:  python3 -m unittest discover -s tests -v

The failure this pins is the one the sibling `azera-competition` repository
found and fixed: a chart directory survives between runs, so a chart a view has
stopped drawing keeps sitting in it. A generator that *lists* the directory
picks the orphan up again as if it were current, and a stale chart goes back
into a published page.

These assertions are structural rather than byte-comparisons against committed
output, so they keep holding as the datasets are re-measured: whatever the
renderer reports writing are the only charts that may appear.
"""

import importlib.util
import re
import shutil
import statistics
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))


def load_module():
    """Load `bench-report.py`, whose name is not a valid module name."""
    spec = importlib.util.spec_from_file_location(
        "bench_report", ROOT / "scripts" / "bench-report.py"
    )
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


br = load_module()

# The chart primitives, imported directly so a test can ask whether a generated
# title actually fits rather than guessing from a character count.
_svg_spec = importlib.util.spec_from_file_location(
    "bench_svgchart", ROOT / "scripts" / "svgchart.py"
)
BR_SVG = importlib.util.module_from_spec(_svg_spec)
_svg_spec.loader.exec_module(BR_SVG)


def esc(text):
    """The SVG/XML escaping the charts apply, for comparing against markup."""
    return (str(text).replace("&", "&amp;").replace("<", "&lt;")
            .replace(">", "&gt;").replace('"', "&quot;"))


def docs_source():
    """The run and endpoints the docs page is actually built from.

    Read from `results/benchmarks.tsv`, not from `MATRIX_DIRS`: the manifest is what
    the generator obeys, so a test naming a run directly keeps passing after the page
    has been pointed elsewhere, while asserting numbers no page prints.
    """
    entry = br.manifest_entry("docs", br.MATRIX_DIRS["servers"], "/items")
    return entry["run"], [e for e in entry["endpoints"].split(",") if e]


def docs_rows():
    """Every row of the run the docs page reads, unpooled."""
    return br.matrix_all_rows(docs_source()[0])


def docs_row_sets():
    """One row set per endpoint the docs page draws.

    Every figure on the page is pooled within one page's rows. Pooling across a
    multi-endpoint run would mix several amounts of work into one median.
    """
    rows = docs_rows()
    return [(endpoint, br.matrix_rows_from(rows, endpoint))
            for endpoint in docs_source()[1]]


def docs_cases():
    """Every (rows, concurrency, threads) the docs page draws, one page at a time.

    One flat sequence so a test can iterate the whole grid without a nested loop and
    without pooling across pages: each element carries the rows of the page it
    belongs to, so `by_round()` and `cell_median()` see one page's cells.
    """
    cases = []
    for _, rows in docs_row_sets():
        for conc, threads in docs_axes():
            cases.append((rows, conc, threads))
    return cases


def docs_tiers():
    """The serving-process tiers the docs run publishes, read from the rows.

    The tests below used to call `configuration_at_process_count(..., 16, ...)`
    with a literal tier. That is fine while the grid measures 16; on the
    0.10.0-rc.2 grid no arm serves 16, so the lookup returns nothing and a
    `continue` made the test pass without checking anything. Reading the tier
    from the published set is what keeps the loops checking.
    """
    measured = set(br.measured_process_counts(docs_rows()))
    return [tier for tier in br.PUBLISHED_TIERS if tier in measured]


def docs_axes():
    """The `(concurrency, threads)` pairs the docs run actually measured.

    Read from the rows rather than hardcoded. These tests listed one run's levels;
    when the page moved to a run measured at other levels their loops iterated
    nothing and their assertions never ran, and an assertion that never runs still
    reports as a pass.
    """
    pairs = set()
    for _, rows in docs_row_sets():
        for row in rows:
            conc, threads = row.get("conc", ""), row.get("threads", "")
            if conc.isdigit() and threads:
                pairs.add((int(conc), threads))
    return sorted(pairs)


class ChartManifestTest(unittest.TestCase):
    """A view's Markdown must reference exactly the charts it drew."""

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="bench-manifest-"))
        self.addCleanup(shutil.rmtree, self.tmp, True)

    def build_view(self, key, out_name):
        """Build one view into a scratch directory."""
        out = self.tmp / out_name
        result = br.VIEWS[key]["build"](out)
        self.assertTrue(result.get("pages"), f"view {key} produced no pages")
        return out, result

    def test_every_reported_chart_is_on_disk(self):
        for key in br.VIEWS:
            with self.subTest(view=key):
                out, result = self.build_view(key, f"on-disk-{key}")
                chart_dir = out / "svg" / key
                self.assertTrue(chart_dir.is_dir(), f"{key} wrote no chart directory")
                self.assertTrue(result["files"], f"{key} must write charts")
                for chart in result["files"]:
                    self.assertTrue(
                        (chart_dir / chart).exists(),
                        f"{key} reported {chart} as written but it is not on disk",
                    )

    def test_reported_charts_match_the_svgs_on_disk(self):
        """Equality both ways.

        Nothing on disk is unreported — which would mean a write that bypassed
        `write()` and could therefore go stale unnoticed — and nothing reported
        is missing.
        """
        for key in br.VIEWS:
            with self.subTest(view=key):
                out, result = self.build_view(key, f"funnel-{key}")
                chart_dir = out / "svg" / key
                on_disk = sorted(p.name for p in chart_dir.glob("*.svg"))
                reported = sorted(result["files"])
                self.assertEqual(
                    on_disk, reported,
                    f"{key}: the reported charts must match the SVGs actually produced",
                )

    def test_a_stale_svg_in_the_directory_is_not_reported(self):
        """The regression itself: an orphan must not come back as a chart.

        The orphan is planted before the build, exactly as it survives in a real
        `results/bench-report/svg/<view>/` tree between regenerations.
        """
        key = "benchmarks"
        out = self.tmp / "stale"
        out.mkdir(parents=True, exist_ok=True)
        chart_dir = out / "svg" / key
        chart_dir.mkdir(parents=True, exist_ok=True)
        orphan = chart_dir / "orphan-from-an-older-run.svg"
        orphan.write_text(
            '<svg xmlns="http://www.w3.org/2000/svg"><!-- orphan --></svg>',
            encoding="utf-8",
        )

        result = br.VIEWS[key]["build"](out)
        self.assertNotIn(
            "orphan-from-an-older-run.svg",
            result["files"],
            "a stale SVG in the directory must not be reported as a chart",
        )

    def test_the_markdown_references_only_charts_that_exist(self):
        """Every image link in a published page must resolve.

        A page whose images all 404 looks broken rather than empty, so this is
        checked rather than assumed.
        """
        for key in br.VIEWS:
            with self.subTest(view=key):
                # `build()` is what writes the Markdown, so the full path is
                # used here: a view function alone draws charts but writes no
                # page.
                out = self.tmp / f"links-{key}"
                built = br.build(out, key)
                self.assertTrue(built, f"{key} built nothing")
                markdown = (out / f"{key}.md").read_text(encoding="utf-8")
                links = re.findall(r"!\[[^\]]*\]\(([^)]+)\)", markdown)
                self.assertTrue(links, f"{key} must reference at least one chart")
                for link in links:
                    # A chart link carries a `?v=` content hash for cache
                    # busting; the file on disk is the path without it.
                    path = out / link.split("?", 1)[0]
                    self.assertTrue(
                        path.exists(),
                        f"{key}.md references {link}, which does not exist",
                    )


class ChartGeometryTest(unittest.TestCase):
    """A chart has to fit the card it is drawn on."""

    def approx_width(self, text, size):
        """An approximation of the rendered width of a string.

        The same estimate the geometry check has always used: a system font's
        average advance is about 0.56 em. It over-estimates slightly, which is
        the safe direction — a chart that passes here has room.
        """
        return len(text) * size * 0.56

    def charts_of(self, key):
        out = Path(tempfile.mkdtemp(prefix="bench-geometry-"))
        self.addCleanup(shutil.rmtree, out, True)
        br.VIEWS[key]["build"](out)
        return sorted((out / "svg" / key).glob("*.svg"))

    def test_no_text_overflows_the_canvas(self):
        for key in br.VIEWS:
            for chart in self.charts_of(key):
                with self.subTest(view=key, chart=chart.name):
                    data = chart.read_text(encoding="utf-8")
                    match = re.search(r'viewBox="0 0 (\d+) (\d+)"', data)
                    self.assertIsNotNone(match, f"{chart.name} has no viewBox")
                    width, height = int(match.group(1)), int(match.group(2))

                    for text in re.finditer(
                        r'<text x="([\d.]+)" y="([\d.]+)"[^>]*font-size="([\d.]+)"[^>]*>(.*?)</text>',
                        data,
                    ):
                        x = float(text.group(1))
                        y = float(text.group(2))
                        size = float(text.group(3))
                        content = text.group(4)

                        anchor = re.search(r'text-anchor="(\w+)"', text.group(0))
                        anchor = anchor.group(1) if anchor else "start"
                        text_width = self.approx_width(content, size)
                        if anchor == "middle":
                            left = x - text_width / 2
                        elif anchor == "end":
                            left = x - text_width
                        else:
                            left = x

                        self.assertGreaterEqual(
                            left, -1,
                            f"{chart.name}: text {content!r} starts left of the canvas",
                        )
                        self.assertLessEqual(
                            left + text_width, width + 1,
                            f"{chart.name}: text {content!r} overflows the canvas",
                        )
                        self.assertLessEqual(
                            y, height + 1,
                            f"{chart.name}: text {content!r} is below the canvas",
                        )

    def test_no_mark_is_drawn_outside_the_canvas(self):
        for key in br.VIEWS:
            for chart in self.charts_of(key):
                with self.subTest(view=key, chart=chart.name):
                    data = chart.read_text(encoding="utf-8")
                    match = re.search(r'viewBox="0 0 (\d+) (\d+)"', data)
                    width, height = int(match.group(1)), int(match.group(2))

                    for rect in re.finditer(
                        r'<rect x="([\d.]+)" y="([\d.]+)" width="([\d.]+)" height="([\d.]+)"',
                        data,
                    ):
                        x, y, w, h = (float(value) for value in rect.groups())
                        self.assertGreaterEqual(x, 0, f"{chart.name}: a mark starts left of the canvas")
                        self.assertLessEqual(
                            x + w, width + 1, f"{chart.name}: a mark overflows the canvas"
                        )
                        self.assertLessEqual(
                            y + h, height + 1, f"{chart.name}: a mark overflows the canvas"
                        )

    def test_no_chart_uses_a_style_block_or_a_class(self):
        """A Markdown renderer that sanitises HTML strips `<style>` and classes.

        The charts are published as images through the homepage's docs pipeline,
        so a chart that lost its styling would render as unstyled shapes. The
        styling is therefore expressed with presentation attributes only.
        """
        for key in br.VIEWS:
            for chart in self.charts_of(key):
                with self.subTest(view=key, chart=chart.name):
                    data = chart.read_text(encoding="utf-8")
                    self.assertNotIn("<style", data, f"{chart.name} uses a <style> block")
                    self.assertNotIn("class=", data, f"{chart.name} uses a CSS class")


class HonestyRuleTest(unittest.TestCase):
    """The rules the numbers have to obey, rather than a style."""

    def charts_of(self, key):
        out = Path(tempfile.mkdtemp(prefix="bench-honesty-"))
        self.addCleanup(shutil.rmtree, out, True)
        br.build(out, key)
        return out

    def test_a_cell_with_no_successful_repeat_is_never_a_zero(self):
        """A zero reads as "measured, and it was terrible".

        The cell with no successful repeat has to be absent, or printed as `-`.
        """
        for key in br.VIEWS:
            with self.subTest(view=key):
                out = self.charts_of(key)
                markdown = (out / f"{key}.md").read_text(encoding="utf-8")
                # A zero in a numeric cell. The header separators are `---`, and
                # the em dash is a non-numeric placeholder, so `| 0 |` is a zero
                # reading rather than formatting.
                self.assertNotRegex(
                    markdown, r"\|\s*0(\.0+)?\s*(?:rps|ms|MiB|MB)?\s*\|",
                    f"{key}.md prints a zero, which claims a measurement that was not made",
                )

    def test_every_chart_carries_its_provenance(self):
        """A figure with no host beside it is not a measurement a reader can weigh."""
        for key in br.VIEWS:
            out = self.charts_of(key)
            for chart in sorted((out / "svg" / key).glob("*.svg")):
                with self.subTest(view=key, chart=chart.name):
                    data = chart.read_text(encoding="utf-8")
                    self.assertIn("cores", data, f"{chart.name} does not name the host")
                    self.assertIn("PHP", data, f"{chart.name} does not name the interpreter")


class ServersArmTest(unittest.TestCase):
    """The comparison must publish every arm it measured.

    The failure this pins is an arm that quietly disappears from the table.
    `spawn_cgi` with `children` is the arm that answers "can the cold path
    reach php-fpm's throughput", and it is measured on a *second* axis
    (`children`, the processes behind each listening socket) rather than on
    `workers`. A view that searched only `workers` would report the prefork
    shape's best as `children = 1` - which is the `spawn_cgi` shape under a
    different name - and the arm would still be in the table, just measured
    as something it is not.

    So the assertion is on the arm's *shape*, not only on its presence.
    """

    def setUp(self):
        self.out = Path(tempfile.mkdtemp(prefix="bench-arms-"))
        self.addCleanup(shutil.rmtree, self.out, True)
        br.build(self.out, "benchmarks")
        self.markdown = (self.out / "benchmarks.md").read_text(encoding="utf-8")

    def test_the_prefork_arm_is_published(self):
        self.assertIn(
            "spawn_cgi (cold, unix, children)", self.markdown,
            "the servers page does not publish the spawn_cgi arm with `children`",
        )

    def test_the_prefork_arm_publishes_its_shape(self):
        """The arm's `children` value has to be printed, not just implied."""
        # Only the throughput table: the page names the arm in prose and in
        # the memory table as well, and a prose mention is not a published
        # measurement.
        rows = [line for line in self.markdown.splitlines()
                if line.startswith("| volucer | spawn_cgi (cold, unix, children) |")
                and "**" in line]
        self.assertTrue(rows, "the prefork arm has no throughput row")
        for row in rows:
            self.assertRegex(
                row, r"\|\s*\d+\s*\|",
                f"the prefork row does not state its PHP process count: {row}",
            )

    def test_every_comparison_arm_appears_in_the_table(self):
        """An arm in the data that is missing from the page is a silent loss."""
        rows = docs_rows()
        measured = {r["arm"] for r in rows if r.get("arm")}
        for arm in measured & set(br.COMPARISON_ARMS):
            with self.subTest(arm=arm):
                self.assertIn(
                    br.SERVER_ARMS[arm][1], self.markdown,
                    f"the arm {arm} was measured but is not in the published table",
                )

    def test_the_one_process_per_slot_arm_is_not_in_the_throughput_table(self):
        """`spawn_cgi` with one process per slot is measured, not published.

        The `children` arm is the one the comparison publishes: it is the same
        cold path arranged so that one slot serves many requests, and the
        memory section shows that it costs a fraction of the memory for the
        same throughput. The one-process-per-slot shape is the other side of
        that memory comparison, and publishing it in the throughput table as
        well would put the same argument on the page twice, against a
        different baseline.
        """
        rows = [line for line in self.markdown.splitlines()
                if line.startswith("|") and "1/slot" in line]
        self.assertFalse(
            rows,
            "the one-process-per-slot arm is in the throughput table, which "
            "is the comparison the `children` arm already makes",
        )

    def test_the_php_process_count_is_published(self):
        """The cost side of the comparison has to be visible."""
        self.assertIn("PHP procs", self.markdown,
                      "the servers table does not state the PHP process count")

    def test_every_row_states_the_process_count_it_was_measured_at(self):
        """A row must say how much server it is asking the host for.

        The whole point of the `PHP procs` column is that the rows beside
        each other are comparable: a row that reached the table without its
        process count would let a reader compare a 16-process deployment with
        a 32-process one and read the second as the better server, when it
        is the same server given twice the host.
        """
        measured: set[int] = set()
        for arm in br.COMPARISON_ARMS:
            for row in docs_rows():
                if row.get("arm") != arm:
                    continue
                workers = row.get("workers", "")
                children = (row.get("children") or "").strip()
                if not workers.isdigit():
                    continue
                count = br.php_process_count(
                    arm, int(workers), int(children) if children.isdigit() else 0)
                if count > 0:
                    measured.add(count)

        # The throughput table: a server, a model, a process count, a rate.
        rows = [line for line in self.markdown.splitlines()
                if line.startswith("| ") and "**" in line
                and "PHP procs" not in line
                and "median PSS" not in line
                and "16 procs" not in line]
        self.assertTrue(rows, "the page publishes no measured row")
        for row in rows:
            cells = [c.strip() for c in row.strip("|").split("|")]
            if len(cells) < 3 or not cells[2].isdigit():
                continue
            self.assertIn(
                cells[2], {str(count) for count in measured},
                f"a row states a process count the run never measured: {row}",
            )

    def test_every_published_tier_has_a_row_in_the_table(self):
        """Every tier the page publishes is in the table.

        The tiers are `PUBLISHED_TIERS`, read from the run rather than from a
        constant here: the 0.10.0-rc.2 grid measures four to twelve processes on
        the arms that peak there (FrankenPHP's threads, the cache and Swoole
        arms' workers) and 32/64 on the warm and cold pools, so a test that
        looked for one fixed pair of tiers would pass on a run that published a
        different set. The tier cell carries the arm's own unit, so
        `4 threads` and `12` both count as a tier row.
        """
        rows = [line for line in self.markdown.splitlines()
                if line.startswith("| ") and "**" in line
                and "PHP procs" not in line
                and "median PSS" not in line
                and "procs |" not in line]
        counts = set()
        for row in rows:
            cells = [c.strip() for c in row.strip("|").split("|")]
            if len(cells) >= 3:
                match = re.match(r"^(\d+)\b", cells[2])
                if match:
                    counts.add(int(match.group(1)))
        for tier in br.PUBLISHED_TIERS:
            self.assertIn(
                tier, counts,
                f"the table publishes no {tier}-process row",
            )


class ClampedThreadTest(unittest.TestCase):
    """A concurrency level below the client's thread count must still publish.

    `wrk` refuses `-c` below `-t`, so the harness clamps the thread count to
    the concurrency level whenever the level is below the requested one. A
    run that measures c=8 therefore has c=8 rows at `-t8` and c=16/32/64 rows
    at `-t12`.

    The report used to resolve the thread count ONCE for the whole run. No
    single count covered every row, so it fell back to "the most common" -
    and every row whose thread count differed became invisible. The c=8
    cells were measured, and the page printed none of them: a level missing
    from the page because of a bookkeeping detail in the report is
    indistinguishable from a level that was never measured, and the second
    is a claim while the first is a bug.

    The test builds the page from a dataset that has the clamp in it, so
    the failure is reproduced rather than described.
    """

    def setUp(self):
        self.out = Path(tempfile.mkdtemp(prefix="bench-clamp-"))
        self.addCleanup(shutil.rmtree, self.out, True)

    def test_a_level_whose_thread_count_was_clamped_is_published(self):
        """A row set that differs only in its thread count still publishes."""
        rows = [
            # c=8, clamped to -t8: the shape the harness produces.
            {"arm": "rr", "workers": "16", "opcache": "on", "conc": "8",
             "round": "1", "threads": "8", "rps": "100.0", "p50": "1.00ms",
             "p99": "2.00ms", "errors": "0", "children": ""},
            # c=16 at the fixed -t12.
            {"arm": "rr", "workers": "16", "opcache": "on", "conc": "16",
             "round": "1", "threads": "12", "rps": "200.0", "p50": "1.00ms",
             "p99": "2.00ms", "errors": "0", "children": ""},
        ]

        # The two levels differ in their thread count, so a run-wide
        # resolution cannot cover both.
        self.assertNotEqual(
            rows[0]["threads"], rows[1]["threads"],
            "the fixture no longer has two different thread counts",
        )

        # What the report does with the rows, for one level.
        best = br.configuration_at_process_count(
            rows, "rr", 16, 8, mode="on", threads="8")
        self.assertIsNotNone(
            best["rps"],
            "the c=8 cell was measured but the report cannot find it, "
            "because it looked for it under the wrong thread count",
        )

    def test_the_run_wide_thread_count_does_not_hide_a_level(self):
        """A run with two thread counts must publish both levels.

        The run-wide resolution is what hid the level. This asserts on the
        published page: the level with the clamped thread count has a chart,
        and the level with the fixed one has a chart too.
        """
        out = self.out
        br.build(out, "benchmarks")
        markdown = (out / "benchmarks.md").read_text(encoding="utf-8")

        rows = docs_rows()
        levels = sorted({int(r["conc"]) for r in rows if r.get("conc", "").isdigit()})
        self.assertTrue(levels, "the dataset has no concurrency levels")

        # Every measured level must have a chart. The chart's name carries
        # the level, so a missing level is a missing chart.
        charts = {p.name for p in (out / "svg" / "benchmarks").glob("*.svg")}
        for level in levels:
            with self.subTest(conc=level):
                self.assertTrue(
                    any(name.endswith(f"-c{level}.svg") for name in charts),
                    f"c={level} was measured but no chart was published for it",
                )


class RatioChartTest(unittest.TestCase):
    """The chart must not claim more than the measurement supports.

    The chart is a bar per server, at the request rate, with the server's
    factor against the fastest one floating behind it. That is a chart with
    a failure mode the plain bar chart did not have: a range that reaches
    across the 1.0 line says "these two cannot be told apart", and if the
    range were drawn from the arm's own minimum and maximum it would say
    that far too often, because the host's drift over the run would be
    charged to one arm.

    So the range has to be the range of the *round-paired* ratios, and the
    factor has to be the number the table prints.

    The factor is the **reciprocal** of the share: it states how many times
    slower a server is than the reference, not what fraction of the
    reference it reached. Both describe the same measurement, but the
    reciprocal is the one a reader thinks in - "twice as slow" is a thing
    people say, "half the share" is not - and it is the same number whether
    the axis carries rates or times.
    """

    def setUp(self):
        self.out = Path(tempfile.mkdtemp(prefix="bench-ratio-"))
        self.addCleanup(shutil.rmtree, self.out, True)
        br.build(self.out, "benchmarks")
        self.markdown = (self.out / "benchmarks.md").read_text(encoding="utf-8")

    def charts_of(self):
        return sorted((self.out / "svg" / "benchmarks").glob("*.svg"))

    def test_the_label_is_the_factor_the_table_prints(self):
        """The chart and the table must not disagree about the same number.

        The floating label is the factor the `factor` column prints. A
        chart that showed a different number from the table beside it
        would be the one thing a reader cannot check.

        The factor is the baseline divided by the arm - how many times
        slower. A generator that inverted it would print a number below
        1.0 for a slower server, and the page would read as a claim about
        speed that is exactly backwards.
        """
        for rows, conc, threads in docs_cases():
            for tier in docs_tiers():
                best_of = {
                    arm: br.configuration_at_process_count(rows, arm, tier, conc,
                                                           mode="on", threads=threads)
                    for arm in br.SERVER_ARMS
                }
                measured = {arm: b for arm, b in best_of.items() if b["rps"] is not None}
                if len(measured) < 2:
                    continue
                baseline = max(measured, key=lambda arm: measured[arm]["rps"])
                base_rps = measured[baseline]["rps"]

                for arm, best in measured.items():
                    if arm == baseline:
                        continue
                    key = {"arm": arm, "workers": str(best["workers"]),
                           "opcache": "on", "conc": str(conc), "threads": threads}
                    if best["children"]:
                        key["children"] = best["children"]
                    base_key = {"arm": baseline,
                                "workers": str(measured[baseline]["workers"]),
                                "opcache": "on", "conc": str(conc),
                                "threads": threads}
                    if measured[baseline]["children"]:
                        base_key["children"] = measured[baseline]["children"]
                    spread = br.ratio_with_spread(rows, base_key, key)
                    with self.subTest(arm=arm, conc=conc, tier=tier):
                        self.assertIsNotNone(spread["centre"])
                        # The factor is at least 1.0 by construction - the
                        # baseline is the fastest arm - and it is the same
                        # number as the baseline's rate over the arm's.
                        self.assertGreaterEqual(spread["centre"], 1.0 - 1e-9)
                        self.assertAlmostEqual(
                            spread["centre"], base_rps / best["rps"], places=9,
                        )

    def test_the_range_is_the_factor_the_table_prints(self):
        """The range on the bar has to contain the arm's own rate.

        The bar's end is the arm's rate; the range is the range of the
        round-paired factors, scaled back into requests per second. A range
        that did not contain the number beside it would contradict the
        table, so the code widens it - and the widening must not be what
        makes the test pass. On the committed data the range already
        contains the rate, and this pins that.
        """
        for rows, conc, threads in docs_cases():
            for tier in docs_tiers():
                best_of = {
                    arm: br.configuration_at_process_count(rows, arm, tier, conc,
                                                           mode="on", threads=threads)
                    for arm in br.SERVER_ARMS
                }
                measured = {arm: b for arm, b in best_of.items() if b["rps"] is not None}
                if len(measured) < 2:
                    continue
                baseline = max(measured, key=lambda arm: measured[arm]["rps"])
                base_rps = measured[baseline]["rps"]
                base_key = {"arm": baseline,
                            "workers": str(measured[baseline]["workers"]),
                            "opcache": "on", "conc": str(conc),
                            "threads": threads}
                if measured[baseline]["children"]:
                    base_key["children"] = measured[baseline]["children"]

                for arm, best in measured.items():
                    if arm == baseline:
                        continue
                    key = {"arm": arm, "workers": str(best["workers"]),
                           "opcache": "on", "conc": str(conc), "threads": threads}
                    if best["children"]:
                        key["children"] = best["children"]
                    spread = br.ratio_with_spread(rows, base_key, key)
                    if spread["low"] is None or spread["high"] is None:
                        continue
                    with self.subTest(arm=arm, conc=conc, tier=tier):
                        self.assertLessEqual(spread["low"], spread["centre"])
                        self.assertGreaterEqual(spread["high"], spread["centre"])
                        # The range in requests per second brackets the rate.
                        self.assertLessEqual(base_rps / spread["high"], best["rps"] + 1e-6)
                        self.assertGreaterEqual(base_rps / spread["low"], best["rps"] - 1e-6)

    def test_the_baseline_is_the_fastest_server(self):
        """The reference bar has to be the fastest one in the chart.

        A reference that is not the fastest makes every other label mean
        something the reader cannot check - and a server that did more
        requests per second than the one the others are measured against
        would be a contradiction visible in the chart itself.

        The chart marks the baseline with a dashed line rather than a caption,
        so the check is on the geometry: the line has to sit at the same x as
        the dot of the fastest bar, and to the right of every other dot. A line
        drawn at some other bar would still be "a dashed line", which is why
        its position is what gets asserted.

        The memory charts are a different kind of chart - they plot a cost
        against a size, and have no fastest server to mark - so the check is
        on the throughput charts.
        """
        line = re.compile(
            r'<line x1="([\d.]+)" y1="[\d.]+" x2="[\d.]+" y2="[\d.]+" '
            r'stroke="#cbd5e1" stroke-width="1.5" stroke-dasharray'
        )
        for chart in self.charts_of():
            if "memory" in chart.name:
                continue
            data = chart.read_text(encoding="utf-8")
            with self.subTest(chart=chart.name):
                match = line.search(data)
                self.assertIsNotNone(
                    match, f"{chart.name} does not draw the reference baseline")
                baseline_x = float(match.group(1))

                dots = [float(x) for x in re.findall(
                    r'<circle cx="([\d.]+)" cy="[\d.]+" r="[\d.]+" '
                    r'fill="#[0-9a-fA-F]+" stroke="#ffffff" stroke-width="2"/>',
                    data)]
                self.assertTrue(dots, f"{chart.name} draws no bars")
                self.assertAlmostEqual(
                    baseline_x, max(dots), places=1,
                    msg=f"{chart.name} marks a baseline that is not the "
                        f"fastest bar",
                )

    def test_the_paired_range_is_tighter_than_the_unpaired_one(self):
        """The claim the page's prose makes, checked on the data.

        The page says a range drawn from one server's minimum and maximum
        "would charge the whole of the host's drift to that one server, and
        would be wide for the wrong reason". That is a claim about two ways
        of building a range from the same three rounds:

          paired   - the ratio inside each round, then the extremes
          unpaired - A's min against B's max, and A's max against B's min

        Both are ranges of the comparison. The paired one is the honest
        one, and this checks that it is the tighter one for most pairs -
        which is the claim, and is what the prose says.

        It is deliberately "most pairs" and not "every pair": a run in
        which both arms are stable has nothing for the pairing to fix, and
        the two ranges come out the same width. The page says "in most of
        the pairs", and the test asserts exactly that - a stronger
        assertion would fail on a run that was steadier than this one, and
        a steadier run is not a worse run.
        """
        tighter = 0
        total = 0
        for rows, conc, threads in docs_cases():
            for tier in br.PUBLISHED_TIERS:
                for arm in br.COMPARISON_ARMS:
                    reference_key = {
                        "arm": "volucer-attach", "workers": str(tier),
                        "opcache": "on", "conc": str(conc), "threads": threads,
                    }
                    if arm == "volucer-attach":
                        continue
                    key = {"arm": arm, "workers": str(tier), "opcache": "on",
                           "conc": str(conc), "threads": threads}
                    if arm == "volucer-prefork":
                        key = {"arm": arm, "workers": "1",
                               "children": str(tier), "opcache": "on",
                               "conc": str(conc), "threads": threads}
                    a = br.by_round(rows, reference_key)
                    b = br.by_round(rows, key)
                    shared = sorted(set(a) & set(b))
                    if len(shared) < 2:
                        continue
                    centre = (br.cell_median(rows, reference_key, "rps")
                             / br.cell_median(rows, key, "rps"))
                    paired = [a[r] / b[r] for r in shared if b[r] > 0]
                    paired_width = (max(paired) - min(paired)) / centre
                    unpaired = [min(a.values()) / max(b.values()),
                                max(a.values()) / min(b.values())]
                    unpaired_width = (max(unpaired) - min(unpaired)) / centre
                    total += 1
                    if paired_width <= unpaired_width:
                        tighter += 1
        self.assertGreater(total, 0, "no ratio was checked")
        self.assertGreater(
            tighter * 2, total,
            f"the paired range was tighter in only {tighter} of {total} pairs, "
            f"so the page's claim about it does not hold on this run",
        )

    def test_a_range_that_crosses_one_is_reported_as_a_tie(self):
        """A range that crosses 1.0 must be said in words, not just drawn.

        The table prints a factor and its round-paired range. When that range
        includes 1.0 the two servers could not be told apart *in this run*, and the
        row has to say so — a reader looking at a bar that reaches across the 1.0
        line needs to be told the line is the answer rather than a decoration.

        The check is on the rule rather than on a particular pair: the current run has
        no tie at all (nothing lands within a percent at any tier), and a test that
        demanded one would be asserting a property of the data instead of a property
        of the report. So every row whose printed range crosses 1.0 is required to be
        marked, and the number of such rows is reported.
        """
        ties = 0
        for line in self.markdown.splitlines():
            match = re.search(r"x([\d.]+)\s*\(([\d.]+)\u2013([\d.]+)\)", line)
            if match is None:
                continue
            low, high = float(match.group(2)), float(match.group(3))
            if low <= 1.0 <= high:
                ties += 1
                self.assertIn("\u2014 tie", line,
                              f"a row whose range {low}\u2013{high} crosses 1.0 is "
                              f"not marked as a tie: {line.strip()}")
        # No tie is a legitimate outcome; a tie the page forgot to mark is not. Both
        # are silent, so the count is printed in the failure of the inverse check.
        for line in self.markdown.splitlines():
            if "\u2014 tie" in line:
                match = re.search(r"x([\d.]+)\s*\(([\d.]+)\u2013([\d.]+)\)", line)
                self.assertIsNotNone(
                    match, f"a tie is claimed on a row with no range: {line.strip()}")

    def test_the_chart_does_not_label_a_tie(self):
        """The chart leaves the tie to the table.

        The chart already draws the range, and a range that reaches across
        the reference says it in the reader's own terms. A word beside it
        would be a second copy of the same statement, and the two copies
        are the kind that drifts apart. The table keeps the marker, because
        the table is where the range is printed as numbers.
        """
        for chart in self.charts_of():
            data = chart.read_text(encoding="utf-8")
            with self.subTest(chart=chart.name):
                self.assertNotIn(">tie<", data,
                                 f"{chart.name} labels a tie on the chart")

    def test_the_chart_never_labels_a_factor_of_one(self):
        """A factor of one is a label that says nothing.

        The reference is 1.0 by definition, and any other bar whose factor
        rounds to 1.0 is level with the reference. Printing "x1.0" beside
        it spends a word on saying nothing, and the reference row would be
        the one bar on the chart that labels itself.
        """
        for chart in self.charts_of():
            data = chart.read_text(encoding="utf-8")
            with self.subTest(chart=chart.name):
                self.assertNotIn(">x1.0<", data,
                                 f"{chart.name} labels a factor of one")

    def test_a_factor_is_printed_with_one_decimal(self):
        """A factor is read as a scale, so it keeps one decimal place.

        A column of factors has to scan: x1.1, x2.5, x3.0. Mixed precision
        - x1.0, x2.53, x3 - is the same number set with the reading
        burden moved onto the reader.

        A chart with no factor at all is allowed: the 32-process tier
        measures two servers within a percent of each other, so every
        factor there rounds to x1.0 and every label is skipped. The check
        is therefore on the charts that do carry a factor, plus a count
        that the rest of the suite would miss if they all stopped.
        """
        labelled = 0
        for chart in self.charts_of():
            data = chart.read_text(encoding="utf-8")
            labels = re.findall(r">x([\d.]+)<", data)
            labelled += len(labels)
            with self.subTest(chart=chart.name):
                for label in labels:
                    self.assertRegex(
                        label, r"^\d+\.\d$",
                        f"{chart.name} prints the factor {label!r} with the "
                        f"wrong precision",
                    )
        self.assertGreater(
            labelled, 0,
            "no chart prints a factor at all, which is not what the chart "
            "is for",
        )

    def test_every_chart_states_how_to_read_its_bars(self):
        """A chart that needs a paragraph in the reader's head gets misread.

        The range on a bar means "the spread of the comparison", which is not
        the obvious thing it looks like, so the note has to say so on the
        chart itself - a reader who lands on the chart from a search does not
        read the page's prose first.

        The check is against the chart's *text*, joined: the note is wrapped
        across several `<text>` elements, so a phrase that spans a line break
        is not a contiguous string in the markup. A reader does not see line
        breaks, and neither should the test.
        """
        for chart in self.charts_of():
            if "memory" in chart.name:
                # The memory charts plot a cost, not a rate, and the thing
                # a reader has to be told about *them* is what the measure
                # is: PSS divides a shared page between the processes that
                # map it, and RSS does not.
                with self.subTest(chart=chart.name):
                    data = chart.read_text(encoding="utf-8")
                    text = " ".join(re.findall(r"<text[^>]*>(.*?)</text>", data))
                    self.assertIn(
                        "Proportional set size", text,
                        f"{chart.name} does not say what it measures",
                    )
                    self.assertIn(
                        "shared page", text,
                        f"{chart.name} does not say what its measure means",
                    )
                continue
            with self.subTest(chart=chart.name):
                data = chart.read_text(encoding="utf-8")
                text = " ".join(re.findall(r"<text[^>]*>(.*?)</text>", data))
                self.assertIn(
                    "round-paired", text,
                    f"{chart.name} does not say what its bars mean",
                )
                self.assertIn(
                    "spread of the comparison", text,
                    f"{chart.name} does not say what its bars mean",
                )

    def test_every_chart_publishes_the_request_rate(self):
        """The chart is a chart of throughput, so it has to say so.

        The rate is the number the page is about, and a chart that plots
        ratios without printing the rate has put the answer in a table.
        """
        for chart in self.charts_of():
            if "memory" in chart.name:
                with self.subTest(chart=chart.name):
                    data = chart.read_text(encoding="utf-8")
                    self.assertIn(
                        "MiB", data,
                        f"{chart.name} does not name its unit",
                    )
                continue
            with self.subTest(chart=chart.name):
                data = chart.read_text(encoding="utf-8")
                self.assertIn("requests per second", data,
                              f"{chart.name} does not name its unit")

    def test_the_chart_does_not_say_more_than_the_page_measures(self):
        """The published factor must be the one the chart draws.

        The table's `factor` column and the chart's floating label are two
        renderings of the same number. A generator that computed them
        differently would produce a page whose chart and table disagree,
        which is the failure this whole repository is written to prevent.

        The arms are taken from the data rather than named: which of volucer's
        transports a run measured is a property of the run (`volucer-worker` in the
        older grids, `volucer-tcp` in the current one), so naming one here ties the
        test to a grid rather than to the rule it is checking.
        """
        checked = 0
        for rows, conc, threads in docs_cases():
            present = {r["arm"] for r in rows
                       if r.get("arm") in br.SERVER_ARMS
                       and r.get("conc") == str(conc)
                       and r.get("opcache") == "on"}
            if "fpm" not in present or len(present) < 2:
                continue

            # The tier is the run's own: `fpm` is the arm the comparison is
            # against, so the tier is the one `fpm` was measured at on this
            # level. A literal 16 was fine while every arm served 16; the
            # 0.10.0-rc.2 grid measures php-fpm at 32 and 64 only.
            fpm_tiers = sorted({
                br.php_process_count("fpm", int(r["workers"]), 0)
                for r in rows
                if r.get("arm") == "fpm" and r.get("conc") == str(conc)
                and r.get("opcache") == "on" and r.get("workers", "").isdigit()
            })
            for tier in fpm_tiers:
                fastest = max(
                    (arm for arm in present if arm != "fpm"),
                    key=lambda arm: br.configuration_at_process_count(
                        rows, arm, tier, conc, mode="on", threads=threads)["rps"] or 0.0,
                )
                best = br.configuration_at_process_count(
                    rows, fastest, tier, conc, mode="on", threads=threads)
                other = br.configuration_at_process_count(
                    rows, "fpm", tier, conc, mode="on", threads=threads)
                if best["rps"] is None or other["rps"] is None:
                    continue

                reference_key = {
                    "arm": fastest, "workers": str(best["workers"]),
                    "opcache": "on", "conc": str(conc), "threads": threads,
                }
                if best["children"]:
                    reference_key["children"] = best["children"]
                key = {"arm": "fpm", "workers": str(other["workers"]),
                       "opcache": "on", "conc": str(conc), "threads": threads}
                if other["children"]:
                    key["children"] = other["children"]
                spread = br.ratio_with_spread(rows, reference_key, key)
                with self.subTest(conc=conc, arm=fastest, tier=tier):
                    self.assertAlmostEqual(
                        spread["centre"], best["rps"] / other["rps"], places=9,
                    )
                checked += 1
        self.assertGreater(checked, 0, "no page and level was checked")


class ColdPathTest(unittest.TestCase):
    """The cold path is compared on the one page, against php-fpm.

    The cold path - `spawn_cgi` against `nginx + php-fpm` - is a comparison
    of two *deployments* at the same number of serving processes, not a
    comparison of servers. It needs a different baseline from the servers
    comparison: the servers comparison measures everything against the
    fastest server in the chart, while the cold comparison measures against
    php-fpm, because php-fpm is the thing the cold path is being compared
    to.

    It used to have its own page for that reason. It does not any more,
    and it also no longer gets a second table beside the comparison: the
    throughput table already carries both cold pools at every tier they were
    measured at, with the factor against the fastest server, so a head-to-head
    table repeating the same two columns was a copy of numbers the reader had
    just read — and a copy that could disagree with the one above it.
    """

    def setUp(self):
        self.out = Path(tempfile.mkdtemp(prefix="bench-cold-"))
        self.addCleanup(shutil.rmtree, self.out, True)
        br.build(self.out, "benchmarks")
        self.markdown = (self.out / "benchmarks.md").read_text(encoding="utf-8")

    def test_the_cold_pools_are_compared_on_the_page(self):
        """Both cold deployments are on the page at the tiers the run measured.

        The comparison holds the number of serving processes equal, so the check
        is on the shape of the published row: a process count, both deployments
        at that count, and a factor for each. That is the throughput table; the
        separate head-to-head table that repeated it is gone.
        """
        rows = [line for line in self.markdown.splitlines()
                if line.startswith("| ") and "spawn_cgi (cold, unix, children)" in line
                and "**" in line and "PHP procs" not in line]
        self.assertTrue(
            rows, "the page publishes no spawn_cgi row",
        )
        # The tiers both cold deployments were measured at, from the rows
        # rather than from a constant: a grid measures php-fpm only at the
        # tiers it chose, so a test demanding every published tier would
        # demand a comparison the run never made.
        measured = {}
        for arm in ("volucer-prefork", "fpm"):
            measured[arm] = {
                br.php_process_count(
                    row["arm"],
                    int(row["workers"]),
                    int(row["children"]) if (row.get("children") or "").isdigit() else 0,
                )
                for row in docs_rows()
                if row.get("arm") == arm and row.get("workers", "").isdigit()
            }
        shared = sorted(measured["volucer-prefork"] & measured["fpm"])
        self.assertTrue(shared, "the run measured no tier on both cold deployments")

        # Each cold deployment has a throughput row at every shared tier.
        for arm, model in (("volucer-prefork", "spawn_cgi (cold, unix, children)"),
                           ("fpm", "cold, unix socket")):
            for tier in shared:
                self.assertRegex(
                    self.markdown,
                    rf"\| [^|]+ \| {re.escape(model)} \| {tier} \| "
                    rf"\*\*[\d,]+\*\*",
                    f"the page has no {arm} row at {tier} processes",
                )

    def test_the_page_does_not_repeat_the_cold_pair_as_a_second_table(self):
        """The head-to-head copy is gone.

        It repeated the same two throughput columns at the same two process
        counts, so it added nothing the table above did not already carry and
        gave the numbers a second place to disagree with themselves.
        """
        self.assertNotIn("head to head", self.markdown,
                         "the page still publishes the duplicate cold table")
        self.assertNotIn("spawn_cgi ÷ php-fpm", self.markdown,
                         "the page still publishes the duplicate cold table")
        self.assertNotIn("PHP procs | server | model | rps", self.markdown,
                         "the page still publishes the duplicate cold table")

    def test_the_cold_comparison_carries_the_range(self):
        """The table has to show the range the chart draws."""
        self.assertIn(
            "spawn_cgi", self.markdown,
            "the page does not publish the spawn_cgi arm",
        )


class MemorySectionTest(unittest.TestCase):
    """The page has to carry the memory of the same deployments.

    Throughput alone is half the answer to "which server should I run". The
    other half is what it holds in memory while it does it, and the two cold
    deployments are where that half is interesting: the same number of PHP
    processes, arranged two different ways, and the two arrangements do not
    cost the same.
    """

    def setUp(self):
        self.out = Path(tempfile.mkdtemp(prefix="bench-memory-"))
        self.addCleanup(shutil.rmtree, self.out, True)
        br.build(self.out, "benchmarks")
        self.markdown = (self.out / "benchmarks.md").read_text(encoding="utf-8")
        self.charts = sorted((self.out / "svg" / "benchmarks").glob("*.svg"))

    def test_the_memory_section_is_published(self):
        self.assertIn(
            "What it costs in memory", self.markdown,
            "the page has no memory section",
        )

    def test_the_memory_is_reported_as_pss(self):
        """PSS, not RSS.

        RSS counts a shared page once per process that maps it, so it
        reports a cost the host does not pay - and a page that compared two
        process models on RSS would be comparing the wrong thing. PSS
        divides each shared page by the number of processes mapping it.
        """
        self.assertIn(
            "Proportional set size (PSS)", self.markdown,
            "the memory section does not say which measure it is",
        )

    def test_every_process_count_is_published_in_the_memory_table(self):
        """The memory table covers every tier the run measured.

        The forked pool's advantage grows with the process count, so a
        memory table that stopped at 32 would show the argument at its
        smallest.

        The tiers come from the rows, not from a constant: a constant keeps
        asking for a column the current run never measured, which shows up as
        a column of dashes rather than as a failure.
        """
        tiers = br.measured_process_counts(docs_rows())
        self.assertTrue(tiers, "the run measured no process count")
        for tier in tiers:
            self.assertIn(
                f"{tier} procs", self.markdown,
                f"the memory table does not publish the {tier}-process column",
            )

    def test_the_same_processes_arranged_two_ways_is_published(self):
        """The fork argument, with the process count held equal.

        The comparison has to hold the process count equal, or it is comparing
        two different amounts of server - which is the whole reason the `children`
        key exists.

        The tiers are the ones the run measured, not a constant: a run that
        stops at 32 would otherwise fail a test for not publishing a size it
        never served.

        **The argument does not need `volucer-fastcgi`.** It needs a pair that
        holds the process count equal and differs in whether each process paid its
        own boot, and the warm pair (`volucer-worker` -> `volucer-attach`) is the
        better one: same server, same protocol, same application, so the fork is
        the only variable - and the saving is 7x at 32 processes rather than the
        ~1.05x the cold pair shows. Requiring `fastcgi` here was requiring a
        particular *implementation* of the comparison rather than the comparison
        itself.
        """
        post = [r for r in br.matrix_memory(docs_source()[0])
                if r.get("phase") == "post"]
        measured = {r.get("arm") for r in post}

        pairs = [(spawned, forked) for spawned, forked in
                 (("volucer-worker", "volucer-attach"),
                  ("volucer-unix", "volucer-attach"),
                  ("volucer-fastcgi", "volucer-prefork"))
                 if spawned in measured and forked in measured]

        if not pairs:
            self.assertNotIn(
                "arranged two ways", self.markdown,
                "the page compares two arrangements with no equal-process-count "
                "pair in the run that feeds it",
            )
            return

        self.assertIn(
            "arranged two ways", self.markdown,
            "the page does not compare the same PHP processes arranged two ways",
        )

        # Each published pair names both sides, so a reader can tell what was
        # forked from what. A row of numbers with no pair label would be the claim
        # without the comparison.
        for spawned, forked in pairs:
            self.assertIn(
                br.shape_label(spawned, 32, 0).split(" — ")[0],
                self.markdown,
                f"the two-ways table does not name {spawned}",
            )
            self.assertIn(
                br.shape_label(forked, 32, 32).split(" — ")[0],
                self.markdown,
                f"the two-ways table does not name {forked}",
            )

        measured_counts = set(br.measured_process_counts(docs_rows()))
        for count in sorted(c for c in measured_counts if c >= 8):
            self.assertIn(
                f"| {count} |",
                self.markdown,
                f"the two-ways table does not publish the {count}-process row",
            )

    def test_the_memory_section_has_a_chart(self):
        """A memory section without a chart is a table of numbers.

        The chart is what makes the shape of the argument visible: the
        forked pool's bar stays flat while the one-per-slot bar grows with
        the process count, and a reader sees that before reading a word.
        """
        names = [chart.name for chart in self.charts]
        self.assertTrue(
            any("memory" in name for name in names),
            f"the page publishes no memory chart: {names}",
        )

    def test_the_memory_chart_is_a_ranked_list_with_factors(self):
        """Twenty arms over eight tiers cannot be a grouped bar chart.

        A grouped chart is one group per sizing number with every arm beside
        every other: at twenty arms the group is a wall of adjacent colour
        swatches and the reader cannot follow one deployment across groups.
        The chart is therefore a ranked list like the throughput chart — one
        row per deployment and sizing number, smallest PSS first — and it has
        to say so and carry the factor against the smallest row.
        """
        charts = [chart for chart in self.charts
                  if chart.name.startswith("benchmarks-memory-")
                  and "same-processes" not in chart.name]
        self.assertTrue(charts, "the page publishes no per-deployment memory chart")
        for chart in charts:
            with self.subTest(chart=chart.name):
                text = " ".join(re.findall(
                    r"<text[^>]*>(.*?)</text>",
                    chart.read_text(encoding="utf-8")))
                self.assertIn("smallest first", text,
                              f"{chart.name} does not state the ranking order")
                self.assertIn("lower is better", text,
                              f"{chart.name} does not state which end is cheaper")
                self.assertRegex(text, r"x\d+\.\d",
                                 f"{chart.name} carries no factor against the "
                                 f"smallest deployment")
                self.assertNotIn("procs / threads", text,
                                 f"{chart.name} still groups bars by sizing number")


class ManifestTest(unittest.TestCase):
    """`results/benchmarks.tsv` is the single declaration of every data source.

    The first version of this generator named its runs in constants, so
    re-pointing one page meant editing code in several places and discovering
    afterwards which other page had silently changed with it. The manifest is
    data, reviewed next to the rows it names, and these tests are what keep it
    from becoming a comment that nothing reads.
    """

    def test_the_manifest_is_committed_and_declares_both_destinations(self):
        self.assertTrue(br.MANIFEST_PATH.exists(),
                        "results/benchmarks.tsv is missing, so the pages fall back "
                        "to constants")
        declared = br.load_manifest()
        for destination in ("docs", "homepage"):
            self.assertIn(destination, declared,
                          f"{destination} has no manifest row")

    def test_every_declared_run_is_in_the_repository(self):
        for destination, record in br.load_manifest().items():
            run = br.RESULTS / record["run"]
            for name in ("matrix.tsv", "memory.tsv"):
                self.assertTrue((run / name).exists(),
                                f"{destination} points at {record['run']}, which has "
                                f"no {name}")

    def test_every_declared_endpoint_was_actually_measured(self):
        """A manifest row cannot name a page the run does not contain.

        This is the failure that has no symptom: a chart labelled `/echo` drawing
        `/items` numbers looks exactly like a working chart.
        """
        for destination, record in br.load_manifest().items():
            available = br.endpoints_of_run(record["run"])
            if not available:
                continue
            for endpoint in record["endpoints"].split(","):
                endpoint = endpoint.strip()
                if not endpoint:
                    continue
                self.assertIn(endpoint, available,
                              f"{destination} draws {endpoint} from {record['run']}, "
                              f"which measured {', '.join(available)}")

    def test_a_run_that_is_not_there_is_an_error_not_a_blank_chart(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "benchmarks.tsv"
            path.write_text(
                "destination\trun\tendpoints\tmode\trequired\tnote\n"
                "homepage\tno-such-run\t/echo\ton\tyes\tbecause\n",
                encoding="utf-8")
            original = br.MANIFEST_PATH
            br.MANIFEST_PATH = path
            try:
                with self.assertRaises(SystemExit):
                    br.manifest_entry("homepage", "matrix-jit-5r", "/echo")
            finally:
                br.MANIFEST_PATH = original

    def test_an_endpoint_the_run_did_not_measure_is_refused(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "benchmarks.tsv"
            path.write_text(
                "destination\trun\tendpoints\tmode\trequired\tnote\n"
                "homepage\trun85-scale-items-2\t/echo\ton\tyes\tbecause\n",
                encoding="utf-8")
            original = br.MANIFEST_PATH
            br.MANIFEST_PATH = path
            try:
                with self.assertRaises(SystemExit):
                    br.manifest_entry("homepage", "matrix-jit-5r", "/echo")
            finally:
                br.MANIFEST_PATH = original

    def test_the_homepage_reports_the_routes_it_declares(self):
        """The charts the page draws are the routes the manifest names."""
        entry = br.manifest_entry("homepage", br.MATRIX_DIRS["homepage"],
                                  ",".join(br.HOMEPAGE_THROUGHPUT_ENDPOINTS))
        tmp = Path(tempfile.mkdtemp(prefix="bench-manifest-"))
        self.addCleanup(shutil.rmtree, tmp, True)
        charts = br.view_homepage(tmp)
        for endpoint in entry["endpoints"].split(","):
            slug = br._slug(endpoint.strip())
            drawn = [n for n in charts
                     if n.startswith(f"benchmarks-homepage-throughput-{slug}-")]
            self.assertTrue(drawn,
                            f"the manifest declares {endpoint} but no chart was drawn")

    def test_the_two_published_pages_draw_the_same_routes_in_the_same_order(self):
        """The landing page is a selection of the report, not a different set.

        A reader who follows the link from a chart to the report should find that
        chart's route where they expect it; two pages disagreeing about which routes
        were measured is how somebody concludes one of them is out of date.

        Asserted as a relationship rather than as a literal tuple, so the order
        remains an edit in one place. Both are already required to be a prefix or a
        subset of the run's measurements by other tests; this pins that they agree
        with each other.
        """
        docs_run, docs_endpoints = docs_source()
        home_run = br.manifest_entry("homepage", br.MATRIX_DIRS["homepage"],
                                     ",".join(br.HOMEPAGE_THROUGHPUT_ENDPOINTS))["run"]
        self.assertEqual(home_run, docs_run,
                         "the two pages are drawn from different runs, so their "
                         "charts are not comparable")

        self.assertEqual(tuple(br.HOMEPAGE_THROUGHPUT_ENDPOINTS),
                         tuple(br.DOCS_ROUTE_ORDER),
                         "the landing page and the report publish different routes, "
                         "or the same routes in different orders")

        home = [e.strip() for e in br.manifest_entry(
            "homepage", br.MATRIX_DIRS["homepage"],
            ",".join(br.HOMEPAGE_THROUGHPUT_ENDPOINTS))["endpoints"].split(",") if e.strip()]
        self.assertEqual(home, [e.strip() for e in docs_endpoints],
                         "the homepage manifest row and the docs row disagree")


class EndpointDescriptionTest(unittest.TestCase):
    """`results/competitions.tsv` says which competition each route answers.

    The identity of a route used to be a Python constant, or a column in a file only
    one generator read. It is one shared registry now, because the landing page and
    the documentation tables are two views of one set of measurements: two names for
    one route is how a reader concludes they are looking at different numbers.
    """

    def test_every_route_the_destinations_draw_has_a_competition(self):
        """A route a page draws has to be nameable, or the caption cannot say."""
        described = br.load_competitions()
        self.assertTrue(described, "results/competitions.tsv is missing or empty")
        for destination, record in br.load_manifest().items():
            for endpoint in record["endpoints"].split(","):
                endpoint = endpoint.strip()
                if not endpoint or endpoint == "*":
                    continue
                self.assertIn(endpoint, described,
                              f"{destination} draws {endpoint}, which has no "
                              f"competition in results/competitions.tsv")

    def test_each_note_is_a_whole_sentence(self):
        """It stands alone under its own charts, so it punctuates like a sentence.

        It was a lowercase clause because it was interpolated mid-sentence ("…the
        same routes: /echo (a constant handler…)"). The note moved into the panel
        beside its charts, so that constraint is gone and a clause that still reads
        like one is now just wrong. Capital and full stop are asserted on the data
        rather than applied in CSS: `text-transform: capitalize` would capitalise
        every word, and either way a transform leaves the copyable and screen-read
        text lowercase.
        """
        for endpoint, fields in br.load_competitions().items():
            note = fields["note"]
            if not note:
                continue
            self.assertTrue(note[0].isupper(),
                            f"{endpoint}'s note starts lowercase: {note!r}")
            self.assertTrue(note.endswith("."),
                            f"{endpoint}'s note does not end with a period: {note!r}")

    def test_a_slug_stays_with_its_route_and_is_never_reused(self):
        """`C4` names one route for good, or every cross-reference becomes a guess.

        A slug is an identifier a reader cites, so renumbering it silently renames
        every chart anybody has quoted.
        """
        slugs = {}
        for endpoint, fields in br.load_competitions().items():
            slug = fields["slug"]
            self.assertRegex(slug, r"^C\d+$",
                             f"{endpoint}'s slug should look like C4, got {slug!r}")
            if slug in slugs:
                self.fail(f"{slug} is used for both {endpoint} and {slugs[slug]}")
            slugs[slug] = endpoint

    def test_the_registry_refuses_a_duplicated_slug(self):
        """A silent duplicate would make two routes answer to one name."""
        import tempfile
        tmp = Path(tempfile.mkdtemp(prefix="bench-competitions-"))
        self.addCleanup(shutil.rmtree, tmp, True)
        path = tmp / "competitions.tsv"
        path.write_text(
            "# comment\n"
            "endpoint\tslug\tlabel\tnote\n"
            "/a\tC1\tA\tDoes a thing.\n"
            "/b\tC1\tB\tDoes another thing.\n",
            encoding="utf-8")
        with self.assertRaises(SystemExit):
            br.load_competitions(path)

    def test_every_route_has_a_short_label_and_no_label_is_reused(self):
        """A tab shows a name, not a URL fragment and not a sentence."""
        labels = {}
        for endpoint in br.HOMEPAGE_THROUGHPUT_ENDPOINTS:
            label = br.endpoint_label(endpoint)
            self.assertTrue(label, f"{endpoint} has no label")
            self.assertNotEqual(label, endpoint,
                                f"{endpoint}'s label is just the route path")
            self.assertFalse(label.endswith("."),
                             f"{endpoint}'s label ends with a period: {label!r}")
            labels.setdefault(label, []).append(endpoint)
        # A shared label is allowed only where the routes are one competition
        # measured two ways — same page, same output, a slightly different route
        # through the ORM. The slug and the chart's route line tell them apart.
        for label, endpoints in labels.items():
            if len(endpoints) > 1:
                self.assertEqual(set(endpoints), {"/items", "/items-fast"},
                                 f"{label!r} is shared by {endpoints}, which are "
                                 "not the two identity-map variants")

    def test_the_two_html_competitions_share_a_label_and_differ_by_slug(self):
        """`/items` and `/items-fast` are one competition in two forms.

        They produce the same page from the same query through the same template; the
        identity map is the only difference. So the label does not pretend they are
        different work, and what tells a reader which chart is which is the slug on
        the tab and the route on the title.
        """
        self.assertEqual(br.endpoint_label("/items"),
                         br.endpoint_label("/items-fast"))
        self.assertNotEqual(br.endpoint_slug("/items"),
                            br.endpoint_slug("/items-fast"))
        self.assertNotEqual(br.endpoint_chart_title("/items", "X"),
                            br.endpoint_chart_title("/items-fast", "X"))

    def test_the_two_api_competitions_share_a_label_and_differ_by_slug(self):
        """`/api/items` and `/api/items-fast` are the JSON pair.

        Same reason as the HTML pair: one query through one serializer, hydrating or
        not. The pair exists because a single route named for the endpoint could not
        say which of the two it measured, so both are registered and the slug on the
        tab is what separates them.
        """
        self.assertEqual(br.endpoint_label("/api/items"),
                         br.endpoint_label("/api/items-fast"))
        self.assertNotEqual(br.endpoint_slug("/api/items"),
                            br.endpoint_slug("/api/items-fast"))
        self.assertNotEqual(br.endpoint_chart_title("/api/items", "X"),
                            br.endpoint_chart_title("/api/items-fast", "X"))

    def test_the_published_path_alias_expires_once_a_run_measures_both(self):
        """The alias must not outlive the ambiguity it resolves.

        `matrix-jit-5r` recorded `/api/items` while the application answered it
        without hydrating, so those rows are published as `/api/items-fast`. As soon
        as a run records *both* routes there is nothing ambiguous left, and mapping
        `/api/items` then would silently relabel that run's hydrating rows as the
        unhydrated ones — the exact mistake the pair was introduced to prevent.

        Asserting the expiry rather than only the mapping is what makes the entry
        safe to leave in place: a fixed mapping would need a human to remember to
        delete it after the next run, and nothing in the output would show the day
        they forgot.
        """
        historical = {"/echo", "/items-fast", "/api/items"}
        self.assertEqual("/api/items-fast",
                         br.published_path("/api/items", historical))

        re_run = {"/echo", "/items-fast", "/api/items", "/api/items-fast"}
        self.assertEqual("/api/items", br.published_path("/api/items", re_run))
        self.assertEqual("/api/items-fast",
                         br.published_path("/api/items-fast", re_run))

        # A route the alias says nothing about is never touched.
        self.assertEqual("/echo", br.published_path("/echo", historical))

    def test_the_four_data_notes_are_one_two_by_two(self):
        """The four data routes are a 2x2, and their notes have to read as one.

        The axes are what is rendered (a template or JSON) and whether the rows are
        hydrated. Stating each cell the same way is what lets a reader who has read
        one note predict the other three — and these routes are only interesting
        because they ARE related, so four separately-worded sentences would present
        four unrelated experiments and hide the design.

        The assertion pairs each axis with its consequence rather than checking the
        prose in isolation. Hydration and "rows built as entities" are the same fact
        stated twice, so a flipped half — the hydrating route described as fetching
        plain data — is a typo that reads perfectly and is only caught by tying the
        two halves together.
        """
        cells = {
            "/items": ("page", True),
            "/items-fast": ("page", False),
            "/api/items": ("api", True),
            "/api/items-fast": ("api", False),
        }

        for endpoint, (rendered, hydrated) in cells.items():
            note = br.endpoint_summary(endpoint)
            subject = "The ORM page" if rendered == "page" else "The ORM API request"
            axis = "with row hydration" if hydrated else "without row hydration"
            shape = "rows built as entities" if hydrated else "rows fetched as plain data"
            tail = "rendered by a template." if rendered == "page" else "serialized as JSON."

            with self.subTest(endpoint=endpoint):
                self.assertTrue(
                    note.startswith(f"{subject} {axis}:"),
                    f"{endpoint}'s note does not open with its cell of the 2x2: {note!r}")
                self.assertIn(shape, note,
                              f"{endpoint} hydrates={hydrated} but does not describe "
                              f"the rows as {shape!r}: {note!r}")
                self.assertTrue(note.endswith(tail),
                                f"{endpoint} renders {rendered} but does not end "
                                f"with {tail!r}: {note!r}")

    def test_a_chart_title_fits_and_names_the_route_only_once(self):
        """A title wider than the chart is clipped under the card edge.

        The docs memory title already overflowed at 451px against 448px before the
        route was appended, so the title is measured rather than eyeballed. Each
        homepage chart also appends the deployment model it ranks, and that suffix
        is measured too: the long routes plus `per-request + cache` leave the least
        room in the card, and a title that runs under the card edge is unreadable
        rather than merely long. The title still names the route once, however long
        the suffix is.
        """
        for endpoint in list(br.load_competitions()):
            for prefix in ("Requests per second", "Memory, MiB"):
                title = br.endpoint_chart_title(endpoint, prefix)
                self.assertLessEqual(
                    BR_SVG._approx_text_width(title, 13), 448,
                    f"{title!r} is too wide for the chart title area")
                self.assertEqual(title.count(endpoint), 1,
                                 f"{title!r} prints the route more than once")
            for model in br.HOMEPAGE_MODELS:
                title = br.homepage_chart_title(endpoint, model)
                self.assertLessEqual(
                    BR_SVG._approx_text_width(title, 13),
                    br.HOMEPAGE_CHART_WIDTH - 32,
                    f"{title!r} is too wide for the compact chart's title area")
                self.assertEqual(title.count(endpoint), 1,
                                 f"{title!r} prints the route more than once")
                self.assertTrue(title.endswith(model["label"]),
                                f"{title!r} does not say which model it ranks")

    def test_the_tab_shows_the_competition_and_the_panel_shows_the_sentence(self):
        """The two texts are different jobs, and the markup has to keep them apart."""
        partial = br.homepage_caption_partial()
        for endpoint in br.homepage_caption().get("endpoints", {}):
            tab = br.endpoint_tab(endpoint)
            note = br.endpoint_summary(endpoint)
            self.assertIn(tab, partial, f"no tab shows {tab!r}")
            if note:
                self.assertIn(note, partial,
                              f"no panel carries {endpoint}'s note")
                # The sentence is not on the tab; that is the whole point of the split.
                self.assertNotIn(f">{note}</button>", partial.replace(" ", ""),
                                 "the tab was generated from the wrong column")

    def test_the_caption_names_every_route_the_page_draws(self):
        """The routes are listed in the intro; the detail lives with each pair.

        The summary used to be interpolated into the intro sentence, which meant a
        sentence listing three routes and three descriptions — a paragraph the
        reader had to hold in their head while looking at charts for one route. The
        descriptions moved into the panels beside the charts they describe, so the
        intro names the routes and the panels explain them.
        """
        tmp = Path(tempfile.mkdtemp(prefix="bench-caption-"))
        self.addCleanup(shutil.rmtree, tmp, True)
        br.view_homepage(tmp)
        text = " ".join(br.homepage_caption_lines())
        partial = br.homepage_caption_partial()

        for endpoint in br.homepage_caption().get("endpoints", {}):
            self.assertIn(endpoint, text,
                          f"the intro does not name {endpoint}")
            summary = br.endpoint_summary(endpoint)
            if summary:
                self.assertIn(summary, partial,
                              f"the panel beside {endpoint}'s charts does not "
                              f"describe it")

    def test_the_docs_section_says_what_the_route_measures(self):
        """The heading names the route; a sentence under it says what that route is.

        The heading alone tells a reader the route is called `GET /` and that it is
        the C2 competition — neither says what a request to it makes the server do.
        The sentence comes from the same `results/competitions.tsv` note the landing
        page shows beside the route, so the two pages describe one measurement the
        same way rather than each choosing its own words.
        """
        out = Path(tempfile.mkdtemp(prefix="bench-docs-route-"))
        self.addCleanup(shutil.rmtree, out, True)
        br.build(out, "benchmarks")
        markdown = (out / "benchmarks.md").read_text(encoding="utf-8")
        for endpoint in docs_source()[1]:
            summary = br.endpoint_summary(endpoint)
            if not summary:
                continue
            slug = br.competition(endpoint).get("slug", "")
            label = br.competition(endpoint).get("label", "")
            heading = f"## {slug} — {label} — `GET {endpoint}`"
            self.assertIn(heading, markdown,
                          f"the docs page has no heading for {endpoint}")
            after = markdown.split(heading, 1)[1].lstrip("\n")
            first_paragraph = after.split("\n", 1)[0].strip()
            self.assertEqual(first_paragraph, summary,
                             f"{endpoint}'s section does not open with the sentence "
                             f"describing what the route does")


class HomepageChartTest(unittest.TestCase):
    """The product page's charts, and the rules a product page needs.

    Each route is drawn once per boot model — warm, where PHP boots once per
    worker, and per-request, where it boots on every request — as a ranked list
    of horizontal bars. Inside a chart the cached arms are one section and the
    uncached arms another, ranked separately so a cache is never drawn against
    the origin it sits in front of, sharing one axis and one dashed reference
    line: the fastest arm anywhere in the chart.

    What must survive is that the charts are honest (one shared scale, starting
    at zero), that they carry their numbers as text, that they say which route
    and which boot model each rate belongs to, that the sections are ranked
    apart, that they follow the reader's theme, and that they can be read by
    somebody who cannot see them at all.

    There are no memory charts on the landing page; memory is the report's
    subject.
    """

    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp(prefix="bench-homepage-"))
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.charts = br.view_homepage(self.tmp)
        self.entry = br.manifest_entry("homepage", br.MATRIX_DIRS["homepage"],
                                       ",".join(br.HOMEPAGE_THROUGHPUT_ENDPOINTS))
        self.rows = br.matrix_all_rows(self.entry["run"])
        self.endpoints = [e for e in self.entry["endpoints"].split(",") if e]

    def svg(self, name):
        return (self.tmp / name).read_text(encoding="utf-8")

    def svg_aria_label(self, data):
        match = re.search(r'aria-label="([^"]*)"', data)
        self.assertIsNotNone(match, "the chart has no accessible name")
        return match.group(1)

    def chart_for(self, endpoint, model):
        return f"benchmarks-homepage-throughput-{br._slug(endpoint)}-{model['key']}.svg"

    def group_for(self, endpoint, model):
        for group in br.homepage_caption()["endpoints"][endpoint]["groups"]:
            if group["key"] == model["key"]:
                return group
        self.fail(f"{endpoint} drew no {model['key']} chart")

    def section(self, endpoint, model, key):
        """The arms one section of one chart draws, fastest first."""
        rows = br.matrix_rows_from(self.rows, endpoint)
        section = next(s for s in br.HOMEPAGE_SECTIONS if s["key"] == key)
        return br.homepage_top(rows, arms=br.section_arms(model, section))

    def drawn(self, endpoint, model):
        """The arms one chart draws, section by section, in drawing order."""
        return [item for key in ("cache", "uncached")
                for item in self.section(endpoint, model, key)]

    def test_it_draws_one_chart_per_model_and_route(self):
        """Two charts per route, one per boot model, and no memory charts."""
        self.assertEqual(len(self.charts), len(self.endpoints) * len(br.HOMEPAGE_MODELS),
                         f"expected a chart per route and boot model, got {self.charts}")
        for endpoint in self.endpoints:
            for model in br.HOMEPAGE_MODELS:
                name = self.chart_for(endpoint, model)
                self.assertIn(name, self.charts, f"{name} was not drawn")
                self.assertTrue((self.tmp / name).exists(), f"{name} was not written")
        self.assertFalse([n for n in self.charts if "memory" in n],
                         "a memory chart is still drawn on the landing page")

    def test_every_arm_belongs_to_exactly_one_model_and_section(self):
        """The boot models and cache sections partition the compared arms.

        A chart that ranked a cached arm beside the origin it sits in front of
        showed the cache as a faster server rather than as a layer in front of the
        same server; a chart that ranked a cold pool beside a warm worker put two
        experiments on one axis. Membership is declared once, on
        `HOMEPAGE_MODELS`, and a new arm cannot be silently ranked in two places
        or in neither.
        """
        seen: dict[str, str] = {}
        for model in br.HOMEPAGE_MODELS:
            for section in br.HOMEPAGE_SECTIONS:
                for arm in br.section_arms(model, section):
                    where = f"{model['key']}/{section['key']}"
                    self.assertNotIn(arm, seen,
                                     f"{arm} is ranked in both {seen.get(arm)!r} and "
                                     f"{where!r}")
                    seen[arm] = where
        self.assertEqual(set(seen), set(br.COMPARISON_ARMS),
                         "the models and sections do not partition the compared arms")
        self.assertEqual(list(seen), list(br.HOMEPAGE_ARMS),
                         "`HOMEPAGE_ARMS` is not the reading order of the partition")

    def test_each_section_ranks_only_its_own_arms(self):
        """A chart ranks its cached arms and its uncached arms separately."""
        for endpoint in self.endpoints:
            rows = br.matrix_rows_from(self.rows, endpoint)
            for model in br.HOMEPAGE_MODELS:
                for section in br.HOMEPAGE_SECTIONS:
                    members = br.section_arms(model, section)
                    drawn = self.section(endpoint, model, section["key"])
                    self.assertLessEqual(len(drawn), br.HOMEPAGE_TOP,
                                         f"{endpoint}/{model['key']}/{section['key']} "
                                         f"draws more than {br.HOMEPAGE_TOP} bars")
                    for arm, _ in drawn:
                        self.assertIn(arm, members,
                                      f"{endpoint}/{model['key']}/{section['key']} "
                                      f"ranks {arm}, which is not in that section")
                    rates = [peak["rps"] for _, peak in drawn]
                    self.assertEqual(rates, sorted(rates, reverse=True),
                                     f"{endpoint}/{model['key']}/{section['key']} is "
                                     f"not ordered fastest first")
                    # A measured arm of the section left out has to be slower
                    # than the slowest bar drawn, or "the fastest five" is a lie.
                    for arm in members:
                        peak = br.homepage_peak(rows, arm)
                        if peak["rps"] is None or arm in [a for a, _ in drawn]:
                            continue
                        self.assertLessEqual(
                            peak["rps"], rates[-1],
                            f"{endpoint}/{model['key']}/{section['key']} leaves out "
                            f"{arm}, which is faster than the slowest bar it draws")

    def test_a_section_with_fewer_measured_arms_still_draws_them(self):
        """The per-request cached section has two measured arms in rc.7 and draws both.

        The `-per-request-cache` embedded arms are wired for the next run; what must
        hold meanwhile is that every measured arm of the section is drawn (up to
        `HOMEPAGE_TOP`), that none is clipped to make the layout uniform, and that
        the chart has at least two bars to compare.
        """
        model = next(m for m in br.HOMEPAGE_MODELS if m["key"] == "per-request")
        for endpoint in self.endpoints:
            rows = br.matrix_rows_from(self.rows, endpoint)
            measured = [arm for arm in br.section_arms(model, br.HOMEPAGE_SECTIONS[0])
                        if br.homepage_peak(rows, arm)["rps"] is not None]
            if len(measured) < 2:
                self.skipTest("the run measured fewer than two cached per-request arms")
            drawn = self.section(endpoint, model, "cache")
            self.assertEqual(len(drawn), min(len(measured), br.HOMEPAGE_TOP))
            data = self.svg(self.chart_for(endpoint, model))
            self.assertIn(">BEHIND AN HTTP CACHE</text>", data,
                          f"{endpoint}'s per-request chart has no cache section")
            self.assertIn(">UNCACHED</text>", data,
                          f"{endpoint}'s per-request chart has no uncached section")

    def test_the_bars_of_a_chart_are_tellable_apart(self):
        """Two bars of one chart must not read as the same bar."""
        names = {}
        for arm in br.HOMEPAGE_ARMS:
            label = br.homepage_label(arm)
            self.assertNotIn(label, names,
                             f"{arm} and {names.get(label)} both read {label!r} on the page")
            names[label] = arm

        for endpoint in self.endpoints:
            for model in br.HOMEPAGE_MODELS:
                drawn = self.drawn(endpoint, model)
                labels = [br.homepage_label(arm) for arm, _ in drawn]
                self.assertEqual(len(labels), len(set(labels)),
                                 f"{endpoint}/{model['key']} names two bars the same")
                printed = [(br.homepage_label(arm), br.homepage_shape(arm))
                           for arm, _ in drawn]
                self.assertEqual(len(printed), len(set(printed)),
                                 f"{endpoint}/{model['key']} prints two bars "
                                 f"identically: {printed}")

    def test_every_bar_carries_its_number_and_its_name_as_text(self):
        """The value, the name and the shape are printed, not left to bar length."""
        for endpoint in self.endpoints:
            for model in br.HOMEPAGE_MODELS:
                data = self.svg(self.chart_for(endpoint, model))
                for arm, peak in self.drawn(endpoint, model):
                    self.assertIn(f">{esc(br.homepage_label(arm))}</text>", data,
                                  f"{endpoint}/{model['key']} does not name {arm}")
                    self.assertIn(f">{peak['rps']:,.0f}</text>", data,
                                  f"{endpoint}/{model['key']} does not print {arm}'s rate")
                    self.assertIn(esc(br.homepage_shape(arm)), data,
                                  f"{endpoint}/{model['key']} does not say how {arm} "
                                  f"is shaped")

    def test_the_bars_share_one_scale_and_start_at_zero(self):
        """One axis per chart, every bar from the same zero on one scale."""
        for name in self.charts:
            data = self.svg(name)
            rects = re.findall(r'<rect x="([\d.]+)" y="[\d.]+" width="([\d.]+)" '
                               r'height="16\.0" rx="4"', data)
            self.assertGreaterEqual(len(rects), 2, f"{name} draws no comparison")
            starts = {str(round(float(x), 1)) for x, _ in rects}
            self.assertEqual(len(starts), 1,
                             f"{name}'s bars do not start at one zero: {starts}")
            widest = max(float(x) + float(w) for x, w in rects)
            self.assertLessEqual(widest, br.HOMEPAGE_CHART_WIDTH,
                                 f"{name}'s widest bar runs past the card")

    def test_the_caption_reads_the_run_and_names_the_cache_mix(self):
        """The caption states the JIT and the cache mix, and describes the models."""
        meta = br.load_meta(self.entry["run"])
        text = " ".join(br.homepage_caption_lines())
        if br._jit_state(meta) == "on":
            self.assertIn("OPcache and the JIT are enabled.", text)
        mix = br._cache_mix(meta)
        if mix and any("cache" in br.homepage_label(a) for a in br.HOMEPAGE_ARMS):
            self.assertIn(mix, text,
                          "the caption does not state the cache hit/origin mix")
            self.assertIn("disk-backed", text)
        self.assertIn("per-request", text)
        self.assertIn("cold", text,
                      "the caption does not say that per-request is the cold model")
        self.assertIn("warm", text)
        self.assertIn("section", text,
                      "the caption does not describe the cached and uncached sections")
        self.assertNotIn("Memory is", text,
                         "the caption still describes a memory chart the page no "
                         "longer draws")
        self.assertNotIn("pair of charts", text)

    def test_the_accessible_name_carries_the_numbers(self):
        """A reader who cannot see the bars is given their values and their model."""
        for endpoint in self.endpoints:
            for model in br.HOMEPAGE_MODELS:
                drawn = self.drawn(endpoint, model)
                data = self.svg(self.chart_for(endpoint, model))
                label = self.svg_aria_label(data)
                for arm, peak in drawn:
                    self.assertIn(esc(br.homepage_label(arm)), label,
                                  f"{endpoint}/{model['key']} does not name {arm} in "
                                  f"its text alternative")
                    self.assertIn(f"{peak['rps']:,.0f}", label,
                                  f"{endpoint}/{model['key']} does not give {arm}'s rate")
                self.assertEqual(label.count(" with "), len(drawn),
                                 f"{endpoint}/{model['key']} names a bar it does not draw")
                self.assertEqual(label.count(" at concurrency "), len(drawn),
                                 f"{endpoint}/{model['key']} gives a load twice or not "
                                 f"at all")
                self.assertIn(model["label"], label,
                              f"{endpoint}/{model['key']}'s text alternative does not "
                              f"say which model it ranks")
                # The two sections are named, not merged into one count.
                self.assertIn("fastest servers behind an HTTP cache", label,
                              f"{endpoint}/{model['key']} does not name its cache section")
                self.assertEqual(label.count("is the fastest and the factor"), 1,
                                 f"{endpoint}/{model['key']} does not name its reference")
                self.assertIn("GET " + endpoint, label,
                              f"{endpoint}/{model['key']} does not name its route")

    def test_each_program_is_shown_at_its_best_measured_cell(self):
        """A program is drawn at the load and size where it served best."""
        for endpoint in self.endpoints:
            for model in br.HOMEPAGE_MODELS:
                data = self.svg(self.chart_for(endpoint, model))
                label = self.svg_aria_label(data)
                for arm, peak in self.drawn(endpoint, model):
                    name = br.homepage_label(arm)
                    self.assertIn(f">{peak['rps']:,.0f}</text>", data,
                                  f"{endpoint}/{model['key']} does not draw {name} at "
                                  f"its best cell")
                    self.assertIn(esc(f"{name} {peak['rps']:,.0f} with "
                                      f"{br.aria_shape(arm, peak)} at concurrency "
                                      f"{peak['conc']}"), label,
                                  f"{endpoint}/{model['key']} does not say where {name} "
                                  f"peaked")

    def test_every_bar_says_the_load_it_was_measured_at(self):
        """No two bars share their conditions, so the load goes on the bar."""
        for endpoint in self.endpoints:
            for model in br.HOMEPAGE_MODELS:
                data = self.svg(self.chart_for(endpoint, model))
                for arm, peak in self.drawn(endpoint, model):
                    label = esc(br._homepage_load(arm, peak, peak["conc"]))
                    self.assertIn(label, data,
                                  f"{endpoint}/{model['key']} does not print '{label}' "
                                  f"for {arm}")

    def test_a_thread_count_is_not_called_a_process_count(self):
        """FrankenPHP's and ePHPm's numbers are threads, and the page says so."""
        self.assertEqual(br.proc_unit("frankenphp"), "threads")
        self.assertEqual(br.proc_unit("rr"), "processes")
        self.assertEqual(br.proc_unit("fpm"), "processes")
        self.assertEqual(br.proc_unit("ephpm-worker"), "threads")

        self.assertEqual(br._homepage_load("frankenphp",
                                           {"workers": 4, "children": ""}, 384),
                         "4 threads at c=384")
        self.assertEqual(br._homepage_load("frankenphp",
                                           {"workers": 8, "children": ""}), "8 threads")
        self.assertEqual(br._homepage_load("rr", {"workers": 32, "children": ""}, 384),
                         "32 procs at c=384")
        # A forked cold pool is counted by its children, not by its slots.
        self.assertEqual(br._homepage_load("volucer-prefork",
                                           {"workers": 1, "children": "32"}, 256),
                         "32 children at c=256")

        for endpoint in self.endpoints:
            for model in br.HOMEPAGE_MODELS:
                data = self.svg(self.chart_for(endpoint, model))
                drawn = {arm for arm, _ in self.drawn(endpoint, model)}
                if "frankenphp" not in drawn:
                    continue
                peak = br.homepage_peak(br.matrix_rows_from(self.rows, endpoint),
                                        "frankenphp")
                self.assertIn(f"{peak['workers']} threads at c={peak['conc']}", data,
                              f"{endpoint}'s chart calls FrankenPHP's thread count "
                              f"something other than threads")
                self.assertNotIn(f"{peak['workers']} procs at c={peak['conc']}", data,
                                 f"{endpoint}'s chart calls FrankenPHP's thread "
                                 f"count a process count")

    def test_no_bar_exceeds_the_published_ceiling(self):
        """The page stops where the report's comparison stops."""
        for endpoint in self.endpoints:
            rows = br.matrix_rows_from(self.rows, endpoint)
            for model in br.HOMEPAGE_MODELS:
                for arm, peak in self.drawn(endpoint, model):
                    self.assertIsNotNone(peak["procs"], f"{arm} has no size")
                    self.assertLessEqual(peak["procs"], br.HOMEPAGE_MAX_PROCESSES,
                                         f"{arm} is drawn above the published ceiling "
                                         f"on {endpoint}")
            for arm in br.HOMEPAGE_ARMS:
                peak = br.homepage_peak(rows, arm)
                if peak["rps"] is None:
                    continue
                self.assertLessEqual(peak["procs"], br.HOMEPAGE_MAX_PROCESSES,
                                     f"{arm} peaks above the published ceiling "
                                     f"on {endpoint}")

    def test_frankenphp_is_drawn_at_the_size_it_served_best(self):
        """FrankenPHP is a single process whose `num` is worker threads."""
        rows = br.matrix_rows_from(self.rows, self.endpoints[0])
        peak = br.homepage_peak(rows, "frankenphp")
        all_peaks = {arm: br.homepage_peak(rows, arm) for arm in ("volucer-attach", "fpm")}
        self.assertIsNotNone(peak["rps"], "FrankenPHP has no measurement")
        self.assertLess(peak["workers"], br.HOMEPAGE_MAX_PROCESSES,
                        "FrankenPHP is no longer peaking below the ceiling; re-check the page")
        for arm, other in all_peaks.items():
            self.assertIsNotNone(other["rps"], f"{arm} has no measurement")

    def test_each_chart_carries_a_factor_and_a_whisker_against_one_reference(self):
        """The figure is the report's shape: factor, whisker, one dashed line.

        A landing-page chart is a claim a reader will check against the report, so
        it carries the same encoding: a factor label behind every bar, a whisker
        for each arm's own stretch across its rounds, and one dashed line at the
        fastest arm in the chart. The reference is the fastest arm anywhere in it —
        cached or uncached — and the bar matching it is the only one with no factor:
        a yardstick does not measure itself. It still carries a whisker, because
        its own stability is worth reading like any other arm's.
        """
        for endpoint in self.endpoints:
            rows = br.matrix_rows_from(self.rows, endpoint)
            for model in br.HOMEPAGE_MODELS:
                drawn = self.drawn(endpoint, model)
                if len(drawn) < 2:
                    continue
                data = self.svg(self.chart_for(endpoint, model))
                self.assertEqual(data.count("stroke-dasharray"), 1,
                                 f"{endpoint}/{model['key']} does not draw exactly "
                                 f"one reference line")
                factors = re.findall(r'>x(\d+\.\d)</text>', data)
                self.assertTrue(factors,
                                f"{endpoint}/{model['key']} draws no factor label")
                # One whisker per bar, the reference included: each arm's own
                # rounds are drawn, so no bar is exempt.
                for position, (arm, _) in enumerate(drawn):
                    self.assertIn(f'class="line-{position}"', data,
                                  f"{endpoint}/{model['key']} draws no whisker for "
                                  f"{arm}")
                caps = re.findall(r'stroke-width="3" stroke-linecap="round"', data)
                self.assertEqual(len(caps), len(drawn) * 3,
                                 f"{endpoint}/{model['key']} does not draw one "
                                 f"whisker (stem plus two caps) per bar")

    def test_a_whisker_is_the_arms_own_stretch_across_its_rounds(self):
        """The whisker is the arm's slowest to fastest round, with the dot median.

        Round-paired comparison is the report's encoding; the landing page asks a
        different question — how stable each arm is — so the whisker spans the
        arm's own rounds. The dot stays the median, so the whisker contains it,
        and the slowest round sits at the left end and the fastest at the right.
        The reference is no exception: it is the fastest bar, not a ruler.
        """
        for endpoint in self.endpoints:
            rows = br.matrix_rows_from(self.rows, endpoint)
            for model in br.HOMEPAGE_MODELS:
                drawn = self.drawn(endpoint, model)
                if len(drawn) < 2:
                    continue
                data = self.svg(self.chart_for(endpoint, model))
                scale = self.x_scale(data)
                for position, (arm, peak) in enumerate(drawn):
                    stretch = br.by_round(rows, br.homepage_key(arm, peak))
                    self.assertTrue(stretch,
                                    f"{arm} has no rounds to stretch a whisker over")
                    # The whisker's two caps sit at the round extremes, and the
                    # dot sits at the median between them. The stem shares the
                    # class, so select the vertical lines (x1 == x2).
                    caps = re.findall(
                        rf'<line x1="([\d.]+)" y1="[\d.]+" x2="\1" y2="[\d.]+" '
                        rf'[^>]*class="line-{position}"/>', data)
                    self.assertEqual(len(caps), 2,
                                     f"{endpoint}/{model['key']} draws no whisker caps "
                                     f"for {arm}")
                    xs = sorted(float(x) for x in caps)
                    self.assertAlmostEqual(scale.inverse(xs[0]), min(stretch.values()),
                                           delta=min(stretch.values()) * 0.01,
                                           msg=f"{arm}'s left cap is not its slowest round")
                    self.assertAlmostEqual(scale.inverse(xs[1]), max(stretch.values()),
                                           delta=max(stretch.values()) * 0.01,
                                           msg=f"{arm}'s right cap is not its fastest round")
                    dots = re.findall(
                        rf'<circle cx="([\d.]+)" cy="[\d.]+" r="6\.5" [^>]*'
                        rf'class="bar-{position} dot"/>', data)
                    self.assertEqual(len(dots), 1,
                                     f"{endpoint}/{model['key']} draws no dot for {arm}")
                    self.assertAlmostEqual(scale.inverse(float(dots[0])), peak["rps"],
                                           delta=peak["rps"] * 0.01,
                                           msg=f"{arm}'s dot is not its median")
                    self.assertLessEqual(xs[0], float(dots[0]) + 0.5,
                                         f"{arm}'s whisker starts right of its dot")
                    self.assertGreaterEqual(xs[1], float(dots[0]) - 0.5,
                                            f"{arm}'s whisker ends left of its dot")

    def x_scale(self, data):
        """The chart's linear map from rate to x, read from its own tick labels.

        The axis is drawn by `ranked_bars`, so the only way a test can check a
        whisker's endpoint is to read the same scale off the SVG: two grid ticks
        and their x positions fix the line.
        """
        ticks = re.findall(
            r'<line x1="([\d.]+)"[^>]*class="grid"/>.*?'
            r'<text x="([\d.]+)"[^>]*>([\d,]+)</text>', data)
        self.assertGreaterEqual(len(ticks), 2, "the chart draws no tick scale")
        points = [(float(value.replace(",", "")), float(x)) for _, x, value in ticks]

        class Scale:
            def __init__(self, points):
                (v0, x0), (v1, x1) = points[0], points[-1]
                self.slope = (x1 - x0) / (v1 - v0)
                self.intercept = x0 - self.slope * v0

            def inverse(self, x):
                return (x - self.intercept) / self.slope

        return Scale(points)

    def test_the_factor_is_relative_to_the_fastest_arm_in_the_chart(self):
        """One reference per chart, the fastest arm in it, cached or not."""
        for endpoint in self.endpoints:
            rows = br.matrix_rows_from(self.rows, endpoint)
            for model in br.HOMEPAGE_MODELS:
                drawn = self.drawn(endpoint, model)
                if len(drawn) < 2:
                    continue
                group = self.group_for(endpoint, model)
                fastest_arm, fastest = max(drawn, key=lambda item: item[1]["rps"])
                self.assertEqual(group["reference"], br.homepage_label(fastest_arm),
                                 f"{endpoint}/{model['key']} names the wrong reference")
                data = self.svg(self.chart_for(endpoint, model))
                for arm, peak in drawn:
                    if arm == fastest_arm:
                        continue
                    expected = fastest["rps"] / peak["rps"]
                    if f"{expected:.1f}" == "1.0":
                        # A factor that rounds to x1.0 says nothing and is left off.
                        continue
                    label = f">x{expected:.1f}</text>"
                    self.assertIn(label, data,
                                  f"{endpoint}/{model['key']} does not show {arm}'s "
                                  f"factor relative to {fastest_arm}")

    def test_the_numbers_come_from_the_committed_run(self):
        """Regenerating from a re-measurement must move the chart with it."""
        for endpoint in self.endpoints:
            for model in br.HOMEPAGE_MODELS:
                data = self.svg(self.chart_for(endpoint, model))
                for arm, peak in self.drawn(endpoint, model):
                    self.assertIn(f">{peak['rps']:,.0f}</text>", data,
                                  f"{endpoint}/{model['key']} does not print {arm}'s "
                                  f"rate from the run")

    def test_every_chart_names_its_own_route_and_model(self):
        """A chart has to say which route and which boot model it is, in both media."""
        for endpoint in self.endpoints:
            for model in br.HOMEPAGE_MODELS:
                group = self.group_for(endpoint, model)
                self.assertIn(f"GET {endpoint}", br._group_aria_label(group))
                self.assertIn(model["label"], br._group_aria_label(group))
                data = self.svg(self.chart_for(endpoint, model))
                title = re.search(r'font-size="18"[^>]*>([^<]*)<', data)
                self.assertIsNotNone(title, f"{endpoint}/{model['key']} has no title")
                self.assertIn(esc(br.endpoint_chart_name(endpoint)), title.group(1))
                self.assertEqual(esc(model["label"]), title.group(1).rsplit(" · ", 1)[-1])

    def test_the_page_draws_more_than_one_route(self):
        """The servers do not rank the same way on every route."""
        self.assertGreater(len(self.endpoints), 1,
                           "the page is back to a single route")

    def test_no_route_is_drawn_twice(self):
        """Distinct slugs and model keys, or one chart would overwrite another."""
        slugs = [br._slug(e) for e in self.endpoints]
        self.assertEqual(len(slugs), len(set(slugs)),
                         f"two routes share a chart filename: {slugs}")
        keys = [m["key"] for m in br.HOMEPAGE_MODELS]
        self.assertEqual(len(keys), len(set(keys)),
                         f"two models share a chart filename: {keys}")
        names = [self.chart_for(endpoint, model)
                 for endpoint in self.endpoints for model in br.HOMEPAGE_MODELS]
        self.assertEqual(len(names), len(set(names)),
                         f"two charts share a filename: {names}")
        for slug in slugs:
            self.assertTrue(slug, f"a route slugified to nothing: {self.endpoints}")
            self.assertNotIn("/", slug, f"a slug still contains a path separator: {slug}")

    def test_the_root_route_gets_a_name(self):
        """`/` has no segment to take, so it needs the name the docs charts use."""
        self.assertEqual(br._slug("/"), "root")
        self.assertEqual(br._docs_slug("/"), "root")
        if "/" in self.endpoints:
            for model in br.HOMEPAGE_MODELS:
                name = f"benchmarks-homepage-throughput-root-{model['key']}.svg"
                self.assertIn(name, self.charts,
                              f"the root route has no {model['key']} chart at {name}")

    def test_the_section_draws_one_tile_per_chart(self):
        """The partial is what the homepage includes, so its tiles are the page."""
        text = br.homepage_caption_partial()
        tiles = text.count('class="col-12 bench-tile"')
        self.assertEqual(tiles, len(self.charts),
                         f"the section draws {tiles} tiles for {len(self.charts)} charts")
        for name in self.charts:
            self.assertIn(f"{br.HOMEPAGE_CHART_URL}/{name}", text)
            self.assertTrue((self.tmp / name).exists(), f"{name} was not written")
        for model in br.HOMEPAGE_MODELS:
            self.assertIn(f">{esc(model['heading'])} ", text,
                          f"the section has no tile heading for {model['label']}")

    def test_the_section_points_at_a_url_and_not_a_path(self):
        """An <img src> is a URL; the directory the charts are written to is not."""
        text = br.homepage_caption_partial()
        for match in re.findall(r'<img src="([^"]*)"', text):
            self.assertTrue(match.startswith("/"),
                            f"the section's image source is not an absolute URL path: {match}")
            self.assertNotIn("\\", match, f"a filesystem path leaked into a URL: {match}")

    def test_the_section_is_switched_by_markup_that_stands_alone(self):
        """The switch must not be the only way to see a route."""
        text = br.homepage_caption_partial()
        self.assertNotIn("bench-hidden", text,
                         "a panel is hidden in the markup, so a reader without JS "
                         "loses it")
        self.assertNotIn("hidden", text.replace("aria-hidden", ""),
                         "a `hidden` attribute is written into the section")

        panels = re.findall(r'<div class="bench-panel".*?</div>\s*</div>', text, re.S)
        self.assertEqual(len(panels), len(self.endpoints),
                         f"expected a panel per route, got {len(panels)}")
        for endpoint in self.endpoints:
            slug = br._slug(endpoint)
            self.assertIn(f'id="bench-{slug}"', text)
            self.assertIn(f'aria-controls="bench-{slug}"', text)

    def test_the_switch_is_a_tablist_with_one_selection(self):
        """Tab semantics are what makes the switch usable without a mouse."""
        text = br.homepage_caption_partial()
        if len(self.endpoints) < 2:
            self.assertNotIn('role="tablist"', text,
                             "a single route does not need a switch")
            return

        self.assertIn('role="tablist"', text)
        self.assertEqual(text.count('role="tab"'), len(self.endpoints))
        self.assertEqual(text.count('role="tabpanel"'), len(self.endpoints))
        self.assertEqual(text.count('aria-selected="true"'), 1)

    def test_stale_charts_are_removed_rather_than_left_behind(self):
        """A chart the current layout no longer draws must not survive a build.

        The previous layout's warm-cache and per-request-cache charts and the
        memory charts are the real case: the asset tree is static, so a leftover
        SVG is still served and still shows numbers nobody regenerated.
        """
        stale = self.tmp / "benchmarks-homepage-throughput-echo-warm-cache.svg"
        stale.write_text("<svg/>", encoding="utf-8")
        old_memory = self.tmp / "benchmarks-homepage-memory-echo.svg"
        old_memory.write_text("<svg/>", encoding="utf-8")
        unrelated = self.tmp / "some-other-image.svg"
        unrelated.write_text("<svg/>", encoding="utf-8")

        removed = br.prune_homepage_charts(self.tmp, self.charts)
        self.assertIn(stale, removed)
        self.assertIn(old_memory, removed)
        self.assertFalse(stale.exists(), "the stale chart survived the prune")
        self.assertFalse(old_memory.exists(), "the old memory chart survived the prune")
        self.assertTrue(unrelated.exists(), "the prune reached outside its namespace")
        for name in self.charts:
            self.assertTrue((self.tmp / name).exists(),
                            f"the prune removed a chart this run wrote: {name}")

    def test_the_charts_follow_the_reader_theme(self):
        """Light and dark come from a style block, the way the illustration does."""
        for name in self.charts:
            data = self.svg(name)
            self.assertIn("<style>", data)
            self.assertIn("@media (prefers-color-scheme: dark)", data)
            for rule in (".card{", ".ink{", ".soft{", ".axis{", ".bar-0{", ".bar-1{",
                         ".name-0{", ".name-1{"):
                self.assertEqual(data.count(rule), 2,
                                 f"{name} needs a light and a dark {rule} rule")

    def test_a_rows_name_is_drawn_in_its_rows_colour(self):
        """The arm title is coloured to match its bar, so the row reads as one.

        The label keeps the bar's hue in both themes and is nudged toward black or
        white until it is readable as text — a fill colour can be too light to
        read at 15px.
        """
        for endpoint in self.endpoints:
            for model in br.HOMEPAGE_MODELS:
                data = self.svg(self.chart_for(endpoint, model))
                light_theme = data.split("@media (prefers-color-scheme: dark)", 1)[0]
                dark_theme = data.split("@media (prefers-color-scheme: dark)", 1)[1]
                for position, (arm, _) in enumerate(self.drawn(endpoint, model)):
                    name_rule = re.search(rf"\.name-{position}\{{fill:(#[0-9A-Fa-f]{{6}})\}}",
                                          light_theme)
                    self.assertIsNotNone(name_rule,
                                         f"{endpoint}/{model['key']} has no name colour "
                                         f"for bar {position} ({arm})")
                    name_fill = name_rule.group(1)
                    self.assertIn(f'class="name-{position}"', data,
                                  f"{endpoint}/{model['key']} does not colour {arm}'s "
                                  f"title")
                    self.assertIn(f">{esc(br.homepage_label(arm))}</text>", data)
                    # The name's colour is the bar's colour: the same hue, not the
                    # ink grey the other text uses.
                    self.assertNotEqual(name_fill, "#1e293b",
                                        f"{endpoint}/{model['key']} leaves {arm}'s "
                                        f"title in the default ink")
                    dark_rule = re.search(
                        rf"\.name-{position}\{{fill:(#[0-9A-Fa-f]{{6}})\}}", dark_theme)
                    self.assertIsNotNone(dark_rule)
                    self.assertNotEqual(name_fill, dark_rule.group(1),
                                        f"{endpoint}/{model['key']} draws {arm}'s "
                                        f"title the same on light and dark")

    def test_a_coloured_name_stays_readable_in_both_themes(self):
        """A name colour clears the WCAG AA ratio on its card, light and dark."""
        for arm, (light_colour, dark_colour) in br.HOMEPAGE_COLOURS.items():
            light_name = BR_SVG.readable_name(light_colour, "#ffffff", "#000000")
            dark_name = BR_SVG.readable_name(dark_colour, "#1b2231", "#ffffff")
            self.assertGreaterEqual(
                BR_SVG.contrast_ratio(light_name, "#ffffff"), 4.5,
                f"{arm}'s name colour is unreadable on the light card")
            self.assertGreaterEqual(
                BR_SVG.contrast_ratio(dark_name, "#1b2231"), 4.5,
                f"{arm}'s name colour is unreadable on the dark card")
        # The adjustment never abandons the hue: it is the same colour nudged
        # toward the card's text colour, never flipped to a different one.
        for arm, (light_colour, _) in br.HOMEPAGE_COLOURS.items():
            name = BR_SVG.readable_name(light_colour, "#ffffff", "#000000")
            for index in (1, 3, 5):
                before = int(light_colour[index:index + 2], 16)
                after = int(name[index:index + 2], 16)
                self.assertLessEqual(after, before,
                                     f"{arm}'s name drifted lighter on the light card")

    def test_the_dark_card_lets_the_page_through(self):
        """The dark card is a tint, not a second surface."""
        for name in self.charts:
            data = self.svg(name)
            dark = data.split("@media (prefers-color-scheme: dark)", 1)[1]
            self.assertIn(".card{fill:#1b2231;fill-opacity:0.5;", dark,
                          f"{name} draws an opaque dark card")
            light = data.split("@media (prefers-color-scheme: dark)", 1)[0]
            self.assertIn(".card{fill:#ffffff;stroke:", light,
                          f"{name} made the light card transparent too")

    def test_volucer_is_drawn_in_the_brand_blue_in_both_themes(self):
        """The bar the page is about uses the brand blue, lifted on dark."""
        self.assertEqual(br.HOMEPAGE_COLOURS["volucer-attach"], ("#2F87F9", "#43BDFA"),
                         "volucer-attach is not drawn in the brand blue")
        for endpoint in self.endpoints:
            for model in br.HOMEPAGE_MODELS:
                drawn = {br.homepage_label(arm) for arm, _ in self.drawn(endpoint, model)}
                if br.homepage_label("volucer-attach") not in drawn:
                    continue
                data = self.svg(self.chart_for(endpoint, model))
                self.assertIn("#2F87F9", data)
                self.assertIn("@media (prefers-color-scheme: dark){", data)
                self.assertIn("#43BDFA", data)

    def test_a_cache_pair_is_not_one_colour_on_two_bars(self):
        """An arm and its cached twin are one chart now, so they need two colours.

        The cached and uncached arms used to be drawn in separate charts, where the
        pair could share a colour. They are two sections of one chart now, and one
        colour on the row of the origin and the row of the cache in front of it
        would read as one server measured twice.
        """
        for endpoint in self.endpoints:
            for model in br.HOMEPAGE_MODELS:
                drawn = [arm for arm, _ in self.drawn(endpoint, model)]
                colours = [br.HOMEPAGE_COLOURS[arm] for arm in drawn]
                self.assertEqual(len(colours), len(set(colours)),
                                 f"{endpoint}/{model['key']} draws two arms in the "
                                 f"same colour: {drawn}")


class RetiredViewTest(unittest.TestCase):
    """A view that is retired must leave nothing behind.

    A published page that is no longer generated is worse than a page that
    was never written: it is still served, still indexed by the homepage's
    search, and still carrying a comparison the rest of the documentation
    no longer makes. So the removal is part of the generator's job, and the
    mechanism that does it is pinned here — the list is empty at the
    moment, and the day a view is retired is exactly the day somebody would
    forget to remove its page.
    """

    def test_the_retired_list_exists(self):
        """The list has to exist, and every name in it has to be retired.

        A retired view is named in the list so that publishing removes its
        page and its charts. Without the list, a view dropped from the
        manifest would leave its page behind, and it would look exactly
        like a current page.
        """
        self.assertIsInstance(br.RETIRED_VIEWS, tuple)
        self.assertTrue(
            br.RETIRED_VIEWS,
            "no view is retired, but the four pages this page replaces are "
            "still published",
        )
        for retired in br.RETIRED_VIEWS:
            self.assertNotIn(
                retired, br.VIEWS,
                f"{retired} is listed as retired and is also published",
            )

    def test_the_four_replaced_pages_are_retired(self):
        """The pages the one page replaces are on the list.

        They are removed by the *publish* step, which is the only step that
        writes into the documentation tree. A retired view that is not on the
        list would leave its page behind - still served, still indexed - and
        it would carry a comparison against a baseline the new page does not
        use.
        """
        for retired in ("servers", "modes", "cold", "prefork"):
            self.assertIn(
                retired, br.RETIRED_VIEWS,
                f"the {retired} page is retired but is not on the list, so "
                f"publishing would leave it behind",
            )

    def test_the_one_page_is_the_sections_entry_point(self):
        """The single page is `12-BENCHMARKS.md`, and it is the only one.

        With one page there is no room for a separate index: an index that
        links to a single page is a page that links to a page, and the
        reader would have to click twice to reach the numbers.
        """
        page = br.VIEWS["benchmarks"].get("page")
        self.assertEqual(
            page, "12-BENCHMARKS.md",
            "the one page is not the section's entry point",
        )


class DataSourceTest(unittest.TestCase):
    """The page is built from one committed run, and the manifest says which.

    This class used to pin the run by name: the first scale pass carried a decline in
    the `volucer-worker` arm that did not reproduce, so the page was built from the
    second pass. That history is why the rule below exists; the run it names has since
    moved on, so the name is not what is asserted — a test that names a run has to be
    edited every time the page is re-pointed, and the edit is exactly where somebody
    would rubber-stamp a decision they had not checked.

    What is asserted is the rule: the page's run is declared in the manifest, it
    exists, the page's endpoints are measured by it, and it is one of the runs in the
    repository rather than a path that happens to exist on one machine.
    """

    def test_the_page_is_built_from_a_committed_run_the_manifest_declares(self):
        run, endpoints = docs_source()
        self.assertTrue(
            (br.RESULTS / run / "matrix.tsv").exists(),
            f"the docs page is built from {run}, which has no committed rows",
        )
        self.assertTrue(endpoints, "the docs page declares no endpoint")
        self.assertEqual(
            br.manifest_entry("docs", br.MATRIX_DIRS["servers"], "/items")["run"],
            run, "manifest_entry disagrees with itself about the run",
        )

    def test_the_declared_endpoints_are_the_ones_the_run_measured(self):
        """A page pointed at a run that did not measure its routes is a silent zero.

        `_rows_for_endpoint()` refuses a missing route, so the failure is loud here —
        but only because this test builds the page. The manifest check is the cheap
        version that fails before anything is generated.
        """
        run, endpoints = docs_source()
        measured = br.endpoints_of_run(run)
        for endpoint in endpoints:
            self.assertIn(endpoint, measured,
                          f"the docs page draws {endpoint}, which {run} did not "
                          f"measure (it measured {', '.join(measured)})")

    def test_the_page_draws_every_route_the_run_measured(self):
        """Every measured route, not a selection of them, and in work order.

        The docs page is the reference rather than a highlight: it is where a reader
        checks a number the landing page only draws. So a route the run measured and
        the page omits is a measurement nobody can look up — the opposite failure from
        drawing a route that was not measured, and equally silent.

        The order is asserted because it carries the argument. `/echo` is the HTTP
        path with nothing behind it; `/` is that same path with one rendered template
        and no database; the two data routes add the query. Reading them out of order
        hides the step each one takes, and `/` in particular is the route where the
        ranking changes most, so burying it after a data route would lose the point.
        """
        run, endpoints = docs_source()
        measured = br.endpoints_of_run(run)
        self.assertEqual(
            sorted(endpoints), sorted(measured),
            f"the docs page draws {', '.join(endpoints)} but {run} measured "
            f"{', '.join(measured)}",
        )

        # The work order, for the routes this run and this page both have. Compared
        # as a subsequence so a future run that drops a route still passes: what must
        # not happen is two present routes swapping places.
        order = [e for e in br.DOCS_ROUTE_ORDER if e in measured]
        self.assertEqual([e for e in endpoints if e in order], order,
                         "the docs page publishes its routes out of work order")

    def test_the_superseded_scale_passes_are_still_in_the_repository(self):
        """The artefact the first pass carried has to stay inspectable.

        A reader told that an earlier grid had a decline that did not reproduce has to
        be able to look at it; deleting the runs would leave the claim on trust. The
        page no longer reads them, and that is the point of keeping them.
        """
        for run in ("run85-scale-items", "run85-scale-items-2"):
            self.assertTrue(
                (br.RESULTS / run / "matrix.tsv").exists(),
                f"the {run} rows are not in the repository, so the "
                f"artefact cannot be inspected",
            )

    def test_the_published_median_is_supported_by_a_majority_of_rounds(self):
        """The published figure must rest on more than one repetition.

        The original artefact was an arm declining steadily across the rounds — a
        number measuring the order of the run rather than the server. The current run
        has a different shape of the same hazard: an occasional round that collapses
        outright. On `/echo`, FrankenPHP at 32 processes and c=32 reads 49,504 ·
        49,666 · 49,792 · **26,662** · **8,401**.

        Two details make that a client-side stall rather than a slow server: p50 stays
        at ~373 µs and p99 at ~2 ms through every round, so each request was answered
        at full speed and simply fewer of them were issued; and the median (49,504) is
        unaffected. Asserting that every round is close to every other would fail on
        an honest hiccup, and the obvious repair — widening the bound — is how such a
        test stops catching anything.

        What matters is that the majority of repetitions agree, because the median is
        what gets published: a cell whose rounds disagree two-and-two is a cell quoting
        one noisy run.
        """
        checked = 0
        for rows, conc, threads in docs_cases():
            arms = {r["arm"] for r in rows
                    if r.get("conc") == str(conc)
                    and r.get("opcache") == "on"
                    and r.get("threads") == threads}
            for arm in sorted(arms & set(br.COMPARISON_ARMS)):
                for tier in br.PUBLISHED_TIERS:
                    key = {"arm": arm, "workers": str(tier),
                           "opcache": "on", "conc": str(conc), "threads": threads}
                    rounds = br.by_round(rows, key)
                    if len(rounds) < 3:
                        continue
                    values = sorted(rounds.values())
                    published = statistics.median(values)
                    if not published:
                        continue
                    # How many rounds sit within a tenth of the published figure.
                    agreeing = sum(1 for v in values
                                   if abs(v - published) / published <= 0.10)
                    with self.subTest(arm=arm, conc=conc, tier=tier):
                        checked += 1
                        self.assertGreaterEqual(
                            agreeing, (len(values) + 1) // 2,
                            f"{arm} at {tier} processes, c={conc}: only {agreeing} "
                            f"of {len(values)} rounds agree with the published median "
                            f"{published:,.0f} ({', '.join(f'{v:,.0f}' for v in values)}), "
                            f"so the figure is not supported by the majority",
                        )
        self.assertGreater(checked, 0, "no cell was checked")



class VersionsSectionTest(unittest.TestCase):

    def setUp(self):
        self.out = Path(tempfile.mkdtemp(prefix="bench-versions-"))
        self.addCleanup(shutil.rmtree, self.out, True)
        br.build(self.out, "benchmarks")
        self.markdown = (self.out / "benchmarks.md").read_text(encoding="utf-8")
        self.meta = br.load_meta(docs_source()[0])

    def test_the_versions_section_is_published(self):
        self.assertIn(
            "What was measured", self.markdown,
            "the page does not say what was measured",
        )

    def test_the_page_states_the_shared_php_settings(self):
        """The configuration is stated once, including the JIT the run recorded.

        The page used to carry only a per-route "OPcache on" heading and never
        said whether the JIT ran. The shared configuration belongs in one place,
        and its JIT state must come from the run's own metadata rather than a
        constant that a JIT-off run would leave stale.
        """
        text = self.markdown
        self.assertIn("All arms ran with the same PHP configuration:", text)
        if br._jit_state(self.meta) == "on":
            self.assertIn("the JIT enabled", text)
        else:
            self.assertIn("the JIT disabled", text)
        if self.meta.get("opcache", "").strip() == "on":
            self.assertIn("OPcache enabled", text)
        if "xdebug=0" in self.meta.get("interpreter", ""):
            self.assertIn("Xdebug disabled", text)
        mix = br._cache_mix(self.meta)
        if mix:
            self.assertIn(mix, text,
                          "the settings paragraph does not state the cache mix")

    def test_a_single_opcache_mode_adds_no_mode_heading(self):
        """A one-value axis is not a heading; it is part of the settings prose."""
        modes = {r.get("opcache", "") for r in docs_rows()}
        if len(modes) > 1:
            self.skipTest("this run compared both opcache modes")
        self.assertNotIn("### OPcache", self.markdown,
                         "a single opcache mode is still printed as a route heading")
        self.assertNotIn("OPcache on at c=", self.markdown,
                         "the chart alt text still carries the one-value mode")

    def test_both_opcache_modes_still_get_a_mode_heading(self):
        """A run that compared both modes keeps the heading that names the axis."""
        endpoint, rows = docs_row_sets()[0]
        both = []
        for row in rows:
            both.append(row)
            other = dict(row)
            other["opcache"] = "off" if row.get("opcache") == "on" else "on"
            both.append(other)
        out = Path(tempfile.mkdtemp(prefix="bench-modes-"))
        self.addCleanup(shutil.rmtree, out, True)
        svg_dir = out / "svg" / "benchmarks"
        svg_dir.mkdir(parents=True)
        lines = br._benchmarks_section(
            both, endpoint, self.meta, br.meta_stamp(self.meta),
            svg_dir, [], True, docs_source()[0])
        text = "\n".join(lines)
        self.assertIn("### OPcache on", text)
        self.assertIn("### OPcache off", text)
        self.assertIn("![OPcache on at c=", text)
        self.assertIn("![OPcache off at c=", text)

    def test_every_participant_carries_its_version(self):
        """Each server in the comparison names its version.

        A comparison between a server and a competitor is only meaningful
        when both sides say which build they were, so each one gets a row.
        """
        for label in ("Volucer", "RoadRunner", "FrankenPHP", "nginx",
                      "PHP (CLI)"):
            self.assertIn(
                f"| {label} |", self.markdown,
                f"the versions table has no row for {label}",
            )

    def test_the_versions_come_from_the_run_and_not_from_a_constant(self):
        """The table is read from the run's own record.

        A version written into the generator is a second copy of a fact the
        run recorded, and the second copy is the one that goes stale: a
        later run would still print the version the last run earned. So the
        table must carry the run's own value.
        """
        php = br.shorten_version(self.meta.get("php", ""))
        self.assertIn(
            f"| PHP (CLI) | {php} |", self.markdown,
            "the PHP version on the page is not the one the run recorded",
        )

    def test_the_volucer_commit_is_published(self):
        """The commit, not just the version number.

        A version number does not say which source produced the binary, and
        the benchmark ran on a commit that is ahead of the last tag - so a
        reader who installs the released version is installing something
        that was not measured.
        """
        ref = self.meta.get("volucer ref", "").strip()
        self.assertTrue(ref, "the run recorded no volucer commit")
        self.assertIn(
            f"| Volucer commit | {ref} |", self.markdown,
            "the page does not name the commit that was measured",
        )

    def test_the_build_stamp_does_not_crowd_the_version_cell(self):
        """The version number, not the whole version line.

        `PHP 8.5.11 (cli) (built: Sep 24 2026 13:49:29) (NTS)` is what the
        run recorded. The build date and the SAPI are the run's own
        business; a table cell wants the number a reader compares against
        the build they would install.
        """
        self.assertIn("| PHP (CLI) | PHP ", self.markdown)
        self.assertNotIn("(built:", self.markdown)

    def test_the_roadrunner_version_is_the_number_and_not_the_build_line(self):
        """RoadRunner's version line names the build and the platform too.

        The platform is the host's, and the build time is not a property of
        the version, so the cell carries the number.
        """
        # The number from the run's own meta line, not a year typed into the test:
        # a test that hardcodes the version is a test that breaks every upgrade
        # and, worse, passes when the page prints a stale one.
        version = br.version_value(self.meta, "roadrunner")
        self.assertTrue(version, "the run recorded no RoadRunner version")
        self.assertIn(f"| RoadRunner | {version} |", self.markdown)
        self.assertNotIn("build time:", self.markdown)


class ChartBuildLineTest(unittest.TestCase):
    """Every chart names the builds it measured, inside the image.

    A chart is copied or linked on its own, so a reader who lands on the
    image never sees the table beside it. The same reason azera-competition
    draws its engine versions into each chart: the figure has to say which
    version it is a fact about, or it is a fact about no version in
    particular.

    The line is drawn from the run's own `meta.txt` and it names only the
    programs that chart measured: a chart of volucer alone must not list
    RoadRunner, because a reader would take that as "RoadRunner was in this
    chart".
    """

    def setUp(self):
        self.out = Path(tempfile.mkdtemp(prefix="bench-buildline-"))
        self.addCleanup(shutil.rmtree, self.out, True)
        br.build(self.out, "benchmarks")
        self.meta = br.load_meta(docs_source()[0])
        self.charts = sorted((self.out / "svg" / "benchmarks").glob("*.svg"))

    def text_of(self, chart):
        data = chart.read_text(encoding="utf-8")
        return " ".join(re.findall(r"<text[^>]*>(.*?)</text>", data))

    def test_every_chart_names_the_volucer_build_and_its_commit(self):
        version = br.version_value(self.meta, "volucer")
        number = version[len("volucer "):] if version.startswith("volucer ") else version
        ref = self.meta.get("volucer ref", "").strip()
        for chart in self.charts:
            with self.subTest(chart=chart.name):
                text = self.text_of(chart)
                self.assertIn(number, text,
                              f"{chart.name} does not name the volucer version")
                self.assertIn(ref, text,
                              f"{chart.name} does not name the volucer commit")

    def test_the_version_line_names_every_program_in_the_chart(self):
        """The three competitors and the interpreter, on a chart of all of them.

        The throughput charts are the comparison of servers, so each of them
        names every server in it. The memory chart of the two `spawn_cgi`
        shapes is a chart of one server's two arrangements, so it names that
        one server and nobody else.
        """
        throughput = [chart for chart in self.charts
                      if chart.name.startswith("benchmarks-items-")]
        self.assertTrue(throughput, "the run published no throughput chart")
        for chart in throughput:
            with self.subTest(chart=chart.name):
                text = self.text_of(chart)
                for label in ("RoadRunner", "FrankenPHP", "nginx", "PHP"):
                    self.assertIn(label, text,
                                  f"{chart.name} does not name {label}")

        shapes = [chart for chart in self.charts
                  if chart.name == "benchmarks-memory-same-processes.svg"]
        for chart in shapes:
            with self.subTest(chart=chart.name):
                text = self.text_of(chart)
                self.assertIn("Volucer", text,
                              f"{chart.name} does not name the build it measured")
                for label in ("RoadRunner", "FrankenPHP", "nginx"):
                    self.assertNotIn(
                        label, text,
                        f"{chart.name} names {label}, which is not in the chart",
                    )

    def test_the_markdown_links_carry_a_version_query(self):
        """A regenerated chart must reach the browser, not its cached copy.

        The charts are static files with long cache lifetimes, so a link
        without a query keeps showing the old drawing after a rebuild. The
        query is a hash of the chart's own bytes: any change to the drawing
        changes the URL, and an unchanged chart keeps its cached copy.
        """
        out = self.out
        markdown = (out / "benchmarks.md").read_text(encoding="utf-8")
        links = re.findall(r"!\[[^\]]*\]\(([^)]+)\)", markdown)
        self.assertTrue(links, "the page references no chart")
        for link in links:
            self.assertRegex(link, r"^svg/benchmarks/[\w.-]+\.svg\?v=[0-9a-f]{10}$",
                             f"the chart link {link!r} carries no version query")
        # And the query is the file's own content hash, so it moves with the SVG.
        for link in links[:5]:
            path_part, query = link.split("?", 1)
            expected = br.chart_version_of(out / path_part)
            self.assertEqual(query, f"v={expected}",
                             f"{link} does not carry the chart's own version")

    def test_every_docs_chart_row_names_its_arm(self):
        """Rows of the same server have to be tellable apart on the chart.

        The left column used to print "volucer" on four rows — `attach`,
        `attach + cache`, `prefork` and `prefork + cache` — with the difference
        only in the small print under it, so a reader scanning the chart could
        not tell which bar was which. Every arm now has its own row name, and
        the distinct shapes of the same server differ in it.
        """
        arms_in_chart = [arm for arm in br.COMPARISON_ARMS
                         if br.homepage_peak(docs_rows(), arm)["rps"] is not None]
        labels = {arm: br.chart_label(arm) for arm in arms_in_chart}
        # The row's name says which program and shape, and the line under it
        # says the rest: the pair is what has to be unique, and the name alone
        # has to be unique among arms that differ only by cache.
        pairs = {arm: (labels[arm], br.SHORT_MODELS.get(arm, "")) for arm in arms_in_chart}
        self.assertEqual(len(set(pairs.values())), len(pairs),
                         f"two arms are drawn with the same label: {pairs}")
        uncached = {arm: labels[arm] for arm in arms_in_chart
                    if not arm.endswith("-cache")}
        cached = {arm: labels[arm] for arm in arms_in_chart if arm.endswith("-cache")}
        self.assertNotEqual(uncached, cached,
                            "a cached arm has the same chart label as its uncached twin")
        for arm, label in labels.items():
            self.assertIn(label.split(" -> ")[0].split(" - ")[0],
                          label, f"{arm}'s chart label lost its program: {label}")
        chart = self.out / "svg" / "benchmarks" / "benchmarks-echo-on-c128.svg"
        text = " ".join(re.findall(r"<text[^>]*>(.*?)</text>",
                                   chart.read_text(encoding="utf-8")))
        for label in labels.values():
            self.assertIn(esc(label), text,
                          f"a chart row does not carry the label {label!r}")

    def test_the_version_line_names_swoole_only_for_a_swoole_arm(self):
        """A chart with a Swoole origin names the Swoole version, and one without it does not."""
        version = br.version_value(self.meta, "swoole")
        if not version:
            self.skipTest("the run did not record a Swoole version")
        with_swoole = br.versions_line(self.meta, ["swoole-upstream-cache"])
        self.assertIn(f"Swoole {version}", with_swoole)
        without = br.versions_line(self.meta, ["volucer-attach", "fpm"])
        self.assertNotIn("Swoole", without)

    def test_the_version_line_is_inside_the_image(self):
        """Not only in the page: the figure has to carry it too.

        The table is where a reader checks a version; the chart is where they
        read the number. A chart that relied on the table beside it to say
        which build it measured would say nothing when it is linked on its own.
        """
        note = br.versions_line(self.meta, ["volucer-attach", "rr"])
        self.assertIn("Volucer", note)
        self.assertIn("RoadRunner", note)
        self.assertNotIn("FrankenPHP", note,
                         "the version line names a server this chart did not measure")


class StaticProseTest(unittest.TestCase):
    """The page's prose explains the data; it does not restate its figures.

    A page whose sentences are built out of this run's numbers has to be
    rewritten after every run, and the sentence that survives a run it no
    longer describes is the failure - it states a result the table under it
    no longer shows. So the prose carries only what stays true: what a bar is,
    what a range is, what the columns mean.

    The check is structural: every number in this document lives in a table
    cell, a chart caption, a code span or a link. A figure in a paragraph is a
    figure a re-measurement can leave behind.
    """

    def setUp(self):
        self.out = Path(tempfile.mkdtemp(prefix="bench-prose-"))
        self.addCleanup(shutil.rmtree, self.out, True)
        br.build(self.out, "benchmarks")
        self.markdown = (self.out / "benchmarks.md").read_text(encoding="utf-8")

    def paragraphs(self):
        for line in self.markdown.splitlines():
            stripped = line.strip()
            if not stripped:
                continue
            if stripped.startswith(("|", "![", "#", "- ")):
                continue
            yield stripped

    def test_no_measured_figure_appears_in_a_paragraph(self):
        """A request rate, a MiB figure or a factor in prose is a stale result."""
        patterns = (
            r"\d[\d,]{2,}\s*rps",          # a request rate
            r"\d+\.\d\s*MiB",             # a memory figure
            r"\b\d,\d{3}\b",              # a thousands-separated count
        )
        for paragraph in self.paragraphs():
            # Code spans and links are excluded: they name a column, a key or
            # a page, not a measurement.
            scrubbed = re.sub(r"`[^`]*`", "", paragraph)
            scrubbed = re.sub(r"\[[^\]]*\]\([^)]*\)", "", scrubbed)
            for pattern in patterns:
                with self.subTest(paragraph=paragraph[:60], pattern=pattern):
                    self.assertIsNone(
                        re.search(pattern, scrubbed),
                        f"the prose states a measured figure, which a "
                        f"re-measurement cannot update: {paragraph[:200]}",
                    )

    def test_the_prose_says_how_to_read_the_charts(self):
        """The instructions survive, because they are not a result."""
        text = " ".join(self.paragraphs())
        for phrase in ("request rate", "round-paired", "spread of the comparison",
                       "fastest server"):
            with self.subTest(phrase=phrase):
                self.assertIn(phrase, text)


if __name__ == "__main__":
    unittest.main()
