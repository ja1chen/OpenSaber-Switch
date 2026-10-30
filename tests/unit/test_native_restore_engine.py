#!/usr/bin/env python3
"""Exercise pinned submodule restoration without network or real engine artifacts."""
from pathlib import Path
import hashlib
import json
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]


class NativeRestoreTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='opensaber-native-restore-')
        self.base = Path(self.tmp.name)
        source = self.base / 'upstream'
        source.mkdir()
        subprocess.run(['git', 'init', '-q', str(source)], check=True)
        (source / '.gitattributes').write_text('*.txt text eol=crlf\n')
        (source / 'src').mkdir()
        (source / 'src/original.txt').write_text('upstream')
        (source / 'src/other.txt').write_text('other')
        (source / 'src/link').symlink_to('other.txt')
        subprocess.run(['git', '-C', str(source), 'add', '--', 'src', '.gitattributes'], check=True)
        tree = subprocess.check_output(['git', '-C', str(source), 'write-tree'], text=True).strip()
        oid = subprocess.check_output(['git', '-C', str(source), 'hash-object', 'src/original.txt'], text=True).strip()
        subprocess.run(['git', '-C', str(source), '-c', 'user.name=Fixture', '-c', 'user.email=fixture@example.invalid', 'commit', '-qm', 'fixture'], check=True)
        commit = subprocess.check_output(['git', '-C', str(source), 'rev-parse', 'HEAD'], text=True).strip()
        self.project = self.base / 'project'
        native = self.project / 'native'
        overlay = native / 'overlay/src'
        overlay.mkdir(parents=True)
        (self.project / 'third_party').mkdir()
        subprocess.run(['git', 'init', '-q', str(self.project)], check=True)
        shutil.copytree(source, self.project / 'third_party/godot-nx', symlinks=True)
        subprocess.run(['git', '-C', str(self.project), 'update-index', '--add', '--cacheinfo',
                        '160000,' + commit + ',third_party/godot-nx'], check=True)
        for name in ('restore_engine.py', 'verify_engine.py', 'workspace.py', 'source_checkout.py'):
            shutil.copy2(ROOT / 'native' / name, native / name)
        (overlay / 'original.txt').write_text('patch')
        (overlay / 'new.txt').write_text('added')
        (overlay / 'local-only.txt').write_text('ignored local file')
        files = ('src/original.txt', 'src/new.txt')
        manifest = {name: hashlib.sha256((native / 'overlay' / name).read_bytes()).hexdigest() for name in files}
        (native / 'OVERLAY-SHA256.json').write_text(json.dumps(manifest))
        lock = {'format_version': 1, 'commit': commit, 'tree': tree,
                'overlay_upstream': {'src/original.txt': {'mode': '100644', 'oid': oid}, 'src/new.txt': None}}
        (self.project / 'native/source-locks').mkdir()
        (self.project / 'native/source-locks/godot-nx.json').write_text(json.dumps(lock))

    def tearDown(self):
        self.tmp.cleanup()

    def restore(self, target):
        return subprocess.run([sys.executable, str(self.project / 'native/restore_engine.py'),
                               '--output', str(target)], capture_output=True, text=True)

    def test_verified_submodule_restores_tree_and_overlay(self):
        output = self.project / 'build/intermediate/current/native/engine'
        result = self.restore(output)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((output / 'src/original.txt').read_text(), 'patch')
        self.assertEqual((output / 'src/new.txt').read_text(), 'added')
        self.assertTrue((output / 'src/link').is_symlink())
        self.assertFalse((output / 'src/local-only.txt').exists())
        self.assertEqual((output / 'src/other.txt').read_bytes(), b'other')
        self.assertNotEqual(self.restore(output).returncode, 0)

    def test_output_outside_current_is_rejected_without_writing(self):
        output = self.project / 'native/engine'
        result = self.restore(output)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('must be inside', result.stderr + result.stdout)
        self.assertFalse(output.exists())

    def test_output_symlink_cannot_escape_current(self):
        current = self.project / 'build/intermediate/current'
        current.mkdir(parents=True)
        (current / 'escape').symlink_to(self.base, target_is_directory=True)
        output = current / 'escape' / 'engine'
        result = self.restore(output)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('must be inside', result.stderr + result.stdout)
        self.assertFalse((self.base / 'engine').exists())

    def test_modified_submodule_is_rejected_without_overwriting(self):
        source = self.project / 'third_party/godot-nx/src/other.txt'
        source.write_text('user edit')
        output = self.project / 'build/intermediate/current/native/engine'
        result = self.restore(output)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('uncommitted changes', result.stderr + result.stdout)
        self.assertEqual(source.read_text(), 'user edit')
        self.assertFalse(output.exists())
        self.assertFalse(output.with_name('engine-restore-staging').exists())

    def test_gitlink_mismatch_is_rejected(self):
        subprocess.run(['git', '-C', str(self.project), 'update-index', '--cacheinfo',
                        '160000,' + '1' * 40 + ',third_party/godot-nx'], check=True)
        output = self.project / 'build/intermediate/current/native/engine'
        result = self.restore(output)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('gitlink and source lock differ', result.stderr + result.stdout)
        self.assertFalse(output.exists())


if __name__ == '__main__':
    unittest.main()
