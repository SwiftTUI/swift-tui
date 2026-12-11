#!/usr/bin/env sh

# Verify the Foundation-free engine layers never load Foundation through ANY
# transitive dependency.
#
# The `no-foundation-in-library-products` pre-commit hook greps a fixed set of
# source directories for `import Foundation`. That is fast but blind to
# Foundation arriving through a dependency whose directory nobody remembered to
# add to the list. This check instead follows real package resolution: it builds
# the layers with the Swift compiler's `-emit-loaded-module-trace`, which makes
# each module emit a `<Module>.trace.json` listing every `.swiftmodule` it
# actually loaded transitively. We then assert no Foundation module appears.
#
# Audit the library layers, the WASI runner and their resolved dependencies,
# including vendored modules. The SwiftTUI convenience product re-exports host
# runners and is covered by the source import check only.
#
# Why the rule exists: a WASI app is one WebAssembly binary that the browser
# downloads, and a single Foundation call in any module on its path links the
# Foundation libraries and their ICU data into it. Measured on Swift 6.4.3 with
# the shipping flags (a release build with -Osize, then wasm-opt -Os and a
# strip), the smallest app on SwiftTUIWASI is 20.3 MB (4.2 MB with Brotli);
# with one `ProcessInfo` or `trimmingCharacters(in:)` call in SwiftTUIRuntime
# it is 61.7 MB (15.0 MB with Brotli). The linker takes a library member only
# when a symbol needs it, so an unused `import Foundation` adds nothing to the
# binary. The import is banned all the same: it is what the compiler can check,
# and it leaves that cost one call away.
#
# `_DarwinFoundation1/2/3` are stdlib Darwin overlays present even in pure-stdlib
# code; they are deliberately not treated as Foundation here.
#
# Two modes:
#   (no arguments)      build the layers into .build/foundation-audit with the
#                       trace flag and audit that scratch (self-contained; for
#                       ad-hoc use).
#   --trace-dir <dir>   audit the traces of an EXISTING build whose every swiftc
#                       invocation carried `-emit-loaded-module-trace` (the repo
#                       gate's lanes build this way — Scripts/test_all.sh
#                       `emit_module_trace`), so the audit costs no second
#                       compile. <dir> is typically `.build/debug`.
#   --confirm-with-clean-build
#                       with --trace-dir: when the existing traces report
#                       Foundation, build the layers into .build/foundation-audit
#                       and audit that scratch before failing. An incremental
#                       build does not rewrite a module's trace unless the
#                       compile job that owns the trace runs again, so the trace
#                       can be older than the sources: after an `import
#                       Foundation` is removed, it still names Foundation. The
#                       repository gate passes this flag. A stale trace can also
#                       hide a new import; the clean build that CI makes, and
#                       the source import check, cover that case.
#   --dump <file>       also write the sorted list of local modules the walk
#                       visited (used once to prove the two modes equivalent).

set -eu

repo_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$repo_root"

if ! command -v python3 >/dev/null 2>&1; then
  >&2 echo "check_foundation_free_layers requires python3 to parse module traces."
  exit 1
fi

layers="SwiftTUIPrimitives SwiftTUIGraph SwiftTUICore SwiftTUIViews SwiftTUIRuntime SwiftTUIAnimatedImage SwiftTUIWASIHostWireBridge SwiftTUIWASI"
scratch=".build/foundation-audit"
trace_dir=""
dump_file=""
confirm_with_clean_build=0

while [ "$#" -gt 0 ]; do
  case "$1" in
  --trace-dir)
    shift
    if [ "$#" -eq 0 ] || [ -z "$1" ]; then
      >&2 echo "--trace-dir requires a directory."
      exit 2
    fi
    trace_dir=$1
    ;;
  --confirm-with-clean-build)
    confirm_with_clean_build=1
    ;;
  --dump)
    shift
    if [ "$#" -eq 0 ] || [ -z "$1" ]; then
      >&2 echo "--dump requires a file path."
      exit 2
    fi
    dump_file=$1
    ;;
  *)
    >&2 echo "usage: $0 [--trace-dir <dir> [--confirm-with-clean-build]] [--dump <file>]"
    exit 2
    ;;
  esac
  shift
done

