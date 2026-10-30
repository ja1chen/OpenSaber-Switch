#!/usr/bin/env python3
"""Verify Mesa submodule export and patch isolation without downloading Mesa."""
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


class MesaPrepareTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='opensaber-mesa-source-test-')
        self.root = Path(self.tmp.name)
        native = self.root / 'native'
        mesa = native / 'mesa26'
        mesa.mkdir(parents=True)
        for name in ('workspace.py', 'source_checkout.py'):
            shutil.copy2(ROOT / 'native' / name, native / name)
        shutil.copy2(ROOT / 'native/mesa26/prepare_source.py', mesa)
        subprocess.run(['git', 'init', '-q', str(self.root)], check=True)
        source = self.root / 'third_party/mesa-switch'
        source.mkdir(parents=True)
        subprocess.run(['git', 'init', '-q', str(source)], check=True)
        (source / 'VERSION').write_text('26.2.4\n')
        (source / 'sample.txt').write_text('upstream\n')
        subprocess.run(['git', '-C', str(source), 'add', '.'], check=True)
        subprocess.run(['git', '-C', str(source), '-c', 'user.name=Fixture', '-c',
                        'user.email=fixture@example.invalid', 'commit', '-qm', 'fixture'], check=True)
        commit = subprocess.check_output(['git', '-C', str(source), 'rev-parse', 'HEAD'], text=True).strip()
        subprocess.run(['git', '-C', str(self.root), 'update-index', '--add', '--cacheinfo',
                        '160000,' + commit + ',third_party/mesa-switch'], check=True)
        patch = mesa / 'fixture.patch'
        patch.write_text('--- a/sample.txt\n+++ b/sample.txt\n@@ -1 +1 @@\n-upstream\n+patched\n')
        lock = {'commit': commit, 'mesa_version': '26.2.4',
                'patches': {patch.name: hashlib.sha256(patch.read_bytes()).hexdigest()}}
        (self.root / 'native/source-locks').mkdir()
        (self.root / 'native/source-locks/mesa-switch.json').write_text(json.dumps(lock))
        self.source = source
        self.output = self.root / 'build/intermediate/current/native/mesa-source'

    def tearDown(self):
        self.tmp.cleanup()

    def prepare(self):
        return subprocess.run([sys.executable, str(self.root / 'native/mesa26/prepare_source.py')],
                              capture_output=True, text=True)

    def test_patch_is_applied_only_to_workspace(self):
        result = self.prepare()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.output / 'sample.txt').read_text(), 'patched\n')
        self.assertEqual((self.source / 'sample.txt').read_text(), 'upstream\n')
        self.assertNotEqual(self.prepare().returncode, 0)

    def test_dirty_source_is_preserved_and_rejected(self):
        (self.source / 'sample.txt').write_text('local change\n')
        result = self.prepare()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('uncommitted changes', result.stderr + result.stdout)
        self.assertEqual((self.source / 'sample.txt').read_text(), 'local change\n')
        self.assertFalse(self.output.exists())


if __name__ == '__main__':
    unittest.main()
