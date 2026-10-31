#!/usr/bin/env bash
# Build the pinned host-only Joy-Con dependency into the current workspace.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[ "$(uname -s)" = Darwin ] || { echo 'macOS is required.' >&2; exit 2; }
CACHE="$ROOT/build/intermediate/current/camera-deps"
python3 "$ROOT/native/workspace.py" "$CACHE"
PREFIX="$CACHE/sdl3"
VERSION=3.4.18
SHA=c4b08b950bd29d83caae0ab8d884298d27046a9d30700fb42841c50992665c90
if [ -f "$PREFIX/lib/libSDL3.0.dylib" ] && [ -f "$PREFIX/source.sha256" ] && [ "$(cat "$PREFIX/source.sha256")" = "$SHA" ]; then exit 0; fi
command -v cmake >/dev/null || { echo 'CMake is required to build the local camera controller dependency.' >&2; exit 2; }
mkdir -p "$CACHE"
ARCHIVE="$CACHE/SDL.tar.gz"
if [ ! -f "$ARCHIVE" ]; then
  if [ -n "${OPENSABER_SDL_ARCHIVE:-}" ]; then
    cp "$OPENSABER_SDL_ARCHIVE" "$ARCHIVE"
  else
    curl -fL --connect-timeout 20 --max-time 180 --retry 2 \
      "https://codeload.github.com/libsdl-org/SDL/tar.gz/refs/tags/release-$VERSION" -o "$ARCHIVE.download"
    mv "$ARCHIVE.download" "$ARCHIVE"
  fi
fi
ACTUAL="$(shasum -a 256 "$ARCHIVE" | awk '{print $1}')"
[ "$ACTUAL" = "$SHA" ] || { echo 'SDL source checksum mismatch.' >&2; exit 2; }
if [ ! -d "$CACHE/SDL-release-$VERSION" ]; then tar -xzf "$ARCHIVE" -C "$CACHE"; fi
cmake -S "$CACHE/SDL-release-$VERSION" -B "$CACHE/sdl3-build" \
  -DCMAKE_INSTALL_PREFIX="$PREFIX" -DCMAKE_BUILD_TYPE=Release -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 \
  -DSDL_SHARED=ON -DSDL_STATIC=OFF -DSDL_TEST_LIBRARY=OFF -DSDL_TESTS=OFF -DSDL_EXAMPLES=OFF
cmake --build "$CACHE/sdl3-build" -j 8
cmake --install "$CACHE/sdl3-build"
printf '%s\n' "$SHA" > "$PREFIX/source.sha256"
