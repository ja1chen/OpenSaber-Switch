#!/bin/bash
# Run in the pinned Linux toolchain; does not install tools or connect to a device.
set -euo pipefail
export LC_ALL=C
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
: "${DEVKITPRO:?Set DEVKITPRO to the verified pinned devkitPro toolchain.}"
export DEVKITA64="$DEVKITPRO/devkitA64"
export PATH="$DEVKITPRO/tools/bin:$DEVKITA64/bin:$PATH"
OUT="$ROOT/build/engine-start1"
RETURN_ZIP="$ROOT/build/OpenSaber-engine-start1-return.zip"
if [ -e "$OUT" ] || [ -e "$RETURN_ZIP" ]; then
  echo 'Refusing to overwrite existing build evidence or return ZIP.' >&2
  exit 1
fi
sha256sum --quiet -c INPUT-SHA256.txt
python3 native/cloud-build/verify.py --source-only
mkdir -p "$OUT"
python3 native/cloud-build/verify.py --toolchain > "$OUT/toolchain-check.json"
{
  aarch64-none-elf-g++ --version
  aarch64-none-elf-ld --version
  python3 --version
  python3 -m SCons --version
} > "$OUT/toolchain.txt"
if bash native/build_native.sh 2>&1 | tee "$OUT/build.log"; then
  echo '{"build_exit":0}' > "$OUT/build-exit.json"
else
  build_exit=$?
  printf '{"build_exit":%s}\n' "$build_exit" > "$OUT/build-exit.json"
  exit "$build_exit"
fi
python3 native/cloud-build/verify.py --export-config "$OUT/scons-env.json"
cp native/engine/bin/godot.nx.template_release.arm64.elf "$OUT/"
elf2nro "$OUT/godot.nx.template_release.arm64.elf" "$OUT/native-program.nro"
aarch64-none-elf-readelf -h -n "$OUT/godot.nx.template_release.arm64.elf" > "$OUT/readelf.txt"
cp native/engine/modules/modules_enabled.gen.h "$OUT/"
cp native/engine/modules/register_module_types.gen.cpp "$OUT/"
cp native/OVERLAY-SHA256.json "$OUT/SOURCE-OVERLAY-SHA256.json"
cp native/evidence/Godot-LICENSE.txt native/evidence/Godot-COPYRIGHT.txt "$OUT/"
python3 native/cloud-build/verify.py --collect "$OUT"
