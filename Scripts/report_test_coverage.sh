#!/bin/sh
# Run all launcher test targets with the same serial execution as the gate.
set -eu
cd "$(dirname "$0")/.."
swiftly run swift build --build-system native --build-tests --enable-code-coverage
swiftly run swift test --build-system native --skip-build --enable-code-coverage --no-parallel
swiftly run swift test --build-system native --show-codecov-path
