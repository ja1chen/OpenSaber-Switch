#!/usr/bin/env python3
"""Actual fixed packer vs b1 NPDM object under a host-only file-sharing model."""
from pathlib import Path
import subprocess,os,json,tempfile,importlib.util
r=Path(__file__).resolve().parents[1];b=r/'builder';o=b/'build-host'
subprocess.run(['cc','-O2','-std=gnu11','-ffunction-sections','-fdata-sections','-D_FILE_OFFSET_BITS=64','-D_DEFAULT_SOURCE','-DMBEDTLS_CONFIG_FILE="saber_mbedconfig.h"','-I'+str(b),'-I'+str(b/'vendor'),'-I'+str(b/'vendor/mbedtls/include'),'-DPACK_VENDOR','-include',str(b/'guard.h'),'-c',str(r/'tests/fixtures/npdm-b1.c'),'-o',str(o/'old-npdm.o')],check=True)
objects=[p for p in o.glob('*.o') if p.name not in ('app-npdm.o','old-npdm.o')]+[o/'old-npdm.o']
subprocess.run(['cc',*map(str,objects),'-Wl,--gc-sections','-o',str(o/'old-npdm-public-test')],check=True)
base=Path(tempfile.mkdtemp(prefix='exclusive-model-',dir=r));results=[]
for name,exe in [('old-lock',o/'old-npdm-public-test'),('new-lock',o/'public-test')]:
 work=base/name;p=subprocess.run([str(exe),str(r/'inputs'),str(work)],env={**os.environ,'SABER_PUBLIC_EXCLUSIVE_WRITER':'1'},capture_output=True,text=True,timeout=90)
 log=p.stdout+p.stderr;(r/'evidence'/f'{name}.log').write_text(log)
 results.append({'case':name,'code':p.returncode,'published':bool(list(work.rglob('*.nsp'))),'clean':'Tracked memory/handles cleared: yes' in log})
 if name=='old-lock':assert 'I/O failure: open <work>/exefs/main.npdm mode=rb errno=' in log and 'Backing up main.npdm' in log
assert results[0]['code']==30 and not results[0]['published']
assert results[1]['code']==0 and results[1]['published']
assert all(x['clean'] for x in results)
(r/'evidence/EXCLUSIVE-WRITER.json').write_text(json.dumps({'cases':results,'host_model_only':True,'no_console_errno_available':True},indent=2))
spec=importlib.util.spec_from_file_location('verify',r/'tools/verify_native_and_public.py');m=importlib.util.module_from_spec(spec);spec.loader.exec_module(m)
result=m.validate(base/'new-lock/out/NONINSTALLABLE-PUBLIC-TEST.nsp');(r/'evidence/B4-EXCLUSIVE-STRUCTURE.json').write_text(json.dumps(result,indent=2));print('Old code fails30; new code passes; complete public structure PASS. Host model, not device proof.')
