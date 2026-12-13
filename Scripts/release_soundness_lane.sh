#!/usr/bin/env sh

# F05: release-configuration soundness lane.
#
# Before this lane, zero `swift test -c release` executions existed in any
# gate (24 debug steps): the sampled release soundness probe never ran in CI,
# and the deliberate release-only behavioral divergences (raster
# `.trustSoundDamage`, delta-checkpoint trust, release-checked isolation
# traps) shipped unobserved. This lane runs the pipeline, runtime, stress,
# and reconciliation suites in release with the probe forced on for every
# frame and violation tracing enabled, so the release-only arms actually
# execute and any violation is printed into the CI log.
#
# Not part of the push/PR gate: nightly-if-changed, every release tag, and
# dispatch via .github/workflows/release-soundness.yml.
#
# Execution shape (since 2026-08-31). The SwiftTUIRuntimeTests surface runs
# SERIALIZED, in the same shards as the repo gate (Scripts/data/runtime-shards.txt
# through Scripts/lib/runtime_shards.sh), each launch under the gate's silence
# watchdog (Scripts/lib/step_watchdog.sh) and followed by the
# serialized-execution assertion. Until then this lane was the only place in
# the org that ran the run-loop suites in ONE parallel `swift test` — about
# 1,600 tests in flight on a four-vCPU runner — and it had not been green
# since 2026-08-04. That shape failed in two ways no other gate could show,
# because no other gate has it:
#   * the real-time animator pins (KeyframeAnimator, PhaseAnimator,
#     ContentTransition) starved on the one main-actor executor every test
#     shares: an 800 ms animation observed as [start, end] with no frame
#     between, a phase never leaving rest inside a 32 s scaled wait;
#   * the whole process froze one to ten seconds into the run — none of the
#     ~1,600 in-flight tests progressed for 65 minutes (flake register entry
#     14's shape at extreme parallelism) — and cost the 90-minute job cap with
#     no dump.
# the coordination repo's docs/swift-tui/KNOWN-TEST-FLAKES.md entry 20 has the record.
#
# Modes:
#   (default)          every part below in order: build once, then unsharded,
#                      and each shard in the manifest's order.
#   --part unsharded   what no shard runs: SwiftTUICoreTests in one parallel
#                      launch (the gate's unsharded lane runs its non-runtime
#                      targets the same way), then each of the manifest's
#                      isolated SwiftTUIRuntimeTests suites in its own serialized
#                      launch, minus the ones the --soak step owns.
#   --part <shard>     one serialized SwiftTUIRuntimeTests shard (A, B, C, ...),
#                      minus the isolated suites and the load-flaky run-loop
#                      suites documented in
#                      the coordination repo's docs/swift-tui/KNOWN-TEST-FLAKES.md.
#   --soak             ONLY the suites that the parts leave out: the
#                      historically load-flaky ones and the isolated async
#                      ones, each in its own serialized launch. Every failure
#                      is gating; diagnose its actual signature.
#   --race-checks      stress + reconciliation subset rebuilt with
#                      -enable-actor-data-race-checks, serialized.
#   --build-only       the release build every other mode starts with, and
#                      nothing else. CI's build job runs this once per
#                      workflow run (Scripts/build_ci_release_test_bundle.sh)
#                      so the build's flags stay spelled in this file alone.
#   --dry-run          print every swift invocation instead of running it
#                      (composes with any mode above).
#   --prebuilt         verify the exact-revision release bundle the workflow
#                      restored (Scripts/ci_test_bundle.py verify --kind
#                      release) instead of building. Composes with the default
#                      mode, --part and --soak. --race-checks cannot use
#                      it: that flag changes the build signature, so its
#                      binaries are a different build.
#
# Every mode builds once (`swift build -c release --build-tests`) and runs
# its launches with `--skip-build`. That keeps the release build outside the
# per-launch watchdog: a whole-module compile prints nothing for minutes
# while very busy, which is exactly the shape the watchdog would otherwise
# have to be widened to tolerate — and a widened watchdog is one that no
# longer fires inside the job cap for the stall it exists to catch.
#
# In CI the build happens once per workflow run, in its own job, and every
# part restores that bundle with --prebuilt. Until 2026-11-15 each of the four
# parts compiled the identical release bundle for itself: four chances per run
# for the one build to fail, and four runners spent on one result.
# the coordination repo's docs/swift-tui/KNOWN-TEST-FLAKES.md entry 26 has the record.

set -eu

repo_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$repo_root"

. "$repo_root/Scripts/lib/fixture_recording.sh"
refuse_fixture_recording

