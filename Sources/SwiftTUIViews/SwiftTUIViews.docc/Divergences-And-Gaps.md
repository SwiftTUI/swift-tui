# Divergences and gaps

The single register of where SwiftTUI's public API departs from SwiftUI and
where the implementation at `HEAD` falls short of the API shape or the
project's intent.

SwiftTUI mirrors SwiftUI's *shape*. When a literal desktop behavior would
degrade the terminal experience, SwiftTUI uses a terminal-native default while
the API shape stays SwiftUI-shaped. SwiftTUI implements subsets of SwiftUI
only where they map to high-value TUI use cases, does not implement deprecated
or questionable APIs, and preserves the important semantics of every API it
does implement.

## How to read this register

Every entry carries one of three statuses:

- ***Ratified***: a deliberate, recorded stance. The rationale is part of the
  entry, and the divergence is expected to persist.
- ***Provisional***: deliberate today, held loosely. The behavior is a
  considered default that should be revisited if it causes real friction.
- ***Gap***: `HEAD` delivers less than the API shape or the project vision
  implies. Gaps are recorded, not scheduled; nothing in this register is a
  roadmap or a promise.

Two scope notes. Under the subset policy, a bare absence is a scope decision,
not a divergence: absent APIs appear here only when the absence has a recorded
stance or breaks an idiom. And items the vision document declares out of scope
are omitted even when SwiftUI exposes a corresponding API.

## Accessibility authoring

- **Named actions use an associated browser action group.** *Provisional.*
  `accessibilityAction(named:_:)` adds native buttons rather than a
  platform-specific custom-action rotor. `accessibilityAdjustableAction(_:)`
  supplies typed increment/decrement operations; application callbacks own
  bounds and the mutation. See <doc:Accessibility> for the current host boundary.
- **`AccessibilityTraits` is a portable subset.** *Provisional.* Button, link,
  image, heading, static text and selected traits have supported mappings.
  Browser roles are exclusive; selected state composes independently.
  Device-only traits are not accepted as no-op declarations.

## Body change diagnostics

- **`View` and `ViewModifier` expose `_printChanges()` and `_logChanges()`.**
  *Ratified.* These are supported SwiftTUI debugging methods inspired by
  SwiftUI's underscored helpers, not a promise of identical output. Place them
  at the beginning of the authored body. They describe evaluation attempts;
  reused bodies are silent and an attempt may be discarded before presentation.
  Both compile in release and do nothing when the framework is built without
  `DEBUG`. Output is bounded, value-free, and best-effort: state and environment
  read evidence can be exact, observation is owner-only, and incomplete history
  or opaque inputs are marked unavailable. `@self` requires an existing trusted
  input comparison. The log format is diagnostic, not a public event schema.
  See the runtime's **Logging and Diagnostics** guide for destinations.

## Omissions

- **No value-based `NavigationLink` yet.** *Provisional.* A push currently
  mutates the bound path (`NavigationStack(path:root:)` plus
  `navigationDestination(for:destination:)`), so navigation remains wholly
  data-driven. A value-only link control that appends to that path is a
  compatible additive direction; destination-building links are not part of
  the current surface.
- **No `@Environment(\.dismiss)` yet.** *Provisional.* The presenter currently
  owns a Boolean or optional-item binding, and dismissal clears that source
  value; `onDismiss:` observes the result. A scoped `DismissAction`-like
  environment verb that reports whether the presenter handled it is a
  compatible additive direction and would still leave app data authoritative.
  See <doc:Dismissal-Is-Data>.
- **No `View.tabItem(_:)`.** *Provisional.* Tabs are declared with the
  structured `Tab(_:detail:badge:value:content:)` form.
- **No heterogeneous `NavigationPath`.** *Provisional.* Only the homogeneous
  `Binding<[Route]>` path form ships.
- **No `NavigationSplitView`.** *Provisional.* Out of scope for the current
  navigation surface.
- **No `LayoutSubviews` collection type.** *Ratified.* `LayoutSubviews` is the
  alias `[LayoutSubview]`, and a custom `Layout` receives a plain array. SwiftUI's
  dedicated `RandomAccessCollection` earns its place by carrying the layout
  direction and by slicing to itself; SwiftTUI has no layout direction, and an
  `ArraySlice` already carries a stable subselection to a helper. Replacing the
  alias on its own would be source churn for every conformer with nothing new
  to carry. A wrapper would arrive together with a layout direction.
- **`Text(_:)` is permanently literal.** *Ratified.* A string is content, not
  a localization key. `Text(verbatim:)` is an explicit alias of `Text(_:)`,
  not a compatibility hedge for silently changing that initializer later.
  Any future localization, locale-aware formatting, or bidirectional-text API
  must use an explicit additive spelling. Those directions remain
  *Provisional*: there is currently no `LocalizedStringKey`, `Locale`, bundle
  lookup, or right-to-left mirroring.
- **No `Font` or Dynamic Type axis.** *Ratified.* The authoring layers are
  Foundation-free by policy and a terminal renders one host-owned monospace
  glyph grid, so neither abstraction has a value the framework could honor.
  The emphasis vocabulary that SwiftUI hangs off `Font` lives directly on
  `Text` here; see the controls section.

## App entry, scenes, and lifecycle

- **`App.main()` is asynchronous.** *Ratified.* `SwiftUI.App.main()` is
  synchronous and a top-level `MyApp.main()` call works there. SwiftTUI's
  `App` refines `AsyncParsableCommand`, so only `@main` binds the asynchronous
  entry point. A bare `MyApp.main()`, muscle memory from SwiftUI, would
  resolve to the synchronous `ParsableCommand.main()` overload from
  swift-argument-parser and never start the runtime, so SwiftTUI ships a
  trapping shim that rejects the call with a precise diagnostic in both DEBUG
  and release builds.
- **An `App` is also a CLI command.** *Ratified.* The batteries-included `App`
  conforms to `SwiftTUICommand`, and apps opt into the standard option surface
  (`--accessible`, `--no-color`, `--ascii`, `--reduce-motion`, `--json`,
  `--debug`, `--web`, ...) with
  `@OptionGroup var swiftTUIOptions: SwiftTUIOptions`. SwiftUI's `App` has no
  argument-parsing surface. The command-enabled `App` is the
  batteries-included overlay over `SwiftTUIRuntime.App`, which remains
  available for host-managed declarations without the command surface.
- **One active root scene.** *Ratified.* The runtime drives a single
  full-canvas `WindowGroup` per session rather than SwiftUI's multi-window,
  multi-scene model. Host-specific integration allowing multi-scene
  orchestration lives in sibling products, not in the core runtime.
- **No `ScenePhase`.** *Gap.* There is no app-lifecycle environment signal.
- **`Scene` has no modifier surface.** *Ratified.* Not even scene-level
  `environment(_:_:)` exists; ambient values are injected inside the scene's
  `content`. A scene-modifier surface stays additive if a real need appears.
- **`WindowGroup` carries an identifier and exit-key extensions.** *Ratified.*
  `init(id:content:)` defaults the identifier, and `id` stays public because
  it satisfies `Identifiable` for the scene machinery; other storage is not
  public API. The exit-key-binding surface is a terminal-native extension
  with no SwiftUI analog.

## Data flow and observation

- **Replacement lifecycle ordering.** *Ratified.* SwiftTUI commits old
  disappearance before replacement appearance, as pinned by the lifecycle
  planner and `Phase2LifecycleFixtureTests`. The version-1 public-semantic
  probes for explicit identity reset and erased concrete-type replacement
  observe Apple SwiftUI on macOS 27 delivering the replacement appearance
  first. Both engines reset the replaced state. This is an observed ordering
  difference, not a claim that Apple's ordering is guaranteed on every OS.
  The differential fixture retains each engine's exact sequence separately.

- **Observation-only data flow.** *Ratified.* The state surface is `State`,
  `Binding`, `Bindable`, `Environment`, and `FocusState`. The Combine-era
  object family (`ObservableObject`, `@Published`, `@StateObject`,
  `@ObservedObject`, `@EnvironmentObject`) does not exist. Models are
  `@Observable` classes. The authoring layers are Foundation-free by policy
  and build on non-Apple platforms where Combine is unavailable, and the
  subset policy excludes APIs that modern SwiftUI itself has superseded; the
  Observation path is the one data-flow model that satisfies both.
- **Environment models must be `Sendable`.** *Ratified.* `EnvironmentKey.Value`
  is `Sendable`-constrained, so `@Environment(Model.self)` and
  `environment(_:)` accept only `Observable & Sendable` classes. SwiftUI has
  no such constraint. The environment store is `Sendable`-constrained so
  environment snapshots can cross the off-main frame tail; a
  `@MainActor @Observable final class` is implicitly `Sendable` and is the
  natural authoring shape here.
- **`Binding.init(get:set:)` takes `@MainActor` closures.** *Ratified.*
  SwiftUI's accessors carry no isolation annotation. This is downstream of the
  framework itself using strict, unsuppressed concurrency.
- **Equal-value `State` writes are inert.** *Provisional.* Writing a value
  equal to the current one does not invalidate the owner. A
  `Binding.animation(_:)` write of an unchanged value consequently animates
  nothing: the write short-circuits before the transaction is read, which
  matches SwiftUI's observable behavior.
- **`DynamicProperty` certifies reuse explicitly and leases its invalidation
  route.** *Ratified.* SwiftUI's `mutating update()` returns nothing; SwiftTUI's
  `mutating update(in:) -> DynamicPropertyUpdateResult` explicitly certifies or
  denies retained and memoized reuse, and `DynamicPropertyContext.invalidationLease`
  supplies a lifetime-scoped route for asynchronous storage whose departed
  callbacks are inert. The *mutation* shape now matches SwiftUI: the framework
  runs the update through the container copy the next body evaluation consumes,
  so a plain stored mutation is visible for that evaluation. SwiftTUI states one
  boundary SwiftUI does not — the write lands for a strongly stored, statically
  typed field of a struct container, and an enum container or an
  existential-typed field updates a copy, with the drop reported in debug builds
  as `dynamic-property-mutation-discarded`. See <doc:Custom-Dynamic-Properties>.

  *(Before 0.10 this entry read the other way: `update(in:)` was nonmutating and
  evaluation-visible custom state had to be reference-backed. The value-type
  authoring invariant made "the per-evaluation view copy" well defined, which is
  what let the narrower contract be retired.)*
- **Body-producing styles participate in dynamic-property preparation.**
  *Ratified.* A `@State`, `@Environment`, or custom wrapper stored in a style
  receives capture binding and the dynamic-property update pass before
  `makeBody(configuration:)`. Updates mutate the concrete working copy consumed
  by the body and its escaped actions. Each styled control owns its style's
  state, even when controls inherit the same environment style value. The
  ordinary statically typed field and reuse-certification rules apply, as they
  do for composed view modifiers. Wrapper-free styles retain the direct body
  path. Presentation-value styles remain plain data producers.
- **Views, modifiers, body-producing styles, dynamic properties, scenes, and apps must be
  value types.** *Ratified.* SwiftUI's protocols admit classes; OpenSwiftUI
  preconditions against them at first body evaluation; SwiftTUI rejects the
  conformance at compile time, through a defaulted witness whose
  `Self: AnyObject` overload is unavailable. The reason is the entry below:
  ownership is bound into the private container copy each body evaluation
  consumes, and a class instance mounted at two identities is shared memory
  with no such per-mount copy. Class-typed *fields* — an `@Observable` model,
  a resource handle, a closure log — stay unrestricted; only the authored
  container is constrained. A cold-path precondition in the reflect-once
  plan builders is the runtime floor beneath the compile-time contract.
  Presentation-value style protocols require `Sendable` and do not carry this
  authored-container witness.
- **State ownership is bound at capture, with an identity-refresh tier.**
  *Ratified.* Closures created during body evaluation carry their `@State`
  owner — SwiftTUI's analog of SwiftUI's `_location` injection, adapted to
  value-semantic checkpointable slots. A closure fired after its owner node
  was re-minted under the same resolve identity (list reshape, unmount/
  remount) re-addresses dispatch through a fire-time identity refresh and
  observes the live occupant's state; a closure that outlives its state's
  committed removal reads the authored seed *loudly* (a runtime issue plus
  the `state-seed-fallback` soundness violation) where SwiftUI's dead
  `_location` reads are silent. There is no ambient dispatch-context
  guessing: SwiftTUI never resolves a closure's state against whichever
  owner happens to be ambient at fire time.
