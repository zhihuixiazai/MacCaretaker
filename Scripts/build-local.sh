#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
OUT="$ROOT/build"
APP="$OUT/MacCaretaker.app"
TARGET_ARCH="${TARGET_ARCH:-$(uname -m)}"
case "$TARGET_ARCH" in arm64|x86_64) ;; *) echo "Unsupported architecture: $TARGET_ARCH" >&2; exit 1 ;; esac
mkdir -p "$OUT/modules" "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers"
export CLANG_MODULE_CACHE_PATH="$OUT/ModuleCache"
export SWIFT_MODULECACHE_PATH="$OUT/ModuleCache"
SDK=$(xcrun --sdk macosx --show-sdk-path)
xcrun swiftc -swift-version 6 -sdk "$SDK" -target "$TARGET_ARCH-apple-macos14.0" -parse-as-library -whole-module-optimization -emit-module -emit-object -module-name MacCaretakerCore Packages/MacCaretakerCore/Sources/MacCaretakerCore/*.swift -emit-module-path "$OUT/modules/MacCaretakerCore.swiftmodule" -o "$OUT/modules/Core.o"
xcrun swiftc -swift-version 6 -sdk "$SDK" -target "$TARGET_ARCH-apple-macos14.0" -parse-as-library -I "$OUT/modules" App/*.swift "$OUT/modules/Core.o" -o "$APP/Contents/MacOS/MacCaretaker"
cp App/Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Configuration/Info.plist "$APP/Contents/Info.plist"
cp Engine/EngineManifest.json "$APP/Contents/Resources/EngineManifest.json"
"$ROOT/Scripts/embed-engine.sh" "$APP"
codesign --force --options runtime --sign - "$APP"
printf 'Built: %s\n' "$APP"
