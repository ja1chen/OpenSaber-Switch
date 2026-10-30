#!/usr/bin/env python3
"""Read-only Godot 4.8 PCK/native-module preflight; never executes Godot or project code.

Reads actual PCK bytes, checks MD5s, decompresses RSCC with the installed system
libzstd, parses resource headers/internal types, and conservatively matches native
class identifiers in scene string tables and GDScript. Reachability is a static
dependency classification, NOT proof that a node was instantiated or rendered.
Exit 2: reachable disabled module, unknown resource type or missing literal resource
(or any such packaged gap with --strict-packaged).
Exit 1: parser/input failure. Exit 0: no relevant disabled-module finding.
"""
if not __debug__:
    raise SystemExit("Release verification requires Python without -O or PYTHONOPTIMIZE")

import argparse
import collections
import ctypes
import ctypes.util
import hashlib
import json
from pathlib import Path
import re
import struct
import sys


def sha(data):
    return hashlib.sha256(data).hexdigest()


class Reader:
    def __init__(self, data, offset=0):
        self.data, self.pos = data, offset

    def take(self, n):
        if n < 0 or self.pos + n > len(self.data):
            raise ValueError("Input overrun at %d, size %d" % (self.pos, n))
        b = self.data[self.pos:self.pos+n]
        self.pos += n
        return b

    def u32(self):
        return struct.unpack('<I', self.take(4))[0]

    def u64(self):
        return struct.unpack('<Q', self.take(8))[0]

    def string(self):
        return self.take(self.u32()).rstrip(b'\0').decode('utf-8')


def load_pck(path):
    raw = path.read_bytes()
    if raw[:4] != b'GDPC':
        raise ValueError("Not a standalone PCK")
    fmt, major, minor, patch, flags = struct.unpack_from('<5I', raw, 4)
    if fmt not in (3, 4) or (major, minor) != (4, 8) or flags != 2:
        raise ValueError("Only unencrypted Godot 4.8 standalone PCK v3/v4 is reviewed")
    base, directory = struct.unpack_from('<QQ', raw, 24)
    r = Reader(raw, directory)
    files = {}
    for _ in range(r.u32()):
        name = r.string()
        offset, size, digest, fflags = struct.unpack('<QQ16sI', r.take(36))
        if fflags or name in files or base + offset + size > directory:
            raise ValueError("Unsupported or invalid PCK entry: " + name)
        body = raw[base+offset:base+offset+size]
        if hashlib.md5(body).digest() != digest:
            raise ValueError("PCK MD5 mismatch: " + name)
        files[name] = body
    return files, {'path': str(path), 'sha256': sha(raw), 'files': len(files),
                   'format': fmt, 'engine_version': [major, minor, patch]}


def decompress_resource(raw):
    if raw[:4] != b'RSCC':
        return raw, 4
    mode, block, total = struct.unpack_from('<III', raw, 4)
    if mode != 2 or not 0 < block <= 16*1024*1024 or total > 256*1024*1024:
        raise ValueError("Unreviewed RSCC compression/layout")
    count = total // block + 1
    sizes = struct.unpack_from('<' + 'I'*count, raw, 16)
    pos = 16 + 4*count
    libname = ctypes.util.find_library('zstd')
    if not libname:
        raise ValueError("Installed system libzstd is unavailable")
    lib = ctypes.CDLL(libname)
    lib.ZSTD_decompress.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_void_p, ctypes.c_size_t]
    lib.ZSTD_decompress.restype = ctypes.c_size_t
    lib.ZSTD_isError.argtypes = [ctypes.c_size_t]
    lib.ZSTD_isError.restype = ctypes.c_uint
    blocks = []
    for size in sizes:
        dst = ctypes.create_string_buffer(block)
        src = raw[pos:pos+size]
        n = lib.ZSTD_decompress(dst, block, src, len(src))
        if lib.ZSTD_isError(n):
            raise ValueError("RSCC ZSTD decompression failed")
        blocks.append(dst.raw[:n])
        pos += size
    data = b''.join(blocks)
    if len(data) != total:
        raise ValueError("RSCC decompressed length mismatch")
    return data, 0


