import { expect, test } from "bun:test";
import { copyFileSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { fileURLToPath } from "node:url";

const auditedLayers = [
  "SwiftTUIPrimitives", "SwiftTUIGraph", "SwiftTUICore", "SwiftTUIViews",
  "SwiftTUIRuntime", "SwiftTUIAnimatedImage",
];
const auditedWASITargets = ["SwiftTUIWASISurfaceBridge", "SwiftTUIWASI"];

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
