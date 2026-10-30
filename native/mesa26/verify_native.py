#!/usr/bin/env python3
"""Audit actual native output, linked Mesa archives and loadable ELF/NRO bytes."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import struct
import sys

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'native'))
from workspace import require_current
p = argparse.ArgumentParser(description=__doc__)
p.add_argument('--return-dir', type=Path, required=True)
p.add_argument('--output', type=Path, required=True)
a = p.parse_args()
try:
    out = require_current(a.return_dir, 'Native return directory')
    a.output = require_current(a.output, 'Native verification output')
except ValueError as exc: raise SystemExit(str(exc))

def require(ok, message):
    if not ok:
        raise ValueError(message)

def sha(data):
    return hashlib.sha256(data).hexdigest()

elf = (out / 'godot.nx.template_release.arm64.elf').read_bytes()
nro = (out / 'native-program.nro').read_bytes()
require(elf[:6] == b'\x7fELF\x02\x01' and struct.unpack_from('<H', elf, 18)[0] == 183, 'Not AArch64 ELF64')
require(nro[0x10:0x14] == b'NRO0' and struct.unpack_from('<I', nro, 0x18)[0] == len(nro), 'Invalid pure NRO')
phoff = struct.unpack_from('<Q', elf, 32)[0]
phsize, phnum = struct.unpack_from('<HH', elf, 54)
loads = []
for i in range(phnum):
    kind, flags, offset, address, _, filesz, memsz, alignment = struct.unpack_from('<II6Q', elf, phoff + i * phsize)
    if kind == 1:
        loads.append((flags, offset, address, filesz))
require(len(loads) == 3, 'Expected three loadable segments')
loads.sort(key=lambda x: x[2])
base = loads[0][2]
segments = []
for i, (flags, offset, address, filesz) in enumerate(loads):
    start, size = struct.unpack_from('<II', nro, 0x20 + 8 * i)
    require(start == address - base and size >= filesz and start + size <= len(nro), 'NRO segment range mismatch')
    begin = 0x80 if i == 0 else 0
    require(elf[offset + begin:offset + filesz] == nro[start + begin:start + filesz], 'ELF/NRO segment bytes differ')
    if i == 0:
        require(elf[offset:offset + 0x10] == nro[:0x10], 'NRO entry bytes differ')
    require(not any(nro[start + filesz:start + size]), 'Nonzero segment padding')
    segments.append({'index': i, 'file_bytes': filesz, 'nro_bytes': size, 'match': True})
build_id = re.search(r'Build ID:\s*(\w+)', (out / 'readelf.txt').read_text()).group(1)
require(nro[0x40:0x40 + len(bytes.fromhex(build_id))] == bytes.fromhex(build_id), 'ELF/NRO build ID mismatch')
manifest = json.loads((out / 'MESA26-BUILD.json').read_text())
identity = manifest['build_id'].encode()
for marker in (b'NATIVE_STARTUP_FIX_1', b'gles.scene.default_shader.bind.skipped_unused', b'get_render_status', b'MESA26_NVC0_SO_HITS', identity):
    require(marker in elf and marker in nro, 'Missing build marker: ' + marker.decode())
require(b'gles.scene.default_shader.bind.begin\x00' not in nro, 'Unused eager bind remains')
flags = json.loads((out / 'scons-env.json').read_text())
linkmap = (out / 'godot-mesa26.map').read_text()
for name in manifest['link_archives']:
    require(flags['nx_mesa26_prefix'].rstrip('/') + '/' + name in linkmap, 'Missing SDK archive in link map: ' + name)
for name in ('libEGL.a', 'libGLESv2.a', 'libglapi.a', 'libdrm_nouveau.a'):
    require('/opt/devkitpro/portlibs/switch/lib/' + name not in linkmap, 'Linked old driver: ' + name)
modules = set(re.findall(r'#define MODULE_(\w+)_ENABLED', (out / 'modules_enabled.gen.h').read_text()))
baseline = {line for line in (ROOT / 'native/module-baseline.txt').read_text().splitlines() if line and not line.startswith('#')}
require(modules == baseline, 'Native module set changed')
required_modules = ('csg', 'noise', 'freetype', 'text_server_adv', 'gdscript', 'godot_physics_3d')
registered = (out / 'register_module_types.gen.cpp').read_text()
for module in required_modules:
    require(flags.get('module_' + module + '_enabled') is True, 'Required module disabled in SCons: ' + module)
    require('initialize_' + module + '_module' in registered, 'Required module not registered: ' + module)
for key, value in {'platform': 'nx', 'arch': 'arm64', 'target': 'template_release', 'production': True, 'optimize': 'size', 'lto': 'full', 'debug_symbols': False, 'rendering_device': False, 'opengl3': True}.items():
    require(flags[key] == value, 'Native option mismatch: ' + key)
require((out / 'OVERLAY-SHA256.json').read_bytes() == (ROOT / 'native/OVERLAY-SHA256.json').read_bytes(), 'Overlay identity changed after build')
report = {'candidate': 'engine-mesa26', 'mesa_version': manifest['mesa_version'], 'mesa_build_id': manifest['build_id'],
          'elf_build_id': build_id, 'native_modules': len(modules), 'module_set_matches_baseline': True, 'segments': segments,
          'program_sha256': sha(nro), 'elf_sha256': sha(elf), 'program_bytes': len(nro),
          'linked_new_sdk_only': True, 'failures': [], 'hardware_verified': False, 'performance_verified': False}
a.output.write_text(json.dumps(report, indent=2) + '\n')
print(json.dumps(report))
