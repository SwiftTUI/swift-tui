public import SwiftTUICore

/// One non-retaining graph binding shared by derived value contexts. The target
/// is never reassigned: rebinding a context replaces its box, so sibling copies
/// keep their original graph. Only ARC's weak zeroing changes the stored value.
private final class ResolveGraphReference: Sendable {
  private struct Storage: Sendable {
    weak var value: ViewGraph?
  }

  private let storage: Storage

  init(_ graph: ViewGraph) {
    storage = Storage(value: graph)
  }

  var value: ViewGraph? { storage.value }
}

// The resolve context.
//
// `ResolveContext` is the per-pass configuration threaded through view
// resolution. Its public face is small — authored identity, environment,
// transaction, and invalidation scope — while the bulk of its surface is
// `package`: the runtime registries and lowering seams that the framework
// populates and reads while resolving a subtree. The `child`, `indexedChild`,
// and `replacingIdentity` builders derive the context for nested views; the
// `settingEnvironment` / `transformingEnvironment` builders fold environment
// edits back into the resolved snapshot.
//
// Split out of `Environment.swift` so that file stays focused on the
// environment value types (`EnvironmentKey`, `EnvironmentValues`,
// `Environment`, `EnvironmentReader`). `ResolveContext`'s own `private static`
// helpers travel with it; the only cross-file dependency is
// `EnvironmentValues.applying(to:reuseStyle:)`, which was widened from
// `fileprivate` to `package` so this file can reach it.

/// Public configuration for resolving a view subtree.
///
/// `ResolveContext` exposes the authored identity, environment, transaction,
/// and invalidation scope that affect a resolve pass. Runtime registries and
/// other lowering seams remain package-only.
public struct ResolveContext: Equatable, Sendable {
  public var identity: Identity
  package var structuralPath: StructuralPath
  public var environment: EnvironmentSnapshot
  public var environmentValues: EnvironmentValues
  package var focusedValues: FocusedValues
  public var transaction: TransactionSnapshot
  public var invalidatedIdentities: Set<Identity> {
    get { storedInvalidatedIdentities }
    set {
      storedInvalidatedIdentities = newValue
      invalidationSummary = .init(invalidatedIdentities: newValue)
    }
  }
  /// Backing storage for ``invalidatedIdentities``. A public write rebuilds
  /// `invalidationSummary`; ``adoptInvalidation(_:summary:)`` stores a pair
  /// whose summary is already built, so the per-resolve frame-input refresh
  /// never constructs a summary only to overwrite it (STUI-1232).
  private var storedInvalidatedIdentities: Set<Identity>
  package var invalidationSummary: InvalidationSummary
  /// Why the frame of this context must evaluate from the root, copied from
  /// the scheduled frame. `nil` when the frame gave no reason.
  package var rootEvaluationReason: RootEvaluationReason?
  /// True exactly while a non-transparent host (an `AnyView` payload, a
  /// captured-subview/scoped-content boundary) resolves foreign content through
  /// its own node. Such a host must never be entity-collapsed with the content
  /// it hosts: a host-escaping entity route (``ExactIdentityModifier``'s
  /// wholesale identity replacement) claimed at the host's `beginEvaluation`
  /// would route the entity back to the host from an interior position and wire
  /// the node into its own subtree. Deliberately *not* in
  /// ``PropagatedRegistries``: `child` / `replacingIdentity` derivations rebuild
  /// the context and drop it, so the signal is one-shot — visible to the hosted
  /// chain's own modifier resolution, reset for every structural descendant.
  /// Host-*descending* routes (``IDModifier``'s appended explicit id) are not
  /// suppressed; adopting the prior entity node as the host-content node is the
  /// entity-routing collapse that keeps `@State` alive across wrapper toggles.
  package var entityHosting: Bool = false
  /// Outer-first position of a value-gated modifier (`.animation(_:value:)`,
  /// `.transaction(value:_:)`) among the stacked ones at this identity; with
  /// the identity it keys the modifier's remembered value
  /// (`ValueGateRecords`). It is a direct field — `child` /
  /// `replacingIdentity` rebuild the context and drop it, so it resets to 0
  /// at every identity boundary, while a modifier chain's
  /// `var childContext = context` copy carries it forward so stacked
  /// modifiers at one identity take distinct, ascending positions.
  /// Deliberately excluded from ``ResolveContext``'s `Equatable` conformance
  /// so it never gates reuse.
  package var valueAnimationOrdinalCursor: Int = 0
  /// Outer-first position of the next `Animatable` view or modifier that
  /// resolves at this identity; with the identity it names the site whose
  /// `animatableData` the animation controller animates
  /// (`AnimatableValueSite`). Like ``valueAnimationOrdinalCursor`` it is a
  /// direct field: it resets at every identity boundary, a chain's copy of
  /// the context carries it forward, and it is excluded from `Equatable`.
  package var animatableSiteOrdinalCursor: Int = 0
  package var cellPreparationOrdinal: Int = 0
  /// True for the resolve of a view whose `animatableData` an enclosing
  /// `ModifiedContent` already presents as part of its own. The view is then
  /// not a site: the outermost conformer animates the whole value. One-shot,
  /// consumed where the view's elements resolve, and excluded from
  /// `Equatable`.
  package var animatableDataPresentedByEnclosure: Bool = false

  /// Runtime registries and lowering seams propagated unchanged from a parent
  /// context to its `child` / `replacingIdentity` derivations. Grouping them in
  /// one value type lets those builders copy the whole set with a single
  /// memberwise assignment instead of restating each field, removing the
  /// parallel-list drift hazard. Members are surfaced as computed forwarding
  /// properties below so call sites continue to read `context.viewGraph`, etc.
  package var propagated: PropagatedRegistries

