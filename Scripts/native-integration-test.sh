#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export CLANG_MODULE_CACHE_PATH="$PWD/build/ModuleCache"
export SWIFT_MODULECACHE_PATH="$PWD/build/ModuleCache"
TARGET_ARCH="${TARGET_ARCH:-$(uname -m)}"
case "$TARGET_ARCH" in arm64|x86_64) ;; *) echo "Unsupported architecture: $TARGET_ARCH" >&2; exit 1 ;; esac
xcrun swiftc -swift-version 6 -parse-as-library -target "$TARGET_ARCH-apple-macos14.0" -I build/modules Tests/NativeIntegration.swift build/modules/Core.o -o build/native-integration
build/native-integration
