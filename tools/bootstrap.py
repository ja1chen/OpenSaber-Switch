#!/usr/bin/env python3
"""Check the pinned upstream dependency; optionally initialize its submodule."""
from pathlib import Path
import argparse
import subprocess
import tempfile

from verify_dependencies import export

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--init', action='store_true', help='initialize the recorded submodule from its configured remote')
args = parser.parse_args()
if args.init and not (root / 'third_party/opensaber/.git').exists():
    subprocess.run(['git', '-C', str(root), 'submodule', 'update', '--init', '--recursive', '--depth', '1', '--checkout', '--', 'third_party/opensaber'], check=True)
with tempfile.TemporaryDirectory(prefix='opensaber-bootstrap-') as tmp:
    export(Path(tmp) / 'upstream')
print('Pinned upstream dependency and source selection verified.')
