#!/usr/bin/env python3
"""Narrow, fail-closed PCK-only repacker for the pinned Open Saber test runtime.

Never executes a Switch binary, signs content, builds NSP, or claims hardware QA.
The entire original NRO program region is copied byte-for-byte. Only the ASET
trailer, selected textual NACP fields and the single-file RomFS can change.
"""
from __future__ import annotations
import argparse
import hashlib
import json
import os
from pathlib import Path
import struct
import sys

BASE_NRO_SHA256 = 'a56339fdb9cdff3fa13d2d99f8444a59b91aeaa55ba4f40a0957f67cddd2fa99'
PROGRAM_SHA256 = '3ef86a6729126f8cf6d1a08cbe3866f075ff2e857bd452c493c21b3a32bef498'
PROGRAM_BYTES = 41017344
EMPTY = 0xFFFFFFFF
MAX_INPUT_BYTES = 512 * 1024 * 1024
ROMFS_NAME = b'game.pck'

class InvalidArtifact(ValueError):
    pass


def require(ok: bool, message: str) -> None:
    if not ok:
        raise InvalidArtifact(message)


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def align(value: int, multiple: int) -> int:
    return (value + multiple - 1) // multiple * multiple


def bounded(data: bytes, offset: int, size: int, label: str) -> bytes:
    require(0 <= offset <= len(data) and 0 <= size <= len(data) - offset,
            f'{label}: out-of-bounds byte range')
    return data[offset:offset + size]


def read_bounded(path: Path) -> bytes:
    require(path.is_file() and not path.is_symlink(), f'Input must be a regular non-symlink file: {path}')
    require(path.stat().st_size <= MAX_INPUT_BYTES, f'Input exceeds {MAX_INPUT_BYTES}-byte safety limit')
    with path.open('rb') as handle:
        result = handle.read(MAX_INPUT_BYTES + 1)
    require(len(result) <= MAX_INPUT_BYTES, 'Input grew beyond safety limit')
    return result


def path_hash(parent: int, name: bytes) -> int:
    value = parent ^ 123456789
    for byte in name:
        value = (((value >> 5) | (value << 27)) ^ byte) & EMPTY
    return value


def build_romfs(pck: bytes) -> bytes:
    """Canonical switch-tools layout for one root game.pck and no directories."""
    require(0 < len(pck) <= MAX_INPUT_BYTES, 'Empty or oversized PCK payload')
    dir_hash_off = align(0x200 + len(pck), 4)
    dir_off, file_hash_off, file_off = dir_hash_off + 12, dir_hash_off + 36, dir_hash_off + 48
    result = bytearray(file_off + 40)
    struct.pack_into('<10Q', result, 0, 0x50, dir_hash_off, 12, dir_off, 24,
                     file_hash_off, 12, file_off, 40, 0x200)
    result[0x200:0x200 + len(pck)] = pck
    for table, name in ((dir_hash_off, b''), (file_hash_off, ROMFS_NAME)):
        buckets = [EMPTY] * 3
        buckets[path_hash(0, name) % 3] = 0
        struct.pack_into('<3I', result, table, *buckets)
    struct.pack_into('<6I', result, dir_off, 0, EMPTY, EMPTY, 0, EMPTY, 0)
    struct.pack_into('<IIQQII', result, file_off, 0, EMPTY, 0, len(pck), EMPTY, len(ROMFS_NAME))
    result[file_off + 32:] = ROMFS_NAME
    return bytes(result)


def parse_romfs(romfs: bytes) -> bytes:
    """Reject noncanonical tables, bad pointers, aliases, extra files and padding."""
    require(len(romfs) >= 0x50, 'Truncated RomFS header')
    h = struct.unpack_from('<10Q', romfs)
    require(h[0] == 0x50 and h[9] == 0x200, 'Unsupported RomFS header or file partition')
    for label, off, size in [('directory hash', h[1], h[2]), ('directory metadata', h[3], h[4]),
                             ('file hash', h[5], h[6]), ('file metadata', h[7], h[8])]:
        bounded(romfs, off, size, label)
    require((h[2], h[4], h[6], h[8]) == (12, 24, 12, 40),
            'RomFS must contain one root directory and one game.pck')
    parent, sibling, offset, length, next_hash, name_length = struct.unpack_from('<IIQQII', romfs, h[7])
    require((parent, sibling, offset, next_hash, name_length) == (0, EMPTY, 0, EMPTY, 8),
            'Invalid single-file RomFS metadata')
    require(bounded(romfs, h[7] + 32, name_length, 'RomFS filename') == ROMFS_NAME,
            'RomFS filename must be exactly game.pck')
    require(h[9] + length <= h[1], 'RomFS payload overlaps metadata')
    pck = bounded(romfs, h[9], length, 'RomFS PCK')
    require(romfs == build_romfs(pck), 'RomFS is not canonical: pointers, hashes, padding or trailing bytes differ')
    return pck


