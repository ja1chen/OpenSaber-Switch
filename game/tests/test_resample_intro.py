#!/usr/bin/env python3
import hashlib
import json
import math
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "game/tools"))
from resample_intro import load_frames


class IntroResampleTests(unittest.TestCase):
    def test_resample_preserves_duration_aspect_audio_and_offsets(self):
        source = ROOT / "game/adapter/intro"
        original, _, _ = load_frames(source / "clip.frames")
        with tempfile.TemporaryDirectory(prefix="intro-resample-test-") as tmp:
            out = Path(tmp) / "clip"
            command = [sys.executable, str(ROOT / "game/tools/resample_intro.py"), str(source), "--output", str(out),
                       "--fps", "10", "--width", "224", "--height", "220"]
            result = subprocess.run(command, capture_output=True, text=True, check=True)
            report = json.loads(result.stdout)
            header, payload, offsets = load_frames(out / "clip.frames")
            self.assertEqual(header["duration"], original["duration"])
            self.assertEqual((header["width"], header["height"], header["fps"]), (224, 220, 10))
            self.assertEqual(len(offsets) - 1, math.ceil(original["duration"] * 10))
            self.assertEqual(offsets[-1], len(payload))
            self.assertEqual((out / "clip.wav").read_bytes(), (source / "clip.wav").read_bytes())
            self.assertEqual(report["frames_sha256"], hashlib.sha256((out / "clip.frames").read_bytes()).hexdigest())
            self.assertNotEqual(subprocess.run(command, capture_output=True).returncode, 0)

    def test_rejects_aspect_ratio_change(self):
        with tempfile.TemporaryDirectory(prefix="intro-resample-test-") as tmp:
            out = Path(tmp) / "clip"
            result = subprocess.run([sys.executable, str(ROOT / "game/tools/resample_intro.py"), str(ROOT / "game/adapter/intro"),
                                     "--output", str(out), "--fps", "10", "--width", "224", "--height", "219"], capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse(out.exists())


if __name__ == "__main__":
    unittest.main()
