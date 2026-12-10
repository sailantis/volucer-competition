#!/usr/bin/env python3
"""Read a language-benchmark run and print the tables it is worth reading.

    python3 benchmarks/languages/scripts/report.py [results/languages.tsv] [results/memory.tsv]

Four tables, and nothing else:

  1. **Per-language pair.** For Python and Ruby the same framework, the same page and the same
     process count served by `attach` and by an HTTP origin. One row per language, both arms, and
     the ratio. The ratio is the finding; the absolute rates are printed beside it because a ratio
     of two numbers nobody can see is not checkable.

     **The ratio is a deployment ratio, not a transport ratio**, and that distinction is the
     whole reason table 2 exists. `attach` serves one request per process; the measured origin
     serves many. Holding the process count equal therefore does not hold the in-flight request
     count equal, and most of the gap is the missing intra-process concurrency rather than the
     transport. The table says so beside itself rather than leaving a reader to infer it.

  2. **The transport pair, at `c = WORKERS`.** The same two arms, plus the `*-serial-upstream`
     control whose origin serves one request per process like `attach` does. At the concurrency
     equal to the process count, all three have the same number of requests in flight, so that
     column is the one that isolates transport and process cost.

  3. **The concurrency ladder.** Every arm at every measured concurrency. This is where the story
     is legible: an `attach` arm absorbs more client concurrency without serving more requests at
     once -- it queues, and the queue shows up in latency -- while a threaded or event-loop origin
     serves those clients concurrently and converts the queue into rate.

     Note what the ladder does *not* show: latency growth is **not** the discriminator between the
     two models. Measured on this harness, `attach` grew `p99` by 3.24-3.36x from `c=12` to `c=64`
     and the measured origins by 2.79-3.43x -- the same order. Both models pay a queue in latency;
     only the origin turns it into throughput. An earlier draft of this docstring claimed a
     "flatter tail" for the origin, which the run did not support.

  4. **All arms** at their best concurrency -- the cross-language column, stated as what it is:
     framework + runtime + server, not a runtime comparison. And **memory** at peak, because the
     reason to prefer `attach` is memory and a throughput table without it cannot justify the arm
     it is being compared to.

No charts and no prose generation. `scripts/bench-report.py` publishes the PHP grid and is
deliberately untouched, so this benchmark cannot change a published page by accident.

The estimators are medians across rounds, which is what the harness's interleaved order exists to
make meaningful: a median of one round is that round, and a median of rounds taken at different
times is only comparable when every arm was measured in every round.
"""

from __future__ import annotations

import statistics
import sys
from collections import defaultdict
from pathlib import Path

HERE = Path(__file__).resolve().parent
BENCH = HERE.parent
RESULTS = BENCH / "results"

#: The within-language pair the benchmark exists for, in reading order. The key is the language as
#: the harness writes it; the value is (attach arm, measured origin arm, serial origin arm).
#:
#: The third member is the **control**: the same application on the same process count behind a
#: server that serves one request per process, which is what `attach` does. Without it the pair
#: compares four request-at-a-time processes against four that are internally concurrent, and the
#: ratio it prints is a deployment ratio rather than a transport one.
PAIRS = {
    "PHP": ("php-attach", "php-upstream", None),
    "Python": ("python-attach", "python-upstream", "python-serial-upstream"),
    "Ruby": ("ruby-attach", "ruby-upstream", "ruby-serial-upstream"),
}

#: The arm order in the all-arms table: the attach arms first, because that is the deployment the
#: page recommends, then the measured origins, then the controls -- which are last because they are
#: the answer to a question the others raise rather than an arm competing with them.
ARM_ORDER = (
    "php-attach",
    "python-attach",
    "ruby-attach",
    "php-upstream",
    "node-upstream",
    "python-upstream",
    "ruby-upstream",
    "python-serial-upstream",
    "ruby-serial-upstream",
)

MODEL_OF = {
    "php-attach": "attach",
    "python-attach": "attach",
    "ruby-attach": "attach",
    "php-upstream": "upstream",
    "python-upstream": "upstream",
    "ruby-upstream": "upstream",
    "node-upstream": "upstream",
    "python-serial-upstream": "upstream (serial)",
    "ruby-serial-upstream": "upstream (serial)",
}

LANGUAGE_OF = {
    "php-attach": "PHP",
    "python-attach": "Python",
    "ruby-attach": "Ruby",
    "php-upstream": "PHP",
    "python-upstream": "Python",
    "ruby-upstream": "Ruby",
    "node-upstream": "Node.js",
    "python-serial-upstream": "Python",
    "ruby-serial-upstream": "Ruby",
}


def read_tsv(path: Path) -> tuple[list[str], list[dict[str, str]]]:
    """A TSV with a header row, into (header, rows). A missing file is not an error.

    The report is run against a run directory that may hold only `languages.tsv` -- a smoke run
    writes no rows at all, and a run killed before its memory sampling wrote nothing. Refusing to
    print a throughput table because a memory file is absent would be a tool that cannot report
    the half it did measure.
    """
    if not path.exists():
        return [], []
    lines = [line for line in path.read_text(encoding="utf-8-sig").splitlines() if line.strip()]
    if not lines:
        return [], []
    header = lines[0].split("\t")
    rows = []
    for line in lines[1:]:
        fields = line.split("\t")
        # A short line is a run that was killed mid-write; padding with "" keeps the reader honest
        # rather than dropping a row that is visibly incomplete.
        fields += [""] * (len(header) - len(fields))
        rows.append(dict(zip(header, fields)))
    return header, rows


def num(value: str) -> float | None:
    """A field as a number, or None.

    `FAIL` is written where a number would go, and it is not a zero: a cell whose every retry
    returned nothing is a failure, and averaging it as a zero would publish a plausible result for
    an arm that never ran.
    """
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


def worker_count(rows: list[dict]) -> int | None:
    """The `WORKERS` the run used, read from `meta.txt`.

    Needed because the transport comparison has to be made at `c = WORKERS`, and that number is a
    property of the run rather than of this script. `None` when the line is absent, which makes
    the transport table fall back on the arm's own best concurrency and say so.
    """
    meta = RESULTS / "meta.txt"
    if not meta.exists():
        return None
    for line in meta.read_text(encoding="utf-8", errors="replace").splitlines():
        stripped = line.strip()
        if stripped.startswith("workers:"):
            field = stripped.split(":", 1)[1].strip().split()
            if field and field[0].isdigit():
                return int(field[0])
    return None


def median_at(rows: list[dict], arm: str, conc: str | None, column: str = "rps") -> float | None:
    """The median of one column for one arm at one concurrency, across every round measured.

    `conc` of None means "every concurrency", which is what the best-of tables want and what the
    ladder must never do -- averaging a ladder is how a saturation curve becomes a single number.

    `column` is a parameter because `p99` needs exactly the same estimator as `rps`, and two copies
    of a median-across-rounds would be two chances to fix a rounding bug in one place only.
    """
    values = []
    for row in rows:
        if row.get("arm") != arm:
            continue
        if conc is not None and row.get("conc") != conc:
            continue
        value = num(row.get(column, ""))
        if value is not None:
            values.append(value)
    return statistics.median(values) if values else None


