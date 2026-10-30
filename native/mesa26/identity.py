#!/usr/bin/env python3
"""Bind both cache layers to the pinned source, patches, build recipe and SDK ABI."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from workspace import require_current

def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

def identity():
    devkit = Path(os.environ['DEVKITPRO'])
    record = {'source': json.loads((HERE.parent.parent / 'native/source-locks/mesa-switch.json').read_text()),
              'recipe': {n: digest(HERE / n) for n in ('build_mesa.sh', 'switch_cross_file.txt', 'identity.py')},
              'compiler': subprocess.check_output([str(devkit / 'devkitA64/bin/aarch64-none-elf-g++'), '-dumpfullversion'], text=True).strip(),
              'abi': {n: digest(devkit / n) for n in ('libnx/lib/libnx.a', 'portlibs/switch/lib/libz.a', 'portlibs/switch/lib/libzstd.a', 'portlibs/switch/lib/libexpat.a')}}
    for name, sha in record['source']['patches'].items():
        if digest(HERE / name) != sha:
            raise ValueError('Patch hash mismatch: ' + name)
    record['build_id'] = hashlib.sha256(json.dumps(record, sort_keys=True).encode()).hexdigest()
    return record

if __name__ == '__main__':
    output = None
    if len(sys.argv) > 1:
        try: output = require_current(Path(sys.argv[1]), 'Mesa identity output')
        except ValueError as exc: raise SystemExit(str(exc))
    record = identity()
    if output is not None:
        output.write_text(json.dumps(record, indent=2) + '\n')
    print(record['build_id'])
