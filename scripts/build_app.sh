#!/usr/bin/env bash
# Build from exact reviewed Git blobs; do not replace a prior candidate or install.
set -euo pipefail
umask 077
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
if [ "$#" -eq 0 ]; then
    OUT="$ROOT/dist"
elif [ "$#" -eq 2 ] && [ "$1" = "--out-dir" ] && [[ "$2" = /* ]]; then
    OUT="$2"
else
    echo "Usage: $0 [--out-dir /absolute/new-output-directory]" >&2; exit 2
fi
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd -P)"
DEST="$OUT/Telesm.app"
if [ -e "$DEST" ] || [ -L "$DEST" ]; then
    echo "Output exists; choose a fresh directory. Nothing replaced." >&2; exit 1
fi
git -C "$ROOT" diff --quiet HEAD -- Sources Resources Package.swift scripts/build_app.sh || {
    echo "Commit reviewed app inputs before building." >&2; exit 1
}
COMMIT="$(git -C "$ROOT" rev-parse --verify HEAD)"
TREE="$(git -C "$ROOT" rev-parse --verify "$COMMIT^{tree}")"
STAGE="$(mktemp -d "$OUT/.telesm-build.XXXXXX")"
trap 'rm -rf -- "$STAGE"' EXIT
APP="$STAGE/Telesm.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$STAGE/sources"
python3 - "$ROOT" "$COMMIT" "$STAGE" <<'PY'
import os,subprocess,sys
from pathlib import Path
root,commit,stage=sys.argv[1:]; stage=Path(stage)
def git(*a):return subprocess.check_output(["git","-C",root,*a])
listing={}
for row in git("ls-tree","-r","-z",commit,"--","Sources/Telesm","Resources").split(b"\x00"):
 if not row:continue
 head,name=row.split(b"\t",1);mode,kind,oid=head.split()
 listing[os.fsdecode(name)]=(mode,kind,oid.decode("ascii"))
def copy(rel,target):
 mode,kind,oid=listing[rel]
 if mode not in (b"100644",b"100755") or kind!=b"blob":raise SystemExit("Required input not a regular Git blob")
 with target.open("xb") as f:subprocess.run(["git","-C",root,"cat-file","blob",oid],stdout=f,check=True)
paths=sorted(p for p in listing if Path(p).parent==Path("Sources/Telesm") and p.endswith(".swift"))
if not paths:raise SystemExit("No committed Swift sources")
for p in paths:copy(p,stage/"sources"/Path(p).name)
copy("Resources/Info.plist",stage/"Telesm.app/Contents/Info.plist")
copy("Resources/AppIcon.icns",stage/"Telesm.app/Contents/Resources/AppIcon.icns")
PY
ARCH="$(uname -m)"
case "$ARCH" in arm64|x86_64) ;; *) echo "Unsupported host architecture" >&2; exit 2;; esac
SDK="$(xcrun --sdk macosx --show-sdk-path)"
/usr/bin/swiftc -sdk "$SDK" -O -swift-version 5 -target "$ARCH-apple-macos14.0" -module-cache-path "$STAGE/module-cache" -framework SwiftUI -framework AppKit "$STAGE"/sources/*.swift -o "$APP/Contents/MacOS/Telesm"
/usr/libexec/PlistBuddy -c "Add :TelesmBuildCommit string $COMMIT" "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :TelesmSourceTree string $TREE" "$APP/Contents/Info.plist"
/usr/bin/codesign --force --deep --sign - "$APP"
/usr/bin/codesign --verify --deep --strict "$APP"
python3 - "$APP" "$DEST" <<'PY'
import ctypes,os,sys
lib=ctypes.CDLL(None,use_errno=True)
if lib.renamex_np(os.fsencode(sys.argv[1]),os.fsencode(sys.argv[2]),4)!=0:
 n=ctypes.get_errno();raise OSError(n,os.strerror(n))
PY
echo "Built $DEST ($COMMIT)"