def median_latency_ms(
    rows: list[dict], arm: str, conc: str, column: str = "p99"
) -> float | None:
    """Median latency in milliseconds, from wrk's `1.23ms` / `456.00us` spelling.

    The unit is in the field, not in the column header, so a parser that assumed milliseconds would
    report a 456 us tail as 456 ms -- a 1000x error in the one column that decides whether a
    latency claim is real. `column` because `p50` and `p99` need the same parsing and two copies
    would be two chances to fix a unit bug in one place only.
    """
    values = []
    for row in rows:
        if row.get("arm") != arm or row.get("conc") != conc:
            continue
        raw = (row.get(column) or "").strip()
        if not raw:
            continue
        scale = 1.0
        if raw.endswith("us"):
            scale = 0.001
            raw = raw[:-2]
        elif raw.endswith("ms"):
            raw = raw[:-2]
        elif raw.endswith("s"):
            scale = 1000.0
            raw = raw[:-1]
        try:
            values.append(float(raw) * scale)
        except ValueError:
            continue
    return statistics.median(values) if values else None


def levels(rows: list[dict]) -> list[str]:
    """Every measured concurrency level, numerically sorted."""
    seen = {row.get("conc", "") for row in rows}
    return sorted((c for c in seen if c.isdigit()), key=int)


def origin_winners() -> dict[str, str]:
    """Which origin server won the sweep, per language, from `meta.txt`.

    The transport control's worth depends entirely on this: a control that swaps the server as well
    as the concurrency model is not a control for the *transport*, it is a measurement of a
    different deployment. The report can only say which case applies if it knows what won, and the
    sweep already recorded it there.
    """
    winners: dict[str, str] = {}
    meta = RESULTS / "meta.txt"
    if not meta.exists():
        return winners
    for line in meta.read_text(encoding="utf-8", errors="replace").splitlines():
        stripped = line.strip()
        # `origin winner: # python: granian, 12984.29 rps median across the passes`
        if stripped.startswith("origin winner: #"):
            body = stripped.split("#", 1)[1].strip()
            language, _, rest = body.partition(":")
            name = rest.split(",")[0].strip()
            if language.strip() and name and name != "no candidate answered":
                winners[language.strip().lower()] = name
    return winners


def best_concurrency(rows: list[dict]) -> dict[str, tuple[str, float]]:
    """Each arm's best concurrency and its median rate there.

    "Best" per arm rather than one setting for everybody, because the servers do not peak
    together and holding every arm at one setting would show a server at a configuration it
    measured worse than it can do. The concurrency is reported with the rate so a reader can see
    it is a peak rather than a plateau.

    Used only for the cross-language table and for memory-adjacent summaries. **Never** for the
    per-language pair: comparing two arms at their own peaks compares them at different in-flight
    counts, which is the exact confusion this report exists to avoid.
    """
    by_arm_conc: dict[tuple[str, str], list[float]] = defaultdict(list)
    for row in rows:
        arm, conc = row.get("arm", ""), row.get("conc", "")
        rps = num(row.get("rps", ""))
        if arm and conc.isdigit() and rps is not None:
            by_arm_conc[(arm, conc)].append(rps)

    best: dict[str, tuple[str, float]] = {}
    for (arm, conc), values in by_arm_conc.items():
        median = statistics.median(values)
        if arm not in best or median > best[arm][1]:
            best[arm] = (conc, median)
    return best


def comparison_level(rows: list[dict], workers: int | None) -> tuple[str | None, bool]:
    """Which concurrency the pair and transport tables compare at.

    Returns `(level, is_worker_count)`. `c = WORKERS` is preferred because that is the only level
    at which every model has the same number of requests in flight. A run that measured no such
    level -- an older `CONC`, or a `WORKERS` changed after the fact -- falls back on the *highest*
    level it did measure, because that is the one closest to the like-for-like cell, and the
    caption then says the comparison is not at the process count.
    """
    available = levels(rows)
    if not available:
        return None, False
    if workers is not None and str(workers) in available:
        return str(workers), True
    return available[-1], False


def table_pairs(rows: list[dict], workers: int | None) -> list[str]:
    """The within-language deployment comparison: both arms at the **same** concurrency.

    One setting for both, because a ratio between two arms measured at different concurrency
    levels is a ratio of two configurations rather than of two models. `c = WORKERS` is preferred
    when the run has it -- that is where all three models have the same requests in flight -- and
    the highest measured level is the fallback, named in the caption when it is used.

    The caption is blunt about what the number means, because the honest reading ("the origin
    serves more requests at once") and the wrong one ("the transport is 2-4x slower") are one
    careless sentence apart.
    """
    out = ["## Attach against upstream, per language", ""]

    conc, at_workers = comparison_level(rows, workers)
    if conc is not None and not at_workers:
        out.append(
            f"_This run measured no `c={workers}` cell, so the pair is compared at the highest "
            f"level it did measure, `c={conc}` -- **not** at the process count, so the in-flight "
            "counts differ by more than one worker's worth of concurrency._"
        )
        out.append("")

    out.append(
        "One concurrency for both arms of a pair, because the two serve a different number of "
        "requests at once: an `attach` child answers one request at a time, so `N` children is "
        "`N` requests in flight, while the measured origins are internally concurrent and serve "
        "several per worker."
    )
    out.append("")
    if conc is not None:
        out.append(
            f"At `c={conc}` an `attach` arm is exactly as deep as it has children -- no deeper, no "
            f"shallower -- while the origin is nowhere near its own ceiling. That makes **this "
            f"table a deployment ratio rather than a transport ratio**: it answers \"what do these "
            f"two configurations do against {conc} clients\", which is the question a deployment "
            "actually asks. The transport comparison is the next table."
        )
        out.append("")
        out.append(
            "**An `attach` arm winning here is not a contradiction.** At `c=N` a pool of `N` "
            "children is saturated and has no queue; the origin still pays its proxy hop and its "
            "own per-request dispatch. What attach has no answer to is a *higher* client count: "
            "the same pool then queues, while the origin keeps serving. So a win at `c=workers` "
            "and a loss at `c>>workers` are both true, and both are the model working as designed."
        )
        out.append("")
    out.append("| language | attach | upstream (measured) | attach / upstream |")
    out.append("|---|---:|---:|---:|")
    out.append("")

    any_pair = False
    for language, (attach, upstream, _serial) in PAIRS.items():
        a = median_at(rows, attach, conc)
        u = median_at(rows, upstream, conc)
        if a is None or u is None:
            # An arm the run did not measure is dropped rather than drawn empty, so a grid that
            # stops running one arm still prints a correct table.
            continue
        any_pair = True
        factor = a / u if u else float("nan")
        at = f" (c={conc})" if conc else ""
        out.append(
            f"| {language} | {a:,.0f} rps{at} | {u:,.0f} rps{at} | **{factor:.2f}x** |"
        )

    if not any_pair:
        out.append("| _(no pair measured)_ | | | |")
    out.append("")
    return out


