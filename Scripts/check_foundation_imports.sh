#!/usr/bin/env sh
# Source-level ban, including the convenience product whose host dependencies
# legitimately use Foundation, and the WASI runner, whose apps ship as one
# WebAssembly binary. The module-trace audit checks transitive imports; its
# header records what the rule buys.
set -eu
repo_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$repo_root"
if rg -n --glob '*.swift' \
  '^[[:space:]]*(@[[:alnum:]_]+(\([^)]*\))?[[:space:]]+|(public|package|internal|fileprivate|private)[[:space:]]+)*import[[:space:]]+((struct|class|enum|protocol|typealias|func|var|let)[[:space:]]+)?(Foundation(Essentials|Internationalization|Networking|XML)?|CoreFoundation)\b' \
  Sources/SwiftTUIPrimitives Sources/SwiftTUIGraph Sources/SwiftTUICore \
  Sources/SwiftTUIViews Sources/SwiftTUIRuntime Sources/SwiftTUIAnimatedImage Sources/SwiftTUI \
  Platforms/WASI/Sources \
  Vendor/swift-figlet/Sources/EmbeddedFonts Vendor/swift-figlet/Sources/SwiftFiglet; then
  echo 'Foundation imports are forbidden in the Foundation-free library sources.' >&2
  exit 1
else
  status=$?
  [ "$status" -eq 1 ] || exit "$status"
fi
