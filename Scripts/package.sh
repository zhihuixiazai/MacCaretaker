#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TARGET_ARCH="${TARGET_ARCH:-$(uname -m)}"
case "$TARGET_ARCH" in arm64|x86_64) ;; *) echo "Unsupported architecture: $TARGET_ARCH" >&2; exit 1 ;; esac
./Scripts/build-local.sh
STAGE=$(mktemp -d "$PWD/build/package.XXXXXX")
cp App/Resources/USER_GUIDE.html "$STAGE/使用指南.html"
cp docs/MANUAL_TEST.md "$STAGE/人工测试清单.md"
python3 Scripts/create-test-fixtures.py "$STAGE"
cp -R build/MacCaretaker.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
cp build/vendor/mole.tar.gz "$STAGE/Mole-1.53.0-source.tar.gz"
cp Engine/engine-lock.json "$STAGE/"
cp Scripts/build-engine.sh "$STAGE/build-engine-reference.sh"
printf '%s\n' 'Mac 管家 1.0.0 · 本地版' '将 App 拖入 Applications 后打开。内置引擎，无需另装 Mole。' '包含源码与开源许可；尚未进行 Developer ID 签名与 Apple 公证。' > "$STAGE/安装说明.txt"
hdiutil create -volname 'Mac 管家 1.0.0' -srcfolder "$STAGE" -ov -format UDZO "build/MacCaretaker-1.0.0-$TARGET_ARCH.dmg"
hdiutil verify "build/MacCaretaker-1.0.0-$TARGET_ARCH.dmg"
(cd build && shasum -a 256 "MacCaretaker-1.0.0-$TARGET_ARCH.dmg" > "MacCaretaker-1.0.0-$TARGET_ARCH.dmg.sha256")

# Remove only this invocation's generated staging directory, not prior artifacts.
python3 - "$STAGE" <<'PY_CLEAN'
import pathlib, shutil, sys
stage = pathlib.Path(sys.argv[1]).resolve()
assert stage.parent == (pathlib.Path.cwd() / 'build').resolve() and stage.name.startswith('package.')
shutil.rmtree(stage)
PY_CLEAN