  package var resolveWorkMetricsRecorder: ResolveWorkMetricsRecorder? {
    get { propagated.resolveWorkMetricsRecorder }
    set { propagated.resolveWorkMetricsRecorder = newValue }
  }
  package var draftActionRegistry: ActionRegistry? {
    get { propagated.draftActionRegistry }
    set { propagated.draftActionRegistry = newValue }
  }
  package var draftKeyHandlerRegistry: KeyHandlerRegistry? {
    get { propagated.draftKeyHandlerRegistry }
    set { propagated.draftKeyHandlerRegistry = newValue }
  }
  package var draftLifecycleRegistry: LifecycleRegistry? {
    get { propagated.draftLifecycleRegistry }
    set { propagated.draftLifecycleRegistry = newValue }
  }
  package var draftTaskRegistry: TaskRegistry? {
    get { propagated.draftTaskRegistry }
    set { propagated.draftTaskRegistry = newValue }
  }
  package var draftGestureRegistry: GestureRegistry? {
    get { propagated.draftGestureRegistry }
    set { propagated.draftGestureRegistry = newValue }
  }
  package var draftGestureStateRegistry: GestureStateRegistry? {
    get { propagated.draftGestureStateRegistry }
    set { propagated.draftGestureStateRegistry = newValue }
  }
  package var draftPointerHandlerRegistry: PointerHandlerRegistry? {
    get { propagated.draftPointerHandlerRegistry }
    set { propagated.draftPointerHandlerRegistry = newValue }
  }
  package var draftTerminationRegistry: TerminationRegistry? {
    get { propagated.draftTerminationRegistry }
    set { propagated.draftTerminationRegistry = newValue }
  }
  package var draftDefaultFocusRegistry: DefaultFocusRegistry? {
    get { propagated.draftDefaultFocusRegistry }
    set { propagated.draftDefaultFocusRegistry = newValue }
  }
  package var draftFocusBindingRegistry: FocusBindingRegistry? {
    get { propagated.draftFocusBindingRegistry }
    set { propagated.draftFocusBindingRegistry = newValue }
  }
  package var draftFocusedValuesRegistry: FocusedValuesRegistry? {
    get { propagated.draftFocusedValuesRegistry }
    set { propagated.draftFocusedValuesRegistry = newValue }
  }
  package var draftScrollPositionRegistry: ScrollPositionRegistry? {
    get { propagated.draftScrollPositionRegistry }
    set { propagated.draftScrollPositionRegistry = newValue }
  }
  /// The committed registry resolves editor proxies and async completions.
  package var liveKeyHandlerRegistry: KeyHandlerRegistry? {
    propagated.liveKeyHandlerRegistry ?? draftKeyHandlerRegistry
  }

  /// The registry that receives committed scroll geometry and published
  /// registrations — the pre-draft ("live") instance, surviving the frame
  /// head's draft-registry replacement the way `invalidationProxy` does.
  ///
  /// Imperative scroll *commands* (`ScrollViewReader` proxies, the scroll
  /// key handlers) must bind this instance: a resolve may run under a stored
  /// evaluator context whose draft registries belong to a long-dead frame,
  /// and a command bound to such a draft consults geometry that is never
  /// updated again. Registration *writes* stay on
  /// ``draftScrollPositionRegistry`` so a discarded frame cannot mutate live
  /// state; the record/publish machinery re-homes them at commit.
  ///
  /// A context that never went through a draft swap has one registry for both
  /// purposes, and this returns it. ``propagated`` holds the captured instance
  /// alone; only the code that seeds it reads it there.
  package var liveScrollPositionRegistry: ScrollPositionRegistry? {
    propagated.liveScrollPositionRegistry ?? draftScrollPositionRegistry
  }
  /// The pre-draft ("live") focus-binding registry, surviving the frame
  /// head's draft-registry replacement like ``liveScrollPositionRegistry``.
  /// Default-focus ARRIVAL records must reach the instance focus-sync
  /// arbitrates — the frame-head draft is discarded, and arrivals are
  /// deliberately not node-recorded (a retained-subtree restore must never
  /// replay a consumed arrival). Registration writes stay on
  /// ``draftFocusBindingRegistry``. Without a captured instance this is the
  /// draft, like ``liveScrollPositionRegistry``.
  package var liveFocusBindingRegistry: FocusBindingRegistry? {
    propagated.liveFocusBindingRegistry ?? draftFocusBindingRegistry
  }
  /// Gesture DISPATCH must reach the live registry: a pointer route closure
  /// looks its recognizer up at event time, frames after the draft that
  /// registered it was discarded. Looking up in that draft answers with the
  /// recognizer the draft authored, which diverges from the live entry
  /// whenever the live registry preserved a mid-interaction recognizer and
  /// later replaced it (see `GestureRegistry.PendingReplacement`) — on
  /// a selective frame no re-registration ever re-pointed the route, so a
  /// gesture stacked or removed during an active drag never reached
  /// dispatch (org task T173). Registration writes stay on
  /// ``draftGestureRegistry``. Without a captured instance this is the draft,
  /// like ``liveScrollPositionRegistry``.
  package var liveGestureRegistry: GestureRegistry? {
    propagated.liveGestureRegistry ?? draftGestureRegistry
  }

  /// The pre-draft registries a frame head must carry across the draft swap.
  ///
  /// Capturing and re-seeding are one operation split over the swap that
  /// happens between them, so they live together here rather than as loose
  /// statements around the call to ``replacingRuntimeRegistrations(_:)``.
  ///
  /// Adding a draft-surviving registry means adding a field here and to
  /// ``seedingDraftSurvivingRegistries(from:)`` — the two are checked against
  /// the `live*` roster by `ResolveContextDraftSurvivalTests`. Getting this
  /// wrong is quiet: an unseeded `live*` member stays `nil`, its accessor falls
  /// through to the *draft* registry, and imperative bridges resume talking to
  /// an instance that is discarded at the end of the frame.
  package struct DraftSurvivingRegistries {
    fileprivate var keyHandler: KeyHandlerRegistry?
    fileprivate var scrollPosition: ScrollPositionRegistry?
    fileprivate var focusBinding: FocusBindingRegistry?
    fileprivate var gesture: GestureRegistry?
  }

  /// Captures the registries that must outlive the frame head's draft swap.
  package func capturingDraftSurvivingRegistries() -> DraftSurvivingRegistries {
    DraftSurvivingRegistries(
      keyHandler: draftKeyHandlerRegistry,
      scrollPosition: draftScrollPositionRegistry,
      focusBinding: draftFocusBindingRegistry,
      gesture: draftGestureRegistry
    )
  }

