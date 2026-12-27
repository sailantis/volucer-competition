#!/usr/bin/env python3
"""SVG chart primitives for the volucer benchmark reports.

Pure-Python SVG generation. No third-party dependency, no build step.

**Report charts are expressed with SVG *presentation attributes* — never
``<style>`` blocks or CSS classes.** A ``<style>`` block is stripped by any
Markdown renderer that sanitises HTML, so class-based styling silently
disappears in a published page. Presentation attributes survive, and they also
survive when the ``.svg`` is embedded with ``<img src="...">``. Each report
chart paints its own card background and uses fixed ink colours that read on
both a light and a dark page.

The exception is ``compact_bars`` and ``ranked_bars``. They are written as static
assets for the product page and are never passed through a Markdown renderer, so
they carry a ``<style>`` block with a ``prefers-color-scheme: dark`` rule, the same
way the product illustration does. They follow the reader's theme.

Usage:

    from svgchart import grouped_bars, single_bars, range_bars

    svg = grouped_bars(
        categories=["c=1", "c=4", "c=8"],
        series={"volucer": [3268, 12970, 23278], "php-fpm": [1823, 6504, 11638]},
        colors={"volucer": "#2563eb", "php-fpm": "#94a3b8"},
        labels={"volucer": "volucer (worker)", "php-fpm": "nginx + php-fpm"},
        title="Throughput",
    )
"""

from __future__ import annotations

import math
from typing import Iterable, Mapping, Sequence

# Ink + surface colours (fixed, theme-independent).
CARD_BG = "#ffffff"
CARD_EDGE = "#e2e8f0"
INK = "#1e293b"
INK_SOFT = "#64748b"
FACTOR_INK = "#94a3b8"
AXIS = "#cbd5e1"
GRID = "#f1f5f9"
FONT = "-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif"

LEGEND_TOP = 84
LEGEND_ROW_H = 22

# Text sizes, named rather than written at each call site. A chart is read as
# one picture, so a value printed larger than the axis it is read against
# draws the eye to the wrong place; every size used to *lay out* a column is
# the size that column is *drawn* at, and both read the same constant. These
# are the report sizes, for a card displayed at roughly its own width — at the
# default 960px canvas a report chart sits in a documentation column at about
# 1:1, so a size here is a size on the screen.
TITLE_SIZE = 18
NOTE_SIZE = 13.0
STAMP_SIZE = 12.5
TICK_SIZE = 12.5
NAME_SIZE = 15.0
MODEL_SIZE = 12.5
VALUE_SIZE = 15.0
FACTOR_SIZE = 14.0
CATEGORY_SIZE = 14.0
LEGEND_SIZE = 13.5
LEGEND_SWATCH = 14

# The shortest a plot area may be drawn. A chart is read by comparing lengths,
# so a plot squeezed under its header draws bars that say less than their
# numbers; when the header has eaten the requested height, the card grows.
MIN_PLOT_HEIGHT = 160


def _escape(text: str) -> str:
    """XML-escape a string for an attribute or a text node."""
    return (
        str(text)
        .replace("&", "&amp;")
        .replace("<", "&lt;")
        .replace(">", "&gt;")
        .replace('"', "&quot;")
    )


def _text(x: float, y: float, content: str, *, size: int = 12, fill: str = INK,
          anchor: str = "start", weight: str = "normal",
          italic: bool = False, css_class: str | None = None) -> str:
    style = ' font-style="italic"' if italic else ""
    paint = f'class="{css_class}"' if css_class else f'fill="{fill}"'
    return (
        f'<text x="{x:.1f}" y="{y:.1f}" font-family="{FONT}" font-size="{size}" '
        f'{paint} text-anchor="{anchor}" font-weight="{weight}"{style}>'
        f"{_escape(content)}</text>"
    )


def _fmt(value: float) -> str:
    """A number, formatted the way a chart axis wants it.

    Thousands get a separator, and a value that is not whole keeps up to two
    decimals — enough to tell 12,970 from 12,974 without a wall of digits.
    """
    if value is None or not math.isfinite(value):
        return "-"
    if abs(value) >= 1000:
        return f"{value:,.0f}"
    if abs(value) >= 100:
        return f"{value:,.1f}"
    if abs(value) >= 1:
        return f"{value:,.2f}".rstrip("0").rstrip(".")
    return f"{value:.3f}".rstrip("0").rstrip(".")


def _fmt_tick(value: float) -> str:
    """A tick label with the trailing zeros trimmed: ``300.0`` becomes ``300``.

    Only fractional zeros are trimmed — ``120`` must stay ``120``, and trimming
    a whole number's trailing zero would print ``12``.
    """
    if abs(value) < 1e-12:
        return "0"
    decimals = 0 if value >= 100 else (1 if value >= 10 else (2 if value >= 1 else 3))
    text = f"{value:.{decimals}f}"
    if "." not in text:
        return text
    return text.rstrip("0").rstrip(".")


def _nice_ticks(maximum: float, count: int = 5) -> list[float]:
    """Axis ticks at round numbers, so the grid reads as a scale.

    A "nice" step is one of 1, 1.5, 2, 2.5, 3, 4, 5, 6, 8 or 10 times a power of
    ten. The step is chosen so the *whole* range is covered by at most ``count``
    intervals. The longer list of multiples matters: with only 1/2/2.5/5/10, a
    maximum of 313 picks a step of 100 and the axis tops out at 400 — a third of
    the plot empty. With 8 in the list it picks 80 and tops out at 320.
    """
    if maximum <= 0:
        return [0.0, 1.0]

    raw_step = maximum / max(count - 1, 1)
    magnitude = 10 ** math.floor(math.log10(raw_step))
    for multiple in (1, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10):
        step = multiple * magnitude
        if step >= raw_step:
            break
    else:  # pragma: no cover - the loop always breaks
        step = 10 * magnitude

    ticks = []
    value = 0.0
    # The LAST tick must be at or above the maximum, or every value past it
    # draws beyond the plot's right edge — caps and bars outside the axis.
    while value < maximum - 1e-9:
        ticks.append(round(value, 10))
        value += step
    ticks.append(round(value, 10))
    return ticks


def _layout_legend(series: Mapping[str, Sequence[float]], colors: Mapping[str, str],
                    labels: Mapping[str, str], pad_left: float, right_edge: float
                    ) -> tuple[list[tuple[str, str, float, float]], int]:
    """Lay the legend out up-front, so the plot area can shrink to fit it.

    Returns ``(colour, label, x, y)`` for every entry plus the number of rows
    they occupy. **The placement computed here is the placement that gets
    drawn** — laying the legend out twice, once to count rows and once to draw,
    is how a legend silently runs off the right edge: the second pass has no
    idea a wrap happened.
    """
    items: list[tuple[str, str, float, float]] = []
    x = pad_left
    y = LEGEND_TOP - 26
    rows = 1

    for key in series:
        colour = colors.get(key, FACTOR_INK)
        label = labels.get(key, key)
        width = LEGEND_SWATCH + 8 + _approx_text_width(label, LEGEND_SIZE)
        if x + width > right_edge and x > pad_left:
            x = pad_left
            y += LEGEND_ROW_H
            rows += 1
        items.append((colour, label, x, y))
        x += width + 20

    return items, rows


def _legend_svg(items: Sequence[tuple[str, str, float, float]]) -> str:
    """The legend, drawn from the placements ``_layout_legend`` already made."""
    parts = []
    for colour, label, x, y in items:
        parts.append(
            f'<rect x="{x:.1f}" y="{y - LEGEND_SWATCH + 1:.1f}" '
            f'width="{LEGEND_SWATCH}" height="{LEGEND_SWATCH}" rx="3" fill="{colour}"/>'
        )
        parts.append(_text(x + LEGEND_SWATCH + 8, y + 2, label, size=LEGEND_SIZE,
                           fill=INK_SOFT))
    return "".join(parts)


