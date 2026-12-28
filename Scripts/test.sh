#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
xcrun swiftc -swift-version 5 Sources/Core/*.swift Tests/Core/main.swift -o build/core-tests
./build/core-tests build/core-results.json
xcrun swiftc -swift-version 5 Sources/Core/*.swift Sources/macOS/Platform.swift Tests/macOS/main.swift -o build/native-tests
./build/native-tests build/native-results.json

xcrun swiftc -swift-version 5 Sources/Core/*.swift Sources/macOS/Platform.swift Sources/macOS/Monitor.swift Sources/macOS/LegacyLauncher.swift Tests/Probe/main.swift -o build/probe-tests
./build/probe-tests build/probe-results.json

xcrun swiftc -swift-version 5 Sources/Core/*.swift Tests/ProbeControl/main.swift -o build/probe-control-tests
./build/probe-control-tests build/probe-control-results.json

python3 -B Tests/Legacy/test_launcher.py

python3 -B Tests/Legacy/test_recovery.py
