# SwiftTUI Documentation

Start with [the alpha migration guide](MIGRATION-1.0-alpha.md).
This repository owns the launcher. Engine, rendering, session and wire
documentation describes the matching [core package](https://github.com/SwiftTUI/swift-tui-core).

SwiftTUI is a SwiftUI-shaped UI framework for the terminal, written in Swift.
You author `View` values in the same way as SwiftUI. SwiftTUI resolves,
lays out, and renders them as terminal text, a browser canvas, or a raster
surface embedded in a host app.

This folder holds the **`HEAD`-state architecture and contract documentation**
for this package. DocC generates the [API reference](#api-reference) from Swift declarations and their comments.
Documentation about *developing SwiftTUI itself* (the engineer onboarding
guide, the build/test/release process, and the known-flake register) lives in
the [`swift-tui-org` coordination repository](https://github.com/SwiftTUI/swift-tui-org/tree/main/docs/swift-tui)
(see [Development documentation](#development-documentation) below).

## Map

```mermaid
flowchart TD
    README["README.md<br/>(this index)"]
    VISION["VISION.md<br/>what SwiftTUI is for"]
    ARCH["ARCHITECTURE.md<br/>modules, products, layout"]
    HOSTS["HOSTS-AND-PLATFORMS.md<br/>execution modes, platforms"]
    WIRE["HOST-WIRE-CONTRACT.md<br/>wire state, epochs, obligations"]
    A11Y["ACCESSIBILITY.md<br/>semantic substrate"]
    API["PUBLIC-API.md<br/>public surface policy"]
    GLOSS["GLOSSARY.md<br/>framework vocabulary"]
    ORACLES["SOUNDNESS-ORACLES.md<br/>soundness probe map"]
    RULES["RULES.md<br/>rules, reasons, gates"]
    COMPAT["COMPATIBILITY.md<br/>what stays compatible"]
    DIAG["DIAGNOSTICS.md<br/>where reports go"]

    README --> VISION
    README --> ARCH
    ARCH --> HOSTS
    HOSTS --> WIRE
    HOSTS --> DIAG
    ARCH --> A11Y
    ARCH --> API
    ARCH --> GLOSS
    ARCH --> ORACLES
    ARCH --> RULES
    API --> COMPAT
```

## Contents

| Document | What it covers |
| --- | --- |
| [VISION.md](VISION.md) | What SwiftTUI is for, its design principles, and what is deliberately in and out of scope. |
| [ARCHITECTURE.md](ARCHITECTURE.md) | Modules, products, the dependency graph, source layout, layout model, and a glossary. The starting point for understanding the codebase. |
| [HOSTS-AND-PLATFORMS.md](HOSTS-AND-PLATFORMS.md) | Host-code partitioning, platform support, and packaging. |
| [TERMINAL-INPUT.md](TERMINAL-INPUT.md) | Inspect a keyboard, configure a terminal profile, decode key reports and choose a clipboard provider. |
| [HOST-WIRE-CONTRACT.md](HOST-WIRE-CONTRACT.md) | The normative converged host-wire record, state, capability, delivery, and consumer contract at `HEAD`, including known gaps. |
| [DIAGNOSTICS.md](DIAGNOSTICS.md) | Where each host sends the framework's reports, what a report holds, and the switches that help to find its cause. |
| [ACCESSIBILITY.md](ACCESSIBILITY.md) | Maintainer notes on the semantic substrate: how one snapshot feeds each consumer. See the SwiftTUIViews API reference for individual modifiers. |
| [RULES.md](RULES.md) | The rules that this repository enforces: each rule, its reason, and the gate that refuses a violation. |
| [TEXT-EDITING.md](TEXT-EDITING.md) | Edit a wrapped document, bind selection and shortcuts, add a toolbar, and use search, undo, paste and writing tools. |
| [PUBLIC-API.md](PUBLIC-API.md) | The public surface policy and inventory: what is canonical, what is package-only, and what was removed. |
| [COMPATIBILITY.md](COMPATIBILITY.md) | What stays compatible between releases, and for which contracts. |
| [MIGRATION-0.21.md](MIGRATION-0.21.md) | What changes for an app that moves from 0.20 to 0.21. |
| [PUBLIC_MODULE_MAP.md](PUBLIC_MODULE_MAP.md) | Generated library products, supported direct imports, public declaration owners, and conditional re-export reachability. |
| [GLOSSARY.md](GLOSSARY.md) | Framework vocabulary for architecture reviews: reconciliation/reuse, lifetimes, the cross-host wire, and the authoring seam. |
| [SOUNDNESS-ORACLES.md](SOUNDNESS-ORACLES.md) | The canonical map of reconciliation soundness probes: enforcement tier, sampling, release behavior, residual quarantine, and owning tests. |
| [TEST-OWNERSHIP.md](TEST-OWNERSHIP.md) | What each test source covers, and how to take a census of the sources. |
| [CANONICAL-DRAW-SNAPSHOTS.md](CANONICAL-DRAW-SNAPSHOTS.md) | The text form of a drawn tree that the diagnostics compare. |
| [PUBLIC-SEMANTIC-FIXTURES.md](PUBLIC-SEMANTIC-FIXTURES.md) | The fixture that runs the same public source on SwiftUI and on SwiftTUI, and compares the results. |

## Development documentation

Documentation for *developing SwiftTUI itself* lives in the `swift-tui-org`
coordination repository under
[`docs/swift-tui/`](https://github.com/SwiftTUI/swift-tui-org/tree/main/docs/swift-tui):

- [CODEBASE-GUIDE.md](https://github.com/SwiftTUI/swift-tui-org/blob/main/docs/swift-tui/CODEBASE-GUIDE.md):
  engineer onboarding, with a horizontal module map plus vertical end-to-end
  traces.
- [DEVELOPMENT.md](https://github.com/SwiftTUI/swift-tui-org/blob/main/docs/swift-tui/DEVELOPMENT.md):
  toolchains, the build/test gate, fixture policy, and the release process.
- [KNOWN-TEST-FLAKES.md](https://github.com/SwiftTUI/swift-tui-org/blob/main/docs/swift-tui/KNOWN-TEST-FLAKES.md):
  the register of known, pre-existing flaky tests and how to tell a flake
  from a real regression.

## API reference

The published reference is <https://swifttui.sh/docs/documentation/>.
Build the combined archive with `Scripts/build_docc_archive.sh`.

## Tooling files in this folder

`docs/` also holds four machine-managed files that are **not documentation** and
are not part of this hierarchy:

- `public_api_overrides.yml`: public-symbol classifications consumed by the API tooling.
- `PUBLIC_API_BASELINE.md` and `.public-api-baseline.txt`: generated public-symbol baselines.
- `.spi-api-baseline.txt`: the generated `@_spi` surface baseline.

`Scripts/generate_public_api_inventory.sh` produces and compares them. See
[DEVELOPMENT.md](https://github.com/SwiftTUI/swift-tui-org/blob/main/docs/swift-tui/DEVELOPMENT.md#public-api-baseline).

The [public client contract kit](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.1/Contracts/1/README.md) packages the wire schema,
grammar, native ABI header, generated leaves and offline recovery conformance runner.
