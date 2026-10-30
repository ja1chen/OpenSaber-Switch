#!/usr/bin/env python3
"""Check the pinned native compiler, SCons and critical devkitPro libraries."""
from pathlib import Path
import hashlib
import json
import os
import subprocess

HERE = Path(__file__).resolve().parent


def digest(path):
    with path.open('rb') as stream:
        return hashlib.file_digest(stream, 'sha256').hexdigest()


def check():
    devkit = Path(os.environ['DEVKITPRO'])
    expected = json.loads((HERE / 'toolchain-reference.json').read_text())
    verified = {}
    for name, sha in expected['critical_library_sha256'].items():
        path = devkit / 'portlibs/switch/lib' / name
        if not path.is_file() or digest(path) != sha:
            raise ValueError(f'Pinned portlib mismatch: {name}')
        verified[name] = sha
    version = subprocess.check_output([str(devkit / 'devkitA64/bin/aarch64-none-elf-g++'), '-dumpfullversion'], text=True).strip()
    if version != '15.2.0':
        raise ValueError(f'Unexpected compiler version: {version}')
    import SCons
    if SCons.__version__ != '4.10.1':
        raise ValueError(f'Unexpected SCons version: {SCons.__version__}')
    return {'compiler': version, 'scons': SCons.__version__, 'verified_portlibs': verified,
            'pinned_image_reference': 'sha256:' + expected['oci_manifest_sha256'],
            'note': 'Critical library/compiler check; image identity must also be established by the operator.',
            'failures': []}


def main():
    try:
        result = check()
    except (ValueError, OSError, KeyError, ImportError, subprocess.CalledProcessError) as exc:
        print(json.dumps({'failures': [str(exc)], 'hardware_verified': False}))
        raise SystemExit(1)
    print(json.dumps(result, indent=2))


if __name__ == '__main__':
    main()
