#!/usr/bin/env python3
"""Check Switch app configuration on both supported Python parsing paths."""
from pathlib import Path
import shutil
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'tools'))
import app_config


class AppConfigTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='opensaber-app-config-')
        self.root = Path(self.tmp.name)
        target = self.root / 'apps/switch'
        target.mkdir(parents=True)
        for name in ('app.toml', 'overlay.json'):
            shutil.copy2(ROOT / 'apps/switch' / name, target / name)

    def tearDown(self):
        self.tmp.cleanup()

    def test_python_310_parser_matches_standard_library(self):
        expected = app_config.load_switch_app(self.root)
        with patch.object(app_config, 'tomllib', None):
            self.assertEqual(app_config.load_switch_app(self.root), expected)

    def test_rejects_unreviewed_platform(self):
        path = self.root / 'apps/switch/app.toml'
        path.write_text(path.read_text().replace('platform = "switch"', 'platform = "other"'))
        with self.assertRaises(ValueError):
            app_config.load_switch_app(self.root)

    def test_rejects_duplicate_keys_on_python_310(self):
        path = self.root / 'apps/switch/app.toml'
        path.write_text(path.read_text() + '\nid = "other"\n')
        with patch.object(app_config, 'tomllib', None):
            with self.assertRaises(ValueError):
                app_config.load_switch_app(self.root)


if __name__ == '__main__':
    unittest.main()