- **Dynamic-property discovery sees stored properties only.** *Ratified.*
  Discovery reflects stored properties (as SwiftUI does); computed
  properties never participate in the update pass. Wrappers composed inside
  types that do **not** conform to `DynamicProperty` keep the legacy
  declaration-site slot identity: two instances of such a helper in one
  view silently share storage, now surfaced by the
  `state.duplicateSlotClaim` runtime issue. Conforming wrappers get
  path-qualified per-instance storage, and composition no longer requires
  forwarding the `line:`/`column:` init defaults the way `Namespace`'s
  shipped workaround does.
- **Generic bounds carry strict-concurrency narrowings.** *Ratified, as a
  class.* Where SwiftUI's signature has a looser generic, SwiftTUI may add
  `Sendable` or a comparison bound (`ForEach` IDs are `Hashable & Sendable`,
  `.animation(_:value:)` requires `Equatable & Sendable`, `alignmentGuide`
  closures are `@Sendable`) because view inputs cross the off-main frame
  tail under strict, unsuppressed concurrency. Recorded once for the whole
  class; individual members do not get separate entries. The keyframe
  family is in this class: `KeyframeAnimator` requires `Value: Sendable`
  and its `content`/`keyframes` closures are `@MainActor`, the scoped
  `View.animation(_:body:)`/`View.transaction(_:body:)` closures are
  `@MainActor`, `Transaction.addAnimationCompletion` closures are
  `@MainActor @Sendable`, and `KeyframeTrack` names its property generic
  parameter `TrackValue` because the `Keyframes` conformance binds `Value` to
  the root type.
- **`ForEach` over a collection binding writes back by identity; `Binding`
  collection conformances stay positional.** *Ratified.*
  `ForEach(_:content:)` and `ForEach(_:id:content:)` accept a `Binding` to a
  mutable collection and hand each row a `Binding` to its element. Row
  bindings address the current occurrence of an ID, counting duplicates from
  zero in collection order. Inserting an earlier duplicate changes which
  element that occurrence names; unique IDs provide stable element identity.
  After a reorder a write relocates by ID and occurrence, and a write whose
  occurrence has left the collection is dropped with a
  `forEach.staleElementBindingWrite` runtime issue, where SwiftUI writes
  through the captured index and can corrupt a neighbor or trap. A read of a
  departed occurrence traps with a diagnostic, matching the optional-base
  unwrap precedent. State-backed `Array`, `ArraySlice`, and `ContiguousArray`
  values keyed by a concrete stored-property `id:` path to POD or String IDs
  share an occurrence index for each stored value: construction and rebuilding
  are O(n), and subsequent row lookups are expected O(1). The generic
  `Identifiable` convenience overload cannot certify that its protocol accessor
  is stored, so it scans current data on each access. Its row currency validates
  the ID sequence as well as the collection token, preserving write detection
  without admitting an unsafe index cache. Arbitrary getter/setter bindings,
  custom collections, reference elements, other ID storage and computed ID
  paths use a current-data O(n) scan per access because they can change without a tracked value store. Repeated
  full-list reads of those sources can therefore be O(n²).
  Swift drops the contextual isolation from
  property-wrapper closure parameters, so SwiftUI's bare `{ $item in ... }`
  spelling does not compile against the isolated builder closure: the plain
  parameter is already the element binding (member access projects field
  bindings), and `{ @MainActor $item in ... }` restores the destructuring
  spelling, recorded under the strict-concurrency narrowing class. The
  `editActions:` forms are out of scope for the core package: a default
  platform edit behavior is a high-opinion surface that belongs to optional
  extension packages, because no one owns what a TUI "should feel like" the
  way a desktop platform vendor owns its idiom. `Binding` also conforms to
  `Sequence`/`Collection`/`BidirectionalCollection`/`RandomAccessCollection`
  where `Value` permits, as in SwiftUI, with two recorded differences: the
  conformances are `@MainActor`-isolated (`wrappedValue` is main-actor-gated
  here; the strict-concurrency narrowing class), and the positional
  subscript's element bindings are index-denominated with SwiftUI's exact
  retained-binding semantics, making the ID-verified `ForEach` rows the
  identity-safe tier of a deliberate two-tier story.

## Geometry and units

- **Two named coordinate domains instead of `CGFloat` geometry.** *Ratified.*
  `CellPoint`/`CellSize`/`CellRect` are the integer terminal grid (layout,
  semantic bounds, raster); `Point`/`Size`/`Rect`/`Vector` are continuous cell
  space (gestures, hover, `Canvas`, interpolation); `Pixel*` types carry host
  device-pixel provenance. `frame(width:height:)` takes `Int`, and
  `Shape.path(in:)` receives a `Rect`, not a `CGRect`.
- **`ScrollView(position:)` binds a raw cell offset, `ScrollCellOffset`.**
  *Ratified.* The offset type was renamed from `ScrollPosition` in the
  pre-launch sweep so SwiftUI's name (an identity/edge/anchor abstraction
  applied with `scrollPosition(_:)`) is no longer claimed by different
  semantics. The `ScrollView(position:)` initializer itself has no SwiftUI
  counterpart.
- **Scroll commands and observed offsets use separate APIs.** *Ratified omission.*
  Bind `ScrollCellOffset` through `ScrollView(position:)` to observe and set
  cell offsets. Use `ScrollViewReader` and `ScrollViewProxy` for identity,
  edge, and anchor commands, including unrealized indexed rows. There is no
  additional bindable `ScrollPosition` model: an offset does not uniquely name
  a visible row, and commands can outlive or fail to resolve a target. The
  proxy reports whether each command moved the offset. A future
  identity-observation API would need to define that separate contract; the
  name remains unclaimed.
- **`ScrollViewProxy.scrollTo` returns `Bool` and adds offset forms;
  `ScrollViewReader` evaluates `content` once.** *Ratified.* The `Bool`
  reports whether the command moved the offset, the fail-loud preference
  applied to imperative scrolling: `false` means that no target matched the
  ID or that the content was already in place. A command whose target or
  extent the same action adds returns `false` and resolves after the next
  layout (see <doc:Scrolling>). Cell-offset `scrollTo` overloads have no
  SwiftUI analog, and the reader's non-escaping content closure is evaluated
  once rather than kept re-callable.
- **`contentShape(_:)` is dual-denominated.** *Provisional.* Rectangular
  content shapes are cell-denominated (`CellRect`); path content shapes use
  continuous cell space.

## Layout

- **Surplus distribution floors every member at its ideal.** *Provisional.* In
  SwiftUI, text can respond *larger* than a lean offer, so equal-division
  surplus offers are safe. SwiftTUI's measure truncates instead, so in surplus
  no group member is offered below its own ideal while the group budget still
  covers the remaining ideals.