SWIFT="swift"
if command -v swiftly >/dev/null 2>&1; then
  SWIFT="swiftly run swift"
fi

# SwiftTUIRuntimeTests is compiled per file, in batches, instead of as one whole
# module (Package.swift reads SWIFTTUI_RELEASE_TESTS_PER_FILE and explains
# the compiler behaviour). The framework targets keep their whole-module
# release build; those are what this lane observes. Swift Build, the default
# build system, cannot compile one release target per file, so every
# invocation names the native build system — the Repo Gate's build system
# (Scripts/test_all.sh). Build and test launches must agree on it: they look
# for the products in different layouts.
SWIFTTUI_RELEASE_TESTS_PER_FILE=1 && export SWIFTTUI_RELEASE_TESTS_PER_FILE
BUILD_SYSTEM="--build-system native"

SWIFTTUI_SOUNDNESS_PROBE=1 && export SWIFTTUI_SOUNDNESS_PROBE
SWIFTTUI_SOUNDNESS_PROBE_SAMPLE=1 && export SWIFTTUI_SOUNDNESS_PROBE_SAMPLE
SWIFTTUI_SOUNDNESS_PROBE_TRACE=1 && export SWIFTTUI_SOUNDNESS_PROBE_TRACE
# The collection probes (realization + list-layout derivation) are DEBUG-default
# and release-opt-in; the windowing suites assert through them, so this lane
# arms them the same way it forces the soundness probe on.
SWIFTTUI_COLLECTION_PROBES=1 && export SWIFTTUI_COLLECTION_PROBES

# Per-launch silence watchdog, the same knobs and defaults as the repo gate
# (Scripts/test_all.sh; the header of Scripts/lib/step_watchdog.sh explains
# each). Worst-case kill of a silent launch = idle bound + busy grace + kill
# grace = 910 s at these defaults; the workflow sets the deadline to its job
# cap so a watchdog that could not fire inside it refuses to start. The build
# is deliberately not under it (see the header).
step_timeout_seconds=${SWIFTTUI_TEST_STEP_TIMEOUT_SECONDS:-600}
step_timeout_kill_grace_seconds=${SWIFTTUI_TEST_TIMEOUT_KILL_GRACE_SECONDS:-10}
step_absolute_timeout_seconds=${SWIFTTUI_TEST_STEP_ABSOLUTE_TIMEOUT_SECONDS:-2400}
step_output_probe_ticks=${SWIFTTUI_TEST_STEP_OUTPUT_PROBE_TICKS:-25}
step_busy_grace_seconds=${SWIFTTUI_TEST_STEP_BUSY_GRACE_SECONDS:-300}
step_busy_min_cpu_percent=${SWIFTTUI_TEST_STEP_BUSY_MIN_CPU_PERCENT:-25}
step_watchdog_deadline_seconds=${SWIFTTUI_TEST_STEP_WATCHDOG_DEADLINE_SECONDS:-0}
. "$repo_root/Scripts/lib/step_watchdog.sh"
validate_timeout_configuration

runtime_shard_manifest=$repo_root/Scripts/data/runtime-shards.txt
. "$repo_root/Scripts/lib/runtime_shards.sh"

# The load-flaky run-loop suites (flake #1's usual homes) plus the
# high-contention async suites the debug gate also isolates. Both sets run
# only in --soak, the gating runtime soak; the parts skip them.
FLAKY_SUITES="InteractiveRuntimeTests PortalPrimitiveTests ActorIsolationSurfaceTests"
ISOLATED_ASYNC_SUITES="AsyncLifecycleGenerationTests AsyncFrameTailRenderingTests TaskReadsUnbodiedStateTests"

usage_error() {
  >&2 echo "$1"
  >&2 echo "usage: Scripts/release_soundness_lane.sh [--dry-run] [--prebuilt] [--part unsharded|<shard> | --soak | --race-checks | --build-only]"
  exit 2
}

mode=""
part=""
dry_run=0
prebuilt=0
while [ "$#" -gt 0 ]; do
  case "$1" in
  --dry-run)
    dry_run=1
    ;;
  --prebuilt)
    prebuilt=1
    ;;
  --part)
    [ "$#" -ge 2 ] || usage_error "--part requires a value (unsharded or a shard id)"
    [ -z "$mode" ] || usage_error "only one mode may be given"
    mode=--part
    part=$2
    shift
    ;;
  --part=*)
    [ -z "$mode" ] || usage_error "only one mode may be given"
    mode=--part
    part=${1#--part=}
    ;;
  --soak | --race-checks | --build-only)
    [ -z "$mode" ] || usage_error "only one mode may be given"
    mode=$1
    ;;
  *)
    usage_error "unknown argument: $1"
    ;;
  esac
  shift
