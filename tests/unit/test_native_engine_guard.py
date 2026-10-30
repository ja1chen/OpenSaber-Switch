#!/usr/bin/env python3
"""Verify an upstream Git tree plus overlay using a disposable source fixture."""
from pathlib import Path
import hashlib
import json
import shutil
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'native'))
import verify_engine


class EngineGuardTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='opensaber-engine-guard-')
        base = Path(self.tmp.name)
        source = base / 'upstream'
        source.mkdir()
        subprocess.run(['git', 'init', '-q', str(source)], check=True)
        (source / 'src').mkdir()
        (source / 'src/original.gd').write_text('upstream')
        (source / 'src/other.gd').write_text('other')
        (source / 'notes.txt').write_text('documentation')
        subprocess.run(['git', '-C', str(source), 'add', '--', 'src', 'notes.txt'], check=True)
        tree = subprocess.check_output(['git', '-C', str(source), 'write-tree'], text=True).strip()
        oid = subprocess.check_output(['git', '-C', str(source), 'hash-object', 'src/original.gd'], text=True).strip()
        self.engine = base / 'engine'
        shutil.copytree(source, self.engine, ignore=shutil.ignore_patterns('.git'))
        self.overlay = base / 'overlay'
        (self.overlay / 'src').mkdir(parents=True)
        (self.overlay / 'src/original.gd').write_text('project patch')
        (self.overlay / 'src/added.gd').write_text('project added')
        shutil.copy2(self.overlay / 'src/original.gd', self.engine / 'src/original.gd')
        shutil.copy2(self.overlay / 'src/added.gd', self.engine / 'src/added.gd')
        self.manifest = base / 'overlay.json'
        self.manifest.write_text(json.dumps({name: hashlib.sha256((self.overlay / name).read_bytes()).hexdigest()
                                             for name in ('src/original.gd', 'src/added.gd')}))
        self.lock = base / 'source.json'
        self.lock.write_text(json.dumps({'format_version': 1, 'tree': tree, 'overlay_upstream': {
            'src/original.gd': {'mode': '100644', 'oid': oid}, 'src/added.gd': None}}))

    def tearDown(self):
        self.tmp.cleanup()

    def check(self):
        return verify_engine.verify(self.engine, self.overlay, self.manifest, self.lock)

    def test_pinned_tree_and_overlay(self):
        (self.engine / '.DS_Store').write_text('local metadata')
        self.assertEqual(self.check(), 2)

    def test_rejects_changed_upstream_file(self):
        (self.engine / 'src/other.gd').write_text('changed')
        with self.assertRaisesRegex(ValueError, 'source tree differs'):
            self.check()

    def test_rejects_changed_overlay(self):
        (self.engine / 'src/original.gd').write_text('changed')
        with self.assertRaisesRegex(ValueError, 'Overlay mismatch'):
            self.check()

    def test_rejects_unexpected_file(self):
        (self.engine / 'extra.txt').write_text('extra')
        with self.assertRaisesRegex(ValueError, 'source tree differs'):
            self.check()

    def test_rejects_missing_overlay(self):
        (self.engine / 'src/added.gd').unlink()
        with self.assertRaisesRegex(ValueError, 'Overlay mismatch'):
            self.check()


if __name__ == '__main__':
    unittest.main()
