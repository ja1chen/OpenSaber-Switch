#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
NX_ENGINE_DIR="${NX_ENGINE_DIR:-$ROOT/../build/intermediate/current/native/engine}"
python3 "$ROOT/workspace.py" "$NX_ENGINE_DIR"
if [ -n "${NX_MESA26_PREFIX:-}" ]; then python3 "$ROOT/workspace.py" "$NX_MESA26_PREFIX"; fi
export NX_ENGINE_DIR
python3 "$ROOT/verify_engine.py" --engine "$NX_ENGINE_DIR"
: "${DEVKITPRO:?Set DEVKITPRO to the exact pinned devkitPro installation including Switch portlibs.}"
export DEVKITA64="$DEVKITPRO/devkitA64"
export PATH="$DEVKITPRO/tools/bin:$DEVKITA64/bin:$PATH"
export GODOT_VERSION_STATUS=dev7
flags=(platform=nx arch=arm64 target=template_release production=yes optimize=size lto=full debug_symbols=no rendering_device=no opengl3=yes module_csg_enabled=yes module_noise_enabled=yes)
disabled=(camera dds fbx gltf glslang gridmap hdr jolt_physics jsonrpc ktx lightmapper_rd meshoptimizer mobile_vr mono msdfgen objectdb_profiler openxr raycast theora tinyexr upnp vhacd visionos_xr webrtc webxr xatlas_unwrap)
for m in "${disabled[@]}"; do flags+=("module_${m}_enabled=no"); done
if [ -n "${NX_MESA26_PREFIX:-}" ]; then flags+=("nx_mesa26_prefix=$NX_MESA26_PREFIX"); fi
cd "$NX_ENGINE_DIR"
python3 -m SCons -j4 "${flags[@]}"
sha256sum bin/godot.nx.template_release.arm64.elf
