#!/usr/bin/env python3
"""Publish the current locally verified NRO to the final artifact directory."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parent.parent
source = root / 'build/intermediate/current/OpenSaber.nro'
final = root / 'build/final'
target = final / 'OpenSaber.nro'

# Validate before touching the previous final artifact.
subprocess.run([sys.executable, str(root / 'tools/build.py'), 'inspect', str(source)], check=True)
with source.open('rb') as stream:
    expected = hashlib.file_digest(stream, 'sha256').hexdigest()
if final.is_symlink():
    raise SystemExit('Refusing symlinked final directory')
final.mkdir(parents=True, exist_ok=True)
temporary = None
try:
    with tempfile.NamedTemporaryFile(dir=final, prefix='.nro-', delete=False) as out:
        temporary = Path(out.name)
        with source.open('rb') as src:
            shutil.copyfileobj(src, out)
    with temporary.open('rb') as stream:
        if hashlib.file_digest(stream, 'sha256').hexdigest() != expected:
            raise RuntimeError('Final NRO copy does not match the verified source')
    temporary.chmod(0o644)
    os.replace(temporary, target)
    temporary = None
    for old in final.glob('*.nro'):
        if old != target:
            old.unlink()
    source.unlink()
finally:
    if temporary is not None:
        temporary.unlink(missing_ok=True)
print(f'Final NRO: {target}\nSHA-256: {expected}')
