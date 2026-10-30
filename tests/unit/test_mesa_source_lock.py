#!/usr/bin/env python3
"""Verify Mesa build identity uses the reviewed third-party source lock."""
from pathlib import Path
import hashlib
import json
import os
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class MesaLockTests(unittest.TestCase):
    def test_identity_uses_source_lock_with_isolated_sdk_fixture(self):
        current = ROOT / 'build/intermediate/current'
        current.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(prefix='test-mesa-lock-', dir=current) as tmp:
            root = Path(tmp)
            compiler = root / 'devkitA64/bin/aarch64-none-elf-g++'
            compiler.parent.mkdir(parents=True)
            compiler.write_text('#!/bin/sh\nprintf "fixture-compiler\\n"\n')
            compiler.chmod(0o755)
            for name in ('libnx/lib/libnx.a', 'portlibs/switch/lib/libz.a',
                         'portlibs/switch/lib/libzstd.a', 'portlibs/switch/lib/libexpat.a'):
                p = root / name
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_bytes(b'fixture')
            output = root / 'identity.json'
            env = {**os.environ, 'DEVKITPRO': str(root)}
            result = subprocess.run([sys.executable, str(ROOT / 'native/mesa26/identity.py'), str(output)],
                                    env=env, capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            record = json.loads(output.read_text())
            self.assertEqual(record['source'], json.loads((ROOT / 'native/source-locks/mesa-switch.json').read_text()))
            self.assertEqual(record['compiler'], 'fixture-compiler')
            actual = record.pop('build_id')
            expected = hashlib.sha256(json.dumps(record, sort_keys=True).encode()).hexdigest()
            self.assertEqual(actual, expected)
            self.assertEqual(result.stdout.strip(), expected)


if __name__ == '__main__':
    unittest.main()
