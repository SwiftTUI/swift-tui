import { expect, test } from "bun:test";
import {
  chmodSync, copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const auditedLayers = [
  "SwiftTUIPrimitives", "SwiftTUIGraph", "SwiftTUICore", "SwiftTUIViews",
  "SwiftTUIRuntime", "SwiftTUIAnimatedImage",
];
const auditedWASITargets = ["SwiftTUIWASIHostWireBridge", "SwiftTUIWASI"];

test("the source policy and pre-commit hook cover each Foundation-free library", () => {
  const root = mkdtempSync(join(tmpdir(), "foundation-policy-"));
  const layers = [...auditedLayers, "SwiftTUI"];
  const directories = [...layers.map((name) => `Sources/${name}`),
    ...auditedWASITargets.map((name) => `Platforms/WASI/Sources/${name}`),
    "Vendor/swift-figlet/Sources/EmbeddedFonts", "Vendor/swift-figlet/Sources/SwiftFiglet"];
  try {
    for (const dir of ["Scripts", ...directories]) mkdirSync(join(root, dir), { recursive: true });
    const script = join(root, "Scripts/check_foundation_imports.sh");
    copyFileSync(new URL("check_foundation_imports.sh", import.meta.url), script);
    const config = Bun.TOML.parse(readFileSync(new URL("../prek.toml", import.meta.url), "utf8")) as any;
    const hook = config.repos.flatMap((repo: any) => repo.hooks).find((hook: any) =>
      hook.id === "no-foundation-in-library-products");
    for (const dir of directories) {
      const path = `${dir}/Fixture.swift`;
      expect(path).toMatch(new RegExp(hook.files));
      writeFileSync(join(root, path), "import Foundation\n");
      expect(Bun.spawnSync(["sh", script]).exitCode).toBe(1);
      rmSync(join(root, path));
    }
    const source = join(root, "Sources/SwiftTUIRuntime/Fixture.swift");
    for (const line of ["@_exported import Foundation", "public import Foundation // comment",
      "import struct Foundation.Date", "import Foundation; let value = 1",
      "import Foundation/* comment */", "internal import FoundationEssentials", "@_spi(Testing) import CoreFoundation"]) {
      writeFileSync(source, line + "\n");
      expect(Bun.spawnSync(["sh", script]).exitCode).toBe(1);
    }
    writeFileSync(source, "// import Foundation\nimport SwiftTUICore\n");
    expect(Bun.spawnSync(["sh", script]).exitCode).toBe(0);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("the module audit rejects Foundation in a dependency of either new target", () => {
  const root = mkdtempSync(join(tmpdir(), "foundation-traces-"));
  const audit = fileURLToPath(new URL("check_foundation_free_layers.sh", import.meta.url));
  function trace(module: string, imports: string[]) {
    const dir = join(root, module + ".build");
    mkdirSync(dir, { recursive: true });
    writeFileSync(join(dir, module + ".trace.json"), JSON.stringify({ swiftmodules: imports }));
  }
  try {
    const swift = "/sdk/Swift.swiftmodule/arm64.swiftinterface";
    for (const layer of [...auditedLayers, ...auditedWASITargets]) trace(layer, [swift]);
    const check = () => Bun.spawnSync(["sh", audit, "--trace-dir", root]);
    expect(check().exitCode).toBe(0);
    for (const layer of ["SwiftTUIRuntime", "SwiftTUIAnimatedImage", "SwiftTUIWASI"]) {
      trace(layer, [join(root, "Modules/Codec.swiftmodule")]);
      trace("Codec", ["/sdk/Foundation.swiftmodule/arm64.swiftinterface"]);
      const result = check();
      expect(result.exitCode).toBe(1);
      expect(result.stderr.toString()).toContain("Codec: imports Foundation");
      trace(layer, [swift]);
    }
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});

test("the module audit confirms a violation in existing traces with a clean build", () => {
  // The script works in the repository that holds it, so run a copy in a
  // scratch repository, with a stand-in for the build that writes the traces
  // a clean build would.
  const root = mkdtempSync(join(tmpdir(), "foundation-stale-traces-"));
  const audit = join(root, "Scripts/check_foundation_free_layers.sh");
  const existing = join(root, "existing");
  const marker = join(root, "clean-build-ran");
  const layers = [...auditedLayers, ...auditedWASITargets];
  const swift = "/sdk/Swift.swiftmodule/arm64.swiftinterface";
  const foundation = "/sdk/Foundation.swiftmodule/arm64.swiftinterface";
  function trace(module: string, imports: string[]) {
    const dir = join(existing, module + ".build");
    mkdirSync(dir, { recursive: true });
    writeFileSync(join(dir, module + ".trace.json"), JSON.stringify({ swiftmodules: imports }));
  }
  try {
    mkdirSync(join(root, "Scripts"), { recursive: true });
    mkdirSync(join(root, "bin"));
    copyFileSync(new URL("check_foundation_free_layers.sh", import.meta.url), audit);
    writeFileSync(join(root, "bin/swiftly"), `#!/bin/sh
scratch=""
while [ "$#" -gt 0 ]; do
  if [ "$1" = "--scratch-path" ]; then scratch=$2; fi
  shift
done
: > "${marker}"
for module in ${layers.join(" ")}; do
  mkdir -p "$scratch/$module.build"
  printf '{"swiftmodules": ["%s"]}' "$CLEAN_BUILD_IMPORT" > "$scratch/$module.build/$module.trace.json"
done
`);
    chmodSync(join(root, "bin/swiftly"), 0o755);
    const check = (flags: string[], cleanBuildImport: string) => Bun.spawnSync(
      ["sh", audit, "--trace-dir", existing, ...flags],
      { env: { ...process.env, PATH: `${join(root, "bin")}:${process.env.PATH}`,
        CLEAN_BUILD_IMPORT: cleanBuildImport } });

    for (const layer of layers) trace(layer, [swift]);
    expect(check(["--confirm-with-clean-build"], foundation).exitCode).toBe(0);
    expect(existsSync(marker)).toBe(false);

    // A trace that an incremental build left behind: it still names Foundation.
    trace("SwiftTUIWASI", [swift, foundation]);
    const unconfirmed = check([], swift);
    expect(unconfirmed.exitCode).toBe(1);
    expect(existsSync(marker)).toBe(false);

    const stale = check(["--confirm-with-clean-build"], swift);
    expect(stale.exitCode).toBe(0);
    expect(existsSync(marker)).toBe(true);
    expect(stale.stderr.toString()).toContain("The existing traces were stale");

    const real = check(["--confirm-with-clean-build"], foundation);
    expect(real.exitCode).toBe(1);
    expect(real.stderr.toString()).toContain("SwiftTUIWASI: imports Foundation");
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});
