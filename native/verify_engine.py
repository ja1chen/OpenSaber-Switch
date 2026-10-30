#!/usr/bin/env python3
"""Verify a Godot NX working tree against the fixed upstream tree and overlay."""
from pathlib import Path
import argparse
import hashlib
import json
import os
import re
import sys

ROOT = Path(__file__).resolve().parent


def digest_file(path, algorithm='sha256'):
    h = hashlib.new(algorithm)
    with path.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def git_hash(kind, data):
    return hashlib.sha1(kind + b' ' + str(len(data)).encode() + b'\0' + data).digest()


def verify(engine, overlay, manifest_path, lock_path):
    manifest = json.loads(manifest_path.read_text())
    lock = json.loads(lock_path.read_text())
    upstream = lock.get('overlay_upstream', {})
    if lock.get('format_version') != 1 or not re.fullmatch(r'[0-9a-f]{40}', lock.get('tree', '')):
        raise ValueError('Invalid Godot NX source lock')
    if not isinstance(manifest, dict) or set(manifest) != set(upstream):
        raise ValueError('Source lock and overlay manifest disagree')
    if not engine.is_dir() or engine.is_symlink() or not overlay.is_dir() or overlay.is_symlink():
        raise ValueError('Engine or overlay directory is missing or a symlink')
    for name, expected in manifest.items():
        rel = Path(name)
        if rel.is_absolute() or '..' in rel.parts or str(rel) != name or not re.fullmatch(r'[0-9a-f]{64}', expected):
            raise ValueError('Invalid overlay manifest entry')
        source, actual = overlay / rel, engine / rel
        for path in (source, actual):
            if path.is_symlink() or not path.is_file() or digest_file(path) != expected:
                raise ValueError('Overlay mismatch: ' + str(path))
        if bool(source.stat().st_mode & 0o111) != bool(actual.stat().st_mode & 0o111):
            raise ValueError('Overlay executable mode mismatch: ' + str(actual))

    def source_tree(directory):
        items = []
        for entry in os.scandir(directory):
            if entry.name == '.DS_Store':
                continue
            path = Path(entry.path)
            rel = path.relative_to(engine).as_posix()
            is_dir = entry.is_dir(follow_symlinks=False)
            if rel in upstream:
                original = upstream[rel]
                if original is None:
                    continue
                mode, oid = original.get('mode'), original.get('oid')
                if mode not in ('100644', '100755', '120000') or not re.fullmatch(r'[0-9a-f]{40}', oid or ''):
                    raise ValueError('Invalid upstream overlay entry: ' + rel)
                items.append((os.fsencode(entry.name), False, mode.encode(), bytes.fromhex(oid)))
            elif entry.is_symlink():
                items.append((os.fsencode(entry.name), False, b'120000', git_hash(b'blob', os.fsencode(os.readlink(path)))))
            elif is_dir:
                child = source_tree(path)
                if child is not None:
                    items.append((os.fsencode(entry.name), True, b'40000', child))
            elif entry.is_file(follow_symlinks=False):
                size = path.stat().st_size
                h = hashlib.sha1(b'blob ' + str(size).encode() + b'\0')
                with path.open('rb') as stream:
                    for chunk in iter(lambda: stream.read(1024 * 1024), b''):
                        h.update(chunk)
                mode = b'100755' if path.stat().st_mode & 0o111 else b'100644'
                items.append((os.fsencode(entry.name), False, mode, h.digest()))
            else:
                raise ValueError('Unsupported engine file type: ' + rel)
        if not items:
            return None
        items.sort(key=lambda item: item[0] + (b'/' if item[1] else b'\0'))
        content = b''.join(mode + b' ' + name + b'\0' + oid for name, _, mode, oid in items)
        return git_hash(b'tree', content)

    actual_tree = source_tree(engine)
    if actual_tree is None or actual_tree.hex() != lock['tree']:
        raise ValueError('Engine source tree differs from pinned upstream; restore a clean engine before building')
    return len(manifest)


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--engine', type=Path, default=ROOT.parent / 'build/intermediate/current/native/engine')
    p.add_argument('--overlay', type=Path, default=ROOT / 'overlay')
    p.add_argument('--manifest', type=Path, default=ROOT / 'OVERLAY-SHA256.json')
    p.add_argument('--source-lock', type=Path, default=ROOT.parent / 'native/source-locks/godot-nx.json')
    args = p.parse_args()
    try:
        count = verify(args.engine, args.overlay, args.manifest, args.source_lock)
    except (OSError, ValueError, json.JSONDecodeError) as exc:
        print('ENGINE VERIFY ERROR: ' + str(exc), file=sys.stderr)
        return 1
    print('Verified pinned Godot NX source tree and', count, 'overlay files.')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