  /// Re-seeds captured pre-draft registries after a draft swap.
  ///
  /// Only fills empty slots: a context that already carries a live instance is
  /// nested under one that captured it earlier, and the outer capture is the
  /// older — therefore the correct — instance.
  package func seedingDraftSurvivingRegistries(
    from captured: DraftSurvivingRegistries
  ) -> Self {
    var seeded = self
    if seeded.propagated.liveKeyHandlerRegistry == nil {
      seeded.propagated.liveKeyHandlerRegistry = captured.keyHandler
    }
    if seeded.propagated.liveScrollPositionRegistry == nil {
      seeded.propagated.liveScrollPositionRegistry = captured.scrollPosition
    }
    if seeded.propagated.liveFocusBindingRegistry == nil {
      seeded.propagated.liveFocusBindingRegistry = captured.focusBinding
    }
    if seeded.propagated.liveGestureRegistry == nil {
      seeded.propagated.liveGestureRegistry = captured.gesture
    }
    return seeded
  }
  package var draftPreferenceObservationRegistry: PreferenceObservationRegistry? {
    get { propagated.draftPreferenceObservationRegistry }
    set { propagated.draftPreferenceObservationRegistry = newValue }
  }
  package var draftCommandRegistry: CommandRegistry? {
    get { propagated.draftCommandRegistry }
    set { propagated.draftCommandRegistry = newValue }
  }
  package var draftDropDestinationRegistry: DropDestinationRegistry? {
    get { propagated.draftDropDestinationRegistry }
    set { propagated.draftDropDestinationRegistry = newValue }
  }
  package var invalidationProxy: ResolveInvalidationProxy? {
    get { propagated.invalidationProxy }
    set { propagated.invalidationProxy = newValue }
  }
  package var observationBridge: ObservationBridge? {
    get { propagated.observationBridge }
    set { propagated.observationBridge = newValue }
  }
  package var viewGraph: ViewGraph? {
    get { propagated.viewGraph }
    set { propagated.viewGraph = newValue }
  }
  package var imageAssetResolver: ImageAssetResolver? {
    get { propagated.imageAssetResolver }
    set { propagated.imageAssetResolver = newValue }
  }
  /// See ``PropagatedRegistries/elementModifier``.
  package var elementModifier: ElementModifierPassage? {
    get { propagated.elementModifier }
    set { propagated.elementModifier = newValue }
  }
  /// See ``PropagatedRegistries/collectsRowSources``.
  package var collectsRowSources: Bool {
    get { propagated.collectsRowSources }
    set { propagated.collectsRowSources = newValue }
  }
  package var frameInputs: FrameResolveInputBox? {
    get { propagated.frameInputs }
    set { propagated.frameInputs = newValue }
  }
  /// Identity-scoped animation intent attached to the current scheduled frame.
  /// Stored outside `transaction` until frame inputs can select the segment for
  /// each evaluator identity.
  package var animationSegments: [AnimationInvalidationSegment] {
    get { propagated.animationSegments }
    set { propagated.animationSegments = newValue }
  }
  package var suppressesStructuralLifecycle: Bool {
    get { propagated.suppressesStructuralLifecycle }
    set { propagated.suppressesStructuralLifecycle = newValue }
  }
  package var withinChurnedSubtree: Bool {
    get { propagated.withinChurnedSubtree }
    set { propagated.withinChurnedSubtree = newValue }
  }
  package var requestDeadline: (@MainActor @Sendable (MonotonicInstant) -> Void)? {
    get { propagated.requestDeadline }
    set { propagated.requestDeadline = newValue }
  }
  package var makeGestureDeadline: (@MainActor @Sendable () -> FrameDeadlineHandle)? {
    get { propagated.makeGestureDeadline }
    set { propagated.makeGestureDeadline = newValue }
  }
  package var gestureSuppressionScopes: [Identity] {
    get { propagated.gestureSuppressionScopes }
    set { propagated.gestureSuppressionScopes = newValue }
  }
  package var presentationTriggerObserver: PresentationTriggerObservationLog? {
    get { propagated.presentationTriggerObserver }
    set { propagated.presentationTriggerObserver = newValue }
  }

  @MainActor
  package var runtimeRegistrations: RuntimeRegistrationSet {
    RuntimeRegistrationSet(
      actionRegistry: draftActionRegistry,
      keyHandlerRegistry: draftKeyHandlerRegistry,
      terminationRegistry: draftTerminationRegistry,
      pointerHandlerRegistry: draftPointerHandlerRegistry,
      gestureRegistry: draftGestureRegistry,
      gestureStateRegistry: draftGestureStateRegistry,
      defaultFocusRegistry: draftDefaultFocusRegistry,
      focusBindingRegistry: draftFocusBindingRegistry,
      focusedValuesRegistry: draftFocusedValuesRegistry,
      scrollPositionRegistry: draftScrollPositionRegistry,
      lifecycleRegistry: draftLifecycleRegistry,
      taskRegistry: draftTaskRegistry,
      preferenceObservationRegistry: draftPreferenceObservationRegistry,
      commandRegistry: draftCommandRegistry,
      dropDestinationRegistry: draftDropDestinationRegistry
    )
  }

  @MainActor
  package func replacingRuntimeRegistrations(
    _ registrations: RuntimeRegistrationSet
  ) -> Self {
    var replaced = self
    replaced.draftActionRegistry = registrations.actionRegistry
    replaced.draftKeyHandlerRegistry = registrations.keyHandlerRegistry
    replaced.draftTerminationRegistry = registrations.terminationRegistry
    replaced.draftPointerHandlerRegistry = registrations.pointerHandlerRegistry
    replaced.draftGestureRegistry = registrations.gestureRegistry
    replaced.draftGestureStateRegistry = registrations.gestureStateRegistry
    replaced.draftDefaultFocusRegistry = registrations.defaultFocusRegistry
    replaced.draftFocusBindingRegistry = registrations.focusBindingRegistry
    replaced.draftFocusedValuesRegistry = registrations.focusedValuesRegistry
    replaced.draftScrollPositionRegistry = registrations.scrollPositionRegistry
    replaced.draftLifecycleRegistry = registrations.lifecycleRegistry
    replaced.draftTaskRegistry = registrations.taskRegistry
    replaced.draftPreferenceObservationRegistry = registrations.preferenceObservationRegistry
    replaced.draftCommandRegistry = registrations.commandRegistry
    replaced.draftDropDestinationRegistry = registrations.dropDestinationRegistry
    return replaced
  }

  /// Creates a public resolve context from authored configuration only.
  public init(
    identity: Identity = .init(components: [] as [IdentityComponent]),
    environment: EnvironmentSnapshot = .init(),
    environmentValues: EnvironmentValues = .init(),
    transaction: TransactionSnapshot = .init(),
    invalidatedIdentities: Set<Identity> = []
  ) {
    self.init(
      identity: identity,
      environment: environment,
      environmentValues: environmentValues,
      transaction: transaction,
      invalidatedIdentities: invalidatedIdentities,
      applyEnvironmentValues: true
    )
  }

  package func child(component: IdentityComponent) -> Self {
    var childContext = Self(
      structuralIdentity: identity.child(component),
      structuralPath: structuralPath.appending(component),
      environment: environment,
      environmentValues: environmentValues,
      transaction: transaction,
      invalidatedIdentities: invalidatedIdentities,
      invalidationSummary: invalidationSummary,
      rootEvaluationReason: rootEvaluationReason,
      applyEnvironmentValues: false
    )
    childContext.propagated = propagated
    childContext.focusedValues = focusedValues
    return childContext
  }

  package func indexedChild(kind: IdentityComponent, index: Int) -> Self {
    child(
      component: .interned(
        kindRawValue: kind.rawValue,
        index: index
      )
    )
  }

  package func replacingIdentity(with identity: Identity) -> Self {
    var replacedContext = Self(
      structuralIdentity: identity,
      structuralPath: structuralPath,
      environment: environment,
      environmentValues: environmentValues,
      transaction: transaction,
      invalidatedIdentities: invalidatedIdentities,
      invalidationSummary: invalidationSummary,
      rootEvaluationReason: rootEvaluationReason,
      applyEnvironmentValues: false
    )
    replacedContext.propagated = propagated
    replacedContext.focusedValues = focusedValues
    return replacedContext
  }

