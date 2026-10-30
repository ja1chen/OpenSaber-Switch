#!/usr/bin/env python3
"""Materialize a clean, pinned submodule as a disposable build workspace."""
from pathlib import Path
import os
import subprocess

ROOT = Path(__file__).resolve().parent.parent


def export_submodule(name, expected_commit, destination):
    relative = Path('third_party') / name
    source = ROOT / relative
    if not (source / '.git').exists():
        raise ValueError(f'Submodule {relative} is not initialized; run git submodule update --init --recursive --depth 1')
    entry = subprocess.check_output(['git', '-C', str(ROOT), 'ls-files', '--stage', '--', str(relative)], text=True).strip()
    if not entry or entry.split('\t', 1)[0].split()[:2] != ['160000', expected_commit]:
        raise ValueError(f'Submodule gitlink and source lock differ: {relative}')
    top = subprocess.check_output(['git', '-C', str(source), 'rev-parse', '--show-toplevel'], text=True).strip()
    head = subprocess.check_output(['git', '-C', str(source), 'rev-parse', 'HEAD'], text=True).strip()
    if Path(top).resolve() != source.resolve() or head != expected_commit:
        raise ValueError(f'Submodule checkout differs from the pinned commit: {relative}')
    status = subprocess.check_output(['git', '-C', str(source), 'status', '--porcelain', '--untracked-files=all'], text=True)
    if status:
        raise ValueError(f'Submodule contains uncommitted changes: {relative}; preserve them and use a clean checkout')
    # Read Git blobs directly. `git archive` applies eol attributes and can
    # change bytes compared with the pinned tree (for example *.sln files).
    entries = subprocess.check_output(['git', '-C', str(source), 'ls-tree', '-r', '-z', expected_commit])
    with subprocess.Popen(['git', '-C', str(source), 'cat-file', '--batch'],
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE) as process:
        try:
            for entry in entries.split(b'\0'):
                if not entry:
                    continue
                metadata, raw_path = entry.split(b'\t', 1)
                mode, kind, oid = metadata.split()
                rel = Path(os.fsdecode(raw_path))
                if rel.is_absolute() or '..' in rel.parts or kind != b'blob' or mode not in (b'100644', b'100755', b'120000'):
                    raise ValueError(f'Unsupported source tree entry: {rel}')
                process.stdin.write(oid + b'\n')
                process.stdin.flush()
                header = process.stdout.readline().split()
                if len(header) != 3 or header[0] != oid or header[1] != b'blob':
                    raise ValueError(f'Cannot read source blob: {rel}')
                remaining = int(header[2])
                target = destination / rel
                target.parent.mkdir(parents=True, exist_ok=True)
                if mode == b'120000':
                    data = process.stdout.read(remaining)
                    if len(data) != remaining:
                        raise ValueError(f'Truncated source blob: {rel}')
                    target.symlink_to(os.fsdecode(data))
                else:
                    with target.open('xb') as stream:
                        while remaining:
                            chunk = process.stdout.read(min(remaining, 1024 * 1024))
                            if not chunk:
                                raise ValueError(f'Truncated source blob: {rel}')
                            stream.write(chunk)
                            remaining -= len(chunk)
                    target.chmod(0o755 if mode == b'100755' else 0o644)
                if process.stdout.read(1) != b'\n':
                    raise ValueError(f'Invalid source blob framing: {rel}')
            process.stdin.close()
            if process.wait() != 0:
                raise ValueError(f'Could not export submodule: {relative}')
        except BaseException:
            process.kill()
            raise
        finally:
            process.stdout.close()
