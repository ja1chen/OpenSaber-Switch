#!/usr/bin/env bash
# Linux/devkitPro guest only; no host installations, services, or device writes.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
: "${MESA26_SOURCE:?Set extracted, pinned Mesa source path}"
: "${MESA26_BUILD:?Set fresh Mesa build path}"
: "${MESA26_STAGE:?Set fresh staging path}"
export PATH="/opt/saber-python/bin:$PATH"
export MESA_GIT_SHA1_OVERRIDE="$(python3 "$HERE/identity.py" "$MESA26_BUILD-identity.json")"
meson setup "$MESA26_BUILD" "$MESA26_SOURCE" \
 --cross-file "$HERE/switch_cross_file.txt" \
 --default-library=static --prefix=/opt/devkitpro/portlibs/switch --libdir=lib \
 --buildtype=release -Doptimization=2 -Db_lto=false -Db_ndebug=true \
 -Dvulkan-drivers= -Dgallium-drivers=nouveau -Dgallium-rusticl=false \
 -Dplatforms=switch -Degl-native-platform=switch -Dglx=disabled -Degl=enabled \
 -Dopengl=true -Dgles1=disabled -Dgles2=enabled -Dvideo-codecs= \
 -Dshader-cache=enabled -Dxmlconfig=enabled -Dexpat=enabled -Dtools=[] \
 -Dllvm=disabled -Dshared-llvm=disabled -Dcpp_rtti=false -Dbuild-tests=false
ninja -C "$MESA26_BUILD" -j4
meson install -C "$MESA26_BUILD" --destdir "$MESA26_STAGE"