def _chart_open(width: int, height: int, title: str,
                aria_label: str | None = None) -> str:
    """The card, the title and the subtitle line."""
    parts = [
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" '
        f'viewBox="0 0 {width} {height}" role="img" '
        f'aria-label="{_escape(aria_label or title)}">',
        f'<rect x="0.5" y="0.5" width="{width - 1}" height="{height - 1}" rx="8" '
        f'fill="{CARD_BG}" stroke="{CARD_EDGE}"/>',
    ]
    if title:
        parts.append(_text(64, 38, title, size=TITLE_SIZE, fill=INK, weight="600"))
    return "".join(parts)


def _chart_close() -> str:
    return "</svg>"


def grouped_bars(categories: Sequence[str],
                 series: Mapping[str, Sequence[float]],
                 colors: Mapping[str, str],
                 labels: Mapping[str, str],
                 title: str = "",
                 value_suffix: str = "",
                 width: int = 960,
                 height: int = 400,
                 log_scale: bool = False,
                 note: str = "",
                 stamp: str = "",
                 versions: str = "") -> str:
    """Grouped vertical bar chart: one group per category, one bar per series.

    ``series`` maps a series key to one value per category. A value that is
    ``None`` is drawn as *nothing at all* — not as zero — because a zero reads
    as "measured, and it was terrible" rather than "not measured". The category
    label says so where it matters.

    Three lines are drawn under the title, and each says a different kind of
    thing:

    - ``note`` — how to read the chart: what a bar is, what a range on it is;
    - ``stamp`` — the conditions the numbers were measured under: host, kernel,
      method. A figure with no host beside it is not a measurement a reader can
      weigh;
    - ``versions`` — the builds, in italic, because it is provenance rather
      than an instruction.

    None of the three carries a datum: the bar carries the number.
    """
    pad_left, pad_right, pad_bottom = 84, 16, 62
    note_lines = _wrap(note, width - pad_left - pad_right, NOTE_SIZE) if note else []
    stamp_lines = _wrap(stamp, width - pad_left - pad_right, STAMP_SIZE) if stamp else []
    version_lines = _wrap(versions, width - pad_left - pad_right, STAMP_SIZE) if versions else []
    legend_items, legend_rows = _layout_legend(series, colors, labels, pad_left,
                                               width - pad_right)
    # The header is measured from the placements above rather than from a
    # running total, so the plot starts under the last line actually drawn and
    # no further: a gap here is a gap in every card, and the bars pay for it.
    legend_bottom = LEGEND_TOP + (legend_rows - 1) * LEGEND_ROW_H
    note_top = legend_bottom + 24
    pad_top = (note_top + len(note_lines) * 20
               + (len(stamp_lines) + len(version_lines)) * 17 + 16)
    plot_width = width - pad_left - pad_right
    plot_height = height - pad_top - pad_bottom
    # ``height`` is a request, not a promise: when the header block and the
    # legend have grown, the plot is what gives way, and a plot squeezed into a
    # fixed card draws bars too short to compare. So the card grows instead,
    # and the caller's height stays a minimum.
    if plot_height < MIN_PLOT_HEIGHT:
        plot_height = MIN_PLOT_HEIGHT
        height = pad_top + plot_height + pad_bottom

    values = [v for row in series.values() for v in row if v is not None and math.isfinite(v)]
    maximum = max(values) if values else 1.0
    minimum = min((v for v in values if v > 0), default=0.0)

    if log_scale:
        # A log axis draws a *ratio* as a length, so the fastest thing looks
        # the most volatile. It is only offered where a caller asks for it.
        low = max(minimum, maximum / 1000) if minimum > 0 else maximum / 1000
        ticks = [low * (10 ** i) for i in range(4)]
        ticks = [t for t in ticks if t <= maximum * 1.05]
        if not ticks:
            ticks = [maximum]
        floor = math.log10(low)
        ceiling = math.log10(max(maximum * 1.05, low * 10))
        span = max(ceiling - floor, 1e-9)

        def to_y(value: float) -> float:
            return pad_top + plot_height * (1 - (math.log10(value) - floor) / span)
    else:
        ticks = _nice_ticks(maximum)
        top = ticks[-1] if ticks else 1.0
        span = max(top, 1e-9)

        def to_y(value: float) -> float:
            return pad_top + plot_height * (1 - value / span)

    parts = [_chart_open(width, height, title)]
    parts.append(_legend_svg(legend_items))

    # The provenance block, under the legend: what and how, never a datum.
    note_y_cursor = note_top
    for line in note_lines:
        parts.append(_text(pad_left, note_y_cursor, line, size=NOTE_SIZE, fill=INK_SOFT))
        note_y_cursor += 20
    for line in stamp_lines:
        parts.append(_text(pad_left, note_y_cursor, line, size=STAMP_SIZE, fill=INK_SOFT))
        note_y_cursor += 17
    for line in version_lines:
        parts.append(_text(pad_left, note_y_cursor, line, size=STAMP_SIZE, fill=INK_SOFT,
                           italic=True))
        note_y_cursor += 17

    # Grid and the value axis.
    for tick in ticks:
        y = to_y(tick)
        if y < pad_top - 1 or y > pad_top + plot_height + 1:
            continue
        parts.append(
            f'<line x1="{pad_left}" y1="{y:.1f}" x2="{width - pad_right}" y2="{y:.1f}" '
            f'stroke="{GRID}" stroke-width="1"/>'
        )
        parts.append(_text(pad_left - 10, y + 4.5, _fmt_tick(tick), size=TICK_SIZE,
                           fill=INK_SOFT, anchor="end"))

    parts.append(
        f'<line x1="{pad_left}" y1="{pad_top + plot_height}" x2="{width - pad_right}" '
        f'y2="{pad_top + plot_height}" stroke="{AXIS}" stroke-width="1"/>'
    )

    group_width = plot_width / max(len(categories), 1)
    slot = (group_width * 0.9) / max(len(series), 1)
    bar_gap = min(5.0, slot * 0.2)
    bar_width = max(slot - bar_gap, 1.0)

    for index, category in enumerate(categories):
        group_x = pad_left + group_width * index
        for series_index, (key, row) in enumerate(series.items()):
            if index >= len(row):
                continue
            value = row[index]
            if value is None or not math.isfinite(value):
                # Not measured. Drawn as nothing, and the legend says so.
                continue
            x = group_x + group_width * 0.05 + series_index * (bar_width + bar_gap)
            y = to_y(value)
            bar_height = max(pad_top + plot_height - y, 0.5)
            colour = colors.get(key, FACTOR_INK)
            parts.append(
                f'<rect x="{x:.1f}" y="{y:.1f}" width="{bar_width:.1f}" '
                f'height="{bar_height:.1f}" rx="3" fill="{colour}"/>'
            )
        parts.append(
            _text(group_x + group_width / 2, pad_top + plot_height + 24, category,
                  size=CATEGORY_SIZE, fill=INK, anchor="middle")
        )

    if value_suffix:
        parts.append(_text(width - 16, 38, value_suffix, size=STAMP_SIZE,
                           fill=INK_SOFT, anchor="end"))

    parts.append(_chart_close())
    return "".join(parts)


def _mix(colour: str, target: str, amount: float) -> str:
    """Blend a ``#rrggbb`` colour toward another, for a text-sized tint."""
    def channel(value: str, index: int) -> int:
        return int(value[index:index + 2], 16)

    mixed = []
    for index in (1, 3, 5):
        a = channel(colour, index)
        b = channel(target, index)
        mixed.append(round(a + (b - a) * amount))
    return "#%02x%02x%02x" % tuple(mixed)


