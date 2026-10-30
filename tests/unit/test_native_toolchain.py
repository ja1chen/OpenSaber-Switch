#!/usr/bin/env python3
"""Exercise native toolchain identity checks with an isolated fake SDK."""
from pathlib import Path
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class NativeToolchainTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='opensaber-toolchain-test-')
        self.root = Path(self.temp.name)
        native = self.root / 'native'
        native.mkdir()
        shutil.copy2(ROOT / 'native/verify_toolchain.py', native)
        reference = json.loads((ROOT / 'native/toolchain-reference.json').read_text())
        libraries = self.root / 'sdk/portlibs/switch/lib'
        libraries.mkdir(parents=True)
        for name in reference['critical_library_sha256']:
            content = ('fixture:' + name).encode()
            (libraries / name).write_bytes(content)
            reference['critical_library_sha256'][name] = hashlib.sha256(content).hexdigest()
        (native / 'toolchain-reference.json').write_text(json.dumps(reference))
        compiler = self.root / 'sdk/devkitA64/bin/aarch64-none-elf-g++'
        compiler.parent.mkdir(parents=True)
        compiler.write_text('#!/bin/sh\nprintf "15.2.0\\n"\n')
        compiler.chmod(0o755)
        (self.root / 'SCons.py').write_text("__version__ = '4.10.1'\n")
        self.env = {**os.environ, 'DEVKITPRO': str(self.root / 'sdk'), 'PYTHONPATH': str(self.root)}

    def tearDown(self):
        self.temp.cleanup()

    def run_check(self):
        return subprocess.run([sys.executable, str(self.root / 'native/verify_toolchain.py')],
                              env=self.env, capture_output=True, text=True)

    def test_matching_toolchain_is_accepted(self):
        result = self.run_check()
        self.assertEqual(result.returncode, 0, result.stderr)
        report = json.loads(result.stdout)
        self.assertEqual(report['failures'], [])
        self.assertEqual(report['compiler'], '15.2.0')
        self.assertEqual(len(report['verified_portlibs']), 6)

    def test_changed_library_is_rejected(self):
        (self.root / 'sdk/portlibs/switch/lib/libEGL.a').write_bytes(b'changed')
        result = self.run_check()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Pinned portlib mismatch: libEGL.a', json.loads(result.stdout)['failures'])

    def test_wrong_compiler_is_rejected(self):
        compiler = self.root / 'sdk/devkitA64/bin/aarch64-none-elf-g++'
        compiler.write_text('#!/bin/sh\nprintf "0.0.0\\n"\n')
        result = self.run_check()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Unexpected compiler version: 0.0.0', json.loads(result.stdout)['failures'])


if __name__ == '__main__':
    unittest.main()
