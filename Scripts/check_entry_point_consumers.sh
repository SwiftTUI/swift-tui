#!/usr/bin/env bash
# Build apps outside the package to check how a SwiftTUI app gets its entry
# point. Run with --wasi to build the WASI apps for wasm32-wasi instead.
#
# One rule decides it. An app that imports SwiftTUI gets its entry point from
# @main. An app on one host product calls that product's runner. Which `main()`
# or `run()` the compiler picks depends on what a file imports, so only a build
# from outside the package can prove it.
#
# Each app is built with MemberImportVisibility off and on. The manifest's
# comment says why. The apps that must not compile have to fail with the
# expected diagnostic, so a broken fixture cannot pass as a rejected one.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${repo_root}"

build_options=(--jobs "${SWIFTTUI_PUBLIC_API_SWIFT_JOBS:-4}")
case "${1:-}" in
"") mode=native ;;
--wasi)
  mode=wasi
  build_options+=(--swift-sdk "swift-$(tr -d '[:space:]' <.swift-version)-RELEASE_wasm")
  ;;
*)
  echo "usage: Scripts/check_entry_point_consumers.sh [--wasi]" >&2
  exit 2
  ;;
esac

fixture="${repo_root}/Scripts/data/entry-point-consumers"
scratch_root="${repo_root}/.build/entry-point-consumers"
mkdir -p "${scratch_root}"
# The copy sits three directories below the checkout, as the fixture does, so
# the manifest's literal "../../.." package path reaches this checkout.
scratch="$(mktemp -d "${scratch_root}/run.XXXXXX")"
cleanup() {
  result=$?
  if [ "$result" -eq 0 ]; then
    rm -rf "${scratch}"
  else
    echo "[check_entry_point_consumers] Failed consumer state retained: ${scratch}" >&2
  fi
  exit "$result"
}
trap cleanup EXIT
echo "[check_entry_point_consumers] Fresh consumer state: ${scratch}"
cp "${fixture}/Package.swift" "${scratch}/Package.swift"
cp -R "${fixture}/Sources" "${scratch}/Sources"

fail() {
  echo "[check_entry_point_consumers] $1" >&2
  exit 1
}

build() {
  swiftly run swift build --package-path "${scratch}" "${build_options[@]}" "$@"
}

# The app must compile.
accept() {
  echo "[check_entry_point_consumers] ${visibility}: $1 must compile"
  build --target "$1" || fail "$1 does not compile (${visibility})"
}

# The app must not compile, for the given reason.
reject() {
  echo "[check_entry_point_consumers] ${visibility}: $1 must not compile"
  local log="${scratch}/$1.log"
  if build --target "$1" >"${log}" 2>&1; then
    fail "$1 compiles (${visibility}), but it has no entry point"
  fi
  grep -Fq "$2" "${log}" || {
    cat "${log}" >&2
    fail "$1 fails for another reason (${visibility}); expected: $2"
  }
}

# The app must compile, and its launch must stop before the runtime with the
# given message. No terminal is attached, and none is needed. The product build
# links the executable, which a target build does not promise.
refuse_to_launch() {
  echo "[check_entry_point_consumers] ${visibility}: $1 must compile and refuse to launch"
  local log="${scratch}/$1.launch.log"
  local binary
  build --product "$1" || fail "$1 does not compile (${visibility})"
  binary="$(build --show-bin-path)/$1"
  if "${binary}" >"${log}" 2>&1 </dev/null; then
    cat "${log}" >&2
    fail "$1 exits with success"
  fi
  grep -Fq "$2" "${log}" || {
    cat "${log}" >&2
    fail "$1 does not say why it stops; expected: $2"
  }
}

no_entry_point="is annotated with '@main' and must provide a main static function"

for member_import_visibility in 0 1; do
  export ENTRY_POINT_MEMBER_IMPORT_VISIBILITY="${member_import_visibility}"
  visibility="MemberImportVisibility=${member_import_visibility}"

  accept WASIApp
  reject WASIAtMain "${no_entry_point}"
  if [ "${mode}" = wasi ]; then
    continue
  fi

  # `SwiftTUI` supplies the entry point, whatever else the file imports.
  accept PlainApp
  accept PromptApp
  accept OptionsApp
  accept PlainAppBesideHostProducts
  accept OptionsAppBesideHostProducts
  accept AppFromLibrary
  reject SynchronousCall "'async' call in a function that does not support concurrency"
  reject RuntimeAtMain "${no_entry_point}"
  # With the feature off, an import in any file of the module is enough.
  if [ "${member_import_visibility}" = 0 ]; then
    accept ImportInAnotherFile
  else
    reject ImportInAnotherFile "main()' is not available due to missing import"
  fi

  # A host product supplies a runner and no entry point.
  accept TerminalApp
  accept TerminalOptionsApp
  reject TerminalAtMain "${no_entry_point}"
  accept WebHostApp
  reject WebHostAtMain "${no_entry_point}"

  # Two mistakes that the compiler accepts. The launch reports them.
  refuse_to_launch ForgottenCommand "declares command-line arguments, but nothing parses them"
  refuse_to_launch TerminalOptionsWithoutRun "An app on one host product calls that product's runner"
done

echo "[check_entry_point_consumers] ok"