- **Deficit compresses proportionally from ideals.** *Provisional.* Surplus
  uses equal division from zero (SwiftUI's treatment of unbounded children)
  with the ideal floor; deficit keeps proportional compression so trailing
  spacers collapse before content loses rows.
- **Offers round half-up.** *Provisional.* Integer division of surplus is
  balanced across children rather than floored.
- **Centring puts an odd spare cell after the content.** *Ratified.* A view
  cannot start half a cell in, so when centring leaves an odd number of free
  cells, the view moves toward the leading or top edge and the extra cell
  falls after it. One direction everywhere keeps centred content aligned
  across containers: frames, stacks, overlays and `ZStack` centre this way,
  and so do `.position(x:y:)`, a subview that a custom layout does not place,
  and `scrollTo(_:anchor: .center)` for a target that fits the viewport of a
  `ScrollView`, `List` or `Table`. Because `.position(x:y:)` names the view's
  centre, a one-row view at `y: 5` draws on row 4 (see <doc:Authoring-Views>
  and <doc:Scrolling>).
- **Alignment guide values are whole cells.** *Gap.* `ViewDimensions` and
  guide closures see integer values. A guide that reads the centre keeps the
  centre's half cell, but arithmetic SwiftUI resolves fractionally does not:
  `{ $0.height - $0[.center] }` sits one cell past the centre, and
  `{ $0[.center] * 2 }` lands half a cell short of SwiftUI. Write
  `{ $0[.center] }` for the centre (see <doc:Authoring-Views>).
- **`Text` has a zero structural minimum on the horizontal axis.** *Ratified.*
  SwiftUI reserves the truncation minimum; in SwiftTUI a higher-priority
  flexible sibling can squeeze a `Text` to zero width. Recorded as the
  sharpest priority edge of the layout model, kept from the historical
  compression path.
- **Custom `Layout` types must be `Sendable`, with `Sendable` caches.**
  *Ratified.* The renderer can evaluate custom layouts on the off-main
  frame-tail worker.
- **`Layout` caches persist across passes.** *Ratified.* SwiftUI persists
  `Cache` values across passes through `updateCache`; SwiftTUI now matches:
  the cache bridges measurement and placement within a pass, and the
  placement-final value persists per container identity and proposal (four
  variants, least-recently-used) when the frame commits — abandoned frame
  candidates never write. A persisted cache still passes through
  `updateCache` (so the re-making default implementation observes no reuse),
  is equivalence-checked against the node it was built for, is denied when
  anything at or below the container invalidated, and is verified in debug
  builds against a fresh `makeCache` pass
  (`layout.persistedCacheDivergence`). `SWIFTTUI_PERSISTENT_LAYOUT_CACHE=0`
  restores per-pass scratch wholesale.
- **`LayoutProperties` carries `stackOrientation` only.** *Ratified.* A
  custom `Layout` declares its axis through `static layoutProperties`, and
  the container installs it before its children resolve, so `Spacer` and
  `Divider` follow a custom container exactly as they follow a built-in
  stack; `HStackLayout` and `VStackLayout` declare theirs. A layout that
  declares no orientation clears an axis inherited from an enclosing stack —
  a spacer inside a non-stack container is flexible on both axes. SwiftUI's
  further properties have no terminal meaning yet and are omitted.
- **`ViewSpacing` is per axis, not per edge.** *Ratified.* SwiftUI keeps a
  preference per edge and resolves leading/trailing through layout direction;
  SwiftTUI has no layout direction and the stack engine negotiates one value
  per axis, so `Layout.spacing(subviews:cache:)` returns horizontal and
  vertical preferences (`nil` = none; the engine then uses one cell between
  horizontal neighbours and none between vertical ones). The default
  implementation is the union of the subviews' preferences. The declaration
  is read at the stack's direct child, so a `padding` or `frame` wrapper
  around the container presents its own (empty) preference. Ratified rather
  than extended because a per-edge preference only differs from a per-axis
  one once leading and trailing can differ, which needs a layout direction;
  on the cell grid every built-in reports symmetric spacing, and
  `spacing(subviews:cache:)` is the sole author-facing writer. A per-edge
  model stays an additive change and would arrive with a layout direction,
  not before it.
- **Explicit alignment hooks are cache reads in zero-origin bounds.**
  *Ratified.* `explicitAlignment(of:in:proposal:subviews:cache:)` receives
  the container's own frame with a zero origin and returns the guide in the
  container's coordinate space, like an `alignmentGuide` closure; the
  `alignmentGuide` modifier on the container takes precedence. Both it and
  `spacing` see the cache prepared for the measured proposal (spacing: a
  fresh cache) and their mutations are discarded; the engine asks once per
  question per pass. Built-in stacks report only their plain dimensions and
  modifier guides to *their* parents — they do not aggregate child guides.
- **`ZStack` is not a stack for its children.** *Ratified (parity).* `ZStack`
  and `ZStackLayout` clear the enclosing stack axis. Direct spacers beside
  other children are layout-neutral, including their minimum lengths; a
  spacer-only ZStack fills a finite proposal. A divider outside an oriented
  stack draws horizontally, independent of the proposal's aspect ratio.
- **Engine re-entry nesting has a depth budget.** *Ratified.* A nested
  custom layout or hosted-collection (`List`/`Table`) windowing container
  re-enters the engine on the native call stack when measured, so nesting is
  budgeted rather than unbounded: trees nested past the frame-tail worker's
  offload budget of two levels run the frame tail on the main actor, whose
  truncation boundary affords 24 levels; direct engine callers and WASI keep
  the conservative four-level truncation limit (one small stack, no offload
  worker).
  Nesting past the active budget truncates with a
  `layout.customLayoutDepthLimitExceeded` runtime issue. Built-in layout is
  fully iterative (see runtime internals); this boundary is the completed
  architecture for author-code re-entry, which is synchronous by API shape
  and cannot be scheduled onto a heap work stack.
- **Measurement does not realize deferred content.** *Provisional.* Measuring
  a `GeometryReader` or an unselected `ViewThatFits` candidate does not
  realize its authored content and commits no lifecycle, task, gesture, focus,
  or semantic side effects.
- **Missing named coordinate spaces fall back to global.** *Ratified.* A
  `frame(in: .named(...))` read whose space is not present resolves in global
  coordinates and records a frame diagnostic instead of trapping; duplicate
  names keep last-writer-wins.
- **Lazy stacks estimate unseen content.** *Provisional.* Under a scroll viewport,
  `LazyVStack` and `LazyHStack` compose static content, groups, conditionals and
  multiple `ForEach` sources. Default spacing negotiates exact gaps between
  realized neighboring fragments; unseen extents remain estimates. The
  cross-axis alignment line comes from measured rows: an unseen row with a
  larger guide or cross extent moves it once measured, while each row places
  against that line alone. Logical
  elements can contribute zero or multiple fragments. A surviving visible
  fragment keeps its viewport offset through membership and estimate changes,
  subject to endpoint clamping; explicit scroll commands take precedence.
  Deleted anchors choose the next surviving fragment, then the previous one.
  Arbitrary body-dependent empty rows can require scanning the entire dataset,
  and one row's unbounded expansion must be realized in full. Observed negative
  spacing uses exhaustive layout. Source membership and allocation metadata
  remain O(N), even when body and fragment-measurement work is windowed.
  Offscreen body side effects may run less often: data loading and task startup
  must not depend on eager evaluation of offscreen bodies. Static and data-source
  fragments use viewport lifecycle transitions; remaining visible does not restart
  a fragment's task. Opaque bodies or
  modifiers hiding a `ForEach` do not acquire structural transparency.
  `List` and `Table` retain their separate row-composition contracts.
- **`padding()` is one cell.** *Ratified.* SwiftUI's unlabeled default is
  platform-adaptive; the cell is the terminal's natural quantum, and the
  literal default keeps padded layouts predictable.
- **`border` defaults to inset placement and does not affect layout.**
  *Ratified (parity).* The default occupies the content's existing outermost
  cells, aligning with SwiftUI's non-layout-affecting overlay behavior — but
  where SwiftUI strokes at sub-cell resolution and never occludes, a cell
  grid makes "inside the bounds" necessarily mean *replacing* the outermost
  content cells: a border on content with no padding overwrites its first
  and last rows and columns. A border that leaves no interior cells reports
  `layout.insetBorderOccludesContent`; partial overlap remains the inset
  contract and does not imply an authoring error. Pad the content, size the
  frame for the border, or use
  explicit `placement: .outset`, which reserves terminal cells around the
  content and grows the frame.
- **`ignoresSafeArea` takes the edge set positionally.** *Ratified.*
  SwiftUI's first positional is `SafeAreaRegions`; terminal safe areas have a
  single region, so the positional parameter is the edge set. The labeled
  `edges:` spelling also compiles.
- **`safeAreaInset` is a single `Edge`-typed overload with `spacing: Int`.**
  *Ratified.* SwiftUI's two axis-typed overloads collapse into one; spacing
  is whole cells and defaults to `0`.
- **`Spacer(minLength:)` is a non-optional `Int` defaulting to `0`.**
  *Ratified.* SwiftUI's `CGFloat?` `nil` means "system default spacing",
  which has no terminal value; `Spacer()` reserves nothing until siblings
  leave room.

## Collections and selection

- **Tree-forward, keyboard-first collections.** *Ratified.* `List`,
  `OutlineGroup`, and `Table` lean toward structural, keyboard-first
  navigation rather than touch-scrolling ergonomics. This is one of the
  vision document's deliberate terminal-native deviations.
- **`Table` takes column values, not a column builder.** *Ratified.* SwiftUI's
  `Table` uses `@TableColumnBuilder` with per-column cell closures keyed into
  row values. SwiftTUI takes `[TableColumn]` metadata plus positional row
  cells. This is the `Tab(...)` stance applied to columns: structured value
  metadata gives deterministic terminal text and avoids resolving per-cell
  label trees for chrome.
- **Column widths are a monotonic high-water mark.** *Ratified.* Source-backed
  automatic columns widen when a wider row enters the viewport and do not
  narrow while element IDs are stable. A column does not move as rows scroll
  through it.
- **Selection requires an explicit `.tag`.** *Provisional.* Rows without a
  usable tag render but are unselectable, and the runtime reports an issue.
  Selection is a typed value binding; deriving tags implicitly could silently
  bind the wrong value, and the fail-loud diagnostic matches the framework's
  general preference for reported issues over silent inference.
- **`List` adds `selection:onActivate:`.** *Ratified.* SwiftUI's
  `List(selection:)` only binds selection; activation arrives through taps or
  `onChange`. SwiftTUI retains its terminal-specific activation callback
  rather than adopting SwiftUI's unrelated sort/customize surface.
- **`Picker` options are scraped to text.** *Ratified.* Option content is
  extracted into labeled option values. An unmodified tagged `Text` value is
  represented losslessly. Option-level disabled state and assistive label
  overrides are preserved. Arbitrary structure and unsupported modifiers keep
  their extracted text and tag routing, but emit one deduplicated
  `picker.unrepresentableOptionContent` runtime issue naming the option
  identity instead of degrading silently. Terminal option rows are
  single-line text by construction, and structured option metadata keeps every
  picker style deterministic, the same trade recorded for tab labels.
  `PickerOption("Label", value: value)` provides an explicit metadata-only
  declaration for model-driven options without authoring arbitrary row content.
- **`TabView` resolves only the selected body.** *Ratified.* Resolving only
  the visible tab keeps resolve and commit cost proportional to the visible
  surface, which matters more on a terminal than in SwiftUI's retained scene
  graph. Authored `@State`, including owned model references, is archived
  and restored before reselection evaluates the body (see <doc:Dormant-Tab-State>).
  View lifecycle tasks and observation registrations depart and restart on
  activation. Unsupported direct runtime-handle values report
  `tab.dormantStateUnsupportedValue`. Removing the tab or replacing its owner
  releases its archive.
- **`listRowBackground` takes a non-optional `ShapeStyle`.** *Ratified.*
  SwiftUI takes a `View?` and accepts `nil`. Terminal row backgrounds are
  cell paints, not arbitrary views; clearing is expressed by not applying the
  modifier, and widening to an optional stays additive.
- **List rows and table cells default to one line; authored limits are
  honored.** *Ratified.* The single-line default is terminal-native: it is
  load-bearing for the windowed visible-layout math. What no longer happens
  is destruction or clobbering of authored values: an authored or ambient
  `lineLimit`/`truncationMode` reaches hosted rows and cells (rows grow to
  their measured height, and the payload boundary carries the attributes for
  flattened text). Hosted section headers and footers also retain their
  authored limits and measured heights. Low-level flattened
  `ListPayload`/`TablePayload` text remains a
  *Ratified* single-line representation. Use hosted `List` rows and `Table`
  cells for multiline content: their measured heights drive placement, chrome,
  and semantics together. Inside a `ScrollView`, a row keeps its last measured
  height after it scrolls out of the realized window, so the content extent
  and the rows around it stay put; a row never realized counts as one line
  until it is, the same estimate lazy stacks make. Maintaining a second
  multiline text layout inside flattened payload rendering is deliberately
  omitted.

## Controls and text

- **`Slider` requires `in:`, and `Double` sliders are continuous by
  default.** *Ratified.* SwiftUI defaults the range to `0...1`; SwiftTUI
  requires it. `step:` defaults to `nil` on the `Double` forms (track drags
  snap to a fine span-derived quantum and arrow keys move about a tenth of
  the span, matching SwiftUI's continuous default for the most
  SwiftUI-shaped call) while the `Int` forms keep `step: 1`.
- **`scaledToFit()` / `scaledToFill()` are `Image`-only and imply
  `resizable()`.** *Ratified.* The `View`-level versions require an
  aspect-ratio layout pass that cell layout does not model. The `Image` forms
  set `isResizable` because a non-resizable scaled image has no terminal
  meaning. An image whose source cannot be resolved measures zero and
  reports an `image.unresolvedSource` runtime issue rather than failing
  silently.
- **Emphasis is `Text`-scoped, with SGR extensions; decorations propagate
  ambiently.** *Ratified.* `bold()` and `italic()` return `Text` (glyph
  attributes with no `View`-level variants), and the SGR set adds `faint()`
  and `blink()` with no SwiftUI analog. `underline()` and `strikethrough()`
  exist at both levels, matching SwiftUI: the `View` forms are environment
  writes that every descendant text run stamps where its own value styling
  is unset, and a directly-styled `Text`, including an explicit
  `.underline(false)` clear, wins over the inherited style (verified
  against macOS SwiftUI, 2026-08-05).
- **`lineLimit`/`truncationMode`/`textWrappingStrategy` are environment
  values with SwiftUI's replacement semantics.** *Ratified (parity).* The
  `View` modifiers write public `\.lineLimit`/`\.truncationMode` (and the
  SwiftTUI-only `\.textWrappingStrategy`): the innermost write wins,
  `lineLimit(nil)` clears an inherited limit, and the raw authored value
  rides the environment while text layout clamps non-positive limits to one
  line, each verified against macOS SwiftUI. Text-run leaves (`Text`,
  `Link`) stamp the effective values into node metadata at resolve time
  because the fused frame tail cannot read the environment. `TextEditor`
  opts its body out (its movement map wraps at the measured content width,
  and SwiftUI's `TextEditor` ignores an ancestor limit too);
  `TextFigure` ignores all three (preformatted banner output).
- **`Text.cellBackground(_:)` paints the text's own cells.** *Ratified.*
  Renamed from `backgroundStyle(_:)` in the pre-launch sweep: SwiftUI's
  `backgroundStyle(_:)` is an environment write with different semantics,
  and that name is no longer claimed. The paint travels with the fragment
  when interpolated into rich content.
- **`Text` is `Equatable`, `Hashable`, and `Sendable`.** *Ratified.*
  Equality includes authored styles and rich fragments. Hashing uses the
  textual structure; style-only differences may collide and are distinguished
  by equality, as permitted by `Hashable`.
- **`Image(fileURLString:)` names its input honestly.** *Ratified.* The
  initializer takes a `file://` URL *string* (parsed, host form and
  percent-encoding included); the earlier `fileURL:` label promised a URL
  value while taking a `String`. Plain paths use `init(path:)`.

## Focus and commands

- **Focus traversal is geometry-aware and wraps.** *Ratified.* Focus starts at
  the top-most control nearest the leading edge; Tab moves forward in layout
  order and wraps back to the beginning. Traversal policy uses geometry, not
  only a linear order. Wrapping is the terminal-native reading: there is no
  surrounding native UI for focus to escape to, so the chain cycles instead
  of ending.
- **The `List` focus highlight is row-shaped.** *Ratified.* The active row
  receives focused chrome and the container stays neutral, where SwiftUI
  focuses the container. Row-level chrome is the restrained-chrome default: a
  container-wide highlight would repaint the whole list to say what the row
  already says.
- **`keyboardShortcut` is replaced by the command surface.** *Provisional.*
  There is no `keyboardShortcut(_:)` or `KeyEquivalent`. Key bindings are
  authored with `keyCommand` and `paletteCommand` on the `ActionScope`
  surface, dispatched shallowest-wins along the focus chain, with
  modifier-less bindings framework-reserved.
- **`onSubmit` takes no `of:` triggers; `submitLabel` is omitted.**
  *Ratified.* `onSubmit(_:)` runs when Return submits a focused `TextField`
  or `SecureField`; a `TextEditor` inserts a newline and never submits, and
  a modified Return (any modifier bits) never submits. Every enclosing
  `onSubmit` action runs, innermost first, and `submitScope(_:)` stops
  submissions from propagating further up, which is SwiftUI's documented
  composition. The `of: SubmitTriggers` parameter is not implemented
  because `.text` is the only trigger a terminal can have (there is no
  `searchable` surface); adding the labeled form later is additive.
  `submitLabel` is omitted because there is no software keyboard whose
  Return key could be relabeled; the modifier would be inert theater, the
  same reasoning recorded for `onKeyPress` phases. Without an enclosing
  `onSubmit`, Return keeps its default routing.
- **Move and exit commands report consumption.** *Ratified.*
  `onMoveCommand` handles unmodified arrow keys and `onExitCommand` handles
  unmodified Escape on the focused hosting chain. Both return `KeyPressResult`:
  `.handled` consumes the command and `.ignored` permits handlers nearer the
  focus and then default navigation or dismissal. Enclosing handlers run first.
  Sibling scopes do not receive it.
  This follows the terminal-native `onKeyPress` contract rather than SwiftUI's
  Void-returning command callbacks.
- **`onKeyPress` is reshaped end to end and is the canonical key API.**
  *Ratified.* The closure is labeled `perform:`, matching is a
  `KeyPressMatch` value with terminal-native statics such as `.arrowUp`, and
  there is no `phases:` parameter. A terminal byte stream delivers complete
  key events, with no down/up/repeat phases to observe and no physical
  keyboard state to match against, so SwiftUI's phase surface would be
  unimplementable theater. The name stays because the role matches: this is
  where key handling is authored.
  Enclosing handlers intercept before focused content, matching native SwiftUI
  observations; built-in control behavior runs after authored handlers decline.
- **`\.openLinkAction` stands where SwiftUI has `\.openURL`, and environment
  verbs return `Bool`.** *Ratified.* The rename marks the changed contract
  (`LinkDestination` values, terminal link delivery), and `Bool` returns,
  here and on `\.resetFocus`, report whether any handler consumed the verb:
  the fail-loud preference applied to environment actions. No `\.openURL`
  alias ships.
- **Toolbar items are value metadata, hoisted by preference.** *Ratified.*
  `toolbarItem(_:)` takes a `ToolbarItemConfig`; there is no `ToolbarItem`
  view or `@ToolbarContentBuilder`. This is the third instance of the
  structured-metadata stance recorded for `Tab(...)` and `Table` columns:
  value metadata gives deterministic terminal chrome without resolving label
  trees.

## Presentations

- **Alerts and confirmation dialogs queue first-in, first-out.** *Ratified.*
  Sheets, full-screen covers, popovers, and menus stack as independent
  surfaces; prompts queue, and only the oldest active prompt is visible.
  SwiftUI leaves concurrent-presentation behavior largely undefined. Escape
  dismisses the most recently activated *visible* presentation across
  families, so a queued prompt cannot intercept dismissal from a visible
  surface.
- **`fullScreenCover` has no chrome.** *Ratified.* It occupies the complete
  terminal proposal with no header, inset, border, or implicit close button:
  the vision document's restrained-chrome default applied to the modal
  family.
- **`onDismiss` is observation, not command.** *Ratified.* It runs once after
  a committed activation disappears: for state writes, Escape, prompt and
  built-in actions, toast expiration, item-ID replacement, and removal of the
  presenting subtree alike. This is the presenter-side half of the dismissal
  stance; see <doc:Dismissal-Is-Data>.
- **Prompt actions dismiss, except beside a member-projected binding.** *Gap.*
  Every `alert` or `confirmationDialog` action dismisses its prompt after it
  runs, as in SwiftUI, unless the action took over the presentation: it
  cleared it, presented a different item, or wrote the state behind the
  binding, for instance to keep it presented. A projection of a stored member
  of a `@State` struct, such as `$model.show` or `$model.item`, counts the
  whole struct as that state, so an action that writes any other member of
  `model` also keeps the prompt presented, and `onDismiss` does not run.
  Clearing the binding in such an action dismisses the prompt (STUI-1371).
- **Item presentations refresh on same-ID replacement.** *Ratified.* Replacing
  a presented item with an equal-ID value refreshes mounted content without
  losing state; changing the ID tears down and remounts. This is the
  framework's entity-identity model applied to presentation.
- **Extra presentation families and forms.** *Ratified.* `toast` and
  `popoverTip` have no SwiftUI equivalent. The item-driven `alert` and
  `confirmationDialog` forms are recorded as intentional data-model
  extensions, not claims that SwiftUI has the same labels; titled sheet forms
  mirror SwiftTUI's existing titled Boolean sheet.
- **Floating menus follow their source control.** *Ratified.* The non-modal
  surface opens below its source, flips above near the viewport's lower edge,
  and clamps horizontally to the viewport. Inline styles keep inline layout.

## Gestures and input

- **Cell-denominated gesture defaults.** *Ratified.* `DragGesture.minimumDistance`
  defaults to `0` cells (SwiftUI: 10 points), and
  `LongPressGesture.maximumDistance` defaults to `0` cells (SwiftUI: 10
  points). These are terminal-faithful defaults: any continuous cell
  movement is meaningful, and callers pass positive values to allow pointer
  drift. Velocity is reported in cells per second.
- **Tap timing is explicit.** *Provisional.* A single tap has no timing
  component: one on-target down-and-up fires it for any press duration,
  because terminals have no OS-level tap coalescing. Multi-tap sequences fail
  if the next tap misses the public 350 ms `TapGesture.interTapWindow`.
- **A claiming high-priority gesture suppresses controls.** *Ratified.* Once a
  high-priority recognizer claims the pointer stream, sibling recognizers do
  not receive it and a descendant control does not activate;
  `simultaneousGesture` is the explicit exception. A control action firing after
  another recognizer has claimed its stream would defeat exclusive arbitration;
  authors who want both effects should choose simultaneous composition.
- **`GestureMask` applies at registration time.** *Ratified.* The exact
  ancestor-suppression scope chain participates in retained-reuse currency, so
  a live mask flip narrowly re-resolves and republishes gesture-bearing
  descendants as a from-scratch build would. Modifier levels stacked at the
  exact masking identity remain self gestures; strict descendant identities
  are subviews. The mask governs gesture recognizers, not hover handlers or
  control activation.
- **`DragGesture.Value` and `SpatialTapGesture.Value` carry extra fields.**
  *Ratified.* Drag values add pointer provenance and the sampled `path` for
  the current gesture (with a documented lifetime); spatial tap values add a
  `PointerLocation`. Terminal pointer quality varies by host, so values carry
  their provenance the same way `PointerInputCapabilities` surfaces input
  quality: as metadata for optional precision affordances.
- **`onPointerHover` replaces `onHover`/`onContinuousHover`.** *Ratified.* One
  modifier delivers `HoverPhase` values carrying continuous cell-space
  points; neither SwiftUI spelling exists.
- **`onScrollWheel` exists; SwiftUI has no equivalent.** *Provisional.*
- **Cell-only terminals synthesize pointer locations.** *Ratified.* Where a
  host reports only cell coordinates, the runtime supplies the cell center as
  the continuous location; native, web, and terminal-pixel hosts can carry
  true sub-cell positions. Use these for optional affordances; layout stays
  cell-based.

## Shapes and drawing

- **`Shape` conformance is dual.** *Ratified.* Conform with SwiftUI-style
  `path(in:)` *or* with an analytic `geometry` primitive; the two are
  bridged. The five analytic primitives carry exact, fixture-pinned cell
  output and cell-aspect correction that sampled paths cannot promise; see
  <doc:AspectCorrectShapes>.
- **`trim(from:to:)` measures the outline on screen.** *Ratified (parity).* Start
  points and direction match SwiftUI as measured: a `Rectangle` starts at its
  top-leading corner, a `RoundedRectangle`, a `Circle`, an `Ellipse` and a
  `Capsule` at the middle of their trailing edge, all clockwise. A fraction is a
  share of the outline's length in cell widths, with a vertical cell counted as
  the snapped cell aspect ratio, so a quarter is a quarter of the way round on
  screen. A stroke is trimmed at raster time, so the analytic primitives keep
  their cell-aspect correction. A trimmed fill takes the custom-path route: it
  stretches to its frame and its interval does not animate smoothly. A trimmed
  shape's `path(in:)` is that filled outline, so a trimmed `Circle`'s path
  stretches to a non-square rect where SwiftUI's stays inscribed.
- **No path/vector transform adapters yet.** *Provisional.*
  `offset`, `rotation`, `scale`, and `transform` shape
  adapters are absent. SwiftTUI's continuous cell-space paths can support
  additive transforms before rasterization, with the result quantized at the
  cell boundary; they are an open direction, not part of the current API.
- **Strokes are one cell wide.** *Ratified.* SwiftUI's `lineWidth: 1` is a
  hairline, and the thinnest ink a cell holds is a line glyph, so a cell grid
  has no line width to set. There are no `lineWidth:` stroke overloads, and
  `StrokeStyle.lineWidth` is deprecated. Authors select apparent weight through
  the glyph palette via `borderSet`. A thick border is a fill: fill a shape,
  and fill a smaller one inside it with `inset(by:)`.
- **Dash lengths are cell widths, measured round the outline.** *Ratified.*
  SwiftUI measures `dash` and `dashPhase` in points. SwiftTUI measures them in
  cell widths along the stroke's outline. A cell on a vertical run counts as the
  cell aspect ratio, snapped to the nearest half, so a dash is the same physical
  length on every edge and two terminals with slightly different fonts dash
  alike. A dash end inside a cell draws a half-line glyph; the double palette
  has none and dashes in whole cells. Curved and custom-path strokes dash in
  Braille dots, in the same unit. An unpainted segment leaves its cells as
  they were. Start points and direction match SwiftUI as measured: a `Rectangle`
  and a view's `border` start at the top-leading corner, a `RoundedRectangle` at
  the middle of its trailing edge, both clockwise.
- **`AngularGradient` follows SwiftUI as measured.** *Ratified (parity).* Zero is
  at three o'clock and angles increase clockwise. A span of less than one turn
  leaves a missing area that splits at its midpoint between the last color and
  the first, a span of more than one turn draws its last complete turn, and a
  negative span runs counter-clockwise. Angles are geometric: measured in
  aspect-corrected cell space, so a quarter turn is a quarter turn on screen. A
  border painted with one animatable style animates it, as a shape stroke does.
- **`border` takes a `StrokeStyle`.** *Ratified.* SwiftUI's `border` takes a
  `width:`. A cell grid has no line width, so SwiftTUI's takes the stroke style
  that a shape stroke takes: glyph palette, join, dash and dash phase. A border
  and a rectangle stroke with the same style draw the same cells.
- **Line strokes that share a cell join.** *Ratified.* SwiftUI composites
  strokes at pixel resolution, so overlapping lines simply overlap. A cell holds
  one glyph, so SwiftTUI draws the glyph for the union of the lines in it: a
  `Divider` that runs into a border ends in `├`, and two lines that cross draw
  `┼`. The junction takes the color of the stroke drawn last. `Text`, the
  half-block palettes and Braille strokes do not join. See <doc:Shapes>.
- **`lineJoin` is `.miter` or `.round`.** *Ratified.* `.round` draws the arc
  corners where the glyph palette has them, which is the light weight only. A
  `RoundedRectangle` draws them with either join, and the size of its
  `cornerRadius` has no other effect. No glyph draws a bevel.
- **Arcs use explicit angle and sweep contracts.** *Ratified.* `Angle`
  stores unnormalized radians and offers degree conversion. `Path.addArc`
  connects the current pen to its start and emits cubic segments of at most
  90 degrees. `clockwise` decreases the angle, which appears counterclockwise
  on the terminal's downward-y axis. Equal endpoints add nothing; an authored
  difference of at least one turn adds one complete circle. Invalid inputs
  leave the path unchanged.
- **`clipShape(_:)` clips rendered cells and image placements.** *Ratified.*
  Masks use the same cell-center coverage as shape fills, including custom
  paths, fill rules and geometric insets. Nested masks intersect. Wide glyphs
  require their full cell span to be covered. Layout and hit-test regions
  stay unchanged; `contentShape` controls interaction separately. Frames
  containing shape masks and images rasterize afresh to preserve ordering of
  split image placements; cell-only masks support incremental rasterization.
- **Consecutive clip masks or opacities share one animation scope.**
  *Provisional.* A `clipShape(_:)` mask or an `opacity(_:)` animates under
  the transaction in effect where the modifier is applied, not under a
  `transaction(_:)` or `animation(_:value:)` applied to the content inside
  it. Both merge into the content's node, which holds one animated value for
  its masks and one for its opacity. Consecutive `clipShape` masks share
  their value, so when a transaction modifier separates two of them, the
  outermost mask's transaction decides for both. Consecutive opacities
  multiply into their value, and the innermost opacity's transaction decides
  for the product, so an opacity applied around content that already has an
  opacity under another transaction follows that inner transaction. Control
  styles wrap their labels in an opacity of their own, which therefore never
  takes over the timing of an opacity in the label.
- **Compatible paths morph their anchor and control points.** *Ratified.*
  `Path` conforms to `Animatable`. Paths with identical ordered element kinds
  and finite coordinates interpolate inside an animation transaction;
  incompatible topology snaps to the target. Empty and collapsed paths retain
  their authored topology. `interpolated(to:progress:)` exposes the same rule
  with clamped progress and exact endpoints.
- **`Shape` does not refine `Animatable`; a shape opts in.** *Provisional.*
  In SwiftUI every `Shape` is `Animatable`. Here `Shape` refines `View` only,
  and a shape whose `path(in:)` should be evaluated for each frame of an
  animation adds the `Animatable` conformance itself, with a `nonisolated`
  `animatableData`. `fill`, `stroke`, `strokeBorder` and `clipShape` look
  the conformance up when they are applied, and such a shape is then
  evaluated with interpolated data on every frame. A shape without the
  conformance morphs as the entry above describes. Three things follow.
  Generic code constrained to `Shape` cannot use `animatableData`. The
  shapes that `trim(from:to:)` and `inset(by:)` return are not `Animatable`
  themselves; they animate as the shape they wrap does, and neither the trim
  interval nor the inset is part of the animated data. The built-in shapes
  do not conform, so a corner radius changes at once. Making `Shape` refine
  `Animatable` would change the requirements of a protocol the compatibility
  policy protects, so it is not done within a major version.
- **Custom shapes stretch; built-ins inscribe.** *Ratified.* A custom
  `path(in:)` shape fills its frame, while `Circle` stays round by inscribing
  the short axis; both are recorded as consequences of the cell grid, together with
  sub-cell quantization of custom paths versus bit-exact primitives.
- **`FillRule` defaults are coherent.** *Ratified.* Path rendering and
  `Path.contains` both default to non-zero winding. Authors can request
  `.evenOdd` explicitly for both rendering and hit testing. Both close each
  open subpath, so a fill, a clip mask and a hit test agree on its region.
- **`Canvas` prefers value drawings.** *Ratified.*
  `Canvas(SomeCanvasDrawing())` is the recommended form because value
  drawings compare structurally across rerenders; the SwiftUI-shaped closure
  form compares by identity. An extra `init(grid:_:)` hands SwiftUI-habit
  code the size alongside the context.
- **`Canvas` authors fractional cell coordinates and rasterizes grid samples.**
  *Ratified.* `Point` and `Rect` drawing operations quantize only at the selected
  `CanvasGrid` boundary. `GridSample` and direct `CellPoint` writes remain
  explicit escape hatches for sample and terminal-cell operations.

- **`colorEffect`, `distortionEffect` and `layerEffect` take Swift cell shaders.**
  *Ratified.* SwiftTUI preserves SwiftUI’s modifier names and enable switch.
  SwiftUI accepts Metal shaders operating on pixels. Here a Swift function
  changes a glyph’s paint, maps an output position to its source column, or
  gathers samples from an immutable layer. Distortion and layer shaders
  declare their read reach in columns and rows. Inputs include full glyphs,
  continuation columns, independently painted ink and paper, decorations and
  links. Each modifier also accepts a trailing closure. See <doc:Cell-Effects>.

- **A view can transform earlier paint with `backdropEffect`.** *Ratified.*
  This SwiftTUI companion modifier has no SwiftUI counterpart. The shader
  receives lower cells within a selected drawing region before the view paints.
  An explicit compositing group limits which lower layers it can see.
  See <doc:Cell-Effects>.

- **A view can shade its change of placement.** *Ratified.*
  SwiftTUI's `placementEffect` receives parent-relative layout rectangles and
  the progress of the transaction that moved the mounted view. SwiftUI has no
  corresponding cell-placement modifier. See <doc:Cell-Effects>.

- **A border can shade its own stroke.** *Ratified.* The stroke-style border
  overload accepts a cell-layer shader. It preserves the position of the
  original stroke in the drawing order. See <doc:Cell-Effects>.

## Animation and transitions

- **Custom animation state accepts legacy string keys.** *Provisional.*
  `AnimationState` supports typed `AnimationStateKey` subscripts. The deprecated
  string subscript retains separate storage for existing animations.

- **`Int` animates with truncating scale.** *Ratified.* `Int` conforms to
  `VectorArithmetic` with truncate-toward-zero scaling, so a delta of one
  jumps at the end of the curve. Terminal cell coordinates are
  integer-quantized; callers needing sub-cell precision use `Double`.
  Keyframe tracks over `Int` step the same way; prefer `Double` tracks and
  round in the content closure.
- **Animation and keyframe durations are `Duration`.** *Ratified.*
  `Animation`, the keyframe family (`LinearKeyframe`, `CubicKeyframe`,
  `SpringKeyframe`, `KeyframeTimeline.duration`, `value(time:)`), `Spring`,
  and `Animation.logicallyComplete(after:)` take Swift `Duration` values
  where SwiftUI takes `TimeInterval` seconds.
- **Keyframe content does not animate implicitly, and reduce motion snaps a
  triggered or non-repeating keyframe animation to its end value and rests a
  repeating one at its initial value.** *Ratified.* `KeyframeAnimator`
  writes every sample under a `disablesAnimations` transaction, so an
  enclosing `withAnimation` scope or `.animation(_:value:)` never layers a
  curve on the keyframe-driven values; transitions inside keyframe content
  are suppressed as a consequence. A trigger change under reduce motion
  writes the end value at once, a `repeating: false` run started on
  appearance shows its end value from its first frame, and repeating mode
  starts no task.
- **`Transaction` residue: `isContinuous` not consumed and
  `TransactionKey.Value` narrowed.** *Ratified.* `Transaction` carries
  animation intent, `disablesAnimations`, `isContinuous`, `tracksVelocity`,
  custom `TransactionKey` values, and completions added with
  `addAnimationCompletion(criteria:_:)`. `AnimationCompletionCriteria.logicallyComplete`
  fires when every curve reaches its logical endpoint (or its
  `logicallyComplete(after:)` instant), while `.removed` waits for a
  retained removal overlay to leave the tree. For non-removal animation they
  coincide. `TransactionKey.Value` requires `Hashable & Sendable` where
  SwiftUI leaves the associated type unconstrained (the environment-`Sendable`
  narrowing precedent; values cross the off-main frame tail and participate
  in reuse comparisons). `isContinuous` is author-facing metadata: the
  framework neither sets nor consumes it, and a SwiftUI probe (2026-08-05)
  showed SwiftUI does not auto-set it on drag updates either. A completion
  added by a resolve-time `.transaction(_:)` transform has no scope to fire
  in and is ignored.
- **Retargeted built-in springs carry velocity (flag).** *Ratified.* A
  spring retargeted mid-flight continues with the outgoing curve's velocity
  instead of restarting at rest, and writes made under
  `Transaction.tracksVelocity` seed the next spring on the same value.
  `SWIFTTUI_ANIMATION_VELOCITY=0` restores the at-rest restart for one
  release.
- **Interrupting a timing curve.** *Ratified.* A linear or easing curve
  retargets property slots and `Animatable` data from their current sample.
  The new timing curve sets the direction and speed from that instant.
  SwiftUI blends out the outgoing velocity. SwiftTUI reserves velocity
  handoff for springs so the selected timing curve keeps its specified shape.
- **Two animation channels on one property in a transition body.** *Ratified.*
  A resolved view stores one value for each draw property. When a conformer's
  body and a phase modifier or built-in effect both animate that property,
  their contributions merge on that view. Put either effect on a wrapper to
  animate both contributions independently, including multiplicative opacity.
- **A custom `Animatable` view or modifier animates by running its body
  again.** *Ratified.* When the `animatableData` of a view or a view modifier
  changes inside an animation, SwiftTUI interpolates the data and evaluates
  the conformer's body on every frame with the sample, as SwiftUI does. The
  terminal-specific part is the cost: each sample evaluates the body and
  every view it builds, a modifier's content included, though no view
  outside that subtree. What the body writes for a sample is applied as it
  is. The differences from SwiftUI are these. `animatableData` is declared
  `nonisolated` on a view or a modifier, which are main-actor types (one more
  member of the narrowing class above). `AnimatableModifier`,
  `GeometryEffect` and the `@Animatable` macro are not provided: conform a
  `ViewModifier` to `Animatable` and write `animatableData` by hand. A
  spring delivers values beyond the two ends of the animation, as in
  SwiftUI, and the body receives them unclamped. On the frame where a new
  animation reaches a value that is already animating, the properties the
  body writes hold their previous value for that one frame, while the data
  itself continues without a step. A `transaction(_:)` modifier that sets an
  animation for every update, applied above the conformer, animates what the
  body writes for each sample as well, so the result trails the data; scope
  such a modifier with `animation(_:value:)` or `transaction(value:_:)`
  instead. A conformer inside the rows of a lazy stack gets its new value at
  once. A conformer inside
  a custom `Transition` body animates through the insertion and the removal;
  the transition entry below has the rules.
- **Scoped `body:` forms include environment-carried foreground and tint.**
  *Ratified.* `View.animation(_:body:)` and `View.transaction(_:body:)`
  scope the transaction to modifiers that create a node (`offset`,
  `position`, `frame`, `padding`, `border`) or decorate the placeholder node
  (`opacity`, draw effects), and animatable `foregroundStyle` and `tint`
  writes that flow through the environment. Each style keeps its authoring
  transaction across the placeholder restore; a closer style writer in the
  base view takes precedence. Nested scopes keep their own timings, and a nil
  scoped animation leaves the base view's outer animation intact.
- **Custom `Transition` bodies animate on insertion and on removal, with the
  `Animatable` views and modifiers in them; parts of SwiftUI's behaviour are
  missing.** *Gap.* SwiftTUI ships
  the built-in `AnyTransition` opacity, move, offset, scale, combined, and
  asymmetric effects. Scale preserves layout and changes placed bounds around
  its `UnitPoint` anchor; cell extents round to whole cells and clip content
  laid out at its identity size. SwiftTUI does not accept an arbitrary view
  body and then silently discard unsupported modifiers.
  The `Transition` protocol, `TransitionPhase`, `TransitionProperties`,
  `View.transition(_:)` for any `Transition`, `AnyTransition.init(_:)`,
  `AnyTransition.modifier(active:identity:)` and the concrete transition types
  exist with SwiftUI's names. A custom body is resolved in
  `TransitionPhase.identity` while its view is present, and every modifier it
  applies there is rendered.
  *The remaining gaps.* Each is described below. A view only one phase has
  does not cross-fade, and a changed `Text` string does not either. A removal
  draws its `didDisappear` body without mounting it.
  An edge-relative move and a scale have no form inside a custom body. A body
  that places `content` or a conformer inside a view that resolves during
  layout does not animate there, and a conformer modifier around several
  views that adds none of its own does not animate its data. A transition
  with a body on several views erased by an `AnyView` or passed as the
  `content` of a `ViewModifier` takes them as one
  view. A combination
  plays one animation where SwiftUI animates each part with its own. The rest of this entry is how
  transitions work here by decision: the departing content is torn down when
  the removal starts, `content` placed twice mounts twice, and no transition
  plays under reduced motion.
  *`Animatable` in a body.* A view or a view modifier of the body that
  conforms to `Animatable` receives interpolated `animatableData` on every
  frame of the transition, as in SwiftUI: on insertion from the data the
  `willAppear` body gives it to the data of the `identity` body, and on
  removal from the data on screen to the data of the `didDisappear` body.
  `AnyTransition.modifier(active: M(progress: 0), identity: M(progress: 1))`
  so delivers `progress` between 0 and 1 for the whole transition, both ways.
  A spring with bounce delivers values above 1 on the way in and below 0 on
  the way out, and nothing clamps them. A removal that interrupts an
  insertion, and a re-insertion that interrupts a removal, continue the data
  from its current sample, and a spring keeps its velocity. With no curve
  the conformer is evaluated once, with the `identity` data, and a removed
  view leaves at once. A body that returns several views is inserted and
  removed one view at a time, and each conformer goes with the view that
  holds it: the view it wraps or is part of. The conformer animates under
  that view's transaction, and does not animate when that view's transition
  does not play. The views of one body that leave together stay on screen
  until its conformers have settled, and a view of the body that leaves by
  itself leaves the conformers of the others as they are.
  The differences from SwiftUI are these. On insertion the conformer is in
  the live view: its body runs again for each frame, with the content it
  hosts, and on the frame of the insertion it runs more than once (with the
  `identity` data when the view is built, then with the data the transition
  starts from, which is what the frame shows). On removal the conformer is
  in the `didDisappear` body, which SwiftTUI evaluates again, outside the
  view graph, for each frame the removal draws; a body with no conformer is
  evaluated once. The frame on which a removal ends draws nothing, so on the
  way out the conformer's last evaluation is with its last sample, not with
  the `didDisappear` data itself. A conformer and another part of the same
  transition do not both animate one property of one view. When the
  conformer's body writes a property (an opacity, say) of the view on which
  a plain modifier of the body gives the same property a value that differs
  between phases, the view has one merged value: on insertion the plain
  modifier's part takes its `identity` value on the second frame, and on
  removal the conformer's part of that property is not drawn as it changes.
  The same holds when a conformer writes the opacity of the view the
  transition is attached to in a combination whose built-in part fades: on
  insertion the built-in fade stops on the second frame, and on removal the
  built-in fade plays over the opacity the conformer had on screen. Write
  different properties, or put one of the two on a wrapper view. A conformer
  that the body places inside a `GeometryReader` or a lazy container
  resolves during layout and gets its destination data at once. So does a
  conformer modifier around several views that adds no view of its own (a
  modifier on a `Group` whose body only sets a style, say): the styles it
  writes still animate as values of each view. A shape that
  conforms to `Animatable` is a value the engine interpolates, so a body's
  `clipShape`, `fill` or `stroke` of such a shape is evaluated on every frame
  of an insertion and of a removal, and no view is evaluated for it.
  *Insertion.* When a view with a custom body is inserted under an animation,
  it appears through the body of `willAppear` and moves to the body of
  `identity`, as in SwiftUI. The rendered view tree is the `identity` body
  from the first frame, and each value the engine can interpolate starts at
  the value the `willAppear` body gives the same view. Those values are
  opacity, the foreground style and the tint (on the body's views and on the
  views of the content that inherit them), shape fill and stroke styles
  (`background(_:)` with a style is one), border styles, padding, offset,
  position, frame width and height, the path of a shape and of a `clipShape`
  when both phases have the same path elements, the data of a shape that
  conforms to `Animatable`, the data of a view or a modifier that conforms
  to `Animatable`, a stroke's dash phase, and a stroke's trim. A `Text`
  under a `contentTransition` rolls from the `willAppear` string, as it does
  for any change. A value the engine cannot
  interpolate (a blend mode, a text attribute, a string with no content
  transition, an environment value, a modifier that is present in one phase
  only) shows its `identity` value from the first frame. SwiftUI does the
  same for values it has no animation for; it cross-fades a changed `Text`
  string by default, which SwiftTUI does not. A wrapper the body places inside
  a `GeometryReader` or a lazy container resolves during layout, so it does
  not animate from its `willAppear` value. A custom body plays where a
  built-in transition plays: a view that appears together with its container
  plays no transition.
  *Removal.* When a view with a custom body is removed under an animation, it
  leaves through the body of `didDisappear`, as in SwiftUI. The rendered view
  tree is the `didDisappear` body from the first frame of the removal, and
  each value the engine can interpolate (the list above) starts at the value
  on screen. A value it cannot interpolate shows its `didDisappear` value from
  the first frame and holds it, which is what SwiftUI does. The removal lasts
  until the last value it animates settles and the built-in effects of a
  combination, if any, have ended. An animation of the body that was already
  running toward a value the removal does not change (the rest of an
  insertion, a view that pulses) plays on in the departing view and ends with
  it. A body with nothing to interpolate is gone on the first frame, as
  SwiftUI tears such a view down at once. With no
  curve (no animation, `animation(nil)`, a disabled transaction, reduced
  motion, the stable-output policy) the view leaves at once.
  *The departing content is torn down when the removal starts.* This differs
  from SwiftUI, which keeps the view alive until its removal ends. On the
  frame that starts a removal SwiftTUI cancels the view's tasks, runs
  `onDisappear` and drops its state, for a custom body as for a built-in
  transition. What the removal draws afterwards is the content as it was last
  drawn. It does not update, and it is not laid out again: a `didDisappear`
  body that gives the content another size moves or crops it. The overlay has
  no semantics, takes no focus and no input, and is outside layout, so the
  views around it close up on the first frame. A body that places `content`
  more than once draws the same frozen content at each placement.
  *The removal body is drawn, not mounted.* The `didDisappear` body is
  evaluated outside the view graph. A view it adds has no state there (a
  `@State` shows its initial value, even when the same view held another
  value while the content was present), no `onAppear`, `onDisappear` or task,
  and no handlers. A preference the body writes has no reader while the view
  leaves: from the first frame of the removal the views above read the
  preference without the departing view. A view only the `didDisappear` body
  has is drawn from the first frame; when it declares lifecycle handlers,
  tasks or interaction handlers the removal reports
  `transition.removalHandlersIgnored`, because they never run. A view only
  the `identity` body has is gone on the first frame. SwiftUI mounts both and
  cross-fades them. The body is evaluated under
  the environment its view last resolved under; a value that only the
  `didDisappear` body reads can be one change behind, because nothing told
  the framework the view depended on it. An environment value the
  `didDisappear` body writes for its content (an underline, a custom key)
  does not reach content that was resolved earlier, and the removal reports
  `transition.removalEnvironmentIgnored`; a foreground style and a tint are
  applied when a view is drawn, so those two reach the content and animate.
  The body is laid out at the place and under the size the view had, so a
  `didDisappear` body that needs more room than the `identity` body is laid
  out like any view in a proposal that is too small. A modifier applied
  outside `.transition(_:)` that draws on the same view (an opacity, a clip
  shape, a blend mode) stays on the view while it arrives and while it
  leaves, and composes with the body's own.
  *Interruption.* A removal that interrupts an insertion, and a re-insertion
  that interrupts a removal, continue each value of the body from what is on
  screen, and a spring keeps its velocity. Under a timing curve the value
  turns on the next frame, where SwiftUI carries the velocity through the
  turn (measured natively: a removal 300 ms into a linear 0.8 s insertion
  keeps rising from 0.354 to about 0.458 before it falls). A re-inserted view
  is a new mount with new state. A re-insertion that plays no animation ends
  the removal's values and shows the `identity` body. The built-in effects
  continue opacity, offset and scale from their presentation at the interruption.
  A spring projects the outgoing velocity along the new segment in each effect.
  *Conditional content.* A custom transition on a `Group` or a view whose
  body is conditional applies to each active branch. An absent branch draws
  nothing. An animated `if`/`else` swap removes the departing branch and
  inserts the arriving branch with independent transition bodies.
  *Where removal plays.* Wherever a built-in removal plays: an `if` in a
  container, an `if`/`else` swap, a row of a `ForEach` in an eager stack, an
  `id(_:)` change. The limits are those of the built-ins: a view whose
  container leaves with it plays no removal. Two limits are the body's own.
  A body is drawn in the copy of the departing view as it was last laid out,
  so a view that was never laid out plays no body. And a body that places
  `content` inside a view that resolves during layout (a `GeometryReader`, a
  lazy stack) cannot be drawn around the departing content, so its removal
  reports `transition.removalContentNotFound`. In both cases the removal is
  what the built-in effects of the transition alone make it, or immediate
  when it has none. Put a `GeometryReader` in a background or an overlay of
  `content` instead. With `matchedGeometryEffect`, the match moves
  the view it is applied to: a match on the content travels inside the body,
  whose own views stay where the departing view was, and a match applied
  outside the transition moves the whole departing body.
  *Structure that differs between phases.* On insertion the view structure is
  that of the `identity` body from the first frame. A view only the
  `identity` body has is present at once. A view only the `willAppear` body
  has is never displayed, and the insertion reports the runtime issue
  `transition.phaseOnlyView`, which names the transition type. SwiftUI mounts
  both structures and cross-fades them with its default opacity transition.
  *Views a body adds.* A view the `identity` body adds mounts with the view
  the transition is attached to, has ordinary state, `onAppear` and tasks,
  stays mounted while that view is present, and is torn down with it when a
  removal starts. A body that places `content` more than once mounts the view
  once for each placement, with separate state, where SwiftUI draws one
  instance twice.
  *Content that emits several views.* A transition applies to each view its
  content emits, as in SwiftUI: a `Group` of two views, the rows of a
  `ForEach`, the views of a `for` loop in a builder, the branches of an `if`
  among them, or a view whose body has several roots. The body is evaluated
  once for each view, as if `.transition(_:)` were written on each. Each
  view takes its own place in the container, as it does without the
  transition, has its own copy of the views the body adds, and is inserted
  and removed by itself: a row that joins or leaves a `ForEach` under one
  `.transition(_:)` plays the transition alone. Padding, frame, offset, opacity and clipping also
  apply to each view. A transition outside those modifiers still runs once
  per view. An `AnyView` or the `content` of a `ViewModifier` erases the
  content type, so a transition with a body treats it as one view.
  *The layout role of the content.* A view under a custom transition is laid
  out as the same view is without one. Its container reads what the view
  declares through the body: a layout priority, a fixed size, a spacing
  preference, alignment guides, text baselines, the values of a
  `LayoutValueKey`, and whether it is a `Spacer`. A modifier of the body that
  sets one of these on `content` takes precedence. A view the body puts
  around `content` is the container's child in its own right, as it is
  without a transition: a `padding` or a `frame` in a body hides a layout
  priority exactly as `layoutPriority(_:)` followed by `padding(_:)` does.
  *A transition inside a view that leaves.* One removal plays for each view
  that leaves. A view with a transition that is inside another view with a
  transition, when that outer view leaves, goes with it and plays nothing of
  its own, as a view that appears together with its container plays no
  insertion. This holds for built-in and custom transitions in any
  combination, for a transition on a view the body adds, and when the outer
  transition is `identity`.
  *Built-in transitions inside a body.* `apply(content:phase:)` on a built-in
  type applies its opacity and its fixed offset in every phase, and both
  animate. An edge-relative move and a scale act on placed bounds and have no
  form a body can render: resolved with such a value, `MoveTransition`,
  `PushTransition`, `SlideTransition` and `ScaleTransition` report the runtime
  issue `transition.unsupportedBuiltInBody` and render the content without the
  move or the scale. Combine instead: `Custom().combined(with: .move(edge:
  .leading))` plays the built-in effect beside the body, in both directions.
  In a combination whose built-in part fades, that part owns the opacity of
  the view the transition is attached to: the view fades from zero on
  insertion and to zero on removal, whatever opacity the body gives it
  outside `identity`.
  The five issues are `RuntimeIssue.Code.Transition` values.
  A built-in transition type erases to the matching `AnyTransition` value, so
  `.transition(OpacityTransition())` and `.transition(.opacity)` are one
  transition.
  Recorded differences in shape: `Transition` refines `Sendable` and
  `AnyTransition.modifier(active:identity:)` requires a `Sendable` modifier
  (members of the strict-concurrency class above); `OffsetTransition` and
  `offset(x:y:)` take `Int` cells; `Transition.Content` is
  `TransitionContent<Self>` where SwiftUI's is `PlaceholderContentView<Self>`.
  `View.transition(_: AnyTransition)` stays the preferred overload, so
  `.transition(.opacity)` selects it, where SwiftUI disfavours it; the result
  is the same transition. `blurReplace` and `symbolEffect` are not offered.
  `TransitionProperties.hasMotion` is carried with SwiftUI's values and is
  not acted on: under `accessibilityReduceMotion` and under the stable-output
  policy no transition plays, whatever it says. SwiftUI replaces a transition
  that has motion by opacity under a separate cross-fade preference, which
  SwiftTUI does not offer.
  `animation(_:)` on a transition replaces the transaction's animation on
  insertion and removal and plays with no animated transaction, as in
  SwiftUI; an explicitly disabled transaction (`withAnimation(nil)`) and
  reduced motion still snap. A combination plays one animation, the first one
  attached to a part, where SwiftUI animates each part with its own. With no
  animation at all, an insertion shows the `identity` body at once and a
  removal takes the view away at once. Only the `identity` body is evaluated
  then; SwiftUI still calls `body` with `willAppear` and with `didDisappear`.
- **Content transitions roll per digit column; `.interpolate` is not
  offered.** *Ratified.* `View.contentTransition(_:)` and
  `EnvironmentValues.contentTransition` carry a `ContentTransition` to every
  `Text` beneath them (`Label` and `Button` titles included). When a
  plain-string `Text` changes inside an animated transaction,
  `.numericText(countsDown:)` steps each changed ASCII-digit column through
  the intermediate digits toward its target over the curve and dims the
  column at the midpoint; `.numericText(value:)` takes the direction from the
  sign of the change; any other changed column cross-fades (same-width ASCII
  glyphs old-then-new, anything else fades the new glyph in); a length change
  lays out at the new width at once and the added columns fade in, the
  remaining columns paired right-aligned so the units column stays put.
  `.opacity` dims the whole old string out to the midpoint and the new string
  in when both share a glyph layout; otherwise it fades in the new string.
  The roll is a draw-time substitution on the new string's layout — every
  drawn column is the new string's character or a same-width substitute — so
  it never re-wraps or re-measures, and a retarget mid-roll continues from the
  digit on screen. An unanimated write, reduce motion, `.identity`, and rich
  `Text` content cut. SwiftUI's `.interpolate` (font and colour interpolation)
  has no cell-grid reading and is not offered.
  Indexed List rows join the animation ledger after viewport realization;
  eager rows reapply the current text sample across retained layout. Departing
  rows release their roll, and the layout baseline stays at the target text.
- **Matched size interpolates by bounds and clip, not re-layout; tag outside
  the chrome.** *Ratified.* `matchedGeometryEffect(id:in:properties:anchor:isSource:)`
  interpolates the rect in anchor space; a size change is applied at the
  placed level: the node's bounds take the interpolated size and clip to it
  (the content lays out once at its destination size, so text never
  re-wraps mid-animation), and descendants coextensive with the matched
  node's bounds (a `.background`, an overlay, full-frame chrome) resize with
  it. Because the modifier tags its content, chrome that should follow the
  box goes inside the modifier.
- **Animated presence changes default to opacity, including matched swaps.**
  *Ratified.* The departing
  instance's exit overlay travels to the destination rect while its removal
  phase plays and the arriving instance's insertion phase plays from the
  source rect, so `.transition(.opacity)` on both cross-fades like SwiftUI's
  removal-positioned-onto-source behaviour. An offset transition composes
  additively with the matched translation. An unmarked presence boundary uses
  `.opacity` once for its subtree inside an animated transaction. Explicit
  transitions take precedence; `.transition(.identity)` suppresses that edge.
  Initial mounts and ordinary unanimated changes do not acquire a default fade.
- **Co-present non-source instances are positioned onto their source.**
  *Ratified.* While a source and an `isSource: false` instance share a key
  on one screen, the non-source is laid out at its own slot and rendered at
  the source's frame per its own `properties` and `anchor` (`.position`
  tracks the source's anchor point at the non-source's size, `.size` takes
  the source's size around the non-source's anchor, `.frame` both), every
  frame, without an animation; it hit-tests and focuses where it is drawn
  and, as the later sibling, above the source. Adoption needs exactly one
  source per key in the placed tree — zero or several sources adopt
  nothing. It is a placed-level override: the retained layout baseline
  stays un-adopted, reduce motion leaves it on, an unrelated animated write
  plans no match on a co-present non-source, a source that is itself
  mid-flight is followed at its drawn rect, and a departing adoptee's exit
  overlay starts where it was drawn. A non-source that is the *sole* holder
  of its key keeps SwiftUI's rule: it receives the match when the key swaps
  to it and supplies no geometry when it leaves.
- **Nested matched nodes compose in displayed coordinates.** *Ratified.*
  Each nested adoptee reaches its own source after ancestor displacement;
  nested sources supply their displayed rect, including for the next swap.
  Insertion offsets add, while matched interpolation reaches each absolute
  target without double-counting its ancestor. Frozen descendants retain their
  full adoption displacement even when the ancestor survives. A cyclic adoption
  dependency (a source inside its own adoptee) is suppressed because it has no
  independent target. Layout baselines remain unchanged.
- **Matched-geometry namespaces work without `@Namespace`.** *Provisional.*
  The wrapper exists with SwiftUI semantics, but
  `matchedGeometryEffect(id:in:)` also accepts `.default`, one global
  namespace, where SwiftUI requires a `Namespace.ID`.
- **Animation inside lazy rows.** *Provisional.* Visible rows of a lazy
  stack or data-backed `List` animate their opacity and offset under
  `withAnimation`, `animation(_:value:)` and an animating `transaction`.
  Content transitions and tint styles also animate. The animation controller
  keeps presentation targets for the realized window. A row that scrolls
  back onscreen starts at its current value. Size-changing layout modifiers
  and custom `Animatable` bodies in those rows still take their new values
  immediately.
- **`withAnimation` does not animate `@Observable` writes.** *Gap.* A write to
  an `@Observable` model inside `withAnimation` updates the views that read
  it without animation, and a `.transaction` transform in them reads no
  animation; the same write to `@State` animates. An observation change
  reaches the frame as a plain invalidation of its readers, carrying no
  transaction (STUI-1377).
- **Memoized body reuse compares view inputs implicitly, with a narrower
  reach than SwiftUI's.** *Gap (narrowed).* The memo gate compares any view
  value whose type has a comparison plan: `Equatable` conformance, a
  whole-value byte compare for packed POD types, or a per-field plan built
  once per type from runtime field metadata. Types the planner cannot prove
  comparable (stored closures such as `Button` actions and builder-closure
  storage, `AnyView`, opaque existentials, non-POD non-`Equatable` enums) still
  recompute conservatively, a ceiling SwiftUI shares for closures. The
  sampled memo shadow oracle validates every served tier; `.equatable()`
  remains the explicit opt-in for types with custom equality semantics.
- **Reduced motion changes rendering, not just timing.** *Ratified.* Under
  reduced motion, `Spinner` renders static text, `PhaseAnimator` renders only
  its first phase, and `AnimatedImage` renders its first frame. SwiftUI treats
  the flag as advisory.
  Terminal output is frequently captured, piped, and read by screen readers;
  `CI=true` and non-TTY stdout therefore select a distinct stable-output
  policy with those same deterministic built-in forms. They do not claim an
  accessibility preference or change `accessibilityReduceMotion` for app code.

## Styling and color

- **Semantic roles resolve through a host-owned theme.** *Ratified.* Views
  write semantic style roles (`.foreground`, `.warning`, `.tint`, ...) and
  the active host integration selects the theme that resolves them; `Theme`
  is not part of the `View` authoring surface. The inner TUI app does not
  select or inspect host style variants, and terminal capability affects
  presentation, not layout semantics.
- **Style families are open protocols.** *Ratified.* `ButtonStyle`,
  `TextFieldStyle`, `PickerStyle`, `ListStyle`, `TabViewStyle`, and peers are
  public, extensible protocols with `Any*Style` erasers, including families
  SwiftUI keeps closed.
- **Styleable surfaces use public, environment-scoped style protocols.**
  *Ratified.* The
  open-protocol model above — a public style protocol, a public
  configuration carrying the authored subviews and the render state a style
  legitimately needs (`ToolbarStyle` alone has no configuration: it supplies
  a layout and a placement), an `Any*Style` eraser stored in the environment, a
  lower-camel-cased modifier scoping a style to one control, a subtree, or
  an application, and retained-reuse participation — is the framework's
  styling contract for every styleable surface. It applies to
  `Toggle`, `ProgressView`, `Menu`, `Slider`, `Stepper`,
  `DisclosureGroup`, `ControlGroup`,
  `TextEditor`, `ScrollView`, and `Link`, and to the
  alert/confirmation-dialog, sheet,
  full-screen-cover, popover, palette, and toolbar presentation surfaces —
  body-producing where composition is the customization,
  presentation-valued where the primitive must keep a runtime invariant,
  with built-in treatments implemented through the same public
  configuration and routing contract available to third-party styles. At
  `HEAD`, environment-scoped families exist for `Button`, `TextField`,
  `Picker`, `List`, `OutlineGroup`, `Table`, `Spinner`, `Sheet`, `Toolbar`,
  `TabView`, `Label`, `LabeledContent`, `GroupBox`, `Toggle`, `DisclosureGroup`,
  `TextEditor`, `ProgressView`, `Slider`, `Stepper`, `Menu`, `ControlGroup`,
  `Prompt`, `FullScreenCover`, `Popover`, `Palette`, `ScrollView`, and `Link`;
  every shipped configuration, captured slot, and
  presentation value is constructible from a test target through
  `@_spi(StyleFixtures)`, and route wrappers share one misuse rule (a
  repeated installation reports `style.duplicateRoute` and the first wins;
  fixture routes are inert). Picker options expose occurrence, selected, and
  enabled state with public option and menu-trigger wrappers; every built-in
  picker uses that same interaction seam. Label and grouping styles compose
  captured authored slots; their automatic styles preserve the original
  layouts and chrome. Bound-control styles keep primitive-owned activation;
  text-editor styles surround protected editing content, and circular progress
  inherits the nearest spinner style. Value-control styles use public track and
  action wrappers while the primitives retain typed numeric behavior.
  Palette styles compose command data with contribution identities and public
  activation routes; the default preserves fuzzy ranking and keyboard selection.
  Prompt, cover, and popover presentation values resolve through fixed surfaces
  while their declarations retain modality, focus, and dismissal. Toast keeps
  its declaration-scoped style argument. Scroll styles supply indicator and
  container appearance while preserving clipping and host input policy. Link
  styles merge into standalone and inline rich-text runs without replacing
  their action or semantic identities. Structural Panel remains unstyled.
- **`Color` uses channel alpha and explicit color-mixing methods.** *Ratified.*
  Component initializers retain `alpha:` consistently with the stored channel,
  color-space constructors, coding and compositing APIs. `.opacity(_:)` multiplies
  that alpha; it does not replace it. Mixing retains
  `mixed(with:amount:method:)` and `interpolated(to:progress:method:)`, with
  perceptual mixing by default and a clamped fraction. These describe concrete
  color math rather than adopting SwiftUI's `opacity:` and `mix(with:by:)`
  spellings. Existing labels remain supported without deprecations or aliases.
- **`.primary` and `.secondary` are semantic-role aliases; `Color.accentColor`
  is omitted.** *Ratified.* `.foregroundStyle(.primary)` and `.secondary`
  resolve through the host theme as aliases for the `foreground` and `muted`
  roles, matching SwiftUI's hierarchical-style spelling. They are shape
  styles, not `Color` statics: `Color` is a concrete value (animatable,
  codable, channel math), so a theme-deferred `Color.primary` cannot exist
  without breaking that contract. The accent story is the existing `.tint`
  role; the `Color.accentColor` spelling is not claimed.
- **`background(_ style:)` fills the view bounds only.** *Ratified.* There is
  no `ignoresSafeAreaEdges:` parameter and the fill does not bleed into safe
  areas, the restrained-chrome default; painting beyond bounds is expressed
  with explicit containers.
- **No `ColorScheme` axis.** *Ratified.* Views can read `colorSchemeContrast`
  and the raw `TerminalAppearance`, but there is no light/dark `ColorScheme`
  type. A terminal reports foreground/background colors, not a scheme; the
  appearance surface exposes what the host actually knows, and semantic roles
  absorb the light/dark decision in the theme.
- **`.opacity` cascades multiplicatively at draw extraction.** *Ratified
  (parity).* The effective opacity of every emitted draw command is the
  product of the `.opacity` factors on its ancestor chain including the
  node's own: `container.opacity(0.3)` fades the whole subtree, nested
  fades multiply, and an explicit `.opacity(1)` reset is impossible,
  matching SwiftUI. Same-node modifier chains compound through the metadata
  merge. Retained draw reuse verifies the inherited factor before serving a
  cached subtree, and animated fades write the overlay root only (the
  cascade reaches descendants at extraction). A `Canvas` applies the factor
  after its drawing resolves colors, including explicit foregrounds,
  backgrounds, styled samples and direct cell writes. The default foreground
  receives the same factor exactly once. A node whose factor reaches zero
  paints nothing, so it leaves the content beneath it untouched instead of
  replacing those cells with invisible glyphs.

## Surface extensions with no SwiftUI analog

These are ratified additions rather than changed semantics; they are listed so
the register is complete. Terminal-program embedding (`TerminalView`) and the
continuous-coordinate system are recorded as deliberate terminal-native
capabilities in the vision document. The others follow the same stance:

- `EnvironmentReader`, for reading environment values and actions inline.
- `TextFigure`, FIGlet banner text with embedded fonts.
- `PointerInputCapabilities`, `CellPixelMetrics`, and `PointerLocation` input
  metadata via `GeometryProxy`, recorded as metadata that must not change
  the base layout contract.
- `EnvironmentValues.requestTermination` and
  `EnvironmentValues.terminalHandoff`, recorded as runtime-injected verbs
  that expose host-owned actions without putting host mechanics in views.
- Per-side border styling (`BorderEdgeStyle`) and perimeter gradients
  (`BorderBlend`) are both deprecated. Borders on single sides join at their
  corners, so stacked `border(_:sides:)` calls color each side, and
  `AngularGradient`, which SwiftUI has, replaces the blend.
- `ProgressView(value:total:barWidth:)`, a terminal-cell width control on an
  otherwise SwiftUI-shaped control.
- The deliberately public environment members `\.isFocused` (with a setter,
  for host integrations), `\.safeAreaInsets`, `\.terminalSize`,
  `\.controlProminence`, and `\.clipboardWriteAction`: host- and
  terminal-facing values SwiftUI keeps private or does not have.
- The `SwiftTUIProfiling` product and the host-contract surface
  (`SceneManifest`, `HostedSceneSession`, and peers).

## Accessibility

The semantic substrate, terminal cursor-follows-focus mode, Web/WASI ARIA tree,
SwiftUI-host overlay, and Android Compose semantics overlay all ship. They
present roles, labels, hints, live regions, and runtime-originated focus. The
shared node model carries typed assistive focus, activation, adjustment and
value-setting requests; host adapters must connect their native callbacks. (The former linear accessible
*output mode* was removed as unusable; its renderer survives only as the
`SwiftTUITestSupport` assistive-output assertion seam.)

- **Assistive host qualification remains incomplete.** *Gap.* The shared runtime
  accepts node-targeted focus, activation, adjustment and typed value requests
  (STUI-129). The current browser adapter connects those callbacks to the shared
  contract. Its DOM presenter is experimental; bounded Safari/VoiceOver
  control journeys are qualified, while the complete assistive matrix remains
  open. DOM qualification is currently scoped to macOS desktop. Uniform CSS
  letter/word/line spacing and duplicate native-find announcement matches are
  repaired. Explicit `Text.paragraph()` boundaries support uniform paragraph
  spacing through host geometry; unmarked text has no inferred paragraphs. Windows
  High Contrast and physical mobile acceptance are outside that scope.
  Native adapters retain their own integration gaps. Shared
  runtime tests do not establish host conformance.
- **No WCAG conformance suite or automated screen-reader testing.** *Gap.*
  Unit tests and guardrail scripts cover semantic presentation. The
  coordination-root report
  `2026-08-13-006-preview-semantic-presentation-checklist.md` adds a WCAG
  2.2-referenced checklist, explicitly not a conformance claim; its
  candidate-pin browser, VoiceOver, TalkBack, and terminal observations remain
  pending.

## Android host

`SwiftTUIAndroidHost` builds for `aarch64-unknown-linux-android28`, and the
`swift-tui-examples/AndroidGallery` app embeds `GalleryView()` in a Compose
host: styled cells, embedded images, damage-aware row repaints over a retained
bitmap, a transparent TalkBack semantics overlay, hardware keys, the soft
keyboard, touch, wheel scrolling, link activation, and the system clipboard
(app-requested clipboard writes and link destinations return through the
JNI/C ABI).

- **Android opens links in the Kotlin host, under a scheme allow-list.**
  *Provisional.* The runtime decides the activation, so a custom
  `OpenLinkAction` runs in Swift and a disabled link opens nothing. The
  default `\.openLinkAction` queues the destination for the Kotlin host
  instead of opening it in-process, and its `true` reports the queued request,
  not an opened destination. The host dispatches `http`, `https`, `mailto`
  and `tel` destinations and refuses the rest unless the embedding app widens
  its policy. A hyperlink cell that no `Link` owns does not activate. A host
  AAR that predates the operation never drains the queue: the action then
  reports `false` and that AAR opens the hyperlink under a tap without
  consulting the runtime. Connected TalkBack activation of a link is not
  established.
- **Android accessibility focus is one-way.** *Gap.*
  Runtime focus reaches TalkBack, but TalkBack-originated focus traversal is
  not fed back into the runtime.
- **Android IME composition covers `TextField` and `TextEditor`.** *Provisional.*
  When the host AAR and the Swift host library both carry the `textInput`
  operation, the invisible editor mirrors the focused control and sends each
  input-method edit whole: text, directed UTF-16 selection and composing
  range. The runtime draws the composing range underlined and commits it on
  focus loss and on any other edit of the control. `SecureField`, a control
  hidden from accessibility, and either side of an older AAR/library pair
  keep committed-text byte input, where pre-edit text is sent as typed. An
  input-method edit made in the same frame poll as an application rewrite of
  the bound text overwrites that rewrite. The connected journey drives the
  platform `InputConnection` from instrumentation and types on Gboard's Latin
  layout, which commits each key; no input method that marks pre-edit text
  (Chinese, Japanese, Korean) has been run on a device.
- **Android content URI import is one picker route, delivered as a paste.**
  *Provisional.* The Android host library (`swift-tui-android`) imports one
  `content://` document from the system document picker: it copies the document
  into a bounded, host-owned cache file and sends that file's path over the
  existing input channel as the `file://` paste a terminal emits for a dropped
  file. `.dropDestination` therefore receives a real path, never a content
  URI, and the framework needs no Android-specific drop entry point. The copy
  lives until the host is destroyed. As with a terminal drop, the host does not
  learn whether a destination consumed the path, and an unclaimed path falls
  through to text paste.
- **No multi-document, share-sheet, or drag-and-drop file intake on Android.**
  *Gap.* Selecting several documents, `ACTION_SEND` intake and platform
  drag-and-drop do not reach the runtime drop path.
- **The Android connected journey is not a CI gate.** *Gap.* The connected
  journey for the public Compose, JNI, and NDK host passes on an API 36 arm64
  emulator against the published host: first frame, touch and hardware-key
  input, a state-changing repaint, tab retention, and image alpha. It runs
  from a dispatch-only workflow that has not run on a hosted runner. No
  physical-device or TalkBack acceptance exists. `AndroidGallery` assembly
  and the NDK-free Kotlin JVM tests are not device evidence.
- **Android `x86_64` packaging has not run on a device.** *Gap.* The
  framework, including the vendored `swift-png`/`JPEG` image path,
  cross-compiles for `x86_64-unknown-linux-android28` (the earlier `swift-png`
  SIMD build blocker was replaced by a scalar reimplementation). The host AAR
  and Gradle plugin can package that ABI beside `arm64-v8a`, and the payload
  passes its ELF checks, but no `x86_64` host has been launched.
  `AndroidGallery` packages `arm64-v8a` only.

## Terminal-program embedding

`TerminalView` and `TerminalProcessSession` over a pty ship on macOS and
Linux. The tabbed/split-pane workspace layer lives in the `terminal-workspace`
example app in `swift-tui-examples`.

- **No Sixel/Kitty graphics inside embedded panes.** *Gap.*
- **No Kitty keyboard protocol or OSC 99 notification namespacing.** *Gap.*
- **No pane-local selection/copy/scrollback mode.** *Gap.*
- **No process reattachment.** *Gap.* Reconnecting to a still-running child
  process after the host app restarts, and a daemon-backed session
  lifecycle, are not implemented.
- **No iOS or WASI builds of the embedding products.** *Gap.*

## Runtime and pipeline internals

The seven-phase pipeline, off-main frame-tail execution, and explicit
work-stack measurement and placement are complete.

- **Built-in layout is iterative; engine re-entry is a bounded compatibility
  boundary.** *Ratified.* Measurement and placement drive every built-in
  behavior through explicit heap work stacks
  (`LayoutEngine+MeasurementWorkStack.swift`,
  `LayoutEngine+PlacementWorkStack.swift`, enforced by
  `Scripts/check_layout_work_stack_guardrails.sh`), and the frame-tail
  worker's enlarged stack no longer exists: the worker is a stock dispatch
  queue. Native call-stack recursion survives only where author code
  re-enters the engine synchronously, at the custom-layout compatibility
  boundary (every `Layout` conformer, including `ScrollView`) and in
  hosted-collection (`List`/`Table`) windowed row measurement. Both share
  the depth budget recorded in the layout section, and the resolve-time
  `maxEngineReentryNestingDepth` aggregate routes deeper trees off the
  small-stack worker to the main-actor tail.
- **`ViewGraph` decomposition shipped; the residue is deliberate.**
  *Ratified.* `ViewGraph`'s stored state is grouped into nine value field
  groups with lifted operator types (`GraphCheckpointStore`,
  `GraphNodeIndexQuery`, the invalidation, dirty-evaluation, and lifecycle
  planners); the remaining mutation-heavy clusters stay extensions by
  assessment, because their private-state coupling makes stateless
  extraction net-negative. Dependency-aware body re-evaluation is the
  profile-gated memo layer (`memoizedReusableSnapshot` dispatching
  `MemoComparisonPlan` tiers, disabled under the stack-lean profile) plus
  reader-scoped environment toleration. Immutable scalar state reads carry
  owner-lifetime-qualified replacement witnesses, and observation reads carry
  live registration certificates that expire immediately when their one-shot
  callback fires. Memo reuse checks certificates throughout the served subtree.
  Reference-backed and other opaque state reads remain conservative; a slot
  replacement token cannot certify mutations inside a model. Resolve threads an
  explicit `ResolveContext`, crossing into
  the graph layer through the typed `ReuseDecisionInputs` seam; the
  surviving ambient holders (view-node context, authoring context,
  environment storage, animation intent) are a measured design point priced
  by the stack-lean profile. Identity currency interns components
  (`IdentityComponent.interned`) and every `Identity` carries a mint-time
  cached hash with O(1) inequality; whole-value interning is declined
  because the identity key space is unbounded, so a global intern table
  would leak.
- **The retained frame index patches shape-stable frames and rebuilds on
  structural change.** *Ratified.* Frames whose trees keep the previous
  frame's shape (the dominant value-only class: state flips, animation
  ticks) derive the next index incrementally: structural tables carry over
  wholesale, paired walks prune wherever a subtree compares equal, and only
  changed nodes' entries are rewritten. Structural changes rebuild by
  design: `StructuralNodeKey`s are minted in per-frame walk order, so a
  shape change renumbers the key space and the rebuild is the patch.
  Duplicate runtime identities also force the rebuild arm, because
  positional pairing never routes through the identity-collapsing tables
  (the defect class of the reverted paired-walk proof). The debug
  byte-equivalence oracle now guards the live patch path: every patched
  frame is checked against a full rebuild in debug builds.

