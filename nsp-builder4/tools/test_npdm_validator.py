#!/usr/bin/env python3
"""In-memory regression tests. No fixture or canonical file is ever modified."""
import hashlib
import json
import struct
from pathlib import Path
from validate_npdm import candidate_handles, validate_npdm

ROOT = Path(__file__).resolve().parents[1]
INPUT = ROOT / 'tests/fixtures/main-builder2.npdm'
ORIGINAL_SHA = '9da7d541cecc99ef8b35747995c66baf2c62d510b5dc1fee168453e639c958aa'


def main():
    data = INPUT.read_bytes()
    assert hashlib.sha256(data).hexdigest() == ORIGINAL_SHA
    original = validate_npdm(data)
    assert not original['pass'] and len(original['errors']) == 2
    assert all('HandleTable reserved bits used (1)' in e for e in original['errors'])
    fixed = candidate_handles(data, 1023)
    assert validate_npdm(fixed)['pass']
    assert validate_npdm(candidate_handles(data, 512))['pass']
    assert hashlib.sha256(fixed).hexdigest() == 'a3c771d7590079559d0f3b05f8bb957d4c5f5500338bc80c0f3f7b41d82657a0'
    tests = [{'name': 'exact Builder2 fixture', 'passed': True, 'expected': 'reject exactly both reserved HandleTable fields'},
             {'name': '1023 in-memory candidate', 'passed': True, 'expected': 'pass modeled checks'},
             {'name': '512 in-memory candidate', 'passed': True, 'expected': 'pass modeled checks'}]

    def expect_bad(name, edits=(), raw=None):
        b = bytearray(fixed if raw is None else raw)
        for offset, fmt, value in edits:
            struct.pack_into('<'+fmt,b,offset,value)
        r = validate_npdm(bytes(b), 0x0100d07a5abe0000)
        assert not r['pass'], name
        tests.append({'name': name, 'passed': True, 'rejected_because': r['errors']})

    expect_bad('truncated META', raw=fixed[:16])
    expect_bad('truncated ACI0', raw=fixed[:-1])
    expect_bad('invalid ACID extent', [(0x7c,'I',0xffffffff)])
    expect_bad('invalid FS extent', [(0x3a4,'I',0xffffffff)])
    expect_bad('invalid META architecture', [(0xc,'B',6)])
    expect_bad('unmodeled META flag', [(0xc,'B',0x17)])
    expect_bad('main priority outside capability', [(0xe,'B',20)])
    expect_bad('default core outside capability', [(0xf,'B',3)])
    expect_bad('out-of-range application program ID', [(0x390,'Q',0x0100d07a5abe0001)])
    expect_bad('ACID range excludes application', [(0x290,'Q',0x0100d07a5abe0001)])
    expect_bad('nonproduction ACID', [(0x28c,'I',0)])
    expect_bad('bad capability priority range', [(0x450,'I',(63<<10)|(24<<4)|0x02000007)])
    expect_bad('bad capability core range', [(0x450,'I',0x040063f7)])
    expect_bad('kernel major zero', [(0x460,'I',0x3fff)])
    expect_bad('kernel major one', [(0x460,'I',(1<<19)|0x3fff)])
    expect_bad('kernel major two', [(0x460,'I',(2<<19)|0x3fff)])
    expect_bad('ACI0 HandleTable reserved bit', [(0x464,'I',0x04007fff)])
    expect_bad('ACID HandleTable reserved bit', [(0x374,'I',0x04007fff)])
    expect_bad('ProgramType reserved bit', [(0x46c,'I',0x00025fff)])
    expect_bad('DebugFlags reserved bit', [(0x468,'I',0x0010ffff)])
    expect_bad('incompatible DebugFlags', [(0x468,'I',0x0006ffff)])
    expect_bad('duplicate syscall group', [(0x458,'I',0x1f17ffcf)])
    expect_bad('unknown capability type', [(0x468,'I',0)])
    expect_bad('syscall group different from restriction', [(0x454,'I',0x1f17ff8f)])
    expect_bad('handle request exceeds restriction', [(0x374,'I',0x02007fff)])
    expect_bad('filesystem request exceeds restriction', [(0x3c4,'Q',0x200001)])
    expect_bad('service request differs from restriction', [(0x3e1,'B',ord('z'))])
    expect_bad('SAC reserved control bit', [(0x3e0,'B',0x0a)])
    expect_bad('ACI0 FS version mismatch', [(0x3c0,'B',0)])
    expect_bad('misaligned KAC length', [(0x3b4,'I',31)])
    expect_bad('overlapping FS and SAC', [(0x3a8,'I',0x40)])
    assert INPUT.read_bytes() == data
    print(json.dumps({'all_passed': True, 'test_count': len(tests), 'tests': tests,
                      'scope': 'Validator regression only; no device or firmware execution.'}, indent=2))


if __name__ == '__main__':
    main()
