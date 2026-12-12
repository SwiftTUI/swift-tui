# The environment variables that put a test into fixture recording mode, and
# the refusal to run a gate while one is set. Sourced by Scripts/test_all.sh and
# Scripts/release_soundness_lane.sh.
#
# A recording test writes its fixture and then reads it back, so it passes
# whatever the code does, and it leaves changed fixtures in the checkout.
#
# Each row is `<variable>|<how to record>`. A variable that makes a test write
# a fixture has RECORD or REGENERATE in its name, and a row here:
# Scripts/check_fixture_recording.test.ts compares these rows with the
# variables that the tests read.
fixture_recording_variables() {
  cat <<'ROWS'
SWIFTTUI_RECORD_RENDERED_TEXT_FIXTURES|Scripts/record_rendered_text_fixtures.sh
SWIFTTUI_RENDERED_TEXT_FIXTURE_RECORDING_SCRIPT|Scripts/record_rendered_text_fixtures.sh
SWIFTTUI_REGENERATE_CONFORMANCE_FIXTURES|Scripts/record_host_wire_conformance_fixtures.sh
SWIFTTUI_REGENERATE_TRANSPORT_FIXTURES|the note beside the fixture in HostWireTotalityTests.swift
ROWS
}

# Exits when a recording variable is set, to any value. Call it before the
# first step.
refuse_fixture_recording() {
  for fixture_recording_variable in $(fixture_recording_variables | sed 's/|.*//'); do
    eval "fixture_recording_is_set=\${$fixture_recording_variable+x}"
    if [ -n "$fixture_recording_is_set" ]; then
      >&2 echo "$fixture_recording_variable must not be set when a gate runs:"
      >&2 echo "a test in recording mode writes its fixture and then compares with it."
      >&2 echo "Unset it. To record the fixture, see $(
        fixture_recording_variables | sed -n "s/^$fixture_recording_variable|//p"
      )."
      exit 1
    fi
  done
}