def _luminance(colour: str) -> float:
    """Relative luminance of a ``#rrggbb`` colour, for a contrast check."""
    value = colour.lstrip("#")
    channels = [int(value[index:index + 2], 16) / 255 for index in (0, 2, 4)]
    channels = [c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4
                for c in channels]
    return 0.2126 * channels[0] + 0.7152 * channels[1] + 0.0722 * channels[2]


def contrast_ratio(colour: str, background: str) -> float:
    """The WCAG contrast ratio between two ``#rrggbb`` colours."""
    first, second = _luminance(colour), _luminance(background)
    lighter, darker = max(first, second), min(first, second)
    return (lighter + 0.05) / (darker + 0.05)


def readable_name(colour: str, background: str, toward: str,
                  minimum: float = 4.5) -> str:
    """A row colour adjusted until it reads as text on its card.

    A bar's colour is chosen to be a fill, and a fill can be too light to read
    as 15px text: `volucer-attach`'s pale blue is 2.7:1 on a white card. The
    name keeps the row's hue — a label in a different colour from its bar would
    undo the reason for colouring it — and is mixed toward black or white in
    small steps until it clears the WCAG AA ratio for normal text.
    """
    for step in range(21):
        candidate = _mix(colour, toward, step * 0.04)
        if contrast_ratio(candidate, background) >= minimum:
            return candidate
    return _mix(colour, toward, 1.0)


def _compact_theme(colours: Sequence[tuple[str, str]]) -> str:
    """The ``<style>`` block that makes a compact chart follow the reader's theme.

    The light and dark values mirror the product illustration's card, ink and
    rule colours. Each bar has its own pair, so the brand colour can be lifted
    on a dark card without changing the others' hue.

    The dark card is half transparent. Both the illustration and this chart sit
    on a page that turns dark with the reader's scheme, so an opaque card drew a
    second, slightly different dark rectangle on top of the page's own — a seam
    around every chart. Letting the page through keeps the card a subtle tint
    instead of a competing surface, and the bars, which are opaque, read the
    same either way. The light card stays opaque: white on a white page has
    nothing to gain from transparency, and the page behind it is not always
    plain white.
    """
    light = {
        "card": "fill:#ffffff;stroke:#e2e8f0",
        "ink": "fill:#1e293b",
        "soft": "fill:#64748b",
        "axis": "stroke:#cbd5e1",
        "grid": "stroke:#f1f5f9",
    }
    dark = {
        "card": "fill:#1b2231;fill-opacity:0.5;stroke:#2c3850",
        "ink": "fill:#eef2fa",
        "soft": "fill:#9aa6bd",
        "axis": "stroke:#3a4760",
        "grid": "stroke:#222c40",
    }
    # A row's mark is a bar, a whisker and a dot, and they are painted by
    # different properties: a bar takes `fill`, a whisker is a stroked line and
    # takes `stroke`, and the dot has a fill in its colour and a stroke in the
    # card's. So there are two classes per row, both carrying the same colour:
    # `bar-N` for the filled shapes and `line-N` for the stroked ones. The class
    # is what lets the dark block swap the colour, so every shape carries one.
    for index, (light_colour, dark_colour) in enumerate(colours):
        light[f"bar-{index}"] = f"fill:{light_colour}"
        dark[f"bar-{index}"] = f"fill:{dark_colour}"
        light[f"line-{index}"] = f"stroke:{light_colour}"
        dark[f"line-{index}"] = f"stroke:{dark_colour}"
        # The row's name is drawn in the row's own colour too, so a reader who has
        # found a bar can find its label without counting rows. It is a third
        # class because a colour that reads as a 16px bar fill can be too light
        # for 15px text, so the name pair is the same hue nudged toward black or
        # white until it is readable on its card.
        light[f"name-{index}"] = f"fill:{readable_name(light_colour, CARD_BG, '#000000')}"
        dark[f"name-{index}"] = f"fill:{readable_name(dark_colour, '#1b2231', '#ffffff')}"
    # The dot's ring is the card, not the brand, so it follows the card's own
    # light/dark pair rather than the row's colour.
    light["dot"] = f"stroke:{CARD_BG}"
    dark["dot"] = "stroke:#1b2231"

    def rules(table: Mapping[str, str]) -> str:
        return "".join(f".{name}{{{body}}}" for name, body in table.items())

    return (f"<style>{rules(light)}"
            f"@media (prefers-color-scheme: dark){{{rules(dark)}}}</style>")


def compact_bars(categories: Sequence[str],
                 values: Sequence[float],
                 colours: Sequence[tuple[str, str]],
                 title: str = "",
                 value_format=None,
                 caption: str = "",
                 aria_label: str = "",
                 sublabels: Sequence[str] | None = None,
                 notes: Sequence[str] | None = None,
                 width: int = 480,
                 height: int = 230) -> str:
    """A small bar chart: one bar per category, its value printed above it.

    This is the product-page shape rather than the report shape. A report chart
    carries a legend, a factor label behind every bar, a range on each one and
    an axis to read them against, because it is the argument. A landing page
    needs the answer and nothing else: four bars, their names, their numbers.

    So there is no legend - each bar is named under it - no axis ticks, because
    every bar is labelled with its own value, and no annotation, because the
    page's caption says what was compared and links to the report for the rest.

    Every bar starts at zero and they share one scale, so their lengths compare.
    A truncated axis would make two similar bars look far apart, which is the
    one thing a reader must not be told by a chart that exists to compare them.

    ``colours`` is one ``(light, dark)`` pair per category, and the chart
    follows the reader's theme through its own ``<style>`` block. ``caption``
    is a single small line under the bars for the minimum a copied image needs
    to still mean something: what the measurement is. ``aria_label`` is the
    alternative text, and it has to carry the numbers, because a reader who
    cannot see the bars cannot read them off an axis that is not drawn.

    ``sublabels`` is one short line per bar, drawn under the bar's name. It
    exists for the condition a bar was measured in when those conditions are
    not shared: a chart whose bars each ran in the shape that suited them best
    has to say so on the bar, or the reader is comparing four different
    experiments and does not know it.

    ``notes`` is a third short line, under the sublabel, for a chart whose bar
    carries a name, a shape *and* a load: the name says which program, the
    sublabel says in which shape, and the note says at which process count and
    concurrency. One line cannot carry all three without running into the bar
    beside it.
    """
    if not categories or len(categories) != len(values) or len(colours) < len(categories):
        return ""

    format_value = value_format or _fmt
    if sublabels is not None and len(sublabels) != len(categories):
        return ""
    if notes is not None and len(notes) != len(categories):
        return ""

    # A card too narrow for its labels is not a smaller chart, it is a chart with
    # its bar names running into each other: the names are drawn centred under
    # their bars, so a label wider than its slot overhangs the slot beside it and
    # two of them collide. So the width is not a constant — it is the wider of the
    # width asked for and the width the longest label needs, which keeps a caller's
    # layout and stops a fifth bar from breaking it.
    pad_left, pad_right = 16.0, 16.0
    widest_label = max(
        [_approx_text_width(text, 11) for text in categories]
        + [_approx_text_width(text, 9.5) for text in (sublabels or ())]
        + [_approx_text_width(text, 9.5) for text in (notes or ())]
        or [0.0]
    )
    # Each slot is `plot_width / n`, and a label has to fit inside its own slot
    # or it overlaps the next one. The factor is the breathing room left between
    # two adjacent names, and it is generous on purpose: the approximation above
    # runs slightly narrow, and two names clearing each other by one character
    # read as one long name rather than as two bars.
    needed = (widest_label * 1.22 * max(len(categories), 1)) + pad_left + pad_right
    width = int(math.ceil(max(width, needed)))

    title_y = 24.0
    pad_top = title_y + 26.0
    pad_bottom = 40.0
    if sublabels is not None:
        pad_bottom += 13.0
    if notes is not None:
        pad_bottom += 13.0
    if caption:
        pad_bottom += 16.0

    plot_width = width - pad_right - pad_left
    plot_bottom = height - pad_bottom
    plot_height = plot_bottom - pad_top
    if plot_height < 40:
        plot_height = 40
        plot_bottom = pad_top + plot_height
        height = int(round(plot_bottom + pad_bottom))

    measured = [v for v in values if v is not None and math.isfinite(v) and v > 0]
    if not measured:
        return ""
    axis_max = max(measured)

    parts = [
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" '
        f'viewBox="0 0 {width} {height}" role="img" '
        f'aria-label="{_escape(aria_label or title)}">',
        _compact_theme(colours),
        f'<rect x="0.5" y="0.5" width="{width - 1}" height="{height - 1}" rx="8" '
        f'class="card"/>',
    ]
    if title:
        parts.append(_text(pad_left, title_y, title, size=13, css_class="ink",
                           weight="600"))

    group_width = plot_width / max(len(categories), 1)
    bar_width = max(group_width * 0.52, 6.0)

    for index, category in enumerate(categories):
        value = values[index]
        if value is None or not math.isfinite(value):
            continue
        centre = pad_left + group_width * index + group_width / 2
        bar_y = plot_bottom - plot_height * (value / axis_max)
        parts.append(
            f'<rect x="{centre - bar_width / 2:.1f}" y="{bar_y:.1f}" '
            f'width="{bar_width:.1f}" height="{max(plot_bottom - bar_y, 0.5):.1f}" '
            f'rx="3" class="bar-{index}"/>'
        )
        parts.append(_text(centre, bar_y - 7, format_value(value), size=12,
                           css_class="ink", weight="700", anchor="middle"))
        parts.append(_text(centre, plot_bottom + 17, category, size=11,
                           css_class="ink", weight="600", anchor="middle"))
        label_bottom = plot_bottom + 17
        if sublabels is not None:
            label_bottom += 13
            parts.append(_text(centre, label_bottom, sublabels[index], size=9.5,
                               css_class="soft", anchor="middle"))
        if notes is not None:
            label_bottom += 13
            parts.append(_text(centre, label_bottom, notes[index], size=9.5,
                               css_class="soft", anchor="middle"))

    parts.append(
        f'<line x1="{pad_left}" y1="{plot_bottom:.1f}" x2="{width - pad_right}" '
        f'y2="{plot_bottom:.1f}" class="axis" stroke-width="1"/>'
    )
    if caption:
        caption_y = (plot_bottom + 36
                     + (13.0 if sublabels is not None else 0.0)
                     + (13.0 if notes is not None else 0.0))
        parts.append(_text(pad_left, caption_y, caption, size=9.5,
                           css_class="soft", italic=True))

    parts.append(_chart_close())
    return "".join(parts)


