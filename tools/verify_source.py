#!/usr/bin/env python3
"""Verify both source ZIPs were merged intact. Reads only the listed files."""
from pathlib import Path
import hashlib,json,sys
root=Path(__file__).resolve().parents[1]
manifest=json.loads((root/'SOURCE-SHA256.json').read_text())
bad=[]
for name,want in manifest.items():
 p=root/name
 if p.is_symlink() or not p.is_file():bad.append(name+': missing or symlink');continue
 if hashlib.sha256(p.read_bytes()).hexdigest()!=want:bad.append(name+': hash mismatch')
print(json.dumps({'files':len(manifest),'errors':bad,'complete':not bad},indent=2))
sys.exit(1 if bad else 0)