  package func suppressingStructuralLifecycle() -> Self {
    var context = self
    context.suppressesStructuralLifecycle = true
    return context
  }

  /// Marks this context as resolving content through a non-transparent host's
  /// own node. See ``entityHosting``.
  package func asEntityHost() -> Self {
    var context = self
    context.entityHosting = true
    return context
  }

  /// Returns this context resolving under `values` as its inherited authored
  /// environment while keeping the frame-level runtime focus/press state this
  /// context already carries.
  ///
  /// Portal-hosted presentation content resolves under the portal host's
  /// context rather than the presenting declaration's, so the presenter's
  /// authored environment (`.disabled`, `.environment` writes, styles) never
  /// reaches the overlay on its own; overlay entry composition applies the
  /// declaration-captured values through this builder. The focus/press side
  /// fields and the collected `focusedValues` belong to the resolving frame —
  /// adopting the capture's would replay the presenter's focus into the
  /// overlay.
  package func replacingEnvironmentValues(
    _ values: EnvironmentValues
  ) -> Self {
    var copy = self
    var replaced = values
    // Raw side-field access: infrastructure carry-over, not a runtime-focus
    // read attributable to the evaluating node.
    replaced._focusedIdentity = environmentValues._focusedIdentity
    replaced._pressedIdentity = environmentValues._pressedIdentity
    replaced._isFocused = environmentValues._isFocused
    replaced.focusedValues = focusedValues
    copy.environmentValues = replaced
    copy.environment = replaced.applying(to: environment)
    return copy
  }

  package func settingEnvironment<Value>(
    _ keyPath: WritableKeyPath<EnvironmentValues, Value>,
    to value: Value
  ) -> Self {
    var copy = self
    copy.environmentValues[keyPath: keyPath] = value
    let reuseStyle = !Self.isStyleKeyPath(keyPath)
    copy.environment = copy.environmentValues.applying(
      to: copy.environment, reuseStyle: reuseStyle)
    copy.propagated.authoredFocusPressOverrides.formUnion(
      Self.focusPressOverrides(writtenBy: keyPath)
    )
    return copy
  }

  package func transformingEnvironment<Value>(
    _ keyPath: WritableKeyPath<EnvironmentValues, Value>,
    transform: (inout Value) -> Void
  ) -> Self {
    var copy = self
    transform(&copy.environmentValues[keyPath: keyPath])
    let reuseStyle = !Self.isStyleKeyPath(keyPath)
    copy.environment = copy.environmentValues.applying(
      to: copy.environment, reuseStyle: reuseStyle)
    // A transform rooted above the two keys (e.g. `\.self`) can write them
    // without naming them, so value changes count as authored writes too.
    // Raw side-field access: infrastructure comparisons must not record a
    // runtime-focus read on the evaluating node.
    var overrides = Self.focusPressOverrides(writtenBy: keyPath)
    if copy.environmentValues._focusedIdentity != environmentValues._focusedIdentity {
      overrides.insert(.focusedIdentity)
    }
    if copy.environmentValues._pressedIdentity != environmentValues._pressedIdentity {
      overrides.insert(.pressedIdentity)
    }
    copy.propagated.authoredFocusPressOverrides.formUnion(overrides)
    return copy
  }

  private static func focusPressOverrides<Value>(
    writtenBy keyPath: WritableKeyPath<EnvironmentValues, Value>
  ) -> AuthoredFocusPressOverrides {
    let erased: AnyKeyPath = keyPath
    if erased == \EnvironmentValues.focusedIdentity {
      return .focusedIdentity
    }
    if erased == \EnvironmentValues.pressedIdentity {
      return .pressedIdentity
    }
    return []
  }

  private static func isStyleKeyPath<Value>(
    _ keyPath: WritableKeyPath<EnvironmentValues, Value>
  ) -> Bool {
    let erased: AnyKeyPath = keyPath
    return erased == \EnvironmentValues.terminalAppearance
      || erased == \EnvironmentValues.theme
      || erased == \EnvironmentValues.foregroundStyle
      || erased == \EnvironmentValues.tintStyle
      || erased == \EnvironmentValues.isEnabled
  }

  /// Returns the current-frame resolve inputs when the renderer supplied them.
  @MainActor
  package var effectiveFrameResolveInputs: FrameResolveInputs? {
    frameInputs?.inputs
  }

  /// Returns this context refreshed with current-frame resolve inputs.
  @MainActor
  package func applyingCurrentFrameResolveInputs() -> Self {
    var refreshed = self
    // Reader-scoped environment repair. A dirty-frontier re-run invokes an
    // evaluator closure whose captured context predates the frames on which
    // an ancestor's `.environment` write changed and a reuse door served this
    // subtree anyway (it read no such key at the time). A body that *newly*
    // reads one of those keys now — a conditional read, invisible to the
    // reader index that authorized the serve — must observe the current
    // value. Applied ahead of the frame-input refresh so it holds even on the
    // paths that have no renderer-supplied inputs, and ahead of
    // `contextualEnvironmentValues` so the focus bake sees repaired values.
    //
    // This is re-entry-only by construction, never a stale write onto a fresh
    // descent: `ViewGraph.beginEvaluation` clears drift at and below every
    // node it evaluates, and any fresh descent reaching a drifted boundary
    // passes through an ancestor's evaluation first.
    if let viewGraph, viewGraph.hasEnvironmentDrift {
      let drift = viewGraph.environmentDrift(
        for: identity, capturedWriters: refreshed.environmentValues.authoredEnvironmentWriters)
      if !drift.isEmpty {
        refreshed.environmentValues = refreshed.environmentValues.applyingEnvironmentDrift(drift)
        // Tolerated keys are never style keys (a style difference is
        // non-typed divergence and denies the serve outright), so the heavy
        // style fields are reused rather than rebuilt.
        refreshed.environment = refreshed.environmentValues.applying(
          to: refreshed.environment,
          reuseStyle: true
        )
      }
    }
    guard let inputs = refreshed.effectiveFrameResolveInputs else {
      return refreshed
    }
    refreshed.adoptInvalidation(
      inputs.invalidatedIdentities,
      summary: inputs.invalidationSummary
    )
    // Focus/press refresh keeps re-run evaluator closures — whose captured
    // context predates the current frame — in sync with the frame-level focus
    // and press state, which is what lets finite suppression scopes replace
    // root-forced evaluation. An authored `.environment` write must still win
    // below its modifier, so keys the authoring surface owns in this scope are
    // exempt: for them the captured value IS the current value.
    var environmentValues = refreshed.environmentValues
    let authoredOverrides = propagated.authoredFocusPressOverrides
    if !authoredOverrides.contains(.focusedIdentity) {
      environmentValues._focusedIdentity = inputs.environmentValues._focusedIdentity
    }
    if !authoredOverrides.contains(.pressedIdentity) {
      environmentValues._pressedIdentity = inputs.environmentValues._pressedIdentity
    }
    refreshed.environmentValues = Self.contextualEnvironmentValues(
      environmentValues,
      for: refreshed.identity
    )
    refreshed.focusedValues = inputs.focusedValues
    // A value gate wins throughout the pass in which it fires, including
    // nested resolves. A retained evaluator can run again in a later pass
    // without visiting the gate. Resume the enclosing transaction there.
    switch propagated.authoredTransactionOverride {
    case .none:
      refreshed.transaction = inputs.frameTransaction(
        for: refreshed.identity, within: propagated.frameTransactionScope)
    case .persistent:
      break
    case .valueGated(let pass, let outer, let inner):
      guard let current = viewGraph?.resolvePassID, pass != current else { break }
      refreshed.transaction =
        outer
        ?? inputs.frameTransaction(
          for: refreshed.identity, within: propagated.frameTransactionScope)
      if inner.isEmpty {
        refreshed.propagated.authoredTransactionOverride = outer == nil ? .none : .persistent
      } else {
        // An inner unconditional transform may only edit metadata. Apply it
        // to this pass's transaction, once, so its other fields stay current.
        for modifier in inner {
          modifier.apply(to: &refreshed)
        }
        refreshed.propagated.authoredTransactionOverride = .valueGated(
          pass: current, outer: outer, inner: inner)
      }
    }
    refreshed.resolveWorkMetricsRecorder = inputs.resolveWorkMetricsRecorder
    return refreshed
  }

