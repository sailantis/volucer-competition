#!/usr/bin/env python3
"""Report the error-path A/B on a server-generated 403.

Six arms: three binaries (before / prefix / head) times two shapes (no page
configured / a page configured). Every pair below is measured within a round, so a
host that drifts charges the drift to both sides.

The first pair is the null control, and it is the reason this file exists: on the
`-nopage` shape all three binaries run the same code, so `prefix` against `before`
must be 1.000x. Any offset there is measurement bias.

The pairs that matter: what a configured page costs in each binary. `before`
(5ceaac3) already has a process-wide error-page table, so its page cost is the
baseline the feature must not exceed — not a comparison against nothing.

    before-page / before-nopage    the old cost of substituting a page
    prefix-page / prefix-nopage    the feature as it was before the review fixes
    head-page   / head-nopage      the branch head

If the three are equal, the feature did not change what an error page costs.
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


def per_round(rows, num, den):
    out = []
    for (variant, round_), rps in sorted(rows.items()):
        if variant != num:
            continue
        other = rows.get((den, round_))
        if other:
            out.append(rps / other)
    return out


def line(title, samples, note=""):
    if not samples:
        print(f"{title:34s} no pairs measured")
        return None
    median = statistics.median(samples)
    flag = "  straddles 1.0" if min(samples) <= 1.0 <= max(samples) else ""
    print(
        f"{title:34s} median {median:6.3f}x   "
        f"range {min(samples):6.3f}-{max(samples):6.3f}x{flag}"
    )
    if note:
        print(f"{'':34s} {note}")
    return median


def main():
    path = sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser(
        "~/volucer-error-path-ab/ab-rps.tsv"
    )
    if not os.path.exists(path):
        sys.exit(f"no results at {path}")

    rows = load(path)
    if not rows:
        sys.exit(f"{path} has no measured rows")
    rounds = len({r for (_, r) in rows})
    print(f"{rounds} rounds, {len(rows)} cells\n")

    print("NULL CONTROL — the -nopage shape is the same code in every binary")
    line(
        "  prefix-nopage / before-nopage",
        per_round(rows, "prefix-nopage", "before-nopage"),
        "must be 1.000x; an offset here is the harness, not the feature",
    )
    line(
        "  head-nopage / before-nopage",
        per_round(rows, "head-nopage", "before-nopage"),
    )
    print()

    print("WHAT A CONFIGURED PAGE COSTS, per binary (page / nopage)")
    costs = {}
    for name in ("before", "prefix", "head"):
        costs[name] = line(
            f"  {name}-page / {name}-nopage",
            per_round(rows, f"{name}-page", f"{name}-nopage"),
            "read the file and substitute it",
        )
    print()

    print("DID THE FEATURE CHANGE THAT COST?")
    if all(costs.values()):
        base = costs["before"]
        for name in ("prefix", "head"):
            print(
                f"  {name:7s} relative to before: "
                f"{costs[name] / base:6.3f}x   "
                f"({costs[name] - base:+.2f} absolute on the page-cost ratio)"
            )
    print()

    print("THROUGHPUT, page shape, against the feature's parent")
    line("  head-page / before-page", per_round(rows, "head-page", "before-page"))
    line("  head-nopage / before-nopage", per_round(rows, "head-nopage", "before-nopage"))


if __name__ == "__main__":
    main()
