#!/usr/bin/env bash
# Build the same optimized Core objects used by a client. The benchmark is
# intentionally outside the shipped modules and the SwiftPM test runner.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="${SWIFTTUI_TEXT_BENCHMARK_SCRATCH:-.build/text-layout-benchmark}"
target=SwiftTUICore
flags=(-swift-version 6)
if [[ "${1:-}" == --runtime ]]; then
  shift
  scratch="$scratch-runtime"
  target=SwiftTUITestSupport
  flags+=(-D EDITOR_RUNTIME_BENCHMARK)
  if [[ "$(uname -s)" == Darwin ]]; then
    frameworks="$(xcrun --sdk macosx --show-sdk-platform-path)/Developer/Library/Frameworks"
    flags+=(-F "$frameworks" -Xlinker -rpath -Xlinker "$frameworks")
  fi
fi
options=(--configuration release --scratch-path "$scratch" "$@")
SWIFTTUI_WARNINGS_AS_ERRORS=1 swiftly run swift build "${options[@]}" --target "$target"
products="$(swiftly run swift build "${options[@]}" --show-bin-path)"
modules="$products"
objects=()
shopt -s nullglob
if [[ -d "$products/Modules" ]]; then
  # SwiftPM's native driver puts the objects in target-specific directories.
  modules="$products/Modules"
  objects=("$products"/*.build/*.o)
else
  # Swift Build combines the compiled sources into a single object per target.
  objects=("$products"/*.o)
fi
if [[ "$(uname -s)" == Darwin ]]; then
  flags+=(-target "$(uname -m)-apple-macosx15.0")
fi
package_name="$(basename "$PWD" | tr '[:upper:]-' '[:lower:]_')"
swiftly run swiftc -O -warnings-as-errors -package-name "$package_name" "${flags[@]}" \
  -I "$modules" Scripts/data/TextInputLayoutBenchmark.swift "${objects[@]}" \
  -o "$scratch/measure-layout"
"$scratch/measure-layout"
