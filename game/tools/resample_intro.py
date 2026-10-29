#!/usr/bin/env python3
"""Create a smaller, constant-rate intro archive from the checked-in clip.

The original duration and WAV bytes are retained. This is an offline tool and
never reads songs, user logs, or files on the Switch.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import math
import shutil
import struct
import subprocess
import tempfile
from pathlib import Path


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def load_frames(path: Path) -> tuple[dict, bytes, list[int]]:
    raw = path.read_bytes()
    if len(raw) < 12 or raw[:8] != b"OSINTRO1" or len(raw) > 16 * 1024 * 1024:
        raise ValueError("Invalid or oversized intro archive")
    size = struct.unpack("<I", raw[8:12])[0]
    if size > 32768 or size > len(raw) - 12:
        raise ValueError("Invalid intro header size")
    header = json.loads(raw[12:12 + size])
    offsets = [int(x) for x in header["offsets"]]
    payload = raw[12 + size:]
    if len(offsets) < 2 or len(offsets) > 721 or offsets[0] != 0 or offsets[-1] != len(payload):
        raise ValueError("Invalid intro frame offsets")
    if any(a >= b for a, b in zip(offsets, offsets[1:])):
        raise ValueError("Intro frames must be nonempty and ordered")
    return header, payload, offsets


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="Directory with clip.frames, clip.wav and SOURCE.json")
    parser.add_argument("--output", type=Path, required=True, help="New output directory; never overwrites")
    parser.add_argument("--fps", type=int, required=True)
    parser.add_argument("--width", type=int, required=True)
    parser.add_argument("--height", type=int, required=True)
    args = parser.parse_args()
    if args.output.exists():
        raise SystemExit("Choose a new output directory")
    original = (args.source / "clip.frames").read_bytes()
    header, payload, offsets = load_frames(args.source / "clip.frames")
    source_metadata = json.loads((args.source / "SOURCE.json").read_text())
    audio = (args.source / "clip.wav").read_bytes()
    if source_metadata.get("frames_sha256") != sha256(original) or source_metadata.get("audio_sha256") != sha256(audio):
        raise SystemExit("Source assets do not match SOURCE.json")
    old_width, old_height = int(header["width"]), int(header["height"])
    old_fps, duration = float(header["fps"]), float(header["duration"])
    if not (1 <= args.fps <= old_fps <= 60 and 0 < duration <= 30 and 1 <= args.width <= old_width and 1 <= args.height <= old_height):
        raise SystemExit("Invalid frame rate or dimensions")
    if args.width * old_height != args.height * old_width:
        raise SystemExit("Resized clip must preserve the exact original aspect ratio")
    expected = math.ceil(duration * args.fps)
    with tempfile.TemporaryDirectory(prefix="saber-intro-resample-") as tmp:
        tmpdir = Path(tmp)
        original_dir, output_dir = tmpdir / "original", tmpdir / "output"
        original_dir.mkdir()
        output_dir.mkdir()
        for i, (begin, end) in enumerate(zip(offsets, offsets[1:])):
            (original_dir / f"{i:05d}.jpg").write_bytes(payload[begin:end])
        subprocess.run([
            "ffmpeg", "-hide_banner", "-loglevel", "error", "-framerate", str(old_fps), "-start_number", "0",
            "-i", str(original_dir / "%05d.jpg"), "-vf", f"fps={args.fps},scale={args.width}:{args.height}:flags=lanczos",
            "-frames:v", str(expected), "-q:v", "2", "-start_number", "0", str(output_dir / "%05d.jpg")
        ], check=True)
        images = [p.read_bytes() for p in sorted(output_dir.glob("*.jpg"))]
    if len(images) != expected:
        raise SystemExit(f"Expected {expected} resampled frames, got {len(images)}")
    new_offsets = [0]
    for image in images:
        new_offsets.append(new_offsets[-1] + len(image))
    new_header = {"width": args.width, "height": args.height, "fps": args.fps, "duration": duration, "offsets": new_offsets}
    encoded = json.dumps(new_header, separators=(",", ":")).encode()
    body = b"OSINTRO1" + struct.pack("<I", len(encoded)) + encoded + b"".join(images)
    if len(body) > 16 * 1024 * 1024:
        raise SystemExit("Resampled archive exceeds runtime size limit")
    metadata = dict(source_metadata)
    metadata.update({"duration": duration, "fps": args.fps, "frames": len(images), "width": args.width, "height": args.height,
        "parent_frames_sha256": sha256(original), "frames_sha256": sha256(body), "audio_sha256": sha256(audio),
        "conversion": f"Resampled existing {old_width}x{old_height} JPEG archive at {old_fps:g} fps to {args.width}x{args.height}, {args.fps} fps using ffmpeg fps and Lanczos, JPEG q2; WAV copied byte-for-byte.",
        "runtime": "Bounded lookahead JPEG decode on worker, one reusable texture, original audio and duration."})
    args.output.mkdir(parents=True)
    (args.output / "clip.frames").write_bytes(body)
    shutil.copyfile(args.source / "clip.wav", args.output / "clip.wav")
    (args.output / "SOURCE.json").write_text(json.dumps(metadata, ensure_ascii=False, indent=2) + "\n")
    print(json.dumps({"frames": len(images), "fps": args.fps, "size": [args.width, args.height], "duration_s": duration,
                      "archive_bytes": len(body), "frames_sha256": metadata["frames_sha256"], "audio_sha256": metadata["audio_sha256"]}))


if __name__ == "__main__":
    main()