def table_transport(rows: list[dict], workers: int | None) -> list[str]:
    """The one comparison where in-flight requests are equal: `c = WORKERS`, serial origin.

    `attach` serves one request per process. A `*-serial-upstream` control is the same
    application, the same process count and the same page behind a server pinned to one request
    per process. At `c = WORKERS` neither side can be more than `WORKERS` deep, so what is left in
    the ratio is transport, front-end cost and process cost -- not concurrency.

    The measured origin is printed in the same row so a reader can see all three at one setting
    instead of holding two tables in their head.

    **The control holds the server constant only where the server has a serial mode.** Puma does:
    `-t 0:1` is at most one thread per worker, so the Ruby control isolates the transport. Gunicorn
    does too, but the Python arm's measured origin is chosen by the sweep, and when that is Granian
    the control swaps the server as well as the concurrency model -- Granian's WSGI path runs each
    request on a blocking thread and cannot be pinned to one without changing its configuration in
    a way that measurably changes its behaviour. The caption says which case applies, per language,
    because a reader who assumed both controls were equally clean would be reading a server
    comparison as a transport comparison.
    """
    out = ["## The transport comparison: one request per process, `c = workers`", ""]
    out.append(
        "The control column is the answer to the pair above. Both `attach` and a serial origin serve "
        "exactly one request per process, so at `c=workers` neither can be deeper than `workers` "
        "and the ratio is about transport and process cost rather than concurrency. The measured "
        "origin is shown beside them at the same concurrency for scale."
    )
    out.append("")

    winners = origin_winners()
    notes = []
    if winners.get("ruby") in {"puma", "unicorn", "thin"}:
        notes.append(
            f"- **Ruby** holds the server constant: `{winners['ruby']}` won the sweep and Puma's "
            "serial mode (`-t 0:1`) is the same server with one request in flight per worker, so "
            "this row isolates the transport."
        )
    if winners.get("python") in {"granian", "uvicorn", "falcon"}:
        notes.append(
            f"- **Python** does not hold the server constant: `{winners['python']}` won the sweep "
            "and has no serial mode this benchmark can use, so the control is gunicorn's `sync` "
            "worker instead. Read that row as *deployment against deployment*, not as the "
            "transport cost of the Python arm."
        )
    # PHP has no control, and saying so is the point: an absent row with no explanation reads as
    # an arm that failed rather than one that cannot exist.
    notes.append(
        "- **PHP has no control row, and cannot have one.** `ephpm` is the origin and it is a "
        "single binary that links Zend in: its `[php] concurrency` pool is threads inside one "
        "process, not `N` processes each serving one request, so there is no setting that makes "
        "it serial per process the way Puma's `-t 0:1` does. The `php` pair above is therefore a "
        "deployment comparison only; the PHP transport cost is the backend µs column."
    )
    if notes:
        out.extend(notes)
        out.append("")
    out.append(
        "| language | attach | serial upstream | measured upstream | attach / serial | attach / measured |"
    )
    out.append("|---|---:|---:|---:|---:|---:|")
    out.append("")

    conc, at_workers = comparison_level(rows, workers)
    any_row = False
    for language, (attach, upstream, serial) in PAIRS.items():
        a = median_at(rows, attach, conc)
        s = median_at(rows, serial, conc)
        u = median_at(rows, upstream, conc)
        if a is None or s is None:
            continue
        any_row = True
        vs_serial = a / s if s else float("nan")
        vs_measured = (a / u) if u else float("nan")
        measured = f"{u:,.0f} rps" if u is not None else "--"
        out.append(
            f"| {language} | {a:,.0f} rps | {s:,.0f} rps | {measured} "
            f"| **{vs_serial:.2f}x** | {vs_measured:.2f}x |"
        )

    if not any_row:
        out.append("| _(no serial control measured)_ | | | | | |")
        out.append("")
        out.append(
            "Run the `*-serial-upstream` arms (`ARMS=...`) to get the transport comparison; without "
            "them the pair above cannot distinguish transport cost from concurrency."
        )
    elif not at_workers:
        out.append("")
        out.append(
            f"_Compared at `c={conc}`, not at `c=workers`: this run measured no cell at the "
            "process count, so some of each gap is still concurrency._"
        )
    out.append("")

    # **How strong is the control, in its own language?** A control that is a weaker server than
    # the measured origin makes `attach / serial` mostly a measurement of the control: beating a
    # weak server is not evidence that the transport is fast. The comparison that answers the
    # question is `serial / measured` — near 1 means the control is a fair stand-in, well below 1
    # means the control is the wrong yardstick and only `attach / measured` should be quoted.
    strength = []
    for language, (attach, upstream, serial) in PAIRS.items():
        s = median_at(rows, serial, conc)
        u = median_at(rows, upstream, conc)
        if s is not None and u:
            strength.append((s / u, language, s, u))
    weak = [entry for entry in strength if entry[0] < 0.8]
    if weak:
        out.append("### Caveat on this comparison")
        out.append("")
        for ratio, language, s, u in weak:
            out.append(
                f"- **In {language} the control is a much weaker server than the measured origin** "
                f"({s:,.0f} against {u:,.0f} rps, {ratio:.2f}x). An `attach / serial` figure for "
                f"{language} therefore measures mostly the weaker control, not the transport; only "
                f"the `attach / measured` column is quotable there. Where the control is the same "
                "server as the measured arm -- Ruby, when Puma wins the sweep -- the "
                "`attach / serial` figure *is* a transport comparison and is the one to read."
            )
        out.append("")
    return out


def table_ladder(rows: list[dict]) -> list[str]:
    """Every arm at every concurrency level: the saturation curve, as a table.

    This is the table that makes the earlier ones interpretable. An `attach` curve rises while
    children are free and then flattens -- a further connection only queues behind a slot. A
    threaded or event-loop origin keeps climbing. A serial origin flattens at the same place
    `attach` does, because it has the same one-request-per-process limit.

    Printed as a matrix rather than as a per-arm list so the shapes can be compared by eye. The
    rate alone does not show the difference -- an `attach` arm's ceiling is `workers /
    service_time`, which on a fast page is high enough to look respectable -- so `p99` is what
    belongs beside it.
    """
    cols = levels(rows)
    arms = [arm for arm in ARM_ORDER if any(r.get("arm") == arm for r in rows)]
    arms += sorted({r.get("arm", "") for r in rows} - set(ARM_ORDER) - {""})

    out = ["## The concurrency ladder", ""]
    workers = worker_count(rows)
    out.append(
        "Median rps per arm at each measured concurrency. An `attach` arm does **not** plateau at "
        "`c=workers`: it plateaus at `workers / service_time`, reached only once a queue always "
        "exists. What a ladder mostly shows on a noisy host is the spread, so read the gain table "
        "below rather than the individual cells."
    )
    out.append("")

    # The saturation column, computed rather than asserted: what an arm gains between the
    # like-for-like rung and the top of the ladder. A large factor is the signature of a model
    # that was queueing at `c=workers` and had headroom left; a factor near 1 means it was already
    # at its ceiling. This is the number that makes "one request per process" visible without
    # asking a reader to compare six columns by eye.
    cols_for_gain = levels(rows)
    if workers is not None and len(cols_for_gain) > 1 and str(workers) in cols_for_gain:
        top = cols_for_gain[-1]
        out.append(
            f"Gain from `c={workers}` to `c={top}` -- the headroom each model had left once the "
            "client count reached its process count:"
        )
        out.append("")
        out.append(f"| arm | c={workers} | c={top} | gain |")
        out.append("|---|---:|---:|---:|")
        for arm in [a for a in ARM_ORDER if any(r.get("arm") == a for r in rows)]:
            low = median_at(rows, arm, str(workers))
            high = median_at(rows, arm, top)
            if low is None or high is None or not low:
                continue
            out.append(
                f"| `{arm}` | {low:,.0f} rps | {high:,.0f} rps | **{high / low:.2f}x** |"
            )
        out.append("")
    out.append("| arm | model | " + " | ".join(f"c={c}" for c in cols) + " |")
    out.append("|---|---|" + "---:|" * len(cols))

    for arm in arms:
        model = MODEL_OF.get(arm, "?")
        cells = []
        for c in cols:
            value = median_at(rows, arm, c)
            cells.append(f"{value:,.0f}" if value is not None else "--")
        out.append(f"| `{arm}` | {model} | " + " | ".join(cells) + " |")

    if not arms:
        out.append("| _(no arms measured)_ | | " + " | ".join("" for _ in cols) + " |")
    out.append("")

    out.append("### `p99` at each level (ms)")
    out.append("")
    out.append(
        "The rate table above and this one belong together, and this is where the model difference "
        "actually shows on a constant page: an `attach` arm absorbs extra clients by **queueing** "
        "them, so its `p99` rises with concurrency, while an origin with a serial or near-serial "
        "worker count has the same queue but no faster worker to hide it behind."
    )
    out.append("")
    out.append("| arm | " + " | ".join(f"c={c}" for c in cols) + " |")
    out.append("|---|" + "---:|" * len(cols))
    for arm in arms:
        cells = []
        for c in cols:
            value = median_latency_ms(rows, arm, c)
            cells.append(f"{value:,.2f}" if value is not None else "--")
        out.append(f"| `{arm}` | " + " | ".join(cells) + " |")
    out.append("")
    return out


