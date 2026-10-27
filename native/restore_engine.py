#!/usr/bin/env python3
"""Restore pinned public engine + verified canonical native overlay; does not build."""
from pathlib import Path
import argparse,hashlib,json,tarfile,urllib.request,shutil
ROOT=Path(__file__).resolve().parent
COMMIT='1467fbb330a5085e09f7abdbe308d6dd0e117957'
SHA='dee5146c00889d9d872e37eaa5f011739b13ab18d7cd6bf9040e44fe49cf1341'
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--archive',type=Path,default=ROOT/'godot-pinned.tar.gz')
parser.add_argument('--output',type=Path,default=ROOT/'engine')
args=parser.parse_args()
archive=args.archive.resolve();out=args.output.resolve()
if out.exists():raise SystemExit('Refusing to overwrite existing engine/')
if not archive.exists():
 urllib.request.urlretrieve('https://codeload.github.com/Decryptu/godot/tar.gz/'+COMMIT,archive)
if hashlib.file_digest(archive.open('rb'),'sha256').hexdigest()!=SHA:raise SystemExit('Pinned engine archive SHA mismatch')
manifest=json.loads((ROOT/'OVERLAY-SHA256.json').read_text())
for name,expected in manifest.items():
 if hashlib.sha256((ROOT/'overlay'/name).read_bytes()).hexdigest()!=expected:raise SystemExit('Overlay hash mismatch: '+name)
out.parent.mkdir(parents=True,exist_ok=True)
staging=out.with_name(out.name+'-restore-staging');staging.mkdir(exist_ok=False)
with tarfile.open(archive) as t:t.extractall(staging,filter='data')
entries=list(staging.iterdir())
if len(entries)!=1 or not entries[0].is_dir():raise SystemExit('Unexpected archive root')
entries[0].rename(out);staging.rmdir()
shutil.copytree(ROOT/'overlay',out,dirs_exist_ok=True)
print('Restored pinned engine and verified canonical overlay. No build executed.')