def ranked_bars(rows: Sequence[Mapping], title: str = "",
                note: str = "", width: int = 960, height: int | None = None,
                unit: str = "requests per second", ascending: bool = False,
                value_format=None, aria_label: str = "") -> str:
    """A ranked list of horizontal bars in sections, with a range on each bar.

    This is the landing page's shape, not the report's. It is the ranked list a
    reader can scan vertically — every bar named in a left-hand column, its rate
    beside it, and the bar drawn to that rate from zero on one shared axis, in
    the colour of its server — where the report's chart carries a note, a stamp,
    a versions line and a dashed reference for the factor.

    A chart is a *group* of rows: `group` names the section a row belongs to,
    and rows are drawn in the order given, so one card can show two comparisons
    (a warm server behind a cache, then the same servers uncached) that the
    reader must not rank against each other. `HOMEPAGE_MODELS` is what the
    sections mean.

    Each row dict carries:

    - `name` — the bar's label, in the left-hand column;
    - `model` — the line under the name: what shape the arm is, at which load;
    - `color` — its brand colour, as a ``(light, dark)`` pair: the bar, the dot
      and the whisker are drawn in the light one and swapped for the dark one by
      the chart's own style block;
    - `rps` — the value, drawn as a bar from zero and printed to its left;
    - `low` / `high` — the stretch of this arm across its own rounds, in
      requests per second, drawn as a whisker on the bar: its slowest round to
      its fastest, with `rps` the median between them;
    - `factor` — how many times slower than the chart's reference, printed
      behind the bar as ``x1.7``; ``None`` for the reference itself;
    - `reference` — whether the row is the yardstick the factors are against,
      marked by a dashed line;
    - `group` — the section heading printed above the row when it changes.

    The **range** is the arm's own spread across the rounds it was measured in,
    so its width reads as how stable the arm is: a narrow range is a server that
    repeats within a few percent, and a wide one is a server whose rounds
    disagreed. The dot remains the median of those rounds, so the whisker always
    contains the number beside it. Unlike the report's chart, the range here is
    not the round-paired comparison against the reference: the landing page is
    read for how each arm performs, and its own spread is the measure of that —
    the reference gets the same whisker as every other arm.

    The bars start at zero, and the axis is scaled by the largest value in the
    chart, with a nice-number top so the grid reads as a scale. A bar that
    started anywhere else would exaggerate, and the near-ties at the top are the
    ones a reader most needs to see honestly.

    The **reference** is one row in the chart, and the dashed line is drawn
    through its rate. It is one line for the whole card even when the card is
    two sections: the line says "this is the fastest thing here", and two lines
    would say two different things about one axis.
    """
    if not rows:
        return ""

    # Rows are drawn in the order given, section by section: a caller that
    # passes groups has already decided which arm goes in which section and in
    # which order the sections read. Within a section the rows are ranked by
    # value, so "fastest first" is a property of the chart rather than a promise
    # the caller has to keep. A chart with no groups is one section.
    sections: list[str | None] = []
    for row in rows:
        if row.get("group") not in sections:
            sections.append(row.get("group"))

    def rank(value: float | None) -> float:
        if value is None or not math.isfinite(value):
            return float("inf")
        return value if ascending else -value

    ordered = sorted(
        rows,
        key=lambda row: (sections.index(row.get("group")), rank(row.get("rps"))),
    )

    name_size, model_size, value_size = 15.0, 12.5, 15.0
    row_height, bar_height, cap_height = 48.0, 16.0, 9.0
    group_height, group_size = 30.0, 11.0

    # The left-hand columns, sized from the strings that will actually be
    # printed: a fixed reserve clips the moment a label outgrows it.
    label_width = max(
        max(_approx_text_width(row.get("name", ""), name_size) for row in ordered),
        max((_approx_text_width(row.get("model", ""), model_size) for row in ordered),
            default=0.0),
    )
    format_value = value_format or _fmt_rps
    value_texts = [format_value(row.get("rps")) for row in ordered]
    value_width = max((_approx_text_width(text, value_size) for text in value_texts),
                      default=0.0)

    label_x = 16.0
    value_right = label_x + label_width + 24.0 + value_width
    pad_left = value_right + 24.0

    # The gutter on the right holds the factor labels that float behind the
    # bars. It is reserved rather than improvised per row, sized from the labels
    # that will actually be printed.
    factor_texts = [
        _fmt_factor(row.get("factor")) if row.get("factor") is not None else ""
        for row in ordered
    ]
    widest_factor = max(
        (_approx_text_width("x" + text, FACTOR_SIZE) for text in factor_texts if text),
        default=0.0,
    )
    gutter = max(60.0, widest_factor + 24.0)
    plot_width = max(width - 16.0 - gutter - pad_left, 80.0)

    values: list[float] = []
    for row in ordered:
        for key in ("rps", "low", "high"):
            value = row.get(key)
            if value is None or not math.isfinite(value) or value < 0:
                continue
            values.append(value)
    data_max = max(values) if values else 0.0
    if data_max <= 0:
        data_max = 1.0
    ticks = _nice_ticks(data_max, 6)
    axis_max = ticks[-1] if ticks else data_max
    if axis_max <= 0:
        axis_max = 1.0

    def to_x(value: float) -> float:
        return pad_left + plot_width * (value / axis_max)

    # The header: the title, then the note that says how to read the bars. The
    # note is wrapped, because a single <text> does not wrap and a long one would
    # be clipped at the card edge rather than broken.
    title_y = 38.0
    note_lines = _wrap(note, width - 64.0 - 12.0, NOTE_SIZE) if note else []
    pad_top = (title_y + 26.0) + 20.0 * len(note_lines) + 16.0

    # One heading per group, printed where the group changes, so the line is
    # only as tall as the number of sections it actually has.
    headings = [index for index, row in enumerate(ordered)
                if index == 0 or row.get("group") != ordered[index - 1].get("group")]
    grid_bottom = (pad_top + len(ordered) * row_height
                   + len(headings) * group_height + 10.0)
    if height is None:
        height = int(round(grid_bottom + 62.0))

    reference_row = next((row for row in ordered if row.get("reference")), None)
    if reference_row is None:
        reference_row = max(ordered, key=lambda row: row.get("rps") or 0.0)

    # A style block is what lets the chart follow the reader's theme, and the
    # rows' colours are (light, dark) pairs so the brand blue can be lifted on a
    # dark card without changing any hue. The bar, its dot and its whisker are
    # drawn in the light colour as a presentation attribute and given a class so
    # the dark block can swap them; nothing else is styled by class, so a chart
    # embedded where styles are stripped still draws every mark.
    pairs = {
        index: row.get("color", ("#64748b", "#9aa6bd"))
        for index, row in enumerate(ordered)
    }
    for index, colour in pairs.items():
        if not isinstance(colour, (list, tuple)):
            pairs[index] = (colour, colour)

    parts = [
        f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}" '
        f'viewBox="0 0 {width} {height}" role="img" '
        f'aria-label="{_escape(aria_label or title)}">',
        _compact_theme(list(pairs.values())),
    ]
    parts.append(
        f'<rect x="0.5" y="0.5" width="{width - 1}" height="{height - 1}" rx="8" '
        f'class="card"/>'
    )
    if title:
        parts.append(_text(64, title_y, title, size=TITLE_SIZE, css_class="ink",
                           weight="600"))
    if unit:
        parts.append(_text(width - 16, 38, unit, size=STAMP_SIZE,
                           css_class="soft", anchor="end"))

    y = title_y + 24.0
    for line in note_lines:
        parts.append(_text(64.0, y, line, size=NOTE_SIZE, css_class="soft"))
        y += 20.0

    for tick in ticks:
        x = to_x(tick)
        if x < pad_left - 0.5 or x > pad_left + plot_width + 0.5:
            continue
        parts.append(
            f'<line x1="{x:.1f}" y1="{pad_top - 6:.1f}" x2="{x:.1f}" '
            f'y2="{grid_bottom:.1f}" stroke="{GRID}" stroke-width="1" '
            f'class="grid"/>'
        )
        parts.append(_text(x, grid_bottom + 22, _fmt(tick), size=TICK_SIZE,
                            css_class="soft", anchor="middle"))

    x_reference = to_x(reference_row.get("rps") or 0.0)
    parts.append(
        f'<line x1="{x_reference:.1f}" y1="{pad_top - 6:.1f}" '
        f'x2="{x_reference:.1f}" y2="{grid_bottom:.1f}" '
        f'stroke="{AXIS}" stroke-width="1.5" stroke-dasharray="5 4" '
        f'class="axis"/>'
    )
    parts.append(
        f'<line x1="{pad_left:.1f}" y1="{grid_bottom:.1f}" '
        f'x2="{pad_left + plot_width:.1f}" y2="{grid_bottom:.1f}" '
        f'stroke="{AXIS}" stroke-width="1" class="axis"/>'
    )

    cursor = pad_top
    previous_group = None
    for position, row in enumerate(ordered):
        group = row.get("group")
        if group and group != previous_group:
            parts.append(_text(label_x, cursor + 18.0, group, size=group_size,
                               css_class="soft", weight="700"))
            cursor += group_height
            previous_group = group
        row_y = cursor + row_height * 0.38
        cursor += row_height

        name = row.get("name", "")
        model = row.get("model", "")
        light_colour, dark_colour = pairs[position]
        rps = row.get("rps")
        low = row.get("low")
        high = row.get("high")
        factor = row.get("factor")

        if rps is None:
            parts.append(_text(label_x, row_y + 5.0, name, size=name_size,
                               css_class="soft", weight="700"))
            parts.append(_text(value_right, row_y + 5.0, "-", size=value_size,
                               css_class="soft", weight="700", anchor="end"))
            continue

        x_end = to_x(rps)
        bar_class = f"bar-{position}"
        line_class = f"line-{position}"
        parts.append(
            f'<rect x="{pad_left:.1f}" y="{row_y - bar_height / 2:.1f}" '
            f'width="{max(x_end - pad_left, 1.0):.1f}" height="{bar_height:.1f}" '
            f'rx="4" fill="{light_colour}" fill-opacity="0.16" class="{bar_class}"/>'
        )
        if low is not None and high is not None:
            x_low = to_x(min(low, rps))
            x_high = to_x(max(high, rps))
            parts.append(
                f'<line x1="{x_low:.1f}" y1="{row_y:.1f}" x2="{x_high:.1f}" '
                f'y2="{row_y:.1f}" stroke="{light_colour}" stroke-width="3" '
                f'stroke-linecap="round" opacity="0.6" class="{line_class}"/>'
            )
            for x_cap in (x_low, x_high):
                parts.append(
                    f'<line x1="{x_cap:.1f}" y1="{row_y - cap_height:.1f}" '
                    f'x2="{x_cap:.1f}" y2="{row_y + cap_height:.1f}" '
                    f'stroke="{light_colour}" stroke-width="3" '
                    f'stroke-linecap="round" class="{line_class}"/>'
                )
        parts.append(
            f'<circle cx="{x_end:.1f}" cy="{row_y:.1f}" r="6.5" '
            f'fill="{light_colour}" stroke="{CARD_BG}" stroke-width="2" '
            f'class="{bar_class} dot"/>'
        )
        parts.append(_text(label_x, row_y + 5.0, name, size=name_size,
                           css_class=f"name-{position}", weight="700"))
        if model:
            parts.append(_text(label_x, row_y + 21.0, model, size=model_size,
                               css_class="soft"))
        parts.append(_text(value_right, row_y + 5.0, value_texts[position],
                           size=value_size, css_class="ink", weight="700",
                           anchor="end"))
        if factor is not None:
            factor_text = _fmt_factor(factor)
            if factor_text not in ("", "1.0"):
                mark_x = x_end
                if high is not None:
                    mark_x = max(mark_x, to_x(high))
                parts.append(_text(mark_x + 11.0, row_y + 5.0, f"x{factor_text}",
                                   size=FACTOR_SIZE, css_class="soft"))

    parts.append(_chart_close())
    return "".join(parts)