# Prints one line per violation found in the traces under the directory $1.
audit_traces() {
  SWIFTTUI_FOUNDATION_AUDIT_DUMP="$dump_file" python3 - "$1" $layers <<'PY'
import glob
import json
import os
import re
import sys

# realpath, not abspath: `.build/debug` is a symlink to `.build/<triple>/debug`,
# and the trace records name modules by their real path. The containment test
# below decides which modules are local (and therefore walked), so a symlinked
# scratch would silently make the transitive walk shallow.
scratch = os.path.realpath(sys.argv[1])
layers = sys.argv[2:]
dump_path = os.environ.get("SWIFTTUI_FOUNDATION_AUDIT_DUMP", "")

# Exact module names that mean "Foundation reached this module". The
# `_DarwinFoundation*` stdlib overlays are intentionally excluded.
forbidden = re.compile(
    r"^(Foundation|FoundationEssentials|FoundationInternationalization"
    r"|FoundationNetworking|FoundationXML|CoreFoundation)$"
)


def last_record(path):
    # `-emit-loaded-module-trace` appends one JSON object per compile (JSONL);
    # the final record reflects the most recent compilation of current sources.
    record = None
    for line in open(path):
        line = line.strip()
        if line:
            record = json.loads(line)
    return record


def trace_for(module):
    matches = glob.glob(
        os.path.join(scratch, "**", f"{module}.build", f"{module}.trace.json"),
        recursive=True,
    )
    return matches[0] if matches else None


def loaded_modules(record):
    # Yields (module_name, swiftmodule_path) for every loaded .swiftmodule.
    # SDK/toolchain modules appear as a `Foo.swiftmodule/<arch>.swiftinterface`
    # directory; SwiftPM-built local modules appear as a single `Foo.swiftmodule`
    # file (no trailing slash) — so accept either a `/` or end-of-string after it.
    for entry in record.get("swiftmodules", []):
        path = entry if isinstance(entry, str) else entry.get("name", "")
        match = re.search(r"/([^/]+)\.swiftmodule(?:/|$)", path)
        if match:
            yield match.group(1), path


failures = []
# Walk the entire LOCAL module closure reachable from the Foundation-free layers.
# A module is "local" (first-party, vendored, or an SPM dependency we build) when
# its .swiftmodule lives under our scratch build dir; toolchain/SDK modules do
# not. Each module's own trace reveals a Foundation import that its interface may
# not expose to its dependents, so every local module must be inspected directly.
to_visit = list(layers)
visited = set()
while to_visit:
    module = to_visit.pop()
    if module in visited:
        continue
    visited.add(module)

    trace = trace_for(module)
    record = last_record(trace) if trace else None
    if not record or not record.get("swiftmodules"):
        failures.append(f"{module}: missing or empty loaded-module trace (build issue)")
        continue

    found = set()
    for name, path in loaded_modules(record):
        if forbidden.match(name):
            found.add(name)
        elif os.path.commonpath([scratch, os.path.realpath(path)]) == scratch and name not in visited:
            to_visit.append(name)
    if found:
        failures.append(f"{module}: imports {', '.join(sorted(found))}")

if dump_path:
    with open(dump_path, "w") as dump:
        for name in sorted(visited):
            dump.write(name + "\n")

for failure in sorted(failures):
    print(failure)
PY
}

# Builds the layers into the scratch directory, with a trace for each module.
build_clean_traces() {
  rm -rf "$scratch"
  mkdir -p "$scratch"

  # The two leaf targets have independent dependency graphs: SwiftTUIWASI
  # stands on SwiftTUIRuntime, and SwiftTUIAnimatedImage stands apart. SwiftPM
  # takes one --target per build; share the scratch directory for their common
  # layers.
  for target in SwiftTUIWASI SwiftTUIAnimatedImage; do
    echo "[check_foundation_free_layers] Building $target with -emit-loaded-module-trace..." >&2
    if ! swiftly run swift build --build-system native --scratch-path "$scratch" --target "$target" \
      -Xswiftc -emit-loaded-module-trace >>"$scratch/build.log" 2>&1; then
      >&2 echo "[check_foundation_free_layers] build failed:"
      >&2 tail -40 "$scratch/build.log"
      exit 1
    fi
  done
}

if [ -n "$trace_dir" ]; then
  if [ ! -d "$trace_dir" ]; then
    >&2 echo "[check_foundation_free_layers] no such trace directory: $trace_dir"
    >&2 echo "Build first with -Xswiftc -emit-loaded-module-trace, or run without --trace-dir."
    exit 1
  fi
  echo "[check_foundation_free_layers] Auditing existing module traces under $trace_dir..." >&2
  violations=$(audit_traces "$trace_dir")
  if [ -n "$violations" ] && [ "$confirm_with_clean_build" -eq 1 ]; then
    >&2 echo "[check_foundation_free_layers] The existing traces report Foundation:"
    >&2 printf '  %s\n' "$violations"
    >&2 echo "[check_foundation_free_layers] An incremental build can leave a trace older than its sources. Confirming with a clean build..."
    build_clean_traces
    violations=$(audit_traces "$scratch")
    if [ -z "$violations" ]; then
      >&2 echo "[check_foundation_free_layers] The existing traces were stale: a clean build of the layers loads no Foundation."
    fi
  fi
else
  build_clean_traces
  violations=$(audit_traces "$scratch")
fi

if [ -n "$violations" ]; then
  >&2 echo "Foundation reached a Foundation-free layer through its transitive"
  >&2 echo "module graph:"
  >&2 echo ""
  >&2 printf '  %s\n' "$violations"
  >&2 echo ""
  >&2 echo "The audited layers ($layers) and their dependencies"
  >&2 echo "must stay Foundation-free through the entire dependency graph. Find the"
  >&2 echo "dependency that imports Foundation and remove or replace it. One Foundation"
  >&2 echo "call on a WASI app's path triples its download; this script's header has"
  >&2 echo "the measurement."
  exit 1
fi

echo "[check_foundation_free_layers] ok — $layers load no Foundation transitively." >&2
