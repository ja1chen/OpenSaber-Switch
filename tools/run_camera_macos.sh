#!/usr/bin/env bash
# Explicitly start the local macOS camera and the composed desktop game.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
[ "$(uname -s)" = Darwin ] || { echo 'macOS is required.' >&2; exit 1; }
REFRESH=0
BUILD_ONLY=0
for arg in "$@"; do
  case "$arg" in
    --refresh) REFRESH=1 ;;
    --build-only) BUILD_ONLY=1 ;;
    *) echo 'Usage: bash tools/run_camera_macos.sh [--refresh] [--build-only]' >&2; exit 2 ;;
  esac
done
if [ -z "${GODOT:-}" ]; then source "$ROOT/tools/local-env.sh"; fi
[ -x "$GODOT" ] || { echo 'Set GODOT to the pinned Godot editor.' >&2; exit 1; }
CAMERA_MODE="${OPENSABER_CAMERA_MODE:-position}"
case "$CAMERA_MODE" in position|visual) ;; *) echo 'OPENSABER_CAMERA_MODE must be position or visual.' >&2; exit 2 ;; esac
GAME_ARGS=(--camera)
if [ "$CAMERA_MODE" = visual ]; then GAME_ARGS+=(--camera-visual); fi
CURRENT="$ROOT/build/intermediate/current"
PROJECT="$CURRENT/camera-project"
APP="$CURRENT/camera-app/OpenSaberCamera.app"
python3 native/workspace.py "$PROJECT" "$APP"
if pgrep -f "$APP/Contents/MacOS/OpenSaberCamera" >/dev/null || pgrep -f "[G]odot.*--path $PROJECT" >/dev/null; then
  echo 'Close the running camera and game windows before refreshing the desktop project.' >&2; exit 1
fi
if [ -e "$PROJECT" ]; then
  [ "$REFRESH" = 1 ] || { echo 'Camera project already exists. Use --refresh to replace only the generated desktop project.' >&2; exit 1; }
  [ ! -L "$PROJECT" ] || { echo 'Refusing a symlinked desktop project.' >&2; exit 1; }
  rm -rf -- "$PROJECT"
fi
bash tools/prepare_camera_sdl.sh
SDL_PREFIX="$CURRENT/camera-deps/sdl3"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$APP/Contents/Resources"

cp apps/macos/camera/Info.plist "$APP/Contents/Info.plist"
swift build --package-path apps/macos/camera --scratch-path "$CURRENT/camera-swift" -c release -Xlinker -rpath -Xlinker @executable_path/../Frameworks
BIN_DIR="$(swift build --package-path apps/macos/camera --scratch-path "$CURRENT/camera-swift" -c release --show-bin-path)"
cp "$BIN_DIR/OpenSaberCamera" "$APP/Contents/MacOS/OpenSaberCamera"
cp "$SDL_PREFIX/lib/libSDL3.0.dylib" "$APP/Contents/Frameworks/libSDL3.0.dylib"
cp "$SDL_PREFIX/share/licenses/SDL3/LICENSE.txt" "$APP/Contents/Resources/SDL-LICENSE.txt"
install_name_tool -id @rpath/libSDL3.0.dylib "$APP/Contents/Frameworks/libSDL3.0.dylib"
codesign --force --sign - "$APP/Contents/Frameworks/libSDL3.0.dylib" >/dev/null
codesign --force --sign - "$APP" >/dev/null
"$APP/Contents/MacOS/OpenSaberCamera" --check-runtime
python3 tools/build.py compose --output "$PROJECT"
SDL_JOYSTICK_HIDAPI=0 SDL_JOYSTICK_IOKIT=0 SDL_JOYSTICK_MFI=0 "$GODOT" --headless --path "$PROJECT" --editor --import
if [ "$BUILD_ONLY" = 1 ]; then
  echo "Camera helper and desktop game built; no camera or controller was opened."
  exit 0
fi
if [ "${OPENSABER_CAMERA_DIAGNOSTICS:-0}" = 1 ]; then
  : > "$CURRENT/camera-performance.log"
  : > "$CURRENT/camera-errors.log"
  open -n --env OPENSABER_CAMERA_MODE="$CAMERA_MODE" --env OPENSABER_CAMERA_DIAGNOSTICS=1 --stdout "$CURRENT/camera-performance.log" --stderr "$CURRENT/camera-errors.log" "$APP"
else
  open -n --env OPENSABER_CAMERA_MODE="$CAMERA_MODE" "$APP"
fi
echo 'Close the OpenSaber Camera window to stop camera capture.'
if [ "${OPENSABER_CAMERA_DIAGNOSTICS:-0}" = 1 ]; then
  "$GODOT" --max-fps 60 --path "$PROJECT" -- "${GAME_ARGS[@]}" 2>&1 | tee "$CURRENT/camera-game-performance.log"
else
  "$GODOT" --max-fps 60 --path "$PROJECT" -- "${GAME_ARGS[@]}"
fi