def check_resource_name(raw: bytes) -> str:
    require(0 < len(raw) <= 4096 and len(raw) % 4 == 0, 'PCK name has invalid encoded length')
    name_bytes = raw.rstrip(b'\0')
    require(0 < len(name_bytes) and len(raw) - len(name_bytes) <= 3 and b'\0' not in name_bytes,
            'Invalid PCK filename padding or embedded NUL')
    try:
        name = name_bytes.decode('utf-8', errors='strict')
    except UnicodeDecodeError as error:
        raise InvalidArtifact('PCK filename is not UTF-8') from error
    require(not name.startswith('/') and '\\' not in name and ':' not in name,
            f'Unsafe absolute/scheme/backslash PCK path: {name!r}')
    require(all(part not in ('', '.', '..') for part in name.split('/')),
            f'Unsafe path component: {name!r}')
    require(all(ord(c) >= 32 and ord(c) != 127 for c in name), 'Control character in PCK path')
    return name


def verify_pck(pck: bytes) -> dict:
    """Validate standalone unencrypted Godot 4.8 PCK V3/V4, not game behavior."""
    require(108 <= len(pck) <= MAX_INPUT_BYTES and pck[:4] == b'GDPC', 'Missing or invalid PCK header')
    fmt, major, minor, patch, flags = struct.unpack_from('<5I', pck, 4)
    require(fmt in (3, 4), 'Only reviewed standalone PCK V3/V4 is supported')
    require((major, minor, patch) == (4, 8, 0), 'PCK must target fixed Godot 4.8.0 series')
    require(flags == 2, 'Encrypted, sparse or unknown PCK flags are not supported')
    base, directory = struct.unpack_from('<QQ', pck, 24)
    require(104 <= base <= directory <= len(pck) - 4, 'Invalid PCK base or directory offset')
    require(not any(pck[40:base]), 'Nonzero reserved/header padding in PCK')
    count = struct.unpack_from('<I', pck, directory)[0]
    require(0 < count <= 100000 and count <= (len(pck) - directory - 4) // 44,
            'Impossible or excessive PCK file count')
    cursor = directory + 4
    entries, names, intervals = [], set(), []
    for _ in range(count):
        name_length = struct.unpack('<I', bounded(pck, cursor, 4, 'PCK name length'))[0]
        cursor += 4
        name = check_resource_name(bounded(pck, cursor, name_length, 'PCK name'))
        cursor += name_length
        offset, size, digest, file_flags = struct.unpack('<QQ16sI', bounded(pck, cursor, 36, 'PCK entry'))
        cursor += 36
        require(name not in names, f'Duplicate PCK filename: {name}')
        names.add(name)
        require(file_flags == 0, f'Unsupported encrypted/deletion/delta entry: {name}')
        require(offset <= directory - base and size <= directory - base - offset,
                f'PCK file overlaps directory or lies outside data: {name}')
        start, end = base + offset, base + offset + size
        body = pck[start:end]
        require(hashlib.md5(body).digest() == digest, f'PCK MD5 mismatch: {name}')
        if size:
            intervals.append((start, end, name))
        entries.append({'name': name, 'bytes': size, 'sha256': sha256(body)})
    # Official exporter may append zero alignment bytes. Never tolerate hidden data.
    require(len(pck) - cursor < 16 and not any(pck[cursor:]), 'Unexpected PCK trailing data')
    previous_end = base
    for start, end, name in sorted(intervals):
        require(start >= previous_end, f'PCK file data overlaps another file: {name}')
        require(not any(pck[previous_end:start]), 'Nonzero unreferenced PCK data')
        previous_end = end
    require(not any(pck[previous_end:directory]), 'Nonzero unreferenced data before PCK directory')
    require('project.binary' in names, 'Exported project.binary is missing')
    return {'format': fmt, 'engine_version': [major, minor, patch], 'files': entries,
            'bytes': len(pck), 'sha256': sha256(pck)}


