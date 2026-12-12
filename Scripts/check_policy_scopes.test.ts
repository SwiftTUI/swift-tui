import { afterEach, describe, expect, setDefaultTimeout, test } from "bun:test";
import {
  cpSync, existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

// A source policy that looks in the wrong place is green for code that it
// never read. Each test here plants a violation in every place that a policy
// claims to guard, and expects the policy to refuse it.

const repo = fileURLToPath(new URL("..", import.meta.url));
const scratchTrees: string[] = [];

// A test starts its script once for each place, so it outlasts the default
// five seconds on a loaded machine.
setDefaultTimeout(120_000);

afterEach(() => {
  for (const tree of scratchTrees.splice(0)) rmSync(tree, { recursive: true, force: true });
});

/** A scratch repository that holds one script and copies of the named paths. */
function scratch(script: string, copies: string[], directories: string[]) {
  const root = mkdtempSync(join(tmpdir(), "policy-scopes-"));
  scratchTrees.push(root);
  for (const path of [`Scripts/${script}`, ...copies]) {
    mkdirSync(dirname(join(root, path)), { recursive: true });
    cpSync(join(repo, path), join(root, path), { recursive: true });
  }
  for (const directory of directories) mkdirSync(join(root, directory), { recursive: true });
  const shell = readFileSync(join(repo, "Scripts", script), "utf8").startsWith("#!/usr/bin/env bash") ? "bash" : "sh";
  const run = () => {
    const result = Bun.spawnSync([shell, join(root, "Scripts", script)]);
    return { exitCode: result.exitCode, stderr: result.stderr.toString() };
  };
  // Runs the script with one more file in the tree, and takes the file away.
  const runWith = (path: string, text: string) => {
    mkdirSync(dirname(join(root, path)), { recursive: true });
    writeFileSync(join(root, path), text);
    const result = run();
    rmSync(join(root, path));
    return result;
  };
  return { root, run, runWith };
}

function hookTrigger(id: string): RegExp {
  const config = Bun.TOML.parse(readFileSync(join(repo, "prek.toml"), "utf8")) as any;
  return new RegExp(config.repos.flatMap((r: any) => r.hooks).find((h: any) => h.id === id).files);
}

const swiftRoots = ["Contracts", "Platforms", "Sources", "Tests", "Tools", "Vendor"];
const crashHandler = "Vendor/UnixSignals/Sources/UnixSignals/CrashSignalHandler.swift";

describe("concurrency escape hatches", () => {
  const exceptions = "Scripts/data/concurrency_escape_hatches.tsv";
  const tree = () => scratch("check_concurrency_safety_policies.sh",
    [exceptions, "Vendor/UnixSignals/Sources", "Package.swift"], swiftRoots);

  test("are refused in every source root, and the commit hook watches the same roots", () => {
    const { run, runWith } = tree();
    expect(run()).toEqual({ exitCode: 0, stderr: "" });
    for (const directory of [...swiftRoots, "Sources/Vendor", "Vendor/UnixSignals/Sources/UnixSignals"]) {
      for (const line of ["final class Box: @unchecked Sendable {}", "nonisolated(unsafe) var planted = 0"]) {
        const result = runWith(`${directory}/Planted.swift`, line + "\n");
        expect(result.exitCode).toBe(1);
        expect(result.stderr).toContain(`${directory}/Planted.swift:1:${line}`);
      }
      expect(`${directory}/Planted.swift`).toMatch(hookTrigger("structured-concurrency-escape-hatches"));
    }
  });

  test("are excused by one exact row each", () => {
    const { root, run } = tree();
    const source = readFileSync(join(root, crashHandler), "utf8");
    // A second escape hatch in a file that already has excused ones.
    writeFileSync(join(root, crashHandler), source + "\nnonisolated(unsafe) private var crashNewGlobal = 0\n");
    expect(run().stderr).toContain("crashNewGlobal");
    expect(run().exitCode).toBe(1);
    // A second declaration that takes the name of an excused one.
    writeFileSync(join(root, crashHandler), source + "\nnonisolated(unsafe) private var crashResetFD = 0\n");
    expect(run().exitCode).toBe(1);
    writeFileSync(join(root, crashHandler), source);

    const rows = readFileSync(join(root, exceptions), "utf8");
    writeFileSync(join(root, exceptions), rows + `${crashHandler}\tcrashGone\tno longer there\n`);
    expect(run().stderr).toContain("excuses nothing: crashGone");
    expect(run().exitCode).toBe(1);
    writeFileSync(join(root, exceptions), rows.replace(/^(.*\tcrashResetFD)\t.*$/m, "$1"));
    expect(run().stderr).toContain("a row needs a path, a declaration and a reason");
  });

  test("a root that cannot be scanned is an error, not a clean result", () => {
    const { root, run } = tree();
    rmSync(join(root, "Tools"), { recursive: true });
    expect(run().exitCode).toBe(1);
    expect(run().stderr).toContain("did not finish");
  });
});

describe("Thread.isMainThread", () => {
  test("needs a justification in every source root, and the commit hook watches the same roots", () => {
    const { root, run, runWith } = scratch("check_main_thread_usage.sh", ["Package.swift"], swiftRoots);
    expect(run()).toEqual({ exitCode: 0, stderr: "" });
    for (const directory of [...swiftRoots, "Sources/Vendor"]) {
      const path = `${directory}/Planted.swift`;
      const result = runWith(path, "let onMain = Thread.isMainThread\n");
      expect(result.exitCode).toBe(1);
      expect(result.stderr).toContain(`${path}:1`);
      expect(runWith(path, "// thread-ismain-ok: a reason\nlet onMain = Thread.isMainThread\n").exitCode).toBe(0);
      expect(path).toMatch(hookTrigger("main-thread-usage"));
    }
    rmSync(join(root, "Tools"), { recursive: true });
    expect(run().exitCode).toBe(1);
  });
});

describe("graph and render layering", () => {
  const graph = "Sources/SwiftTUIGraph";
  const tree = () => scratch("check_graph_render_layering.sh", [graph, "Sources/SwiftTUICore"], []);

  test("every directory of the graph target is scanned, and the target's own files", () => {
    const { root, run, runWith } = tree();
    expect(run().exitCode).toBe(0);
    const directories = readdirSync(join(root, graph), { withFileTypes: true })
      .filter((entry) => entry.isDirectory()).map((entry) => `${graph}/${entry.name}`);
    expect(directories.length).toBeGreaterThan(4);
    for (const directory of [graph, ...directories, `${graph}/NewSubsystem`]) {
      const result = runWith(`${directory}/Planted.swift`, "let node: PlacedNode? = nil\n");
      expect(result.exitCode).toBe(1);
      expect(result.stderr).toContain(`${directory}/Planted.swift:1: references render-engine type 'PlacedNode'`);
    }
  });

  test("a denied name that no render type has is refused", () => {
    const { root, run } = tree();
    const script = join(root, "Scripts/check_graph_render_layering.sh");
    writeFileSync(script, readFileSync(script, "utf8").replace("  PlacedNode\n", "  PlacedNodeFormerName\n"));
    expect(run().exitCode).toBe(1);
    expect(run().stderr).toContain("declares no type named PlacedNodeFormerName");
  });
});

describe("WebHost package boundary", () => {
  const manifest = readFileSync(join(repo, "Package.swift"), "utf8");
  const runtimeList = "let swiftTUIRuntimeDependencies: [Target.Dependency] = [\n";
  const tree = () => scratch("check_webhost_package_boundary.sh",
    ["Package.swift"], ["Sources", "Platforms/CLI/Sources"]);

  test("reads the list that the runtime target takes its dependencies from", () => {
    expect(manifest).toContain(runtimeList);
    const { root, run } = tree();
    expect(run()).toEqual({ exitCode: 0, stderr: "" });
    for (const name of ["SwiftTUICLI", "SwiftTUIWebHost", "SwiftTUIVendorUnixSignals"]) {
      writeFileSync(join(root, "Package.swift"), manifest.replace(runtimeList, `${runtimeList}  "${name}",\n`));
      expect(run().exitCode).toBe(1);
      expect(run().stderr).toContain("The SwiftTUIRuntime target must not depend on host");
    }
  });

  test("a target or a list that it cannot find is an error", () => {
    const { root, run } = tree();
    writeFileSync(join(root, "Package.swift"),
      manifest.replace("      dependencies: swiftTUIRuntimeDependencies,", "      dependencies: someOtherList,"));
    expect(run().exitCode).toBe(1);
    expect(run().stderr).toContain("no list named someOtherList");
    writeFileSync(join(root, "Package.swift"),
      manifest.replace('      name: "SwiftTUIRuntime",\n', '      name: "SwiftTUIEngine",\n'));
    expect(run().exitCode).toBe(1);
    expect(run().stderr).toContain("no declaration of target SwiftTUIRuntime");
  });
});

// The fault that these scripts had in common: they named a path that was not
// there. An exclusion of such a path hides whatever is put there later, and a
// scan of such a path finds nothing.
function missingPaths(script: string, exists: (path: string) => boolean): string[] {
  const code = script.split("\n").filter((line) => !/^\s*#/.test(line)).join("\n")
    // A path inside a regular expression escapes its full stops and pluses.
    .replace(/\\([.+])/g, "$1");
  const named = code.matchAll(/(?<![\w./$}-])(?:Sources|Tests|Platforms|Vendor|Tools)\/[\w.+/*-]+/g);
  return [...new Set([...named].map(([path]) => path))]
    // Up to the first wildcard, the path must be there.
    .map((path) => path.replace(/[^/]*\*.*$/, "").replace(/[/.]+$/, ""))
    .filter((path) => path !== "" && !exists(path));
}

describe("policy scripts", () => {
  test("name only paths that exist", () => {
    const exists = (path: string) => existsSync(join(repo, path));
    // The cited-paths check names files of its own fixtures, and retired ones.
    const scripts = readdirSync(join(repo, "Scripts"))
      .filter((name) => /^check_.*\.sh$/.test(name) && name !== "check_doc_cited_paths.sh");
    expect(scripts.length).toBeGreaterThan(20);
    const missing = scripts.flatMap((name) =>
      missingPaths(readFileSync(join(repo, "Scripts", name), "utf8"), exists).map((path) => `${name}: ${path}`));
    expect(missing).toEqual([]);
  });

  test("a dead exclusion and a moved file are found", () => {
    const exists = (path: string) => ["Sources", "Tests/SwiftTUIRuntimeTests"].includes(path);
    expect(missingPaths("rg --glob '!Sources/Vendor/**' Sources Tests\n", exists)).toEqual(["Sources/Vendor"]);
    expect(missingPaths("rg pattern \\\n  Sources/Runtime/Worker.swift; then\n", exists)).toEqual(["Sources/Runtime/Worker.swift"]);
    expect(missingPaths("# Sources/Old/Place.swift\nrg pattern Tests/SwiftTUIRuntimeTests/*.swift\n", exists)).toEqual([]);
  });
});
