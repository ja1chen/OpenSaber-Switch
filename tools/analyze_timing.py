#!/usr/bin/env python3
"""Summarize bounded OpenSaber timing JSONL without acoustic-latency claims."""
import argparse
import collections
import json
from pathlib import Path
import statistics


def distribution(values):
    if not values:
        return {"count": 0}
    values = sorted(values)
    return {"count": len(values), "min_ms": round(values[0], 3),
            "median_ms": round(statistics.median(values), 3),
            "p90_ms": round(values[round((len(values) - 1) * 0.9)], 3),
            "max_ms": round(values[-1], 3)}


def analyze(paths):
    runs = {}
    truncated_tails = 0
    for path in paths:
        path = Path(path)
        if path.stat().st_size > 2 * 1024 * 1024:
            raise ValueError(f"Input exceeds bounded diagnostic size: {path.name}")
        lines = path.read_text(encoding="utf-8").splitlines()
        current = None
        for index, line in enumerate(lines):
            if not line.strip():
                continue
            try:
                row = json.loads(line)
            except json.JSONDecodeError:
                if index == len(lines) - 1:
                    truncated_tails += 1
                    continue
                raise ValueError(f"Invalid JSON before final line: {path.name}:{index + 1}")
            if row.get("kind") == "header":
                if row.get("schema") != 1:
                    raise ValueError("Unsupported timing schema")
                key = (row["session"], row["run"])
                current = runs.setdefault(key, {"header": row, "rows": []})
            elif current is not None:
                current["rows"].append(row)
            else:
                raise ValueError("Timing records must follow a header")
    report = []
    for key, run in sorted(runs.items()):
        rows = run["rows"]
        contacts = [r for r in rows if r["kind"] == "contact"]
        correct = [r for r in contacts if r["side"] == r["color"]]
        references = [r for r in rows if r["kind"] == "reference"]
        status = [r for r in rows if r["kind"] == "status"]
        scores = [r.get("details", {}) for r in rows if r["kind"] == "score"]
        score_components = {}
        for field in ["timing_points", "direction_points", "center_points", "base_points"]:
            values = [r[field] for r in scores if field in r]
            score_components[field] = {"count": len(values), "median": round(statistics.median(values), 3)} if values else {"count": 0}
        report.append({"session": key[0], "run": key[1], "version": run["header"]["version"],
                       "bpm": run["header"]["bpm"],
                       "contact_delta_ms_by_hand": {
                           name: distribution([r["delta_ms"] for r in correct if r["side"] == side])
                           for side, name in enumerate(["left", "right"])},
                       "score_components": score_components,
                       "wrong_color_contacts": len(contacts) - len(correct),
                       "miss_events": sum(r["kind"] == "miss" for r in rows),
                       "rejected_reasons": dict(collections.Counter(
                           r["reason"] for r in rows if r["kind"] == "rejected")),
                       "reference_position_ahead_of_engine_clock_ms": distribution([
                           r["position_error_z"] / r["speed"] * 1000.0
                           for r in references if r.get("speed", 0) > 0]),
                       "frame_window_max_ms": round(max(
                           (r["frame_window_max_s"] * 1000.0 for r in status), default=0), 3),
                       "logger_writer": run["header"].get("writer", "main"),
                       "logger_dispatch_max_ms": round(max((r.get("last_dispatch_us", 0) / 1000.0 for r in status), default=0), 3),
                       "logger_flush_max_ms": round(max(
                           (r["max_flush_us"] / 1000.0 for r in status), default=0), 3),
                       "discarded_rows": sum(r["count"] for r in rows if r["kind"] == "dropped"),
                       "orderly_end_seen": any(r["kind"] == "end" for r in rows)})
    return {"runs": report, "ignored_truncated_final_lines": truncated_tails,
            "delta_sign": "negative=contact before chart time; positive=after, using engine playback",
            "limitations": ["Not a measurement of acoustic output or display/input latency.",
                            "Rolling segments may omit earlier events; rejection records are deduplicated.",
                            "HOME close may lose the final unflushed second.",
                            "Reference/blade samples occur within physics processing, not an atomic sensor capture.",
                            "Ordinary cubes only; chain slices, bombs and walls are not scored by this summary."]}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", type=Path, nargs="+")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    result = json.dumps(analyze(args.paths), indent=2, ensure_ascii=False) + "\n"
    if args.output:
        args.output.write_text(result)
    else:
        print(result, end="")


if __name__ == "__main__":
    main()
