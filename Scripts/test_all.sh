#!/usr/bin/env bash
# Launcher checks run independently of the core source tree.
set -euo pipefail
cd "$(dirname "$0")/.."
export SWIFTTUI_WARNINGS_AS_ERRORS=1
lane=all
while (( $# )); do
  case "$1" in
    --lane) lane=$2; shift ;;
    --lane=*) lane=${1#*=} ;;
    --clean) swiftly run swift package clean ;;
    --skip-bun-install|--prebuilt) ;;
    *) echo "Unknown option $1" >&2; exit 2 ;;
  esac
  shift
done
if [[ "$lane" == policy || "$lane" == all ]]; then
  for policy in foundation_imports public_surface_policies concurrency_safety_policies \
    main_thread_usage webhost_package_boundary; do
    "Scripts/check_${policy}.sh"
  done
  python3 Scripts/check_environment_variables.py
  python3 Scripts/check_glyphs.py
  python3 Scripts/check_recovery_markers.py
  python3 Scripts/check_trap_sites.py
  python3 Scripts/source_inventory.py --check-ownership
  python3 Scripts/renamed_terms.py check
  if [[ "${SWIFTTUI_SKIP_PUBLIC_API_BASELINE:-0}" != 1 ]]; then
    Scripts/generate_public_api_inventory.sh --check
  fi
fi
if [[ "$lane" == unsharded || "$lane" == all ]]; then
  swiftly run swift build --build-system native --build-tests
  for fixture in AtMain Bare MainActorCommand MainActorDefault MainActorIsolation Reports Runner VerbDispatch; do
    swiftly run swift build --build-system native --product "EntryPointFixture$fixture"
  done
  swiftly run swift test --build-system native --skip-build --no-parallel
  python3 Scripts/check_terminal_signal_restore.py "$(swiftly run swift build --build-system native --show-bin-path)/EntryPointFixtureAtMain"
  bash Scripts/check_entry_point_consumers.sh
  bash Scripts/check_transition_consumer.sh
  if [[ "${SWIFTTUI_SKIP_TERMUIPERF:-0}" != 1 ]]; then
    swiftly run swift test --no-parallel --package-path Tools/TermUIPerf
  fi
elif [[ "$lane" != policy ]]; then
  echo "Unknown launcher lane $lane" >&2
  exit 2
fi
