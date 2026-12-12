#!/usr/bin/env sh

# Forbids the escape hatches that turn off data-race and memory-safety checks:
# `@unchecked Sendable`, `nonisolated(unsafe)` and `@safe`.
#
# The scan covers every Swift source that the package builds, and the code
# under Vendor/: SwiftTUI wrote part of that code, and the rest has no use of
# an escape hatch either. It leaves Scripts/ out, where some compile fixtures
# exist to be refused.
#
# Scripts/data/concurrency_escape_hatches.tsv holds the exceptions. Each row
# excuses one declaration in one file. A row that excuses nothing fails the
# check, so the list can only shrink.

set -eu

repo_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$repo_root"

exceptions=Scripts/data/concurrency_escape_hatches.tsv
if [ ! -f "$exceptions" ]; then
  >&2 echo "Missing exception list: $exceptions"
  exit 1
fi

# ripgrep exits with 1 when it finds nothing and with 2 when it could not
# scan, for example because a directory is gone.
scan_status=0
matches=$(
  rg -n \
    --glob '*.swift' \
    --glob '!**/.build/**' \
    --glob '!**/.swiftpm/**' \
    --regexp '@unchecked Sendable' \
    --regexp 'nonisolated\(unsafe\)' \
    --regexp '@safe\b' \
    Contracts Platforms Sources Tests Tools Vendor Package.swift
) || scan_status=$?
if [ "$scan_status" -gt 1 ]; then
  >&2 echo "The scan for concurrency escape hatches did not finish."
  exit 1
fi

# Both inputs hold one record on each line. An exception is `path`, the
# declared name and the reason; a match is `path:line:text`.
problems=$(
  printf '%s\n' "$matches" | awk -v exceptions="$exceptions" '
    BEGIN {
      while ((getline row < exceptions) > 0) {
        row_number += 1
        if (row ~ /^#/ || row == "" || row == "path\tdeclaration\treason") continue
        if (split(row, column, "\t") != 3 || column[3] == "") {
          printf "%s:%d: a row needs a path, a declaration and a reason\n", exceptions, row_number
          continue
        }
        count += 1
        path[count] = column[1]
        name[count] = column[2]
        line_of[count] = row_number
      }
      close(exceptions)
    }
    $0 == "" { next }
    {
      match_path = $0
      sub(/:.*/, "", match_path)
      excused = 0
      for (i = 1; i <= count; i++) {
        if (path[i] != match_path || used[i]) continue
        if ($0 ~ ("(^|[^A-Za-z0-9_])(var|let|class|struct|enum) " name[i] "([^A-Za-z0-9_]|$)")) {
          used[i] = 1
          excused = 1
          break
        }
      }
      if (!excused) print
    }
    END {
      for (i = 1; i <= count; i++) {
        if (!used[i]) {
          printf "%s:%d: excuses nothing: %s in %s\n", exceptions, line_of[i], name[i], path[i]
        }
      }
    }
  '
)

if [ -n "$problems" ]; then
  >&2 echo "Structured concurrency and memory-safety escape hatches are forbidden in checked-in Swift sources."
  >&2 echo "Replace @unchecked Sendable, nonisolated(unsafe), or @safe with actor isolation, Sendable-safe storage, Synchronization primitives, or explicit unsafe expressions inside reviewed code."
  >&2 echo ""
  >&2 echo "$problems"
  exit 1
fi