def single_bars(categories: Sequence[str], values: Sequence[float], colour: str,
                title: str = "", value_suffix: str = "", width: int = 960,
                height: int = 400, highlight: int | None = None) -> str:
    """One bar per category, in one colour.

    ``highlight`` marks one index with a second colour — the arm the page is
    about, in a chart that compares several.
    """
    series = {"value": list(values)}
    colors = {"value": colour}
    if highlight is not None:
        series = {}
        colors = {}
        for index in range(len(categories)):
            key = f"v{index}"
            series[key] = [values[index] if index == 0 else None]
            colors[key] = colour
    return grouped_bars(categories, series, colors,
                        {k: "" for k in series}, title=title,
                        value_suffix=value_suffix, width=width, height=height)


def _approx_text_width(text: str, size: float) -> float:
    """An approximation of the rendered width of a string.

    Good enough to size a gutter, and much better than a fixed constant: a
    fixed reserve clips the column the moment a label grows past what it was
    sized for. The factor is the average advance width of the system font at
    this size, which is close enough for a gutter and never the thing being
    read.
    """
    return len(str(text)) * size * 0.56


def range_bars(categories: Sequence[str], low: Sequence[float], high: Sequence[float],
               centre: Sequence[float], colour: str, title: str = "",
               value_suffix: str = "", width: int = 960, height: int | None = None,
               note: str = "", value_header: str = "low \u00b7 median \u00b7 high",
               show_factor: bool = False, factor_note: str = "") -> str:
    """A horizontal range chart: a bar from ``low`` to ``high`` with a dot at ``centre``.

    Horizontal, not vertical. A range chart is read as "how much", so the length
    that carries the answer has to be the long axis of the card; and the labels
    that name each row have to sit beside it, where a wide label costs a wider
    gutter rather than a taller one.

    Two left-hand columns ? the row name, then its three readings ? are **both
    sized from the strings that will actually be printed**. A fixed reserve
    clips the moment a label outgrows it, and the clipped column is the one
    holding the numbers.

    A ``None`` reading is drawn as nothing and printed as ``-``. Drawing it as
    zero would say "measured, and it was nothing" instead of "not measured".
    """
    if not categories:
        return ""

    rows = len(categories)
    pad_right = 40.0

    # Both left-hand columns, measured from the exact strings drawn below.
    value_strings: list[str] = []
    for index in range(rows):
        parts = []
        for series in (low, centre, high):
            value = series[index] if index < len(series) else None
            parts.append(_fmt(value) if value is not None else "-")
        value_strings.append(" \u00b7 ".join(parts))

    name_width = max((_approx_text_width(name, NAME_SIZE) for name in categories), default=0.0)
    value_width = max(
        [_approx_text_width(value_header, TICK_SIZE)] +
        [_approx_text_width(text, VALUE_SIZE) for text in value_strings]
    )

    name_right = 16.0 + name_width
    value_right = name_right + 20.0 + value_width
    pad_left = value_right + 18.0

    # The factor column, when asked for: a row's centre against the lightest
    # centre. Its gutter is sized from the widest label it will print, and it
    # is only drawn when at least two rows can be told apart ? a column of
    # identical labels says nothing.
    factors: list[str] = [""] * rows
    if show_factor:
        mids = [centre[i] for i in range(rows)
                if i < len(centre) and centre[i] is not None]
        if mids:
            lightest = max(min(mids), 1e-9)
            for index in range(rows):
                mid = centre[index] if index < len(centre) else None
                if mid is None or abs(mid - lightest) < 1e-9:
                    continue
                factors[index] = _fmt_factor(mid / lightest)
        if not any(factors):
            show_factor = False
    if show_factor and factors:
        widest = max((_approx_text_width("x" + f, FACTOR_SIZE) for f in factors if f),
                     default=0.0)
        pad_right = 14.0 + widest + 16.0

    # Header block: title, then the note line, wrapped to the card.
    notes = [line for line in (note, factor_note) if line]
    note_lines: list[str] = []
    note_width = width - pad_left - 12.0
    for line in notes:
        note_lines.extend(_wrap(line, note_width, NOTE_SIZE))

    title_y = 38.0
    pad_top = (title_y + 26.0) if title else 20.0
    for _line in note_lines:
        pad_top += 20.0
    pad_top += 16.0

    row_height = 40.0
    grid_bottom = pad_top + rows * row_height + 14.0
    if height is None:
        height = int(round(grid_bottom + 66.0))

    values = [v for row in (low, high, centre, ) for v in row
              if v is not None and math.isfinite(v)]
    maximum = max(values) if values else 1.0
    ticks = _nice_ticks(maximum, 5)
    top = ticks[-1] if ticks else 1.0
    span = max(top, 1e-9)
    plot_width = width - pad_left - pad_right

    def to_x(value: float) -> float:
        return pad_left + plot_width * (value / span)

    parts = [_chart_open(width, height, title)]

    y = title_y + 24.0
    for line in note_lines:
        parts.append(_text(64.0, y, line, size=NOTE_SIZE, fill=INK_SOFT))
        y += 20.0

    parts.append(_text(value_right, pad_top - 14, value_header, size=TICK_SIZE,
                       fill=INK_SOFT, weight="600", anchor="end"))

    for tick in ticks:
        x = to_x(tick)
        if x < pad_left - 0.5 or x > width - pad_right + 0.5:
            continue
        parts.append(
            f'<line x1="{x:.1f}" y1="{pad_top - 6:.1f}" x2="{x:.1f}" '
            f'y2="{grid_bottom:.1f}" stroke="{GRID}" stroke-width="1"/>'
        )
        parts.append(_text(x, grid_bottom + 22, _fmt_tick(tick), size=TICK_SIZE,
                            fill=INK_SOFT, anchor="middle"))

    if value_suffix:
        parts.append(_text(width - 16, 38, value_suffix, size=STAMP_SIZE,
                           fill=INK_SOFT, anchor="end"))

    parts.append(
        f'<line x1="{pad_left:.1f}" y1="{grid_bottom:.1f}" '
        f'x2="{width - pad_right:.1f}" y2="{grid_bottom:.1f}" '
        f'stroke="{AXIS}" stroke-width="1"/>'
    )

    cap_height = 9.0
    for index, name in enumerate(categories):
        centre_y = pad_top + row_height * index + row_height / 2
        low_value = low[index] if index < len(low) else None
        high_value = high[index] if index < len(high) else None
        mid_value = centre[index] if index < len(centre) else None

        if mid_value is not None:
            parts.append(
                f'<rect x="{pad_left:.1f}" y="{centre_y - cap_height:.1f}" '
                f'width="{max(to_x(mid_value) - pad_left, 0.5):.1f}" '
                f'height="{cap_height * 2:.1f}" fill="{colour}" fill-opacity="0.12"/>'
            )

        if low_value is not None and high_value is not None:
            x_low, x_high = to_x(low_value), to_x(high_value)
            parts.append(
                f'<line x1="{min(x_low, x_high):.1f}" y1="{centre_y:.1f}" '
                f'x2="{max(x_low, x_high):.1f}" y2="{centre_y:.1f}" '
                f'stroke="{colour}" stroke-width="3" stroke-linecap="round" '
                f'opacity="0.45"/>'
            )
            for x_cap in (x_low, x_high):
                parts.append(
                    f'<line x1="{x_cap:.1f}" y1="{centre_y - cap_height:.1f}" '
                    f'x2="{x_cap:.1f}" y2="{centre_y + cap_height:.1f}" '
                    f'stroke="{colour}" stroke-width="3" stroke-linecap="round"/>'
                )

        if mid_value is not None:
            parts.append(
                f'<circle cx="{to_x(mid_value):.1f}" cy="{centre_y:.1f}" r="6.5" '
                f'fill="{colour}" stroke="{CARD_BG}" stroke-width="2"/>'
            )

        parts.append(_text(name_right, centre_y + 5.0, name, size=NAME_SIZE,
                           fill=colour, weight="700", anchor="end"))
        parts.append(_text(value_right, centre_y + 5.0, value_strings[index],
                           size=VALUE_SIZE, fill=INK, weight="700", anchor="end"))

        if show_factor and factors[index]:
            anchor = max(to_x(low_value) if low_value is not None else pad_left,
                         to_x(high_value) if high_value is not None else pad_left)
            parts.append(_text(anchor + 11, centre_y + 5.0, f"x{factors[index]}",
                               size=FACTOR_SIZE, fill=FACTOR_INK))

    parts.append(_chart_close())
    return "".join(parts)


