#!/usr/bin/env python3
"""Checks the fixed NRO asset contract and shipped directory shortcut shape.
Does not execute nx-hbmenu or claim on-device discovery was observed.
"""
from pathlib import Path
import struct,json,hashlib,io
from PIL import Image
r=Path(__file__).resolve().parents[1];p=r/'release/Open-Saber-0.3.5-NSP-Builder4.nro';b=p.read_bytes()
assert b[16:20]==b'NRO0';s=struct.unpack_from('<I',b,24)[0];magic,version=struct.unpack_from('<4sI',b,s);assert magic==b'ASET' and version==0
ioff,isz,noff,nsz,roff,rsz=struct.unpack_from('<6Q',b,s+8)
for off,size in [(ioff,isz),(noff,nsz),(roff,rsz)]:assert off>=56 and size>0 and off+size<=len(b)-s
nacp=b[s+noff:s+noff+nsz];assert nsz==0x4000
assert nacp[:512].split(b'\0')[0]==b'Open Saber NSP Builder4'
assert nacp[0x3060:0x3070].split(b'\0')[0]==b'0.3.5-builder4'
im=Image.open(io.BytesIO(b[s+ioff:s+ioff+isz]));im.load();assert im.format=='JPEG' and im.size==(256,256)
folder='Open-Saber-0.3.5-NSP-Builder4';runtime=r/'dist/Open-Saber-0.3.5-NSP-Builder4-runtime';rel=Path('switch')/folder/(folder+'.nro');assert (runtime/rel).read_bytes()==b
result={'pass':True,'nro_sha256':hashlib.sha256(b).hexdigest(),'nro_asset_version':version,'icon_format':'JPEG','icon_size':[256,256],'nacp_size':nsz,'title':'Open Saber NSP Builder4','display_version':'0.3.5-builder4','sd_path':'sdmc:/'+str(rel),'directory_matches_nro_basename':True,'only_one_nro_in_app_folder':len(list((runtime/rel.parent).glob('*.nro')))==1,'actual_hbmenu_discovery_observed':False,'prior_failure_cause':'Not established: installed path and hbmenu version were not inspected. Current official hbmenu also has single-NRO fallback; basename mismatch alone is not proof.','sources':['https://github.com/switchbrew/nx-hbmenu/blob/master/common/menu-entry.c#L212-L269','https://github.com/switchbrew/nx-hbmenu/blob/master/common/menu-list.c#L159-L202']}
(r/'evidence/HBMENU-ASSET-LAYOUT.json').write_text(json.dumps(result,indent=2));print(json.dumps(result,indent=2))