  /// Returns this context with the frame transaction of a write to `node`'s
  /// state, for the evaluation of `node` this context begins.
  ///
  /// A write's frame segment names the identity the reading node is indexed
  /// at. For a view whose body root is a conditional (or a lone `Group`
  /// child), the commit re-keys the view's node to its output, the branch, so
  /// the segment names an identity below the view's own and the refresh at
  /// the view's identity selects the base transaction. The write's
  /// transaction belongs to the node's whole evaluation: the branch content,
  /// which resolves without a view boundary of its own, and, when the write
  /// flips the branch, the branch it produces now (STUI-1335). An authored
  /// transaction above this context keeps winning (F137).
  ///
  /// Content of the branch that has a view boundary of its own refreshes its
  /// transaction at that boundary, by its identity. The returned context
  /// carries the write's segment as its ``FrameTransactionEvaluationScope``,
  /// so the refresh finds it for the branch the write switched to as well: a
  /// `.transition(_:)` there resolves under the write's curve (STUI-1350).
  @MainActor
  package func stampingFrameTransaction(
    forEvaluationOf node: SwiftTUICore.ViewNode
  ) -> Self {
    guard !propagated.authoredTransactionOverride.isAuthored,
      let inputs = effectiveFrameResolveInputs,
      !inputs.animationSegments.isEmpty,
      let viewGraph
    else {
      return self
    }
    let readerIdentity =
      inputs.animationReaderIdentities[node.viewNodeID] ?? viewGraph.stateReaderIdentity(of: node)
    guard readerIdentity != identity else {
      return self
    }
    let plan = FrameAnimationTransactionPlan(
      base: inputs.transaction, segments: inputs.animationSegments)
    guard let segment = plan.segment(for: readerIdentity),
      segment != plan.segment(for: identity)
    else {
      return self
    }
    var stamped = self
    stamped.transaction = plan.transaction(for: readerIdentity)
    stamped.propagated.frameTransactionScope = FrameTransactionEvaluationScope(
      root: identity, segment: segment)
    return stamped
  }

  /// Stores an invalidation set together with the summary already built from
  /// it, without the rebuild a public ``invalidatedIdentities`` write performs.
  /// Building a summary walks every ancestor of every invalidated identity, and
  /// the frame-input refresh runs on every resolve, so the frame's single
  /// precomputed pair is adopted as-is. The caller guarantees `summary` was
  /// built from `identities`.
  package mutating func adoptInvalidation(
    _ identities: Set<Identity>,
    summary: InvalidationSummary
  ) {
    storedInvalidatedIdentities = identities
    invalidationSummary = summary
  }

  /// Returns the effective per-frame invalidation set, preferring renderer-owned
  /// frame inputs when available.
  @MainActor
  package var effectiveInvalidatedIdentities: Set<Identity> {
    effectiveFrameResolveInputs?.invalidatedIdentities ?? invalidatedIdentities
  }

  /// Returns whether retained reuse is suppressed for `identity` in this frame.
  /// Suppressed identities recompute even when disjoint from ordinary
  /// invalidation. The run loop scopes this to focus/press runtime readers and
  /// the old/new focus or press identities. Animation deadline ticks do not
  /// enter the scope because the controller advances them without evaluating
  /// authored views. Focus/press members honor
  /// focus-indicator-inert slot declarations recorded on the member's own
  /// graph node (a `TabView`'s content slot), so a near-root focused container
  /// does not put its whole content subtree into the recompute cone.
  @MainActor
  package func effectiveSuppressesRetainedReuse(
    at identity: Identity
  ) -> Bool {
    guard
      let scope = effectiveFrameResolveInputs?.retainedReuseSuppressionScope
    else {
      return false
    }
    return scope.suppresses(identity: identity) { member, identity in
      viewGraph?.focusIndicatorInertSlotExempts(
        member: member,
        identity: identity
      ) ?? false
    }
  }

  /// Like ``effectiveSuppressesRetainedReuse(at:)`` but for memo reuse
  /// (value-verified): descendant-only matches below a
  /// focus-indicator **value-verified** slot the matched member itself
  /// declared are additionally exempt. A value-verified slot's handed-down
  /// value may flip with the member's focus indicator, so value-blind
  /// retained reuse must stay denied there — but memo reuse proves the
  /// value unchanged before reusing, which covers exactly that hazard.
  /// Ancestor-of-member and exact-member matches are never exempted: a
  /// wholesale focus reader (`isFocused` bake / `@Environment` wrapper)
  /// inside a slot is a scope member in its own right, and its ancestors must
  /// keep recomputing.
  @MainActor
  package func effectiveSuppressesValueVerifiedReuse(
    at identity: Identity
  ) -> Bool {
    guard
      let scope = effectiveFrameResolveInputs?.retainedReuseSuppressionScope
    else {
      return false
    }
    return scope.suppresses(identity: identity) { member, identity in
      guard let viewGraph else {
        return false
      }
      return viewGraph.focusIndicatorInertSlotExempts(
        member: member,
        identity: identity
      )
        || viewGraph.focusIndicatorValueVerifiedSlotExempts(
          member: member,
          identity: identity
        )
    }
  }

