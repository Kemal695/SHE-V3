#!/usr/bin/env python3
"""Summarise Robi first-attempt trial logs without reading any transcript.

Usage:
    python docs/robi-trial/analyze_trial.py trial.jsonl --out trial-report.md

Input is one JSON object per line following log-schema.json. The script only
uses derived fields (IDs, booleans, latency); it never prints utterance text.
"""

import argparse
import json
import math
import sys
from collections import defaultdict
from pathlib import Path


def as_bool(value):
    if isinstance(value, bool):
        return value
    if isinstance(value, str):
        return value.strip().lower() in {"1", "true", "yes", "y"}
    return bool(value)


def percentile(values, pct):
    values = sorted(values)
    if not values:
        return None
    rank = max(1, math.ceil(pct / 100.0 * len(values)))
    return values[rank - 1]


def load(path):
    rows = []
    invalid = 0
    for number, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        if not line.strip():
            continue
        try:
            row = json.loads(line)
        except json.JSONDecodeError:
            invalid += 1
            print(f"warn: line {number} is not JSON", file=sys.stderr)
            continue
        if not isinstance(row, dict) or "utterance_id" not in row:
            invalid += 1
            print(f"warn: line {number} has no utterance_id", file=sys.stderr)
            continue
        rows.append(row)
    return rows, invalid


def first_attempt(row):
    return (
        as_bool(row.get("executed"))
        and not as_bool(row.get("clarification_requested"))
        and not as_bool(row.get("repeat_needed"))
    )


def summarise(rows, label):
    if not rows:
        return f"| {label} | 0 | - | - | - | - | - |"

    latency = [int(r["latency_ms"]) for r in rows if str(r.get("latency_ms", "")).isdigit()]
    clarifications = [r for r in rows if as_bool(r.get("clarification_requested"))]
    clarifications_ok = [r for r in clarifications if as_bool(r.get("clarification_completed"))]
    hits = sum(first_attempt(r) for r in rows)
    fallback = sum(as_bool(r.get("fallback_used")) for r in rows)

    def rate(part, whole):
        return f"{100.0 * part / whole:.1f}%" if whole else "-"

    p50 = percentile(latency, 50)
    p95 = percentile(latency, 95)
    return (
        f"| {label} | {len(rows)} | {rate(hits, len(rows))} | "
        f"{rate(len(clarifications_ok), len(clarifications))} | "
        f"{p50 if p50 is not None else '-'} | {p95 if p95 is not None else '-'} | "
        f"{rate(fallback, len(rows))} |"
    )


def grouped(rows, field):
    groups = defaultdict(list)
    for row in rows:
        groups[str(row.get(field, "unknown"))].append(row)
    return sorted(groups.items())


HEADER = (
    "| Group | Runs | First attempt | Clarification done | p50 ms | p95 ms | Fallback used |\n"
    "|---|---:|---:|---:|---:|---:|---:|"
)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path, help="JSONL trial log")
    parser.add_argument("--out", type=Path, help="write the Markdown report here")
    args = parser.parse_args()

    rows, invalid = load(args.log)
    lines = [
        "# Robi first-attempt trial — summary",
        "",
        f"Runs: {len(rows)} (invalid lines skipped: {invalid}).",
        "",
        "First attempt = executed, no clarification, no repeat. Latency is from",
        "the log's `latency_ms` field. No transcript text is read or reported.",
        "",
        "## Overall",
        "",
        HEADER,
        summarise(rows, "all"),
        "",
    ]

    for field, heading in (
        ("build", "By build"),
        ("bias_enabled", "By recognition biasing"),
        ("language", "By language"),
        ("phone_id", "By phone"),
        ("speaker_id", "By speaker"),
        ("layer", "By NLU layer (phonetic rescue measured apart)"),
    ):
        lines.extend([f"## {heading}", "", HEADER])
        lines.extend(summarise(group, key) for key, group in grouped(rows, field))
        lines.append("")

    lines.extend([
        "## Reading this report",
        "",
        "- The proposed target is >= 85% first-attempt understanding, not a",
        "  comparison with an unrelated demo.",
        "- Amharic numbers are not publishable until `corpus-am.md` has been",
        "  signed off by a fluent speaker.",
        "- Compare `baseline` with `new-bias-on` before judging the A/B bias",
        "  result; check per-phone rows for microphone outliers.",
        "",
    ])

    report = "\n".join(lines)
    if args.out:
        args.out.write_text(report, encoding="utf-8")
        print(f"wrote {args.out}")
    else:
        print(report)


if __name__ == "__main__":
    main()
