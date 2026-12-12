# Hosts and Platforms (internal notes)

This file describes host ownership, platform support, and packaging.

## Where host code lives

The in-package integration code lives under `Platforms/`: terminal launch,
WASI, localhost WebHost, Android, and shared embedding contracts are SwiftPM
targets here. Hosts are partitioned across repositories by **distribution
contract**, not by backend. A host in another package ecosystem keeps that half
in a dedicated sibling repository. These repositories are
`SwiftTUI/swift-tui-web` (Bun/npm) and `SwiftTUI/swift-tui-android`
(Gradle/Maven AAR + plugin). Tagged releases or released artifacts couple them
back to this package. The Apple-SDK-gated `SwiftUIHost` product is
wholly external, in
[`SwiftTUI/swift-tui-swiftui`](https://github.com/SwiftTUI/swift-tui-swiftui).
These boundaries keep foreign package managers and Apple-only framework
imports out of this core SwiftPM package. Repository ownership and release
boundaries are recorded in the
[`swift-tui-org` coordination repository's README](https://github.com/SwiftTUI/swift-tui-org#readme).

Where each host sends the framework's reports is in
[Where reports go](DIAGNOSTICS.md).

For the terminal, browser, SwiftUI and Android accessibility support matrix,
see [Snapshot consumers and their limits](ACCESSIBILITY.md#snapshot-consumers-and-their-limits).

## Maintainer notes

- **Wire contract.** The normative converged host-wire record, state,
  capability, delivery, and consumer contract is
  [HOST-WIRE-CONTRACT.md](HOST-WIRE-CONTRACT.md). The `SwiftTUIAndroidHost`
  and `swift-tui-web`/`swift-tui-swiftui` implementations must track it. The
  wire fixtures are byte-synced to the web and the Android repository (see
  [DEVELOPMENT.md](https://github.com/SwiftTUI/swift-tui-org/blob/main/docs/swift-tui/DEVELOPMENT.md)).
- **Platform declarations.** The package declares `macOS 15` and `iOS 18`
  platforms unless the build sets `DISABLE_EXPLICIT_PLATFORMS=1` (Linux CI
  does, to skip the Apple platform restriction).
- **Android packaging state.** The current `AndroidGallery` example packages
  arm64 only, although the Swift host cross-compiles for arm64 and x86_64.
- **Embedding gaps.** Sixel/Kitty graphics inside embedded panes, the Kitty
  keyboard protocol, OSC 99 notification namespacing, and process
  reattachment after an app restart are not implemented.
- **CI floors.** GitHub `macos-26` is the macOS CI floor. iOS CI builds
  host-compatible products but does not run tests.
- **Windows CI.** `.github/workflows/windows-build.yml` builds all targets +
  test bundles on `windows-11-arm` (arm64) and `windows-2022` (amd64) via
  `compnerd/gha-setup-swift`. It runs on pull requests, on every release tag,
  on dispatch, and nightly (the nightly run skips itself when `main` has not
  moved since its last green run). It does not run on a push to `main`. It is
  deliberately **not** wired into the org-root gates (per-repo
  version drift is planned). Windows test runners need
  `swift test -Xlinker /STACK:16777216` — the default 1 MiB runner stack
  kills deep-descent suites.
- **Windows checkouts are LF.** The committed `.gitattributes`
  (`* text=auto eol=lf`) exists because `core.autocrlf=true` checkouts append
  `\r` to the lines of rendered-text goldens and wire fixtures, and break
  byte-compare and parser tests. Never remove it; a CRLF-smudged working tree
  is the first suspect when one of these files fails on Windows only.
- **Windows dev workflow.** The macOS→Parallels-VM loop (prlctl exec, the
  `\\Mac\Home` share, the no-console trap, exit-code capture) is documented in
  the appendix of the org repo's
  `docs/plans/2026-08-16-001-windows-support-module-recut-plan.md`.