  /// Whether this frame's forced evaluation is fully named by a finite
  /// retained-reuse suppression scope. A pure focus/press move can carry no
  /// ordinary invalidation while every identity that must recompute is in the
  /// scope, so a node that already passed the suppression check may take
  /// retained reuse even though the frame's invalidation set is empty.
  @MainActor
  package var effectiveFiniteSuppressionScopeNamesForcedEvaluation: Bool {
    guard
      let scope = effectiveFrameResolveInputs?.retainedReuseSuppressionScope
    else {
      return false
    }
    return !scope.suppressesAll && !scope.isEmpty
  }

  @MainActor
  package var effectiveInvalidationSummary: InvalidationSummary {
    effectiveFrameResolveInputs?.invalidationSummary ?? invalidationSummary
  }

  @MainActor
  package var effectiveProposal: ProposedSize {
    effectiveFrameResolveInputs?.proposal ?? .unspecified
  }

  /// Returns whether `identity` is directly invalidated in this context.
  public func isInvalidated(_ identity: Identity) -> Bool {
    invalidatedIdentities.contains(identity)
  }

  /// Returns whether the invalidation set intersects the subtree rooted at
  /// `identity`.
  public func invalidationAffectsSubtree(
    at identity: Identity? = nil
  ) -> Bool {
    let targetIdentity = identity ?? self.identity
    return invalidationSummary.intersectsSubtree(at: targetIdentity)
  }

  @MainActor
  package func recordResolvedComputation(
    count: Int = 1
  ) {
    resolveWorkMetricsRecorder?.recordResolvedComputation(count: count)
  }

  @MainActor
  package func recordResolvedReuse(
    count: Int = 1
  ) {
    resolveWorkMetricsRecorder?.recordResolvedReuse(count: count)
  }

  @MainActor
  package func trackingObservableAccess<T>(
    source: ObservationRegistration.Source = .view,
    _ apply: () -> T
  ) -> T {
    EnvironmentValuesStorage.binding(environmentValues) {
      observationBridge?.track(identity: identity, source: source, apply) ?? apply()
    }
  }

  private static func contextualEnvironmentValues(
    _ environmentValues: EnvironmentValues,
    for identity: Identity
  ) -> EnvironmentValues {
    // The per-node focus-cone bake. Raw side-field access: this runs for
    // every child context, so reading through the recording getter would
    // flag every node as a runtime-focus reader and defeat the chrome-only
    // member narrowing.
    var resolvedEnvironmentValues = environmentValues
    resolvedEnvironmentValues._isFocused =
      environmentValues._focusedIdentity.map { focusedIdentity in
        identity == focusedIdentity
          || focusedIdentity.isDescendant(of: identity)
          || identity.isDescendant(of: focusedIdentity)
      } ?? false
    return resolvedEnvironmentValues
  }
}

