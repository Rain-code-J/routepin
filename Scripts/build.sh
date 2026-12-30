#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
bundle="$PWD/build/RoutePin.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources" .build/RoutePin.iconset
plutil -lint Resources/Info.plist
cp Resources/Info.plist "$bundle/Contents/Info.plist"
Scripts/swift.sh Sources/App/Logo.swift Scripts/Icon.swift -o .build/Icon
.build/Icon
iconutil -c icns .build/RoutePin.iconset -o "$bundle/Contents/Resources/RoutePin.icns"
Scripts/swift.sh -O -whole-module-optimization Sources/Core/*.swift Sources/Proxy/*.swift Sources/App/*.swift \
    -o "$bundle/Contents/MacOS/RoutePin"
codesign --force --sign - --identifier com.raincodej.routepin "$bundle"
codesign --verify --strict --verbose=2 "$bundle"
printf 'Built %s\n' "$bundle"
