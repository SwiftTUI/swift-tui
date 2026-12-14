# AGENTS.md

Guidance for Claude Code and other agentic assistants working in this
repository. Keep this file concise. The architecture documentation in
[`docs/`](docs/README.md) holds internal project notes. DocC generates the API reference from Swift declarations and their comments.

## Build & Test Commands

```bash
bun run test                                       # Repo gate: every test suite and policy check
swiftly run swift build                            # Build all root-package targets
swiftly run swift test                             # Run root-package tests
swiftly run swift test --filter SwiftTUIRuntimeTests.SwiftUISurfaceTests             # One test suite
swiftly run swift test --filter SwiftTUIRuntimeTests.SwiftUISurfaceTests/testName    # One test
swift format format -i --configuration .swift-format.json Sources/ Tests/     # Format
```

Run `bun run test` after changes to executable shared code, platform products,
or repository tooling. Comment-only and documentation-only changes, including
comments in source/test files, do not require the full gate or the Linux lane.
Review the diff and check affected links, citations, and formatting. Changes to
manifests, fixtures, compiler/tool directives, or gate-parsed policy data still
require their applicable gates. Example-package coverage lives in
`SwiftTUI/swift-tui-examples`.
Do not run repo-local builds or tests with bare `swift` or `xcrun swift` — use
`swiftly run swift ...` so runs match the pinned toolchain. See
[DEVELOPMENT.md](https://github.com/SwiftTUI/swift-tui-org/blob/main/docs/swift-tui/DEVELOPMENT.md)
in the `swift-tui-org` coordination repository for the full toolchain, gate, and
release story.

## Architecture (one-page summary)

```
SwiftTUIPrimitives -> SwiftTUIGraph -> SwiftTUICore -> SwiftTUIViews -> SwiftTUIRuntime
```

Each module depends on the modules to its left.

- **SwiftTUIPrimitives** — leaf vocabulary: the value types that the other
  layers share (geometry, identity, style/color values, draw/layout metadata,
  the `Animatable` math) and the arithmetic on them. No engine, and no phase of
  the pipeline. Builds independently. Foundation-free.
- **SwiftTUIGraph** — the reconciliation engine (the AttributeGraph analog).
  It owns `ViewGraph`/`ResolvedNode`, state slots, dependency tracking,
  invalidation planning, reuse gates, checkpoints, and entity routing. It also
  owns the runtime registries, the scheduler, and animation intent. Depends on
  `SwiftTUIPrimitives` **only** —
  the compiler enforces that graph code names no render type. Foundation-free.
- **SwiftTUICore** — the render engine: measure/place/draw/raster/commit phases
  and their typed products, extractors, style resolution, content engine. Consumes
  the graph's `ResolvedNode` snapshots. It `@_exported`-imports Graph and
  Primitives, so
  its public vocabulary reaches supported product imports. `SwiftTUICore` is
  not itself a library product or supported external direct import. Terminal-IO-free.
- **SwiftTUIViews** — the SwiftUI-shaped authoring surface (`View`, controls,
  layout, state, focus, gestures). `@_exported`-imports Core so the published
  `SwiftTUIViews` product is a self-sufficient authoring surface for external
  view libraries (SwiftTUICharts consumes exactly this).
- **SwiftTUIRuntime** — the run loop, renderer, scenes, and host integration.
  [docs/HOSTS-AND-PLATFORMS.md](docs/HOSTS-AND-PLATFORMS.md) lists the hosts. The
  SwiftUI host, `SwiftUIHost`, is in the repository `swift-tui-swiftui`.
- **SwiftTUI** — the batteries-included convenience product. It re-exports the
  combined terminal/WebHost runner and `SwiftTUIAnimatedImage`.
- **SwiftTUICharts** — chart and graph views. It ships from the peer repository
  [`SwiftTUI/swift-tui-charts`](https://github.com/SwiftTUI/swift-tui-charts),
  composed on the public `SwiftTUIViews` surface.

`DefaultRenderer` prepares the frame head, which resolves the tree. It then
runs one composed runtime stage pipeline:

```
animation injection -> layout -> raster -> commit
```

A frame produces the seven typed phase products in order:

```
resolve -> measure -> place -> semantics -> draw -> raster -> commit
```

The pipeline and source layout are documented in
[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Development Guidelines

- [docs/RULES.md](docs/RULES.md) lists each rule that a gate enforces, with its
  reason. Read the entry before you work around a gate. A new gate adds an entry.
- When a new feature replaces an existing constraint, search for and remove
  **all** old guards and assertions that enforce the previous constraint. Do
  not leave stale invariants behind.
- Put each new file in one subsystem. Keep the source layout in
  [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) aligned with file moves.
- New files that touch C stdio/POSIX (`open`/`write`/`getenv`/`FILE`, …) must
  stay **WASI-safe and strict-memory-safety clean**. Import each libc:
  `Darwin`, `Glibc`, `Android`, and `Musl`. Exclude path-based POSIX code with
  `#if !canImport(WASILibc)`. Use `DebugLogRouter` and
  `TerminalPOSIXController` as models. Mark each unsafe call `unsafe`.
  A WASI-only break in 0.0.19 passed the Linux-only gate. The
  `EnvFrameTraceSink` break in 0.0.26 also passed it. The repository gate now has a
  `wasm32-wasi cross-compile` lane for
  `SwiftTUIWASI`. Before you push a WASI-related change, run `swiftly run swift
  build --swift-sdk swift-6.4.3-RELEASE_wasm --target SwiftTUIWASI`. Use
  `--target`, not `--product`. A library-product build includes non-WASI PTY
  targets.
- No host lane builds `#if os(Android)` code. The repository gate has an
  `Android cross-compile` lane for `SwiftTUIAndroidHost` and `SwiftTUIArguments`.
  Before you push an Android-related change, run `Scripts/check_android_cross_compile.sh`. It
  needs the `swift-6.4.3-RELEASE_android` Swift SDK and Android NDK
  `30.0.16248370`, and it fails when either is missing. On arm64 Linux, add
  `--triple aarch64-unknown-linux-android28 --build-system native`: Google
  ships Linux NDK host tools for x86_64 only.
- Treat a change of a rendered-text golden as evidence, not housekeeping — see
  [DEVELOPMENT.md](https://github.com/SwiftTUI/swift-tui-org/blob/main/docs/swift-tui/DEVELOPMENT.md#rendered-text-goldens).
- For runtime state bugs, distinguish transient flicker from true state loss.
  If state must survive lazy-tab, deferred-content, or presentation churn,
  hoist ownership above that seam. Do not hoist unrelated state. Distinguish
  live graph isolation from no-invalidator `DefaultRenderer` snapshots. A live
  graph uses `RunLoop` or an invalidator. Do not replace graph-scoped imperative
  state with a last-bound global fallback. See
  [the frame pipeline](docs/ARCHITECTURE.md#the-frame-pipeline-in-one-paragraph).
- For wrapper-hosted or scene-hosted regressions, reproduce against the
  composed runtime path, not just the inner view in isolation.
- Keep terminal-output sanitization in the terminal output code, covering both
  text control scalars and OSC 8 hyperlink destinations.

## Code Style

- 2-space indentation, 100-character line length.
- `private` (not `fileprivate`) for file-scoped declarations.
- Ordered imports, no block comments, no void return on function signatures.
- The complete configuration is in `.swift-format.json`.

## Swift Language Configuration

- Swift 6.4.3, Swift 6 language mode, strict memory safety,
  `.defaultIsolation(.none)`.
- Upcoming features enabled include `ExistentialAny`,
  `NonisolatedNonsendingByDefault`, `MemberImportVisibility`, and
  `InternalImportsByDefault`.
- SwiftPM package platforms: macOS 15+, iOS 18+. macOS CI floor: `macos-26`.

## AnyView Policy

- Prefer typed `@ViewBuilder` closures and generic `Content: View` storage.
- Use `AnyView` and `AnyScene` only as escape hatches, not default container
  types.
- Do not add public APIs that expose `[AnyView]`, `[AnyScene]`, builder
  closures returning `AnyView`, or node-erasure seams.
- If authored content is captured for later evaluation, use
  `scopedAnyView(...)`, not plain `AnyView(...)`.
- Add a nearby `AnyView policy:` comment when introducing a new stored
  `AnyView`, `[AnyView]`, or closure-returning-`AnyView` member.

Full policy in [docs/PUBLIC-API.md](docs/PUBLIC-API.md#anyview-policy).

## Pre-commit Hooks (prek)

- **swift-format** — auto-formats staged `.swift` files at commit time only;
  CI does not lint formatting.
- **no-foundation-in-library-products** — blocks Foundation imports in Primitives,
  Graph, Core, Views, Runtime, AnimatedImage, the `SwiftTUI` convenience layer,
  the WASI runner targets, and the two vendored Figlet library targets. The
  repository gate runs `Scripts/check_foundation_imports.sh` and checks compiler
  module traces with `Scripts/check_foundation_free_layers.sh`. The trace audit
  covers the full dependency graphs of `SwiftTUIWASI` (which includes
  `SwiftTUIRuntime`) and `SwiftTUIAnimatedImage`. The reason is the size of a
  WASI app: one Foundation call on its path takes the shipped binary from
  20 MB to 62 MB. The audit script's header has the measurement.
- **public-surface-policies** — enforces the guardrails documented in
  [docs/PUBLIC-API.md](docs/PUBLIC-API.md).
- **structured-concurrency-escape-hatches** — blocks `@unchecked Sendable` and
  `nonisolated(unsafe)`, also under `Vendor/`. Prefer explicit isolation,
  `Sendable` constraints, or `Synchronization` primitives. `@unchecked Sendable`
  is an anti-pattern, and it is easy to get wrong. Each exception is a row with
  its reason in `Scripts/data/concurrency_escape_hatches.tsv`.
- **recovery-markers** — a `try?`, or a `catch` that goes on, needs a comment
  that says why: `recovery-reported:` with the issue code, or `recovery-ok:`
  with the reason that nothing is lost.
- **trap-sites** — each place that stops the process needs a row with a class
  in `Scripts/data/trap_site_ledger.txt`. There is no class for an argument of
  an application: repair the value and report a `RuntimeIssue`.
  `python3 Scripts/check_trap_sites.py --print` writes the rows.
- **main-thread-usage** — forbids bare `Thread.isMainThread` without
  justification.
- **no-ai-coauthors** — uses
  `https://github.com/optional-dev/no-ai-coauthors` to reject commit messages
  with AI attribution trailers.

## Tests

Root test targets cover the following areas.

- Engine and authoring — `SwiftTUIGraphTests`, `SwiftTUICoreTests`, `SwiftTUIViewsTests`.
- Runtime and tools — `SwiftTUIRuntimeTests`, `SwiftTUIProfilingTests`, `SwiftTUIAnimatedImageTests`, `SwiftTUIArgumentsTests`, `EntryPointLaunchTests`.
- Platform integrations — `SwiftTUICLITests`, `SwiftTUIPTYPrimitivesTests`, `SwiftTUIWASIHostWireBridgeTests`, `SwiftTUIWASITests`, `SwiftTUIWebHostTests`, `SwiftTUIAndroidHostTests`.
- Vendored libraries — `SwiftTUIVendorUnixSignalsTests`, `SwiftTUIVendorFigletTests`, `SwiftTUIVendorGIFTests`, `SwiftTUIVendorJPEGTests`, `SwiftTUIVendorPNGTests`.

A new test source needs a row in `Scripts/data/test-ownership.json`; see
[`docs/TEST-OWNERSHIP.md`](docs/TEST-OWNERSHIP.md). `#expect` does not stop a
test: before a subscript, check the count with `try #require`.

Use Swift Testing (`import Testing`, `@Test`, `#expect`) for tests. For runtime
and animation tests, use real `RunLoop` input-path coverage. Use bounded
condition-based waits instead of fixed sleeps. See
[DEVELOPMENT.md](https://github.com/SwiftTUI/swift-tui-org/blob/main/docs/swift-tui/DEVELOPMENT.md).

## Documentation

[docs/README.md](docs/README.md) indexes the `HEAD`-state architecture and
contract documentation. Maintainer development docs
(codebase guide, build/test/release process, flake register) live in the
`swift-tui-org` coordination repository under `docs/swift-tui/`.