def parse_resource(raw):
    data, start = decompress_resource(raw)
    r = Reader(data, start)
    endian, real64, major, minor, fmt = [r.u32() for _ in range(5)]
    if endian or major > 4 or fmt > 6:
        raise ValueError("Unreviewed binary resource format")
    types = {r.string()}
    r.u64()
    flags = r.u32()
    r.u64()
    if flags & 8:
        r.string()
    r.take(11*4)
    strings = [r.string() for _ in range(r.u32())]
    external = []
    for _ in range(r.u32()):
        typ, path = r.string(), r.string()
        external.append(path)
        if flags & 2:
            r.u64()
    internal = [(r.string(), r.u64()) for _ in range(r.u32())]
    for _, offset in internal:
        types.add(Reader(data, offset).string())
    return data, types, strings, external


def project_settings(raw):
    if raw[:4] != b'ECFG':
        raise ValueError("project.binary is not ECFG")
    r, out = Reader(raw, 4), {}
    for _ in range(r.u32()):
        key = r.string()
        value = Reader(r.take(r.u32()))
        typ = value.u32() & 0xffff
        if typ in (4, 21):
            out[key] = value.string()
        elif typ == 1:
            out[key] = bool(value.u32())
    return out


def native_class_map(engine):
    result = collections.defaultdict(list)
    aliases = {}
    patterns = [r'\bGDCLASS\s*\(\s*(\w+)\s*,',
                r'\bGDREGISTER_(?:ABSTRACT_|VIRTUAL_|INTERNAL_)?CLASS\s*\(\s*(\w+)',
                r'ClassDB::register_(?:abstract_|internal_|virtual_)?class\s*<\s*(\w+)']
    for root in ['core', 'scene', 'servers', 'modules']:
        for f in (engine/root).rglob('*'):
            if f.suffix not in ('.h', '.cpp') or any(p in f.parts for p in ('thirdparty', 'editor', 'tests')):
                continue
            rel = f.relative_to(engine)
            module = rel.parts[1] if rel.parts[0] == 'modules' else 'builtin'
            text = f.read_text(errors='replace')
            for m in re.finditer(r'ClassDB::add_compatibility_class\("(\w+)",\s*"(\w+)"\)', text):
                aliases[m.group(1)] = {'class': m.group(2), 'source': str(rel),
                                       'line': text.count('\n', 0, m.start())+1}
            for pattern in patterns:
                for m in re.finditer(pattern, text):
                    if m.group(1) in ('m_class', 'T', 'm_type'):
                        continue
                    item = {'module': module, 'source': str(rel),
                            'line': text.count('\n', 0, m.start())+1}
                    if item not in result[m.group(1)]:
                        result[m.group(1)].append(item)
    for old, alias in aliases.items():
        if old not in result and alias['class'] in result:
            result[old] = result[alias['class']]
    return result, aliases


