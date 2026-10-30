#!/usr/bin/env python3
"""Exercise the staged-material gate in a disposable repository."""
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

SCRIPT = Path(__file__).resolve().parents[2] / 'tools/verify_staged_policy.py'


class StagedPolicyTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='opensaber-staged-test-')
        self.root = Path(self.tmp.name)
        subprocess.run(['git', 'init', '-q', str(self.root)], check=True)
        (self.root / 'tools').mkdir()
        shutil.copy2(SCRIPT, self.root / 'tools/verify_staged_policy.py')

    def tearDown(self):
        self.tmp.cleanup()

    def stage(self, name):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text('fixture')
        subprocess.run(['git', '-C', str(self.root), 'add', '--', name], check=True)

    def check(self):
        return subprocess.run([sys.executable, str(self.root / 'tools/verify_staged_policy.py')], capture_output=True, text=True)

    def test_permits_formal_source_and_fixture(self):
        self.stage('extensions/core/input.gd')
        self.stage('tests/fixtures/synthetic.png')
        self.assertEqual(self.check().returncode, 0)

    def test_rename_checks_old_and_new_names(self):
        sys.path.insert(0, str(SCRIPT.parent))
        try:
            import verify_staged_policy as policy
            paths = list(policy.changed_paths(b'R100\0evidence/raw.txt\0docs/renamed.txt\0'))
            self.assertEqual(paths, [(b'R100', 'evidence/raw.txt'), (b'R100', 'docs/renamed.txt')])
            self.assertTrue(policy.is_verification_material(paths[0][1]))
        finally:
            sys.path.pop(0)

    def test_removing_tracked_report_does_not_stage_its_content(self):
        sys.path.insert(0, str(SCRIPT.parent))
        try:
            import verify_staged_policy as policy
            self.assertEqual(policy.staged_violations(b'D\0evidence/old.log\0'), [])
        finally:
            sys.path.pop(0)

    def test_rejects_validation_log(self):
        self.stage('local records/run.log')
        result = self.check()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('local records/run.log', result.stderr)

    def test_rejects_evidence_and_result_paths(self):
        self.stage('other/evidence/data.txt')
        self.stage('tests/TEST-RESULTS.json')
        result = self.check()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('other/evidence/data.txt', result.stderr)
        self.assertIn('tests/TEST-RESULTS.json', result.stderr)


if __name__ == '__main__':
    unittest.main()
