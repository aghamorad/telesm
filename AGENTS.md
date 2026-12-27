# Telesm QA constraints

Native macOS SwiftUI. The app concerns simulated location on an explicitly authorized test device; never connect real phones, run the real device helper, request new access or modify any device during offline QA. Use synthetic device and subprocess fixtures only, and keep the three existing places unchanged. Do not develop new access/location manipulation capabilities. Treat a command exit status as an acknowledgement, not actual GPS verification. Re-read selected identity and preserve prior state on failure; no hidden automatic selection of an ambiguous target.

- `swiftc -typecheck -warnings-as-errors -target arm64-apple-macos14.0 Sources/Telesm/*.swift` checks source.
- `python3 Tests/check_harness.py` and `python3 Tests/check_package.py` run offline static and package policy checks.
- `bash Tests/UIFixture/run.sh` uses only fabricated device and local fake transport data. Build and run the standalone process fixture as shown in `Tests/TelesmProcessFixtures/README.md`, never the actual phone helper.
- `bash scripts/build_app.sh --out-dir /absolute/fresh/output` builds an isolated exact commit candidate, refuses existing output, checks signature. Do not install/run it during QA.

Follow the canonical Lean Runtime & Live Performance Gate; compare matched synthetic process lifetime and active/idle work, do not claim device GPS, actual app CPU or release from host tests. No public release or installed-app replacement.