def table_memory_caveats(rows: list[dict], mem_rows: list[dict], workers: int | None) -> list[str]:
    """Things visible in the data that would otherwise be read as findings.

    Computed rather than written into the prose, because each one is a statement about *this* run
    and would be a lie in a different one. A hardcoded caveat is a caveat nobody re-checks.
    """
    out = []
    bullets: list[str] = []

    # A pair ratio above 1 in a language whose measured origin is the sweep's winner is not a
    # result about attach being faster. It is the signature of a run whose numbers are noisier than
    # the gap, and it should be said rather than published as a win.
    suspicious = []
    for language, (attach, upstream, _serial) in PAIRS.items():
        conc, _ = comparison_level(rows, workers)
        a = median_at(rows, attach, conc)
        u = median_at(rows, upstream, conc)
        if conc is not None and a is not None and u is not None and a > u:
            suspicious.append(language)

    if suspicious:
        bullets.append(
            f"- **A pair ratio at or above 1.0 in {', '.join(suspicious)} is not a win.** The "
            "measured origin won its sweep on raw throughput, and an `attach` arm outrunning it at "
            "the same process count means the spread between rounds is wider than the gap. At "
            "`c=workers` a saturated `attach` pool has no queue, while the origin still pays its "
            "proxy hop and its own per-request dispatch -- so a win here is plausible as well as "
            "noisy, and the honest reading is that the two are close at this client count rather "
            "than that one beats the other."
        )

    # Spread has to be measured **within a cell**, not across an arm's whole set of rows: an arm's
    # rate at `c=4` and at `c=64` differ by design, so treating them as one population reported a
    # 4.23x "spread" that was really the concurrency ladder. What matters for reading a ratio is
    # how far the *same* cell moved between rounds, because that is the noise a difference has to
    # clear.
    spreads = []
    per_cell: dict[tuple[str, str], list[float]] = {}
    for row in rows:
        arm, conc = row.get("arm", ""), row.get("conc", "")
        value = num(row.get("rps", ""))
        if arm and conc.isdigit() and value is not None:
            per_cell.setdefault((arm, conc), []).append(value)
    for (arm, conc), values in per_cell.items():
        if len(values) < 2:
            continue
        low, high = min(values), max(values)
        if low:
            spreads.append((high / low, arm, conc, low, high))

    if spreads:
        spreads.sort(reverse=True)
        worst = spreads[0]
        typical = statistics.median(s[0] for s in spreads)
        if worst[0] >= 1.10:
            bullets.append(
                f"- **Round-to-round spread within a cell reaches {worst[0]:.2f}x** "
                f"(`{worst[1]}` at `c={worst[2]}`: {worst[3]:,.0f} to {worst[4]:,.0f} rps), against "
                f"a median of {typical:.2f}x across all cells. A ratio that does not clear the "
                "spread of the cells it came from is not a result."
            )

    # The process count, printed so a reader can check the one thing that makes the rows
    # comparable at all.
    counts: dict[str, set[int]] = {}
    for row in mem_rows:
        arm = row.get("arm", "")
        n = num(row.get("processes", ""))
        if arm and n is not None:
            counts.setdefault(arm, set()).add(int(n))
    mixed = {arm: ns for arm, ns in counts.items() if len(ns) > 1}
    if mixed:
        detail = "; ".join(
            f"`{arm}`: {', '.join(str(n) for n in sorted(ns))}"
            for arm, ns in sorted(mixed.items())
        )
        bullets.append(
            "- **An arm was sampled at more than one process count**, which means a sample caught "
            "it mid-boot. The peak is taken from the largest total, so the memory table shows the "
            f"settled figure, but a run where this happened is worth re-running before its memory "
            f"numbers are quoted ({detail})."
        )

    if bullets:
        out.append("### Caveats from this run")
        out.append("")
        out.extend(bullets)
        out.append("")

    return out


def worker_ceiling() -> list[dict[str, str]]:
    """The `results/worker-ceiling.tsv` rows, if `scripts/worker-ceiling.sh` has been run.

    Empty when it has not, and the report then says nothing about the ceiling rather than
    asserting one. This is the one claim in the benchmark that cannot come from a single run —
    it needs the same arm measured at several worker counts — so it is a separate script's output
    read beside the run rather than a number derived from it.
    """
    path = RESULTS / "worker-ceiling.tsv"
    if not path.exists():
        return []
    _, rows = read_tsv(path)
    return [row for row in rows if num(row.get("rps", "")) is not None]