def parse_nro(nro: bytes, *, require_pinned_program: bool = True) -> dict:
    require(0x80 <= len(nro) <= MAX_INPUT_BYTES, 'Invalid NRO size')
    require(nro[0x10:0x14] == b'NRO0', 'Missing NRO0 header')
    version, program_size, flags = struct.unpack_from('<III', nro, 0x14)
    require(version == 0 and flags == 0, 'Unexpected NRO version or flags')
    require(0x1000 <= program_size <= len(nro) - 0x38 and program_size % 0x1000 == 0,
            'Invalid NRO program/asset boundary')
    segments = {}
    previous_end = 0
    for index, name in enumerate(('text', 'rodata', 'data')):
        offset, size = struct.unpack_from('<II', nro, 0x20 + index * 8)
        require(offset == previous_end and size > 0 and offset % 0x1000 == 0 and size % 0x1000 == 0,
                f'NRO {name} segment is not contiguous/page-aligned')
        require(size <= program_size - offset, f'NRO {name} crosses program boundary')
        segments[name] = {'offset': offset, 'bytes': size}
        previous_end = offset + size
    require(previous_end == program_size, 'Program size differs from end of NRO segments')
    program = nro[:program_size]
    if require_pinned_program:
        require(program_size == PROGRAM_BYTES and sha256(program) == PROGRAM_SHA256,
                'NRO runtime program differs from pinned reviewed engine')
    require(nro[program_size:program_size + 4] == b'ASET', 'Missing ASET header')
    aset = struct.unpack_from('<4sI6Q', nro, program_size)
    require(aset[1] == 0, 'Unsupported ASET version')
    assets, offsets = {}, {}
    cursor = 0x38
    for index, name in enumerate(('icon', 'nacp', 'romfs')):
        offset, size = aset[2 + index * 2:4 + index * 2]
        require(offset == cursor and size > 0, f'{name}: overlapping/noncanonical ASET section')
        assets[name] = bounded(nro, program_size + offset, size, f'ASET {name}')
        offsets[name] = {'offset': program_size + offset, 'bytes': size}
        cursor += size
    require(program_size + cursor == len(nro), 'Unexpected NRO trailing bytes')
    require(len(assets['nacp']) == 0x4000, 'NACP must be 0x4000 bytes')
    pck = parse_romfs(assets['romfs'])
    return {'program': program, 'assets': assets, 'pck': pck, 'segments': segments, 'offsets': offsets}


def c_text(value: str, length: int, label: str) -> bytes:
    encoded = value.encode('utf-8')
    require(0 < len(encoded) < length and all(ord(c) >= 32 and ord(c) != 127 for c in value),
            f'{label} must be nonempty, printable UTF-8 shorter than {length} bytes')
    return encoded + bytes(length - len(encoded))


def edit_nacp(nacp: bytes, title: str | None, author: str | None, version: str | None) -> bytes:
    require(len(nacp) == 0x4000, 'Invalid NACP size')
    result = bytearray(nacp)
    # Preserve original supported-language configuration and blank language slots.
    # Pinned nacptool image populates slots 0-11 and leaves slots 12-15 blank.
    for index in range(16):
        start = index * 0x300
        if any(nacp[start:start + 0x300]):
            if title is not None:
                result[start:start + 0x200] = c_text(title, 0x200, 'title')
            if author is not None:
                result[start + 0x200:start + 0x300] = c_text(author, 0x100, 'author')
    if version is not None:
        result[0x3060:0x3070] = c_text(version, 0x10, 'version')
    return bytes(result)


def assemble(program: bytes, icon: bytes, nacp: bytes, romfs: bytes) -> bytes:
    icon_offset = 0x38
    nacp_offset = icon_offset + len(icon)
    romfs_offset = nacp_offset + len(nacp)
    return program + struct.pack('<4sI6Q', b'ASET', 0, icon_offset, len(icon),
                                 nacp_offset, len(nacp), romfs_offset, len(romfs)) + icon + nacp + romfs


def metadata(nacp: bytes) -> dict:
    result = {}
    for key, start, size in [('title', 0, 0x200), ('author', 0x200, 0x100), ('version', 0x3060, 0x10)]:
        data = nacp[start:start + size]
        require(b'\0' in data, f'Unterminated NACP {key}')
        try:
            result[key] = data.split(b'\0', 1)[0].decode('utf-8')
        except UnicodeDecodeError as error:
            raise InvalidArtifact(f'Invalid NACP UTF-8: {key}') from error
    return result