def audit(args):
    files, identity = load_pck(args.pck)
    envraw = args.scons_env.read_bytes()
    env = json.loads(envraw)
    classes, aliases = native_class_map(args.engine)
    registry_raw = args.module_registration.read_bytes()
    registry_text = registry_raw.decode('utf-8')
    module_calls = {}
    for m in re.finditer(r'#ifdef MODULE_(\w+)_ENABLED\s+initialize_(\w+)_module\(p_level\);', registry_text):
        if m.group(1).lower() != m.group(2):
            raise ValueError('Unreviewed generated module registration guard')
        module_calls[m.group(2)] = registry_text.count('\n', 0, m.start())+1
    effective_modules = None
    header_identity = None
    if args.modules_header:
        header_raw = args.modules_header.read_bytes()
        effective_modules = {m.lower() for m in re.findall(rb'^#define MODULE_(\w+)_ENABLED\b', header_raw, re.M)}
        effective_modules = {m.decode() for m in effective_modules}
        header_identity = {'path': str(args.modules_header), 'sha256': sha(header_raw)}

    def module_state(module):
        if module == 'builtin':
            return {'name': module, 'enabled': True, 'basis': 'core_scene_servers'}
        requested = bool(env.get('module_'+module+'_enabled', False))
        call_exists = module in module_calls
        effective = module in effective_modules if effective_modules is not None else None
        return {'name': module,
                'enabled': requested and call_exists and effective is not False,
                'requested_scons': requested, 'generated_registration_exists': call_exists,
                'generated_registration_line': module_calls.get(module),
                'effective_macro_present': effective,
                'basis': 'scons_plus_generated_macro_and_registry' if effective_modules is not None else 'scons_plus_guarded_registry_no_frozen_macro_header'}
    settings = project_settings(files['project.binary'])
    graph = collections.defaultdict(list)
    refs = collections.defaultdict(dict)
    unresolved = []
    unknown_binary_types = []
    script_classes = {}
    for name, raw in files.items():
        if name.endswith('.gd'):
            m = re.search(r'^class_name\s+(\w+)', raw.decode('utf-8'), re.M)
            if m:
                script_classes[m.group(1)] = name

    def targets(path):
        if not path.startswith('res://'):
            return []
        n = path[6:]
        if n in files:
            return [n]
        if n+'.remap' in files:
            return [n+'.remap']
        if n+'.import' in files:
            return [n+'.import']
        if n.endswith('/'):
            return [f for f in files if f.startswith(n)]
        return []

    def edge(name, path, phase, reason):
        found = targets(path)
        if not found and path.startswith('res://'):
            unresolved.append({'from': name, 'path': path, 'reason': reason})
        for dest in found:
            graph[name].append({'to': dest, 'phase': phase, 'reason': reason})

    def class_ref(name, cls, kind):
        if cls in classes:
            refs[name].setdefault(cls, set()).add(kind)

    counts = collections.Counter()
    for name, raw in files.items():
        if name.endswith(('.res', '.scn', '.fontdata', '.oggvorbisstr')) and raw[:4] not in (b'RSRC', b'RSCC'):
            raise ValueError('Unrecognized binary resource signature: '+name)
        if raw[:4] in (b'RSRC', b'RSCC'):
            data, types, strings, external = parse_resource(raw)
            counts[raw[:4].decode()] += 1
            for cls in types:
                class_ref(name, cls, 'binary_resource_type')
                if cls not in classes:
                    unknown_binary_types.append({'file': name, 'class': cls})
            for value in strings:
                class_ref(name, value, 'scene_or_resource_string_table')
            for path in external:
                edge(name, path, 'load', 'binary_external_resource')
            # Native types can be Variant StringNames within PackedScene._bundled.
            for tok in set(re.findall(rb'\b[A-Z][A-Za-z0-9_]*\b', data)):
                class_ref(name, tok.decode(), 'binary_native_identifier')
        elif name.endswith('.gd'):
            text = raw.decode('utf-8')
            # Comments are excluded; literal resource references remain conservative.
            code = '\n'.join(line.split('#', 1)[0] for line in text.splitlines())
            for cls in set(re.findall(r'\b[A-Z][A-Za-z0-9_]*\b', code)):
                class_ref(name, cls, 'gdscript_native_identifier')
                if cls in script_classes and script_classes[cls] != name:
                    graph[name].append({'to': script_classes[cls], 'phase': 'load',
                                        'reason': 'gdscript_class_dependency_conservative'})
            for line in code.splitlines():
                for m in re.finditer(r'(?:(preload|load)\s*\(\s*)?["\'](res://[^"\']+)["\']', line):
                    eager = m.group(1) == 'preload' or (m.group(1) == 'load' and not line[:1].isspace())
                    edge(name, m.group(2), 'load' if eager else 'deferred',
                         'gdscript_'+(m.group(1) or 'resource_literal'))
        elif name.endswith(('.import', '.remap', '.tres', '.tscn', '.material', '.theme')):
            text = raw.decode('utf-8')
            for cls in re.findall(r'type="(\w+)"', text):
                class_ref(name, cls, 'text_resource_type')
            for path in re.findall(r'["\'](res://[^"\']+)["\']', text):
                edge(name, path, 'load', 'text_resource_or_remap')

    root_paths = [v.lstrip('*') for k, v in settings.items()
                  if isinstance(v, str) and (k == 'application/run/main_scene' or k.startswith('autoload/'))]
    # Configured bootstrap resources, unlike the disabled OpenXR default action map.
    for key in ['application/boot_splash/image', 'application/config/icon',
                'audio/buses/default_bus_layout', 'rendering/environment/defaults/default_environment']:
        if isinstance(settings.get(key), str):
            root_paths.append(settings[key])
    # Missing main scenes/autoloads must not disappear merely because there is no
    # target to seed. Model configured paths as real edges from project.binary.
    for path in root_paths:
        edge('project.binary', path, 'load', 'project_bootstrap_resource')
    roots = ['project.binary']

    def closure(include_deferred):
        seen, queue = set(roots), collections.deque(roots)
        while queue:
            for e in graph[queue.popleft()]:
                if not include_deferred and e['phase'] != 'load':
                    continue
                if e['to'] not in seen:
                    seen.add(e['to'])
                    queue.append(e['to'])
        return seen

    eager, reachable = closure(False), closure(True)
    rows = []
    for name, clrefs in sorted(refs.items()):
        phase = ('main_scene_load_dependency' if name in eager else
                 'deferred_or_conditional_reference' if name in reachable else
                 'packaged_only_no_static_root_path')
        for cls, kinds in sorted(clrefs.items()):
            modules = sorted({x['module'] for x in classes[cls]})
            # A builtin registration wins over incidental module references.
            if 'builtin' in modules:
                modules = ['builtin']
            module_rows = [module_state(m) for m in modules]
            rows.append({'class': cls, 'canonical_class': aliases.get(cls, {}).get('class', cls),
                         'compatibility_alias': aliases.get(cls),
                         'file': name, 'phase': phase, 'evidence_kinds': sorted(kinds),
                         'modules': module_rows, 'engine_sources': classes[cls]})
    disabled = [x for x in rows if not any(m['enabled'] for m in x['modules'])]
    required = [x for x in disabled if x['phase'] != 'packaged_only_no_static_root_path']
    for x in unresolved + unknown_binary_types:
        name = x.get('from', x.get('file'))
        x['phase'] = ('main_scene_load_dependency' if name in eager else
                      'deferred_or_conditional_reference' if name in reachable else
                      'packaged_only_no_static_root_path')
    unknown_reachable = [x for x in unknown_binary_types if x['phase'] != 'packaged_only_no_static_root_path']
    unresolved_reachable = [x for x in unresolved if x['phase'] != 'packaged_only_no_static_root_path']
    supplemental = []
    if any(x['class'] == 'FontFile' for x in rows):
        supplemental.append({'feature': 'FontFile rasterization/text shaping',
                             'modules': {m: bool(env.get('module_'+m+'_enabled', False)) for m in ['freetype', 'text_server_adv', 'text_server_fb', 'msdfgen']},
                             'note': 'At least one TextServer plus FreeType is relevant; msdfgen is only required for MSDF font mode, not ordinary font rasterization.'})
    result = {'schema': 2, 'pck': identity, 'strict_packaged': args.strict_packaged,
              'native_configuration': {'path': str(args.scons_env), 'sha256': sha(envraw)},
              'generated_module_registration': {'path': str(args.module_registration), 'sha256': sha(registry_raw)},
              'generated_modules_header': header_identity,
              'engine_source': str(args.engine), 'binary_resources_parsed': dict(counts),
              'project_roots_from_actual_project_binary': root_paths,
              'project_flags': {k: settings[k] for k in settings if k.startswith('xr/') or k.startswith('rendering/renderer/')},
              'summary': {'native_classes': len({x['class'] for x in rows}), 'class_file_pairs': len(rows),
                          'disabled_modules': sorted({m['name'] for x in disabled for m in x['modules']}),
                          'reachable_disabled_modules': sorted({m['name'] for x in required for m in x['modules']}),
                          'unknown_binary_resource_types': len(unknown_binary_types),
                          'reachable_unknown_binary_resource_types': len(unknown_reachable),
                          'unresolved_literal_resources': len(unresolved),
                          'reachable_unresolved_literal_resources': len(unresolved_reachable),
                          'blocked': bool(required or unknown_reachable or unresolved_reachable or
                                          (args.strict_packaged and (disabled or unknown_binary_types or unresolved)))},
              'reachable_missing_classes': required,
              'isolated_missing_classes': [x for x in disabled if x not in required],
              'all_class_references': rows, 'supplemental_feature_checks': supplemental,
              'unknown_binary_resource_types': unknown_binary_types,
              'resource_graph': dict(graph), 'unresolved_literal_resources': unresolved,
              'limits': ['Static dependency closure is conservative and is not a proof of instantiation, first-frame execution or hardware correctness.',
                         'Arbitrary constructed paths, downloaded/user resources and dynamic ClassDB calls cannot be exhaustively resolved.',
                         'Identifiers in PackedScene string tables or GDScript may be conservative overmatches; binary resource types are exact.',
                         'Module flags are read from the explicit scons environment snapshot, not inferred from a desktop Godot run.',
                         'Review generated module header/build output too; a true requested SCons option can be rejected by platform configure rules.',
                         'Graphics-driver capabilities, shader validity, font MSDF mode and runtime resource limits need separate validation.']}
    args.output.write_text(json.dumps(result, ensure_ascii=False, indent=2)+'\n')
    print(json.dumps({'report': str(args.output), **result['summary']}, ensure_ascii=False))
    return 2 if result['summary']['blocked'] else 0


