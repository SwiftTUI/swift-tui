#!/usr/bin/env sh
set -eu

repo_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$repo_root"

fail() {
  printf '[check_webhost_package_boundary] %s\n' "$1" >&2
  exit 1
}

# Prints the declaration of one target. A declaration that takes its
# dependencies from a list at the top of the manifest
# (`dependencies: swiftTUIRuntimeDependencies`) is followed by that list, so
# the checks below see names and not only the name of a constant. A target or
# a list that is not found is an error: an empty block would pass every
# `must not depend on` check.
target_block() {
  target_name=$1
  # Anchor to declaration-level `.target(` (4-space indent): conditional
  # dependency entries also spell `.target(` but sit deeper in the block.
  awk -v target_name="$target_name" '
    /^let [A-Za-z0-9_]+: \[Target\.Dependency\] = \[/ {
      list = $2
      sub(/:$/, "", list)
    }
    list != "" { lists[list] = lists[list] "\n" $0 }
    /^\]/ { list = "" }
    /^    \.target\(/ { collecting = 1; block = $0; wanted = 0; next }
    collecting { block = block "\n" $0 }
    collecting && $0 ~ "name: \"" target_name "\",$" { wanted = 1 }
    wanted && /^      dependencies: *[A-Za-z_]/ {
      named = $0
      sub(/^      dependencies: */, "", named)
      sub(/,$/, "", named)
      if (!(named in lists)) {
        printf "cannot read the dependencies of %s: no list named %s\n", target_name, named > "/dev/stderr"
        failed = 1
        exit 1
      }
      block = block lists[named]
    }
    wanted && /swiftSettings: swiftSettings\(\)/ { print block; found = 1; exit }
    END {
      if (!found && !failed) {
        printf "no declaration of target %s in Package.swift\n", target_name > "/dev/stderr"
        exit 1
      }
    }
  ' Package.swift
}

if rg -n --fixed-strings 'SwiftTUIWebHost' Platforms/CLI/Sources Sources \
  --glob '*.swift' \
  | rg -v '^Sources/SwiftTUI/SwiftTUI\.swift:.*SwiftTUIWebHostCLI' \
  | rg -v '^Sources/SwiftTUI/App\+EntryPoint\.swift:.*SwiftTUIWebHostCLI'
then
  fail 'Only the SwiftTUI convenience target may reference SwiftTUIWebHostCLI outside Platforms/WebHost.'
fi

# FlyingFox was internalized on 2026-08-03: the loopback HTTP + WebSocket host
# is in-tree (WebHostLoopbackServer + WebHostWebSocketWire), and no source or
# manifest may reintroduce the external dependency.
if rg -n --fixed-strings 'FlyingFox' Platforms Sources \
  --glob '*.swift'
then
  fail 'FlyingFox was internalized; no target may reference it.'
fi

if rg -n --fixed-strings 'FlyingFox' Package.swift; then
  fail 'FlyingFox was internalized; Package.swift must not declare it.'
fi

swift_tui_target_block=$(target_block SwiftTUI)
swift_tui_runtime_target_block=$(target_block SwiftTUIRuntime)

case "$swift_tui_runtime_target_block" in
  *SwiftTUICLI*|*SwiftTUIWebHost*|*FlyingFox*|*UnixSignals*)
    fail 'The SwiftTUIRuntime target must not depend on host, terminal-runner, or terminal-emulator products.'
    ;;
esac

case "$swift_tui_target_block" in
  *SwiftTUIWebHostCLI*) ;;
  *) fail 'The SwiftTUI target should depend on SwiftTUIWebHostCLI.' ;;
esac

case "$swift_tui_target_block" in
  *SwiftTUIAnimatedImage*) ;;
  *) fail 'The SwiftTUI target should depend on SwiftTUIAnimatedImage.' ;;
esac

case "$swift_tui_target_block" in
  *SwiftTUIArguments*) ;;
  *) fail 'The SwiftTUI target should depend on SwiftTUIArguments.' ;;
esac

case "$swift_tui_target_block" in
  *SwiftTUIRuntime*) ;;
  *) fail 'The SwiftTUI target should depend on SwiftTUIRuntime.' ;;
esac

