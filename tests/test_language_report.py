#!/usr/bin/env python3
"""The language benchmark's report must not publish a ratio it cannot check.

Run with:  python3 -m unittest discover -s tests -v

The specific failure pinned here is a *measurement* one, not a rendering one. A front-end's CPU
share is `core-seconds / wall-seconds`, and when the sampler misses pids the figure comes out low.
A low denominator inflates every ratio derived from it, and nothing in the table looks wrong: a
four-worker nginx sampled as one worker reported 0.36 cores where `/proc` ticks said 1.44, which
turned a 1.5x cost difference into a 6x one.

`table_cpu_attribution` exists to make that impossible to publish without noticing, so these
assertions are about the check firing rather than about the table's appearance.
"""

import importlib.util
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "benchmarks" / "languages" / "scripts" / "report.py"


def load():
    spec = importlib.util.spec_from_file_location("lang_report", SCRIPT)
    module = importlib.util.module_from_spec(spec)
    sys.modules["lang_report"] = module
    spec.loader.exec_module(module)
    return module


class CpuAttributionTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.rep = load()

    def row(self, **over):
        base = {
            "arm": "nginx", "conc": "256", "rps": "70000",
            "p50": "2.5ms", "p99": "8ms", "errors": "0",
            "backend_cpu_us": "40.00", "frontend_cpu_us": "15.43", "frontend_cores": "1.080",
        }
        base.update(over)
        return base

    def test_a_consistent_row_passes(self):
        out = self.rep.table_cpu_attribution([self.row()])
        self.assertTrue(any("Checked in this run" in line for line in out))
        self.assertFalse(any("Check failed" in line for line in out))

    def test_an_undercounted_front_end_is_named(self):
        # 70000 rps at 15.43 us/req is 1.08 cores; 0.36 means the sampler saw a third of it.
        out = self.rep.table_cpu_attribution([self.row(frontend_cores="0.360")])
        text = "\n".join(out)
        self.assertIn("Check failed", text)
        self.assertIn("nginx", text)

    def test_each_row_is_checked_on_its_own(self):
        # Column-wise medians of these three do not satisfy the identity; the rows do. A check
        # written against the medians would fail here for the wrong reason.
        rows = [
            self.row(conc="4", rps="30000", frontend_cpu_us="36.00", frontend_cores="1.080"),
            self.row(conc="16", rps="42000", frontend_cpu_us="34.00", frontend_cores="1.428"),
            self.row(conc="64", rps="51000", frontend_cpu_us="35.00", frontend_cores="1.785"),
        ]
        out = self.rep.table_cpu_attribution(rows)
        self.assertTrue(any("Checked in this run" in line for line in out), "\n".join(out))

    def test_a_table_predating_the_column_is_left_alone(self):
        # An older results file must still report rather than raise or claim a check it did not run.
        out = self.rep.table_cpu_attribution([{"arm": "nginx", "rps": "1", "frontend_cpu_us": "1.0"}])
        self.assertEqual(out, [])

    def test_a_failed_cell_is_skipped_not_counted_as_zero(self):
        out = self.rep.table_cpu_attribution([self.row(rps="FAIL", p50="?", frontend_cores="0")])
        self.assertFalse(any("Check failed" in line for line in out))


class LocaleTest(unittest.TestCase):
    """The harness writes numbers a reader must be able to parse.

    On a German host `awk` formats with a decimal comma. `float("44,71")` is a `ValueError`, and
    `report.py`'s `num()` turns that into `None` -- so a comma does not look like a broken number,
    it looks like a *missing* one, and the CPU column silently empties.
    """

    def test_num_rejects_a_comma_decimal(self):
        rep = load()
        self.assertIsNone(rep.num("44,71"))
        self.assertEqual(rep.num("44.71"), 44.71)


if __name__ == "__main__":
    unittest.main()
