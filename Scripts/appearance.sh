#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/swift.sh Sources/Core/*.swift Sources/Proxy/*.swift Sources/App/{Editors,Logo,MainView,Model,SetupView}.swift \
    Tests/Appearance.swift -o .build/Appearance
.build/Appearance
