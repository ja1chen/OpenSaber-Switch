#!/usr/bin/env python3
from pathlib import Path
import struct,hashlib,json
from validate_npdm import validate_npdm
ROOT=Path(__file__).resolve().parents[1]
def need(ok,msg):
 if not ok:raise ValueError(msg)
def U(fmt,b,o=0):return struct.unpack_from('<'+fmt,b,o)
p=ROOT/'release/Open-Saber-0.3.5-NSP-Builder4.nro';b=p.read_bytes();need(b[0x10:0x14]==b'NRO0','NRO magic');size=U('I',b,0x18)[0];need(b[size:size+4]==b'ASET','ASET magic')
ro,rs=U('QQ',b,size+40);rom=b[size+ro:size+ro+rs];need(len(rom)==rs,'RomFS bounds');hd,dh,dhs,dt,dts,fh,fhs,ft,fts,data=U('10Q',rom)
need(hd==80,'RomFS header')
def directory(o,visited=None):
 visited=set() if visited is None else visited;need(o not in visited and o<dts,'Directory cycle/bounds');visited.add(o)
 parent,sibling,child,file,hashlink,nl=U('6I',rom,dt+o);name=rom[dt+o+24:dt+o+24+nl].decode();need('/' not in name,'Name')
 if o==0:return ''
 return directory(parent,visited)+name+'/'
files={};off=0;npdm_semantics=None
while off<fts:
 parent,sibling,start,length,hashlink,nl=U('IIQQII',rom,ft+off);name=rom[ft+off+32:ft+off+32+nl].decode();path=directory(parent)+name;need(path not in files and 0<=data+start<=len(rom) and length<=len(rom)-data-start,'File bounds');raw=rom[data+start:data+start+length];
 if path=='payload/exefs/main.npdm':
  npdm_semantics=validate_npdm(raw,0x0100d07a5abe0000);need(npdm_semantics['pass'],'Embedded NPDM semantic gate')
 files[path]={'size':length,'sha256':hashlib.sha256(raw).hexdigest()};off=(off+32+nl+3)&~3
manifest=json.loads((ROOT/'evidence/PAYLOAD.json').read_text());expected={'payload/'+x['path']:{'size':x['size'],'sha256':x['sha256']} for x in manifest};need(files==expected,'Embedded payload mismatch')
no,nl=U('QQ',b,size+24);nacp=b[size+no:size+no+nl];need(len(nacp)==16384 and nacp[0x3060:0x306e]==b'0.3.5-builder4','Builder display version')
result={'nro_sha256':hashlib.sha256(b).hexdigest(),'bytes':len(b),'build_id':b[0x40:0x54].hex(),'exact_payload':files,'full_game_embedded':True,'sd_nro_forwarder':False,'no_device_execution':True,'npdm_semantics':npdm_semantics}
(ROOT/'evidence/EMBEDDED035.json').write_text(json.dumps(result,indent=2));print(json.dumps(result,indent=2))
