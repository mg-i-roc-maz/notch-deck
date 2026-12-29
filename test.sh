#!/bin/bash
# Runs the tests in Tests/, compiled with every source of the app except its entry point. Exits with an error if one fails.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build
# Not optimized, so a failed precondition says where.
xcrun swiftc -swift-version 5 -target arm64-apple-macos14.0 -Xlinker -weak_framework -Xlinker Translation \
    $(ls Sources/*.swift | grep -v '/main.swift$') Tests/*.swift -o build/tests
build/tests
rm build/tests
