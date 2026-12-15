#!/bin/sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$repo_root"

SWIFTTUI_REGENERATE_CONFORMANCE_FIXTURES=1 \
  Scripts/run_selected_tests.sh swiftly run swift test --no-parallel \
    --filter SwiftTUIWebHostTests.HostWireConformanceStreamRecorder
