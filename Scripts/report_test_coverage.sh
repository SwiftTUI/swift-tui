#!/usr/bin/env sh

set -eu

# Writes a line-coverage report for the root package, in lcov format, to
# .build/coverage/lcov.info and prints the overall figure.
#
# Usage:
#   Scripts/report_test_coverage.sh
#
# Set SWIFTTUI_COVERAGE_ARTIFACT_PATH to also copy the report to that path.
# The per-launch watchdog takes the same SWIFTTUI_TEST_STEP_* overrides as the
# repo gate (Scripts/test_all.sh).
#
# Every run deletes .build/coverage and builds the package and its tests
# instrumented from nothing, so the modules under test are compiled from the
# sources on disk in this run and none is reused from an earlier one. Each
# test launch then runs `--skip-build` against that one build. The scratch
# path is separate from the gate's, so this build and the gate's never
# invalidate each other.
#
# The tests launch in the repo gate's partition rather than as one unfiltered
# `swift test`: the SwiftTUIRuntimeTests runtime surface must run serialized, and one
# parallel launch of the whole package does not get through it reliably. That
# is one parallel launch of everything else, the contention-sensitive targets
# and the isolated suites each alone, then the serialized runtime shards.
# Shards and isolated suites are read from Scripts/data/runtime-shards.txt
# through the gate's reader, so a suite added there is picked up here.
#
# The report covers the package's own sources. Test targets, the fixtures
# under Tests/ and dependency checkouts are left out.
#
# HotReloadLoaderTests does not run here. It compiles its reload images
# against <repo>/.build/debug/Modules, the gate's build tree, which this
# script neither builds nor reads; the image-loading paths of HotReloadLoader
# therefore read as uncovered.
#
# A failed or timed-out launch does not stop the run. A test process that
# exits normally has still written its profile, so the report is produced
# either way, and the script exits 1 to say it came from a run that was not
# green. A build or export failure exits 1 without a report.

repo_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$repo_root"

usage() {
  sed -n '5,13p' "$0" | sed 's/^# \{0,1\}//'
}

for argument; do
  case "$argument" in
  -h | --help)
    usage
    exit 0
    ;;
  *)
    >&2 echo "Unknown argument: $argument"
    usage >&2
    exit 1
    ;;
  esac
done

if [ "$(uname -s)" = "Linux" ]; then
  export DISABLE_EXPLICIT_PLATFORMS=1
fi

coverage_root=$repo_root/.build/coverage
scratch=$coverage_root/build
profile_root=$coverage_root/profraw
log_root=$coverage_root/logs
launches_file=$coverage_root/launches.txt
report=$coverage_root/lcov.info
any_failed=0

# Per-launch silence watchdog, the same knobs and defaults as the repo gate
# (the header of Scripts/lib/step_watchdog.sh explains each). The build is not
# under it: a compile prints nothing for minutes while very busy.
step_timeout_seconds=${SWIFTTUI_TEST_STEP_TIMEOUT_SECONDS:-1200}
step_timeout_kill_grace_seconds=${SWIFTTUI_TEST_TIMEOUT_KILL_GRACE_SECONDS:-10}
step_absolute_timeout_seconds=${SWIFTTUI_TEST_STEP_ABSOLUTE_TIMEOUT_SECONDS:-$((step_timeout_seconds * 4))}
step_output_probe_ticks=${SWIFTTUI_TEST_STEP_OUTPUT_PROBE_TICKS:-25}
step_busy_grace_seconds=${SWIFTTUI_TEST_STEP_BUSY_GRACE_SECONDS:-$((step_timeout_seconds / 2))}
step_busy_min_cpu_percent=${SWIFTTUI_TEST_STEP_BUSY_MIN_CPU_PERCENT:-25}
step_watchdog_deadline_seconds=${SWIFTTUI_TEST_STEP_WATCHDOG_DEADLINE_SECONDS:-0}
. "$repo_root/Scripts/lib/step_watchdog.sh"
validate_timeout_configuration

runtime_shard_manifest=$repo_root/Scripts/data/runtime-shards.txt
. "$repo_root/Scripts/lib/runtime_shards.sh"

# Every invocation names the gate's build system, whose artifact layout the
# test-bundle lookup below reads, and carries one flag set: SwiftPM treats
# flags as part of the build signature, so the build and the launches must
# agree or a launch would not find the products it is meant to test.
run_swift() {
  swift_subcommand=$1
  shift
  set -- swiftly run swift "$swift_subcommand" \
    --build-system native --scratch-path "$scratch" --enable-code-coverage "$@"
  if [ "$swift_subcommand" = test ]; then
    set -- "$repo_root/Scripts/run_selected_tests.sh" "$@"
  fi
  "$@"
}

