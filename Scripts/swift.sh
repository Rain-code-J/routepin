#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
arch="$(uname -m)"
options=(-swift-version 5 -target "$arch-apple-macos14.0" -module-cache-path "$PWD/.build/ModuleCache")

# Some Command Line Tools updates leave two declarations of SwiftBridging.
# Mask only the redundant file for this invocation, without editing the SDK.
headers="$(xcode-select -p)/usr/include/swift"
if [[ -f "$headers/module.modulemap" && -f "$headers/bridging.modulemap" ]] &&
   grep -q 'module SwiftBridging' "$headers/module.modulemap" &&
   grep -q 'module SwiftBridging' "$headers/bridging.modulemap"; then
    touch .build/empty.modulemap
    printf '{"version":0,"roots":[{"type":"file","name":"%s/module.modulemap","external-contents":"%s/.build/empty.modulemap"}]}' \
        "$headers" "$PWD" > .build/overlay.json
    options+=(-vfsoverlay "$PWD/.build/overlay.json" -Xcc -ivfsoverlay -Xcc "$PWD/.build/overlay.json")
fi
exec xcrun swiftc "${options[@]}" "$@"
