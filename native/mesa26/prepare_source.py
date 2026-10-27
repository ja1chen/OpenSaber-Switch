#!/usr/bin/env python3
"""Verify and extract the pinned Mesa archive, then apply only declared patches."""
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import subprocess
import tarfile

HERE = Path(__file__).resolve().parent
p = argparse.ArgumentParser(description=__doc__)
p.add_argument('--archive', type=Path, required=True)
p.add_argument('--output', type=Path, required=True)
a = p.parse_args()
m = json.loads((HERE / 'SOURCES.json').read_text())
if hashlib.sha256(a.archive.read_bytes()).hexdigest() != m['archive_sha256']:
    raise SystemExit('Mesa archive hash mismatch')
if a.output.exists():
    raise SystemExit('Refusing to overwrite source output')
for name, sha in m['patches'].items():
    if hashlib.sha256((HERE / name).read_bytes()).hexdigest() != sha:
        raise SystemExit('Patch hash mismatch: ' + name)
with tarfile.open(a.archive) as t:
    # The fixed archive has only ordinary files/directories. No links or devices.
    members = t.getmembers()
    for x in members:
        parts = PurePosixPath(x.name).parts
        if not parts or parts[0] != 'mesa-switch-' + m['commit'] or '..' in parts or not (x.isdir() or x.isfile()):
            raise SystemExit('Unexpected archive member: ' + x.name)
    a.output.mkdir(parents=True)
    for x in members:
        target = a.output.joinpath(*PurePosixPath(x.name).parts[1:])
        if x.isdir():
            target.mkdir(parents=True, exist_ok=True)
        else:
            target.parent.mkdir(parents=True, exist_ok=True)
            with t.extractfile(x) as src, target.open('xb') as dst:
                import shutil
                shutil.copyfileobj(src, dst)
            target.chmod(x.mode & 0o777)
for name in m['patches']:
    subprocess.run(['patch', '--batch', '--fuzz=0', '-p1', '-i', str((HERE / name).resolve())], cwd=a.output, check=True)
if (a.output / 'VERSION').read_text().strip() != m['mesa_version']:
    raise SystemExit('Unexpected Mesa version')
print(json.dumps({'mesa_version': m['mesa_version'], 'commit': m['commit'], 'failures': []}))
