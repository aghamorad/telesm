#!/usr/bin/env python3
"""Offline static identity/resource and regression fixture checks."""
from pathlib import Path
import plistlib,sys
root=Path(__file__).resolve().parents[1]
src=root/"Sources/Telesm"
p=plistlib.loads((root/"Resources/Info.plist").read_bytes())
results=[]
def check(ok,label):
 results.append(bool(ok)); print(("PASS " if ok else "FAIL ")+label)
check(p["CFBundleIdentifier"]=="com.morad.telesm","app identity")
check(p["CFBundleExecutable"]=="Telesm","executable identity")
check(p["CFBundleShortVersionString"]=="1.0.0" and p["CFBundleVersion"]=="3","version preserved")
check(p["LSMinimumSystemVersion"]=="14.0","minimum system")
check((root/"Resources/AppIcon.icns").is_file(),"icon present")
phone=(src/"Phone.swift").read_text();view=(src/"ContentView.swift").read_text()
# Reject any hard-coded absolute user-home or mounted-volume path, including
# different letter cases. This uses synthetic examples, never a real local path.
def portable_discovery(text):
 return not any(prefix in text.lower() for prefix in ("/users/", "/volumes/"))
check(not portable_discovery("/Users/example/tool") and not portable_discovery("/VOLUMES/test/tool") and portable_discovery("/opt/homebrew/bin/tool"),"portability guard synthetic self-check")
check(portable_discovery(phone),"portable helper discovery")
check("usleep(" not in phone,"no child busy-sleep polling")
check("ToolProcess" in phone and "RunCancellation" in phone,"bounded owned subprocess API")
check("RunCancellation" in view and "generation" in view,"visible owner lifecycle")
check((root/"Tests/TelesmProcessFixtures/ProcessFixtures.swift").is_file(),"synthetic subprocess tests present")
check((root/"Tests/UIFixture/run.sh").is_file(),"fake UI lifecycle tests present")
check((root/"Tests/check_package.py").is_file(),"package policy tests present")
print(f"{sum(results)}/{len(results)} static checks pass")
sys.exit(not all(results))