def verify_report_bytes(pck_bytes, report, require_strict=False):
    """Packagers can validate and embed the SAME byte buffer, avoiding a reopen race."""
    if report.get('schema') != 2:
        raise ValueError('Unsupported audit report schema; rerun the current auditor')
    actual = sha(pck_bytes)
    if report.get('pck', {}).get('sha256') != actual:
        raise ValueError('PCK SHA256 differs from audit report; refuse packaging and rerun audit')
    if report.get('summary', {}).get('blocked') is not False:
        raise ValueError('Audit report does not show an unblocked result; refuse packaging')
    if require_strict and report.get('strict_packaged') is not True:
        raise ValueError('Packaging requires a --strict-packaged audit report')
    return {'verified_pck_sha256': actual,
            'strict_packaged': report.get('strict_packaged')}


def verify_report(pck_path, report_path, require_strict=False, source_paths=None):
    """Packager guard: never trust an audit report for different bytes or a failed run."""
    report = json.loads(report_path.read_bytes())
    verified = verify_report_bytes(pck_path.read_bytes(), report, require_strict)
    for field, path in (source_paths or {}).items():
        if path is not None and (report.get(field) or {}).get('sha256') != sha(path.read_bytes()):
            raise ValueError('Native input SHA256 differs from audit report: '+field)
    return {**verified, 'audit_report': str(report_path)}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--pck', type=Path, required=True)
    p.add_argument('--engine', type=Path)
    p.add_argument('--scons-env', type=Path)
    p.add_argument('--module-registration', type=Path, help='Matching generated register_module_types.gen.cpp; do not use a changing newer build for a historical audit.')
    p.add_argument('--modules-header', type=Path, help='Matching generated modules_enabled.gen.h; recommended for final next-build preflight.')
    p.add_argument('--output', type=Path)
    p.add_argument('--strict-packaged', action='store_true', help='Also block on isolated packaged disabled classes, unknown types and missing literal resources.')
    p.add_argument('--verify-report', type=Path, help='Only verify that this PCK matches an unblocked schema-2 audit report before packaging.')
    p.add_argument('--require-strict-report', action='store_true', help='With --verify-report, reject reports not produced using --strict-packaged.')
    args = p.parse_args()
    try:
        if args.verify_report:
            inputs = {'native_configuration': args.scons_env,
                      'generated_module_registration': args.module_registration,
                      'generated_modules_header': args.modules_header}
            print(json.dumps(verify_report(args.pck, args.verify_report, args.require_strict_report, inputs)))
            return 0
        for name in ['engine', 'scons_env', 'module_registration', 'output']:
            if getattr(args, name) is None:
                p.error('--'+name.replace('_', '-')+' is required in audit mode')
        root = Path(__file__).resolve().parents[1]
        output = args.output.resolve()
        allowed = ((root/'local').resolve(), (root/'build/intermediate/current').resolve())
        if args.output.is_symlink() or not any(folder in output.parents for folder in allowed):
            raise ValueError('Audit report must be written under local/ or build/intermediate/current/.')
        return audit(args)
    except (ValueError, OSError, struct.error, UnicodeError) as e:
        print('AUDIT ERROR: '+str(e), file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
