# Shared policy-check phase for the local repo gate and the CI policy job.

run_staged_prek_hooks() {
  # Even with an empty index, prek stashes and restores unstaged files before
  # discovering that every hook has no inputs. Avoid rewriting a live checkout
  # merely to perform that no-op. Inspection failures must still fail the gate.
  if git -C "$1" diff --cached --quiet --exit-code --; then
    echo "[check_repo_policy_phase] no staged changes — skipping prek run"
    return 0
  else
    index_status=$?
    if [ "$index_status" -ne 1 ]; then
      return "$index_status"
    fi
  fi
  (
    cd "$1" && prek run
  )
}

run_repo_policy_check() {
  mode=$1
  repo_root=$2
  title=$3
  rerun_command=$4
  shift 4

  case "$mode" in
  direct)
    echo "[check_repo_policy_phase] $title"
    (
      cd "$repo_root"
      "$@"
    )
    ;;
  test-all)
    run_step "$title" "$repo_root" "$rerun_command" "$@"
    ;;
  *)
    >&2 echo "Unknown repo policy phase mode: $mode"
    return 2
    ;;
  esac
}

skip_repo_policy_check() {
  mode=$1
  title=$2
  reason=$3

  case "$mode" in
  direct)
    echo "[check_repo_policy_phase] SKIP: $title ($reason)"
    ;;
  test-all)
    skip_step "$title" "$reason"
    ;;
  *)
    >&2 echo "Unknown repo policy phase mode: $mode"
    return 2
    ;;
  esac
}

