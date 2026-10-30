#!/usr/bin/env python3
"""Restore the pinned Godot NX submodule with the verified canonical overlay."""
from pathlib import Path
import argparse
import hashlib
import json
import shutil
import subprocess
import sys

from source_checkout import export_submodule
from workspace import require_current

ROOT = Path(__file__).resolve().parent
CURRENT = ROOT.parent / 'build/intermediate/current/native'
source = json.loads((ROOT.parent / 'native/source-locks/godot-nx.json').read_text())
if source.get('format_version') != 1:
    raise SystemExit('Unsupported Godot NX source lock')
p = argparse.ArgumentParser(description=__doc__)
p.add_argument('--output', type=Path, default=CURRENT / 'engine')
a = p.parse_args()
try:
    out = require_current(a.output, 'Engine output')
    if a.output.is_symlink() or out.exists():
        raise ValueError('Refusing to overwrite existing engine/')
    manifest = json.loads((ROOT / 'OVERLAY-SHA256.json').read_text())
    for name, expected in manifest.items():
        if hashlib.sha256((ROOT / 'overlay' / name).read_bytes()).hexdigest() != expected:
            raise ValueError('Overlay hash mismatch: ' + name)
    out.parent.mkdir(parents=True, exist_ok=True)
    staging = out.with_name(out.name + '-restore-staging')
    staging.mkdir(exist_ok=False)
    try:
        export_submodule('godot-nx', source['commit'], staging)
        for name in manifest:
            target = staging / name
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(ROOT / 'overlay' / name, target)
        subprocess.run([sys.executable, str(ROOT / 'verify_engine.py'), '--engine', str(staging)], check=True)
        staging.rename(out)
    except BaseException:
        shutil.rmtree(staging)
        raise
except (ValueError, OSError, subprocess.CalledProcessError) as exc:
    raise SystemExit(str(exc))
print('Restored pinned engine and verified canonical overlay. No build executed.')
