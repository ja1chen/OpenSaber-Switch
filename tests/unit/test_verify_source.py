#!/usr/bin/env python3
"""Check source-manifest verification against disposable files."""
from pathlib import Path
import hashlib
import json
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[2] / 'tools/verify_source.py'


class SourceManifestTests(unittest.TestCase):
    def test_valid_mismatch_and_escaping_paths(self):
        with tempfile.TemporaryDirectory(prefix='opensaber-manifest-test-') as tmp:
            root = Path(tmp)
            (root / 'source.txt').write_text('source')
            manifest = root / 'manifest.json'
            def run(entries):
                manifest.write_text(json.dumps(entries))
                return subprocess.run([sys.executable, str(SCRIPT), str(manifest), '--root', str(root)],
                                      capture_output=True, text=True)
            valid = hashlib.sha256(b'source').hexdigest()
            self.assertEqual(run({'source.txt': valid}).returncode, 0)
            self.assertNotEqual(run({'source.txt': '0' * 64}).returncode, 0)
            self.assertNotEqual(run({'../outside': valid}).returncode, 0)


if __name__ == '__main__':
    unittest.main()
