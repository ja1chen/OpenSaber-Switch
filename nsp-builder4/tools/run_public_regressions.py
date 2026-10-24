#!/usr/bin/env python3
from pathlib import Path
import os,subprocess,json,hashlib,shutil,importlib.util,tempfile
ROOT=Path(__file__).resolve().parents[1]
BIN=ROOT/'builder/build-host/public-test'
results=[]
BASE=Path(tempfile.mkdtemp(prefix="public-regression-",dir=ROOT))
def need(c,m):
 if not c:raise RuntimeError(m)
def run(name,inputs=None,env=None,success=False):
 work=BASE/name
 need(not work.exists(),'Fresh test directory required: '+name)
 r=subprocess.run([str(BIN),str(inputs or ROOT/'inputs'),str(work)],env={**os.environ,"SABER_PUBLIC_EXCLUSIVE_WRITER":"1",**(env or {})},capture_output=True,text=True,timeout=120)
 (ROOT/'evidence'/f'test-{name}.log').write_text(r.stdout+r.stderr)
 published=list(work.rglob('*.nsp')) if work.exists() else []
 need((r.returncode==0)==success,'Unexpected status '+name)
 need(bool(published)==success,'Partial output published '+name)
 need('Tracked memory/handles cleared: yes' in r.stdout,'Cleanup '+name)
 results.append({'case':name,'exit_code':r.returncode,'published_nsp':bool(published),'cleanup':True})
 return work
good=run('valid',success=True)
spec=importlib.util.spec_from_file_location('public_verify',ROOT/'tools/verify_native_and_public.py'); verifier=importlib.util.module_from_spec(spec);spec.loader.exec_module(verifier)
structure=verifier.validate(good/'out/NONINSTALLABLE-PUBLIC-TEST.nsp')
(ROOT/'evidence/B4-STRUCTURE.json').write_text(json.dumps(structure,indent=2))
for n in [1,50,200,1000]:run('write-fail-'+str(n),env={'SABER_PUBLIC_FAIL_WRITE':str(n)})
for n in [1,100,1000]:run('cancel-'+str(n),env={'SABER_PUBLIC_CANCEL_TICK':str(n)})
for n in [1,2]:run('commit-fail-'+str(n),env={'SABER_PUBLIC_FAIL_COMMIT':str(n)})
bad=BASE/'corrupt-payload';shutil.copytree(ROOT/'inputs',bad)
p=bad/'romfs/game.pck'
with p.open('r+b') as f:f.seek(100);f.write(b'BAD!')
run('corrupt-input',inputs=bad)
pre=BASE/'existing';pre.mkdir();(pre/'KEEP.txt').write_text('Never overwrite user data.')
r=subprocess.run([str(BIN),str(ROOT/'inputs'),str(pre)],capture_output=True,text=True)
need(r.returncode!=0 and (pre/'KEEP.txt').read_text()=='Never overwrite user data.' and len(list(pre.iterdir()))==1,'Existing output mutated')
results.append({'case':'existing-output','exit_code':r.returncode,'unchanged':True})
(ROOT/'evidence/REGRESSIONS.json').write_text(json.dumps({'cases':results,'all_pass':True,'public_only':True,'no_device_execution':True},indent=2))
print(len(results),'public tests passed; no real keys or device operations.')
