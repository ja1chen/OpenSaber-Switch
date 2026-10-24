#!/usr/bin/env python3
"""Old/new full pack and odd-size standalone RomFS under dirty-extension model."""
from pathlib import Path
import subprocess,os,json,tempfile,struct
r=Path(__file__).resolve().parents[1];b=r/'builder';o=b/'build-host';tmp=Path(tempfile.mkdtemp(prefix='padding-model-',dir=r))
flags=['-O2','-std=gnu11','-ffunction-sections','-fdata-sections','-D_FILE_OFFSET_BITS=64','-D_DEFAULT_SOURCE','-DMBEDTLS_CONFIG_FILE="saber_mbedconfig.h"','-I'+str(b),'-I'+str(b/'vendor'),'-I'+str(b/'vendor/mbedtls/include')]
subprocess.run(['cc',*flags,'-DPACK_VENDOR','-include',str(b/'guard.h'),'-c',str(r/'tests/fixtures/romfs-b3.c'),'-o',str(tmp/'old-romfs.o')],check=True)
common=[p for p in o.glob('*.o') if p.name not in ['app-romfs.o','host_main.o','old-npdm.o']]
results=[]
def gaps(data):
 hd,dh,dhs,dt,dts,fh,fhs,ft,fts,base=struct.unpack_from('<10Q',data)
 used=[(0,hd),(dh,dh+dhs),(dt,dt+dts),(fh,fh+fhs),(ft,ft+fts)];off=0
 while off<fts:
  parent,sib,start,size,hlink,nl=struct.unpack_from('<IIQQII',data,ft+off);used.append((base+start,base+start+size));off=(off+32+nl+3)&~3
 end=0;out=[]
 for lo,hi in sorted(used):
  assert lo>=end and hi<=len(data)
  if lo>end:out.append({'start':end,'size':lo-end,'zero':not any(data[end:lo])})
  end=hi
 if end<len(data):out.append({'start':end,'size':len(data)-end,'zero':not any(data[end:])})
 return out
for kind,obj in [('old',tmp/'old-romfs.o'),('new',o/'app-romfs.o')]:
 full=tmp/(kind+'-public');subprocess.run(['cc',*map(str,common),str(o/'host_main.o'),str(obj),'-Wl,--gc-sections','-o',str(full)],check=True)
 mini=tmp/(kind+'-romfs');subprocess.run(['cc',*flags,str(r/'tests/romfs_padding_harness.c'),*map(str,common),str(obj),'-Wl,--gc-sections','-o',str(mini)],check=True)
 for mode in ['strict','poison']:
  env={**os.environ,'SABER_PUBLIC_EXCLUSIVE_WRITER':'1'}
  if mode=='poison':env['SABER_PUBLIC_POISON_HOLES']='1'
  work=tmp/(kind+'-'+mode+'-pack');p=subprocess.run([str(full),str(r/'inputs'),str(work)],env=env,capture_output=True,text=True,timeout=120)
  assert p.returncode==(62 if kind=='old' and mode=='strict' else 0),(kind,mode,p.stdout,p.stderr)
  if p.returncode==0:
   romfs=list((work/'temp').glob('*_ivfc_lvl6'));assert len(romfs)==2,[str(x) for x in (work/'temp').iterdir()]
   found=[g for f in romfs for g in gaps(f.read_bytes()) if not g['zero']]
   assert sum(g['size'] for g in found)==(864 if kind=='old' else 0),found
  else:found=[];assert not list(work.rglob('*.nsp'))
  results.append({'case':kind+'-'+mode+'-full','code':p.returncode,'nonzero_gap_bytes':sum(g['size'] for g in found)})
  (r/'evidence'/('padding-'+kind+'-'+mode+'.log')).write_text(p.stdout+p.stderr)
 for shape in ['odd','empty']:
  inp=tmp/(kind+'-'+shape);inp.mkdir();(inp/'subdir').mkdir()
  if shape=='odd':
   for name,size in [('a.bin',3),('b.bin',17),('c.bin',1)]: (inp/name).write_bytes(bytes([size])*size)
  dest=tmp/(kind+'-'+shape+'.romfs');p=subprocess.run([str(mini),str(inp),str(dest)],env={**os.environ,'SABER_PUBLIC_POISON_HOLES':'1'},capture_output=True,text=True)
  assert p.returncode==0,(kind,shape,p.stdout,p.stderr)
  gg=gaps(dest.read_bytes());dirty=[g for g in gg if not g['zero']]
  assert bool(dirty)==(kind=='old')
  if shape=='odd' and kind=='old':assert {432,13,15,3}<={g['size'] for g in dirty},dirty
  results.append({'case':kind+'-'+shape,'all_padding_zero':not dirty,'gaps':gg})
(r/'evidence/PADDING-MODEL.json').write_text(json.dumps({'all_pass':True,'host_model_only':True,'cases':results,'work':str(tmp)},indent=2));print('Padding regressions: PASS; old strict rejects, old dirty model leaks 864 bytes, new dirty model zero; odd-size and empty fixtures covered.');print(tmp)
