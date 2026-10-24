#!/usr/bin/env python3
"""Prepare our five source-built inputs; no keys, NSP creation or installation.
Existing NSO/PCK inputs are not overwritten. Historical Builder4 labels remain.
"""
from pathlib import Path
import argparse,hashlib,json,os,shutil,subprocess,sys
ROOT=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/'tools'))
from validate_npdm import validate_npdm

def main():
 p=argparse.ArgumentParser(description=__doc__);p.add_argument('--elf',type=Path,required=True);p.add_argument('--pck',type=Path,required=True);p.add_argument('--dry-run',action='store_true');a=p.parse_args()
 dk=os.environ.get('DEVKITPRO')
 if not dk:raise SystemExit('Set DEVKITPRO to the pinned official Linux toolchain')
 inputs=ROOT/'inputs';names=['control/control.nacp','control/icon_AmericanEnglish.dat','exefs/main','exefs/main.npdm','romfs/game.pck']
 for x in (a.elf,a.pck):
  if x.is_symlink() or not x.is_file():raise SystemExit('Input must be a regular non-symlink file: '+str(x))
 if a.elf.read_bytes()[:4]!=b'\x7fELF' or a.pck.read_bytes()[:4]!=b'GDPC':raise SystemExit('Wrong input format')
 if not validate_npdm((inputs/'exefs/main.npdm').read_bytes(),0x0100d07a5abe0000)['pass']:raise SystemExit('NPDM structural gate rejected')
 for n in ('exefs/main','romfs/game.pck'):
  if (inputs/n).exists() or (inputs/n).is_symlink():raise SystemExit('Refusing existing '+n+'; use a fresh source copy')
 command=[str(Path(dk)/'tools/bin/elf2nso'),str(a.elf.resolve()),str(inputs/'exefs/main')]
 print('COMMAND',json.dumps(command))
 if a.dry_run:print('Then copy PCK and regenerate fixed five-file manifest; no keys involved.');return
 subprocess.run(command,check=True);shutil.copyfile(a.pck,inputs/'romfs/game.pck')
 actual=sorted(x.relative_to(inputs).as_posix() for x in inputs.rglob('*') if x.is_file())
 if actual!=sorted(names) or any(x.is_symlink() for x in inputs.rglob('*')):raise SystemExit('Unexpected file/symlink in inputs')
 manifest=[]
 for n in names:
  b=(inputs/n).read_bytes();manifest.append({'path':n,'size':len(b),'sha256':hashlib.sha256(b).hexdigest()})
 (ROOT/'evidence/PAYLOAD.json').write_text(json.dumps(manifest,indent=2)+'\n')
 lines=['#include <stdint.h>','typedef struct {const char *path; uint64_t size; unsigned char sha[32];} Payload;','static const Payload payload[]={']
 for item in manifest:
  lines.append('{ '+json.dumps(item['path'])+', '+str(item['size'])+', {'+','.join('0x'+item['sha256'][i:i+2] for i in range(0,64,2))+'}},')
 lines+=['};','#define PAYLOAD_COUNT (sizeof(payload)/sizeof(payload[0]))']
 (ROOT/'builder/payload_manifest.h').write_text('\n'.join(lines)+'\n')
 print('Prepared inputs. Platform ACID signature is still absent; HOME launch is NOT validated.')

if __name__=='__main__':main()
