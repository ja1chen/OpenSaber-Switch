#!/usr/bin/env python3
"""Export the pinned Mesa submodule and apply only declared project patches."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from source_checkout import export_submodule
from workspace import require_current

CURRENT = HERE.parent.parent / 'build/intermediate/current/native'
p = argparse.ArgumentParser(description=__doc__)
p.add_argument('--output', type=Path, default=CURRENT / 'mesa-source')
a = p.parse_args()
try:
    out = require_current(a.output, 'Mesa source output')
    if a.output.is_symlink() or out.exists():
        raise ValueError('Refusing to overwrite source output')
    lock = json.loads((HERE.parent.parent / 'native/source-locks/mesa-switch.json').read_text())
    for name, sha in lock['patches'].items():
        if hashlib.sha256((HERE / name).read_bytes()).hexdigest() != sha:
            raise ValueError('Patch hash mismatch: ' + name)
    out.parent.mkdir(parents=True, exist_ok=True)
    staging = out.with_name(out.name + '-restore-staging')
    staging.mkdir(exist_ok=False)
    try:
        export_submodule('mesa-switch', lock['commit'], staging)
        for name in lock['patches']:
            subprocess.run(['patch', '--batch', '--fuzz=0', '-p1', '-i', str((HERE / name).resolve())], cwd=staging, check=True)
        if (staging / 'VERSION').read_text().strip() != lock['mesa_version']:
            raise ValueError('Unexpected Mesa version')
        staging.rename(out)
    except BaseException:
        shutil.rmtree(staging)
        raise
except (ValueError, OSError, subprocess.CalledProcessError) as exc:
    raise SystemExit(str(exc))
print(json.dumps({'mesa_version': lock['mesa_version'], 'commit': lock['commit'], 'failures': []}))
