#!/usr/bin/env python3
"""Integration checks for the pinned upstream exporter; uses a disposable Git fixture."""
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
import sys
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
import verify_dependencies as upstream_source


def run(*args):
    return subprocess.run(args, check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)


class UpstreamExportTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory(prefix='opensaber-source-test-')
        cls.root = Path(cls.tmp.name)
        cls.fixture = cls.root / 'repo'
        cls.fixture.mkdir()
        run('git', 'init', '-q', str(cls.fixture))
        cls.module = cls.fixture / 'third_party/opensaber'
        cls.module.parent.mkdir()
        original = upstream_source.REPO / 'third_party/opensaber'
        run('git', 'clone', '-q', '--shared', '--no-checkout', str(original), str(cls.module))
        cls.profile = json.loads(upstream_source.PROFILE.read_text())
        pin = cls.profile['expected_upstream_commit']
        run('git', '-C', str(cls.module), 'checkout', '-q', '--detach', pin)
        (cls.fixture / '.gitmodules').write_text(
            '[submodule "opensaber"]\n\tpath = third_party/opensaber\n'
            '\turl = ' + cls.profile['upstream_url'] + '\n')
        run('git', '-C', str(cls.fixture), 'update-index', '--add', '--cacheinfo',
            f'160000,{pin},third_party/opensaber')

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def setUp(self):
        self.work = tempfile.TemporaryDirectory(dir=self.root)
        self.path = Path(self.work.name)
        self.profile_path = self.path / 'selection.json'
        self.profile_path.write_text(json.dumps(self.profile))
        (self.path / 'profile.json').write_text((upstream_source.PROFILE.parent / 'profile.json').read_text())
        self.repo_patch = patch.object(upstream_source, 'REPO', self.fixture)
        self.profile_patch = patch.object(upstream_source, 'PROFILE', self.profile_path)
        self.repo_patch.start()
        self.profile_patch.start()

    def tearDown(self):
        self.profile_patch.stop()
        self.repo_patch.stop()
        self.work.cleanup()

    def test_exports_only_selected_git_objects(self):
        ignored = self.module / '.DS_Store'
        ignored.write_text('local cache')
        try:
            output = self.path / 'out'
            upstream_source.export(output)
            self.assertEqual({p.relative_to(output).as_posix() for p in output.rglob('*') if p.is_file()},
                             {i['path'] for i in self.profile['files']})
            self.assertFalse((output / '.DS_Store').exists())
        finally:
            ignored.unlink()

    def test_untracked_file_fails_closed(self):
        marker = self.module / 'untracked-test-marker'
        marker.write_text('test')
        try:
            with self.assertRaisesRegex(ValueError, 'untracked changes'):
                upstream_source.export(self.path / 'out')
        finally:
            marker.unlink()

    def test_missing_fixture_gitlink_fails_closed(self):
        rel = 'third_party/opensaber'
        pin = self.profile['expected_upstream_commit']
        run('git', '-C', str(self.fixture), 'update-index', '--force-remove', '--', rel)
        try:
            with self.assertRaisesRegex(ValueError, 'gitlink'):
                upstream_source.export(self.path / 'out')
        finally:
            run('git', '-C', str(self.fixture), 'update-index', '--add', '--cacheinfo',
                f'160000,{pin},{rel}')

    def test_wrong_pin_fails_closed(self):
        data = dict(self.profile, expected_upstream_commit='0' * 40)
        self.profile_path.write_text(json.dumps(data))
        with self.assertRaisesRegex(ValueError, 'gitlink'):
            upstream_source.export(self.path / 'out')

    def test_hash_mismatch_fails_closed(self):
        data = json.loads(json.dumps(self.profile))
        data['files'][0]['sha256'] = '0' * 64
        self.profile_path.write_text(json.dumps(data))
        with self.assertRaisesRegex(ValueError, 'hash mismatch'):
            upstream_source.export(self.path / 'out')

    def test_release_rejects_uncommitted_inputs(self):
        pin = self.profile['expected_upstream_commit']
        entry = f'160000 commit {pin}\tthird_party/opensaber'.encode() + b'\0'
        with patch.object(upstream_source, 'git', side_effect=[entry, b' M tools/compose.py\0']):
            with self.assertRaisesRegex(ValueError, 'uncommitted changes'):
                upstream_source.verify_release()

    def test_unsafe_path_fails_closed(self):
        data = json.loads(json.dumps(self.profile))
        data['files'][0]['path'] = '../escape'
        self.profile_path.write_text(json.dumps(data))
        with self.assertRaisesRegex(ValueError, 'Unsafe'):
            upstream_source.export(self.path / 'out')


if __name__ == '__main__':
    unittest.main()
