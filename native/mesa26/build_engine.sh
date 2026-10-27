#!/usr/bin/env bash
# Compile the verified overlay with the new SDK. Does not install or deploy.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
: "${NX_ENGINE_DIR:?Set independent restored engine directory}"
: "${NX_MESA26_PREFIX:?Set verified staged Mesa26 SDK}"
: "${NX_MESA26_OUT:?Set new native return directory}"
if [ -e "$NX_MESA26_OUT" ]; then echo 'Native return output already exists' >&2; exit 1; fi
mkdir -p "$NX_MESA26_OUT"
export PATH="/opt/saber-python/bin:${DEVKITPRO:?Set pinned DEVKITPRO}/tools/bin:$DEVKITPRO/devkitA64/bin:$PATH"
python3 - "$ROOT" "$NX_ENGINE_DIR" <<'PY'
import hashlib,json,sys
from pathlib import Path
root,engine=map(Path,sys.argv[1:])
for name,sha in json.loads((root/'native/OVERLAY-SHA256.json').read_text()).items():
 for path in (root/'native/overlay'/name,engine/name):
  if hashlib.sha256(path.read_bytes()).hexdigest()!=sha:raise SystemExit('Overlay mismatch: '+str(path))
PY
python3 "$ROOT/native/cloud-build/verify.py" --toolchain > "$NX_MESA26_OUT/toolchain.json"
bash "$ROOT/native/build_native.sh" 2>&1 | tee "$NX_MESA26_OUT/build.log"
cp "$NX_ENGINE_DIR/bin/godot.nx.template_release.arm64.elf" "$NX_MESA26_OUT/"
elf2nro "$NX_MESA26_OUT/godot.nx.template_release.arm64.elf" "$NX_MESA26_OUT/native-program.nro"
cp "$NX_ENGINE_DIR/modules/modules_enabled.gen.h" "$NX_ENGINE_DIR/modules/register_module_types.gen.cpp" "$NX_MESA26_OUT/"
cp "$ROOT/native/OVERLAY-SHA256.json" "$NX_MESA26_OUT/"
cp "$NX_MESA26_PREFIX/MESA26-BUILD.json" "$NX_MESA26_OUT/"
aarch64-none-elf-readelf -h -n "$NX_MESA26_OUT/godot.nx.template_release.arm64.elf" > "$NX_MESA26_OUT/readelf.txt"

cp "$NX_ENGINE_DIR/bin/godot.nx.template_release.arm64.map" "$NX_MESA26_OUT/godot-mesa26.map"
python3 - "$NX_ENGINE_DIR" "$NX_MESA26_OUT" <<'PY'
import json, sys
from pathlib import Path
engine, out = map(Path, sys.argv[1:])
raw = json.loads((engine / '.scons_env.json').read_text())
keys = ['platform', 'arch', 'target', 'production', 'optimize', 'lto', 'debug_symbols', 'rendering_device', 'opengl3', 'nx_mesa26_prefix']
selected = {k: raw[k] for k in keys}
selected.update({k: v for k, v in raw.items() if k.startswith('module_') and k.endswith('_enabled') and isinstance(v, bool)})
(out / 'scons-env.json').write_text(json.dumps(selected, indent=2) + '\n')
PY
python3 "$HERE/verify_native.py" --return-dir "$NX_MESA26_OUT" --output "$NX_MESA26_OUT/NATIVE-CHECK.json"
