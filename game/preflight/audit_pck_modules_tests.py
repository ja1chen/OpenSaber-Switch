#!/usr/bin/env python3
"""Read-only regression tests against the preserved 0.3 PCK/configuration."""
import argparse
import contextlib
import ctypes
import ctypes.util
import hashlib
import io
import json
from pathlib import Path
import runpy
import struct
import unittest
from unittest.mock import patch

BASE = Path(__file__).resolve().parent
WORK = BASE.parent
AUDIT = runpy.run_path(str(BASE/'audit_pck_modules.py'))


class MemoryPath:
    def __init__(self, name, data):
        self.name, self.data = name, data

    def read_bytes(self):
        return self.data

    def __str__(self):
        return self.name


class Capture:
    def write_text(self, text):
        self.report = json.loads(text)

    def __str__(self):
        return '<in-memory-test-report>'


class Tests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.class_map = AUDIT['native_class_map'](WORK/'switch-native-startup/engine')

    def run_audit(self, noise=False, strict=False, empty_header=False, openxr=False, pck=None):
        env = json.loads((BASE/'baseline/scons-env-0.3.0.json').read_bytes())
        env['module_noise_enabled'] = noise
        env['module_openxr_enabled'] = openxr
        output = Capture()
        args = argparse.Namespace(
            pck=pck or WORK/'switch-original-integration/release14/game.pck',
            engine=WORK/'switch-native-startup/engine',
            scons_env=MemoryPath('synthetic-test-scons-env', json.dumps(env).encode()),
            module_registration=BASE/'baseline/register_module_types-0.3.0.cpp',
            modules_header=MemoryPath('synthetic-empty-header', b'') if empty_header else None,
            output=output, strict_packaged=strict)
        with patch.dict(AUDIT['audit'].__globals__, native_class_map=lambda _: self.class_map):
            with contextlib.redirect_stdout(io.StringIO()):
                status = AUDIT['audit'](args)
        return status, output.report

    def mutate_resource(self, filename, old, new):
        """Change actual stored resource bytes, recomputing only that entry's MD5."""
        self.assertEqual(len(old), len(new))
        raw = bytearray((WORK/'switch-original-integration/release14/game.pck').read_bytes())
        base, directory = struct.unpack_from('<QQ', raw, 24)
        r = AUDIT['Reader'](raw, directory)
        for _ in range(r.u32()):
            name = r.string()
            offset, size = r.u64(), r.u64()
            digest_at = r.pos
            r.take(16)
            r.u32()
            if name == filename:
                body = bytes(raw[base+offset:base+offset+size])
                if body[:4] == b'RSCC':
                    data, _ = AUDIT['decompress_resource'](body)
                    self.assertIn(old, data)
                    data = data.replace(old, new)
                    lib = ctypes.CDLL(ctypes.util.find_library('zstd'))
                    lib.ZSTD_compressBound.argtypes = [ctypes.c_size_t]
                    lib.ZSTD_compressBound.restype = ctypes.c_size_t
                    lib.ZSTD_compress.argtypes = [ctypes.c_void_p, ctypes.c_size_t, ctypes.c_void_p, ctypes.c_size_t, ctypes.c_int]
                    lib.ZSTD_compress.restype = ctypes.c_size_t
                    lib.ZSTD_isError.argtypes = [ctypes.c_size_t]
                    lib.ZSTD_isError.restype = ctypes.c_uint
                    block = 4096
                    pieces = []
                    for n in range(len(data)//block+1):
                        source = data[n*block:(n+1)*block]
                        dest = ctypes.create_string_buffer(lib.ZSTD_compressBound(len(source)))
                        used = lib.ZSTD_compress(dest, len(dest), source, len(source), 3)
                        self.assertFalse(lib.ZSTD_isError(used))
                        pieces.append(dest.raw[:used])
                    body = (b'RSCC'+struct.pack('<III', 2, block, len(data))+
                            struct.pack('<'+'I'*len(pieces), *(len(p) for p in pieces))+
                            b''.join(pieces)+b'RSCC')
                else:
                    self.assertIn(old, body)
                    body = body.replace(old, new)
                # Append the replacement payload before the directory, leaving every
                # other entry and resource offset unchanged, then update this entry.
                raw[directory:directory] = body
                struct.pack_into('<Q', raw, 32, directory+len(body))
                struct.pack_into('<QQ16s', raw, digest_at-16+len(body),
                                 directory-base, len(body), hashlib.md5(body).digest())
                return MemoryPath('synthetic-mutated-pck', bytes(raw))
        self.fail('Mutation target not in baseline PCK: '+filename)

    def test_failed_baseline_blocks_noise_and_not_isolated_openxr(self):
        status, report = self.run_audit()
        self.assertEqual(status, 2)
        self.assertEqual(report['summary']['reachable_disabled_modules'], ['noise'])
        self.assertEqual(report['summary']['unknown_binary_resource_types'], 0)
        self.assertEqual(report['binary_resources_parsed'], {'RSRC': 60, 'RSCC': 17})
        self.assertTrue(any(x['file'] == 'game/Arc/Arc.material' and x['class'] == 'FastNoiseLite'
                            for x in report['reachable_missing_classes']))
        openxr = [x for x in report['isolated_missing_classes'] if x['class'].startswith('OpenXR')]
        self.assertEqual(len(openxr), 5)

    def test_enabling_noise_closes_reachable_module_gap(self):
        status, report = self.run_audit(noise=True)
        self.assertEqual(status, 0)
        self.assertEqual(report['summary']['disabled_modules'], ['openxr'])
        self.assertEqual(report['summary']['reachable_disabled_modules'], [])

    def test_strict_packaged_still_blocks_orphan_openxr(self):
        status, report = self.run_audit(noise=True, strict=True)
        self.assertEqual(status, 2)
        self.assertEqual(report['summary']['reachable_disabled_modules'], [])

    def test_strict_packaged_blocks_isolated_missing_texture_even_with_all_needed_modules(self):
        status, report = self.run_audit(noise=True, openxr=True, strict=True)
        self.assertEqual(status, 2)
        self.assertEqual(report['summary']['disabled_modules'], [])
        self.assertEqual(report['summary']['unresolved_literal_resources'], 1)
        self.assertEqual(report['summary']['reachable_unresolved_literal_resources'], 0)
        self.assertEqual(report['unresolved_literal_resources'][0]['path'], 'res://game/data/BeepCube_Emission.png')

    def test_reachable_missing_resource_blocks_default_mode(self):
        pck = self.mutate_resource('game/Arc/Arc.material', b'res://game/Arc/Arc.gdshader', b'res://game/Arc/Bad.gdshader')
        status, report = self.run_audit(noise=True, pck=pck)
        self.assertEqual(status, 2)
        self.assertEqual(report['summary']['reachable_disabled_modules'], [])
        self.assertEqual(report['summary']['reachable_unresolved_literal_resources'], 1)

    def test_unknown_binary_resource_type_blocks_default_mode(self):
        pck = self.mutate_resource('game/Arc/Arc.material', b'FastNoiseLite', b'AbsentTypeXYZ')
        status, report = self.run_audit(noise=True, pck=pck)
        self.assertEqual(status, 2)
        self.assertEqual(report['summary']['reachable_unknown_binary_resource_types'], 1)
        self.assertEqual(report['unknown_binary_resource_types'][0]['class'], 'AbsentTypeXYZ')

    def test_missing_configured_main_scene_blocks_default_mode(self):
        pck = self.mutate_resource('project.binary', b'res://game/BeepSaber_Game.tscn', b'res://game/MissSaber_Game.tscn')
        status, report = self.run_audit(noise=True, pck=pck)
        self.assertEqual(status, 2)
        self.assertTrue(any(x['reason'] == 'project_bootstrap_resource' and
                            x['path'] == 'res://game/MissSaber_Game.tscn' and
                            x['phase'] == 'main_scene_load_dependency'
                            for x in report['unresolved_literal_resources']))

    def test_unrecognized_binary_resource_signature_is_rejected(self):
        files, identity = AUDIT['load_pck'](WORK/'switch-original-integration/release14/game.pck')
        name = next(n for n in files if n.endswith('.scn'))
        files[name] = b'BAD!'+files[name][4:]
        with patch.dict(AUDIT['audit'].__globals__, load_pck=lambda _: (files, identity)):
            with self.assertRaisesRegex(ValueError, 'Unrecognized binary resource signature'):
                self.run_audit(noise=True)

    def test_pck_report_sha_mismatch_is_rejected(self):
        report = {'schema': 2, 'pck': {'sha256': '0'*64}, 'summary': {'blocked': False}, 'strict_packaged': True}
        with self.assertRaisesRegex(ValueError, 'SHA256 differs'):
            AUDIT['verify_report'](MemoryPath('pck', b'changed'), MemoryPath('report', json.dumps(report).encode()), True)

    def test_packager_requires_unblocked_strict_matching_report(self):
        raw = b'identical reviewed bytes'
        report = {'schema': 2, 'pck': {'sha256': hashlib.sha256(raw).hexdigest()}, 'summary': {'blocked': False}, 'strict_packaged': True}
        verify = lambda: AUDIT['verify_report'](MemoryPath('pck', raw), MemoryPath('report', json.dumps(report).encode()), True)
        self.assertEqual(verify()['verified_pck_sha256'], report['pck']['sha256'])
        report['strict_packaged'] = False
        with self.assertRaisesRegex(ValueError, 'strict-packaged'):
            verify()
        report['strict_packaged'] = True
        report['summary']['blocked'] = True
        with self.assertRaisesRegex(ValueError, 'unblocked'):
            verify()

    def test_packager_rejects_native_input_hash_mismatch(self):
        raw = b'identical reviewed bytes'
        report = {'schema': 2, 'pck': {'sha256': hashlib.sha256(raw).hexdigest()},
                  'summary': {'blocked': False}, 'strict_packaged': True,
                  'native_configuration': {'sha256': '0'*64}}
        with self.assertRaisesRegex(ValueError, 'Native input SHA256 differs'):
            AUDIT['verify_report'](MemoryPath('pck', raw), MemoryPath('report', json.dumps(report).encode()),
                                   True, {'native_configuration': MemoryPath('env', b'changed env')})

    def test_macro_header_rejects_true_scons_without_compiled_module(self):
        status, report = self.run_audit(noise=True, empty_header=True)
        self.assertEqual(status, 2)
        self.assertIn('noise', report['summary']['reachable_disabled_modules'])
        hit = next(x for x in report['reachable_missing_classes'] if x['class'] == 'FastNoiseLite')
        self.assertFalse(hit['modules'][0]['effective_macro_present'])

    def test_pck_payload_tampering_is_rejected(self):
        raw = bytearray((WORK/'switch-original-integration/release14/game.pck').read_bytes())
        base, directory = struct.unpack_from('<QQ', raw, 24)
        r = AUDIT['Reader'](raw, directory)
        r.u32()
        r.string()
        offset = r.u64()
        raw[base+offset] ^= 1
        with self.assertRaisesRegex(ValueError, 'MD5 mismatch'):
            AUDIT['load_pck'](MemoryPath('synthetic-corrupt-pck', raw))


if __name__ == '__main__':
    unittest.main(verbosity=2)
