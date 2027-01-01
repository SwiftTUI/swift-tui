# Migrating to 1.0.0-alpha.12

An app that uses only `import SwiftTUI` keeps its product, import and `@main`.
Pin the launcher exactly. SwiftPM resolves the matching core transitively.

```swift
.package(url: "https://github.com/SwiftTUI/swift-tui.git", exact: "1.0.0-alpha.12")
```

Libraries using any of the following products must change the provider in Package.swift.
Keep each Swift import unchanged.

| Package | Products |
| --- | --- |
| swift-tui-core | SwiftTUIViews, SwiftTUIRuntime, SwiftTUIAnimatedImage, SwiftTUIProfiling, SwiftTUIPTYPrimitives, SwiftTUIWASI, SwiftTUIWebHost, SwiftTUITestSupport |
| swift-tui | SwiftTUI, SwiftTUIArguments, SwiftTUICLI, SwiftTUIWebHostCLI, swifttui-dev |

For example, a view library declares the following dependency and target product.

```swift
.package(url: "https://github.com/SwiftTUI/swift-tui-core.git", exact: "1.0.0-alpha.13")
// In target.dependencies
.product(name: "SwiftTUIViews", package: "swift-tui-core")
```

Declare both packages when a target names products from both rows. Remove stale branch
requirements and resolve the whole graph together. Launcher 1.0.0-alpha.12
requires exactly Core 1.0.0-alpha.13. Update Charts, Effects, Transitions
and Terminal View to 1.0.0-alpha.12 if your app uses them. Launchers alpha.2
through alpha.11 select Core alpha.3 through alpha.12 respectively. All ten
support macOS 26. Launcher alpha.1 needs macOS 27.
Rebuild apps and tests with Swift 6.4.3 after updating the pins.

If an incremental build crashes at startup after an alpha upgrade, run
`swift package clean` in the app package and rebuild the executable and its
tests. SwiftPM can link an app object compiled against the previous Core
layout with the new runtime. A successful link can still leave a crash
when the runtime first reads the app’s scene.

## Moving from launcher alpha.11