## WASI and browser execution

The `SwiftTUIWASI` runner, `web-surface` wire, and current WASI resolve
behavior are described by the per-host engine profiles in
`docs/HOSTS-AND-PLATFORMS.md`. This section records only what remains
divergent from the project's intent.

- **No per-tick frame emission under retained reuse.** *Gap.* When retained
  reuse is active (the full profile and the partial lean-profile option),
  reuse gates coalesce surface publications, so task-driven ticks that change
  the raster surface do not always produce a frame: in Chromium 0.1.9, Life
  emitted approximately one wire frame for four generations. The default lean
  profile masks this fault because it disables retained reuse. This fault
  must close before the full profile or JSPI main-thread mode becomes the
  WASI default.
- **Framework-owned resolve descent is iterative.** *Ratified.* All hosts use
  typed child-result continuations. Parents resume after real child results,
  with authoring and entity claims in depth-first order; no placeholder or
  repeated-body fixpoint is used. Native and WASI share the driver. Explicit
  authored engine re-entry and recursive value-storage destruction keep their
  separate stack contracts described in the runtime pipeline documentation.

## Images and compositing

PNG and JPEG images render as host presentation attachments, and
`SwiftTUIAnimatedImage` displays pre-composed frames by feeding PNG bytes
through the same image surface. `View.blendMode(_:)` works for terminal-cell
content such as text, fills, strokes, and borders; a still `Image(...)` with
an active blend mode is precomposed against the sampled backdrop in linear
sRGB with glyph-aware backdrops and presented through the existing attachment
path, while unblended images keep the fast native path.

