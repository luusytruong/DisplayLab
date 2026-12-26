#!/bin/zsh
# Test the keep-awake logic (fake Mac) and its macOS calls (this Mac). Usage: scripts/test.sh
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" \
    Sources/{KeepAwake,MacPower,OverrideInstaller,Localization}.swift Tests/main.swift -o build/tests
build/tests