Update the exact versions together and rebuild. By default, `@State`
remains a property wrapper with an eager initializer. To opt in to the
[authoring macros](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.13/docs/PUBLIC-API.md#authoring-macros),
enable the trait on your existing dependency.

```swift
.package(
  url: "https://github.com/SwiftTUI/swift-tui.git",
  exact: "1.0.0-alpha.12",
  traits: ["Macros"]
)
```

Keep the same product and `import SwiftTUI`. The launcher forwards the
trait to Core. SwiftPM builds SwiftSyntax on the host when any package
in the graph requests the macros. With the trait on, private `@State`
initializers can be skipped when a value already exists. Move required
side effects out of those initializers. In a custom style, annotate the
property or style with `@MainActor` if it lacks main-actor isolation.

## Moving from launcher alpha.10

Update the exact pins together and rebuild. Existing placement calls
keep working. On macOS and Linux, bottom and inline prompts wait for
200 ms without another resize before repainting. During a long drag the
terminal can appear paused. Keyboard edits and browser updates continue.
The terminal accepts pointer input again when the new frame appears.

The host uses fresh rows because reflow can put shell text under the
previous prompt. Each pause long enough for a repaint can still leave
an earlier frame visible or in scrollback. See
[terminal placement](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.12/docs/HOSTS-AND-PLATFORMS.md#terminal-placement).

## Moving from launcher alpha.9

Update the pins together. Run `swift package clean` in each app package
before rebuilding the app and tests. This release changes the stored
layout of `TerminalPlacement`. Existing full-screen and bottom windows
keep their placement. To start a prompt at the shell cursor, choose
inline placement on the primary window.

```swift
WindowGroup(id: "prompt") { CounterPrompt() }
  .terminalPlacement(.inline(rows: 3))
  .exitOnKey(.escape)
```

The last placement wins. Apply it before scene modifiers such as
`.keyCommands`. Both bounded placements require a positive row count.
For a visual launch, connect stdin and stdout to an interactive macOS or
Linux terminal with a recognized `TERM` and a measurable size. A launch
error identifies the window and the unmet requirement. For a shell widget,
save stdout for the result and redirect the app's visual output to an
interactive stderr. Keep other writers off that terminal.

Start inline at the end of output with free space below. If you moved to
column one over existing text, advance to a new line first. A missing or
ambiguous cursor report and a physical resize both require fresh rows at
the bottom. Old frames can stay on screen or in finite scrollback. Keep
text above an editing caret short to reduce wrapping, and avoid secrets.
See [terminal placement](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.11/docs/HOSTS-AND-PLATFORMS.md#terminal-placement)
for layout, input and exit behavior.

## Moving from launcher alpha.8

Update the exact pins together and rebuild. Existing windows stay full
screen. To keep an interactive prompt below earlier shell output on macOS
or Linux, add a placement to the primary window.

```swift
WindowGroup(id: "prompt") { Prompt() }
  .terminalPlacement(.bottom(rows: 6))
  .exitOnKey(.escape)
```

The request must be positive. The host reserves fewer rows in a shorter
terminal and restores the request when space returns. Earlier controls can
remain visible after a resize. Only the current grid responds to input.
See [terminal placement](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.10/docs/HOSTS-AND-PLATFORMS.md#bottom-terminal-rows)
for terminal requirements and reader behavior.

## Moving from launcher alpha.7

Update the exact package versions above and run `swift package resolve`.
Rebuild all targets, including tests. This alpha removes deprecated APIs
and changes several layout defaults. If you ship a browser client separately,
update it alongside the server.

### Borders and tables

The default table draws a rounded frame and a rule under its header. Body
rows no longer have a rule between them. Use `.tableStyle(.grid)` for the
previous rounded grid or `.tableStyle(.bordered)` for a square grid. Check
fixed heights, scroll offsets and snapshots that assumed a two-line row.
For example, a grid of ten one-line rows with a header needs 23 lines.
The default table needs 14. Both counts include the frame.

For a custom table, replace the fifteen string arguments and properties of
`TableBorderGlyphs` with [stroke palettes](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.9/docs/GLYPHS.md#table-borders).
Use `outline` for the frame and `columns` for the vertical dividers. Split
the old middle rule into `headerRule` and `rowRule`. The renderer joins the
strokes where they meet.

```swift
let rules = TableBorderGlyphs(
  outline: .rounded, columns: .single, headerRule: .heavy, rowRule: .none)
```

The initializer defaults to `rowRule: .none`. Use `.single` to keep rules
between body rows. The `TableBorderGlyphs.plain` and `.grid` presets include
them. Use `headerFrame` to override the top edge and the verticals above the
header rule. Other presets include `.heavyHeader`, `.doubleHeader`,
`.heavyOutline`, `.headerRule` and `.minimal`.

| Previous API | Replacement |
| --- | --- |
| `.border(.blue, set: .rounded)` | `.border(.blue, style: .rounded)` |
| `StrokeStyle.Placement` and `StrokeStyle.placement` | Pass a `BorderPlacement` to `.border`. Use `.outset` to reserve space. |
| `StrokeStyle.lineWidth` | Strokes occupy one cell. For a wider frame, layer two filled shapes and inset the inner shape. |
| `BorderSet` edge and corner strings | Supply one `Character` for each of the eight slots. Remove the five middle junction arguments. Use `StrokeStyle(dash:)` for repeating gaps. |
| `BorderEdgeStyle` | Stack `.border(.red, sides: .top)` and `.border(.blue, sides: .leading)` on the same view. |
| `BorderBlend` | Pass an `AngularGradient` as the border paint and animate its angle. |
| `BorderBackgroundStyle` and stroke overloads with `background:` | Put a fill or background under the stroke. |
| `ControlChrome.borderBackgroundStyle` | Remove the property or initializer argument and paint the background separately. |

In switches over `DrawCommand` or `ShapeOperation`, remove the background
value from `.stroke` patterns. In `DrawCommand.border`, remove the background,
blend and phase values. See the [Core migration notes](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.9/CHANGELOG.md#migrating-alpha-clients)
for the related API changes.

The `.dashed` and `.dashedHeavy` presets now use two short strokes per cell.
For alternating painted cells and gaps, pass `StrokeStyle(dash: [1, 1])`.
See the [frame examples](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.9/docs/GLYPHS.md#frames-and-rails)
for other presets.

Use `.borderLabel` immediately after a border to reserve space in its stroke.
`.groupBoxStyle(.titledBorder)` puts the title there too. The automatic
group box keeps its separate title row.

```swift
ScrollView {
  Text("First line")
}
.border(.blue, style: .rounded, placement: .outset)
.borderLabel { Text("Log") }
.scrollViewStyle(.inBorder)
```

### Host capabilities and snapshots

Controls choose glyphs before layout, including in one-shot renders.
Read `@Environment(\.glyphTier)` and `@Environment(\.colorLevel)` to make
the same decision in custom controls. Terminal profiles normally use
`.standard` or `.ascii`, browser surfaces use `.legacy` and in-memory
renders use `.standard`. A longer fallback can change a control's width.
The [glyph reference](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.9/docs/GLYPH-REFERENCE.md)
shows the choices for each tier.

- Set `SWIFTTUI_GLYPHS` to `ascii`, `basic`, `standard` or `legacy` to
  force a tier. The launcher flag `--ascii` and `SWIFTTUI_ASCII=1` take
  precedence. In `RuntimeConfiguration.GlyphMode`, `.unicode` allows host
  detection. Add `.basic`, `.standard` and `.legacy` to exhaustive switches.
- The terminal measures East Asian Ambiguous characters at startup.
  `SWIFTTUI_AMBIGUOUS_WIDTH=probe` is the default and falls back to one
  column. Choose `narrow` or `wide` for a known host. On a wide host,
  controls use ASCII so their marks still fit in one cell.
- Add `.terminalFocusChanged(Bool)` and `.terminalThemeChanged` to
  exhaustive `InputEvent` switches. Views can read `\.controlActiveState`
  to distinguish the active window from an inactive one.
- Remove `.multipleScenesUnsupported` from `WebHostRunnerError` switches.
  WebHost retains all scenes. A missing selection still throws
  `.sceneNotFound(_:available:)`.
- Handle `.quadrant`, `.sextant` and `.octant` in `CanvasPixelGridMode`
  switches. Use `cellWidth(for:)` and `cellHeight(for:)` to size packed
  grids. `TextFigure.Font` now names `TextFigureFont`. Add the new `.digits`
  face to exhaustive switches. A missing glyph makes the entire figure fall back to
  `.standard`, then to plain text if necessary.

Alerts, confirmation dialogs and standard sheets use a double frame and
dim the background by 35 percent. Set `borderStroke` to `.single` and
`backdropOpacity` to zero in a custom style to remove those effects.
Review snapshots for fractional progress and scroll thumbs, bold
`.borderedProminent` buttons, and disabled control contrast.

Read `\.motionLevel` for custom animations. Stable output uses `.none`.
Reduce Motion uses `.reduced`, with a static working mark and up to 100 ms
of value feedback. Use `.full` for repeating effects. To report progress in
a supporting terminal's tab or taskbar, opt in one `ProgressView` with
`.terminalProgress()`.

### Custom identities and animations

Replace `identity.child(name)` for a string with
`identity.child(IdentityComponent(rawValue: name))`. Replace string keys
in `AnimationState` with an `AnimationStateKey` type that supplies a
`defaultValue`, then read and write `state[MyKey.self]`.

## Moving from launcher alpha.6

The step from launcher alpha.6 to alpha.7 requires no app source changes.
Core alpha.8 fixes a Windows shutdown hang that could leave WebHost waiting
for a socket reader when a client was still connected. When upgrading
directly to alpha.8, also apply the changes above.

## Moving from launcher alpha.5

Product ownership and imports stay the same. Update the exact pins together.

If you pass port `9123` explicitly to `WebHostConfig`, the server now tries
only that port. Omit `port` to try ports 9123 through 9132, or pass `0` to
let the system choose a free port.

Use [`@AppStorage` and `@SceneStorage`](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.9/docs/PUBLIC-API.md#app-and-scene-storage)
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
