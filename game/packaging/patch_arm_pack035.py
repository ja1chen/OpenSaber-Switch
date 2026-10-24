#!/usr/bin/env python3
"""Shoulder mapping PCK delta; retain every non-script byte from 0.3.3."""
from pathlib import Path
import hashlib, json, struct, sys
import verify_nro as v
if not __debug__: raise SystemExit('Run without -O')
R=Path(__file__).resolve().parents[1]
BASE_HASH='c2cc3e0bae68c750fc4c7c4dd71b6c67616824ec063608d35ef9a990a4683f54'
CHANGED=('switch_adapter/original_bridge.gd','game/BeepSaber_Game.gd','game/LightSaber.gd','game/BeepCube/BeepCube.gd')
ADDED=('switch_adapter/virtual_arm_model.gd','switch_adapter/virtual_arm_score_guard.gd')
def unpack(raw):
    v.verify_pck(raw)
    base,directory=struct.unpack_from('<QQ',raw,24)
    count=struct.unpack_from('<I',raw,directory)[0];pos=directory+4;files={}
    for _ in range(count):
        length=struct.unpack_from('<I',raw,pos)[0];pos+=4
        name=raw[pos:pos+length].rstrip(b'\0').decode();pos+=length
        off,size,digest,flags=struct.unpack_from('<QQ16sI',raw,pos);pos+=36
        assert flags==0
        files[name]=raw[base+off:base+off+size]
    return files
def pack(original,files):
    base=struct.unpack_from('<Q',original,24)[0]
    out=bytearray(original[:base]);records=[]
    for name,body in files.items():
        out.extend(b'\0'*((-len(out))%16));off=len(out)-base
        out.extend(body);records.append((name,off,len(body),hashlib.md5(body).digest()))
    out.extend(b'\0'*((-len(out))%16));directory=len(out)
    struct.pack_into('<Q',out,32,directory)
    out.extend(struct.pack('<I',len(records)))
    for name,off,size,digest in records:
        text=name.encode();text+=b'\0'*((-len(text))%4)
        out.extend(struct.pack('<I',len(text))+text+struct.pack('<QQ16sI',off,size,digest,0))
    out.extend(b'\0'*((-len(out))%16))
    return bytes(out)
def main():
    source,project,target=map(Path,sys.argv[1:])
    original=source.read_bytes();assert v.sha256(original)==BASE_HASH
    files=unpack(original);new=dict(files)
    for name in CHANGED:
        new[name]=(project/name).read_bytes()
        assert new[name]!=files[name],name
    for name in ADDED:
        assert name not in files
        new[name]=(project/name).read_bytes()
    assert all(new[n]==files[n] for n in files if n not in CHANGED)
    body=pack(original,new);v.verify_pck(body);assert unpack(body)==new
    assert not target.exists();target.write_bytes(body)
    report={'base_pck_sha256':BASE_HASH,'pck_sha256':v.sha256(body),'file_count':len(new),'added':[{'path':n,'after':v.sha256(new[n])} for n in ADDED],'changed':[{ 'path':n,'before':v.sha256(files[n]),'after':v.sha256(new[n])} for n in CHANGED], 'unchanged_entries':len(files)-len(CHANGED),'all_non_script_resources_byte_identical':True,'hardware_verified':False}
    target.with_suffix('.delta.json').write_text(json.dumps(report,indent=2)+'\n')
    print(json.dumps(report,indent=2))
if __name__=='__main__':main()