extension ResolveContext {
  /// The runtime registries and lowering seams that `child` / `replacingIdentity`
  /// carry forward unchanged from a parent context. Holding them in one value
  /// type lets those builders propagate the whole set with a single memberwise
  /// copy; `ResolveContext` exposes each member as a forwarding property so call
  /// sites continue to use the flat names.
  package struct PropagatedRegistries: Sendable {
    package var resolveWorkMetricsRecorder: ResolveWorkMetricsRecorder?
    package var draftActionRegistry: ActionRegistry?
    package var draftKeyHandlerRegistry: KeyHandlerRegistry?
    package var draftLifecycleRegistry: LifecycleRegistry?
    package var draftTaskRegistry: TaskRegistry?
    package var draftGestureRegistry: GestureRegistry?
    package var draftGestureStateRegistry: GestureStateRegistry?
    package var draftPointerHandlerRegistry: PointerHandlerRegistry?
    package var draftTerminationRegistry: TerminationRegistry?
    package var draftDefaultFocusRegistry: DefaultFocusRegistry?
    package var draftFocusBindingRegistry: FocusBindingRegistry?
    package var draftFocusedValuesRegistry: FocusedValuesRegistry?
    package var draftScrollPositionRegistry: ScrollPositionRegistry?
    /// See ``ResolveContext/liveScrollPositionRegistry``. Deliberately NOT a
    /// member of ``RuntimeRegistrationSet``: `replacingRuntimeRegistrations`
    /// must leave it untouched so it survives frame-draft replacement.
    package var liveScrollPositionRegistry: ScrollPositionRegistry?
    /// Editor readers route to the committed handler after the draft swap.
    package var liveKeyHandlerRegistry: KeyHandlerRegistry?
    /// See ``ResolveContext/liveFocusBindingRegistry``. Same draft-survival
    /// contract as `liveScrollPositionRegistry`.
    package var liveFocusBindingRegistry: FocusBindingRegistry?
    /// See ``ResolveContext/liveGestureRegistry``. Same draft-survival
    /// contract as `liveScrollPositionRegistry`.
    package var liveGestureRegistry: GestureRegistry?
    package var draftPreferenceObservationRegistry: PreferenceObservationRegistry?
    package var draftCommandRegistry: CommandRegistry?
    package var draftDropDestinationRegistry: DropDestinationRegistry?
    package var invalidationProxy: ResolveInvalidationProxy?
    package var observationBridge: ObservationBridge?
    // A resolve context borrows the runtime's graph. Evaluators and lazy child
    // sources retain contexts on graph-owned nodes, so owning the graph here
    // would keep the entire runtime alive after its renderer is released.
    // The weak storage lives in one fixed-target box rather than in this value
    // aggregate: child context copies share its binding without copying and
    // destroying a weak reference for every derived context.
    private var graphReference: ResolveGraphReference?
    package var viewGraph: ViewGraph? {
      get { graphReference?.value }
      set { graphReference = newValue.map(ResolveGraphReference.init) }
    }
    package var imageAssetResolver: ImageAssetResolver?
    package var frameInputs: FrameResolveInputBox?
    package var animationSegments: [AnimationInvalidationSegment]
    package var suppressesStructuralLifecycle: Bool
    /// True while resolving a synthesized subtree whose values can change
    /// without creating a tracked invalidation for every descendant. Set at
    /// presentation, preference-derived overlay/background, toolbar-strip,
    /// tab-body, and trigger-leaf seams and inherited by every derived
    /// context. Retained reuse and memo reuse both stand down until those
    /// values resolve and commit fresh.
    package var withinChurnedSubtree: Bool
    /// Focus/press environment keys written by an authored `.environment` /
    /// `.transformEnvironment` modifier in this context's scope. Set by
    /// `settingEnvironment` / `transformingEnvironment` at the write point and
    /// inherited by every derived context (like `withinChurnedSubtree`), so
    /// captured evaluator contexts below the modifier keep the marker across
    /// frames. `applyingCurrentFrameResolveInputs` refreshes frame-level
    /// focus/press into captured contexts; keys marked here are exempt because
    /// the authored value must keep winning below its modifier.
    package var authoredFocusPressOverrides: AuthoredFocusPressOverrides
    /// The lifetime of the transaction edit that wins over the frame
    /// transaction across nested resolve boundaries (F137).
    package var authoredTransactionOverride: AuthoredTransactionOverride = .none
    /// The node evaluation this context is inside when that evaluation took
    /// the transaction of a write to its node's state
    /// (``ResolveContext/stampingFrameTransaction(forEvaluationOf:)``).
    /// Inherited by every derived context, so the frame-transaction refresh
    /// at a view boundary inside the evaluation selects the write's segment.
    ///
    /// One reference, so that a context without one, which is nearly every
    /// context, copies nothing for it.
    package var frameTransactionScope: FrameTransactionEvaluationScope?
    /// Chain-node identities of `.gesture(_:including:)` attachments whose
    /// mask excludes `.subviews`, in force over this context's subtree
    /// (SwiftUI's `GestureMask` contract: `.gesture` and `.none` disable
    /// subview gestures). Chained modifier levels share their resolve
    /// context's identity, so an attachment is suppressed exactly when some
    /// scope entry differs from its own `context.identity` — stacked
    /// gestures on the masking chain node stay exempt while genuine subview
    /// attachments (including nested masking nodes) are suppressed.
    /// Registration-time suppression: a suppressed attachment never
    /// registers its recognizer, pointer route, or hit-test metadata.
    /// `GestureAttachmentModifier` mirrors this chain into private
    /// environment-snapshot currency, so a live mask flip denies retained
    /// reuse below the changed attachment and republishes that cone.
    package var gestureSuppressionScopes: [Identity] = []
    /// Forwards deadline requests to the frame scheduler.
    /// Stored as a closure to avoid Sendable constraints on `FrameScheduling`.
    package var requestDeadline: (@MainActor @Sendable (MonotonicInstant) -> Void)?
    package var makeGestureDeadline: (@MainActor @Sendable () -> FrameDeadlineHandle)?
    /// Frame-scoped sink for presentation declaration-emitter observations
    /// (the portal force-queue narrowing's escalation signal). Points at the
    /// stable live-state log, so evaluator closures captured on earlier
    /// frames keep reporting into the current frame's log.
    package var presentationTriggerObserver: PresentationTriggerObservationLog?
    /// A transition with a body that was applied to a view that emits
    /// several views (a `Group`, a `ForEach`, a view whose body has several
    /// roots), on its way down to each of those views. The first view below
    /// that is one view takes it, as if `.transition(_:)` had been written on
    /// it, and resolves its content without it
    /// (`TransitionDistribution.swift`). Inherited by every derived context,
    /// because the views it is for are structural descendants.
    ///
    /// One reference, so that a context without one, which is nearly every
    /// context, copies nothing for it.
    package var elementModifier: ElementModifierPassage?
    /// True while a `List` or a `Table` resolves the structure of content that
    /// has a source of rows. A `ForEach` or an outline that resolves under it
    /// gives the collection its source and realizes no element. Inherited by
    /// the views that only arrange others, and cleared at each view that is a
    /// row (`CollectionContentRole.swift`).
    package var collectsRowSources = false

    package init(
      resolveWorkMetricsRecorder: ResolveWorkMetricsRecorder? = nil,
      draftActionRegistry: ActionRegistry? = nil,
      draftKeyHandlerRegistry: KeyHandlerRegistry? = nil,
      draftLifecycleRegistry: LifecycleRegistry? = nil,
      draftTaskRegistry: TaskRegistry? = nil,
      draftGestureRegistry: GestureRegistry? = nil,
      draftGestureStateRegistry: GestureStateRegistry? = nil,
      draftPointerHandlerRegistry: PointerHandlerRegistry? = nil,
      draftTerminationRegistry: TerminationRegistry? = nil,
      draftDefaultFocusRegistry: DefaultFocusRegistry? = nil,
      draftFocusBindingRegistry: FocusBindingRegistry? = nil,
      draftFocusedValuesRegistry: FocusedValuesRegistry? = nil,
      draftScrollPositionRegistry: ScrollPositionRegistry? = nil,
      draftPreferenceObservationRegistry: PreferenceObservationRegistry? = nil,
      draftCommandRegistry: CommandRegistry? = nil,
      draftDropDestinationRegistry: DropDestinationRegistry? = nil,
      invalidationProxy: ResolveInvalidationProxy? = nil,
      observationBridge: ObservationBridge? = nil,
      viewGraph: ViewGraph? = nil,
      imageAssetResolver: ImageAssetResolver? = nil,
      frameInputs: FrameResolveInputBox? = nil,
      animationSegments: [AnimationInvalidationSegment] = [],
      suppressesStructuralLifecycle: Bool = false,
      withinChurnedSubtree: Bool = false,
      authoredFocusPressOverrides: AuthoredFocusPressOverrides = [],
      requestDeadline: (@MainActor @Sendable (MonotonicInstant) -> Void)? = nil,
      makeGestureDeadline: (@MainActor @Sendable () -> FrameDeadlineHandle)? = nil
    ) {
      self.resolveWorkMetricsRecorder = resolveWorkMetricsRecorder
      self.draftActionRegistry = draftActionRegistry
      self.draftKeyHandlerRegistry = draftKeyHandlerRegistry
      self.draftLifecycleRegistry = draftLifecycleRegistry
      self.draftTaskRegistry = draftTaskRegistry
      self.draftGestureRegistry = draftGestureRegistry
      self.draftGestureStateRegistry = draftGestureStateRegistry
      self.draftPointerHandlerRegistry = draftPointerHandlerRegistry
      self.draftTerminationRegistry = draftTerminationRegistry
      self.draftDefaultFocusRegistry = draftDefaultFocusRegistry
      self.draftFocusBindingRegistry = draftFocusBindingRegistry
      self.draftFocusedValuesRegistry = draftFocusedValuesRegistry
      self.draftScrollPositionRegistry = draftScrollPositionRegistry
      self.draftPreferenceObservationRegistry = draftPreferenceObservationRegistry
      self.draftCommandRegistry = draftCommandRegistry
      self.draftDropDestinationRegistry = draftDropDestinationRegistry
      self.invalidationProxy = invalidationProxy
      self.observationBridge = observationBridge
      self.graphReference = viewGraph.map(ResolveGraphReference.init)
      self.imageAssetResolver = imageAssetResolver
      self.frameInputs = frameInputs
      self.animationSegments = animationSegments
      self.suppressesStructuralLifecycle = suppressesStructuralLifecycle
      self.withinChurnedSubtree = withinChurnedSubtree
      self.authoredFocusPressOverrides = authoredFocusPressOverrides
      self.requestDeadline = requestDeadline
      self.makeGestureDeadline = makeGestureDeadline
    }
  }

