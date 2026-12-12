import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

// A gate that runs while a recording variable is set compares each fixture
// with what the test has just written. Scripts/lib/fixture_recording.sh holds
// the list of variables that the gates refuse.

const repo = fileURLToPath(new URL("..", import.meta.url));

function refusedVariables(): string[] {
  const result = Bun.spawnSync(["sh", "-c", ". Scripts/lib/fixture_recording.sh; fixture_recording_variables"], { cwd: repo });
  return result.stdout.toString().trim().split("\n").map((row) => row.split("|")[0]);
}

/** The names of the recording variables in a Swift source, as string literals. */
function recordingVariables(source: string): string[] {
  return [...source.matchAll(/"([A-Z][A-Z0-9_]*(?:RECORD|REGENERATE)[A-Z0-9_]*)"/g)].map((match) => match[1]);
}

function swiftSourcesOfTests(): string[] {
  return ["Tests", "Platforms/*/Tests", "Vendor", "Tools", "Sources/SwiftTUITestSupport"]
    .flatMap((directory) => [...new Bun.Glob(`${directory}/**/*.swift`).scanSync(repo)])
    .filter((path) => !path.includes("/.build/"));
}

describe("fixture recording", () => {
  test("every recording variable that a test reads is refused, and no other", () => {
    const sources = swiftSourcesOfTests();
    expect(sources.length).toBeGreaterThan(1000);
    const read = sources.flatMap((path) => recordingVariables(readFileSync(`${repo}/${path}`, "utf8")));
    expect([...new Set(read)].sort()).toEqual(refusedVariables().sort());
  });

  test("a new variable in a test would be found", () => {
    const planted = 'if ProcessInfo.processInfo.environment["SWIFTTUI_REGENERATE_PLANTED_FIXTURES"] == "1" {';
    expect(recordingVariables(planted)).toEqual(["SWIFTTUI_REGENERATE_PLANTED_FIXTURES"]);
    expect(refusedVariables()).not.toContain("SWIFTTUI_REGENERATE_PLANTED_FIXTURES");
  });

  test("the repository gate and the release lane stop before their first step", () => {
    const gates = [
      ["sh", "Scripts/test_gate.sh", "--lane", "policy", "--skip-bun-install"],
      ["sh", "Scripts/release_soundness_lane.sh", "--dry-run", "--soak"],
    ];
    for (const gate of gates) for (const variable of refusedVariables()) for (const value of ["1", ""]) {
      const result = Bun.spawnSync(gate, {
        cwd: repo,
        // The gate runs itself again to capture its log. Take the inner run.
        env: { ...process.env, SWIFTTUI_TEST_ALL_CAPTURED: "1", [variable]: value },
      });
      expect(result.exitCode).toBe(1);
      expect(result.stderr.toString()).toContain(`${variable} must not be set`);
      expect(result.stderr.toString()).toContain("To record the fixture, see ");
      expect(result.stdout.toString()).toBe("");
    }
  });
});
