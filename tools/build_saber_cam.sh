#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT="$ROOT/apps/ios/SaberCam/SaberCam.xcodeproj"
DERIVED_DATA="${SABER_CAM_DERIVED_DATA:-$ROOT/build/intermediate/current/saber-cam-ios}"

# Respect an explicitly selected Xcode. The system selection may point to the
# standalone Command Line Tools even when Xcode is installed.
if [[ -z "${DEVELOPER_DIR:-}" ]] && ! xcodebuild -version >/dev/null 2>&1 \
    && [[ -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

if [[ -n "${APP_TEAM_ID:-}" ]]; then set -- "APP_TEAM_ID=$APP_TEAM_ID" "$@"; fi
if [[ -n "${APP_BUNDLE_ID:-}" ]]; then set -- "APP_BUNDLE_ID=$APP_BUNDLE_ID" "$@"; fi

# Later explicit xcodebuild arguments take precedence over the environment.
exec xcodebuild -project "$PROJECT" -scheme SaberCam -derivedDataPath "$DERIVED_DATA" "$@"
