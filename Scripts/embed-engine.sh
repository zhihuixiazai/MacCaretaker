#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="${1:-${TARGET_BUILD_DIR:-}/$WRAPPER_NAME}"
mkdir -p "$APP/Contents/Helpers" "$APP/Contents/Resources/ThirdPartyNotices"
for component in status analyze; do
 test -x "$ROOT/Engine/Artifacts/$component-go" || { echo 'Run Scripts/build-engine.sh first' >&2; exit 1; }
 cp "$ROOT/Engine/Artifacts/$component-go" "$APP/Contents/Helpers/"
 codesign --force --options runtime --sign "${EXPANDED_CODE_SIGN_IDENTITY:--}" "$APP/Contents/Helpers/$component-go"
done
cp "$ROOT/Engine/EngineManifest.json" "$APP/Contents/Resources/EngineManifest.json"
cp -R "$ROOT/Engine/Notices/." "$APP/Contents/Resources/ThirdPartyNotices/"
cp "$ROOT/Engine/engine-lock.json" "$APP/Contents/Resources/engine-lock.json"

cp "$ROOT/App/Resources/USER_GUIDE.html" "$APP/Contents/Resources/USER_GUIDE.html"
