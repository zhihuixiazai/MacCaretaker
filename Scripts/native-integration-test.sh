#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/build/ModuleCache"
export SWIFT_MODULECACHE_PATH="$PWD/build/ModuleCache"
xcrun swiftc -swift-version 6 -parse-as-library -target arm64-apple-macos14.0 -I build/modules Tests/NativeIntegration.swift build/modules/Core.o -o build/native-integration
build/native-integration
