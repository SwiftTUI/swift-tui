# Public API

`SignalReader` accepts the framework-owned `TerminalSignal` value from
`SwiftTUIPlatformIO`. Signal names and native POSIX numbers are unchanged.
The public reader signature does not depend on a vendored type. Inside the
package, `UnixSignal` of the vendored signal module is an alias of the same
value. No product re-exports that module, so an app writes `TerminalSignal`.

This document defines the shape of SwiftTUI's public surface. It identifies the
canonical app-facing API, package-only API, removed API, and policies for
consistent new API.

A machine-generated enumeration of every public symbol lives in
`PUBLIC_API_BASELINE.md` (grouped) and `.public-api-baseline.txt` (flat). The
`.spi-api-baseline.txt` file separately tracks the `@_spi` surface. Thus, an SPI
break creates a reviewable diff instead of a silent downstream failure. There are
four SPI groups, one for each kind of client. All four are under the
[compatibility policy](COMPATIBILITY.md):

- `@_spi(Host)` supplies `SemanticFrameHost` and raster metrics, encoded image
  bytes including blended images, and the runtime identity used to match focus.
  `HostMetricsProvider`, `RasterHost`, `TerminalCommandHost` and `TerminalHost`
  remain ordinary public API.
- `@_spi(Launch)` is for a launcher, which starts an app's scenes on a terminal or
  a browser. It has the scene selection, the resources of a scene session, the
  function that runs the session, the render style codec, the debug bundle, and
  the frame samples with the sinks that take them.
