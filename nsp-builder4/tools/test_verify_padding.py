#!/usr/bin/env python3
"""Synthetic verifier tests; never opens an NSP or user data."""
import json
from pathlib import Path
import struct
from verify_padding import Audit, LayoutError, align, check_romfs, parse_pfs, romfs_hash


def make_romfs():
    files = [(b'a',b'x'),(b'bb',b'yz')]
    dh, dhs, dts, fhs = 532, 12, 24, 12
    dt = dh+dhs
    fh = dt+dts
    ft = fh+fhs
    data = bytearray(ft+72)
    struct.pack_into('<10Q',data,0,80,dh,dhs,dt,dts,fh,fhs,ft,72,512)
    struct.pack_into('<3I',data,dh,0,0xFFFFFFFF,0xFFFFFFFF)
    struct.pack_into('<6I',data,dt,0,0xFFFFFFFF,0xFFFFFFFF,0,0xFFFFFFFF,0)
    hashes = [0xFFFFFFFF]*3
    offset = 0
    for i,(name,payload) in enumerate(files):
        start = i*16
        bucket = romfs_hash(0,name)%3
        struct.pack_into('<IIQQII',data,ft+offset,0,36 if i==0 else 0xFFFFFFFF,
                         start,len(payload),hashes[bucket],len(name))
        hashes[bucket] = offset
        data[ft+offset+32:ft+offset+32+len(name)] = name
        data[512+start:512+start+len(payload)] = payload
        offset += 36
    struct.pack_into('<3I',data,fh,*hashes)
    return data,ft


def main():
    base,ft = make_romfs()
    result = []
    clean = Audit()
    check_romfs(base,clean,'synthetic')
    assert clean.report()['padding_all_zero']
    result.append('Odd-sized file, interfile, metadata and name padding accepted when zero')
    for offset,category in ((80,'romfs_header_gap'),(513,'romfs_interfile_gap'),
                            (530,'romfs_metadata_gap'),(ft+33,'romfs_file_name_alignment')):
        modified = bytearray(base)
        modified[offset] = 0xA5
        audit = Audit()
        check_romfs(modified,audit,'synthetic')
        report = audit.report()
        assert not report['padding_all_zero'] and report['nonzero_padding_bytes']==1
        assert report['categories'][category]['nonzero_bytes']==1
        result.append(category+' single-byte mutation rejected')
    modified = bytearray(base)
    struct.pack_into('<Q',modified,ft+36+8,32)
    try:
        check_romfs(modified,Audit(),'synthetic')
    except LayoutError:
        result.append('Noncanonical file extent rejected')
    else:
        raise AssertionError('Unexpected extent accepted')
    pfs = bytearray(16+24+32+1)
    struct.pack_into('<4sIII',pfs,0,b'PFS0',1,32,0)
    struct.pack_into('<QQII',pfs,16,0,1,0,0)
    pfs[40:42] = b'a\0'
    pfs[-1] = 7
    audit = Audit()
    assert parse_pfs(pfs,audit) == {'a':bytes([7])}
    assert audit.report()['padding_all_zero']
    pfs[42] = 1
    audit = Audit()
    parse_pfs(pfs,audit)
    assert audit.report()['categories']['pfs_unused_names']['nonzero_bytes']==1
    result.append('PFS unused name byte mutation rejected')
    out = dict(pass_=True,tests=len(result),results=result)
    out['pass'] = out.pop('pass_')
    (Path(__file__).resolve().parents[1]/'evidence/SCANNER-SELFTEST.json').write_text(json.dumps(out,indent=2)+'\n')
    print(json.dumps(out,indent=2))


if __name__ == '__main__':
    main()
