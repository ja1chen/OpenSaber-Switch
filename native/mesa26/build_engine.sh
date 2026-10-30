#!/usr/bin/env bash
# Compile the verified overlay with the new SDK. Does not install or deploy.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
CURRENT="$ROOT/build/intermediate/current/native"
NX_ENGINE_DIR="${NX_ENGINE_DIR:-$CURRENT/engine}"
NX_MESA26_PREFIX="${NX_MESA26_PREFIX:-$CURRENT/mesa-sdk}"
NX_MESA26_OUT="${NX_MESA26_OUT:-$CURRENT/mesa-return}"
python3 "$ROOT/native/workspace.py" "$NX_ENGINE_DIR" "$NX_MESA26_PREFIX" "$NX_MESA26_OUT"
[ -d "$NX_MESA26_PREFIX" ] || { echo 'Mesa SDK workspace is missing.' >&2; exit 1; }
: "${DEVKITPRO:?Set pinned DEVKITPRO}"
export NX_ENGINE_DIR NX_MESA26_PREFIX
if [ -e "$NX_MESA26_OUT" ]; then echo 'Native return output already exists' >&2; exit 1; fi
python3 "$ROOT/native/verify_engine.py" --engine "$NX_ENGINE_DIR"
mkdir -p "$NX_MESA26_OUT"
export PATH="/opt/saber-python/bin:${DEVKITPRO:?Set pinned DEVKITPRO}/tools/bin:$DEVKITPRO/devkitA64/bin:$PATH"
python3 "$ROOT/native/verify_toolchain.py" > "$NX_MESA26_OUT/toolchain.json"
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
