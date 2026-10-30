#!/usr/bin/env python3
"""Rebuild game assets using the audited native program in the current workspace."""
import argparse
import hashlib
import json
import struct
import os
from pathlib import Path
import shutil
import subprocess
import sys

ROOT = Path(__file__).resolve().parent.parent
CURRENT = ROOT / 'build/intermediate/current'
FINAL = ROOT / 'build/final/OpenSaber.nro'
NATIVE = CURRENT / 'native/mesa-return'
PROGRAM = NATIVE / 'native-program.nro'
sys.path.insert(0, str(ROOT / 'apps/switch/packaging'))
import verify_nro as v


def run(*args):
    print('Running:', ' '.join(map(str, args)), flush=True)
    subprocess.run(list(map(str, args)), cwd=ROOT, check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('version', help='NRO display version (under 16 UTF-8 bytes)')
    parser.add_argument('--clean-game', action='store_true', help='remove existing game outputs and test logs, preserving the native workspace')
    parser.add_argument('--check', action='store_true', help='check prerequisites without deleting or building')
    parser.add_argument('--godot', default=os.environ.get('GODOT'))
    args = parser.parse_args()
    v.c_text(args.version, 16, 'version')
    godot = args.godot or str(ROOT / '.local-tools/godot-4.8-dev7/Godot.app/Contents/MacOS/Godot')
    if not Path(godot).is_file() or not os.access(godot, os.X_OK):
        parser.error('Set GODOT or --godot to the pinned editor executable')
    sys.path.insert(0, str(ROOT / 'tools'))
    from build import require_host, godot_env
    import tempfile
    with tempfile.TemporaryDirectory(prefix='saber-preflight-') as tmp:
        require_host(godot, godot_env(Path(tmp) / 'home'), False)
    run(sys.executable, ROOT / 'native/workspace.py', PROGRAM)
    if not PROGRAM.is_file() or PROGRAM.is_symlink():
        parser.error('Native program missing; run a full native build first')
    program = v.read_bounded(PROGRAM)
    digest = hashlib.sha256(program).hexdigest()
    report = json.loads((NATIVE / 'NATIVE-CHECK.json').read_text())
    if (len(program) < 0x80 or program[0x10:0x14] != b'NRO0' or
            struct.unpack_from('<I', program, 0x18)[0] != len(program) or
            report.get('failures') != [] or report.get('program_sha256') != digest or
            report.get('module_set_matches_baseline') is not True or
            report.get('linked_new_sdk_only') is not True):
        parser.error('Native program does not match the successful native audit')
    overlay = json.loads((NATIVE / 'OVERLAY-SHA256.json').read_text())
    if overlay != json.loads((ROOT / 'native/OVERLAY-SHA256.json').read_text()):
        parser.error('Native overlay manifest has changed; rebuild the engine')
    for name, expected in overlay.items():
        if hashlib.sha256((ROOT / 'native/overlay' / name).read_bytes()).hexdigest() != expected:
            parser.error('Native overlay changed; rebuild the engine: ' + name)
    identity = json.loads((NATIVE / 'MESA26-BUILD.json').read_text())['identity']
    if report.get('mesa_build_id') != identity.get('build_id'):
        parser.error('Mesa identity does not match the native audit')
    if identity['source'] != json.loads((ROOT / 'native/source-locks/mesa-switch.json').read_text()):
        parser.error('Mesa source lock changed; rebuild the engine')
    for name, expected in identity['recipe'].items():
        if hashlib.sha256((ROOT / 'native/mesa26' / name).read_bytes()).hexdigest() != expected:
            parser.error('Mesa recipe changed; rebuild the engine: ' + name)
    for name, expected in identity['source']['patches'].items():
        if hashlib.sha256((ROOT / 'native/mesa26' / name).read_bytes()).hexdigest() != expected:
            parser.error('Mesa patch changed; rebuild the engine: ' + name)
    print('Reusing audited intermediate native program SHA-256:', digest, flush=True)
    print('Check native source, build settings and required engine features: these checks do not establish complete compatibility.', flush=True)
    run(sys.executable, ROOT / 'tools/bootstrap.py')
    if args.check:
        print('Prerequisites passed; no files removed and no build started.')
        return
    outputs = [CURRENT / 'project', CURRENT / 'game.pck', CURRENT / 'OpenSaber.nro', CURRENT / 'test-logs']
    existing = [path for path in outputs if path.exists() or path.is_symlink()]
    if existing and not args.clean_game:
        parser.error('Game outputs exist; --clean-game removes only the generated game project, PCK, candidate NRO and test logs')
    for path in existing:
        if path.is_symlink():
            parser.error('Refusing to clean symlinked game output: ' + str(path))
    if existing:
        print('Removing prior generated game outputs and test logs; preserving native workspace and final NRO.', flush=True)
        for path in existing:
            if path.is_dir():
                shutil.rmtree(path)
            else:
                path.unlink()
    run(sys.executable, ROOT / 'tools/build.py', 'compose')
    run(sys.executable, ROOT / 'tools/build.py', 'export', '--godot', godot)
    run(sys.executable, ROOT / 'tools/build.py', 'test', '--godot', godot, '--pck', CURRENT / 'game.pck')
    candidate = CURRENT / 'OpenSaber.nro'
    run(sys.executable, ROOT / 'tools/build.py', 'assemble', '--program-nro', PROGRAM, '--pck', CURRENT / 'game.pck', '--output', candidate, '--version', args.version)
    parsed_new = v.parse_nro(v.read_bounded(candidate), require_pinned_program=False)
    if hashlib.sha256(parsed_new['program']).hexdigest() != digest:
        raise RuntimeError('Assembled program differs from the audited native program')
    run(sys.executable, ROOT / 'tools/build.py', 'inspect', candidate)
    run(sys.executable, ROOT / 'tools/promote_nro.py')
    print('Game build complete:', FINAL, flush=True)
    print('Switch hardware acceptance and deployment are separate steps.', flush=True)


if __name__ == '__main__':
    main()
