#!/usr/bin/env python3
"""Read ab-error-pages.sh's TSV and report the two ratios that matter.

The estimator is the pair of ratios measured *within a single round*, not the
difference between two medians over the whole run. That is the whole reason the
driver interleaves: a host that drifts over ten minutes charges the drift to the
arm that ran last, and this repository has already published a 22% "effect" that
reversed sign when two binaries were alternated instead of run in blocks.

So, per round and per cell:

    feature = rps(prefix) / rps(before)     what the error pages cost
    fix     = rps(head)   / rps(prefix)     what the five review fixes cost

and the error bar is the spread of those per-round ratios, reported as a median
with the min and max it actually produced. A median ratio whose range straddles
1.0 is reported as "no measurable effect" rather than as a number, because that is
what the data says.

Usage:
    python3 ab-error-pages-report.py [TSV]
        [--base before] [--feature prefix] [--head head]

Defaults to ~/volucer-error-pages-ab/ab-rps.tsv.
"""
import argparse
import os
import statistics
import sys
from collections import defaultdict


def load(path):
    """variant -> endpoint -> conc -> round -> (rps, p50, p99)."""
    rows = {}
    with open(path, encoding="utf-8") as handle:
        header = handle.readline().rstrip("\n").split("\t")
        index = {name: i for i, name in enumerate(header)}
        for line in handle:
            fields = line.rstrip("\n").split("\t")
            if len(fields) < len(header):
                continue
            rps = fields[index["rps"]]
            if rps == "FAIL":
                continue
            key = (
                fields[index["variant"]],
                fields[index["endpoint"]],
                int(fields[index["conc"]]),
                int(fields[index["round"]]),
            )
            rows[key] = (
                float(rps),
                fields[index["p50"]],
                fields[index["p99"]],
            )
    return rows


def ratios(rows, numerator, denominator):
    """Per (endpoint, conc): the list of within-round ratios."""
    out = defaultdict(list)
    for (variant, endpoint, conc, round_), value in rows.items():
        if variant != numerator:
            continue
        other = rows.get((denominator, endpoint, conc, round_))
        if other is None or other[0] == 0:
            continue
        out[(endpoint, conc)].append(value[0] / other[0])
    return out


def describe(samples):
    median = statistics.median(samples)
    return median, min(samples), max(samples)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "tsv",
        nargs="?",
        default=os.path.expanduser("~/volucer-error-pages-ab/ab-rps.tsv"),
    )
    parser.add_argument("--base", default="before")
    parser.add_argument("--feature", default="prefix")
    parser.add_argument("--head", default="head")
    args = parser.parse_args()

    if not os.path.exists(args.tsv):
        sys.exit(f"no results at {args.tsv}")

    rows = load(args.tsv)
    if not rows:
        sys.exit(f"{args.tsv} has no measured rows")

    rounds = sorted({round_ for (_, _, _, round_) in rows})
    print(f"{len(rows)} measured cells over {len(rounds)} round(s)")
    print()

    pairs = [
        (f"{args.feature}/{args.base}", "the feature", args.feature, args.base),
        (f"{args.head}/{args.feature}", "the five fixes", args.head, args.feature),
        (f"{args.head}/{args.base}", "feature + fixes, total", args.head, args.base),
    ]

    for title, prose, num, den in pairs:
        measured = ratios(rows, num, den)
        if not measured:
            print(f"{title:24s} no within-round pairs; the arms did not both measure")
            continue
        print(f"{title}   ({prose})")
        for key in sorted(measured):
            endpoint, conc = key
            median, low, high = describe(measured[key])
            spread = (high - low) * 100
            verdict = ""
            if low <= 1.0 <= high:
                verdict = "   (range straddles 1.0)"
            print(
                f"  {endpoint:<7s} conc {conc:>3}  "
                f"median {median:6.3f}x   range {low:6.3f}-{high:6.3f}x"
                f"  ({spread:5.1f} pp){verdict}"
            )
        # One headline per pair: the median of every within-round ratio, pooled.
        pooled = [r for samples in measured.values() for r in samples]
        median, low, high = describe(pooled)
        print(
            f"  {'':<7s} {'pooled':>7}  median {median:6.3f}x   "
            f"range {low:6.3f}-{high:6.3f}x"
        )
        print()

    # The control check, stated rather than assumed: if the arms are the same code
    # the ratios must sit on 1.0, and a run whose spread is far wider than the
    # effects being looked for cannot answer the question at all.
    print("Read this as: a median ratio within a few percent of 1.000x, whose range")
    print("includes 1.0, is no measurable effect. The range is the honest error bar")
    print("for this host and this run length, not a confidence interval.")


if __name__ == "__main__":
    main()
