#!/usr/bin/env python3
"""Reject staged local verification materials before committing."""
from pathlib import Path
import subprocess
import sys


def changed_paths(raw):
    fields = iter(raw.split(b'\0'))
    while True:
        status = next(fields, b'')
        if not status:
            break
        yield status, next(fields).decode('utf-8', 'surrogateescape')
        if status[:1] in (b'R', b'C'):
            yield status, next(fields).decode('utf-8', 'surrogateescape')


def is_verification_material(path):
    parts = [part.lower() for part in Path(path).parts]
    name = parts[-1]
    return (any('evidence' in part or 'validation' in part for part in parts)
            or name.endswith('.log') or name.startswith(('screenshot', 'capture', 'verification'))
            or 'test-results' in name)


def staged_violations(raw):
    return [path for status, path in changed_paths(raw)
            if status[:1] != b'D' and is_verification_material(path)]


def main():
    root = Path(__file__).resolve().parents[1]
    raw = subprocess.check_output(['git', '-C', str(root), 'diff', '--cached', '--name-status',
                                   '-z', '--find-renames', '--diff-filter=ACMRD'])
    blocked = staged_violations(raw)
    if blocked:
        print('Staged verification materials are not permitted:', *blocked, sep='\n', file=sys.stderr)
        raise SystemExit(1)
    print('Staged paths satisfy the verification-material policy.')


if __name__ == '__main__':
    main()