done

if [ "$prebuilt" -eq 1 ]; then
  case "$mode" in
  --race-checks)
    usage_error "--prebuilt cannot be combined with --race-checks: its flag changes the build signature"
    ;;
  --build-only)
    usage_error "--prebuilt cannot be combined with --build-only"
    ;;
  esac
fi

case "$mode" in
"") mode_slug=default ;;
--soak) mode_slug=soak ;;
--race-checks) mode_slug=race-checks ;;
--build-only) mode_slug=build-only ;;
--part)
  if [ "$part" != unsharded ] && [ -z "$(manifest_shard_regex "$part")" ]; then
    usage_error "unknown part: $part (expected unsharded or one of: $(manifest_shard_ids | tr '\n' ' '))"
  fi
  mode_slug=part-$part
  ;;
esac
mode_label=${mode:-default}
if [ "$mode" = --part ]; then
  mode_label="--part $part"
fi

soundness_trace_root=${SWIFTTUI_SOUNDNESS_TRACE_ROOT:-"$repo_root/.build/soundness-trace/release-$mode_slug"}
lane_log_root=${SWIFTTUI_RELEASE_LANE_LOG_ROOT:-"$repo_root/.build/release-soundness-logs/$mode_slug"}
if [ "$dry_run" -eq 0 ] && [ "$mode" != --build-only ]; then
  for root in "$soundness_trace_root" "$lane_log_root"; do
    if [ -d "$root" ]; then
      find "$root" -type f -name '*.log' -delete
    fi
    mkdir -p "$root"
  done
fi
release_test_index=0
last_launch_log=""

# `swift test -c release` compiles with testability on (its
# `--enable-testable-imports` default), which every `@testable import` in the
# test targets needs; `swift build` has no such switch and in release leaves it
# off, so the build carries `-enable-testing` itself. The lane has therefore
# always run release-with-testability; only the spelling moved.
#
# With --prebuilt the binaries were built by this same function in the
# workflow's build job. The receipt binds them to this revision, toolchain,
# architecture and workspace path, so nothing stale or foreign can be run.
release_build() {
  if [ "$prebuilt" -eq 1 ]; then
    echo "==> python3 Scripts/ci_test_bundle.py verify --kind release"
    if [ "$dry_run" -eq 1 ]; then
      return 0
    fi
    python3 Scripts/ci_test_bundle.py verify --kind release
    return 0
  fi
  echo "==> $SWIFT build $BUILD_SYSTEM -c release --build-tests -Xswiftc -enable-testing $*"
  if [ "$dry_run" -eq 1 ]; then
    return 0
  fi
  # shellcheck disable=SC2086
  $SWIFT build $BUILD_SYSTEM -c release --build-tests -Xswiftc -enable-testing "$@"
}

# One `swift test` launch under the watchdog. The trace file is created up
# front, as the gate does, so a launch that records no violation still leaves
# a file for the merged scan's artifact to carry.
release_test() {
  release_test_index=$((release_test_index + 1))
  SWIFTTUI_SOUNDNESS_PROBE_TRACE_FILE=$soundness_trace_root/invocation-$release_test_index.log
  export SWIFTTUI_SOUNDNESS_PROBE_TRACE_FILE
  last_launch_log=$lane_log_root/invocation-$release_test_index.log
  status_file=$lane_log_root/invocation-$release_test_index.status
  timeout_file=$lane_log_root/invocation-$release_test_index.timeout
  echo "==> $SWIFT test $BUILD_SYSTEM -c release --skip-build $*"
  if [ "$dry_run" -eq 1 ]; then
    return 0
  fi
  : >"$SWIFTTUI_SOUNDNESS_PROBE_TRACE_FILE"
  # shellcheck disable=SC2086
  if run_logged_command "$last_launch_log" "$status_file" "$timeout_file" \
    Scripts/run_selected_tests.sh $SWIFT test $BUILD_SYSTEM -c release --skip-build "$@"; then
    rm -f "$status_file" "$timeout_file"
    return 0
  fi
  exit_code=$(read_step_exit_code "$status_file")
  if [ -f "$timeout_file" ]; then
    >&2 echo "TIMEOUT: swift test $* ($(cat "$timeout_file"))"
  else
    >&2 echo "FAIL: swift test $* (exit $exit_code)"
  fi
  rm -f "$status_file" "$timeout_file"
  exit 1
}

