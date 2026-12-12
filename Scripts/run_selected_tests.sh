#!/usr/bin/env sh

set -eu

# Runs one `swift test` launch, and fails when it ran no test.
#
# SwiftPM reports success when `--filter` selects nothing, so a suite that is
# renamed, moved or deleted would leave its gate step green. Every script that
# launches tests does it through this one; Scripts/check_run_selected_tests.test.ts
# looks for a launch that does not.
#
# Usage: Scripts/run_selected_tests.sh <command...>
#
# The output of the command passes through, standard error included. A command
# that fails keeps its own exit status.

if [ "$#" -eq 0 ]; then
  >&2 echo "usage: Scripts/run_selected_tests.sh <command...>"
  exit 2
fi

work=$(mktemp -d "${TMPDIR:-/tmp}/swift-tui-selected-tests.XXXXXX")
trap 'rm -rf "$work"' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

{
  command_status=0
  "$@" 2>&1 || command_status=$?
  echo "$command_status" >"$work/status"
} | tee "$work/log"

command_status=$(cat "$work/status" 2>/dev/null || echo 1)
if [ "$command_status" -ne 0 ]; then
  exit "$command_status"
fi

# One launch can print several totals: XCTest and Swift Testing each print one,
# and a package with several test bundles prints them for each. Concurrent
# writes can split a status glyph, so match the ASCII text only.
tests=$(LC_ALL=C awk '
  match($0, /Test run with [0-9]+ tests?/) { split(substr($0, RSTART), word, " "); total += word[4] }
  match($0, /Executed [0-9]+ tests?,/) { split(substr($0, RSTART), word, " "); total += word[2] }
  END { printf "%d\n", total }
' "$work/log")

if [ "$tests" -eq 0 ]; then
  >&2 echo "error: this launch ran no test:"
  >&2 echo "  $*"
  >&2 echo "Its --filter and --skip options select nothing, which SwiftPM reports as"
  >&2 echo "success. Compare them with the names of the test targets and suites."
  exit 1
fi
