import { afterAll, beforeAll, describe, expect, setDefaultTimeout, test } from "bun:test";
import { chmodSync, cpSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

// SwiftPM reports success when `--filter` selects nothing. Scripts/run_selected_tests.sh
// turns that into a failure; these tests show that it does, and that every
// script that launches tests goes through it.

const repo = fileURLToPath(new URL("..", import.meta.url));
const wrapper = join(repo, "Scripts/run_selected_tests.sh");
const refusal = "error: this launch ran no test:";
setDefaultTimeout(120_000);

function launch(script: string) {
  const result = Bun.spawnSync(["sh", wrapper, "sh", "-c", script]);
  return { exitCode: result.exitCode, stdout: result.stdout.toString(), stderr: result.stderr.toString() };
}

describe("one launch", () => {
  test("that ran tests keeps its output and its success", () => {
    const passed = launch("echo to-stdout; echo to-stderr >&2; echo '✔ Test run with 5 tests in 2 suites passed after 0.1 seconds.'");
    expect(passed.exitCode).toBe(0);
    expect(passed.stdout).toContain("to-stdout\nto-stderr\n");
    expect(passed.stderr).toBe("");
    expect(launch("echo '✔ Test run with 1 test in 1 suite passed after 0.1 seconds.'").exitCode).toBe(0);
    // XCTest finds nothing in a Swift Testing bundle, and the other way round.
    expect(launch("echo '\t Executed 0 tests, with 0 failures'; echo '? Test run with 3 tests passed'").exitCode).toBe(0);
    expect(launch("echo '\t Executed 2 tests, with 0 failures'; echo 'Test run with 0 tests in 0 suites passed'").exitCode).toBe(0);
    // Several bundles, one of which has the selected suite.
    expect(launch("echo 'Test run with 0 tests in 0 suites passed'; echo 'Test run with 4 tests passed'; echo 'Test run with 0 tests in 0 suites passed'").exitCode).toBe(0);
    // Concurrent writes can split the status glyph.
    expect(launch("printf '\\342\\234 Test run with 12 tests in 1 suite passed\\n\\224'").exitCode).toBe(0);
  });

  test("that ran none fails, and names its command", () => {
    for (const output of [
      "echo '✔ Test run with 0 tests in 0 suites passed after 0.001 seconds.'",
      "echo 'warning: No matching test cases were run'",
      "echo '\t Executed 0 tests, with 0 failures (0 unexpected) in 0.000 (0.001) seconds'",
      ":",
    ]) {
      const empty = launch(output);
      expect(empty.exitCode).toBe(1);
      expect(empty.stderr).toContain(`${refusal}\n  sh -c ${output}\n`);
    }
  });

  test("that fails keeps its own status", () => {
    const failed = launch("echo 'Test run with 5 tests failed'; exit 17");
    expect(failed.exitCode).toBe(17);
    expect(failed.stderr).toBe("");
    expect(Bun.spawnSync(["sh", wrapper]).exitCode).toBe(2);
  });
});

describe("the scripts that launch tests", () => {
  let tree: string;

  beforeAll(() => {
    // A copy of the scripts, and a `swiftly` whose every command succeeds and
    // whose test launches select nothing.
    tree = mkdtempSync(join(tmpdir(), "selected-tests-"));
    cpSync(join(repo, "Scripts"), join(tree, "Scripts"), { recursive: true });
    mkdirSync(join(tree, "bin"));
    writeFileSync(join(tree, "bin/swiftly"), `#!/bin/sh
case " $* " in
*" --version "*) echo "Apple Swift version 6.4" ;;
*" --show-bin-path "*) echo "${tree}/.build/debug" ;;
*" test "*) echo "\${STUB_TOTAL:-✔ Test run with 0 tests in 0 suites passed after 0.001 seconds.}" ;;
esac
`);
    chmodSync(join(tree, "bin/swiftly"), 0o755);
  });
  afterAll(() => rmSync(tree, { recursive: true, force: true }));

  function run(command: string[], env: Record<string, string> = {}) {
    const result = Bun.spawnSync(command, {
      cwd: tree,
      env: {
        ...process.env, ...env, PATH: `${join(tree, "bin")}:${process.env.PATH}`,
        SWIFTTUI_TEST_ALL_CAPTURED: "1", SWIFTTUI_TEST_STEP_TIMEOUT_SECONDS: "0",
        SWIFTTUI_TEST_STEP_BUSY_GRACE_SECONDS: "0", SWIFTTUI_TEST_STEP_ABSOLUTE_TIMEOUT_SECONDS: "0",
      },
    });
    return { exitCode: result.exitCode, output: result.stdout.toString() + result.stderr.toString() };
  }

  const launchers: [string, string[]][] = [
    ["the repository gate", ["sh", "Scripts/test_all.sh", "--lane", "runtime:A"]],
    ["the release lane", ["sh", "Scripts/release_soundness_lane.sh", "--part", "unsharded"]],
    ["the coverage report", ["sh", "Scripts/report_test_coverage.sh"]],
    ["the sanitizer lane", ["sh", "Scripts/run_sanitizer_lane.sh", "--sanitize", "thread", "--filter", "Gone", "--log", "lane.log"]],
    ["the rendered-text recorder", ["sh", "Scripts/record_rendered_text_fixtures.sh"]],
    ["the wire recorder", ["sh", "Scripts/record_host_wire_conformance_fixtures.sh"]],
  ];
  for (const [name, command] of launchers) {
    test(`${name} fails when a launch selects nothing`, () => {
      const empty = run(command);
      expect(empty.exitCode).not.toBe(0);
      const log = name === "the sanitizer lane" ? readFileSync(join(tree, "lane.log"), "utf8")
        : name === "the coverage report" ? readFileSync(join(tree, ".build/coverage/logs/pty-1.log"), "utf8") : empty.output;
      expect(log).toContain(refusal);

      // With tests, the same launch is not refused.
      const some = run(command, { STUB_TOTAL: "✔ Test run with 3 tests in 1 suite passed after 0.1 seconds." });
      expect(some.output).not.toContain(refusal);
    });
  }

  test("each test launch is spelled with the wrapper", () => {
    const files = ["Scripts/**/*.sh", "Scripts/**/*.py", ".github/workflows/*.yml"]
      .flatMap((pattern) => [...new Bun.Glob(pattern).scanSync({ cwd: repo, dot: true })]);
    expect(files.length).toBeGreaterThan(60);
    const bare = files.flatMap((path) => bareLaunches(readFileSync(join(repo, path), "utf8")).map((line) => `${path}: ${line}`));
    // The Windows workflow launches from PowerShell; the next test covers it.
    // The other one is a command text that a self-test stores and reads back.
    expect(bare.sort()).toEqual([
      ".github/workflows/windows-build.yml: swift test --skip-build --no-parallel --filter $lane -Xlinker /STACK:16777216",
      "Scripts/test_repo_result_records.sh: swiftly run swift test --filter 'A|NavigationPresentation|B'",
    ]);
  });

  test("a launch without the wrapper is found", () => {
    expect(bareLaunches("set -eu\nswiftly run swift test --filter Gone\n")).toHaveLength(1);
    expect(bareLaunches("FOO=1 \\\n  swiftly run swift test \\\n    --filter Gone\n")).toHaveLength(1);
    expect(bareLaunches('    $SWIFT test $BUILD_SYSTEM "$@"; then\n')).toHaveLength(1);
    expect(bareLaunches('run(["swiftly", "run", "swift", "test", "--filter", "Gone"])\n')).toHaveLength(1);
    expect(bareLaunches("# swiftly run swift test\necho \"swiftly run swift test\"\nScripts/run_selected_tests.sh swiftly run swift test\n")).toEqual([]);
  });

  test("the Windows lanes name test targets of the package", () => {
    const workflow = readFileSync(join(repo, ".github/workflows/windows-build.yml"), "utf8");
    const lanes = [...workflow.match(/\$lanes = @\(([^)]*)\)/)![1].matchAll(/'(\w+)'/g)].map((match) => match[1]);
    expect(lanes.length).toBeGreaterThan(10);
    const targets = testTargets();
    expect(lanes.filter((lane) => !targets.includes(lane))).toEqual([]);
  });

  // A launch that selects one of two suites ran a test, so the wrapper passes
  // it. The name of the other one must be right too.
  test("each suite and target that a script names exists", () => {
    const declared = new Set(testTargets());
    for (const pattern of ["Tests/**/*.swift", "Platforms/*/Tests/**/*.swift"]) {
      for (const path of new Bun.Glob(pattern).scanSync(repo)) {
        for (const match of readFileSync(join(repo, path), "utf8").matchAll(/\b(?:struct|class|enum|actor|extension) (\w+)/g)) {
          declared.add(match[1]);
        }
      }
    }
    const scripts = ["test_all.sh", "release_soundness_lane.sh", "report_test_coverage.sh",
      "repeat_async_flake_registry.sh", "record_rendered_text_fixtures.sh", "record_host_wire_conformance_fixtures.sh",
      "linux.sh", "run_public_semantics.py", "data/runtime-shards.txt"];
    const named = scripts.flatMap((name) => suiteNames(readFileSync(join(repo, "Scripts", name), "utf8")));
    expect(new Set(named).size).toBeGreaterThan(30);
    expect([...new Set(named)].filter((name) => !declared.has(name))).toEqual([]);

    expect(suiteNames("run_swift test \\\n  --filter 'SwiftTUIRuntimeTests.KeptTests|GoneTests'\n# OldTests\n"))
      .toEqual(["SwiftTUIRuntimeTests", "KeptTests", "GoneTests"]);
  });
});

function testTargets(): string[] {
  const manifest = readFileSync(join(repo, "Package.swift"), "utf8");
  return [...manifest.matchAll(/\.testTarget\(\s*(?:\/\/.*\s*)*name: "(\w+)"/g)].map((match) => match[1]);
}

/** The names of test suites and test targets in a script, without its comments. */
function suiteNames(script: string): string[] {
  const code = script.split("\n").filter((line) => !/^\s*#/.test(line)).join("\n");
  return [...code.matchAll(/(?<![\w\/*])[A-Z]\w*Tests\b(?!\/)/g)].map((match) => match[0]);
}

/** The commands in a script that launch `swift test` without the wrapper. */
function bareLaunches(script: string): string[] {
  return script.replace(/\\\n\s*/g, " ").split("\n").map((line) => line.trim())
    .filter((line) => !/^(#|(>&2 )?echo |cat )/.test(line))
    .filter((line) => /(^|[\s"';&|(])(swiftly run swift|\$SWIFT|(?<!run )swift) test\b|"swift", "test"/.test(line))
    .filter((line) => !line.includes("run_selected_tests.sh"));
}
