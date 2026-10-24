#!/usr/bin/env python3
"""Fail-closed public-vector validation. Never reads keys or console data."""
from pathlib import Path
import struct,hashlib,json,ctypes,ctypes.util,sys,os
from cryptography.hazmat.primitives.ciphers import Cipher,algorithms,modes
from cryptography.hazmat.primitives import hashes as crypto_hashes
from cryptography.hazmat.primitives.asymmetric import rsa,padding
sys.path.insert(0,str(Path(__file__).resolve().parent))
from validate_npdm import validate_npdm
from verify_padding import verify_nsp
ROOT=Path(__file__).resolve().parents[1]
def need(ok,msg):
 if not ok:raise ValueError(msg)
def H(b):return hashlib.sha256(b).digest()
def U(fmt,b,o=0):return struct.unpack_from('<'+fmt,b,o)
def cut(b,o,n):need(0<=o<=len(b) and 0<=n<=len(b)-o,'out of bounds');return b[o:o+n]
def pfs(b):
 magic,n,ns,r=U('4sIII',b);need(magic==b'PFS0' and n<32 and ns<4096 and r==0,'PFS header')
 base=16+n*24+ns;names=cut(b,16+n*24,ns);out={};last=0
 for i in range(n):
  off,size,no,rr=U('QQII',b,16+i*24);need(off==last and rr==0 and no<ns,'PFS entry');end=names.find(b'\0',no);need(end>=0,'PFS name');name=names[no:end].decode();need('/' not in name and name not in out,'PFS path');out[name]=cut(b,base+off,size);last=off+size
 need(base+last==len(b),'PFS trailing bytes');return out
def romfs(b):
 hd,dh,dhs,dt,dts,fh,fhs,ft,fts,data=U('10Q',b);need(hd==80,'RomFS header');out={};off=0
 while off<fts:
  parent,sibling,start,size,hashlink,nl=U('IIQQII',b,ft+off);name=cut(b,ft+off+32,nl).decode();need(parent==0 and '/' not in name and name not in out,'Only flat frozen payload allowed');out[name]=cut(b,data+start,size);off=(off+32+nl+3)&~3
 need(off==fts,'RomFS file table size');return out
def decrypt_header(b):
 key=bytes(range(32));out=b''
 for i in range(6):
  dec=Cipher(algorithms.AES(key),modes.XTS(i.to_bytes(16,'big'))).decryptor();out+=dec.update(cut(b,i*512,512))+dec.finalize()
 return out
