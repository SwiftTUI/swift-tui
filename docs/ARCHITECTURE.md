# Architecture

This internal document describes the SwiftTUI modules, products, dependency
graph, source layout, and layout model. For execution-environment notes, see
[HOSTS-AND-PLATFORMS.md](HOSTS-AND-PLATFORMS.md).

## The big picture

```mermaid
flowchart LR
    author["Authored views<br/><code>struct App: View</code>"]
    views["SwiftTUIViews<br/>authoring surface"]
    core["SwiftTUICore<br/>pipeline + data model"]
    runtime["SwiftTUIRuntime<br/>run loop + hosting"]
    host["Host"]

    author --> views
    views --> core
    runtime --> core
    runtime --> views
    runtime --> host
```

An author writes `View` values. `SwiftTUIViews` defines that authoring surface.
`SwiftTUICore` is the engine: geometry, the frame pipeline, and the data model
each pipeline phase produces. `SwiftTUIRuntime` owns the run loop, drives the
pipeline, and connects it to a host. A host turns a finished frame into pixels
or terminal bytes.

## Modules and the dependency graph

`SwiftTUIRuntime/Accessibility/TerminalReader*` owns terminal semantic review,
bounded immutable history, line commands and grapheme-based editing. The CLI
wraps each scene's terminal resources in this presenter; its scene hub routes
review commands into the existing scene input stream. `SharedSceneHost`
delivers committed semantic frames to both reader and browser. The run loop
correlates terminal action responses independently from browser responses.
`POSIXTerminalHost` retains normal scrollback in reader mode and restores its
saved terminal settings on mode changes and exit.

Widget metadata uses the immutable `AccessibilityProperties` payload in
`SwiftTUIGraph/Semantics/`. Metadata merging preserves unspecified fields; Core
extracts it into the committed `AccessibilityNode`, and Runtime carries it in
the shared WASI/WebSocket wire model. Browser hosts map the optional object to
ARIA and authored text structure. The runtime enforces read-only assistive
actions against that committed snapshot.

The browser and terminal reader share the `AccessibilityTextInput` selection
in `SwiftTUIGraph/Semantics/`. `SwiftTUICore/Content/AccessibilityTextInputLayout.swift`
converts the anchor and head from source grapheme offsets to UTF-16 code units.
The semantic pass uses the same placed rows as painting to find the visible
source range, selection rectangles and directed endpoint cells. The unclipped
head position drives scroll reveal. The screen reader announces a field or
editor through its named control. The protected display leaf contributes no
second text node. `SecureField` omits the source and selection, and lays out
only its masked projection.

Collection-binding `ForEach` lookup lives in
`SwiftTUIViews/Collections/ForEachBinding.swift`. Rows share an ID-to-indices
map certified by a stored-value token from `Binding`. `State` exposes the
token of its exact graph slot, retained owner value, or seed.
`SwiftTUIGraph/Resolve/StateSlot.swift` owns `StateValueIdentity`: a fresh token
on every store, copied with checkpoint values so restored and discarded
branches cannot alias. Tokens certify value replacement only. Lookup reuse
requires a standard value-semantic array and an inline stored POD or String ID;
other ID storage, arbitrary sources and externally dependent projections scan
current data. Reads still
go through the source binding so state dependencies remain reader-attributed.

Lazy-stack composition lives in
`SwiftTUIViews/Collections/CompositionalIndexedChildSource.swift`. Eager and
indexed consumers share the builder structural traversal; each ForEach retains
its own identity/occurrence scope and current producer. The graph's grouped
`IndexedChildSourceSnapshot` keeps logical elements separate from rendered
fragments during worker conversion. Core windowed measurement schedules fragment
runs on its work stack and records exact fragment allocations separately from
dense logical-element estimates. The scroll placement applies anchor corrections;
`ScrollPositionRegistry` synchronizes bindings only for committed geometry.

A `List` and a `Table` resolve their content with
`ResolveContext.collectsRowSources` on. A `ForEach` or an outline in it then
resolves to one `rowSource` node that holds the source of its rows, and the
other views resolve as static rows. `SwiftTUIViews/Collections/CollectionRows.swift`
joins both kinds in content order. Lazy stacks use the same mechanism for
a modified `ForEach`. An `.id` scopes the source, and each row receives
its transition, padding or frame when the container realizes it. This also
works when a custom modifier pads or frames its content. When the number
of views per element varies, the collection resolves every element to
count its rows and reports `collection.varyingRowCount` at 256 elements
or more.

The `@State` of a lazy container's row survives while the row is out of the
window. `SwiftTUIGraph/Resolve/DormantRowStates.swift` holds the state slots of
such rows on the container's node, by the `ForEach` and the element that made
the row. A row gets its slots back when the container realizes it again, and
loses them when its element leaves the data. Tasks, handlers and focus are not
kept: they follow the window.

In a windowed `List`, the headers, the footers and the breaks of sections are
items of the layout as rows are. `SwiftTUIPrimitives/Draw/ListSectionItems.swift`
maps between the two numberings: measurement and placement count items, and
selection, navigation and scroll anchors count rows.

`SwiftTUIGraph/Semantics/CollectionScrollGeometry.swift` describes collection row
extents in display lines. Core publishes measured rows and the usable viewport
together in `CollectionScrollLayout`; collection input handlers consume that
geometry through `ScrollPositionRegistry`. Indexed collections retain
sparse measurements and estimate unrealized rows without evaluating the dataset.
A `List` and a `Table` take the size that their parent proposes and have no ideal
size, so a measurement without a height realizes no row. Hosted collection
measurement hints and list/table layout use the same sparse row extents as input
handlers; separator fitting remains a layout policy.
Focus reconciliation matches a collection region's authored item and owner
before its positional route, preserving the entity across row membership changes.
Selection navigation keeps logical order separate from interaction admission;
indexed lists evaluate only a candidate row's enablement on input. List and Table
payloads carry multi-selection membership independently of the active row.
Structural reconciliation preserves owners anywhere in the arriving subtree,
including authored controls reparented below new presentation wrappers.
Eager hosted tables retain measured row heights in their allocation snapshot.
Placement, border layout, and navigation use those heights together; flattened
payload-only tables retain their single-line representation.
The primitive `CollectionScrollAnchor` distinguishes a requested row from the
start and end, which can include section headers and footers. End and explicit
cell positions use the same clipped cell window; row navigation canonicalizes
requests that reach the end so resizing retains edge intent. Programmatic targets
receive one correction after their requested window is measured, only while
the requested anchor remains current.
Scroll registrations and their replay records belong to the graph node for the
scroll route, including when deferred resolution finishes under a child's ambient
node.
When a viewport resize or measured row-height change removes a focused collection
row from the visible window, the runtime prepares its reveal before replacing
focus regions. Recovery validates the authored item behind a positional list row,
so appending or removing trailing rows does not suppress recovery or reveal a
replacement item. Tables carry their active item with container focus and recover
it only when it was previously visible. Keyboard table reveals receive one measured
window correction, including changes in overflow-indicator capacity. These paths
use the existing single eager focus-sync rerender and yield to explicit focus or
scroll requests.
Ordinary scroll views preserve a previously visible focused target through viewport
and content geometry changes using the same bounded focus-sync rerender. Lazy row
allocation targets distinguish an unrealized surviving row from an arbitrary
placed ancestor; recovery never makes all offscreen rows focus targets. The scroll
registry retains synchronized offsets, binding source tokens and pending command
intent so deliberate scroll input takes precedence over recovery for unchanged focus. Nested reveal
follows the existing scroll-target containment links through enclosing viewports.
Placed target rectangles retain the offset from their geometry publication, separately
from the offset after focus synchronization. Subsequent target commands translate
from that placement offset, including when an elided frame retains the geometry.

`SwiftTUI/swift-tui` is one SwiftPM package. Browser TypeScript source,
examples, and the public website can live in sibling organization repositories.
The public Swift products below live in this package. The engine
is a layered stack of targets
(`SwiftTUIPrimitives` → `SwiftTUIGraph` → `SwiftTUICore` → `SwiftTUIViews` →
`SwiftTUIRuntime`). `SwiftTUIViews` and `SwiftTUIRuntime` are also published
library products; convenience and host products build on those layers. The
generated [product and module map](PUBLIC_MODULE_MAP.md) records product roots,
supported direct imports, declaration ownership, and conditional re-export paths.

In this diagram an arrow points from a target to a target that it depends on.
`Package.swift` has the complete list of dependencies.

```mermaid
flowchart TD
    subgraph engine["Core targets"]
        SwiftTUIRuntime --> SwiftTUIViews
        SwiftTUIViews --> SwiftTUICore
        SwiftTUICore --> SwiftTUIGraph
        SwiftTUIGraph --> SwiftTUIPrimitives
    end

    SwiftTUIArguments --> SwiftTUIRuntime
    SwiftTUITerminalCLI --> SwiftTUIArguments
    SwiftTUITerminalCLI["SwiftTUITerminalCLI<br/>(portable launch)"] --> SwiftTUIRuntime
    SwiftTUITerminalCLI -.->|POSIX only| SwiftTUICLIAttach
    SwiftTUICLIAttach["SwiftTUICLIAttach<br/>(POSIX-only: PTY + sockets)"] --> SwiftTUIPlatformIO
    SwiftTUICLIAttach --> SwiftTUIPrimitives
    SwiftTUICLIAttach --> SwiftTUIPTYPrimitives
    SwiftTUIPlatformIO["SwiftTUIPlatformIO<br/>(syscall facade)"]
    SwiftTUIPrimitives --> SwiftTUIPlatformIO
    SwiftTUIRuntime --> SwiftTUIPlatformIO
    SwiftTUICLI["SwiftTUICLI<br/>(compatibility facade)"] --> SwiftTUITerminalCLI
    SwiftTUICLI -.->|POSIX only| SwiftTUICLIAttach
    SwiftTUI["SwiftTUI<br/>(convenience re-export)"]
    SwiftTUI --> SwiftTUIWebHostCLI
    SwiftTUI --> SwiftTUIAnimatedImage

    SwiftTUIWASIHostWireBridge --> SwiftTUIRuntime
    SwiftTUIWASI --> SwiftTUIWASIHostWireBridge
    SwiftTUIWebHost --> SwiftTUIWASIHostWireBridge
    SwiftTUIWebHostCLI --> SwiftTUIWebHost
    SwiftTUIWebHostCLI --> SwiftTUITerminalCLI
    SwiftTUIWebHostCLI --> SwiftTUIArguments
    SwiftTUIAnimatedImage --> SwiftTUIViews
    SwiftTUIProfiling["SwiftTUIProfiling<br/>(optional, opt-in)"] --> SwiftTUIRuntime
```