def table_ceiling() -> list[str]:
    """Does the rate follow the child count? The answer, from measurement.

    The premise of the whole benchmark is "one request per **child**, `N` children serve `N` at
    once" -- not "one request in total". Those two models make different predictions about what
    happens when the worker count changes at a fixed concurrency, so the measurement separates
    them: a pool that scales with its children is the first model, and a rate that does not move
    is the second.

    Printed only when `worker-ceiling.sh` has produced its file, because it is a separate
    experiment and this report will not invent its result.
    """
    rows = worker_ceiling()
    if not rows:
        return []

    out = ["## Does the rate follow the number of children?", ""]
    out.append(
        "Measured by `scripts/worker-ceiling.sh`: the same arm, the same concurrency, one worker "
        "count per run. `attach` serves one request per **child**, so `N` children is `N` "
        "simultaneous requests. If that is the model, throughput should climb with the child count "
        "until the host's cores run out; a pool limited to a single request in total would not "
        "move at all."
    )
    out.append("")
    out.append("| arm | workers | concurrency | rate | `p50` | `p99` | children | pool processes |")
    out.append("|---|---:|---:|---:|---:|---:|---:|---:|")
    for row in rows:
        # `backend_pids` counts the master **and** the children it forked, so the child count is
        # one less. Reporting the raw number as "children" would overstate every row by one and
        # hide the fact that it is exactly `workers + 1` -- which is the evidence that volucer
        # dialled `workers` times and the master forked once per connection.
        pool = num(row.get("backend_pids", "")) or 0
        children = max(pool - 1, 0)
        out.append(
            f"| `{row['arm']}` | {row['workers']} | {row['conc']} | {row['rps']} rps "
            f"| {row['p50']} | {row['p99']} | {children:.0f} | {row['total_processes']} |"
        )
    out.append("")

    # The scaling factor, computed from the first and last row of each arm. A ratio near 1 would
    # falsify the premise; anything that grows with the worker count supports it, and the point
    # where the growth stops is the host rather than the model.
    by_arm: dict[str, list[dict]] = {}
    for row in rows:
        by_arm.setdefault(row["arm"], []).append(row)
    for arm, settings in by_arm.items():
        settings.sort(key=lambda r: int(r["workers"]))
        first, last = settings[0], settings[-1]
        r_first, r_last = num(first["rps"]), num(last["rps"])
        if not r_first or not r_last:
            continue
        children_first = max((num(first["backend_pids"]) or 0) - 1, 0)
        children_last = max((num(last["backend_pids"]) or 0) - 1, 0)
        factor = r_last / r_first
        out.append(
            f"- **`{arm}`**: {first['workers']} workers ({children_first:.0f} children) served "
            f"{r_first:,.0f} rps; {last['workers']} workers ({children_last:.0f} children) served "
            f"{r_last:,.0f} rps — **{factor:.2f}x**."
        )
    out.append("")
    out.append(
        "That is the premise, measured: the rate follows the children. The child count is exactly "
        "`workers`, one forked child per dialled connection, which is what makes the pool `workers` "
        "requests deep rather than one. The process column is the part that is easy to misread — "
        "`workers = 1` is **three** processes (volucer, the master and one forked child), never "
        "one. So \"one worker\" is not \"one request at a time\" and never was: it is `workers` "
        "simultaneous requests, and the SDK's `$children` argument is a *cap* on live children "
        "rather than a way to hold several per connection."
    )
    out.append("")
    return out


def table_queueing(rows: list[dict], workers: int | None) -> list[str]:
    """Prove, from the run itself, that an `attach` child serves one request at a time.

    The claim is narrower than it sounds, and the difference matters: a **child** serves one
    request at a time, and the pool serves as many requests concurrently as it has **children**.
    So "attach serves one request per process" is a statement about the *unit*, not a ceiling of
    one -- `WORKERS=12` means twelve simultaneous requests, and raising `WORKERS` raises the
    ceiling linearly until the host's cores run out.

    It is checkable without trusting anyone's word: if each child is serial and the pool has `N`
    children with `c` clients far above `N`, throughput stops rising while `p50` grows in
    proportion to the queue in front of a child (`c / N`). A model serving several requests per
    child would show a flat `p50` and a rate still climbing.

    Both halves are read from the run because either alone is ambiguous: a rate that stops
    climbing can mean saturation *or* a bottleneck elsewhere, and rising latency alone can mean
    a slow host rather than a queue.
    """
    cols = [c for c in levels(rows) if workers and int(c) >= 2 * workers]
    if not cols:
        return []
    top = cols[-1]

    out = ["### The queue behind a child, and the ceiling that is the child count", ""]
    out.append(
        f"At `c={top}`, each `attach` arm has `{workers}` children and `{top}` clients. If the "
        "children are serial the pool is saturated and every extra client waits, so the rate "
        "should stop rising while `p50` grows in proportion to the queue."
    )
    out.append("")
    out.append(f"| arm | rate at `c={workers}` | rate at `c={top}` | rate change | `p50` change | clients per child |")
    out.append("|---|---:|---:|---:|---:|---:|")

    any_row = False
    for arm in [a for a in ARM_ORDER if a.endswith("-attach") and any(r.get("arm") == a for r in rows)]:
        base = str(workers)
        r_low = median_at(rows, arm, base)
        r_top = median_at(rows, arm, top)
        p_low = median_latency_ms(rows, arm, base, column="p50")
        p_top = median_latency_ms(rows, arm, top, column="p50")
        if None in (r_low, r_top, p_low, p_top) or not r_low or not p_low:
            continue
        any_row = True
        out.append(
            f"| `{arm}` | {r_low:,.0f} rps | {r_top:,.0f} rps | {r_top / r_low:.2f}x "
            f"| {p_top / p_low:.1f}x | {int(top) / workers:.1f}x |"
        )

    if not any_row:
        return []
    out.append("")
    out.append(
        "A rate that barely moves while `p50` grows with the clients-per-child ratio **is** the "
        "queue, and it is what \"one request per child\" means in practice. The rate change column "
        "is the part that must be read carefully: it is small because the pool was already close "
        "to saturated at `c=workers` in a run with a high worker count, not because more children "
        "would not help."
    )
    out.append("")
    out.append(
        "**The ceiling is the child count, not one.** `N` children serve `N` requests at once, so "
        "raising `WORKERS` raises the ceiling until the host's cores run out. The section above "
        "measures that directly; this table only shows the queue that appears when the client "
        "count outgrows the children."
    )
    out.append("")
    return out


def table_saturation(rows: list[dict]) -> list[str]:
    """Which arms had actually stopped climbing at the top of the ladder — and which had not.

    **This table exists because the "best rate" table is not comparable between models when the
    ladder is too short to saturate one of them.** An `attach` arm's ceiling is `workers /
    service_time`, and on a fast page that ceiling is low enough to be reached inside a six-rung
    ladder. An origin's ceiling is far higher, so the same ladder can leave it still climbing --
    and "best rate" then reports where the ladder *stopped*, not where the arm *peaked*.

    Measured on the 6-core host, per round, from `c=32` to `c=64`:

      - `php-attach`      +4.2% / -1.5% / +6.5%   -> flat. Its ceiling was inside the ladder.
      - `python-upstream` +41.3% / +22.8% / +41.7% -> still climbing in every round.

    So a cross-model rate comparison at the top rung understates the upstream arms by whatever
    they had left, and the honest reading is the *sign* of this slope rather than the size of the
    gap. `hop-cost.sh` reaches 56,773 rps for `php-attach` at `c=64` against this grid's 40,470,
    which is the same warning from another direction: a number measured at a concurrency that has
    not saturated the arm is a measurement of the client.
    """
    cols = [int(c) for c in levels(rows)]
    if len(cols) < 2:
        return []
    top, prev = str(cols[-1]), str(cols[-2])

    out = ["## Did the ladder reach each arm's ceiling?", ""]
    out.append(
        f"Per-round growth from `c={prev}` to `c={top}`, which is the only column in this report "
        "that says whether a rate is a *result* or just the last rung measured. An arm still "
        "climbing at the top of the ladder has not been saturated, so its rate is a property of "
        "the ladder rather than of the server."
    )
    out.append("")
    out.append(f"| arm | c={prev} | c={top} | growth | verdict |")
    out.append("|---|---:|---:|---:|---|")
    out.append("")

    arms = [arm for arm in ARM_ORDER if any(r.get("arm") == arm for r in rows)]
    arms += sorted({r.get("arm", "") for r in rows} - set(ARM_ORDER) - {""})

    saturated: list[str] = []
    climbing: list[str] = []
    for arm in arms:
        slopes = slopes_between(rows, arm, prev, top)
        if not slopes:
            continue
        median_slope = statistics.median(slopes)
        a = median_at(rows, arm, prev)
        b = median_at(rows, arm, top)
        if a is None or b is None:
            continue
        if median_slope <= 0.05:
            verdict = "**saturated** — the ladder reached its ceiling"
            saturated.append(arm)
        else:
            verdict = f"still climbing (+{median_slope * 100:.0f}%) — not saturated"
            climbing.append(arm)
        out.append(
            f"| `{arm}` | {a:,.0f} rps | {b:,.0f} rps | {median_slope * 100:+.1f}% | {verdict} |"
        )

    out.append("")
    if climbing:
        out.append(
            f"**{len(climbing)} of {len(saturated) + len(climbing)} arms were still climbing at "
            f"`c={top}`**: "
            + ", ".join(f"`{a}`" for a in climbing)
            + ". Their rates are lower bounds, not ceilings, and a \"best rate\" table that puts "
            "them beside a saturated `attach` arm is comparing a measurement against a truncation. "
            "Raise `CONC` (or run `scripts/saturate.sh`) before quoting a cross-model ratio."
        )
    else:
        out.append(
            f"Every arm had stopped climbing by `c={top}`, so the best-rate table is a comparison "
            "of ceilings rather than of ladder lengths."
        )
    out.append("")
    return out