- `@_spi(Testing)` is for tests. It has `HostedSceneSession` and
  `NativeRasterHost` for in-memory tests, the external snapshot facade, frame
  waiters, the test clocks, the probes, the emission simulation, and the run-loop
  test harness (`RunLoopTestHarness` in `SwiftTUITestSupport`, see
  [Testing on the run loop](#testing-on-the-run-loop)).
- `@_spi(StyleFixtures)` is for the tests of a style library. It has the fixture
  initializers on every style configuration and captured slot. Resolved styles
  keep ordinary public initializers because styles construct them.

The inventory script generates and compares all
three symbol files and the [product and module map](PUBLIC_MODULE_MAP.md):
`Scripts/generate_public_api_inventory.sh`; see
[DEVELOPMENT.md](https://github.com/SwiftTUI/swift-tui-org/blob/main/docs/swift-tui/DEVELOPMENT.md#public-api-baseline). The [native Swift profile](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.1/Contracts/1/profiles/swift-source.md) and its
[compiler-derived inventory](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.1/Contracts/1/swift/inventory.jsonl) also freeze
signatures, actor requirements, conformances, default witnesses and reachable
type dispositions. Those files answer "is symbol X public?". This document explains when to use a symbol and why it has
its current shape.

The generated map distinguishes library products (SwiftPM dependency choices)
from modules (declaration owners and Swift import names). External packages may
directly import the root modules of their selected library products. In
particular, `SwiftTUIViews` supports reusable view libraries and `SwiftTUIRuntime`
supports runtime/host composition; both expose the required lower-layer public
vocabulary through re-exports. `SwiftTUICore`, `SwiftTUIGraph`,
`SwiftTUIPrimitives`, `SwiftTUITerminalCLI`, `SwiftTUICLIAttach`, and
`SwiftTUIPlatformIO` have no standalone library product. Their presence in a
consumer's transitive build graph does not establish a supported direct import.
Symbol classifications still govern API use, and SPI remains a separate contract.

## The one authoring story

`SwiftTUIRuntime.HotReloadExport` is a debug-only macOS/Linux development API.
Its generic `retainedRoot` factory creates the owned payload for the terminal
`swifttui-dev` loader without exposing `AnyView`. It is absent from release and
WASI builds.

The package presents a single primary authoring story: write views with the
SwiftUI-shaped surface on `View`; use `SwiftTUI` for one-import apps and
`SwiftTUIRuntime` for platform-neutral runtime composition; treat
`SwiftTUICore` as pipeline and data-model infrastructure. Anything outside that shape has to justify
being public.

## The canonical surface

The canonical public surface is the API ordinary app code uses first:

- `View` and the SwiftUI-shaped containers, controls, and leaves. These include
  `VStack`, `HStack`, `ZStack`, `ScrollView`, `List`, `Table`, `OutlineGroup`,
  `NavigationStack`, `TabView`, and `Button`. They also include `Toggle`,
  `Slider`, `TextField`, `TextEditor`, `Picker`, `Text`, `Image`, and the rest.
- Property wrappers and environment plumbing: `@State`, `@Binding`,
  `@Environment`, `@FocusState`, `@AccessibilityFocusState`, `@FocusedValue`, `@FocusedBinding`, and the
  repo-owned `@Bindable`. Custom wrappers conform to `DynamicProperty`
  through its
  `update(in:) -> DynamicPropertyUpdateResult` contract. The context carries
  a lifetime-scoped invalidation lease for asynchronous storage, and the
  result explicitly certifies or denies reuse.
- Accessibility authoring includes `accessibilityElement(children:)` with
  `AccessibilityChildBehavior`, `accessibilitySortPriority(_:)`,
  `accessibilityRepresentation`, `accessibilityChildren`, independent
  `accessibilityFocused` bindings and `accessibilityNavigationCategory(_:)`. These are canonical
  `View` APIs; representation controls bind to ordinary application state.
- A custom `Layout` reads `LayoutSubview.containerValues` for each child.
  Declare a `ContainerValueKey` with a `Sendable` value and a default, then
  expose a writable property on `ContainerValues` with `self[MyKey.self]`
  in its getter and setter. Set the property on a child with
  `containerValue(_:_:)`. The value stops at the nearest container.
- The modifier algebra: `ViewModifier`, `View.modifier(_:)`, `ModifiedContent`,
  and the canonical identity/layout/styling/presentation modifiers.
- Insertion and removal transitions: `View.transition(_:)` with an
  `AnyTransition` or with any `Transition`. `Transition` is the extension
  point: a conformer returns a view from `body(content:phase:)` for a
  `TransitionPhase`, where `content` is a `TransitionContent`, and declares
  `TransitionProperties`. The built-in conformers are `OpacityTransition`,
  `IdentityTransition`, `MoveTransition`, `OffsetTransition`,
  `PushTransition`, `ScaleTransition`, `SlideTransition` and
  `AsymmetricTransition`; each erases to the matching `AnyTransition` value
  through `AnyTransition.init(_:)`. `Scripts/check_transition_overloads.sh`
  pins that every earlier `.transition(…)` spelling still selects the
  `AnyTransition` overload, and `Scripts/check_transition_consumer.sh` builds
  an external package whose library uses the whole surface with the
  `SwiftTUIViews` product alone, and runs that package's frame tests of six
  demonstration transitions and its run-loop tests of two of them, which
  use `RunLoopTestHarness`.
- Runtime integration in `SwiftTUIRuntime`: `DefaultRenderer`, `RunLoop`,
  `RuntimeConfiguration`, `App`, `Scene`, `WindowGroup`, the scene builder
  artifacts, `RenderResult`,
  `SemanticFrame`, and the host roles: `HostMetricsProvider`, `RasterHost`,
  `TerminalCommandHost`, and `TerminalHost`, which joins them.
- The default animated-image surface from `SwiftTUIAnimatedImage`. Charting
  ships separately from
  [`swift-tui-charts`](https://github.com/SwiftTUI/swift-tui-charts).

Document a feature on this surface first when the surface can express it.

### The value-type conformance guard

`View`, `ViewModifier`, `DynamicProperty`, `Transition`, `Scene`, `App`, and every
body-producing style protocol (`ButtonStyle`, `TextFieldStyle`, `PickerStyle`,
`ToggleStyle`, `LabelStyle`, `LabeledContentStyle`, `GroupBoxStyle`,
`ControlGroupStyle`, `MenuStyle`, `DisclosureGroupStyle`, `SliderStyle`,
`StepperStyle`, `ProgressViewStyle`, `TextEditorStyle`, `TabViewStyle`, and
`PaletteStyle`) each declare one
underscored static requirement — `_viewValueTypeWitness` and its per-protocol
siblings — defaulted on the unconstrained protocol extension and
`@available(*, unavailable)` on the `Self: AnyObject` extension. A class
conformer therefore fails to compile with a message naming the invariant;
value-type conformers never see it, and it is never called.

They are the first underscored requirements on `View` and its siblings.
`Gesture` already carries two — `_makeRecognizer` and `_needsPointerCapture`
— but those are real authoring hooks that a primitive gesture implements.
The value-type witnesses are the opposite: package-owned conformance guards
that no conformer ever implements, and that exist only to *reject* a shape.
They are on the public surface only because the requirement must be visible
to a conforming module — checklist item 4 below cannot be answered "yes".
Underscored members do not reach `docs/.public-api-baseline.txt` (the symbol
graph omits them), so the baseline cannot police this surface. `Scripts/check_public_surface_policies.sh` holds
the `View` protocol to an allowlist so a second underscored requirement
cannot land unreviewed, and `Scripts/check_value_type_invariant.sh` compiles
a class conformer per protocol to prove each diagnostic still fires.

The framework omits `NavigationLink` and `NavigationSplitView` on principle. The
dismiss action is not one of these omissions. See
[Principled deviations](VISION.md#principled-deviations).

## Actor isolation model

The authoring surface is honestly isolated. The package does not suppress the
concurrency checker, and it forbids `@unchecked Sendable` and
`nonisolated(unsafe)`: shared mutable state uses explicit
isolation, `Sendable` constraints, or `Synchronization` primitives.

In new public API, authoring protocols are nonisolated and a session runs
`body` on the isolation of its caller. A callback that the session calls is a
plain closure, which inherits the isolation of the `body` that passes it. A
callback that anything else calls is `@Sendable`. Entry points that must run on
the main actor say so.

## AnyView Policy

`AnyView` is part of the supported surface as a narrow type-erasure escape
hatch. It is not the default authoring model.

- Prefer typed `@ViewBuilder` closures and generic `Content: View` storage.
- `AnyView` is type-aware in the retained graph: the same erased static payload
  type preserves the payload subtree. A changed payload type replaces it
  through normal structural removal.
- Public APIs must not expose `[AnyView]`, builder closures returning
  `AnyView`, or direct node-erasure construction seams.
- Internal `AnyView` storage is acceptable only for heterogeneous child
  storage, deferred authored-content capture, or local branch unification.
- Deferred authored content must be captured with `scopedAnyView(...)`, not
  plain `AnyView(...)`, so dynamic-property scope and identity-bound state stay
  correct.
- A file that stores `AnyView`, `[AnyView]`, or a closure returning `AnyView`
  must carry a nearby `AnyView policy:` comment explaining why typed storage is
  not practical there. This is enforced by
  `Scripts/check_public_surface_policies.sh`.

`AnyScene` is the scene-layer equivalent, with the same rule: prefer typed
`@SceneBuilder` composition and generic `WindowGroup<Content>` storage.

## Styling

Semantic styling is the preferred model: views write semantic style roles, and
a host-owned `Theme` resolves them to concrete colors. `Theme` is not part of
the `View` authoring surface. The `View` surface no longer includes the old
public string-style helpers or the public `Theme` shims.

Authoring-facing control and container style APIs converge on public,
extensible style protocols rather than closed public enums.

### Authoring style families

- **Protocol-backed style families today** are `ShapeStyle`, `ToolbarStyle`,
  `ButtonStyle`, `TextFieldStyle`, `PickerStyle`, `ListStyle`, `OutlineStyle`,
  `TableStyle`, `SpinnerStyle`, `SheetStyle`, `ToastStyle`, `TabViewStyle`,
  `LabelStyle`, `LabeledContentStyle`, `GroupBoxStyle`, `ToggleStyle`,
  `DisclosureGroupStyle`, `TextEditorStyle`, `ProgressViewStyle`, `SliderStyle`,
  `StepperStyle`, `MenuStyle`, `ControlGroupStyle`, `PromptStyle`,
  `FullScreenCoverStyle`, `PopoverStyle`, `PaletteStyle`, `ScrollViewStyle`,
  and `LinkStyle`.
- **Type-erased style storage** provides concrete values where environment or
  modifier plumbing needs a non-generic stored style. The types are
  `AnyShapeStyle`, `AnyButtonStyle`, `AnyTextFieldStyle`, `AnyPickerStyle`,
  `AnyListStyle`, `AnyOutlineStyle`, `AnyTableStyle`, `AnySpinnerStyle`,
  `AnySheetStyle`, `AnyToolbarStyle`, `AnyToastStyle`, `AnyTabViewStyle`,
  `AnyLabelStyle`, `AnyLabeledContentStyle`, `AnyGroupBoxStyle`, `AnyToggleStyle`,
  `AnyDisclosureGroupStyle`, `AnyTextEditorStyle`, `AnyProgressViewStyle`,
  `AnySliderStyle`, `AnyStepperStyle`, `AnyMenuStyle`, `AnyControlGroupStyle`,
  `AnyPromptStyle`, `AnyFullScreenCoverStyle`, `AnyPopoverStyle`, `AnyPaletteStyle`,
  `AnyScrollViewStyle`, and `AnyLinkStyle`.
- Built-in styles are concrete values conforming to those protocols.
- `TabViewStyle` is a full-body container style. Styles receive routeable tab
  item configurations, a routeable overflow trigger, routeable overflow item
  configurations, the resolved style, and an active-content placeholder.
  Built-in tab styles are implemented through those same public hooks.
- New public enum-backed authoring `*Style` surfaces should not be added. Do not
  restore removed enum-backed style families as shims.

## Text editing

`TextEditor(text:)` and `TextEditor(text:selection:)` use a single protected
`TextEditorStyleConfiguration.editorContent` slot. `TextEditorSelection`
holds directed Character offsets with `TextEditorAffinity` at each endpoint.
`TextEditingKeymap` resolves exact chords to `TextEditingCommand`. The
`.textEditingKeymap`, `.textEditorOptions` and `.textEditingServices`
modifiers set subtree defaults. `.onTextEditorBoundary` handles plain
vertical movement out of the first or last row.

A `TextEditorReader` supplies `TextEditorActions` to a toolbar or help view.
It resolves commands against the latest live descendant editor. Layout
caches, undo patches, the composition transaction and host acknowledgements
stay package-only. See [Text editing](TEXT-EDITING.md) for defaults, a
composer example and migration notes, and [Terminal input](TERMINAL-INPUT.md)
for keyboard reporting and transport configuration.

## Geometry, pointer, and Canvas

Public naming keeps coordinate roles visible:

- `Cell*` names (`CellPoint`, `CellSize`, `CellRect`) for the integer
  terminal grid that layout, semantic bounds, and raster output use.
- `Point`, `Size`, `Rect`, and `Vector` for continuous cell-space geometry
  delivered to gestures, hover, `Canvas` drawing, and interpolation.
- `Pixel*` only for host/device-pixel provenance.

`PointerLocation`, `PointerInputCapabilities`, and `CellPixelMetrics` describe
input quality without changing the layout contract. Cell-only fallback is
always supported. `Canvas` is the public arbitrary-drawing escape hatch:
prefer value drawings conforming to `CanvasDrawing` for stable structural
equality. The closure-backed `Canvas { ... }` compares by identity.

`hoverEffect(_:isEnabled:)` adds visual feedback to a view without changing
its layout or activation. The default highlight uses reverse video. The lift
effect uses bold text. Pass a shared `HoverEffect(emphasis:)` for a custom
combination. The effect stays inactive until the host reports pointer motion
over the view. Use `onPointerHover` for callbacks with local coordinates.

`CellContent` holds a character (a space by default) and optional foreground
and background colors. Pass it to `CanvasContext.setCell(_:at:)` for a direct
write or to `TileStyle.Pattern(cells:)` for a repeating fill. `CellContent` is
a type alias for the existing `CanvasCell` struct.

Tile rows must be nonempty, rectangular, and use single-column characters.
Each unspecified channel inherits the corresponding tile paint, including a
gradient sampled across the shape. An explicit `.clear` overrides that paint.
Patterns with matching glyphs and matching override locations can animate
their colors when the tile-wide paints are interpolable.

## Cell effects

An author importing `SwiftTUIViews` can transform a mounted subtree’s cells with
`View.layerEffect(_:maxSampleOffset:isEnabled:)`. The trailing-closure overload
is `layerEffect(maxSampleOffset:isEnabled:_:)`. Both are canonical. The kernel
and its `CellEffectContext` operate in the mounted view’s integer cell space.

- `CellLayerShader` wraps a `CellLayerKernel` value or a `CellLayerShader.Function`.
  Kernel equality includes concrete type and configuration. Copies of a closure
  shader share its identity.
- `CellSampleOffset` bounds reads from the immutable `CellLayer`. Its
  `sample(at:)` returns a `CellSample`, and `glyph(occupying:)` looks up the
  complete glyph from any readable column of its span.
- `CellGlyph` carries a character, width, `CellPaint`, decorations, emphasis
  and link. Each ink or paper `CellChannel` can be default, explicit or indexed.
- `CellDrawingRegion` selects the permitted output through
  `CellLayerShader.drawing(in:)`. The default is the subject’s bounds.
- `CellColorKernel` and `CellColorShader` power `View.colorEffect`. A color
  program changes paint for each covered lead, including a painted space.
- `CellDistortionKernel` and `CellDistortionShader` power `View.distortionEffect`.
  A mapping returns a source position for each output column, or `nil` for an
  open column. Its shader also supports `drawing(in:)`. Both modifiers accept
  a named shader or trailing closure and an enable switch.
- `ResolvedTextStyle.foregroundPaletteIndex` and `backgroundPaletteIndex` expose
  the terminal palette tokens alongside the resolved colors. Replacing a
  resolved color clears that channel's token.

A `CellLayerShader.compositing` program receives immutable source and backdrop
layers and returns a `CellCompositeResult`. A `CellLayerShader.region` program
receives the source and an ordered, value-semantic `CellEffectBuffer`.
Applications can supply a `CellCompositingKernel`, a `CellRegionKernel`, or
the corresponding `CompositingFunction` or `RegionFunction` closure.
`View.backdropEffect(_:in:maxSampleOffset:isEnabled:)` writes into a designated
lower region before the subject paints. These forms are supported public API.

`CellPreparedLayerKernel` and `CellPreparationContext` support mutable state
owned by a mounted layer effect. Preparation returns one reusable shader per
logical sample. `placementEffect` receives a `CellPlacementContext` with the
previous and current frames in a shared parent and the transaction's progress.
The stroke-style `border` accepts an isolated layer shader for its drawn stroke.
These are supported public CPU rendering contracts.

## Commands, drops and presentation

Declare keyboard commands on a scene. A view can publish an action with
`.focusedValue` for its focus path or `.focusedSceneValue` for the active scene,
including periods with no focused control. The focused value takes precedence.
A modal presentation has its own active context.

```swift
WindowGroup { Workspace() }
  .keyCommands { values in
    if let save = values.saveDocument {
      KeyCommand("Save", key: .character("s"), modifiers: .ctrl, action: save)
    }
  }
```

The app publishes its save action through a custom property on `FocusedValues`.
A reusable
`KeyCommands` type can read `@FocusedValue` in its `body`. The builder preserves
declaration order across groups, conditions and loops. Duplicate shortcuts
produce a diagnostic. The first declaration wins, even when disabled. Omit
the command to release the shortcut. Bare function keys are supported.

- Apply `.dropDestination` to any view. A located drop uses placed bounds
  and can fall through to enclosing destinations. A path paste tries the
  focused ancestry, then a single unambiguous destination chain. A refusal
  leaves ordinary paste available.
- Add `.paletteCommand` to any view. The nearest `.paletteSheet` collects
  commands even while it is closed. Use `.paletteStyle` outside the sheet.
  `PaletteStyleConfiguration` supplies opaque command identities, public
  pointer routes, guarded activation and coordinated dismissal.
- Wrap content in `ToolbarView { … }` to collect `.toolbarItem` contributions.
  Apply `.toolbarStyle` to the host. Neither toolbar nor palette creates a
  focus group. Use `.focusScope()` to group stops and
  `.focusScope(containment: .sealed)` to suppress all stops in a subtree.
- Boolean and optional-item presentation state is owned by
  the presenter. `onDismiss` observes committed teardown after the entry has
  left the rendered tree.
- `EnvironmentValues.dismiss` (`DismissAction`) and `EnvironmentValues.isPresented`.
  Content reads them to close the presentation that shows it: the action writes
  the `isPresented` or `item` binding of a sheet, a cover, a popover or a toast,
  and pops a navigation destination. Content of an alert, a dialog or a menu, and
  the root of a `NavigationStack`, read the values of the presentation around
  them. Both values are read-only, and an app cannot make a `DismissAction`.

## Products

The [public module map](PUBLIC_MODULE_MAP.md) lists the available products and supported imports.

### `SwiftTUI`

`SwiftTUI` stays the batteries-included convenience product: it re-exports the
combined terminal/WebHost CLI surface and `SwiftTUIAnimatedImage`, and an
ordinary app writes only `import SwiftTUI`. `SwiftTUIRuntime` stays the
platform-neutral runtime import for host products and custom launchers.
`SwiftTUICore` is target-level pipeline infrastructure, re-exported through
`SwiftTUIRuntime` rather than published as its own product. Public host code
uses `RenderResult`, `RasterSurface`, `SemanticSnapshot`, and
`SemanticFrame`. Resolved/measured/placed/draw/commit phase IR stays
package-only.

### Entry points

An app that imports `SwiftTUI` gets its entry point from `@main`. An app on one
host product calls that product's runner.

`App` is the `SwiftTUIRuntime` protocol under every import. `SwiftTUI` is the
only module that declares an `App.main()`:

- `struct MyApp: App` declares no command line of its own. Its launch reads the
  `SwiftTUIOptions` flags and the runner's verbs: `run`, `instances`, `scenes`
  and `attach`. Framework options can come before or after a verb, as in
  `myapp --no-color instances` and `myapp --instance dev --no-color`.
- `struct MyApp: App, SwiftTUICommand` declares arguments or subcommands, and
  answers `completions`. It stores `@OptionGroup var swiftTUIOptions`. The launch
  parses the command line into the app and calls its `run()`, which `SwiftTUI`
  also supplies.

The file that holds `@main` imports `SwiftTUI`. On an app that imports only
`SwiftTUIRuntime` or one host product, the compiler reports that the type "must
provide a main static function".

An app that stores an `@Option` and does not conform to `SwiftTUICommand` still
compiles. In a debug build its launch stops and names the conformance to add.

| Product | The app's `main()` calls |
| --- | --- |
| `SwiftTUICLI` | `TerminalRunner.run(_:)` |
| `SwiftTUIWebHostCLI` | `SwiftTUILauncher.installWebHost()`, then `SwiftTUILauncher.run(_:)` |
| `SwiftTUIWASI` | `WASIRunner.run(_:)` |

On `SwiftTUICLI` or `SwiftTUIWebHostCLI` alone, an app with arguments can
implement `run()` instead and call the runner there.
An app with a `main()` of its own calls the same functions with `await`. The
runner and the launcher read the environment as the generated `main()` does. They
print an error that the launch throws, and the process ends with exit code 1, or
with 64 for a wrong command line. `WASIRunner.run(_:)` throws the error instead.
`Scripts/check_entry_point_consumers.sh` builds an app for each of these cases
from outside the package.

### `SwiftTUIProfiling`

`SwiftTUIProfiling` is the optional, opt-in profiling product. Nothing in the
default graph depends on it, and it is zero-cost until activated. Its canonical
public surface is the activation entry point and the reusable CPU sampler:

- `ProfilingScene` and the `Scene.profiling(_:)` modifier — env-gated activation
  via `SWIFTTUI_PROFILE`, or an explicit `ProfileConfig`.
- `ProfileConfig` (with `Signal` and `SinkDescriptor`) — the programmatic
  selection of signals and sinks.
- `ProfileActivation` — owns the live session. Call `finish()` at shutdown to
  flush buffered sinks.
- The CPU sampler family — `CPUSampler`, `CPUSample`, `CPUSampleCollector`,
  `ProcessCPUReading`, `CPUSamplerError`.

The record/derivation/TSV types it consumes stay in `SwiftTUIRuntime` (they are
also used by `SwiftTUIWASIHostWireBridge` and the runners), so the runtime never depends
on the product. The sink and record-envelope types are package-internal for now.
The environment grammar builds them.

### Platform integration products

See [Hosts and Platforms](HOSTS-AND-PLATFORMS.md) for the packaging boundaries.
This package ships the `SwiftTUICLI`, `SwiftTUIWASI`, `SwiftTUIWebHost` and
`SwiftTUIWebHostCLI` runners.
Embedding primitives remain in `SwiftTUIPTYPrimitives`. Terminal views ship from
[`swift-tui-terminal-view`](https://github.com/SwiftTUI/swift-tui-terminal-view). Showcase and
example targets never become products.

## Testing on the run loop

`RunLoopTestHarness` in the `SwiftTUITestSupport` product is ratified Testing
SPI (`@_spi(Testing) import SwiftTUITestSupport`). It builds a view on the
real run loop with a virtual frame clock, so a test in another package steps
an animation or a transition frame by frame, sends keys, mouse events, pastes
and resizes through the run loop's input dispatch, and reads each presented
`RasterSurface`. Nothing sleeps.

The default initializer uses normal motion independently of the process
environment. Use `init(size:motion:content:)` with `.reduced` to exercise
reduced motion on the same virtual clock.

The harness is the whole seam. `RunLoop`'s frame clock, its package
initializer and its frame drivers stay package-only, and the harness exposes
no animation controller, scheduler or registry: a test reads frames, the
virtual instant and the next armed frame, and nothing below them. It drives
the synchronous frame path only. The asynchronous render modes, `.task`
work, exit handling and views that read the wall clock are outside it.
`Scripts/check_transition_consumer.sh` runs tests that use it from an
external package.

## Removed From The Public Surface

The `SwiftTUITerminalWorkspace` product (the tabbed/split-pane workspace layer
above `TerminalView`) moved out of the framework and now lives in the
[`terminal-workspace` example](https://github.com/SwiftTUI/swift-tui-examples/tree/main/terminal-workspace)
in `swift-tui-examples`. `SwiftTUITerminalView` from the separate `swift-tui-terminal-view` package
is the public terminal-embedding surface.

These migration-era APIs are no longer public:

- `ViewNode`, `AnyViewNode`, `Leaf`, and `AnyView.init(erasing:)`.
- `Package` and its factory helpers, `NoOpRoot`, `Renderer<Root>`, and
  `StateViewBuilder`.
- Concrete wrapper-view types such as `IDView`, `PaddingView`, `FrameView`,
  `OverlayView`, `BackgroundView`, and `TagValueView`.
- Runtime registry and replay types — `ActionRegistry`,
  `KeyHandlerRegistry`, `LifecycleRegistry`, `TaskRegistry`,
  `TaskRegistration`, `LifecycleHandlerSnapshot`, and `LocalKeyEvent`.
- The global hotkey seam — `HotkeyRegistry`, `HotkeyBinding`, and the
  keyboard-help compatibility APIs. Global, always-on key bindings are now bound
  through scene keyboard commands. This removal does **not** include the
  focused-key `View.onKeyPress(_:perform:)` modifier, which is a separate,
  canonical API and remains part of the public surface.
- The old public styling shims — `EnvironmentValues.theme` and the string-based
  `foregroundStyle`/`backgroundStyle`/`borderStyle` helpers.
- Render-pipeline implementation IR — `Resolver`, `ResolvedNode`,
  `MeasuredNode`, `PlacedNode`, `DrawNode`, `FrameArtifacts`, `CommitEffects`,
  `CommitEffectsBuilder`, `LayoutEngine`, `SemanticExtractor`, `DrawExtractor`,
  `Rasterizer`, `ArtifactTextPrinter`, and `FrameDropEligibility`. The public
  one-shot renderer result is `RenderResult`. Public diagnostics use
  `FrameDropBlocker` for completed-frame drop blocker vocabulary.

## Package-Only Transitional Seams

These symbols still exist for internal reuse and narrow compatibility. They are
not part of the public API story and must not shape app authoring:

- `PrimitiveView` and `ResolvableView` — internal lowering protocols.
- Render phase products and engines — package-only implementation detail behind
  `DefaultRenderer` and `RunLoop`.
- The local runtime registries and lifecycle replay helpers used by `RunLoop`.
- `PrimitiveViewModifier`, `ContextEditingPrimitiveViewModifier` and
  `ModifierResolveInputs` — primitive modifier-lowering hooks.

## Adding public API: checklist

Before making a symbol public, ask:

1. Can the feature be expressed on the canonical SwiftUI-shaped surface
   instead?
2. Does it help new app code, or only package-local migration and tests?
3. Will the README and architecture docs still read as one coherent story?
4. Can it live behind an internal or test-support seam?
5. Is it a real product surface or showcase code that must stay target-only?
   Do not export example apps or showcase targets as package products.
   Experimental or showcase targets follow the same rule: they can remain for
   demos and tests without becoming products.

If the answer points toward internal compatibility rather than product
direction, keep the symbol non-public. When a new public symbol does
land, classify it here before it becomes a default example elsewhere.

## Accessibility preferences

`AccessibilityPreferences` is the shared optional-override value; absence
inherits host detection, while explicit false and standard remain choices.
`RuntimeConfiguration.accessibilityPreferences` and its builder method set
session overrides. The macOS terminal runner observes the local desktop's display
preferences for interactive terminals. Hosts that construct a standalone
`SwiftTUIRuntime.POSIXTerminalHost` can supply preferences through the runtime
configuration. The environment exposes the aggregate and individual
motion, color-differentiation, transparency and palette choices. Custom styles
receive the aggregate through `StyleEnvironmentSnapshot.accessibilityPreferences`.
`TerminalRenderStyle.accessibilityPreferences` combines the host's legacy
motion field and additive preference fields; old initializers remain available.

Read `EnvironmentValues.accessibilityReduceMotion` to adapt a view. This key
is read-only. For a local override, set `\.accessibilityPreferences.reduceMotion`
to preserve the other choices. Stable output suppresses built-in motion
independently of the value that views read.