- **Decoded animated frames share still-image blending.** *Ratified.*
  `AnimatedImage(...).blendMode(...)` presents cached PNG frames through the
  existing image precomposition path. Raw GIF passthrough leaves playback to
  the host; decode with `AnimatedGIF` and use `AnimatedImage` for framework
  timing and per-frame blending.
- **Overlapping images use ordered precomposition.** *Ratified.* A blended
  image includes preceding image pixels in its captured backdrop, with authoring
  order and intervening cell occlusion supplied by the raster sidecar. The same
  portable variants reach terminal graphics/fallbacks, Apple hosted surfaces,
  and browser/Android image records. Capable native/wire hosts apply placement
  opacity outside the encoded variant; terminal preparation bakes it into the
  ordered destination. Lower-layer content, placement and opacity invalidate
  dependent variants. Hosts retain their existing cells-then-image attachment boundary;
  this does not introduce general native replay of interleaved cell layers.
## Distribution

SwiftTUI ships as a SwiftPM source package: every consumer build resolves the
package and compiles the framework together with the app. SwiftUI ships as a
prebuilt platform framework that no app build ever compiles.

- **Consumers compile the framework in every build.** *Gap.* The build
  configuration applies to the framework as well as the app code, so the cost
  always lands somewhere: a release build optimizes SwiftTUI and is slow to
  compile, while a debug build compiles quickly and runs the unoptimized
  framework slowly. Developers arriving from SwiftUI have never had to choose
  between these, so the trade-off is a surprising first-run experience. A
  prebuilt SwiftTUI would remove it, but binary artifacts are inherently
  platform- and toolchain-specific (macOS, Linux, WASI, Android), so the
  shortfall is recorded here, not scheduled.

## Where divergences are recorded

This article is the project's single divergence-and-gap register; it absorbed
the former `docs/VISION-GAP.md` gap register, and its *Gap* entries are the
only recorded future-facing statements in this repository: shortfalls, not
plans. The vision document states the divergence policy and the scope
decisions. For a narrative orientation over this register (what transfers,
what to retrain, and what is missing, in reading order), see
<doc:Coming-From-SwiftUI>. Guide articles in this catalog carry the per-surface contracts:
<doc:AnyView> documents its own "Differences From SwiftUI" (state is keyed by
the erased payload type), <doc:Shapes> its "deliberately absent" list, and
<doc:State-Keying>, <doc:Dismissal-Is-Data>, <doc:Focus>, <doc:Collections>,
<doc:Geometry-And-Preferences>, and <doc:Pointer-And-Canvas> the rest.
Individual API documentation comments carry the divergences local to one
symbol, marked with headings such as "Terminal-faithful defaults".
