#!/usr/bin/env bash
# Build current sources with Apple Container; never deploy or commit.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
if [ "$#" -lt 1 ] || [ "$#" -gt 2 ] || { [ "$#" -eq 2 ] && [ "$2" != '--clean' ]; }; then
  echo 'Usage: bash tools/rebuild_switch.sh <display-version> [--clean]' >&2
  exit 2
fi
VERSION="$1"
CURRENT="$ROOT/build/intermediate/current"
IMAGE=opensaber-native:current
command -v container >/dev/null
python3 - "$VERSION" <<'PY'
import sys
sys.path.insert(0, 'apps/switch/packaging')
from verify_nro import c_text
c_text(sys.argv[1], 16, 'version')
if sys.version_info < (3, 12):
    raise SystemExit('Host Python 3.12 or later is required')
PY
if [ -z "${GODOT:-}" ]; then source "$ROOT/tools/local-env.sh"; fi
[ -x "$GODOT" ] || { echo 'Set GODOT to the pinned editor executable.' >&2; exit 1; }
python3 tools/bootstrap.py
python3 native/workspace.py "$CURRENT/native"
if [ -e "$CURRENT" ]; then
  if [ "${2:-}" != '--clean' ]; then
    echo 'Current workspace exists. --clean deletes it, including native build outputs, logs, and any NRO inside; use it only when starting a full rebuild.' >&2; exit 1
  fi
  echo "Removing $CURRENT, including native build outputs, logs, and any NRO inside; Mesa and the engine will be rebuilt from source." >&2
  rm -rf -- "$CURRENT"
fi
mkdir -p "$CURRENT/logs"
OWN_SERVICE=0
cleanup() {
  result=$?
  trap - EXIT
  if [ "$OWN_SERVICE" = 1 ]; then container system stop || true; fi
  exit "$result"
}
trap cleanup EXIT
if ! container system status 2>/dev/null | grep -Eq '^status[[:space:]]+running'; then
  container system start --disable-kernel-install --timeout 30
  OWN_SERVICE=1
fi
run_logged() {
  name="$1"; shift
  echo "Starting $name"
  if "$@" > "$CURRENT/logs/$name.log" 2>&1; then
    echo "Passed $name"
  else
    result=$?
    tail -60 "$CURRENT/logs/$name.log" >&2
    echo "Failed $name; see $CURRENT/logs/$name.log" >&2
    return "$result"
  fi
}
run_logged environment container build --platform linux/amd64 --cpus 4 --memory 6G --progress plain -t "$IMAGE" -f native/mesa26/Containerfile native/mesa26
run_logged engine-source python3 native/restore_engine.py
run_logged mesa-source python3 native/mesa26/prepare_source.py
run_logged native container run --rm --platform linux/amd64 --cpus 4 --memory 8G -v "$ROOT:/src" -w /src "$IMAGE" /bin/bash -c 'set -euo pipefail; python3 native/verify_toolchain.py; bash native/mesa26/build_mesa.sh; python3 native/mesa26/prepare_sdk.py; bash native/mesa26/build_engine.sh'
run_logged compose python3 tools/build.py compose
run_logged export python3 tools/build.py export --godot "$GODOT"
run_logged tests python3 tools/build.py test --godot "$GODOT" --pck "$CURRENT/game.pck"
run_logged assemble python3 tools/build.py assemble --program-nro "$CURRENT/native/mesa-return/native-program.nro" --pck "$CURRENT/game.pck" --output "$CURRENT/OpenSaber.nro" --version "$VERSION"
run_logged inspect python3 tools/build.py inspect "$CURRENT/OpenSaber.nro"
cat "$CURRENT/logs/inspect.log"
run_logged promote python3 tools/promote_nro.py
echo "Built and locally verified: $ROOT/build/final/OpenSaber.nro"
echo 'Switch deployment and hardware acceptance are separate steps.'