record_launch() {
  printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" >>"$launches_file"
}

# collect_profiles <destination> <marker written before the launch>
collect_profiles() {
  mkdir -p "$1"
  # SwiftPM writes every launch's raw profiles into one directory and empties
  # it when the next launch starts, so they are moved out after each one.
  for profile in "$codecov_dir"/*.profraw; do
    if [ -f "$profile" ]; then
      mv "$profile" "$1/"
    fi
  done
  # A child started without the test's environment has no LLVM_PROFILE_FILE
  # and writes default.profraw into the working directory; the entry-point
  # fixtures are launched with TERM and LANG only. Such children overwrite
  # one another there, so this is the last one's profile. Taking it also
  # keeps the working tree clean.
  if [ -n "$(find "$repo_root/default.profraw" -newer "$2" 2>/dev/null)" ]; then
    mv "$repo_root/default.profraw" "$1/"
  fi
}

# run_launch <name> <swift test selection arguments...>
run_launch() {
  launch=$1
  shift
  status_file=$log_root/$launch.status
  timeout_file=$log_root/$launch.timeout
  started_marker=$log_root/$launch.started
  attempt=1
  launch_started=$(date +%s)

  echo ""
  echo "==> $launch"

  while :; do
    log_file=$log_root/$launch-$attempt.log
    : >"$started_marker"
    if run_logged_command "$log_file" "$status_file" "$timeout_file" \
      run_swift test --skip-build "$@" >/dev/null 2>&1; then
      status=PASS
    elif [ -f "$timeout_file" ]; then
      status=TIMEOUT
    else
      status=FAIL
    fi
    collect_profiles "$profile_root/$launch-$attempt" "$started_marker"
    rm -f "$status_file" "$timeout_file" "$started_marker"

    # A launch the watchdog killed wrote no profile. Launch it once more.
    if [ "$status" != TIMEOUT ] || [ "$attempt" -ge 2 ]; then
      break
    fi
    >&2 echo "TIMEOUT: $launch; launching it once more. Log: $log_file"
    attempt=$((attempt + 1))
  done

  elapsed=$(($(date +%s) - launch_started))
  summary=$(grep -E 'Test run with [0-9]+ tests? ' "$log_file" | tail -n 1 | sed 's/^[^T]*//' || true)
  echo "$status: $launch (${elapsed}s) $summary"
  record_launch "$status" "$launch" "${elapsed}s" "$summary"

  if [ "$status" != PASS ]; then
    any_failed=1
    >&2 echo "Log: $log_file"
    >&2 tail -n 20 "$log_file"
  fi
}

run_runtime_shard() {
  shard_id=$1
  # Regex characters must not be glob-expanded while the manifest lines are
  # re-split into arguments.
  set -f
  # shellcheck disable=SC2046
  set -- $(runtime_shard_test_args "$shard_id")
  set +f
  run_launch "runtime-$shard_id" --no-parallel "$@"
}

echo "==> Build instrumented from nothing ($scratch)"
rm -rf "$coverage_root"
mkdir -p "$profile_root" "$log_root"
: >"$launches_file"

# `--build-tests` also builds the entry-point fixture executables, which are
# not dependencies of the test target that launches them from disk.
if ! run_swift build --build-tests >"$coverage_root/build.log" 2>&1; then
  >&2 tail -n 40 "$coverage_root/build.log"
  >&2 echo "The instrumented build failed. Log: $coverage_root/build.log"
  exit 1
fi

bin_path=$(run_swift build --show-bin-path)
codecov_dir=$bin_path/codecov

# The gate's unsharded lane: one parallel launch, then the targets it keeps
# out of that launch, each in its own process.
run_launch unsharded-parallel \
  --skip '^SwiftTUIRuntimeTests\.' \
  --skip '^EntryPointLaunchTests\.' \
  --skip '^SwiftTUICLITests\.' \
  --skip '^SwiftTUIPTYPrimitivesTests\.' \
  --skip '^SwiftTUIWebHostTests\.' \
  --skip '^SwiftTUIVendorUnixSignalsTests\.'
run_launch cli --filter SwiftTUICLITests \
  --skip SwiftTUICLITests.AdversarialSetEAttachLifetimeTests