# A serialized launch, and the assertion that it WAS serialized. `--no-parallel`
# is the only spelling that serializes swift-testing: bare `--num-workers 1`
# failed SwiftPM argument validation (this lane's flaky arm died 130 ms in from
# 2026-07-03 to 2026-07-07 while its continue-on-error step reported green), and
# `--parallel --num-workers 1` validated but bounds only XCTest worker
# processes — swift-testing kept its own in-process concurrency, measured at
# peak 1645 tests in flight (flake register entry 14). A green launch cannot
# tell "serialized" from "flag ignored", so the shape is measured from the log.
release_test_serialized() {
  release_test "$@" --no-parallel
  if [ "$dry_run" -eq 1 ]; then
    return 0
  fi
  Scripts/check_serialized_execution.sh "$last_launch_log"
}

is_soak_suite() {
  for candidate in $FLAKY_SUITES $ISOLATED_ASYNC_SUITES; do
    if [ "$candidate" = "$1" ]; then
      return 0
    fi
  done
  return 1
}

run_part_unsharded() {
  release_test --filter SwiftTUICoreTests
  # The manifest's isolated suites, each in its own serialized launch, as the
  # gate's unsharded lane runs them. PerTickPresentCadenceTests deliberately
  # suppresses trace emission across awaits while it proves the
  # completed-frame disposal arm: that process-global window must stay out of
  # any broad process so unrelated violations cannot be hidden. The
  # --soak step owns the rest of the isolated set.
  for suite in $(manifest_isolated_suites); do
    if is_soak_suite "$suite"; then
      continue
    fi
    # The loader and its integration suite are compiled only with DEBUG.
    # The debug unsharded lane owns this coverage; an optimized launch is empty.
    if [ "$suite" = HotReloadLoaderTests ]; then
      continue
    fi
    release_test_serialized --filter "SwiftTUIRuntimeTests.$suite"
  done
}

# Regex characters must not be glob-expanded while the manifest lines are
# re-split into arguments, hence the `set -f` bracket.
run_part_shard() {
  shard=$1
  set -f
  # shellcheck disable=SC2046
  set -- $(runtime_shard_test_args "$shard")
  set +f
  for suite in $FLAKY_SUITES; do
    set -- "$@" --skip "SwiftTUIRuntimeTests.$suite"
  done
  release_test_serialized "$@"
}

case "$mode" in
--build-only)
  release_build
  echo "release soundness lane ($mode_label) built"
  exit 0
  ;;
--soak)
  release_build
  # Flake #1's prescribed dynamic pursuit (the coordination repo's docs/swift-tui/KNOWN-TEST-FLAKES.md): all
  # statically identified corruptor candidates are resolved (release-checked
  # or deleted outright), so if the corruption ever recurs the lead is heap
  # misuse, not an isolation race. glibc allocator guards make that trap
  # near the corruption site instead of surfacing as anonymous torn bytes:
  # MALLOC_CHECK_=3 aborts on detected heap misuse, MALLOC_PERTURB_ poisons
  # freed memory. Inert on macOS (glibc-only), active on the Linux soak.
  # Exported after the build so the compiler does not run under them.
  MALLOC_CHECK_=3 && export MALLOC_CHECK_
  MALLOC_PERTURB_=165 && export MALLOC_PERTURB_
  for suite in $FLAKY_SUITES $ISOLATED_ASYNC_SUITES; do
    release_test_serialized --filter "SwiftTUIRuntimeTests.$suite"
  done
  ;;
--race-checks)
  # The flag rides on the build only: `--skip-build` runs the binaries that
  # build produced, and SwiftPM keys the build signature on the flag, so a
  # plain release build in the same tree is recompiled rather than reused.
  release_build -Xswiftc -enable-actor-data-race-checks
  release_test_serialized \
    --filter 'SwiftTUIRuntimeTests.(FrameworkStressTests|BoundedReconciliationTests|DirtyTrackingCoherenceTests|RetainedSubtreeReuseTests|RuntimeRenderPipelineTests|PipelineContractTests)'
  ;;
--part)
  release_build
  if [ "$part" = unsharded ]; then
    run_part_unsharded
  else
    run_part_shard "$part"
  fi
  ;;
"")
  release_build
  run_part_unsharded
  for shard in $(manifest_shard_ids); do
    run_part_shard "$shard"
  done
  ;;
esac

if [ "$dry_run" -eq 0 ]; then
  Scripts/scan_soundness_traces.sh \
    "$soundness_trace_root" \
    Scripts/soundness_quarantine.txt
fi

echo "release soundness lane ($mode_label) passed"
