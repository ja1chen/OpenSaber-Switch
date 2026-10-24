#!/usr/bin/env python3
from pathlib import Path
import subprocess,tempfile,json,os
r=Path(__file__).resolve().parents[1];b=r/'builder';tmp=Path(tempfile.mkdtemp(prefix='extent-model-',dir=r));exe=tmp/'guard-test'
subprocess.run(['cc','-O2','-std=gnu11','-D_FILE_OFFSET_BITS=64','-I'+str(b),str(r/'tests/guard_extent_harness.c'),str(b/'guard.c'),'-o',str(exe)],check=True)
env={k:v for k,v in os.environ.items() if not k.startswith('SABER_PUBLIC_')};res=[]
for case in ['readonly-seek','rbplus-overwrite','rbplus-hole','wb-hole','readonly-write','overflow','explicit-zero']:
 p=subprocess.run([str(exe),case,str(tmp/(case+'.dat'))],env=env,capture_output=True,text=True);assert p.returncode==0,(case,p.stdout,p.stderr);res.append({'case':case,'pass':True,'output':p.stdout.strip()})
(r/'evidence/GUARD-EXTENTS.json').write_text(json.dumps({'all_pass':True,'host_only':True,'cases':res},indent=2));print('7 guard extent tests: PASS')
