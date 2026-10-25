#!/usr/bin/env python3
"""Offline build of fixed approved HBP crypto/core plus our bounded wrapper."""
from pathlib import Path
import os, subprocess, argparse, hashlib, json, concurrent.futures, sys
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"tools"))
from validate_npdm import validate_npdm
ROOT=Path(__file__).resolve().parent
DK=Path(os.environ.get('DEVKITPRO',str(ROOT.parents[1]/'switch-audio-queue/native/toolchain/imagefs/opt/devkitpro')))
APP='sha aes utils filepath ConvertUTF nca romfs pfs0 ivfc nacp npdm cnmt rsa'.split()
CRYPTO='aes aesni arc4 asn1parse asn1write base64 bignum blowfish camellia ccm cipher cipher_wrap cmac ctr_drbg des dhm ecdh ecdsa ecjpake ecp ecp_curves entropy entropy_poll error gcm gf128mul havege hmac_drbg md md2 md4 md5 md_wrap memory_buffer_alloc oid padlock pem pk pk_wrap pkcs12 pkcs5 pkparse pkwrite platform ripemd160 rsa sha1 sha256 sha512 threading timing version version_features xtea'.split()
def main():
 p=argparse.ArgumentParser();p.add_argument('target',choices=['host','nx']);args=p.parse_args();nx=args.target=='nx'
 report=validate_npdm((ROOT.parent/'inputs/exefs/main.npdm').read_bytes(),0x0100d07a5abe0000)
 (ROOT.parent/'evidence/NPDM-BUILD-GATE.json').write_text(json.dumps(report,indent=2))
 if not report['pass']:raise RuntimeError('NPDM semantic gate rejected: '+ '; '.join(report['errors']))
 manifest=json.loads((ROOT.parent/'evidence/PAYLOAD.json').read_text())
 lines=['#include <stdint.h>','typedef struct {const char *path; uint64_t size; unsigned char sha[32];} Payload;','static const Payload payload[]={']
 for item in manifest:
  data=(ROOT.parent/'inputs'/item['path']).read_bytes()
  if len(data)!=item['size'] or hashlib.sha256(data).hexdigest()!=item['sha256']:raise RuntimeError('Payload hash mismatch: '+item['path'])
  lines.append('{ '+json.dumps(item['path'])+', '+str(item['size'])+', {'+','.join('0x'+item['sha256'][i:i+2] for i in range(0,64,2))+'}},')
 lines+=['};','#define PAYLOAD_COUNT (sizeof(payload)/sizeof(payload[0]))']
 if (ROOT/'payload_manifest.h').read_text()!='\n'.join(lines)+'\n':raise RuntimeError('Compiled payload manifest differs from verified inputs')
 out=ROOT/('build-'+args.target);out.mkdir(exist_ok=True)
 cc=str(DK/'devkitA64/bin/aarch64-none-elf-gcc') if nx else 'cc'
 env={**os.environ,'DEVKITPRO':str(DK)}
 flags=['-Werror=dangling-else','-O2','-std=gnu11','-ffunction-sections','-fdata-sections','-D_FILE_OFFSET_BITS=64','-D_DEFAULT_SOURCE','-DMBEDTLS_CONFIG_FILE="saber_mbedconfig.h"','-I'+str(ROOT),'-I'+str(ROOT/'vendor/mbedtls/include')]
 if nx:flags+=['-D__SWITCH__','-DMBEDTLS_NO_PLATFORM_ENTROPY','-DMBEDTLS_ENTROPY_HARDWARE_ALT','-march=armv8-a','-mtune=cortex-a57','-mtp=soft','-fPIC','-I'+str(DK/'libnx/include')]
 jobs=[]
 for name in APP:jobs.append((ROOT/'vendor'/f'{name}.c',out/f'app-{name}.o',True))
 for name in CRYPTO:jobs.append((ROOT/'vendor/mbedtls/library'/f'{name}.c',out/f'crypto-{name}.o',True))
 for name in ['guard','pack','nx_main' if nx else 'host_main']:jobs.append((ROOT/f'{name}.c',out/f'{name}.o',False))
 def compile(job):
  src,obj,vendor=job;cmd=[cc,*flags]
  if vendor:cmd+=['-DPACK_VENDOR','-include',str(ROOT/'guard.h')]
  cmd+=['-c',str(src),'-o',str(obj)]
  r=subprocess.run(cmd,env=env,capture_output=True,text=True)
  (out/(obj.name+'.log')).write_text(r.stdout+r.stderr)
  if r.returncode:raise RuntimeError(f'Compile failed: {src}; see {obj.name}.log')
 with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:list(pool.map(compile,jobs))
 executable=out/('saber-nsp-builder.elf' if nx else 'public-test')
 gc_flag='-Wl,-dead_strip' if not nx and sys.platform=='darwin' else '-Wl,--gc-sections'
 cmd=[cc,*[str(j[1]) for j in jobs],gc_flag,'-o',str(executable)]
 if nx:cmd+=['-fPIC','-march=armv8-a','-mtune=cortex-a57','-mtp=soft','-specs='+str(DK/'libnx/switch.specs'),'-L'+str(DK/'libnx/lib'),'-lnx','-lm','-Wl,-Map,'+str(out/'builder.map')]
 r=subprocess.run(cmd,env=env,capture_output=True,text=True);(out/'link.log').write_text(r.stdout+r.stderr)
 if r.returncode:raise RuntimeError('Link failed; see '+str(out/'link.log'))
 print(executable,hashlib.sha256(executable.read_bytes()).hexdigest())
if __name__=='__main__':main()