def native():
 elf=Path(os.environ.get('SABER_SOURCE_ELF',str(ROOT.parent/'switch-audio-queue/native-frozen034a/godot-0.3.4-audio1.elf'))).read_bytes();nso=(ROOT/'inputs/exefs/main').read_bytes()
 need(H(elf).hex()=='a8751a364ada8161f65654da8354f45f4e6788759a3242dbe67baad6a762b694','wrong ELF')
 need(nso[:4]==b'NSO0','NSO magic');phoff=U('Q',elf,32)[0];phsize,phnum=U('HH',elf,54);loads=[]
 for i in range(phnum):
  typ,flags,fo,va,pa,fs,ms,align=U('II6Q',elf,phoff+i*phsize)
  if typ==1:loads.append((fo,va,fs,ms))
 lib=ctypes.CDLL(ctypes.util.find_library('lz4'));lib.LZ4_decompress_safe.argtypes=[ctypes.c_void_p,ctypes.c_void_p,ctypes.c_int,ctypes.c_int]
 segments=[]
 for i,(fo,va,fs,ms) in enumerate(loads[:3]):
  no,addr,size=U('III',nso,16+i*16);compressed=U('I',nso,96+i*4)[0];raw=cut(nso,no,compressed);dst=ctypes.create_string_buffer(size)
  if U('I',nso,12)[0]&(1<<i):need(lib.LZ4_decompress_safe(raw,dst,len(raw),size)==size,'LZ4 size');decoded=dst.raw
  else:decoded=raw
  need(addr==va and size==fs and decoded==cut(elf,fo,fs),'ELF/NSO segment mismatch');need(H(decoded)==cut(nso,160+i*32,32),'NSO digest');segments.append({'index':i,'size':size,'sha256':H(decoded).hex()})
 shoff=U('Q',elf,40)[0];shsize,shnum=U('HH',elf,58);svcs=set()
 for i in range(shnum):
  _,typ,flags,addr,off,size,link,info,align,ents=U('II4QIIQQ',elf,shoff+i*shsize)
  if flags&4 and typ==1:
   sec=cut(elf,off,size)
   for (word,) in struct.iter_unpack('<I',sec[:len(sec)//4*4]):
    if word&0xffe0001f==0xd4000001:svcs.add((word>>5)&0xffff)
 prior=json.loads((ROOT/'evidence/INPUT_BASELINE032.json').read_text())
 need(sorted(svcs)==prior['npdm']['ACI0']['kernel_capabilities']['svcs'],'New native executable SVC/NPDM mismatch')
 npdm=(ROOT/'inputs/exefs/main.npdm').read_bytes();semantic=validate_npdm(npdm,0x0100d07a5abe0000);need(semantic['pass'],'NPDM semantic gate: '+str(semantic['errors']));need(H(npdm).hex()=='a3c771d7590079559d0f3b05f8bb957d4c5f5500338bc80c0f3f7b41d82657a0','NPDM differs from minimal audited permissions')
 nacp=(ROOT/'inputs/control/control.nacp').read_bytes();need(nacp[0x3060:0x3069]==b'0.3.5-dev','version');need(U('Q',nacp,0x3038)[0]==0x0100d07a5abe0000,'NACP title')
 return {'NSO_segments':segments,'actual_executable_SVCs':sorted(svcs),'NPDM_exact_audited_profile':True,'NPDM_semantics':semantic,'services':prior['npdm']['ACI0']['services'],'filesystem':'SD only 0x200000','version':'0.3.5-dev'}
def validate(path):
 outer=pfs(path.read_bytes());need(len(outer)==3,'Three NCAs only');records={};cnmt=None;files={};ncas=[];program_header=None
 for name,b in outer.items():
  need(name[:32]==H(b).hex()[:32],'NCA content id');head=decrypt_header(b);need(head[0x200:0x204]==b'NCA3','Header decrypt');need(U('Q',head,0x208)[0]==len(b),'NCA size');need(U('Q',head,0x210)[0]==0x0100d07a5abe0000,'NCA title');need(head[0x230:0x240]==bytes(16),'rights ID');need(head[0x300:0x340]==bytes(64),'Unused plaintext key area must be zero');typ=head[0x205];sections=[]
  if typ==0:program_header=head
  for i in range(4):
   start,end=U('II',head,0x240+i*16)
   if not start and not end:continue
   sec=cut(b,start*512,(end-start)*512);fh=cut(head,0x400+i*512,512);need(H(fh)==cut(head,0x280+i*32,32),'Section header hash');need(fh[4]==1,'Section not plaintext');sb=fh[8:]
   if fh[3]==2:
    block,always,ho,hs,po,ps=U('II4Q',sb,32);need(always==2,'PFS layers');hashes=cut(sec,ho,hs);data=cut(sec,po,ps);need(H(hashes)==sb[:32],'PFS master')
    for j in range((ps+block-1)//block):need(H(data[j*block:(j+1)*block])==cut(hashes,j*32,32),'PFS data block')
    # HBP includes 512 alignment in the PFS string-table size, not trailing data.
    ff=pfs(data)
   elif fh[3]==3:
    magic,ident,master,n=U('4I',sb);need(magic==0x43465649 and n==7 and master==32,'IVFC')
    levels=[]
    for j in range(6):
     o,s,ex,r=U('QQII',sb,16+j*24);need(ex==14 and r==0,'IVFC level');levels.append(cut(sec,o,s))
    need(H(levels[0])==sb[0xc0:0xe0],'IVFC master')
    for j in range(1,6):
     for k in range((len(levels[j])+16383)//16384):need(H(levels[j][k*16384:(k+1)*16384].ljust(16384,b"\0"))==cut(levels[j-1],k*32,32),'IVFC block')
    ff=romfs(levels[5])
   else:raise ValueError('Unexpected section format')
   for f,d in ff.items():
    if f.endswith('.cnmt'):cnmt=d
    else:need(f not in files,'Duplicate payload');files[f]=d
   sections.append({'index':i,'files':{f:{'bytes':len(d),'sha256':H(d).hex()} for f,d in ff.items()},'all_hashes':True})
  records[bytes.fromhex(name[:32])]={'hash':H(b),'size':len(b),'type':typ};ncas.append({'name':name,'type':typ,'sections':sections,'zero_key_area':True,'zero_rights_id':True})
 need(cnmt is not None and len(cnmt)==192 and H(cnmt[:-32])==cnmt[-32:],'CNMT digest');need(U('H',cnmt,0x10)[0]==2,'CNMT count')
 for i in range(2):
  rec=cnmt[0x30+i*56:0x30+(i+1)*56];content=records[rec[32:48]];need(content['hash']==rec[:32] and content['size']==int.from_bytes(rec[48:54],'little'),'CNMT content hash/size')
 expected={'main':'exefs/main','main.npdm':'exefs/main.npdm','game.pck':'romfs/game.pck','control.nacp':'control/control.nacp','icon_AmericanEnglish.dat':'control/icon_AmericanEnglish.dat'}
 need(set(files)==set(expected),'Unexpected payload or missing content')
 for name,rel in expected.items():
  original=(ROOT/'inputs'/rel).read_bytes()
  if name=='main.npdm':
   semantic=validate_npdm(files[name],0x0100d07a5abe0000);need(semantic['pass'],'Packed NPDM semantic gate: '+str(semantic['errors']))
   acid=U('I',original,0x78)[0];a=bytearray(files[name]);a[acid+0x100:acid+0x200]=original[acid+0x100:acid+0x200];need(a==original,'NPDM changed beyond public homebrew RSA modulus')
  else:need(files[name]==original,'Payload mismatch '+name)
 need(program_header is not None,'Program NCA missing')
 acid=U('I',files['main.npdm'],0x78)[0];modulus=cut(files['main.npdm'],acid+0x100,0x100)
 key=rsa.RSAPublicNumbers(65537,int.from_bytes(modulus,'big')).public_key()
 key.verify(program_header[0x100:0x200],program_header[0x200:0x400],padding.PSS(mgf=padding.MGF1(crypto_hashes.SHA256()),salt_length=32),crypto_hashes.SHA256())
 padding_report=verify_nsp(path.read_bytes(),{name:decrypt_header(b) for name,b in outer.items()},header_is_actual_public=True)
 need(padding_report['pass'],'NSP padding/extent gate failed: '+str(padding_report.get('error',padding_report.get('nonzero_padding_bytes'))))
 return {'padding_and_extent_gate':padding_report,'program_signature2_verified_against_npdm':True,'public_vector_only':True,'installable':False,'sha256':H(path.read_bytes()).hex(),'ncas':ncas,'CNMT_links_digest_valid':True,'exact_payloads':True,'contains_ticket_or_certificate':False,'packed_npdm_semantic_gate':semantic}
if __name__=='__main__':
 result={'native':native(),'public_pack':validate(Path(sys.argv[1]))};(ROOT/'evidence/STRUCTURE035.json').write_text(json.dumps(result,indent=2));print('Native inputs and complete public NSP structure: PASS. Not a console installation test.')
