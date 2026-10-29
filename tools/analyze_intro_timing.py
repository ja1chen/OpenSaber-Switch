#!/usr/bin/env python3
"""Summarize the bounded opt-in intro trace without copying raw media data."""
from __future__ import annotations

import argparse
import json
import math
import statistics
from pathlib import Path


def describe(values: list[float]) -> dict:
    if not values:
        return {"count": 0}
    ordered = sorted(values)
    return {
        "count": len(values),
        "mean_ms": round(statistics.fmean(values), 3),
        "p50_ms": round(ordered[math.ceil(len(ordered) * 0.50) - 1], 3),
        "p95_ms": round(ordered[math.ceil(len(ordered) * 0.95) - 1], 3),
        "max_ms": round(ordered[-1], 3),
    }


def native_delta(before: dict, after: dict) -> dict:
    result = {}
    for name in sorted(before.keys() & after.keys()):
        first, last = before[name], after[name]
        if not isinstance(first, dict) or not isinstance(last, dict):
            continue
        count = int(last.get("count", 0)) - int(first.get("count", 0))
        elapsed = int(last.get("total_us", 0)) - int(first.get("total_us", 0))
        if count >= 0 and elapsed >= 0:
            result[name] = {"count": count, "mean_ms": round(elapsed / count / 1000, 3) if count else None}
    return result


def scalar_delta(before: dict, after: dict) -> dict:
    return {name: after[name] - before[name] for name in sorted(before.keys() & after.keys())
            if isinstance(before[name], (int, float)) and isinstance(after[name], (int, float))}


def summarize(data: dict) -> dict:
    if data.get("schema") != 1 or not data.get("success"):
        raise ValueError("Expected a successful schema-1 intro trace")
    clip = data["clip"]
    fps, duration = float(clip["fps"]), float(clip["duration_s"])
    if fps <= 0 or duration <= 0:
        raise ValueError("Invalid clip frame rate or duration")
    renders, updates, decodes = data["render"], data["update"], data["decode"]
    if not all(isinstance(x, list) and len(x) <= 1200 for x in (renders, updates, decodes)):
        raise ValueError("Trace arrays must be bounded")
    if any(len(row) != 2 for row in renders) or any(len(row) != 10 for row in updates) or any(len(row) != 5 for row in decodes):
        raise ValueError("Unexpected trace row schema")
    if any(b[0] < a[0] for a, b in zip(renders, renders[1:])) or any(b[0] < a[0] for a, b in zip(updates, updates[1:])):
        raise ValueError("Render and update timestamps must be monotonic")
    render_ms = [(b[0] - a[0]) / 1000 for a, b in zip(renders, renders[1:])]
    changed = []
    for timestamp, index in renders:
        if index >= 0 and (not changed or index != changed[-1][1]):
            changed.append((timestamp, index))
    video_ms = [(b[0] - a[0]) / 1000 for a, b in zip(changed, changed[1:])]
    skips = sum(max(0, b[1] - a[1] - 1) for a, b in zip(changed, changed[1:]))
    decode_ms = [(row[2] - row[1]) / 1000 for row in decodes if row[4] and row[2] >= row[1]]
    upload_ms = [row[5] / 1000 for row in updates if row[5] > 0]
    lateness_ms = [(row[3] - row[1] / fps) * 1000 for row in updates if row[1] >= 0 and row[8]]
    position_steps = [b[3] - a[3] for a, b in zip(updates, updates[1:]) if a[8] and b[8]]
    return {
        "version": data.get("version"), "source": data.get("source"),
        "clip": {"width": clip["width"], "height": clip["height"], "fps": fps, "duration_s": duration,
                 "nominal_frame_budget_ms": round(1000 / fps, 3), "expected_positions": math.ceil(duration * fps),
                 "frames_submitted": clip.get("frames_displayed")},
        "draw_callbacks": {"count": len(renders), "interval_ms": describe(render_ms),
                           "intervals_over_50ms": sum(x > 50 for x in render_ms),
                           "intervals_over_100ms": sum(x > 100 for x in render_ms)},
        "new_video_frame_callbacks": {"count": len(changed), "interval_ms": describe(video_ms),
                                      "skipped_indices_between_observed": skips,
                                      "intervals_over_75ms": sum(x > 75 for x in video_ms)},
        "jpeg_decode_ms": describe(decode_ms),
        "decode_over_frame_budget": sum(x > 1000 / fps for x in decode_ms),
        "texture_submission_ms": describe(upload_ms),
        "submitted_frame_lateness_vs_position_ms": describe(lateness_ms),
        "audio_clock": {"updates": len(position_steps), "backward_steps": sum(x < -0.001 for x in position_steps),
                        "reported_output_latency_ms": describe([row[7] * 1000 for row in updates])},
        "native_cpu_phase_deltas": native_delta(data.get("native_before", {}), data.get("native_after", {})),
        "audio_counter_deltas": scalar_delta(data.get("audio_before", {}), data.get("audio_after", {})),
        "render_counter_deltas": scalar_delta(data.get("render_before", {}), data.get("render_after", {})),
        "workload_before": data.get("workload_before", {}), "workload_after": data.get("workload_after", {}),
        "vsync_mode": data.get("vsync_mode"), "max_fps": data.get("max_fps"), "dropped_trace_rows": data.get("dropped"),
        "limitations": "Draw callbacks and phase counters are CPU observations, not GPU completion, screen scanout or audible output timing."
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("trace", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    if args.trace.stat().st_size > 1024 * 1024:
        raise SystemExit("Intro trace exceeds the 1 MiB size limit")
    result = summarize(json.loads(args.trace.read_text()))
    text = json.dumps(result, ensure_ascii=False, indent=2) + "\n"
    if args.output:
        args.output.write_text(text)
    else:
        print(text, end="")


if __name__ == "__main__":
    main()