### Core targets

The engine uses five targets with compiler-enforced boundaries. These
boundaries separate the reconciliation engine from the render machinery in an
AttributeGraph-shaped design. `SwiftTUIViews` and `SwiftTUIRuntime` are published
products and supported direct imports. `SwiftTUIPrimitives`, `SwiftTUIGraph`,
and `SwiftTUICore` are non-product targets. Consumers reach their public
vocabulary through re-exports (`@_exported`) from the supported product imports;
the owning module remains unchanged.

- **`SwiftTUIPrimitives`** — the leaf vocabulary. It contains the
  `Equatable`/`Sendable` value types that the other layers share, and the
  arithmetic on them. It has no engine, and no phase of the pipeline runs
  here. The value types include geometry
  (cells/points/rects, `Identity`/`StructuralPath`/`EntityIdentity`), style and
  color-science values, and draw/layout metadata (`DrawPayload` and its payload
  cluster, `LayoutBehavior`, `LayoutMetadata`). They also include pointer and
  semantic values and the `Animatable` math stack. Some of its types do more
  than hold a value. `ClippedRaster` draws lines and ellipses into a sample
  buffer, a `CanvasContext` records what an authored drawing draws, and a
  `CellPreparationRun` keeps the state of one cell effect behind a lock. The
  diagnostics support has process-wide state, such as `DebugLogRouter` and
  `MemoryMetricRegistry`. The target does not use
  Foundation. `DebugLogRouter` calls the C library directly; on Darwin it
  writes through the `SwiftTUIPlatformIO` syscall facade. The other dependency
  is `SwiftTUIVendorFigletEmbeddedFonts` for the figlet payload value.
  It builds without the graph, render, view, or runtime targets.
- **`SwiftTUIGraph`** — the reconciliation engine (the AttributeGraph analog).
  Debug builds also maintain `Resolve/BodyChangeTracker.swift`: bounded,
  node-scoped body provenance with independent checkpoint history.
  It observes state/environment/observation invalidations without changing
  production dependencies. Synchronous getter scopes cannot escape into tasks;
  diagnostic attempt IDs never rewind when a frame is discarded. The inert
  record vocabulary lives in `SwiftTUIPrimitives/Support/BodyChangeRecord.swift`.
  A view with a body adds no node: its body runs on the node that resolves
  it. The tracker therefore also lists the body types each node evaluates, and
  `NodeBodiesTrace` in the same file writes that list to `node-bodies.log` in
  the debug bundle when it is first known and when it changes.
  It owns the retained `ViewGraph`/`ViewNode`/`ResolvedNode` graph, state slots,
  dependency tracking, invalidation planning, dirty-evaluation planning, reuse
  gates, checkpoints, entity routing, and lifecycle planning. It also owns the
  identity-keyed runtime registries, frame scheduler, and animation *intent*
  types. It performs
  no layout/draw/raster/commit work. It stores render values opaquely and hands
  erased evaluator thunks up to the Views driver. Depends on `SwiftTUIPrimitives`
  **only**. A successful `swift build --target SwiftTUIGraph` proves that graph
  code does not name a render type. It does not use Foundation.
  `Resolve/ComparisonWork.swift` owns optional retained-comparison tallies;
  the comparison walkers select a counting or non-counting specialization.
  `Pipeline/FramePacing.swift` defines the optional merge-pressure readiness
  policy. The scheduler counts fresh coalesced invalidations, excluding cancelled
  intent replay, and folds committed consume-to-acknowledgment cost under its
  existing lock. `SWIFTTUI_MERGE_PRESSURE_PACING=1` delays only pure invalidation
  wakes by half the EWMA, capped at 50 ms, during the second after observed
  pressure. Other causes and eligible due deadlines bypass it. Readiness and
  wake-time queries share the gate; it creates no deadline intent. The gate
  defaults off. Profiling still collects the cost when disabled; unprofiled,
  disabled runs pay no extra frame-clock read. Samples retain the consume-time
  snapshot in `scheduledFrame`, and TSV exports `merged_invalidations`,
  `pace_ewma`/`pace_gap` (milliseconds), and `pace_engaged` (whether the frame
  was held by the gate). Async cost includes suspension, so it is a latency
  signal rather than a direct measure of the session's CPU occupancy.
- **`SwiftTUICore`** — the render engine. Consumes the graph's immutable
  `ResolvedNode` snapshots. It runs measure, place, the semantic and draw
  extractors, the rasterizer, and the commit effects builder. It also runs the text/image
  content engine, style *resolution*, focus tracking, and frame-drop/elision
  policy. The one sanctioned back-edge from render to graph is the
  layout-dependent-content realization callback (the GeometryReader analog).
  Depends on `SwiftTUIGraph` + `SwiftTUIPrimitives` and `@_exported`-imports both
  so its public vocabulary reaches supported product imports. Direct external
  `import SwiftTUICore` is not a supported product contract. Foundation-free.
  `Measure/RetainedValidationWork.swift` combines Graph's comparison tallies
  with Core's measured-product checks and identity/metadata restamping work.
  `LayoutPassContext` owns the optional accumulator; runtime diagnostics and
  profiling consume its snapshot without a dependency from Graph to Core.
- **`SwiftTUIViews`** — the authoring surface. The `View` protocol, view
  builders, containers, controls, layout, state, focus, gestures, modifiers,
  and shapes. `View` is body-only and nonisolated: a view runs on the
  isolation of its session. Its
  conformers — like those of `ViewModifier`, the style protocols, and
  `DynamicProperty` — are value types: each protocol carries a defaulted
  witness whose `Self: AnyObject` overload is unavailable, so a class
  conformance fails to compile (plan 2026-08-29-001). Lowering to
  primitives is package-internal. Dynamic-property access is bound at capture
  time: a pass at the body-evaluation seams (`lowerOrEvaluateBody`'s two
  branches, plus the composed-modifier and style-body forwarding seams)
  writes owner or service routes into the exact container copy the body
  consumes. State keeps its same-graph identity refresh adapter; focus and
  gesture locations use exact lifetimes and re-resolve graph storage on access.
  A container's own wrappers bind to the node it evaluates on, also when its
  body runs under an enclosing owner's scope (a style body, an authored label
  or content slot, an availability-gated payload).
  Focused-value readers consult their declaring graph's live provider, with a
  captured snapshot fallback. Environment readers distinguish evaluation,
  explicit handler invocation, and declaration snapshots. The task-local
  invocation scope restores across nested and async dispatch; nested resolver
  work establishes evaluation again. Binding and Bindable keep explicit sources.
  Updates and reuse certificates remain separate from capture preparation;
  stored evaluators and memo comparisons retain authored inputs.
- **`SwiftTUIRuntime`** — the run loop, the renderer, scenes (`App`, `Scene`,
  `WindowGroup`), terminal hosting, and the host-frame contracts.

The graph and render layers also carry sampled reconciliation soundness probes.
Their canonical invariant, enforcement, sampling, and test-owner inventory is
the [soundness oracle map](SOUNDNESS-ORACLES.md). The repository policy phase
makes sure that every source recorder, trace kind, and counter remains
represented.

### Published library products

