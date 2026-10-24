#!/usr/bin/env python3
"""Prove the real precompile entry point rejects exact Builder2 NPDM."""
from pathlib import Path
import json, shutil, subprocess, sys, tempfile
root=Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix='saber-gate-') as d:
    t=Path(d)
    for p in ['builder','tools','inputs/exefs','evidence']:
        (t/p).mkdir(parents=True,exist_ok=True)
    shutil.copy2(root/'builder/build.py',t/'builder/build.py')
    shutil.copy2(root/'tools/validate_npdm.py',t/'tools/validate_npdm.py')
    shutil.copy2(root/'tests/fixtures/main-builder2.npdm',t/'inputs/exefs/main.npdm')
    r=subprocess.run([sys.executable,str(t/'builder/build.py'),'host'],capture_output=True,text=True)
    report=json.loads((t/'evidence/NPDM-BUILD-GATE.json').read_text())
    assert r.returncode!=0 and not report['pass']
    assert len(report['errors'])==2 and all('HandleTable reserved bits' in e for e in report['errors'])
    assert 'NPDM semantic gate rejected' in r.stderr
    assert not (t/'builder/build-host').exists()
    out={'pass':True,'old_exact_fixture_rejected':True,'rejected_before_compiler_or_manifest':True,'errors':report['errors']}
    (root/'evidence/OLD-BUILD-GATE-REJECTED.json').write_text(json.dumps(out,indent=2))
    print('Actual build entry point rejected original Builder2 metadata before compilation: PASS')