  package enum AuthoredTransactionOverride: Sendable {
    case none
    case persistent
    /// The first gate in a pass remembers the persistent transaction outside
    /// it, if any. Nested gates expire together. Preserve inner unconditional
    /// edits as transforms so they do not freeze fields inherited from a gate.
    indirect case valueGated(
      pass: UInt64, outer: TransactionSnapshot?, inner: [TransactionModifier])

    var isAuthored: Bool {
      if case .none = self { return false }
      return true
    }

    func openingGate(pass: UInt64?, transaction: TransactionSnapshot) -> Self {
      // Every gate firing in this pass expires at the same boundary.
      if case .valueGated = self { return self }
      // A standalone resolve has no graph or retained evaluators.
      guard let pass else { return .persistent }
      return .valueGated(pass: pass, outer: isAuthored ? transaction : nil, inner: [])
    }

    func appending(_ modifier: TransactionModifier) -> Self {
      guard case .valueGated(let pass, let outer, let inner) = self else { return .persistent }
      return .valueGated(pass: pass, outer: outer, inner: inner + [modifier])
    }
  }

  /// Environment keys whose in-scope values are owned by an authored
  /// `.environment` / `.transformEnvironment` write. See
  /// ``PropagatedRegistries/authoredFocusPressOverrides``.
  package struct AuthoredFocusPressOverrides: OptionSet, Equatable, Sendable {
    package let rawValue: UInt8

    package init(rawValue: UInt8) {
      self.rawValue = rawValue
    }

    package static let focusedIdentity = Self(rawValue: 1 << 0)
    package static let pressedIdentity = Self(rawValue: 1 << 1)
  }

  package init(
    identity: Identity = .init(components: [] as [IdentityComponent]),
    environment: EnvironmentSnapshot = .init(),
    environmentValues: EnvironmentValues = .init(),
    transaction: TransactionSnapshot = .init(),
    invalidatedIdentities: Set<Identity> = [],
    invalidationSummary: InvalidationSummary? = nil,
    rootEvaluationReason: RootEvaluationReason? = nil,
    draftActionRegistry: ActionRegistry? = nil,
    draftFocusedValuesRegistry: FocusedValuesRegistry? = nil,
    draftKeyHandlerRegistry: KeyHandlerRegistry? = nil,
    draftLifecycleRegistry: LifecycleRegistry? = nil,
    draftTaskRegistry: TaskRegistry? = nil,
    applyEnvironmentValues: Bool
  ) {
    self.init(
      structuralIdentity: identity,
      structuralPath: nil,
      environment: environment,
      environmentValues: environmentValues,
      transaction: transaction,
      invalidatedIdentities: invalidatedIdentities,
      invalidationSummary: invalidationSummary,
      rootEvaluationReason: rootEvaluationReason,
      draftActionRegistry: draftActionRegistry,
      draftFocusedValuesRegistry: draftFocusedValuesRegistry,
      draftKeyHandlerRegistry: draftKeyHandlerRegistry,
      draftLifecycleRegistry: draftLifecycleRegistry,
      draftTaskRegistry: draftTaskRegistry,
      applyEnvironmentValues: applyEnvironmentValues
    )
  }

  private init(
    structuralIdentity identity: Identity,
    structuralPath: StructuralPath?,
    environment: EnvironmentSnapshot = .init(),
    environmentValues: EnvironmentValues = .init(),
    transaction: TransactionSnapshot = .init(),
    invalidatedIdentities: Set<Identity> = [],
    invalidationSummary: InvalidationSummary? = nil,
    rootEvaluationReason: RootEvaluationReason? = nil,
    draftActionRegistry: ActionRegistry? = nil,
    draftFocusedValuesRegistry: FocusedValuesRegistry? = nil,
    draftKeyHandlerRegistry: KeyHandlerRegistry? = nil,
    draftLifecycleRegistry: LifecycleRegistry? = nil,
    draftTaskRegistry: TaskRegistry? = nil,
    applyEnvironmentValues: Bool
  ) {
    let resolvedEnvironmentValues = Self.contextualEnvironmentValues(
      environmentValues,
      for: identity
    )
    self.identity = identity
    self.structuralPath = structuralPath ?? StructuralPath(identity: identity)
    self.environmentValues = resolvedEnvironmentValues
    focusedValues = resolvedEnvironmentValues.focusedValues
    self.environment =
      applyEnvironmentValues
      ? resolvedEnvironmentValues.applying(to: environment)
      : environment
    self.transaction = transaction
    self.storedInvalidatedIdentities = invalidatedIdentities
    self.invalidationSummary =
      invalidationSummary
      ?? .init(invalidatedIdentities: invalidatedIdentities)
    self.rootEvaluationReason = rootEvaluationReason
    self.propagated = PropagatedRegistries(
      resolveWorkMetricsRecorder: .init(),
      draftActionRegistry: draftActionRegistry,
      draftKeyHandlerRegistry: draftKeyHandlerRegistry,
      draftLifecycleRegistry: draftLifecycleRegistry,
      draftTaskRegistry: draftTaskRegistry,
      draftFocusedValuesRegistry: draftFocusedValuesRegistry
    )
  }
}

extension ResolveContext {
  public static func == (
    lhs: ResolveContext,
    rhs: ResolveContext
  ) -> Bool {
    lhs.identity == rhs.identity
      && lhs.structuralPath == rhs.structuralPath
      && lhs.environment == rhs.environment
      && lhs.environmentValues == rhs.environmentValues
      && lhs.transaction == rhs.transaction
      && lhs.invalidatedIdentities == rhs.invalidatedIdentities
      && lhs.rootEvaluationReason == rhs.rootEvaluationReason
      && lhs.draftActionRegistry == rhs.draftActionRegistry
      && lhs.draftDefaultFocusRegistry == rhs.draftDefaultFocusRegistry
      && lhs.draftFocusBindingRegistry == rhs.draftFocusBindingRegistry
      && lhs.draftFocusedValuesRegistry == rhs.draftFocusedValuesRegistry
      && lhs.draftScrollPositionRegistry == rhs.draftScrollPositionRegistry
      && lhs.propagated.liveScrollPositionRegistry == rhs.propagated.liveScrollPositionRegistry
      && lhs.propagated.liveKeyHandlerRegistry == rhs.propagated.liveKeyHandlerRegistry
      && lhs.propagated.liveFocusBindingRegistry == rhs.propagated.liveFocusBindingRegistry
      && lhs.propagated.liveGestureRegistry == rhs.propagated.liveGestureRegistry
      && lhs.draftPreferenceObservationRegistry == rhs.draftPreferenceObservationRegistry
      && lhs.draftKeyHandlerRegistry == rhs.draftKeyHandlerRegistry
      && lhs.draftLifecycleRegistry == rhs.draftLifecycleRegistry
      && lhs.draftTaskRegistry == rhs.draftTaskRegistry
      && lhs.draftCommandRegistry == rhs.draftCommandRegistry
      && lhs.draftDropDestinationRegistry == rhs.draftDropDestinationRegistry
      && lhs.observationBridge == rhs.observationBridge
      && lhs.suppressesStructuralLifecycle == rhs.suppressesStructuralLifecycle
      && lhs.collectsRowSources == rhs.collectsRowSources
  }
}
