"""Input rejection tests for the pinned NSP preparation path.

The actual artifact roundtrip is exercised by tools/build.py nsp-prepare.
"""
import tempfile
import unittest
from pathlib import Path
from prepare_nsp import prepare, restore_nso, build_builder


class PreparationGuards(unittest.TestCase):
    def test_unknown_native_rejected_before_loading_library(self):
        with self.assertRaisesRegex(ValueError, "Native NRO differs"):
            restore_nso(b"NRO0", "/nonexistent/liblz4")

    def test_version_cannot_escape_output_filename(self):
        with tempfile.TemporaryDirectory() as tmp:
            output = Path(tmp) / "out"
            for version in ("../game", "a/b", "a\n", "x" * 16, ""):
                with self.assertRaisesRegex(ValueError, "Invalid display version"):
                    prepare(Path("missing.nro"), output, version)
                self.assertFalse(output.exists())

    def test_existing_project_is_never_overwritten(self):
        with tempfile.TemporaryDirectory() as tmp:
            output = Path(tmp)
            sentinel = output / "existing.txt"
            sentinel.write_text("preserve")
            with self.assertRaisesRegex(ValueError, "new output directory"):
                prepare(Path("missing.nro"), output, "0.3.9-motion5")
            self.assertEqual(sentinel.read_text(), "preserve")

    def test_missing_cross_compiler_produces_no_output(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            output = root / "builder.nro"
            with self.assertRaisesRegex(ValueError, "Missing build tool"):
                build_builder(root / "project", root / "missing-toolchain", output)
            self.assertFalse(output.exists())
            self.assertFalse(output.with_suffix(".build.json").exists())


if __name__ == "__main__":
    unittest.main()
