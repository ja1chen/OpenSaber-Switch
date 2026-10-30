#!/usr/bin/env python3
"""Fail-closed faults against the final actual NRO; never execute it."""
from pathlib import Path
import json,struct,subprocess,sys
if not __debug__:raise SystemExit('Verification requires Python without -O')
R=Path(__file__).resolve().parents[1];sys.path.insert(0,str(R.parent/'apps/switch/packaging'))
import validate_candidate032 as v
S=Path(sys.argv[1]);p=S/'Open-Saber-Switch-0.3.2-dev.nro';data=p.read_bytes()
valid=v.validate(data);parsed=v.v.parse_nro(data,require_pinned_program=False)
def edit(off,value):
    copy=bytearray(data);copy[off:off+len(value)]=value;return bytes(copy)
program_size=len(parsed['program']);off=parsed['offsets']
faults={'empty':b'','truncate_header':data[:64],'truncate_tail':data[:-1],
 'trailing_data':data+b'X','wrong_nro_magic':edit(0x10,b'BAD!'),
 'unknown_flags':edit(0x1c,struct.pack('<I',1)),
 'unaligned_segment':edit(0x28,struct.pack('<I',1)),
 'bad_aset':edit(program_size,b'NOPE'),
 'overlap_assets':edit(program_size+8,struct.pack('<Q',0)),
 'native_byte_corrupt':edit(0x1000,bytes([data[0x1000]^1])),
 'icon_byte_corrupt':edit(off['icon']['offset']+20,bytes([data[off['icon']['offset']+20]^1])),
 'nacp_version_corrupt':edit(off['nacp']['offset']+0x3060,b'X'),
 'romfs_magic_corrupt':edit(off['romfs']['offset'],b'BAD!')}
results={}
for name,bad in faults.items():
    try:v.validate(bad)
    except (ValueError,AssertionError,struct.error) as e:results[name]=str(e)
    else:raise AssertionError('Accepted malformed candidate: '+name)
optimized=subprocess.run([sys.executable,'-O',str(R.parent/'apps/switch/packaging/validate_candidate032.py'),str(p)],capture_output=True)
assert optimized.returncode!=0 and b'without -O' in optimized.stderr
result={'baseline_pass':valid,'rejected_faults':results,'fault_count':len(results),'optimized_python_rejected':True,'hardware_executed':False}
(S/'nro-negative-tests.json').write_text(json.dumps(result,indent=2)+'\n')
print('NRO_NEGATIVES_PASS',len(results))
