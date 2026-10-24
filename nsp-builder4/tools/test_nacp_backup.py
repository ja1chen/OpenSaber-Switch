#!/usr/bin/env python3
"""Exercise otherwise dormant NACP backup branch, with old/new object comparison."""
from pathlib import Path
import subprocess,os,json,tempfile
r=Path(__file__).resolve().parents[1];b=r/'builder';o=b/'build-host';tmp=Path(tempfile.mkdtemp(prefix='nacp-model-',dir=r))
flags=['-O2','-std=gnu11','-ffunction-sections','-fdata-sections','-D_FILE_OFFSET_BITS=64','-D_DEFAULT_SOURCE','-DMBEDTLS_CONFIG_FILE="saber_mbedconfig.h"','-I'+str(b),'-I'+str(b/'vendor'),'-I'+str(b/'vendor/mbedtls/include')]
pack=(b/'pack.c').read_text();assert pack.count('settings.nopatchnacplogo=1')==1
(tmp/'pack-test.c').write_text(pack.replace('settings.nopatchnacplogo=1','settings.nopatchnacplogo=0'))
subprocess.run(['cc',*flags,'-c',str(tmp/'pack-test.c'),'-o',str(tmp/'pack-test.o')],check=True)
subprocess.run(['cc',*flags,'-DPACK_VENDOR','-include',str(b/'guard.h'),'-c',str(r/'tests/fixtures/nacp-b1.c'),'-o',str(tmp/'old-nacp.o')],check=True)
common=[p for p in o.glob('*.o') if p.name not in ('app-nacp.o','pack.o','old-npdm.o')]+[tmp/'pack-test.o'];results=[]
for name,obj in [('old-nacp',tmp/'old-nacp.o'),('new-nacp',o/'app-nacp.o')]:
 exe=tmp/name;subprocess.run(['cc',*map(str,common),str(obj),'-Wl,--gc-sections','-o',str(exe)],check=True)
 work=tmp/(name+'-work');p=subprocess.run([str(exe),str(r/'inputs'),str(work)],env={**os.environ,'SABER_PUBLIC_EXCLUSIVE_WRITER':'1'},capture_output=True,text=True,timeout=90)
 log=p.stdout+p.stderr;(r/'evidence'/f'{name}.log').write_text(log);results.append({'case':name,'code':p.returncode,'published':bool(list(work.rglob('*.nsp'))),'clean':'Tracked memory/handles cleared: yes' in log})
 if name=='old-nacp':assert 'I/O failure: open <work>/control/control.nacp mode=rb errno=' in log
assert results[0]['code']==30 and not results[0]['published'];assert results[1]['code']==0 and results[1]['published'];assert all(x['clean'] for x in results)
(r/'evidence/NACP-BACKUP.json').write_text(json.dumps({'cases':results,'host_model_only':True,'test_only_override':True},indent=2));print('NACP backup old fails30/new passes under exclusive-writer model.')