def _fmt_rps(value: float | None) -> str:
    """A request rate, with a thousands separator.

    A rate is a count per second, so it is printed whole: 26,009 rps, and
    never 26,009.4 - the measurement does not support the decimal.
    """
    if value is None or not math.isfinite(value):
        return "-"
    if abs(value) >= 100:
        return f"{value:,.0f}"
    if abs(value) >= 1:
        return f"{value:,.2f}".rstrip("0").rstrip(".")
    return f"{value:.3f}".rstrip("0").rstrip(".")


def _fmt_factor(value: float | None) -> str:
    """A factor, to one decimal place: ``2.3``.

    One decimal, always - so a column of factors scans as a scale rather
    than as mixed precision. Clipped at 1000 so a runaway value cannot
    print a label long enough to run off the card.
    """
    if value is None or not math.isfinite(value):
        return "-"
    if value >= 1000:
        return "1000+"
    return f"{value:.1f}"


def throughput_dots(rows: Sequence[Mapping], title: str = "", note: str = "",
                     unit: str = "requests per second", width: int = 960,
                     height: int | None = None,
                     stamp: str = "", versions: str = "",
                     ascending: bool = False, value_format=None) -> str:
    """A ranked list of horizontal bars, every bar labelled with its factor.

    The chart is the same for throughput and for memory: one row per measured
    deployment (or deployment and size), a bar from zero, a value column, and a
    floating factor against the reference. Throughput sorts fastest first with
    the factor as a slowdown; memory passes ``ascending=True`` with a MiB
    ``value_format`` and sorts smallest first, where the factor is how many
    times the reference's footprint the row is.


    The chart this replaces plotted *ratios* against a fixed reference arm.
    That answered the comparison well, but it buried the number a reader
    actually wants - how many requests per second the server did - in a
    table beside the chart. This chart puts the rate on the axis, where a
    chart of throughput belongs, and gives every bar a **floating label**: the
    factor, printed behind the bar.

    The **factor** is how many times slower the bar is than the reference -
    ``x 2.3`` for a server at 43% of the reference's rate. It is the
    reciprocal of the share, and the reciprocal is the direction a reader
    thinks in: "twice as slow" is a thing people say, "half the share" is
    not. The same number also describes a comparison of times rather than
    rates, so it reads the same way whichever way the axis happens to run.

    The **reference** is the row marked ``reference`` - the one every other
    bar is measured against. A vertical dashed line marks where it sits, and
    it carries no factor of its own: a reference that said "x 1.0" would be a
    yardstick measuring itself. The same rule skips any other bar whose
    factor rounds to x 1.0, because a label that says nothing is noise.

    The line is drawn bare, with no caption beside it. The note under the
    title already says the factor is relative to the fastest server "marked by
    the dashed line", and a caption repeating that next to the line spent the
    reader's attention on the one row that is not a comparison - while
    colliding with the factor labels on the charts whose reference sits at the
    right-hand edge.

    The bars start at zero. A bar that starts anywhere else is a bar that
    exaggerates, and the near-ties at the top of the chart are the ones a
    reader most needs to see honestly. What makes them readable is the
    floating label, not a truncated axis.

    The **range on each bar is the range of the round-paired ratios**, scaled
    back into requests per second. For each round both arms were measured,
    the ratio of that round's two numbers was taken, and the extremes of
    those ratios are the range. Pairing by round is what makes it honest: a
    host that drifts over the run moves both arms in the same round, so the
    ratio inside a round is far steadier than either arm's own spread. A
    range drawn from an arm's own minimum and maximum would instead charge
    the whole of the host's drift to one arm, and would be wide for the
    wrong reason.

    The reference has no range of its own: it is the yardstick every other
    bar is measured against, and a yardstick with a range on it is not a
    yardstick.

    The factor is an annotation, not a datum, so it is drawn in the faded
    slate of the scale rather than the ink of the measurement - the numbers
    whisper, and the bars carry the claim.

    ``note``, ``stamp`` and ``versions`` are the three lines under the title.
    The note says how to read the bars, the stamp says what conditions they
    were measured under (host, kernel, method), and the versions say which
    builds they are a fact about. The last is styled apart because it is
    provenance rather than an instruction: a chart is copied or linked on its
    own, so its image has to name what it measured.
    """
    if not rows:
        return ""

    if ascending:
        ordered = sorted(rows, key=lambda row: (
            float("inf") if row.get("rps") is None else row["rps"]))
    else:
        ordered = sorted(rows, key=lambda row: -(row.get("rps") or 0.0))

    # The left-hand columns. The name and the model are stacked, because a
    # chart row has room for a name and a model, not a sentence: the table
    # beside the chart keeps the full description of each arm.
    label_width = 0.0
    for row in ordered:
        label_width = max(label_width,
                          _approx_text_width(row.get("name", ""), NAME_SIZE),
                          _approx_text_width(row.get("model", ""), MODEL_SIZE))
    format_value = value_format or _fmt_rps
    rps_texts = [format_value(row.get("rps")) for row in ordered]
    rps_width = max((_approx_text_width(text, VALUE_SIZE) for text in rps_texts),
                    default=0.0)

    label_x = 16.0
    rps_right = label_x + label_width + 24.0 + rps_width
    pad_left = rps_right + 24.0

    # The gutter on the right holds the floating labels. It is reserved
    # rather than improvised per row, so a label never lands on the axis, and
    # it is sized from the labels that will actually be printed - a fixed
    # reserve is a reserve that is either wasted or too small.
    factor_texts = [
        _fmt_factor(row.get("factor")) if row.get("factor") is not None else ""
        for row in ordered
    ]
    widest_factor = max(
        (_approx_text_width("x" + text, FACTOR_SIZE) for text in factor_texts if text),
        default=0.0,
    )
    gutter = max(60.0, widest_factor + 24.0)
    plot_width = max(width - 16.0 - gutter - pad_left, 80.0)

    # The axis. The bars start at zero, and the top tick is the first nice
    # number at or above the fastest bar, which leaves the fastest bar a
    # little room to the right of the last gridline.
    values: list[float] = []
    for row in ordered:
        for key in ("rps", "low", "high"):
            value = row.get(key)
            if value is None or not math.isfinite(value) or value < 0:
                continue
            values.append(value)
    data_max = max(values) if values else 0.0
    if data_max <= 0:
        data_max = 1.0
    ticks = _nice_ticks(data_max, 6)
    axis_max = ticks[-1] if ticks else data_max
    if axis_max <= 0:
        axis_max = 1.0

    def to_x(value: float) -> float:
        return pad_left + plot_width * (value / axis_max)

    # The three blocks under the title, in the order a reader needs them:
    # how to read the chart, the conditions it was measured under, then the
    # builds it is a fact about.
    note_lines: list[str] = []
    if note:
        note_lines = _wrap(note, width - 64.0 - 12.0, NOTE_SIZE)
    stamp_lines: list[str] = []
    if stamp:
        stamp_lines = _wrap(stamp, width - 64.0 - 12.0, STAMP_SIZE)
    version_lines: list[str] = []
    if versions:
        version_lines = _wrap(versions, width - 64.0 - 12.0, STAMP_SIZE)

    title_y = 38.0
    pad_top = (title_y + 26.0) if title else 20.0
    pad_top += 20.0 * len(note_lines)
    pad_top += 18.0 * (len(stamp_lines) + len(version_lines))
    pad_top += 16.0

    row_height = 48.0
    grid_bottom = pad_top + len(ordered) * row_height + 10.0
    if height is None:
        height = int(round(grid_bottom + 62.0))

    # The baseline: the fastest arm in the chart.
    reference_row = None
    for row in ordered:
        if row.get("reference"):
            reference_row = row
            break
    if reference_row is None:
        reference_row = ordered[0]

    parts = [_chart_open(width, height, title)]

    y = title_y + 24.0
    for line in note_lines:
        parts.append(_text(64.0, y, line, size=NOTE_SIZE, fill=INK_SOFT))
        y += 20.0
    for line in stamp_lines:
        parts.append(_text(64.0, y - 2.0, line, size=STAMP_SIZE, fill=INK_SOFT))
        y += 18.0
    # The builds, in italic: provenance rather than an instruction, and the
    # style is what tells a reader which of the two the line is.
    for line in version_lines:
        parts.append(_text(64.0, y - 2.0, line, size=STAMP_SIZE, fill=INK_SOFT,
                           italic=True))
        y += 18.0

    if unit:
        parts.append(_text(width - 16, 38, unit, size=STAMP_SIZE, fill=INK_SOFT,
                           anchor="end"))

    # The grid and its ticks.
    for tick in ticks:
        x = to_x(tick)
        if x < pad_left - 0.5 or x > pad_left + plot_width + 0.5:
            continue
        parts.append(
            f'<line x1="{x:.1f}" y1="{pad_top - 6:.1f}" x2="{x:.1f}" '
            f'y2="{grid_bottom:.1f}" stroke="{GRID}" stroke-width="1"/>'
        )
        parts.append(_text(x, grid_bottom + 22, _fmt(tick), size=TICK_SIZE,
                            fill=INK_SOFT, anchor="middle"))

    # The baseline line, drawn under the bars: it is a ruler, not a
    # measurement, and a ruler that cuts through a label is a ruler in the
    # wrong place.
    x_reference = to_x(reference_row.get("rps") or 0.0)
    parts.append(
        f'<line x1="{x_reference:.1f}" y1="{pad_top - 6:.1f}" '
        f'x2="{x_reference:.1f}" y2="{grid_bottom:.1f}" '
        f'stroke="{AXIS}" stroke-width="1.5" stroke-dasharray="5 4"/>'
    )
    # The baseline is named by the note under the title, which says the factor
    # is relative to the fastest server "marked by the dashed line". No caption
    # is drawn against the line itself: it would repeat that, and on a chart
    # whose reference sits at the right-hand edge it would sit on top of the
    # factor labels of the rows below it.

    parts.append(
        f'<line x1="{pad_left:.1f}" y1="{grid_bottom:.1f}" '
        f'x2="{pad_left + plot_width:.1f}" y2="{grid_bottom:.1f}" '
        f'stroke="{AXIS}" stroke-width="1"/>'
    )

    cap_height = 9.0
    bar_height = 16.0
    for position, row in enumerate(ordered):
        name = row.get("name", "")
        model = row.get("model", "")
        colour = row.get("color", FACTOR_INK)
        rps = row.get("rps")
        low = row.get("low")
        high = row.get("high")
        factor = row.get("factor")

        row_y = pad_top + row_height * position + row_height * 0.38

        if rps is None:
            parts.append(_text(label_x, row_y + 5.0, name, size=NAME_SIZE,
                               fill=INK_SOFT, weight="700"))
            parts.append(_text(rps_right, row_y + 5.0, "-", size=VALUE_SIZE,
                               fill=INK_SOFT, weight="700", anchor="end"))
            continue

        x_end = to_x(rps)

        # The bar, from zero. It is the throughput, drawn as a length.
        parts.append(
            f'<rect x="{pad_left:.1f}" y="{row_y - bar_height / 2:.1f}" '
            f'width="{max(x_end - pad_left, 1.0):.1f}" height="{bar_height:.1f}" '
            f'rx="4" fill="{colour}" fill-opacity="0.16"/>'
        )

        # The range, in requests per second. It is the range of the
        # round-paired ratios, scaled back onto the rate axis, and it is
        # widened to contain the bar's end: a range that did not contain the
        # number beside it would contradict the table.
        if low is not None and high is not None:
            whisker_lo = min(low, rps)
            whisker_hi = max(high, rps)
            x_low, x_high = to_x(whisker_lo), to_x(whisker_hi)
            parts.append(
                f'<line x1="{x_low:.1f}" y1="{row_y:.1f}" x2="{x_high:.1f}" '
                f'y2="{row_y:.1f}" stroke="{colour}" stroke-width="3" '
                f'stroke-linecap="round" opacity="0.6"/>'
            )
            for x_cap in (x_low, x_high):
                parts.append(
                    f'<line x1="{x_cap:.1f}" y1="{row_y - cap_height:.1f}" '
                    f'x2="{x_cap:.1f}" y2="{row_y + cap_height:.1f}" '
                    f'stroke="{colour}" stroke-width="3" stroke-linecap="round"/>'
                )

        parts.append(
            f'<circle cx="{x_end:.1f}" cy="{row_y:.1f}" r="6.5" '
            f'fill="{colour}" stroke="{CARD_BG}" stroke-width="2"/>'
        )

        parts.append(_text(label_x, row_y + 5.0, name, size=NAME_SIZE,
                           fill=colour, weight="700"))
        if model:
            parts.append(_text(label_x, row_y + 21.0, model, size=MODEL_SIZE,
                               fill=INK_SOFT))
        parts.append(_text(rps_right, row_y + 5.0, rps_texts[position],
                           size=VALUE_SIZE, fill=INK, weight="700", anchor="end"))

        # The floating label behind the bar: how many times slower this
        # server is than the reference in the same chart.
        #
        # The label follows the bar, so it lands where the reader is already
        # looking rather than in a column of its own. The variable is named
        # apart from the left-hand column's position on purpose: reusing
        # that name put the row names in the gutter.
        if factor is not None:
            factor_text = _fmt_factor(factor)
            # A factor of one says nothing: the bar is level with the
            # reference, and the label would be a word spent on saying so.
            # The reference row itself is always skipped for the same
            # reason - it is the yardstick, not a measurement against one.
            if factor_text not in ("", "1.0"):
                mark_x = x_end
                if high is not None:
                    mark_x = max(mark_x, to_x(high))
                factor_x = mark_x + 11.0
                # The factor is an annotation rather than a datum, so it is
                # drawn in the faded slate of the scale. The bar carries the
                # claim; the factor annotates it.
                parts.append(_text(factor_x, row_y + 5.0, f"x{factor_text}",
                                   size=FACTOR_SIZE, fill=FACTOR_INK))

    parts.append(_chart_close())
    return "".join(parts)


