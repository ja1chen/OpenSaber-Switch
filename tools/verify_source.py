#!/usr/bin/env python3
"""Verify a supplied SHA-256 source manifest against a chosen local root."""
from pathlib import Path, PurePosixPath
import argparse
import hashlib
import json
import re

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('manifest', type=Path, help='JSON object mapping relative paths to SHA-256')
parser.add_argument('--root', type=Path, default=Path(__file__).resolve().parents[1])
args = parser.parse_args()
root = args.root.resolve()
manifest = json.loads(args.manifest.read_text())
if not isinstance(manifest, dict):
    raise SystemExit('Manifest must be an object mapping paths to SHA-256.')
errors = []
for name, wanted in manifest.items():
    if not isinstance(name, str) or not isinstance(wanted, str) or not re.fullmatch(r'[0-9a-f]{64}', wanted):
        errors.append('Invalid manifest entry')
        continue
    rel = PurePosixPath(name)
    if not name or rel.is_absolute() or '..' in rel.parts or str(rel) != name:
        errors.append(name + ': unsafe path')
        continue
    path = root.joinpath(*rel.parts)
    if path.is_symlink() or not path.is_file() or root not in path.resolve().parents:
        errors.append(name + ': missing, symlink, or outside root')
    elif hashlib.sha256(path.read_bytes()).hexdigest() != wanted:
        errors.append(name + ': hash mismatch')
print(json.dumps({'files': len(manifest), 'errors': errors, 'complete': not errors}, indent=2))
raise SystemExit(1 if errors else 0)