case "$swift_tui_target_block" in
  *'"SwiftTUICLI"'*)
    fail 'The SwiftTUI convenience target should inherit terminal launch through SwiftTUIWebHostCLI.'
    ;;
esac

case "$swift_tui_target_block" in
  *'"SwiftTUIWebHost"'*|*FlyingFox*)
    fail 'The SwiftTUI convenience target must not depend directly on SwiftTUIWebHost or FlyingFox.'
    ;;
esac

arguments_target_block=$(target_block SwiftTUIArguments)

case "$arguments_target_block" in
  *SwiftTUIRuntime*) ;;
  *) fail 'The SwiftTUIArguments target should depend on SwiftTUIRuntime.' ;;
esac

case "$arguments_target_block" in
  *'"SwiftTUI"'*)
    fail 'The SwiftTUIArguments target must not depend on the SwiftTUI convenience product.'
    ;;
esac

# The CLI split (Stage 2 of the Windows plan): SwiftTUITerminalCLI is the
# portable launch half and carries the real dependency contract;
# SwiftTUICLI is a compatibility facade re-exporting both halves.
terminal_cli_target_block=$(target_block SwiftTUITerminalCLI)

case "$terminal_cli_target_block" in
  *SwiftTUIWebHost*|*FlyingFox*)
    fail 'The SwiftTUITerminalCLI target must not depend on SwiftTUIWebHost or FlyingFox.'
    ;;
esac

case "$terminal_cli_target_block" in
  *SwiftTUIRuntime*) ;;
  *) fail 'The SwiftTUITerminalCLI target should depend on SwiftTUIRuntime.' ;;
esac

case "$terminal_cli_target_block" in
  *SwiftTUIArguments*) ;;
  *) fail 'The SwiftTUITerminalCLI target should depend on SwiftTUIArguments.' ;;
esac

case "$terminal_cli_target_block" in
  *'"SwiftTUI"'*)
    fail 'The SwiftTUITerminalCLI target must not depend on the SwiftTUI convenience product.'
    ;;
esac

cli_target_block=$(target_block SwiftTUICLI)

case "$cli_target_block" in
  *SwiftTUIWebHost*|*FlyingFox*)
    fail 'The SwiftTUICLI target must not depend on SwiftTUIWebHost or FlyingFox.'
    ;;
esac

case "$cli_target_block" in
  *SwiftTUITerminalCLI*) ;;
  *) fail 'The SwiftTUICLI facade should depend on SwiftTUITerminalCLI.' ;;
esac

case "$cli_target_block" in
  *SwiftTUICLIAttach*) ;;
  *) fail 'The SwiftTUICLI facade should depend on SwiftTUICLIAttach (conditionally).' ;;
esac

case "$cli_target_block" in
  *'"SwiftTUI"'*)
    fail 'The SwiftTUICLI target must not depend on the SwiftTUI convenience product.'
    ;;
esac

for host_target in SwiftTUIWebHost SwiftTUIWASI SwiftTUIWASIHostWireBridge
do
  host_target_block=$(target_block "$host_target")

  case "$host_target_block" in
    *SwiftTUIRuntime*) ;;
    *) fail "The $host_target target should depend on SwiftTUIRuntime." ;;
  esac

  case "$host_target_block" in
    *'"SwiftTUI"'*|*SwiftTUICLI*)
      fail "The $host_target target must not depend on the SwiftTUI convenience or CLI products."
      ;;
  esac
done

webhost_target_block=$(target_block SwiftTUIWebHost)

case "$webhost_target_block" in
  *FlyingFox*)
    fail 'FlyingFox was internalized; the SwiftTUIWebHost target must not reference it.'
    ;;
esac

case "$webhost_target_block" in
  *'Resources/browser'*) ;;
  *) fail 'The SwiftTUIWebHost target should own the browser resources.' ;;
esac

if ! rg -n --fixed-strings --quiet -- 'SwiftTUIWebHostCLI' Package.swift; then
  fail 'The root Package.swift should expose SwiftTUIWebHostCLI.'
fi

if find Sources Platforms/CLI -path '*Resources/browser*' -print | grep .
then
  fail 'Browser resources must only live under Platforms/WebHost.'
fi

printf '[check_webhost_package_boundary] ok\n'
