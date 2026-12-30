#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/swift.sh Sources/Core/*.swift Tests/Rules.swift -o .build/Rules
.build/Rules
Scripts/swift.sh Sources/Core/*.swift Sources/Proxy/*.swift Tests/Fixture.swift -o .build/Fixture
python3 -B Tests/integration.py
Scripts/swift.sh Sources/Core/*.swift Sources/Proxy/*.swift Sources/App/Model.swift Tests/ModelTests.swift -o .build/ModelTests
.build/ModelTests "$@"