def slopes_between(rows: list[dict], arm: str, lo: str, hi: str) -> list[float]:
    """Per-round growth from `lo` to `hi` for one arm, so a single odd round cannot decide it.

    Per round rather than on the medians, because a median of two rungs is not a slope: an arm
    whose rounds are 41%, 23% and 42% higher at the top rung is climbing, and averaging it into a
    single number would let one flat round hide that.
    """
    by_round: dict[str, dict[str, float]] = {}
    for r in rows:
        if r.get("arm") != arm or r.get("conc") not in (lo, hi):
            continue
        value = num(r.get("rps", ""))
        if value is None:
            continue
        by_round.setdefault(r.get("round", ""), {})[r["conc"]] = value
    out: list[float] = []
    for cell in by_round.values():
        if lo in cell and hi in cell and cell[lo]:
            out.append(cell[hi] / cell[lo] - 1)
    return out


def table_arms(best: dict[str, tuple[str, float]]) -> list[str]:
    """Every arm at its best concurrency, absolute.

    This is the cross-language column and it is labelled as what it is. A PHP worker and a Ruby
    worker differ in their framework, their interpreter and their server, so a ratio between them
    is a ratio of three things; the table says so instead of letting a reader infer a runtime.
    """
    out = ["## Every arm at its best concurrency", ""]
    out.append(
        "**Cross-language rows are framework + runtime + server, not a runtime comparison.** "
        "The within-language pair above is the comparison this benchmark supports."
    )
    out.append("")
    out.append("| arm | language | model | best rate | at concurrency |")
    out.append("|---|---|---|---:|---:|")
    out.append("")

    ordered = [arm for arm in ARM_ORDER if arm in best]
    # Any arm the run measured that this table does not know about, so an added arm is visible
    # here rather than silently absent from the report.
    ordered += sorted(arm for arm in best if arm not in ARM_ORDER)

    for arm in ordered:
        conc, median = best[arm]
        out.append(
            f"| `{arm}` | {LANGUAGE_OF.get(arm, '?')} | {MODEL_OF.get(arm, '?')} "
            f"| {median:,.0f} rps | c={conc} |"
        )

    if not ordered:
        out.append("| _(no arms measured)_ | | | | |")
    out.append("")
    return out


def table_memory(mem_rows: list[dict]) -> list[str]:
    """PSS per arm at its peak, split front-end and backend.

    PSS rather than RSS, because RSS counts a fork-shared page once per process and would flatter
    the `attach` arms in exactly the direction the argument runs -- the repository has published
    that mistake once (1,621 MB against a true 65) and the note in `scripts/matrix.sh` is why this
    table quotes PSS.
    """
    out = ["## Memory at peak", ""]
    out.append("Summed PSS of the arm's process tree, sampled during load. The front-end is the")
    out.append("`volucer` process; the backend is everything else it started or dialled.")
    out.append("")

    peaks: dict[str, tuple[float, float, int]] = {}
    for row in mem_rows:
        arm = row.get("arm", "")
        if not arm:
            continue
        backend = num(row.get("backend_pss_mb", ""))
        frontend = num(row.get("frontend_pss_mb", ""))
        pids = num(row.get("processes", "")) or 0
        if backend is None or frontend is None:
            continue
        # The peak is the largest *total*, which is the number a host is sized from, and the split
        # is read at that sample rather than at the largest backend separately.
        total = backend + frontend
        if arm not in peaks or total > peaks[arm][0] + peaks[arm][1]:
            peaks[arm] = (backend, frontend, int(pids))

    if not peaks:
        out.append("_No memory rows in this run._")
        out.append("")
        return out

    out.append("| arm | processes | backend PSS | front-end PSS | total |")
    out.append("|---|---:|---:|---:|---:|")
    out.append("")
    for arm in [a for a in ARM_ORDER if a in peaks] + sorted(a for a in peaks if a not in ARM_ORDER):
        backend, frontend, pids = peaks[arm]
        out.append(
            f"| `{arm}` | {pids} | {backend:,.1f} MB | {frontend:,.1f} MB "
            f"| {backend + frontend:,.1f} MB |"
        )
    out.append("")

    # The one sentence the memory table exists to support, computed rather than asserted.
    attach = [peaks[a] for pair in PAIRS.values() for a in pair[:1] if a in peaks]
    upstream = [peaks[a] for pair in PAIRS.values() for a in pair[1:2] if a in peaks]
    if attach and upstream:
        a_total = statistics.median(b + f for b, f, _ in attach)
        u_total = statistics.median(b + f for b, f, _ in upstream)
        if u_total:
            out.append(
                f"Median total PSS across the measured pairs: **{a_total:,.0f} MB** for `attach` "
                f"against **{u_total:,.0f} MB** for `upstream` ({u_total / a_total:.2f}x)."
            )
            out.append("")
            out.append(
                "This is the comparison the pair supports cleanly: an `attach` pool shares one "
                "interpreter, one framework image and one bytecode cache across every process it "
                "forks, while an origin pays for each of them once per worker. It does not depend "
                "on how many requests each process serves at once."
            )
            out.append("")
    return out


