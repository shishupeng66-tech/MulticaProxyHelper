#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/bin build/releases
for architecture in arm64 x86_64; do
  xcrun swiftc -O -swift-version 5 -target "${architecture}-apple-macos13.0" Sources/Core/*.swift Sources/macOS/*.swift -o "build/bin/MulticaProxyHelper-${architecture}" 2>"build/compile-${architecture}.log"
done
xcrun lipo -create build/bin/MulticaProxyHelper-arm64 build/bin/MulticaProxyHelper-x86_64 -output build/bin/MulticaProxyHelper
python3 -B Scripts/bundle.py
python3 -B Scripts/sign-resources.py
/usr/bin/codesign --force --sign - --options runtime --timestamp=none 'build/Multica Proxy Helper.app'
mkdir -p 'build/Multica Proxy Helper 安装器.app/Contents/Resources/Payload'
/usr/bin/ditto 'build/Multica Proxy Helper.app' 'build/Multica Proxy Helper 安装器.app/Contents/Resources/Payload/Multica Proxy Helper.app'
/usr/bin/codesign --force --sign - --options runtime --timestamp=none 'build/Multica Proxy Helper 安装器.app'
/usr/bin/codesign --verify --strict --deep 'build/Multica Proxy Helper.app'
/usr/bin/codesign --verify --strict --deep 'build/Multica Proxy Helper 安装器.app'
python3 -B Scripts/package.py
