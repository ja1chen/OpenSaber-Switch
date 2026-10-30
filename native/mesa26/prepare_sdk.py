#!/usr/bin/env python3
"""Audit/stage the native-only Mesa SDK, without changing devkitPro portlibs."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import sys

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from workspace import require_current
CURRENT = HERE.parent.parent / 'build/intermediate/current/native'

p = argparse.ArgumentParser(description=__doc__)
p.add_argument('--build', type=Path, default=CURRENT / 'mesa-build')
p.add_argument('--stage', type=Path, default=CURRENT / 'mesa-stage')
p.add_argument('--output', type=Path, default=CURRENT / 'mesa-sdk')
a = p.parse_args()
try:
    a.build = require_current(a.build, 'Mesa build')
    a.stage = require_current(a.stage, 'Mesa stage')
    a.output = require_current(a.output, 'Mesa SDK output')
except ValueError as exc: raise SystemExit(str(exc))
if a.output.exists():
    raise SystemExit('Refusing to overwrite SDK output')
options = {x['name']: x['value'] for x in json.loads((a.build / 'meson-info/intro-buildoptions.json').read_text())}
for key, value in {'gallium-drivers': ['nouveau'], 'vulkan-drivers': [], 'shader-cache': 'enabled', 'llvm': 'disabled', 'gles2': 'enabled'}.items():
    if options[key] != value:
        raise SystemExit('Unexpected Mesa option: ' + key)
identity = json.loads(a.build.with_name(a.build.name + '-identity.json').read_text())
if identity['build_id'][:10] not in (a.build / 'src/git_sha1.h').read_text():
    raise SystemExit('Compiled cache identity is missing')
prefix = a.stage / 'opt/devkitpro/portlibs/switch'
archives = ['lib' + x + '.a' for x in ('EGL', 'GLESv2', 'glapi', 'mesa_util_c11', 'blake3', 'mesa_util', 'mesa_util_simd', 'xmlconfig')]
for name in archives:
    if not (prefix / 'lib' / name).is_file():
        raise SystemExit('SDK archive missing: ' + name)
shutil.copytree(prefix / 'include', a.output / 'include')
(a.output / 'lib').mkdir()
for name in archives:
    shutil.copy2(prefix / 'lib' / name, a.output / 'lib' / name)
manifest = {'build_id': identity['build_id'], 'mesa_version': '26.2.4', 'backend': 'nvc0', 'shader_cache': True,
            'identity': identity, 'link_archives': ['lib/' + n for n in archives],
            'files': {str(f.relative_to(a.output)): hashlib.sha256(f.read_bytes()).hexdigest() for f in sorted(a.output.rglob('*')) if f.is_file()}}
(a.output / 'MESA26-BUILD.json').write_text(json.dumps(manifest, indent=2) + '\n')
print(json.dumps({'sdk_files': len(manifest['files']), 'build_id': identity['build_id'], 'failures': [], 'hardware_verified': False}))
