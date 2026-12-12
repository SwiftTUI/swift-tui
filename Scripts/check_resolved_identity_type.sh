#!/usr/bin/env sh

# Negative-compile lane for `ResolvedIdentity`, the distinct type of the name
# that the resolved tree gives a view node.
#
# A view node has two names: `ViewNode.identity` (minted) and
# `ViewNode.resolvedIdentity` (resolved), and the identity index answers with
# the second one. A comparison of one kind with the other used to compile and
# mean nothing. The type now stops it, and that is a compiler behaviour, not
# something a test inside the package can assert: code that mixes the names
# does not compile, so it cannot live in `Tests/`. This lane typechecks one
# out-of-tree fixture against the modules the debug build already produced:
#
#   Scripts/data/resolved-identity-type/rejected.swift  must FAIL, with an
#       error on every line marked `expect-error` and on no other line. The
#       unmarked lines are the correct spellings.
#
# The names are `package`, so the fixture imports `SwiftTUIGraph` with
# `@testable`, which a debug build allows.
#
# Usage:
#   Scripts/check_resolved_identity_type.sh [--modules-dir <dir>]
#
# <dir> defaults to the HOST build's module directory, asked of SwiftPM
# (`swift build --show-bin-path`), as Scripts/check_value_type_invariant.sh
# does. Run `swift build` first (the repo gate's unsharded lane already has).

set -eu

repo_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$repo_root"

modules_dir=""

while [ "$#" -gt 0 ]; do
  case "$1" in
  --modules-dir)
    shift
    if [ "$#" -eq 0 ] || [ -z "$1" ]; then
      >&2 echo "--modules-dir requires a directory."
      exit 2
    fi
    modules_dir=$1
    ;;
  *)
    >&2 echo "usage: $0 [--modules-dir <dir>]"
    exit 2
    ;;
  esac
  shift
done

if [ -z "$modules_dir" ]; then
  host_bin_path=$(swiftly run swift build --build-system native --show-bin-path 2>/dev/null || true)
  if [ -n "$host_bin_path" ] && [ -d "$host_bin_path/Modules" ]; then
    modules_dir="$host_bin_path/Modules"
  else
    modules_dir=".build/debug/Modules"
  fi
fi

rejected="Scripts/data/resolved-identity-type/rejected.swift"

if [ ! -e "$modules_dir/SwiftTUIGraph.swiftmodule" ]; then
  >&2 echo "[check_resolved_identity_type] no SwiftTUIGraph.swiftmodule under $modules_dir"
  >&2 echo "Build first (swift build), or pass --modules-dir <dir>."
  exit 1
fi

set +e
typecheck_output=$(
  swiftly run swiftc -typecheck -swift-version 6 -strict-memory-safety \
    -enable-upcoming-feature ExistentialAny \
    -enable-upcoming-feature ImmutableWeakCaptures \
    -enable-upcoming-feature InternalImportsByDefault \
    -enable-upcoming-feature MemberImportVisibility \
    -enable-upcoming-feature NonisolatedNonsendingByDefault \
    -I "$modules_dir" "$rejected" 2>&1
)
typecheck_status=$?
set -e

failures=0

fail() {
  >&2 echo "$1"
  failures=1
}

if [ "$typecheck_status" -eq 0 ]; then
  fail "$rejected typechecked, but each marked line uses one of a view node's two names where the other is expected. Mixing the two names compiles again."
fi

expected_lines=$(grep -n '// expect-error' "$rejected" | cut -d: -f1 | sort -n -u)
actual_lines=$(
  printf '%s\n' "$typecheck_output" |
    grep -E "^${rejected}:[0-9]+:[0-9]+: error: " |
    cut -d: -f2 | sort -n -u || true
)

if [ -z "$expected_lines" ]; then
  fail "$rejected has no line marked expect-error; the negative fixture is empty."
fi

if [ "$expected_lines" != "$actual_lines" ]; then
  fail "$rejected must fail on exactly the lines marked expect-error."
  >&2 echo "  expected error lines: $(printf '%s' "$expected_lines" | tr '\n' ' ')"
  >&2 echo "  actual error lines:   $(printf '%s' "$actual_lines" | tr '\n' ' ')"
  >&2 printf '%s\n' "$typecheck_output" | grep -E "error: " >&2 || true
fi

if [ "$failures" -ne 0 ]; then
  exit 1
fi

expected_count=$(printf '%s\n' "$expected_lines" | wc -l | tr -d ' ')
echo "[check_resolved_identity_type] ok — $expected_count uses of one node name as the other rejected" >&2
