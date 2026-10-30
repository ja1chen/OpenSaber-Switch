#!/usr/bin/env python3
"""Keep native build workspaces and generated files in the current build round."""
from pathlib import Path
import argparse

REPO = Path(__file__).resolve().parent.parent
CURRENT = REPO / 'build/intermediate/current'


def require_current(path, label='path'):
    target = Path(path).expanduser().resolve()
    if CURRENT.resolve() != CURRENT or CURRENT not in target.parents:
        raise ValueError(f'{label} must be inside {REPO / "build/intermediate/current"}: {path}')
    return target


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('paths', nargs='+', type=Path)
    args = parser.parse_args()
    for path in args.paths:
        try:
            require_current(path)
        except ValueError as exc:
            parser.error(str(exc))


if __name__ == '__main__':
    main()