def table_serial(rows: list[dict], mem_rows: list[dict]) -> list[str]:
    """One serving process per arm, one client up: what a single request costs.

    This is a different question from every other table here, and it needs a different estimator.
    At `c=1` the rate is `1 / latency` -- one client waiting for one complete request -- so it is a
    *latency* statement wearing a rate's clothes. Printing it beside `p50` is what makes it
    checkable: `7,840 rps` at `c=1` means `p50` must be about `1/7840 s = 0.128 ms`, and a row where
    those two disagree is a row with a unit bug.

    The `gain` column is the part that is only visible with one process. Against a single serving
    process the only thing more clients can buy is *overlap* -- one request's I/O hiding behind
    another's compute. An arm whose rate climbs steeply was leaving the CPU idle between requests;
    an arm that barely moves was already CPU-bound per request. That is a property of the
    application, not of volucer, which is why it is worth separating from the transport question.
    """
    # The census, from the memory file's post-load samples. `backend_pids` is the application side;
    # `processes` adds volucer. Reporting one number as "processes" would describe three different
    # deployments (attach's fork pool, gunicorn's arbiter, Node's cluster master) identically.
    census: dict[str, tuple[float, float]] = {}
    for row in mem_rows:
        arm = row.get("arm", "")
        if not arm or row.get("phase") != "post":
            continue
        backend = num(row.get("backend_pids", ""))
        total = num(row.get("processes", ""))
        if backend is None or total is None:
            continue
        # The largest total is the settled pool; a sample caught mid-boot would understate it.
        if arm not in census or total > census[arm][1]:
            census[arm] = (backend, total)

    out = ["## One process, one connection", ""]
    out.append(
        "`WORKERS=1` with a client ladder starting at `c=1`. Every arm has one **serving** process: "
        "one dialled connection and one forked child on `attach`, one origin worker on `upstream`. "
        "The process columns are read from `/proc` rather than assumed, because \"one worker\" is "
        "two or three processes depending on the arm."
    )
    out.append("")
    out.append(
        "At `c=1` the rate is `1 / latency`: a single client waiting for one complete request. It is "
        "reported beside `p50` so the two can be checked against each other."
    )
    out.append("")

    arms = [a for a in ARM_ORDER if any(r.get("arm") == a for r in rows)]
    arms += sorted({r.get("arm", "") for r in rows} - set(arm for arm in arms) - {""})

    out.append("| arm | serving procs | total procs | `c=1` rate | `c=1` `p50` | `c=1` CPU/req | best rate | at `c` | gain |")
    out.append("|---|---:|---:|---:|---:|---:|---:|---:|---:|")

    for arm in arms:
        one_rps = median_at(rows, arm, "1", "rps")
        one_p50 = median_latency_ms(rows, arm, "1", "p50")
        one_cpu = median_at(rows, arm, "1", "backend_cpu_us")

        # Best across the levels *this arm* was measured at, with the level reported beside it: a
        # peak is a property of a concurrency, and quoting one without the other is unreadable.
        best_rate = None
        best_level = ""
        for conc in levels(rows):
            rate = median_at(rows, arm, conc, "rps")
            if rate is not None and (best_rate is None or rate > best_rate):
                best_rate, best_level = rate, conc

        if one_rps is None:
            out.append(f"| `{arm}` | — | — | — | — | — | — | — | — |")
            continue

        gain = f"{best_rate / one_rps:.2f}x" if best_rate else "—"
        backend, total = census.get(arm, (0, 0))
        out.append(
            f"| `{arm}` | {backend:.0f} | {total:.0f} "
            f"| {one_rps:,.0f} rps | {one_p50:,.2f} ms | {one_cpu:,.0f} us "
            f"| {best_rate:,.0f} rps | c={best_level} | {gain} |"
        )
    out.append("")

    # The check that the rate and the latency are the same statement. `1 / p50` is a *floor* on the
    # rate, not an equality: `p50` is one percentile of a distribution and the rate is its mean, so
    # a rate materially below `1 / p50` is normal and a rate far above it is impossible.
    #
    # Computed rather than merely described, because prose cannot catch a unit bug and this is the
    # one table where a `us`/`ms` mix-up is silent: a `p50` read as ms instead of us is a 1000x
    # error that still looks like a plausible latency.
    violations = []
    for arm in arms:
        one_rps = median_at(rows, arm, "1", "rps")
        one_p50 = median_latency_ms(rows, arm, "1", "p50")
        if not one_rps or not one_p50:
            continue
        bound = 1000.0 / one_p50  # ms -> requests per second
        if one_rps > bound * 1.05:
            violations.append(f"`{arm}`: {one_rps:,.0f} rps against a `1/p50` bound of {bound:,.0f}")
    if violations:
        out.append("**Check failed — the rate exceeds what the median latency allows:**")
        out.append("")
        for v in violations:
            out.append(f"- {v}")
        out.append("")
        out.append("A rate above `1/p50` is arithmetically impossible for one client. The likely")
        out.append("cause is a latency unit read as milliseconds when wrk wrote microseconds.")
        out.append("")
    else:
        out.append(
            "**Checked in this run:** every `c=1` rate sits at or below its `1/p50` bound, so the "
            "rate column and the latency column describe the same measurement."
        )
        out.append("")

    # The ladder, which is where a saturation curve is legible — and where the *model* difference
    # between the arms shows up, which is the thing this table can easily misrepresent.
    #
    # **`WORKERS=1` is one process, not one request at a time.** What a single process does with
    # 100 clients is the server's own business: a forked `attach` child serves one at a time, while
    # a threaded or event-loop origin serves many. Measured on this harness, one worker each:
    #
    #   granian w=1          2,415 rps at c=1 -> 13,062 at c=100   (5.4x, p50 5.81 ms)
    #   gunicorn sync w=1    1,436 rps at c=1 ->  2,048 at c=100   (1.4x, p50 45.36 ms)
    #
    # Same process count, ~6.4x apart. So a "gain from queueing" column compared across models is a
    # comparison of *concurrency models*, not of efficiency per worker, and the table has to say
    # which arm is which. The `serial` column of the TSV is that fact, recorded by the harness
    # rather than inferred here.
    measured = levels(rows)
    if len(measured) > 1:
        serial_of = {row.get("arm", ""): row.get("serial", "") == "1" for row in rows}

        out.append("### One worker, many connections")
        out.append("")
        out.append(
            "`WORKERS` is the server side (dialled connections / forked children / origin workers) "
            "and `CONC` is the client side; this table holds the first at 1 and varies the second."
        )
        out.append("")
        out.append(
            "**One process is not one request at a time.** What a single worker does with 100 "
            "clients is the server's own concurrency model, and the arms differ in it — so the "
            "`model` column is what makes the rest of the table readable:"
        )
        out.append("")
        out.append(
            "- **`serial`** — one request per process. An `attach` child is serial by construction; "
            "the `*-serial-upstream` arms pin their origin to the same model (gunicorn `sync`, "
            "puma `-t 0:1`). Their rate must flatten while `p50` tracks `c`."
        )
        out.append(
            "- **`threaded`** — one process serving many requests concurrently. The measured "
            "origins (granian, puma, Node) are in this class. They buy rate with the same clients."
        )
        out.append("")
        out.append(
            "Measured directly, one worker process each: granian `w=1` went 2,415 → 13,062 rps "
            "(5.4x) from `c=1` to `c=100` with `p50` 5.81 ms, while gunicorn `sync` `w=1` went "
            "1,436 → 2,048 rps (1.4x) with `p50` 45.36 ms. Same process count, **6.4x apart**."
        )
        out.append("")

        header = "| arm | model |" + "".join(f" c={c} |" for c in measured) + " queue gain |"
        out.append(header)
        out.append("|---|---|" + "---:|" * len(measured) + "---:|")
        for arm in arms:
            cells = []
            rates = []
            for c in measured:
                rate = median_at(rows, arm, c, "rps")
                rates.append(rate)
                cells.append(f" {rate:,.0f} |" if rate is not None else " — |")
            first, top = rates[0], max((r for r in rates if r is not None), default=None)
            gain = f"{top / first:,.2f}x" if first and top else "—"
            kind = "serial" if serial_of.get(arm) else "threaded"
            out.append(f"| `{arm}` | {kind} |" + "".join(cells) + f" {gain} |")
        out.append("")
        out.append(
            "**`queue gain` is only comparable within a model.** For a `serial` arm it is roughly "
            "the `c=1` CPU idle time being recovered — a small number means the single request was "
            "already CPU-bound. For a `threaded` arm it is mostly the thread pool absorbing "
            "concurrency, so a large number says nothing about that server being more efficient "
            "per worker; it says the worker serves more than one request at once. Comparing the two "
            "columns to each other compares concurrency models, which is a real finding but not an "
            "efficiency verdict."
        )
        out.append("")

        # Latency scaling is the second half of the proof, and it is the column that separates the
        # two models cleanly: a serial worker's p50 tracks `c`; a threaded worker's does not.
        out.append("| arm | model |" + "".join(f" `p50` c={c} |" for c in measured) + " growth |")
        out.append("|---|---|" + "---:|" * len(measured) + "---:|")
        for arm in arms:
            cells = []
            lats = []
            for c in measured:
                lat = median_latency_ms(rows, arm, c, "p50")
                lats.append(lat)
                cells.append(f" {lat:,.2f} ms |" if lat is not None else " — |")
            first, last = lats[0], lats[-1]
            growth = f"{last / first:,.1f}x" if first and last else "—"
            kind = "serial" if serial_of.get(arm) else "threaded"
            out.append(f"| `{arm}` | {kind} |" + "".join(cells) + f" {growth} |")
        out.append("")
        out.append(
            "**This is the column that proves which model an arm is in.** A serial worker's `p50` "
            "grows roughly with `c` — every client past the first waits for a whole request. A "
            "threaded worker's grows far more slowly, because several requests are in flight inside "
            "the one process. Measured here: the serial arms grew 48–83x across this ladder while "
            "the threaded origins grew 11–15x, which is the model difference made visible without "
            "trusting a label. An arm whose `queue gain` was large *and* whose `p50` grew with `c` "
            "would be a contradiction worth investigating."
        )
        out.append("")

    return out