def _wrap(text: str, max_width: float, size: float) -> list[str]:
    """Break a sentence into lines the card can hold.

    A single ``<text>`` element does not wrap, so an unwrapped note is silently
    clipped at the card edge ? the sentence just stops. Breaking on spaces at
    a measured width is the only way a note stays readable.
    """
    words = str(text).split()
    if not words:
        return []
    lines: list[str] = []
    current = words[0]
    for word in words[1:]:
        candidate = current + " " + word
        if _approx_text_width(candidate, size) <= max_width:
            current = candidate
        else:
            lines.append(current)
            current = word
    lines.append(current)
    return lines


def write(path, svg: str) -> None:
    """Write a chart to disk, UTF-8, with a trailing newline."""
    with open(path, "w", encoding="utf-8", newline="\n") as handle:
        handle.write(svg)
        handle.write("\n")


if __name__ == "__main__":  # pragma: no cover - a smoke test
    demo = grouped_bars(
        categories=["c=1", "c=4", "c=8", "c=16", "c=32"],
        series={
            "volucer": [3268, 12970, 23278, 34394, 36008],
            "roadrunner": [2999, 11143, 19730, 33462, 35513],
            "fpm": [1823, 6504, 11638, 18365, 17960],
        },
        colors={"volucer": "#2563eb", "roadrunner": "#0d9488", "fpm": "#94a3b8"},
        labels={
            "volucer": "volucer (worker, warm)",
            "roadrunner": "RoadRunner (worker, warm)",
            "fpm": "nginx + php-fpm (cold)",
        },
        title="Throughput — requests per second",
        value_suffix="rps",
    )
    print(demo[:400])
