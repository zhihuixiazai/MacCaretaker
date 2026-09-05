#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./Scripts/build-local.sh
STAGE=$(mktemp -d "$PWD/build/package.XXXXXX")
cp -R build/MacCaretaker.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp build/vendor/mole.tar.gz "$STAGE/Mole-1.53.0-source.tar.gz"
cp Engine/engine-lock.json "$STAGE/"
cp Scripts/build-engine.sh "$STAGE/build-engine-reference.sh"
printf '%s\n' 'Mac 管家 0.2.0 · 本地开发版' '将 App 拖入 Applications 后打开。内置引擎，无需另装 Mole。' '包含源码与开源许可；尚未进行 Developer ID 签名与 Apple 公证。' > "$STAGE/安装说明.txt"
hdiutil create -volname 'Mac 管家 0.2.0' -srcfolder "$STAGE" -ov -format UDZO build/MacCaretaker-0.2.0-arm64.dmg
hdiutil verify build/MacCaretaker-0.2.0-arm64.dmg
shasum -a 256 build/MacCaretaker-0.2.0-arm64.dmg > build/MacCaretaker-0.2.0-arm64.dmg.sha256