- **`SwiftTUI`** — the batteries-included convenience product. It re-exports
  the combined terminal/WebHost CLI surface and `SwiftTUIAnimatedImage`. An
  ordinary app writes only `import SwiftTUI`. It gets `App.main()`, standard
  flags, `--web` localhost launch, and animated GIF/image support. No other
  product declares an entry point. See
  [Entry points](PUBLIC-API.md#entry-points).
- **`SwiftTUIRuntime`**, **`SwiftTUIViews`** — usable directly by hosts and
  custom launchers that do not want the convenience product.
- **`SwiftTUICharts`** (external) — `LineChart`, `CalendarHeatmap`,
  `Sparkline`, and related dashboard views now ship from the peer repository
  [`SwiftTUI/swift-tui-charts`](https://github.com/SwiftTUI/swift-tui-charts),
  composed on the public `SwiftTUIViews` surface.
- **`SwiftTUIAnimatedImage`** — finite, pre-composed animated-image playback and
  GIF import/export. It is available as a standalone product for narrow
  compositions and is included by the `SwiftTUI` convenience product.
- **`SwiftTUIProfiling`** — optional, opt-in profiling and diagnostics. It adds a
  `.profiling()` scene modifier (env-gated via `SWIFTTUI_PROFILE`). This modifier
  carries three independently selectable signals: per-frame timing, memory
  occupancy, and CPU/RSS. It routes them to TSV, JSONL, or summary sinks. Nothing
  in the default graph
  depends on it. Activation is zero-cost until requested. It builds on the
  runtime's neutral emit contract (`FrameDiagnosticSink` / `RuntimeFrameSample`)
  and the occupancy registry `MemoryMetricRegistry` of `SwiftTUIPrimitives`, so
  the runtime never depends on the product. The `SwiftTUI` convenience import
  does not include it.

### Platform, host, and embedding products

The CLI attach subsystem's `SocketLineFraming` owns one-request-per-connection
LF framing, UTF-8 validation, byte limits, and nonblocking asynchronous server
I/O. The discovery server owns its connection tasks and cancels and joins them
before shutdown returns. `PlatformPOSIX.sceneSocketAddress` refuses paths that
cannot fit exactly in `sockaddr_un` (including embedded NUL).

On POSIX, SIGINT, SIGTERM, SIGHUP and SIGQUIT request orderly CLI shutdown.
For fatal signals the primary terminal host publishes its current reset bytes
to the CLI's `SwiftTUITerminalCrashSupport` C target. The signal handler uses
those bytes and the saved input flags and termios. The attach client also
restores its local terminal when interrupted. On Windows an unhandled exception
or CRT abort restores the shared console modes and code pages.

The **root package** (`Package.swift`) owns the launchers. The `Platforms/`
directory holds their sources and contains no nested Swift packages.

- **In-package integrations** — `SwiftTUITerminalCLI` (`TerminalRunner`, the
  portable launch half) with `SwiftTUICLIAttach` (the POSIX-only attach
  subsystem: PTYs, Unix sockets, instance discovery) behind a
  platform-conditional edge, re-exported together by the `SwiftTUICLI`
  compatibility facade over the `SwiftTUIPlatformIO` syscall facade and
  framework-owned `TerminalSignal` value. The vendored signal implementation
  depends on this leaf value; its `UnixSignal` spelling is a compatibility
  alias, so existing typed signal arrays still work with `SignalReader`;
  `SwiftTUIWASI` (`WASIRunner`), `SwiftTUIWebHost` (`WebHostRunner`),
  `SwiftTUIWebHostCLI` (`SwiftTUILauncher.installWebHost()`), and
  `SwiftTUIArguments` (argument parsing and `RuntimeConfiguration` flags).
  `SwiftTUITerminalCLI`, `SwiftTUICLIAttach`, and `SwiftTUIPlatformIO` are
  non-product support targets. External packages select `SwiftTUICLI` or another
  published host product and use the surface it exposes; those support target
  names are not supported direct imports. On Darwin, package-internal
  `SwiftTUIPlatformIO/DarwinOutput.swift` coordinates borrowed descriptor writes
  for runtime output and diagnostics. Socket sends suppress SIGPIPE per call.
  Socket, pipe, and terminal writes save and restore shared file status flags
  around one nonblocking syscall; pipes also scope their no-SIGPIPE policy.
  Readiness waits occur outside the lock. Owned scene descriptors retain their
  separate lifecycle policy. On Linux with Glibc or Musl,
  `SwiftTUIPlatformIO/POSIXReadinessSource.swift` waits with `poll` on a dedicated
  thread and delivers one callback at a time through a user-data dispatch source.
  Cancellation retires the poller before the owner may close or recycle its fd.
  This avoids the pinned Linux libdispatch's descriptor hang-up teardown race;
  Darwin retains native descriptor dispatch sources.
- **Terminal-program embedding** — `TerminalView`, session management, and
  the SwiftTerm-backed emulator ship from the separate
  [`swift-tui-terminal-view`](https://github.com/SwiftTUI/swift-tui-terminal-view)
  package as `SwiftTUITerminalView`. This framework retains
  `SwiftTUIPTYPrimitives` (PTY creation, child spawning, fd lifecycle, resize)
  and its conditional C shim dependency for POSIX CLI attach. The tabbed and
  split-pane workspace lives in the `terminal-workspace` example in
  `SwiftTUI/swift-tui-examples`.

`SwiftTUIWebHost` owns the embedded in-tree HTTP/WebSocket server
(`WebHostLoopbackServer` + `WebHostWebSocketWire`, no external networking
dependency) and the bundled browser resources. `SwiftTUIWebHostCLI` composes that host with the
terminal runner, and the `SwiftTUI` convenience product includes it by default.
Use `SwiftTUICLI` directly for a terminal-only graph.

`WebHostOutboundBudget` bounds the transport pump, acknowledged scene output,
and socket outbox. Socket completion propagates back to the pump, so a slow
reader cannot move its backlog into a downstream unbounded stream. See the
[outbound delivery policy](HOST-WIRE-CONTRACT.md#webhost-outbound-delivery-budget).
`WebHostIngressQueue` bounds socket, scene, and decoded input by records and
bytes. Decoded `InputAdmission` reservations remain attached to scoped events
through the runtime pump; coalescing retains one reservation for the surviving
event. Completed receive tasks retire by connection token. See the
[inbound delivery policy](HOST-WIRE-CONTRACT.md#webhost-inbound-delivery-budget).

## Source layout

Three directories of `SwiftTUIRuntime` divide the host code by what uses it.
`Terminal/` holds what only a terminal needs: escape sequences, capabilities,
raw mode, output planning and the terminal image protocols. `HostWire/` holds
the cross-host wire, and the resize and style messages that a host sends with
its input. `Host/` holds what a host without a terminal uses too: the host
roles, the geometry request, and the image repositories and blend compositor.

`SwiftTUIRuntime/Host/HostGeometry.swift` defines the atomic host layout
configuration and private session/revision stamp. WASI and WebSocket transports
capture them under their configuration lock; `RunLoop/` carries that capture
from acquisition to the present. `RunLoop+HostGeometry.swift` cancels
coordinate gestures and rejects pointers whose stamp does not match both the
current request and applied interaction map. The negotiated wire contract is
documented in [HOST-WIRE-CONTRACT.md](HOST-WIRE-CONTRACT.md).

`RunLoop/RunLoop.swift` owns an interactive session's setup and teardown.
`RunLoop+EventLoop.swift` holds the steps of the session's event loop: servicing
one wake, dispatching a drained batch of events, and finishing a programmatic
termination.

`SwiftTUIRuntime/HostWire/HostWireBudget.swift` owns shared producer grid and
record admission, bounded component collection, and the encoded-byte builder.
`HostWireFrameEncoder` applies it transactionally. WASI and WebHost apply
grid and record limits before wire-driven allocation.
The shipped limits and refusal behavior are in [HOST-WIRE-CONTRACT.md](HOST-WIRE-CONTRACT.md#allocation-budgets).

The passive composition families live beside their primitives in
`SwiftTUIViews/PrimitiveViews/`: `LabeledContainers.swift` captures authored slots,
and `LabelStyles.swift`, `LabeledContentStyles.swift`, and `GroupBoxStyles.swift`
own their public configurations, erasers, and built-in bodies. They resolve
through the shared `Resolution/StyleBoxing.swift` seam. Environment keys and
modifiers remain in `Environment/StyleEnvironment.swift` and
`Modifiers/StyleModifiers.swift`.
All 28 erasers use `ConcreteStyleBox` for storage and reuse comparison.
`Controls/PickerOption.swift` supplies the explicit text-and-tag metadata
declaration. `Collections/CollectionStyleValidation.swift` validates resolved
list, table, and outline styles before they reach layout and draw.
A control that registers many input handlers during resolve keeps them beside
its view file: `Collections/ListInteractions.swift`,
`Collections/TableInteractions.swift`, `Controls/PickerInteractions.swift` and
`TabViews/TabViewInteractions.swift`. Each defines one object per resolve pass.
The handlers that pass registers hold the object, so they act on the rows,
options or tags of the frame that registered them. The object also holds the
pass's `ResolveContext`, and so its registries, until the control next
resolves. That lifetime is load-bearing: a row-bound navigation destination
inside a tab loses its state across a tab round trip without it.
`Collections/HostedCollectionResolveSupport.swift` holds the resolve steps that
List and Table perform identically.
Body-producing families share its body resolver; styles with dynamic properties
use a prepared concrete working copy under the body's rebased authoring scope.
That scope names the enclosing control's owner for captured state and
registrations. State the style itself declares binds to the style body's own
node, so each styled control keeps its own copy.

Each framework environment key explicitly conforms to one of two markers. A
key with `UnattributedEnvironmentKey` may be read without a recorded reader,
so a change of its value denies reuse. Only keys qualified for tracked
resolve-time consumption adopt `ReaderAttributedEnvironmentKey` instead; the
classification cache tests the first marker instead of reflected module/type
names. External keys retain public reader attribution. The production-key
ownership test requires exactly one marker on each key; memo shadow and
dedicated boundary tests remain the certification evidence.

`Controls/ToggleStyles.swift`, `DisclosureGroupStyles.swift`, and
`ProgressViewStyles.swift` own their style families. The shared
`ControlStyleRow.swift` provides pure row composition across the bound-control,
value-control, and menu families. Toggle and disclosure primitives retain activation,
enablement guards, and semantic roles. `Input/TextEditorStyles.swift` surrounds
the editor's protected content. `TextEditor.swift` owns the binding, selection
and scroll position. The protected slot publishes the inner viewport after
padding and scroll tracks, the content bounds and the ancestor clip. A scroll
changes the transform used by the pointer, paint and accessibility passes.
Single-line text fields keep a clipped, caret-following viewport inside their
protected `fieldContent` slot, shared by plain, bordered, secure, and custom
styles. Editing, layout, and caret geometry use Unicode grapheme boundaries and
`Character.isNewline` for logical lines. Rich text attributes each whole grapheme
to the run containing its first scalar; a style seam cannot split a glyph.
Circular indeterminate progress composes the environment-styled `Spinner`.

`SwiftTUICore/Content/TextInputLayoutMap.swift` indexes the editable rows by
grapheme offset and affinity. Upstream keeps a shared wrap boundary on the
preceding row and downstream places it on the next row. Logical source ranges
retain hidden separators. The caret, wrap markers and selected separator cues
are paint operations and do not change the source or its measured line breaks.
`TextInputLayoutCache` keys geometry by the editor's revision, inner width,
wrapping, writing direction, tab stops and markers. A replacement reflows the
affected paragraphs, reusing other rows' clusters and adjusting their source,
UTF-16 and cell origins. A binding version certifies an unchanged source.
Unversioned bindings first check for shared string storage. Separately
allocated values require exact UTF-8 equality because a normalization change
can preserve Swift string equality while moving UTF-16 boundaries.

The caret at a full right edge shares the last cell without shifting the
insertion point. A selected newline uses the spare cell after a row, or
shares its final glyph when full. A wrapped row can reserve a marker cell
at either end of an oversized word. The source map excludes both markers
from selection. A tab advances to the next cell stop, four cells apart by
default. A wide grapheme in a one-cell viewport shows an ellipsis while
retaining its entire source range, even under horizontal scrolling.

The portable editor resolves directional levels per paragraph with
[Unicode Bidirectional Algorithm](https://www.unicode.org/reports/tr9/tr9-52.html)
data from Unicode 18.0.0. It reorders each wrapped row for the cell renderer
and keeps graphemes intact, so one logical selection can paint several spans
on a row. Hosts drawing these cells receive visual order. Native text controls
use the logical source and their own layout mapping. A terminal that reorders
cells independently, shapes cursive text or gives a glyph a different cell
width can display a different result.

Find and Replace use Unicode 18.0 default full case folding for
case-insensitive matches. They retain the original grapheme boundaries
when a single letter folds to multiple characters. Regenerate the bidi
and case-folding tables with `python3 Scripts/generate_editor_unicode.py`.
Append `--check --conformance` to verify the committed tables, run both
Unicode bidi test suites and check every scalar against
[the full case mappings](https://www.unicode.org/Public/18.0.0/ucd/CaseFolding.txt).
For offline checks, pass `--data DIR` with the six input files by basename.
See `Vendor/Unicode/LICENSE.txt`.

`Scripts/benchmark_text_input_layout.sh` measures the optimized layout on
200,000 ASCII characters in a 5,000-paragraph document, a single long token
and a single paragraph of prose. It checks reuse during 100,000 navigation
and hit-test queries, times typing, paste and resize, and reports the
change in live heap blocks and bytes on macOS.

By default, a change to a single paragraph reflows that paragraph. A
printable edit in a long ASCII paragraph can resume at a preceding wrap
whose first word is unchanged. If wrapping reaches the same word break
after the edit, the remaining rows can keep their glyphs. The cache checks
up to 16 following rows and 8 KiB of text for a matching break. For an
unbroken sequence of ASCII letters and digits the widths of all the full
rows are invariant. The cache updates the affected glyphs in those rows
and resumes the shared wrapping routine for the tail. Both optimizations
require a left-to-right paragraph.

Append `--runtime` to include an 80-by-24 focused `TextEditor` in
`RunLoopTestHarness`. This second set of timings includes event dispatch,
layout, semantics and synchronous rendering for each navigation or edit.
It compares small and large state-backed editors, including a bound
selection at the midpoint of the prose, and the unversioned binding path.

`Controls/SliderStyles.swift` and `StepperStyles.swift` own the value-control
style contracts and built-ins. Numeric normalization, formatting, and typed updates remain in
`ControlValueMath.swift`, the slider/stepper primitives, and
`AdjustableControlValueSupport.swift`. Integer normalization subtracts in an
exact wide integer before converting to a fraction. Decimal labels expand the
shortest finite representation without a fixed fractional precision or scaled
integer conversion. Slider styles expose the complete track slot: its endpoint
cell centers map to the bounds, and pressing the current quantized marker
preserves its value. Default progress labels derive from the current public
value and total on each resolve. The shared `Resolution/StyleRoute.swift`
wrapper forwards optional pointer capture to `Controls/PointerRouteView.swift`.

`Presentation/PaletteStyles.swift` defines data-only command configurations and
typed style erasure. `PaletteStyleHost.swift` owns activation routes beneath the
presented source lifetime; `DefaultPaletteRendering.swift` supplies the public
default's fuzzy filtering, identity-based selection, and twelve-row window.
The dropdown portal continues to own placement, focus, Escape, and dismissal.

`ScrollView/ScrollViewStyles.swift` supplies indicator and container appearance.
`ScrollViewLayout.swift` measures insets and optional reserved tracks; the inert
`ScrollIndicatorAppearance` metadata carries those choices into core placement,
semantics, and draw extraction. These phases share the content viewport, while
the scroll primitive retains offset bindings, indicator dragging, and host-gated
panning. `ScrollViewReader` evaluates its content during resolution after
configuring the scope's proxy. Constructing a candidate that the graph reuses
cannot publish an unconfigured proxy over the live one. Reserved tracks are outside the content clip; overlay indicators paint
after content. `Controls/LinkStyles.swift` supplies rich-text appearance to
`Link.swift`, which merges inherited text, the resolved link style, and label styling
before stamping link identity and destination. Existing link action and focus
routing consume that same payload.
Custom placement records the chosen viewport on its content child. Core
publication, drawing, and indicator hit testing consume that exact rectangle
instead of independently solving the indicator insets again. Overlay tracks
reserve their shared corner for the vertical indicator without shrinking the
scrollable content viewport.

`Controls/MenuStyles.swift` owns menu composition and its public trigger and
portal wrappers. `Menu.swift` owns activation and expansion on a dedicated child
node, so replacing a compact menu with inline content retires its expansion.
Captured menu content has a declaration-owned entity host, preserving state
and running tasks across inline/floating style changes.
`Presentation/ResolvedAnchoredSurfaceStyle.swift` supplies insets, bounds,
and paints to the shared presentation host. A finite viewport uses one scroll
content host and keeps short content intrinsic.

`PrimitiveViews/ControlGroupStyles.swift` composes horizontal, vertical, and compact
menu hosts. `Resolution/CapturedSubviewSequenceView.swift` expands authored
children separately while `CapturedSubviewRetention.swift` keeps their logical
identity under the declaring group. Graph's `Resolve/HostlessContentState.swift`
retains persistent slots, including authored reference values, for omitted
content. Runtime captures those slots before departure and publishes them only
with an accepted commit. Runtime registrations and presentation hosts depart
normally. Lazy tabs also retain authored model references, under the distinct
owned-state provenance. Retained archives project into detached
`ArchivedStateSlot` records at that boundary; framework persistent
slots retain the recursive value audit.

`TabViews/TabSelectionState.swift` owns tab selection, tag-qualified strip focus,
option churn and overflow slot operations. `TabDormancy.swift` owns archive
transitions, payload generations, locator intake and commit refreshes. Both
operate on the declaring graph node's slots, so checkpoints restore their state.
The archive registry and transient live-graph locator remain separate slots;
`TabView.swift` composes the active content and `TabViewInteractions.swift`
registers the input handlers. Both work through these collaborators.

TabView's control key handler requires the live focused target. Content
descendants retain their own editing and navigation handlers; they cannot
mutate an enclosing tab strip through key bubbling. Strip focus is distinct
from selection, persists across Tab traversal, and wraps with Left/Right.

Sequential focus visits every authored focus-section descendant. A
`FocusRegion` separately carries an optional `CompositeFocusOwner` for a
control's row targets. List extraction stamps that owner even inside an
authored section, so Tab can leave one List without skipping its sibling
controls. The node ID distinguishes live owner instances; detached snapshots
also carry the owner identity. This metadata participates in region equality.

`SwiftTUIGraph/HotReload/` owns package-internal cross-generation state currency.
`SnapshotCoding` encodes Codable slots into detached scalar/container values
without Foundation. `SnapshotCodingLimits` bounds the work for one value. A hot
reload uses `SnapshotCodingLimits.hotReload`, which bounds the nesting only
(128 levels): the values come from the running app, so a budget on their size
would reset ordinary state. The default limits of the codec also bound the
number of values (65,536) and the UTF-8 bytes of keys and strings (4 MiB).
Integer encodings preserve
64-bit and 128-bit boundaries; floating snapshots compare bit patterns.
Codable model references decode as new instances. Non-Codable values and
transient runtime slots carry explicit capture diagnostics. Framework dormant
containers project detached archives for immediate encoding; replay retains no
registry objects. Nested archive traversal is limited to 64 levels.

`HotReloadReplay` matches complete destination owner schemas before slot
initialization. Exact owners reserve their source records; one-component
wrapper fallbacks require uniqueness in both directions and never remove
entity or indexed-sibling components. Declaration-rank fallback requires
equal counts and type agreement within each discovered-property path.
Count/type changes conservatively reset that entire path group. Structural
matching cannot infer semantic changes to same-typed declarations.
Co-resident source owners and duplicate destination schemas are refused.

Replay installs only under a fresh disjoint root on one graph. New slot
initialization decodes through the destination type, consumes the record,
and otherwise uses the new authored seed. The replay table and diagnostics
live in `FrameCommitState`, so graph rollback restores consumption.
`finishHotReloadReplay` returns unused records, and the run loop reports each view
that lost state as the runtime issue `hotReload.stateNotRestored`. Inactive
records can remain until their owner materializes, when a read-only declaration
walk requires the entire exact slot/type set before any claim. Inactive content
never uses ordinal-rank or wrapper guesses. Subsequent snapshots carry
still-inactive encoded records.

`SwiftTUIRuntime/HotReload/` owns package-internal static generation swaps. A
private scoped root factory resolves below a disjoint generation prefix and a
stable erased payload component. It rehearses the replacement in fresh graphs
without lifecycle publication, up to four schema passes, before installation.
State-dependent topology must converge; refusal preserves the live generation.
The commit retires old handlers/tasks and invokes old disappear handlers before
new appear/task work. Focus follows the accepted owner map; Codable scroll and
focus storage reconstructs runtime registrations. Pointer scratch resets.
Identical-content, wrapper, inactive-tab, focus/scroll, real async input/task and
100-generation tests cover the host.

On DEBUG macOS/Linux terminal sessions, `swifttui-dev` sets a private spool
environment variable to arm the native loader. SIGUSR1 queues a load at the next
frame boundary. A 0700 same-user directory, bounded regular files, monotonic
manifest names and scalar ABI/toolchain exports are checked before the retained
root payload is cast. Application images resolve framework symbols from the
executable; macOS uses first-image lookup and Linux binds image-local symbols.
Images are never unloaded, including compatibility refusals after `dlopen`.
The loader stops at 100 images and unlinks consumed spool files.

`Tools/SwiftTUIDev` owns the public `swifttui-dev` executable. It builds a debug
host with exported framework symbols, watches Swift executable-target sources,
then uses SwiftPM's compiler description to rebuild that target into each
replacement image. Every image has a unique Swift ABI module namespace, avoiding
duplicate Objective-C class registration. Graph-scoped declared aliases compare
Codable type schemas and the concrete-type component of nested `AnyView` owners.
The graph retains aliases after replay so subsequent frames keep the same logical
payload identity. User values and authored identity components remain exact. Compilation
is serialized; edits remain observable during builds and invalidate stale
candidates. Dependency content, manifests, lockfiles, resources and toolchain
and source-file-set changes require a restart. The app acknowledges a committed frame, which gives
the driver's optional JSON event log its timing endpoint. Native release and
WASI builds contain no loader, signal hook or public `HotReloadExport` API.

Viewport row transfer follows a uniquely matched visible identity when its
backing node changes. `ViewGraphLifecyclePlanning.swift` emits task transfers
for unchanged descriptors and keeps replacements keyed to their old cancel and
new start owners. `LifecycleCoordinator` applies these transfers at commit;
`TaskRunner` moves the existing handle and its completion owner together.
Its owner-to-keys and logical-identity/descriptor indexes share one removal
operation with cancellation and generation-checked completion. Startup never
scans unrelated tasks; owner cancellation visits only that owner's keys.
Collapsed nodes merge adopted task registrations by descriptor, preserving
independent modifiers while keeping the current registration for a matching slot.
Observation checkpoint restore requires no actively recording draft; restoration
retires suspended draft mailboxes, whose owners must discard them before reuse.
`Lifecycle/LifecycleCarryForward.swift` preserves transfer order through deferred
commits, and the `taskTransfer` frame-drop blocker prevents dropping that work.

Portal declarations capture their style environment before evaluating the
presentation trigger. `PromptPresentationEntrypoints.swift` selects one of five
fixed surfaces: prompt actions, standard sheet content, dropdown content,
full-screen content, or anchored content. A prepared typed resolver carries
that selection into the coordinator host. No surface-kind or body-mode switch
crosses the host boundary. Alert and confirmation share PromptStyle; cover and
popover have independent value-style families. Boolean and item sheet
declarations both resolve SheetStyle. Coordinators retain focus, modal policy,
stacking, Escape, focus isolation and committed dismissal observers.
Painting and Escape share cross-family visible activation order, and the topmost
modal suppresses routes in all earlier surfaces. Queued prompts retain FIFO
admission order; promotion mints a new visible activation ordinal, checkpointed
with the queue head. Modal content starts with enabled interaction and honors
its own disabled modifiers independently of its presenter.
`SwiftTUICore/Semantics/FocusOrderAnchor.swift` places detached nonmodal focus
groups immediately after their source without changing paint or pointer order.
`ContentShapeConstraint.swift` distinguishes authored subtree pointer constraints
from a control's own explicit pointer target. The semantic walk intersects
ancestor rectangles and retains all enclosing paths; keyboard focus is independent. Popover content resolves eagerly;
its custom layout reads the source's current rendered frame during placement,
so nested declarations reach presentation reconciliation before layout.

```
Sources/
  SwiftTUIPrimitives/  Geometry, Identity, Support, Pointer, Styling (values),
                       Content (value models), Draw (payload value cluster),
                       Measure (LayoutBehavior/LayoutMetadata), Animation (math),
                       Commit (surface composition), Raster (cells), Semantics
                       (focus interactions), Pipeline (frame-drop blockers)
  SwiftTUITestSupport/ Published test helpers, the two run-loop harnesses
                       (RunLoopTestHarness on a virtual clock, and
                       StressRuntimeHarness, which shows the run loop to the
                       suites of this package), and autonomous-workload pacing
  SwiftTUIGraph/       Resolve, Registries, Preferences, Presentation (portal
                       entries), Diagnostics (runtime issues), Pipeline (scheduler,
                       scene state store), Animation (intent), Semantics
                       (regions/roles/AccessibilityAction),
                       Geometry/AnchorTypes, HotReload (state snapshots)
  SwiftTUICore/        Measure, Place, Semantics (extractor/FocusTracker), Draw
                       (extractor), Raster, Commit, Content (text engine),
                       Styling (resolution), Pipeline (drop/elision/snapshots)
  SwiftTUIViews/       Resolution, ViewBuilder, PrimitiveViews, Controls,
                       Input (text controls, key presses), Stacks, Layout,
                       State, Focus, Gestures, Collections, Modifiers,
                       NavigationViews, TabViews, Presentation, ScrollView, Shapes,
                       Animation, Environment, GeometryReading, Commands,
                       Support
  SwiftTUIRuntime/     RunLoop, Rendering, Scenes, Terminal, Host, HostWire,
                       Lifecycle, Input, Accessibility, Configuration, Diagnostics,
                       HotReload, Support
  SwiftTUIAnimatedImage/  Animated image playback
  SwiftTUI/            Convenience re-export target
  SwiftTUIProfiling/   Activation, Sinks, CPU, Memory, Progress
                       (optional opt-in profiling product)
Platforms/             Arguments, CLI, WASI, WebHost,
                       Embedding  (sources for the product targets)
Vendor/                swift-figlet, swift-gif, swift-jpeg, swift-png,
                       UnixSignals  (third-party code, own licenses)
Tools/TermUIPerf/      Performance scenario harness + committed benchmark
                       (`bench`: BenchSuite, cold one-shot lane, counter
                       ratchet vs Baselines/bench-counters.json)
```

Runnable example apps live in the sibling `SwiftTUI/swift-tui-examples`
repository. They are demos and regression coverage, not published products.

### Vendored target naming

Sources under `Vendor/` keep their upstream directory names, but the SwiftPM
**targets** they declare are all prefixed `SwiftTUIVendor…`:

| Upstream module | swift-tui target | Sources |
| --- | --- | --- |
| `UnixSignals` | `SwiftTUIVendorUnixSignals` | `Vendor/UnixSignals/` |
| `SwiftFiglet` | `SwiftTUIVendorFiglet` | `Vendor/swift-figlet/` |
| `EmbeddedFonts` | `SwiftTUIVendorFigletEmbeddedFonts` | `Vendor/swift-figlet/` |
| `GIF` | `SwiftTUIVendorGIF` | `Vendor/swift-gif/` |
| `JPEG` | `SwiftTUIVendorJPEG` | `Vendor/swift-jpeg/` |
| `PNG` | `SwiftTUIVendorPNG` | `Vendor/swift-png/` |

SwiftPM requires unique target names across the **entire** package graph. Any
target reachable from one of our products enters every consumer's graph. Under
their upstream names, these modules break consumers. For example, a package that
depends on both swift-tui and swift-service-lifecycle (which ships its own
`UnixSignals`) fails resolution with

```
error: multiple packages ('swift-service-lifecycle', 'swift-tui') declare
targets with a conflicting name: 'UnixSignals'
```

The names `GIF`, `JPEG`, `PNG`, and `SwiftFiglet` can cause the same problem.
Image and text packages are likely to use these names. The prefix removes the
conflict and shows which copy the code imports. For example,
`import SwiftTUIVendorPNG` imports our vendored copy, not upstream swift-png.

The same reasoning covers first-party `SwiftTUIWASIHostWireBridge` (sources at
`Platforms/WASI/Sources/WASIHostWireBridge/`), which is reachable from the
`SwiftTUIWASI` and `SwiftTUIWebHost` products.

Only the `import` line carries the vendored name. `GIF`, `JPEG`, and `PNG` each
declare a `public enum` that matches their old module name. Thus, use sites such
as `PNG.Image` continue to resolve against the enum without changes.

## The frame pipeline, in one paragraph

A frame is built by running an authored view tree through **seven typed
phases** (`resolve → measure → place → semantics → draw → raster → commit`).
Each phase produces a distinct package-owned product (`ResolvedNode`, `MeasuredNode`,
`PlacedNode`, `SemanticSnapshot`, `DrawNode`, `RasterSurface`, `CommitEffects`).
The public one-shot renderer returns a `RenderResult`. It exposes the
committed raster, semantic snapshot, host damage, and diagnostics. The
intermediate phase IR remains package-only.
The runtime prepares the frame head on the session's isolation: it resolves the tree.
It then drives the other phases through a small **stage pipeline**
(`animationInjection → layout → raster → commit`). The `layout` stage runs
measure and place, the `raster` stage runs semantics, draw and raster, and the
`commit` stage runs commit. [Where the frame tail runs](#where-the-frame-tail-runs)
says which of these stages can leave the session's isolation.

The first frame takes two render passes when the tree has a region that can
take focus. Focus regions come from the placed tree
(`SwiftTUICore/Semantics/Semantics.swift`), so the runtime learns what can take
focus only after a pass has resolved and laid the tree out. That pass runs with
no focus. Focus synchronization (`RunLoop/RunLoop+FocusSync.swift`) then adopts
a region, and the frame runs its single eager focus re-render, so that the
first presented frame shows the focus and the `@FocusState` values that follow
it. Only the second pass is presented. The run loop carries the first pass's
committed lifecycle forward, so each `onAppear` action and each task runs once.
The first pass cannot adopt focus itself, because it does not know the region
when it evaluates a body. Focus goes to the first region of the frame unless a
default-focus declaration names another. The first region is not always the
first focusable view whose body runs: under a presentation that is active at
launch, the content behind it is not a focus region. A `@FocusState` binding
is written after the pass, so the body that reads it must run again.
`Tests/SwiftTUIRuntimeTests/FirstFrameFocusAdoptionTests.swift` pins this shape for
both frame drivers and shows what the second pass is for: with the focused
identity supplied before the first pass, a tree with no `@FocusState` binding
presents the same frame in one pass.

`Lifecycle/NestedMatchedGeometryPlacement.swift` resolves co-present adoption
dependencies in displayed coordinates. The placed overlay walk composes nested
offsets, and frozen removal snapshots retain each descendant's absolute adoption
displacement while the layout reuse baseline stays unchanged.

The same seam after layout, on the session's isolation, enrolls numeric text and tint from realized
collection rows in the frame's `AnimationController` and reprojects the head's
current samples onto eager rows. `PlacedNodeResolvedMetadata.realizedAnimationTransaction`
carries text transitions' and tinted painting nodes' authored intent through
sparse placed metadata storage. The baseline placed tree, which layout reuse
keeps, holds the destination values of these rows; the placed
overlay snapshot owns each frame's text roll and tint sample. A slot that
changes layout, such as padding or a frame width, is different: its sample is
written into the sampled resolved tree before measure. So the baseline placed
tree of that frame has the geometry of the sample. Eviction drops
the realized row's curves and completion ownership.

An indexed row can first resolve during layout. `IndexedRowContext` identifies
the element while its body runs. Placement then associates its `Animatable`
sites with the collection that owns the window. A surviving fixed-size row
reads its sampled data on each tick. When the row leaves the window, it gives
up the sample and reads its current model value on return.

`Lifecycle/RealizedRowTransitions.swift` compares the placed rows with the
previous window and checks membership in the source's existing ID index.
Filtering a visible ID can play a requested fade. A change of viewport alone
does not. A conditional child in a row that stays visible can also enter or
leave. Its custom transition can supply the initial data before its live body
runs. Departures use the same draw-only overlay as eager views, so a tap
reaches the live row underneath.

`Animation/ScopedStyleAnimation.swift` records the authoring transaction for
foreground and tint writes in scoped modifier bodies. Placeholder restoration
preserves that per-style provenance while restoring the base transaction;
closer base-view style writers clear or replace the provenance.

A custom `Transition` body is resolved live in its identity phase only
(`Animation/TransitionContent.swift`). `content` resolves the view behind one
boundary node, and the layout engine reads the view's role through that
boundary (`SwiftTUICore/Measure/ResolvedNodeLayoutRole.swift`): its layout
metadata, its alignment guides, and whether it is a `Spacer`. The role is
read at layout time and never copied, so a boundary never holds the role a
view had at an earlier evaluation. A body takes one view. When the content
of a transition with a body is several views by its type (a `TupleView`, a
`ForEach`, a `Group` or a conditional around one, a view whose body is one
of those), the modifier does not evaluate the body: the transition travels
down in the resolve context (`ResolveContext.elementModifier`) and the
first view on each path that is one view resolves as if the modifier were
written on it (`Animation/TransitionDistribution.swift`, hooked where a view
resolves in `Resolution/ViewResolutionWork.swift`). Each view then has its
own graph node, registration and boundary, which is the single-view case.
The `.transition` host registers the
transition together with its resolve context detached from the view graph
(`Animation/TransitionBodyRegistration.swift`), so the animation controller
can evaluate another phase as a plain resolved tree with no state storage,
lifecycle or handlers. On an insertion that plays,
`Lifecycle/AnimationTransitionBodyInsertion.swift` pairs the `willAppear` tree
with the live tree by identity and the controller enqueues each differing slot
as an ordinary property animation. On a removal that plays,
`Lifecycle/AnimationTransitionBodyRemoval.swift` evaluates the `didDisappear`
tree around a stand-in for the content and pairs it with the frozen subtree.
The removal entry keeps that tree and owns the property animations of its
views: their samples go to the entry, not to the live tree. Each frame, on
the session's isolation before the frame tail, the same file lays the tree out at the
frozen rect and puts the frozen placed content under each stand-in, so the
tail receives a finished placed overlay. One removal is planned for each
departing subtree: the views with a transition that left on a frame are
collected first, a view inside another of them plans nothing, and the rest
are planned in the order of their identities
(`AnimationController.departingTransitionRoots(of:)`).

A view or a view modifier that conforms to `Animatable` is found where a
body is about to be evaluated (`Resolution/ViewResolutionWork.swift`), with
one cached lookup per view type (`Animation/AnimatableSiteResolution.swift`).
The resolver names the site by its identity and its position there, and asks
the frame's animation controller, through `AnimatableValueSink`
(`SwiftTUIGraph/Animation/AnimationContextStorage.swift`), for the data the
body evaluates with. The controller keeps the last target of each site and a
value animation per site in flight. The frame head samples each value
animation once, before resolve, and adds its owner to the frame's
invalidation set, so only that body runs again. A shape that conforms to
`Animatable` does not go through resolve: its modifier records the shape's
data beside the geometry (`SwiftTUIPrimitives/Animation/AnimatableShapeValue.swift`),
the data is an animated slot of the node, and each sample is turned back into
geometry by the shape, on the session's isolation, when the controller takes it.

When two samples contain different numbers of elements in an `AnimatableArray`,
the controller presents the whole target immediately, including the other
components of an `AnimatablePair`. An empty endpoint follows the same rule.
For custom variable-length data, authors can expose an `AnimatableArray` or
compose it into a pair. Other `VectorArithmetic` conformances use the ordinary
vector arithmetic path.

Inside a transition body such a view or modifier is a site like any other,
with the name it has in the live tree in every phase. A phase evaluated
outside the graph asks a sink of its own
(`Lifecycle/TransitionBodyValueSink.swift`), which records what the phase
wrote for each site and answers from values the engine supplies, so the
controller's records stay those of the live sites. On an insertion the site
resolves in the frame head, with the data of the identity phase, before the
injection stage qualifies the insertion. The head therefore has a pass of its
own (`startTransitionBodySiteAnimations` in
`Rendering/DefaultRendererFrameHeadCoordinator.swift`), which runs only when
a site resolved for the first time and a body transition was newly
registered: the controller qualifies the insertions with the helper the
injection stage uses, starts each site from the `willAppear` data and names
the owners, and the head evaluates them again. The decisions and the
evaluated `willAppear` phase are kept for the injection stage of the same
frame. On a removal the entry owns the value animations of the sites of its
body by key. The `didDisappear` body is evaluated again on each frame the
removal draws, with that frame's samples, and takes the steps planning took
after its evaluation, which the two share.

What the controller keeps for a view lasts as long as that view, by three
rules. A site's record goes when the node that evaluates the site runs in
the frame head without resolving it, or leaves the tree
(`ValueSiteState.isLive` in `Lifecycle/AnimationControllerSubstructs.swift`):
a slot keeps its node for the next occupant, so the node alone does not say
the view is still there. A transition registration that another node
declared goes when that node leaves the graph, or when the registered node
runs alone and the resolved tree shows it emitting another view
(`TransitionRegistry.mergePendingRegistrations` and `reconcile`). The
animations of a departing view are the ones keyed at its identities together
with the value animations of the sites its nodes evaluated
(`AnimationController.animation(at:belongsTo:siteIsLive:)`), so a removal
that snaps ends them all and their completions fire. A body with several
roots has an insertion and a removal for each root, and one rule says which
root a site animates with (`TransitionBodySiteHolders` in
`Lifecycle/AnimationTransitionBodyInsertion.swift`): a removal takes only
the sites its root holds and no live view still resolves. When the head's
second run of a site's owner changes a preference, the head composes the
frame again from the root (`ViewGraph.reevaluatingThisFrame`).

`resolve` reuses unchanged work in two ways. **Retained reuse** skips a subtree
that is separate from the frame's invalidation. **Memoized-body reuse** is on by
default. It can also skip a subtree under an invalidated ancestor when all of
these conditions are true:

- Its view value compares equal to the previous frame's value under the type's
  comparison plan, built once per type: an `Equatable` type uses its own `==`,
  a POD type compares by bytes, and other certified layouts compare field by
  field. An unplannable value (closure captures, `AnyView`, opaque
  existentials) recomputes instead. The gate never reflects at compare time.
- Its tracked dependencies (`@State`, `@Observable`, focus state) are covered
  and clean, and no invalidation lies inside the served subtree.
- Its environment matches the committed snapshot for the keys it depends on.

An environment change is found at the reuse door. Nothing pushes it to the
readers of the changed key. A new value enters a frame in one of two places:
the root, where the host sets the environment of the frame, or a body that
writes the key with `.environment` and is evaluated again. Each subtree below
that place then comes to the door with the new environment.
`ViewGraph.environmentReuseVerdict` compares that environment with the
snapshot the subtree was committed under. Equal snapshots permit the serve. A
difference denies it, with one exception: the door serves the subtree when
every changed key is reader-attributed only and no node of the subtree reads
or writes one of them. The reader index and the writer index
(`environmentDependents`, `environmentKeyWriters`) answer that question. They
do not start an invalidation. A served subtree owes the changed values as
drift, and a later evaluation at or below the boundary repays it
(`Resolve/ViewGraphEnvironmentToleration.swift`). The run loop uses the reader
index in one other place: a focus or press move, or a change of focused
values, puts the readers of those runtime side-fields into the suppression
scope of the frame.

`MemoReadCertificates.swift` defines immutable-scalar state replacement
witnesses and observation registration currency. The gate validates them
throughout the served subtree; fired observation callbacks stay invalid across
checkpoint restoration. Reference-backed and other opaque state values remain
uncovered.

`EquatableView` and `View.equatable()` remain the explicit opt-in. They make
the author's `==` the whole comparison contract, including captured closures
that the comparison plan would otherwise refuse.

### How a change reaches a frame

Most changes name the part of the tree that they affect, and the frame
evaluates only that part. Two pairs of cases are easy to confuse.

A state write marks the graph at once. The setter stores the value in its slot
(`ViewNode.setStateSlot`), puts the readers of the slot into the dirty ledger
(`ViewGraph.scheduleEvaluationForStateChange`), and then asks the scheduler for
a frame. All of this happens inside the write, on the session's isolation.

A change of an `@Observable` value wakes first and marks later. Observation
calls back on the executor that changes the value, which may not be the main
actor. So `ObservationBridge` only puts the change into a locked mailbox and
asks the scheduler for a frame. The head of the next frame drains the mailbox
(`ObservationBridge.drainPendingChanges`) and then puts the observing nodes
into the dirty ledger. Between the two steps the ledger does not know about
the change. The drain ignores a change that a newer evaluation of the same body
has already read.

A resize invalidates no identity. It reaches the scheduler as a signal
(`RuntimeSignal`), so the frame has a cause and no invalidated view. The new
size changes the root proposal, and `FrameResolveState` answers that with an
evaluation from the root. The size is also the environment value
`terminalSize`, whose key is an `UnattributedEnvironmentKey`, so the reuse door
serves no subtree that was committed under the old size. The raster surface has
a new size too. `Rasterizer` reuses no row of a surface of another size, and
`TerminalOutputPlan` repaints the terminal in full.

### How an input reaches a handler

The run loop dispatches an input against the last frame that it applied. The
semantic snapshot of that frame (`RunLoop.routingSemanticSnapshot`) says which
control the input is for. The handler comes from a live registry, such as
`liveActionRegistry` or `liveKeyHandlerRegistry`. The commit of a frame fills
the live registries. An accessibility action finds its control in the snapshot
of the last frame that a host was given, and its handler in the same
registries. Dispatch does not ask the view graph, with three exceptions:

- **The path of a key.** A key goes to the focused view and to the views around
  it. The identity of the focused view does not name all of them, because an
  explicit `.id(_:)` and captured content start a new identity path. So
  `RunLoop` asks `ViewGraph.keyEventHostingPath` for the path. The handlers on
  the path still come from `liveKeyHandlerRegistry`. Two other places use the
  same path: pasted text that goes on as key presses, and a directional focus
  move, which leaves out the views around the focused one.
- **A click on one of several views with the same explicit ID.** The action
  registry keeps one action for each identity, and the last registration wins.
  So `RunLoop` first asks `ViewGraph.occurrenceActionRegistration` for the
  action of the node that was hit. It asks the registry when that node has
  none.
- **Escape in a navigation stack.** When no presentation takes Escape,
  `DefaultRenderer.topmostNavigationDestinationPopAction(along:)` looks for the
  pop action of the active destination in `ViewGraph.resolvedTree()`.

## The four ways that a modifier acts

A primitive modifier does one of four things with its content. The choice
decides the identity of the content, and so whether the content keeps its
state.

| Way | What it does | Identity of the content | Example |
| --- | --- | --- | --- |
| Stamp | Resolves the content in the given context, then writes metadata on the node that comes back. | Unchanged | `DrawMetadataModifier` |
| Edit the context | Resolves the content under a changed context and adds no node. | Unchanged | `EnvironmentWritingModifier` |
| Wrap | Makes a node of its own at the current identity and resolves the content one component deeper. | One component longer | `PaddingModifier` |
| Replace the identity | Resolves the content at an identity that the author gives. | The given one | `IDModifier` |

A modifier must wrap on every frame or on none. A modifier that wraps on some
frames only moves its content to another identity each time it changes its
mind. The content then gets a new node, and its `@State` starts again from the
seed. So a modifier whose effect can be switched off keeps its node and gives
the node a neutral value.

Prefer the first two ways, because they add no node and keep the content's
identity. Stamp to change how a node draws or what it means. Edit the context
to pass a value down; such a modifier conforms to
`ContextEditingPrimitiveViewModifier`, or it denies reuse to content that has
dynamic properties. Wrap when the modifier has a layout behavior of its own.
Replacing the identity belongs to the modifiers that give a view an explicit
ID. A `ViewModifier` with a `body` needs no choice: it is made of other
modifiers.

## The layout model

Layout is SwiftUI-shaped: a recursive size negotiation, not a constraint
solver. The recursion is in the model and not in the code. The engine walks the
tree with two work stacks on the heap (`LayoutEngine.measureIterative` and
`LayoutEngine.placeIterative`), so the depth of a tree does not use the thread's
stack. Some steps call the engine again from inside, in two ways:

- A custom layout measures and places its subviews, and a hosted collection
  measures its rows. Such a call can meet another custom layout or another
  hosted collection, so each nested level of them uses more of the stack.
- A placement step measures content that measurement could not finish:
  content that is made during layout, the visible rows of a lazy stack, and a
  lazy stack or a hosted collection whose window moved. The call returns before
  the engine places the content, so these levels do not add up.

1. A parent proposes a size to each child.
2. Each child reports the size it wants for that proposal.
3. The parent places each child within its own bounds.

Modifier order matters because each modifier is a node in the tree that
re-proposes or re-places. `Layout`, `AnyLayout`, and `ViewThatFits` expose this
to authored code. `LayoutValueKey` carries per-child layout data.

A child can also set a typed entry with `containerValue(_:_:)`. A custom
layout reads each child's `LayoutSubview.containerValues` separately. An
environment value passes down to descendants, and a preference reduces
contributions up the tree. A container value travels only to the layout
that arranges the child. A stack with one child is still a boundary.

The modifier distributes over the elements of a group or a `ForEach`.
Layout metadata holds each node's writes. Lookup follows the primary view
through geometry and decoration modifiers and through transition boundaries.
It reads the current child even when the wrapper was retained. Writes apply
from the outside in, so a child can override a single field of a value set
on its group while keeping the other fields.

Some content cannot be sized until its container's geometry is known. Examples
include `GeometryReader` and anchor-based preferences. SwiftTUI handles this
with **layout-dependent content realization**. SwiftTUI realizes the affected
subtree after it resolves the enclosing geometry. It does not guess and then
correct the geometry.
The canonical frame applies the current pass's realizations recursively,
including readers nested inside another reader's recorded content. Preference
folding and lifecycle/entity cleanup therefore see the same current inner
content as layout, rather than a previous inner snapshot retained by the outer
reader.

Custom layouts are `Sendable` values with `Sendable` caches. `Layout` requires
both, so no custom layout by itself keeps a frame's layout on the session's isolation.
Its tree still can: see [Where the frame tail runs](#where-the-frame-tail-runs).
Layouts can also publish stable
measurement/placement reuse signatures to opt into cross-frame reuse.

## Host modes and engine profiles

See [Hosts and Platforms](HOSTS-AND-PLATFORMS.md) for packaging boundaries. The
hosts consume the same phase products and committed-frame contracts. Two
settings change how the engine works for a host.

**The stack-lean profile** (`stackLeanResolveProfile`) is for a thread with a
small stack. It is on for WASI, because a browser can run WebAssembly on the
stack of a worker thread, which is much smaller than the stack of a main
thread. It is also on for a Windows process whose main thread has less than
8 MiB (`fullEngineStackReserveFloor`).
`SWIFTTUI_STACK_LEAN_PROFILE` switches it on or off on any platform. Under it
the resolve pass keeps its ambient values in thread-scoped slots and not in task
locals, memo reuse is off, and selective evaluation is off, so every frame
evaluates from the root. Retained reuse is off too, unless
`SWIFTTUI_LEAN_RETAINED_REUSE=1`.

**The render mode** (`RuntimeRenderMode`) says how the run loop waits for a
frame. `async` is the default, and `SWIFTTUI_RENDER_MODE` selects another one.

### The hosts around the terminal's host

The run loop of the command-line runner does not hold the terminal's host
itself. With the `tui` output, `TerminalSceneSupervisor` builds a chain of three
hosts for each scene. From the outside to the inside:

1. `SharedSceneHost` is the host that the run loop knows. It gives each frame to
   the terminal and to a connected browser, and it makes a grid that fits both.
   It is there when no browser is connected too, because the terminal reader
   uses it to reach every scene.
2. `TerminalReaderHost` writes the sequential text of the terminal reader when
   the reader is on. When the reader is off, it passes the surface on.
3. `POSIXTerminalHost` is the terminal's own host. It writes to the terminal,
   or to the PTY of a scene that another process attaches to. On Windows a
   second scene has no terminal, and a host that shows nothing has this place.

Only `POSIXTerminalHost` is a `TerminalHost`. The other two take a
`SemanticFrame` and pass terminal commands on. So code that needs the capability
profile or the colours of the terminal must go to the innermost host. With the
`json` output the run loop holds the terminal's host itself.

### Where the frame tail runs

The frame head and the commit stage always run on the session's isolation: the
main actor for `App.main()`, or the actor or executor that runs the
`TerminalSession`. The frame tail is the work that `FrameTailRenderer` does: the
`layout` and `raster` stages. It is called the tail because it follows the head,
and not because it runs on another thread.

`FrameTailPolicy` says where the tail of an asynchronous frame runs. The policy
is part of `SessionConfiguration`.

| Case | The `layout` stage | The `raster` stage |
| --- | --- | --- |
| `.pool(executor)`, the default with `FrameTailPolicy.sharedPool` | On the executor when the tree permits it. If not, on the session. | On the executor, while the session is free. |
| `.adaptive(inlineBelow:)` | On the session for a smaller tree, else as `.pool`. | The same. |
| `.inline`, the default on WASI | On the session. | On the session. |
| The `sync` render mode, or `DefaultRenderer.render` | On the session. | On the session. |

`FrameTailExecutor` runs the work as `@concurrent` calls that the session awaits.
It owns no thread and no queue. One lane for layout and one for raster keep the
jobs of a renderer in order.

`FrameTailRenderer.canOffloadLayout` decides whether the tree permits the
worker. It refuses a tree that has one of these:

- content that is made during layout, as a `GeometryReader` has. The content
  needs the placed size, and it resolves views into the graph. So the
  session lays out every frame of such a tree. The worker then lays out the tree
  again with that content in place, if nothing else refuses it;
- a live collection source that only the session can read. The frame first
  copies a source that has no more elements than about one screen, and then the
  worker can lay it out;
- more than two nested levels that call the engine again
  (`FrameTailRenderer.workerEngineReentryNestingBudget`). Each level needs
  stack, and the worker has about 512 KiB.

## Concurrency model

The package builds in Swift 6 language mode with `.defaultIsolation(.none)`.
Code states isolation explicitly. It does not rely on inferred isolation.
`View`, `Scene`, and `App` are nonisolated authoring protocols. The engine
(`RunLoop`, `DefaultRenderer`, `ViewGraph`, `TerminalSession`) is nonisolated and
not `Sendable`: it is confined to the isolation that creates the session.
`App.main()` and the runners of the host products are `@MainActor`.
`App.run(on:configuration:)` runs on an executor that the caller supplies, and
`TerminalSession.run(on:)` runs on the isolation of its caller.

A run binds the `LiveViewGraphRegistry` of its session to its task tree with a
task-local value, so a `task` body and code after an `await` find their own
session on any thread. The value travels in `ExecutorConfined`, which checks the
executor on each read. Work that the frame tail runs elsewhere clears the
binding. Values that an authored closure captures are not `Sendable`; a
`Sendable` carrier holds them by a handle into the session's
`ConfinedValueTable`.

`RunLoop.run()` runs its input, signal and deadline loops and all `task` bodies
as child tasks. The end of the run cancels them and waits for them.

The repo forbids `@unchecked Sendable` and `nonisolated(unsafe)`, with one
exception: `ExecutorConfined.swift`. Shared mutable state uses honest isolation
or `Synchronization` primitives.
[RULES.md](RULES.md) gives the rules of this repository with their reasons.

## Glossary

- **Phase product** — the package-only typed value that a pipeline phase emits
  (`ResolvedNode`, `MeasuredNode`, `PlacedNode`, `SemanticSnapshot`, `DrawNode`,
  `RasterSurface`, `CommitEffects`). All seven are gathered on package-only
  `FrameArtifacts`. Public snapshot and host code consumes `RenderResult`,
  `RasterSurface`, `SemanticSnapshot`, or `SemanticFrame`.
- **Resolve** — turning an authored `View` tree into a `ResolvedNode` graph
  with the resolved identity projection, structural position, entity identity,
  and state owner attached.
- **Frame tail** — the work that `FrameTailRenderer` does: the `layout` and
  `raster` stages, which are measure through raster. It can run on the session
  or on a pool. See [Where the frame tail runs](#where-the-frame-tail-runs).
- **Frame head** — the part of a frame that resolves the tree and stages
  side effects before the tail runs. It always runs on the session's isolation.
- **Commit** — the renderer's last stage. It commits the frame to the graph and
  builds the frame's `CommitEffects`: the lifecycle and handler-installation
  work that the run loop applies, with the semantic snapshot. It writes nothing
  to a host. The run loop presents a frame in a separate step.
- **Cell space** — the integer terminal grid (`CellPoint`, `CellSize`,
  `CellRect`).
- **Continuous cell space** — fractional coordinates over that grid (`Point`,
  `Size`, `Rect`, `Vector`), used for gestures, hover, drawing, and animation.
- **Pixel space** — device pixels (`PixelPoint`, `PixelSize`), used only for
  host/graphics interop.
- **Semantic snapshot** — the per-frame `SemanticSnapshot`, including the flat
  `accessibilityNodes` array, consumed by accessibility and focus.
- **Host** — a terminal or browser page that shows a committed
  frame. [HOSTS-AND-PLATFORMS.md](HOSTS-AND-PLATFORMS.md) says
  which repository holds the code of each host.
- **Scene commands** — a window evaluates `KeyCommandsBuilder` with its active
  focused values and uses the same winning shortcuts for dispatch and browser
  capture. The nearest toolbar or palette host consumes its own ordered view
  preferences. Drop destinations use placed geometry and focus ancestry.
- **Publication** — the act of committing graph-recorded runtime registrations
  to the live dispatch registries after resolve.
- **Fingerprint** — a registration projection that supports equality. SwiftTUI
  uses it to compute publication changes or compare a scoped restore with a
  scratch rebuild.
- **Frontier** — the highest stitchable evaluator targets that cover all
  scheduled nodes.
- **Cone** — the self, ancestor, and descendant region whose resolved output can
  change because of an invalidation or structural churn.
- **Dirty ledger** — the one record of the nodes that a frame must evaluate
  again (`DirtyLedger`). Frontier planning reads it.
- **Strand** — stored, listed, or published graph state that is no longer
  reachable through its ownership path, or that the path no longer retires.
- **Island** — resolved content connected to its host through `evaluationHost`
  instead of an ordinary live `parent` edge.
- **Servable** — a committed subtree with enough gate-specific evidence to
  return without evaluating its body.
- **Freshness stamp** — one of the fresh, island-stale, and foreign-parented
  `CommittedFreshness` verdicts that control snapshot service and rebuild.
- **Reuse door** — the single `ViewGraph.reuseResolvedSubtree` seam. It owns the
  retained-before-memo order and the common acceptance effects.
- **Suppression scope** — a finite set of focus or press identities. It names
  forced recomputation that ordinary invalidation does not fully represent.
- **Oracle** — an independently evaluated invariant that exposes false reuse,
  lost work, incoherent stamps, or stranded ownership.

See also the [framework glossary](GLOSSARY.md).

## Design history: reuse and invalidation

Dated coordination records that explain why the current reuse and invalidation
contracts exist. They live in the `SwiftTUI/swift-tui-org` coordination root's
`docs/reports/` tree (collaborator-only), so the paths below are intentionally
not links.

- `docs/reports/2026-06-13-002-swifttui-invalidation-gap-analysis.md` and
  `docs/reports/2026-06-14-001-stage-0-frontier-publication-inventory.md`
  established the value-change, dirty-frontier, and registration-publication
  model.
- `docs/reports/2026-06-15-013-reuse-trace-productization-and-cone-confirmation.md`
  measured ancestor invalidation blanketing a descendant background and made
  the cone vocabulary operational.
- `docs/reports/2026-06-17-002-memo-stage0-killgate.md` demonstrated the shadow
  oracle's ability to find errors.
  `docs/reports/2026-06-17-003-memo-stage2-flag-gated-gate.md` established why
  production comparison first shipped as an `Equatable`-only opt-in. Per-type
  comparison plans later widened that gate; per-compare reflection stayed
  diagnostic-only.
- `docs/reports/2026-07-17-001-gallery-fuzzer-diagnostics-campaign.md`, §9.10
  “Style-seam re-land + retained-placement identity fix (2026-07-18, session
  5),” explains the authoring-owner override and island-bridging invalidation.
  Section §9.11, “Final two fixes: paired-route leak and visited-spare strand
  (2026-07-18, session 5),” records fixed-point spare adjudication. Public
  [commit `8560d337`](https://github.com/SwiftTUI/swift-tui/commit/8560d3371b031268a7e92d95c744feef494e71ec)
  is the corresponding combined child-repository evidence.
- `docs/reports/2026-07-23-002-reuse-freshness-quirk-register.md`, “Residual 2
  — closure (2026-07-25),” records the live-object stranded-listing invariant,
  its deliberate teeth, and the resolved-vs-authored identity naming pitfall.

## Reusable image ownership and ordered presentation

`ImageContentRepository` admits immutable encoded bytes under a lifetime-unique
owner ID. Its shared default retains at most 256 entries and 128 MiB, including
encoded bytes, byte-key storage and estimated metadata. File revisions include
POSIX device/inode, size and nanosecond modification/change times, verified on
both sides of a read. Windows/WASI use read-then-byte-exact lookup where a reliable
revision fast path is unavailable. This is validation when a source is requested,
not a filesystem watcher. Embedded keys sample at most 128 bytes for hashing and
compare full contents on collision. Eviction retires the owner; reacquisition has
a new owner ID and the same deterministic wire fingerprints for identical bytes.

The owner computes wire, blend and Kitty digests in one admission pass. Asset
resolution, decoded images, blend variants and terminal payloads key reuse by
that owner instead of a mutable file path or a fresh full-buffer hash. The memory
metric `ImageContentRepository.sources` reports retained bytes, reads and hashed
bytes. File replacement changes content and geometry on the next resolution;
placements and repeated animation frames can reuse admitted content.

`ImageBlendCompositor.orderedAttachments` consumes the raster sidecar's image
order and intervening plain-cell occluders. An overlapping blended image samples
prior decoded/precomposed images into its captured cell backdrop using the
portable linear-sRGB arithmetic. Its variant key includes prior content owners,
geometry, opacity and occlusion, without retaining the prior decoded buffers in
the key. Existing blend-cache budgets include this metadata. Non-overlapping
images retain their original path. The upper image's own placement opacity stays
outside its encoded variant on capable hosts, so opacity-only updates
can reuse it. Terminal preparation bakes that opacity over the ordered destination
and emits an opaque placement, matching the existing terminal blend path.

Terminal preparation, hosted raster delivery, and both full/delta web wire
encoding use this preparation. The
ordinary PNG attachment protocol remains sufficient; native CoreGraphics/canvas
blend-mode replay and a new wire version are unnecessary. Hosts still paint
final cells followed by image attachments; this is ordered image precomposition,
not a general replay of every interleaved cell paint event. Terminal graphics
preserve attachment order instead of sorting overlapping placements by identity.

`Text.paragraph()` in `SwiftTUIViews/PrimitiveViews/TextParagraph.swift`
marks independent text for accessibility extraction. It preserves the
authored layout. The semantic node carries the paragraph text kind.

Public accessibility value/trait/action modifiers live in
`Sources/SwiftTUIViews/Modifiers/AccessibilityAuthoringModifiers.swift`. They compose
with primitive registrations through `HandlerDescriptorIntake` and the committed
`ActionRegistry`; browser-specific action presentation stays in the web host.

Accessibility grouping, ordering and unpainted representations originate in
`Sources/SwiftTUIViews/Modifiers/AccessibilityStructureModifiers.swift`.
Accessibility extraction walks the placed tree twice.
`SemanticAccessibilityNaming.swift` finishes children before parents and settles
each control's name, the unlabeled image a name claims, and which subtrees
publish anything. `SemanticAccessibilityExtraction.swift` then emits the nodes
parents-first. `SemanticAccessibilityRelationships.swift` holds the passes over
the finished list: menu command roles, modal scoping and reference resolution.
`SemanticAccessibilityStructure.swift` curates the exported hierarchy after
primitive naming. Virtual controls retain committed action routes separately
from keyboard/pointer regions, and their subtrees emit no draw commands.
Combined operations preserve descendant ownership and invalidate their target
when action membership or lifetime changes.

Logical tabs and expansion triggers use sparse metadata in
`ResolvedSemanticMetadata.swift`. Core's `SemanticTabAccessibility.swift` and
`SemanticExpansionAccessibility.swift` create style-independent relationships
while preserving primitive action owners and authored grouping. Portal and
navigation containers retain their document content when they expose named
Dismiss/Back operations. Browser-specific arrow navigation remains in the web
package's `AccessibilityTree.ts`.

Disclosed content remains transparent to the style's enclosing layout. Its
resolved payload roots carry slot membership without overriding semantic
parents. Accessibility extraction inserts each visible slot's region beneath
its enclosing semantic parent and unions its roots' placed bounds. Authored
grouping then applies to the region and its content together; hidden subtrees
publish no region. Each trigger controls its surviving regions, including
separate placements of the same content slot. No layout wrapper is inserted,
and authored text and control roles remain intact.

Accessibility preferences use the inert `AccessibilityPreferences` and
`AccessibilityPalette` vocabulary in `SwiftTUIPrimitives/Styling`.
The members of `EnvironmentValues` in `HostPreferenceEnvironmentKeys.swift`
expose effective choices to views and style snapshots; the runtime captures host choices with geometry and applies explicit session
overrides before resolution. `RuntimeRootEnvironmentSignature` includes all
choices so preference-only changes invalidate retained views. The style codec
carries additive optional string fields through WASI and WebSocket hosts.

Collection structure is extracted by `SemanticCollectionAccessibility.swift`.
Resolved hosted rows carry selection routes and section context; table headers
are semantic siblings of body rows even when their raster chrome is hidden.
Synthetic selectors use the collection action registry and the realized row's
continuous semantic lifetime, preserving nested authored controls. Outline
rows carry hierarchy level and sibling position. `OutlineViews.swift` enumerates
logical entries without invoking row producers, and keeps disclosure state above
the lazy recycling boundary. A direct `OutlineGroup` in a List supplies an indexed
source; standalone outlines use a lazy stack. IDs include the ancestor path, so
repeated IDs under different branches retain separate disclosure state.
The source names each row by the ID of its element. The rows of a standalone
outline carry that ID as a tag, because there is no source to ask.

`Collections/HostedCollectionRows.swift` tells which value a row of a List or a
Table selects: the innermost tag of the row that has the selection's type, or
else the ID of the element. It asks for one row at a time. `RowTagDeclaration`
reads from the type of a row view whether the view can carry a tag, so a
collection whose rows have none finds a selected ID without asking a row.

`Collections/CollectionAccessibilityNavigation.swift` stores two logical review
bookmarks and exposes a position control plus first/last/page/read/return actions.
It uses the existing collection scroll currency without changing selection or
keyboard focus. Data changes reconcile bookmarks by identity and retire ordinal
requests from the previous membership generation. Core adds review targets only
to realized rows. The focus coordinator may prepare an explicit request by
revealing its row after commit, once per request and only while its collection
owner is in the active semantic scope. A ready authored request takes precedence
without allowing the prepared request to replay later.

`ScrollView/ScrollViewAccessibility.swift` provides named page/edge commands
through the existing scroll registry, independently for nested viewports. Sizing
wrappers forward a viewport's authored label to that owner. Protected text editor
surfaces retain their own editing semantics. Authored operations take precedence
over default scroll commands; no ordinary activation handlers are added.

Paint extents traverse nested draw-command groups and clips with a heap work
stack, preserving primitive ink and empty-group bounds without consuming a
worker-stack frame per command. Surface allocation and damage share those
extents, including negative shape insets.

Presentation enablement is explicit and independent of modal input blocking.
Alert, dialog, sheet, palette, and popover declarations own an interaction
domain; menus, attached tips, and toasts inherit their presenter's enabled state,
including tips whose actions block background interaction. Declaration specs
carry this policy through the shared prompt payload; its storage type does not
determine enablement. Every presentation still applies its own authored disabled
modifiers.

Default-focus arrivals survive scoped registration republication independently
of the published binding rows. Arbitration checks the authoring owner's live
node ID. Modifier positions without a seed owner retain a one-shot only for
that resolved node's lifetime, so republication cannot replay it and a genuine
remount can establish a new default.

### Body diagnostic destinations

`BodyChangeOutput` in Primitives selects an injected task-local sink or the
portable router. `DiagnosticScreenOwnership` holds balanced terminal-session
registrations, capturing device identities rather than assuming stderr reaches
stdout. `DebugLogRouter` writes to fd 2 only when that is no terminal that the
process draws on or drew on, with bounded nonblocking writes. Body records
retain only a suppressed count. Teardown reports losses after all screens are
restored. Runtime issues go to the run log
([Where reports go](DIAGNOSTICS.md)).
`DefaultRenderer` installs its native adapter for each invocation, preserving
injected sinks and routing Apple structured records through unified logging.
Graph/authoring products acquire no Apple logging dependency. WASI uses fd 2,
which the existing browser host delivers through its stderr bridge.
