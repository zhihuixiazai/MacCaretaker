#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
python3 - <<'PY'
import json,hashlib,pathlib,subprocess,tarfile,platform
lock=json.load(open('Engine/engine-lock.json'))
base=pathlib.Path('build/vendor'); base.mkdir(parents=True,exist_ok=True)
goarch=platform.machine()
goURL=lock.get(f'goURL_{goarch}', lock['goURL'])
goSHA=lock.get(f'goSHA256_{goarch}', lock['goSHA256'])
for filename,url,sha in [('go.tar.gz',goURL,goSHA),('mole.tar.gz',lock['sourceURL'],lock['sourceSHA256'])]:
 p=base/filename
 if not p.exists(): subprocess.run(['curl','-fsSL','--max-time','180',url,'-o',str(p)],check=True)
 if hashlib.sha256(p.read_bytes()).hexdigest()!=sha: raise SystemExit('Checksum mismatch: '+str(p))
 with tarfile.open(p) as t:
  for m in t.getmembers():
   target=(base/m.name).resolve()
   if not target.is_relative_to(base.resolve()): raise SystemExit('Unsafe archive path')
   if m.issym() or m.islnk():
    linked=(target.parent/m.linkname).resolve() if m.issym() else (base/m.linkname).resolve()
    if not linked.is_relative_to(base.resolve()): raise SystemExit('Unsafe archive link')
  t.extractall(base)
PY
export GOCACHE="$ROOT/build/go-cache" GOPATH="$ROOT/build/go-path" GOTOOLCHAIN=local CGO_ENABLED=0
mkdir -p Engine/Artifacts Engine/Notices
cd "$ROOT/build/vendor/Mole-1b9023b5f151c2d963bbcb9cb658f4824137b8aa"
"$ROOT/build/vendor/go/bin/go" mod download
"$ROOT/build/vendor/go/bin/go" mod verify
for component in status analyze; do
 "$ROOT/build/vendor/go/bin/go" build -trimpath -ldflags='-s -w' -o "$ROOT/Engine/Artifacts/$component-go" "./cmd/$component"
done
cp LICENSE "$ROOT/Engine/Notices/Mole-LICENSE.txt"
# Include dependency licenses from the verified module cache.
"$ROOT/build/vendor/go/bin/go" list -m -json all > "$ROOT/build/vendor/modules.json"
python3 - "$ROOT" <<'PY'
import json,pathlib,sys
root=pathlib.Path(sys.argv[1]); s=(root/'build/vendor/modules.json').read_text(); decoder=json.JSONDecoder(); i=0
out=root/'Engine/Notices/dependencies'; out.mkdir(exist_ok=True)
while i<len(s):
 while i<len(s) and s[i].isspace(): i+=1
 if i==len(s): break
 obj,n=decoder.raw_decode(s,i); i=n
 if obj.get('Main') or not obj.get('Dir'): continue
 for p in pathlib.Path(obj['Dir']).iterdir():
  if p.is_file() and p.name.upper().startswith(('LICENSE','COPYING','NOTICE')):
   (out/(obj['Path'].replace('/','_')+'_'+p.name)).write_bytes(p.read_bytes())
PY