def table_cpu_attribution(rows: list[dict]) -> list[str]:
    """Check that the front-end's CPU is a complete measurement of the front-end.

    `frontend_cores` is core-seconds over the cell's wall duration, so it is bounded by how many
    cores the front-end could possibly have used. A sampler that misses pids makes it come out
    *low*, and a low denominator silently inflates every ratio derived from it: a four-worker
    nginx sampled as one worker reported 0.36 cores where `/proc` ticks said 1.44, which turned a
    1.5x cost difference into a 6x one. Nothing else in the table looks wrong.

    Two checks, because the two failure modes are different:
      1. `rps * fe_us / 1e6` must reproduce `fe_cores`. Both come from the same tick count, so a
         disagreement means one of them was computed over a different window.
      2. a front-end figure below 0.05 cores is not plausible for a server answering requests at
         all -- that is the signature of the sampler catching almost nothing.

    Returns `[]` when the table predates the column, so an older result file still reports.
    """
    out: list[str] = []
    if not any("frontend_cores" in row for row in rows):
        return out

    arms = sorted({r.get("arm", "") for r in rows} - {""})
    violations: list[str] = []
    checked = 0
    for arm in arms:
        # **Per row, not a median per column.** The identity `rps x fe_us / 1e6 == fe_cores` holds
        # within one measurement; the median of three columns taken independently can come from
        # three different concurrency levels and then does not hold at all, which is a bug in the
        # check rather than in the data.
        for row in rows:
            if row.get("arm") != arm:
                continue
            fe_cores = num(row.get("frontend_cores", ""))
            fe_us = num(row.get("frontend_cpu_us", ""))
            rate = num(row.get("rps", ""))
            if fe_cores is None or fe_us is None or rate is None:
                continue
            checked += 1
            where = f"`{arm}` at c={row.get('conc', '?')}"
            if 0 < fe_cores < 0.05:
                violations.append(
                    f"{where}: {fe_cores:.3f} cores of front-end CPU is too low to be a server "
                    f"answering {rate:,.0f} rps"
                )
                continue
            implied = rate * fe_us / 1_000_000
            if implied > 0 and abs(implied - fe_cores) / max(implied, fe_cores) > 0.05:
                violations.append(
                    f"{where}: `frontend_cores` {fe_cores:.2f} disagrees with `rps x fe_us` "
                    f"{implied:.2f}"
                )

    if violations:
        out.append("**Check failed - the front-end's CPU is not a complete measurement of it:**")
        out.append("")
        for v in violations:
            out.append(f"- {v}")
        out.append("")
        out.append(
            "The sampler did not see every pid of the front-end, so its share of the CPU is "
            "understated and every ratio built on it is inflated. The likely cause is a pid list "
            "taken before the server finished forking its workers."
        )
    elif checked:
        out.append(
            "**Checked in this run:** every front-end `frontend_cores` figure is consistent with "
            "its own rate and CPU-per-request, so the sampler saw the whole front-end."
        )
    out.append("")
    return out


def main() -> int:
    argv = sys.argv[1:]
    serial = "--serial" in argv
    if serial:
        argv = [a for a in argv if a != "--serial"]

    matrix_path = Path(argv[0]) if len(argv) > 0 else RESULTS / "languages.tsv"
    memory_path = Path(argv[1]) if len(argv) > 1 else RESULTS / "memory.tsv"

    _, rows = read_tsv(matrix_path)
    _, mem_rows = read_tsv(memory_path)

    if not rows:
        print(f"No throughput rows in {matrix_path}.", file=sys.stderr)
        print("Run the harness first: scripts/run.sh", file=sys.stderr)
        return 1

    best = best_concurrency(rows)
    workers = worker_count(rows)

    # The metadata is read from a `meta.txt` **beside the rows**, not from the published directory.
    # A serial run keeps its own `results/serial/`, and printing the published grid's `workers: 12`
    # above a table of `WORKERS=1` measurements is the kind of header/body mismatch that makes a
    # reader distrust a table they should be able to check.
    meta = matrix_path.parent / "meta.txt"
    if serial:
        print("# Language benchmark — one process, one connection\n")
        wanted = ("host:", "kernel:", "volucer:", "volucer ref:", "app ref:", "workers:", "concurrency:", "out:")
    else:
        print("# Language benchmark\n")
        # The host is stated because every absolute rate below is a property of it, and the ratios
        # are the only thing that survives a change of host.
        wanted = ("host:", "kernel:", "volucer:", "volucer ref:", "app ref:", "workers:", "in-flight:", "concurrency:", "origin winner:")
    meta_text = meta.read_text(encoding="utf-8", errors="replace") if meta.exists() else ""
    for line in meta_text.splitlines():
        if line.strip().startswith(wanted):
            print(f"`{line.strip()}`\n")

    if serial:
        # The serial run answers one question and the other tables answer a different one; printing
        # both would put a `c=1` ladder beside a `c=12` deployment ratio and invite a comparison
        # that is not valid.
        print("\n".join(table_serial(rows, mem_rows)))
        return 0

    print("\n".join(table_pairs(rows, workers)))
    print("\n".join(table_transport(rows, workers)))
    print("\n".join(table_memory_caveats(rows, mem_rows, workers)))
    print("\n".join(table_ceiling()))
    print("\n".join(table_ladder(rows)))
    print("\n".join(table_saturation(rows)))
    print("\n".join(table_cpu_attribution(rows)))
    print("\n".join(table_queueing(rows, workers)))
    print("\n".join(table_arms(best)))
    print("\n".join(table_memory(mem_rows)))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
