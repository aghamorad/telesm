#!/bin/bash
# Can use UI_SOURCE_DIR=/path/to/baseline and BASELINE=1 for matched red runs.
set -eu
here="$(cd "$(dirname "$0")" && pwd)"
root="${UI_SOURCE_DIR:-$(cd "$here/../.." && pwd)}"
out="${OUT_DIR:-$(mktemp -d "${TMPDIR:-/tmp}/telesm-ui-checks.XXXXXX")}"
mkdir -p "$out"
args=()
if [[ "${BASELINE:-0}" == "1" ]]; then args+=(-D BASELINE); fi
flags=("-swift-version" "5" "-O" "-parse-as-library")
swiftc "${args[@]+"${args[@]}"}" "${flags[@]}" "$root/Sources/Telesm/ContentView.swift" "$here/PhoneDouble.swift" "$here/Checks.swift" -o "$out/checks"
swiftc "${args[@]+"${args[@]}"}" "${flags[@]}" "$root/Sources/Telesm/ContentView.swift" "$here/PhoneDouble.swift" "$here/Workload.swift" -o "$out/workload"
"$out/workload" "$out/offscreen.png"
"$out/checks"
