#!/usr/bin/env bash
# Linux/devkitPro guest only; no host installations, services, or device writes.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
CURRENT="$HERE/../../build/intermediate/current/native"
MESA26_SOURCE="${MESA26_SOURCE:-$CURRENT/mesa-source}"
MESA26_BUILD="${MESA26_BUILD:-$CURRENT/mesa-build}"
MESA26_STAGE="${MESA26_STAGE:-$CURRENT/mesa-stage}"
python3 "$HERE/../workspace.py" "$MESA26_SOURCE" "$MESA26_BUILD" "$MESA26_STAGE" "$MESA26_BUILD-identity.json"
[ -d "$MESA26_SOURCE" ] || { echo 'Mesa source workspace is missing.' >&2; exit 1; }
if [ -e "$MESA26_BUILD" ] || [ -e "$MESA26_STAGE" ] || [ -e "$MESA26_BUILD-identity.json" ]; then
 echo 'Refusing to overwrite Mesa build, staging or identity output.' >&2; exit 1
fi
mkdir -p "$(dirname "$MESA26_BUILD")" "$(dirname "$MESA26_STAGE")"
export PATH="/opt/saber-python/bin:$PATH"
MESA_GIT_SHA1_OVERRIDE="$(python3 "$HERE/identity.py" "$MESA26_BUILD-identity.json")"
export MESA_GIT_SHA1_OVERRIDE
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