run_launch cli-attach-lifetime --filter SwiftTUICLITests.AdversarialSetEAttachLifetimeTests
run_launch pty --filter SwiftTUIPTYPrimitivesTests
run_launch webhost --filter SwiftTUIWebHostTests
run_launch unix-signals --filter SwiftTUIVendorUnixSignalsTests
run_launch entry-point-launch --filter EntryPointLaunchTests

# The SwiftTUIRuntimeTests suites every runtime shard skips, each alone and
# serialized.
for suite in $(manifest_isolated_suites); do
  if [ "$suite" = HotReloadLoaderTests ]; then
    echo ""
    echo "SKIP: isolated-$suite (compiles against the gate's .build/debug/Modules)"
    record_launch SKIP "isolated-$suite" - "compiles against the gate's .build/debug/Modules"
    continue
  fi
  run_launch "isolated-$suite" --no-parallel --filter "SwiftTUIRuntimeTests.$suite"
done

# The environment-gated resolve paths the gate launches separately.
SWIFTTUI_STACK_LEAN_PROFILE=1 && export SWIFTTUI_STACK_LEAN_PROFILE
run_launch cadence-lean --filter SwiftTUIRuntimeTests.PerTickPresentCadenceTests
SWIFTTUI_LEAN_RETAINED_REUSE=1 && export SWIFTTUI_LEAN_RETAINED_REUSE
run_launch cadence-lean-reuse \
  --filter 'SwiftTUIRuntimeTests.PerTickPresentCadenceTests|LeanRetainedReuseGateTests'
unset SWIFTTUI_STACK_LEAN_PROFILE SWIFTTUI_LEAN_RETAINED_REUSE
SWIFTTUI_ASSERT_ITERATIVE_RESOLVE=1 && export SWIFTTUI_ASSERT_ITERATIVE_RESOLVE
run_launch cadence-iterative --filter SwiftTUIRuntimeTests.PerTickPresentCadenceTests
unset SWIFTTUI_ASSERT_ITERATIVE_RESOLVE

# The gate's runtime lane: the serialized SwiftTUIRuntimeTests shards.
for runtime_shard in $(manifest_shard_ids); do
  run_runtime_shard "$runtime_shard"
done

echo ""
echo "==> Export"
find "$profile_root" -name '*.profraw' >"$coverage_root/profraw.list"
if [ ! -s "$coverage_root/profraw.list" ]; then
  >&2 echo "No launch wrote a raw profile under $profile_root."
  exit 1
fi

# The test bundle is a directory on Darwin and the executable itself elsewhere.
test_binary=""
for bundle in "$bin_path"/*PackageTests.xctest; do
  if [ -d "$bundle" ]; then
    test_binary=$bundle/Contents/MacOS/$(basename "$bundle" .xctest)
  elif [ -f "$bundle" ]; then
    test_binary=$bundle
  fi
done
if [ ! -f "$test_binary" ]; then
  >&2 echo "No test bundle under $bin_path."
  exit 1
fi

# The toolchain's own llvm tools: the raw profile format is tied to its LLVM.
# A profile a killed process left truncated is skipped with a warning.
swiftly run llvm-profdata merge --failure-mode=warn --sparse \
  --input-files="$coverage_root/profraw.list" -o "$coverage_root/merged.profdata"

# Sources under the repository, less the scratch path (dependency checkouts)
# and every Tests directory (test targets and their fixtures).
root_pattern=$(printf '%s' "$repo_root" | sed 's/[][(){}.*+?^$|\\]/\\&/g')
swiftly run llvm-cov export -format=lcov \
  -instr-profile "$coverage_root/merged.profdata" \
  -ignore-filename-regex="^$root_pattern/(\.build/|(.*/)?Tests/)" \
  "$test_binary" "$repo_root" >"$report.partial"
mv "$report.partial" "$report"

echo ""
echo "Launches:"
cat "$launches_file"
echo ""
echo "Coverage report: $report"
awk -F: '
  $1 == "SF" { files += 1 }
  $1 == "LF" { found += $2 }
  $1 == "LH" { hit += $2 }
  END {
    printf "Line coverage: %.1f%% (%d of %d lines in %d files)\n",
      found ? 100 * hit / found : 0, hit, found, files
  }
' "$report"

if [ -n "${SWIFTTUI_COVERAGE_ARTIFACT_PATH:-}" ]; then
  artifact_path=$SWIFTTUI_COVERAGE_ARTIFACT_PATH
  mkdir -p "$(dirname "$artifact_path")"
  cp "$report" "$artifact_path"
  echo "Coverage artifact: $artifact_path"
fi

if [ "$any_failed" -ne 0 ]; then
  >&2 echo "At least one launch failed or timed out; the report is from that run."
  exit 1
fi