run_repo_policy_phase() {
  repo_root=$1
  mode=$2

  # The optional staged hook pass formats only the change being committed.
  # A clean index never enters prek's stash/restore path. CI does not install
  # prek: all source-policy hooks run independently below. Formatting remains
  # commit-time only because it rewrites files and requires a Swift toolchain.
  if command -v prek >/dev/null 2>&1; then
    run_repo_policy_check \
      "$mode" \
      "$repo_root" \
      "Run prek hooks (staged change)" \
      "prek run" \
      run_staged_prek_hooks "$repo_root"
  else
    echo "[check_repo_policy_phase] prek not on PATH — skipping prek run"
    echo "  standalone source-policy checks still run below"
  fi

  run_repo_policy_check "$mode" "$repo_root" "Check public client contract kit" \
    "python3 Scripts/check_client_contracts.py" python3 Scripts/check_client_contracts.py

  run_repo_policy_check "$mode" "$repo_root" "Check environment variable registry" \
    "python3 Scripts/check_environment_variables.py" python3 Scripts/check_environment_variables.py

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check main-thread usage" \
    "./Scripts/check_main_thread_usage.sh" \
    ./Scripts/check_main_thread_usage.sh

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check recovery markers" \
    "python3 Scripts/check_recovery_markers.py" \
    python3 Scripts/check_recovery_markers.py

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Test the recovery marker check" \
    "python3 Scripts/check_recovery_markers.py --self-test" \
    python3 Scripts/check_recovery_markers.py --self-test

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check the trap ledger" \
    "python3 Scripts/check_trap_sites.py" \
    python3 Scripts/check_trap_sites.py

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Test the trap ledger check" \
    "python3 Scripts/check_trap_sites.py --self-test" \
    python3 Scripts/check_trap_sites.py --self-test

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check Foundation source imports" \
    "./Scripts/check_foundation_imports.sh" \
    ./Scripts/check_foundation_imports.sh

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check standalone policy hook coverage" \
    "bun Scripts/check_policy_hook_coverage.ts" \
    bun Scripts/check_policy_hook_coverage.ts

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Test standalone policy hook coverage" \
    "bun test Scripts/check_policy_hook_coverage.test.ts Scripts/check_foundation_imports.test.ts" \
    bun test Scripts/check_policy_hook_coverage.test.ts Scripts/check_foundation_imports.test.ts

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Test the reach of the source policies" \
    "bun test Scripts/check_policy_scopes.test.ts" \
    bun test Scripts/check_policy_scopes.test.ts

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Test staged hook scope" \
    "sh Scripts/check_prek_scope.sh" \
    sh Scripts/check_prek_scope.sh

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check public-surface policies" \
    "./Scripts/check_public_surface_policies.sh" \
    ./Scripts/check_public_surface_policies.sh

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check documentation-cited paths and claims" \
    "./Scripts/check_doc_cited_paths.sh" \
    ./Scripts/check_doc_cited_paths.sh

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Test the documentation check" \
    "./Scripts/check_doc_cited_paths.sh --self-test" \
    ./Scripts/check_doc_cited_paths.sh --self-test

  # The rename ledger's gate: a name that Scripts/data/renamed_terms.tsv
  # retired must not appear again. The cited-paths check above keeps the
  # retired claims; this keeps the retired names.
  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check retired names" \
    "python3 Scripts/renamed_terms.py check" \
    python3 Scripts/renamed_terms.py check

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Test the retired-names check" \
    "python3 Scripts/renamed_terms.py --self-test" \
    python3 Scripts/renamed_terms.py --self-test

  # Documents cite a file by its name alone, so a name belongs to one file.
  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check unique file names" \
    "python3 Scripts/check_unique_basenames.py" \
    python3 Scripts/check_unique_basenames.py

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Test the unique file names check" \
    "python3 Scripts/check_unique_basenames.py --self-test" \
    python3 Scripts/check_unique_basenames.py --self-test

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check soundness oracle map" \
    "./Scripts/check_soundness_oracle_map.sh" \
    ./Scripts/check_soundness_oracle_map.sh

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check DocC coverage" \
    "./Scripts/check_docc_coverage.sh" \
    ./Scripts/check_docc_coverage.sh

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check root test-target coverage" \
    "./Scripts/check_root_test_target_coverage.sh" \
    ./Scripts/check_root_test_target_coverage.sh

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check rendered text fixture matrix" \
    "./Scripts/check_rendered_text_fixture_matrix.sh" \
    ./Scripts/check_rendered_text_fixture_matrix.sh

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Test that a launch without tests fails" \
    "bun test Scripts/check_run_selected_tests.test.ts" \
    bun test Scripts/check_run_selected_tests.test.ts

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Test that the gates refuse fixture recording" \
    "bun test Scripts/check_fixture_recording.test.ts" \
    bun test Scripts/check_fixture_recording.test.ts

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check CI test matrix summary" \
    "./Scripts/check_ci_test_matrix_summary.sh" \
    ./Scripts/check_ci_test_matrix_summary.sh

  run_repo_policy_check "$mode" "$repo_root" "Test native CI build transfer and shard coverage" \
    "bun test Scripts/check_native_test_workflows.test.ts" \
    bun test Scripts/check_native_test_workflows.test.ts

  run_repo_policy_check "$mode" "$repo_root" "Test native CI bundle identity" \
    "python3 Scripts/test_ci_test_bundle.py" python3 Scripts/test_ci_test_bundle.py

  run_repo_policy_check "$mode" "$repo_root" "Test public import consumer state isolation" \
    "bun test Scripts/check_public_import_consumers.test.ts" \
    bun test Scripts/check_public_import_consumers.test.ts

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check delegated performance workflow coverage" \
    "bun Scripts/check_perf_workflow_contract.ts" \
    bun Scripts/check_perf_workflow_contract.ts

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Test delegated performance workflow coverage" \
    "bun test Scripts/check_perf_workflow_contract.test.ts" \
    bun test Scripts/check_perf_workflow_contract.test.ts

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check third-party action pins" \
    "bun Scripts/check_action_pins.ts" \
    bun Scripts/check_action_pins.ts

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Test third-party action pin policy" \
    "bun test Scripts/check_action_pins.test.ts" \
    bun test Scripts/check_action_pins.test.ts

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check Linux image publication contract" \
    "bun Scripts/check_linux_image_workflow.ts" \
    bun Scripts/check_linux_image_workflow.ts

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Test Linux image publication contract" \
    "bun test Scripts/check_linux_image_workflow.test.ts" \
    bun test Scripts/check_linux_image_workflow.test.ts

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Test performance smoke failure propagation" \
    "sh Scripts/check_perf_smoke_selftest.sh" \
    sh Scripts/check_perf_smoke_selftest.sh

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Test Android cross-compile gate failure propagation" \
    "sh Scripts/check_android_cross_compile_gate.sh" \
    sh Scripts/check_android_cross_compile_gate.sh

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check concurrency-safety policies" \
    "./Scripts/check_concurrency_safety_policies.sh" \
    ./Scripts/check_concurrency_safety_policies.sh

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check WebHost package boundary" \
    "./Scripts/check_webhost_package_boundary.sh" \
    ./Scripts/check_webhost_package_boundary.sh

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check platform-conditional import gates" \
    "./Scripts/check_platform_conditional_import_gates.sh" \
    ./Scripts/check_platform_conditional_import_gates.sh

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check repository split boundary" \
    "./Scripts/check_repository_split_boundary.sh" \
    ./Scripts/check_repository_split_boundary.sh

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check graph/render layering" \
    "./Scripts/check_graph_render_layering.sh" \
    ./Scripts/check_graph_render_layering.sh

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check test synchronisation policies" \
    "./Scripts/check_test_sync_policies.sh" \
    ./Scripts/check_test_sync_policies.sh

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check public-API generator fixtures" \
    "./Scripts/check_public_api_generator_fixtures.sh" \
    ./Scripts/check_public_api_generator_fixtures.sh

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Test public module map generation" \
    "bun test Scripts/lib/generate_public_api_inventory.test.ts" \
    bun test Scripts/lib/generate_public_api_inventory.test.ts

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check subscripts after a count expectation" \
    "python3 Scripts/check_expectation_subscripts.py" \
    python3 Scripts/check_expectation_subscripts.py

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Test the check of subscripts after a count expectation" \
    "python3 Scripts/test_expectation_subscripts.py" \
    python3 Scripts/test_expectation_subscripts.py

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Check test ownership entries" \
    "python3 Scripts/source_inventory.py --check-ownership" \
    python3 Scripts/source_inventory.py --check-ownership

  run_repo_policy_check \
    "$mode" \
    "$repo_root" \
    "Test advisory source inventory" \
    "python3 Scripts/test_source_inventory.py" \
    python3 Scripts/test_source_inventory.py

  run_repo_policy_check \
    "$mode" "$repo_root" \
    "Verify selected browser resource provenance" \
    "python3 Scripts/webhost_bundle_provenance.py verify" \
    python3 Scripts/webhost_bundle_provenance.py verify

  run_repo_policy_check \
    "$mode" "$repo_root" \
    "Test selected browser provenance" \
    "python3 Scripts/test_webhost_bundle_provenance.py" \
    python3 Scripts/test_webhost_bundle_provenance.py

  if [ "${SWIFTTUI_SKIP_PUBLIC_API_BASELINE:-0}" = "1" ]; then
    skip_repo_policy_check \
      "$mode" \
      "Check public-API baseline" \
      "covered by the separate Public API Baseline workflow"
  else
    run_repo_policy_check \
      "$mode" \
      "$repo_root" \
      "Check public-API baseline" \
      "./Scripts/generate_public_api_inventory.sh --check" \
      ./Scripts/generate_public_api_inventory.sh --check
  fi
}