def verify_nro(nro: bytes) -> dict:
    parsed = parse_nro(nro)
    return {'static_verified': True, 'hardware_verified': False,
            'runtime_program_region_reuse': True, 'runtime_program_region_bytes': len(parsed['program']),
            'runtime_program_region_sha256': sha256(parsed['program']),
            'nro_bytes': len(nro), 'nro_sha256': sha256(nro), 'segments': parsed['segments'],
            'metadata': metadata(parsed['assets']['nacp']), 'assets': parsed['offsets'],
            'pck': verify_pck(parsed['pck']),
            'limitations': ['No Switch ELF or NRO execution performed.',
                            'Format verification does not establish gameplay, GPU, audio, motion, performance or hardware stability.']}


def repack(base_nro: bytes, pck: bytes, *, title: str | None = None,
           author: str | None = None, version: str | None = None) -> tuple[bytes, dict]:
    require(sha256(base_nro) == BASE_NRO_SHA256, 'Source NRO differs from pinned original 0.4.0 artifact')
    parsed = parse_nro(base_nro)
    verify_pck(pck)
    nacp = edit_nacp(parsed['assets']['nacp'], title, author, version)
    result = assemble(parsed['program'], parsed['assets']['icon'], nacp, build_romfs(pck))
    report = verify_nro(result)
    reread = parse_nro(result)
    require(result[:len(parsed['program'])] == base_nro[:len(parsed['program'])], 'Program bytes changed')
    require(reread['assets']['icon'] == parsed['assets']['icon'], 'Icon bytes changed')
    original_nacp = parsed['assets']['nacp']
    require(nacp[0x3000:0x3060] == original_nacp[0x3000:0x3060] and
            nacp[0x3070:] == original_nacp[0x3070:], 'Non-text NACP fields changed')
    for index in range(16):
        start = index * 0x300
        if not any(original_nacp[start:start + 0x300]):
            require(nacp[start:start + 0x300] == original_nacp[start:start + 0x300],
                    'Blank NACP language slot changed')
    require(reread['pck'] == pck, 'Embedded PCK bytes differ from input')
    report['base_nro_sha256'] = sha256(base_nro)
    report['icon_unchanged'] = True
    report['nacp_non_text_fields_unchanged'] = True
    report['icon_sha256'] = sha256(parsed['assets']['icon'])
    report['nacp_text_changes_requested'] = {key: value for key, value in
                                            [('title', title), ('author', author), ('version', version)] if value is not None}
    return result, report


def write_new(path: Path, data: bytes) -> None:
    # Exclusive create refuses existing files and symlinks. No in-place patching.
    require(not path.exists() and not path.is_symlink(), f'Refusing to overwrite output: {path}')
    with path.open('xb') as handle:
        handle.write(data)
        handle.flush()
        os.fsync(handle.fileno())
    require(read_bounded(path) == data, f'Output read-back mismatch: {path}')


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    inspect = commands.add_parser('inspect', help='Strict static validation of an NRO using the pinned program')
    inspect.add_argument('nro', type=Path)
    extract = commands.add_parser('extract-pck', help='Extract reviewed embedded PCK to a new file')
    extract.add_argument('nro', type=Path)
    extract.add_argument('output', type=Path)
    pack = commands.add_parser('pack', help='Replace PCK and optional NACP text without changing runtime')
    pack.add_argument('--base', type=Path, required=True)
    pack.add_argument('--pck', type=Path, required=True)
    pack.add_argument('--output', type=Path, required=True)
    pack.add_argument('--title')
    pack.add_argument('--author')
    pack.add_argument('--version')
    pack.add_argument('--report', type=Path)
    args = parser.parse_args()
    if args.command == 'inspect':
        report = verify_nro(read_bounded(args.nro))
    elif args.command == 'extract-pck':
        source = read_bounded(args.nro)
        report = verify_nro(source)
        write_new(args.output, parse_nro(source)['pck'])
        report['extracted_pck'] = str(args.output)
    else:
        if args.report:
            require(args.report.resolve() != args.output.resolve(), 'Report and NRO output paths must differ')
            require(not args.report.exists() and not args.report.is_symlink(), 'Refusing to overwrite report')
        result, report = repack(read_bounded(args.base), read_bounded(args.pck),
                                title=args.title, author=args.author, version=args.version)
        write_new(args.output, result)
        require(verify_nro(read_bounded(args.output))['nro_sha256'] == report['nro_sha256'],
                'Persisted NRO failed validation')
        if args.report:
            write_new(args.report, (json.dumps(report, indent=2, ensure_ascii=False) + '\n').encode())
    print(json.dumps(report, indent=2, ensure_ascii=False))


if __name__ == '__main__':
    try:
        main()
    except (InvalidArtifact, OSError, UnicodeError, struct.error) as error:
        print(f'ERROR: {error}', file=sys.stderr)
        sys.exit(2)
