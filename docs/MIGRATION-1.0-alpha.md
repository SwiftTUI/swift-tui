# Migrating to 1.0.0-alpha.7

An app that uses only `import SwiftTUI` keeps its product, import and `@main`.
Pin the launcher exactly. SwiftPM resolves the matching core transitively.

```swift
.package(url: "https://github.com/SwiftTUI/swift-tui.git", exact: "1.0.0-alpha.7")
```

Libraries using any of the following products must change the provider in Package.swift.
Keep each Swift import unchanged.

| Package | Products |
| --- | --- |
| swift-tui-core | SwiftTUIViews, SwiftTUIRuntime, SwiftTUIAnimatedImage, SwiftTUIProfiling, SwiftTUIPTYPrimitives, SwiftTUIWASI, SwiftTUIWebHost, SwiftTUITestSupport |
| swift-tui | SwiftTUI, SwiftTUIArguments, SwiftTUICLI, SwiftTUIWebHostCLI, swifttui-dev |

For example, a view library declares the following dependency and target product.

```swift
.package(url: "https://github.com/SwiftTUI/swift-tui-core.git", exact: "1.0.0-alpha.8")
// In target.dependencies
.product(name: "SwiftTUIViews", package: "swift-tui-core")
```

Declare both packages when a target names products from both rows. Remove stale branch
requirements and resolve the whole graph together. Launcher 1.0.0-alpha.7
requires exactly core 1.0.0-alpha.8. Update Charts, Effects, Transitions
and Terminal View to 1.0.0-alpha.7 if your app uses them. Launchers alpha.2
through alpha.6 select Core alpha.3 through alpha.7 respectively. All five
support macOS 26. Launcher alpha.1 needs macOS 27.
Rebuild apps and tests with Swift 6.4.3 after updating the pins.

## Moving from launcher alpha.6

Update the exact versions together and run `swift package resolve`. No app
source changes are required. Core alpha.8 fixes a Windows shutdown hang
that could leave WebHost waiting for a socket reader when a client was
still connected. Apps that depend only on the launcher get this fix by
selecting launcher alpha.7.

## Moving from launcher alpha.5

Product ownership and imports stay the same. Update the exact pins together.
If an incremental build crashes at launch after the upgrade, run
`swift package clean` in the app package and rebuild. SwiftPM can reuse
objects compiled against the previous Core layout.

If you pass port `9123` explicitly to `WebHostConfig`, the server now tries
only that port. Omit `port` to try ports 9123 through 9132, or pass `0` to
let the system choose a free port.

Use [`@AppStorage` and `@SceneStorage`](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.8/docs/PUBLIC-API.md#app-and-scene-storage)
for preferences and per-scene values. A scroll view can animate wheel and
page commands with `.scrollInputAnimation(.easeOut(duration: .milliseconds(180)))`.
The default remains immediate.

## Moving from launcher alpha.4

Existing sheets, popovers, alerts and confirmation dialogs need no source changes.
Launcher alpha.5 brings in Core alpha.6, which adds `.presentation` for custom
surfaces. For example, this inspector leaves the editor available and closes
on Escape or a press outside the panel.

```swift
struct EditorTools: View {
  @State private var inspecting = false

  var body: some View {
    Button("Inspect") { inspecting = true }
      .presentation(
        "Inspector", isPresented: $inspecting,
        layout: .container(pinned: [.trailing, .vertical], width: .cells(28)),
        interaction: .modeless, dismissOn: [.escape, .outsidePress]
      ) {
        Button("Close inspector") { inspecting = false }
      }
  }
}
```

Choose `.modal` to keep focus inside the panel or `.passive` for a status
message that lets input pass through. Use the `item:` overload when the
presented content depends on a selection.

## Moving from launcher alpha.3

- Move view-level keyboard commands to the scene. Pass a function annotated
  with `@KeyCommandsBuilder` to `WindowGroup { Editor() }.keyCommands(editorCommands)`.
  The function takes `FocusedValues` and returns a `KeyCommandSet`. Publish
  scene-wide actions with `.focusedSceneValue` and editor overrides with
  `.focusedValue`.
- Replace `.toolbar()` with `ToolbarView { content }`. Apply `.toolbarStyle`
  to the host. Attach `.paletteSheet("Commands", isPresented: $showCommands)`
  to the subtree that contributes `.paletteCommand` actions.
- Remove `ActionScope`, `Panel` and `.panel` wrappers. Use `.focusScope()` where
  keyboard navigation needs a group. Toolbars and palettes no longer create one.
  Keep explicit identity only where the view needs it for state or list updates.
- Apply `.dropDestination` directly to the view that should receive drops.

## Package and platform details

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
