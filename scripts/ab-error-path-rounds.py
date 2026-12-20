#!/usr/bin/env python3
"""Per-round ratios for the error-path A/B.

A median can hide an outlier or describe a consistent effect; only the per-round
values say which. Every pair is printed with the count of rounds below 1.0, so
"5/5 below 1.0" (consistent) can be told from "3/5" (noise).
"""
import statistics
import sys
import os


def load(path):
    rows = {}
    with open(path, encoding="utf-8") as handle:
        header = handle.readline().rstrip("\n").split("\t")
        index = {name: i for i, name in enumerate(header)}
        for line in handle:
            fields = line.rstrip("\n").split("\t")
            if len(fields) < len(header) or fields[index["rps"]] == "FAIL":
                continue
            rows[(fields[index["variant"]], int(fields[index["round"]]))] = float(
                fields[index["rps"]]
            )
    return rows


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser(
        "~/volucer-error-path-ab/ab-rps.tsv"
    )
    rows = load(path)
    rounds = sorted({r for (_, r) in rows})

    pairs = [
        ("prefix-nopage", "before-nopage", "null control (same code)"),
        ("head-nopage", "before-nopage", "plain 403: head vs before"),
        ("before-page", "before-nopage", "page cost, before"),
        ("prefix-page", "prefix-nopage", "page cost, prefix"),
        ("head-page", "head-nopage", "page cost, head"),
        ("head-page", "before-page", "page path: head vs before"),
    ]

    for num, den, prose in pairs:
        values = []
        for round_ in rounds:
            a, b = rows.get((num, round_)), rows.get((den, round_))
            if a and b:
                values.append(a / b)
        if not values:
            continue
        below = sum(1 for x in values if x < 1.0)
        print(f"{prose}")
        print(f"  {num} / {den}")
        print(f"  rounds: {'  '.join(f'{x:.3f}' for x in values)}")
        print(
            f"  median {statistics.median(values):.3f}x   "
            f"{below}/{len(values)} below 1.0   "
            f"spread {(max(values) - min(values)) * 100:.1f} pp"
        )
        print()


if __name__ == "__main__":
    main()
