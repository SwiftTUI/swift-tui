# Migrating to 1.0.0-alpha.3

An app that uses only `import SwiftTUI` keeps its product, import and `@main`.
Pin the launcher exactly. SwiftPM resolves the matching core transitively.

```swift
.package(url: "https://github.com/SwiftTUI/swift-tui.git", exact: "1.0.0-alpha.3")
```

Libraries using any of the following products must change the provider in Package.swift.
Keep each Swift import unchanged.

| Package | Products |
| --- | --- |
| swift-tui-core | SwiftTUIViews, SwiftTUIRuntime, SwiftTUIAnimatedImage, SwiftTUIProfiling, SwiftTUIPTYPrimitives, SwiftTUIWASI, SwiftTUIWebHost, SwiftTUITestSupport |
| swift-tui | SwiftTUI, SwiftTUIArguments, SwiftTUICLI, SwiftTUIWebHostCLI, swifttui-dev |

For example, a view library declares the following dependency and target product.

```swift
.package(url: "https://github.com/SwiftTUI/swift-tui-core.git", exact: "1.0.0-alpha.4")
// In target.dependencies
.product(name: "SwiftTUIViews", package: "swift-tui-core")
```

Declare both packages when a target names products from both rows. Remove stale branch
requirements and resolve the whole graph together. Launcher 1.0.0-alpha.3
requires exactly core 1.0.0-alpha.4. Update Charts, Effects, Transitions
and Terminal View to 1.0.0-alpha.3 if your app uses them. Launcher alpha.2 selects
Core alpha.3 and also supports macOS 26. Launcher alpha.1 needs macOS 27.
Rebuild apps and tests with Swift 6.4.3 after updating the pins.

Core accepts an app-owned parser.
The launcher shares Swift Argument Parser 1.7.0 up to, but excluding, 2.0.0 with your app.
Charts, Effects and Transitions keep their launchers and integration tests in separate
`Gallery` packages. Run them with `swift run --package-path Gallery <executable>`.

The launcher re-exports terminal conveniences through SwiftTUITerminalHost. That module
owns SignalReader, TerminalRunnerError and the system text editing extension. Keep
importing SwiftTUICLI or SwiftTUI. Direct imports of PlatformIO and Primitives are unsupported.

Existing 0.27.0 clients can stay on their current dependency. The alpha changes source
compatibility and the browser wire protocol. Use the matching bundled browser client.
Recheck this guide before moving to another alpha.
