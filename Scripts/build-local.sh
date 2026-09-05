#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
OUT="$ROOT/build"
APP="$OUT/MacCaretaker.app"
mkdir -p "$OUT/modules" "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Helpers"
export CLANG_MODULE_CACHE_PATH="$OUT/ModuleCache"
export SWIFT_MODULECACHE_PATH="$OUT/ModuleCache"
SDK=$(xcrun --sdk macosx --show-sdk-path)
xcrun swiftc -swift-version 6 -sdk "$SDK" -target arm64-apple-macos14.0 -parse-as-library -whole-module-optimization -emit-module -emit-object -module-name MacCaretakerCore Packages/MacCaretakerCore/Sources/MacCaretakerCore/*.swift -emit-module-path "$OUT/modules/MacCaretakerCore.swiftmodule" -o "$OUT/modules/Core.o"
xcrun swiftc -swift-version 6 -sdk "$SDK" -target arm64-apple-macos14.0 -parse-as-library -I "$OUT/modules" App/MacCaretakerApp.swift "$OUT/modules/Core.o" -o "$APP/Contents/MacOS/MacCaretaker"
cp App/Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Configuration/Info.plist "$APP/Contents/Info.plist"
cp Engine/EngineManifest.json "$APP/Contents/Resources/EngineManifest.json"
"$ROOT/Scripts/embed-engine.sh" "$APP"
codesign --force --options runtime --sign - "$APP"
printf 'Built: %s\n' "$APP"
