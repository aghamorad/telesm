#!/usr/bin/env python3
"""Offline package checks only: no app launch or phone contact."""
from pathlib import Path
import plistlib,subprocess,sys,tempfile,shutil
root=Path(__file__).resolve().parents[1]
def run(*args,**kwargs): return subprocess.run(args,capture_output=True,**kwargs)
def git(*args):
 r=run("git","-C",str(root),*args,check=True)
 return r.stdout
count=0
def check(ok,label):
 global count
 if not ok: raise AssertionError(label)
 print("PASS",label);count+=1
with tempfile.TemporaryDirectory() as d:
 d=Path(d).resolve();dest=d/"Telesm.app";dest.mkdir();mark=dest/"reviewed";mark.write_bytes(b"old")
 r=run("bash",str(root/"scripts/build_app.sh"),"--out-dir",str(d))
 check(r.returncode!=0 and mark.read_bytes()==b"old","occupied app refused before writes")
 mark.unlink();dest.rmdir();dest.symlink_to(d/"absent",target_is_directory=True)
 r=run("bash",str(root/"scripts/build_app.sh"),"--out-dir",str(d))
 check(r.returncode!=0 and dest.is_symlink() and dest.readlink()==d/"absent","dangling destination preserved")
 r=run("bash",str(root/"scripts/build_app.sh"),"--out-dir","relative")
 check(r.returncode!=0,"relative output refused")
# Disposable repository; no application or device command is ever run.
with tempfile.TemporaryDirectory() as d:
 d=Path(d).resolve();repo=d/"fixture";repo.mkdir()
 run("git","init","-q",str(repo),check=True)
 run("git","-C",str(repo),"config","user.name","QA",check=True)
 run("git","-C",str(repo),"config","user.email","qa@invalid.example",check=True)
 for rel in ["scripts/build_app.sh","Resources/Info.plist","Resources/AppIcon.icns","Sources/Telesm/main.swift"]:
  target=repo/rel;target.parent.mkdir(parents=True,exist_ok=True)
  if rel.endswith(".swift"):target.write_text("this deliberately cannot compile!\n")
  else:shutil.copyfile(root/rel,target)
 run("git","-C",str(repo),"add",".",check=True)
 run("git","-C",str(repo),"commit","-qm","fixture",check=True)
 out=d/"out";r=run("bash",str(repo/"scripts/build_app.sh"),"--out-dir",str(out))
 check(r.returncode!=0 and not list(out.iterdir()),"compile failure publishes nothing and cleans own stage")
 (repo/"Sources/Telesm/main.swift").write_text("print(1)\n")
 r=run("bash",str(repo/"scripts/build_app.sh"),"--out-dir",str(out))
 check(r.returncode!=0 and b"Commit reviewed" in r.stderr and not list(out.iterdir()),"dirty source cannot masquerade as committed build")
if len(sys.argv)>1:
 app=Path(sys.argv[1]).resolve();plist=plistlib.loads((app/"Contents/Info.plist").read_bytes())
 head=git("rev-parse","HEAD").decode().strip();tree=git("rev-parse","HEAD^{tree}").decode().strip()
 check(plist["TelesmBuildCommit"]==head and plist["TelesmSourceTree"]==tree,"exact build identity")
 check(plist["CFBundleIdentifier"]=="com.morad.telesm" and plist["CFBundleExecutable"]=="Telesm","native bundle identity")
 check(plist["CFBundleShortVersionString"]=="1.0.0" and plist["CFBundleVersion"]=="3","existing version preserved")
 check(run("/usr/bin/codesign","--verify","--deep","--strict",str(app)).returncode==0,"strict signature")
 check(run("/usr/bin/lipo","-archs",str(app/"Contents/MacOS/Telesm")).stdout.strip() in (b"arm64",b"x86_64"),"native executable architecture")
 check((app/"Contents/Resources/AppIcon.icns").read_bytes()==git("show",head+":Resources/AppIcon.icns"),"exact committed icon")
 check({x.name for x in (app/"Contents/Resources").iterdir()}=={"AppIcon.icns"},"no extra or personal resources")
print(f"{count}/{count} package checks")
