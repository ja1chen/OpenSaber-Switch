#!/usr/bin/env python3
"""Exercise reusable module-audit input and report guards without old artifacts."""
from pathlib import Path
import hashlib
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'tools'))
import audit_pck_modules as audit


class AuditGuardTests(unittest.TestCase):
    def setUp(self):
        self.pck = b'synthetic input'
        self.report = {'schema': 2, 'pck': {'sha256': hashlib.sha256(self.pck).hexdigest()},
                       'summary': {'blocked': False}, 'strict_packaged': True}

    def test_accepts_matching_unblocked_strict_report(self):
        audit.verify_report_bytes(self.pck, self.report, require_strict=True)

    def test_rejects_changed_pck(self):
        with self.assertRaisesRegex(ValueError, 'SHA256 differs'):
            audit.verify_report_bytes(self.pck + b'changed', self.report)

    def test_rejects_blocked_and_non_strict_report(self):
        self.report['summary']['blocked'] = True
        with self.assertRaisesRegex(ValueError, 'unblocked'):
            audit.verify_report_bytes(self.pck, self.report)
        self.report['summary']['blocked'] = False
        self.report['strict_packaged'] = False
        with self.assertRaisesRegex(ValueError, 'strict'):
            audit.verify_report_bytes(self.pck, self.report, require_strict=True)

    def test_reader_rejects_truncation(self):
        with self.assertRaisesRegex(ValueError, 'overrun'):
            audit.Reader(b'abc').u32()


if __name__ == '__main__':
    unittest.main()
