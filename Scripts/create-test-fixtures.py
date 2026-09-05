#!/usr/bin/env python3
"""Create inert, disposable manual-test samples in the supplied staging folder."""
import pathlib, plistlib, sys
root = pathlib.Path(sys.argv[1])
files = {
    '测试样本/Demo-NotAnInstaller.dmg': 'Inert cleanup test file. Not a disk image.\n',
    '测试样本/请保留.txt': '普通文件应保留。\n',
    '测试样本/DemoProject/package.json': '{"name":"caretaker-fixture","private":true}\n',
    '测试样本/DemoProject/node_modules/demo.txt': 'Disposable project artifact.\n',
    '测试样本/unrelated/target/keep.txt': 'No Cargo.toml: must not be selected.\n'
}
for name, content in files.items():
    p = root / name
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text(content)
p = root / 'Fixture Demo.app/Contents/Info.plist'
p.parent.mkdir(parents=True, exist_ok=True)
p.write_bytes(plistlib.dumps({'CFBundleIdentifier':'org.example.maccaretaker.manualfixture', 'CFBundleName':'Fixture Demo', 'CFBundleDisplayName':'Fixture Demo', 'CFBundlePackageType':'APPL', 'CFBundleShortVersionString':'1.0'}))
