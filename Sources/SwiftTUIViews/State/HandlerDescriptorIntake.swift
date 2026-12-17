import SwiftTUICore

// F16 — the single state-owner-scope capture point for runtime handler
// registration.
//
// Before this seam existed, every registration site hand-rolled three steps:
// capture an `ImperativeStateOwnerScopeSnapshot`, stamp the authoritative
// `ResolveContext.environmentValues` over the ambient task-local, and bake
// `withImperativeStateOwnerScope` into the stored closure. Five divergent
// patterns had accumulated (see docs/plans/2026-07-06-010 in the org root):
// sites that skipped the environment stamp read default `@Environment` values
// at dispatch, and the legacy full-`StateOwnerScope` sites additionally
// retained the resolve-time `ViewNode` and never recovered live focused
// values. A missed capture is the stale-`@State`-binding bug family
// (`7e17a984`, `678cc78e`, `c32bf74a`).
//
// `HandlerDescriptorIntake` owns all three steps and the registry forwarding.
// A registration site constructs the intake from its `ResolveContext` and
// hands over the *raw* user closure; the intake wraps it so dispatch always
// runs under the registration-time authoring scope and environment. Sites
// never call `withImperativeStateOwnerScope` or a registry `register`
// directly — the totality guard in `HandlerDescriptorIntakeTotalityTests`
// enforces that by source scrape.
//
// Each initializer selects a scope when both captured and ambient scopes exist.
//
// - `preferringAuthoringScope:` — the construction-time authoring scope (the
//   enclosing body that owns the handler's dynamic properties) wins; the
//   resolve-time ambient context is the fallback. Control-family order
//   (Button): the user's action closure captures the *enclosing* view's
//   `@State`, so the enclosing body's scope is the correct mutation target.
// - `fallbackAuthoringScope:` — the resolve-time
//   ambient context wins; the stored scope from the public API call
//   site is the fallback for registrations that resolve outside an authoring
//   pass. Used by controls such as Toggle.
// - `preferringSnapshot:` — a public-API capture wins over the resolve-time
//   ambient. Lifecycle and key-command modifiers use this when their action
//   closes over the enclosing body's dynamic properties; a lower registration
//   node is not that storage owner and may retire independently.

@MainActor
package struct HandlerDescriptorIntake {
  /// The captured registration scope every handler this intake registers
  /// dispatches under. Exposed for the two seams that carry the scope as a
  /// value instead of registering directly: gesture recognizer decorators
  /// (the closure fires from recognizer state machines, not a registry
  /// dispatch) and toolbar item configs (pre-wrapped at construction).
  package let dispatchScope: ImperativeStateOwnerScopeSnapshot?

  private let context: ResolveContext

  package init(
    context: ResolveContext,
    preferringAuthoringScope authoringScope: StateOwnerScope?
  ) {
    self.context = context
    let scope = authoringScope ?? currentStateOwnerScope()
    dispatchScope =
      (ImperativeStateOwnerScopeSnapshot(scope)
      ?? currentImperativeStateOwnerScopeSnapshot())?
      .withRegistrationEnvironment(context)
  }

  package init(
    context: ResolveContext,
    fallbackAuthoringScope authoringScope: StateOwnerScope? = nil
  ) {
    self.context = context
    dispatchScope =
      (currentImperativeStateOwnerScopeSnapshot()
      ?? ImperativeStateOwnerScopeSnapshot(authoringScope))?
      .withRegistrationEnvironment(context)
  }

  /// Control-family order for a site that captured its snapshot at the public
  /// API call: the construction-time snapshot (the enclosing body that owns
  /// the handler's dynamic properties) wins; the resolve-time ambient is the
  /// fallback. A user closure capturing the enclosing view's `@State` must
  /// dispatch under that body's scope — the ambient during a modifier's
  /// resolve names the node currently evaluating, which below a child node
  /// boundary is NOT the closure's owner (the stale-`@State` family).
  package init(
    context: ResolveContext,
    preferringSnapshot snapshot: ImperativeStateOwnerScopeSnapshot?
  ) {
    self.context = context
    dispatchScope =
      (snapshot ?? currentImperativeStateOwnerScopeSnapshot())?
      .withRegistrationEnvironment(context)
  }

  /// The identity a fired handler's follow-up invalidation should target:
  /// the view that authored the registration.
  package var followUpInvalidationIdentity: Identity? {
    dispatchScope?.viewIdentity
  }

  // MARK: Dispatch wrapping

  /// Dispatch work that reaches a registered target through a reader, a host
  /// request or an asynchronous completion. Keep only the stamped scope so
  /// a pending operation cannot retain the resolve context or its graph.
  struct DeferredDispatch: Sendable {
    fileprivate let scope: ImperativeStateOwnerScopeSnapshot?

    /// An environment action is authored before a registration context exists.
    @MainActor
    static func authored() -> Self {
      Self(scope: currentImperativeStateOwnerScopeSnapshot())
    }

    @MainActor
    func callAsFunction<Result>(_ action: () -> Result) -> Result {
      withImperativeStateOwnerScope(scope, action)
    }
  }

  var deferredDispatch: DeferredDispatch { DeferredDispatch(scope: dispatchScope) }

  package func wrapping<Result>(
    _ body: @escaping @MainActor () -> Result
  ) -> @MainActor () -> Result {
    let scope = dispatchScope
    return {
      withImperativeStateOwnerScope(scope) {
        body()
      }
    }
  }

  package func wrappingSendable<Result>(
    _ body: @escaping @MainActor @Sendable () -> Result
  ) -> @MainActor @Sendable () -> Result {
    let scope = dispatchScope
    return {
      withImperativeStateOwnerScope(scope) {
        body()
      }
    }
  }

  /// Establishes this intake's stamped registration environment as the
  /// ambient storage while `build` runs, leaving the ambient authoring
  /// context untouched. For seams whose handler capture happens inside
  /// nested value builders (gesture recognizer decorators) rather than at a
  /// registry call: the builders self-capture from the ambient, and at a
  /// modifier boundary that ambient environment can predate the attachment
  /// point's environment edits (the c32bf74a gotcha) — this scope makes the
  /// self-capture see the resolve context's authoritative environment.
  package func withRegistrationEnvironmentScope<Result>(
    _ build: () -> Result
  ) -> Result {
    guard let environmentValues = dispatchScope?.environmentValues else {
      return build()
    }
    return EnvironmentValuesStorage.binding(environmentValues) {
      build()
    }
  }

  // MARK: Action family

  package func registerAction(
    identity: Identity,
    followUpInvalidationIdentity followUp: Identity?? = nil,
    accessibilityHandler: ActionRegistry.AccessibilityHandler? = nil,
    handler: @escaping @MainActor () -> Bool
  ) {
    let scope = dispatchScope
    var wrappedAccessibility: ActionRegistry.AccessibilityHandler?
    if let accessibilityHandler {
      wrappedAccessibility = { action in
        withImperativeStateOwnerScope(scope) { accessibilityHandler(action) }
      }
    }
    context.draftActionRegistry?.register(
      identity: identity,
      handler: {
        withImperativeStateOwnerScope(scope) {
          handler()
        }
      },
      accessibilityHandler: wrappedAccessibility,
      followUpInvalidationIdentity: followUp ?? followUpInvalidationIdentity
    )
  }

  // MARK: Key-event family

  package func composeAccessibilityAction(
    identity: Identity, preservingExisting: Bool,
    contribution: @escaping @MainActor (AccessibilityAction) -> AccessibilityActionOutcome?
  ) {
    let scope = dispatchScope
    context.draftActionRegistry?.composeAccessibility(
      identity: identity, preservingExisting: preservingExisting,
      followUpInvalidationIdentity: followUpInvalidationIdentity
    ) { action in
      withImperativeStateOwnerScope(scope) { contribution(action) }
    }
  }

  package func registerKeyPressHandler(
    identity: Identity,
    phase: KeyHandlerRegistry.KeyPressPhase = .control,
    requiresFocusedTarget: Bool = false,
    capturedKey: KeyPress? = nil,
    editor: (any TextEditingEndpoint)? = nil,
    handler: @escaping @MainActor (KeyPress) -> Bool
  ) {
    let scope = dispatchScope
    context.draftKeyHandlerRegistry?.register(
      identity: identity,
      phase: phase,
      requiresFocusedTarget: requiresFocusedTarget,
      capturedKey: capturedKey,
      editor: editor,
      keyPressHandler: { press in
        withImperativeStateOwnerScope(scope) {
          handler(press)
        }
      }
    )
  }

  package func registerFocusedKeyPressHandler(
    identity: Identity,
    handler: @escaping KeyHandlerRegistry.FocusedKeyPressHandler
  ) {
    let scope = dispatchScope
    context.draftKeyHandlerRegistry?.register(
      identity: identity,
      focusedKeyPressHandler: { press, focus in
        withImperativeStateOwnerScope(scope) { handler(press, focus) }
      }
    )
  }

  package func registerPasteHandler(
    identity: Identity,
    handler: @escaping @MainActor (String) -> Bool
  ) {
    let scope = dispatchScope
    context.draftKeyHandlerRegistry?.register(
      identity: identity,
      pasteHandler: { content in
        withImperativeStateOwnerScope(scope) {
          handler(content)
        }
      }
    )
  }

  // MARK: Pointer family

  package func registerPointerHandler(
    route: OwnedRoute,
    structuralKey: Identity? = nil,
    handler: @escaping @MainActor (LocalPointerEvent) -> PointerDispatchOutcome
  ) {
    let scope = dispatchScope
    context.draftPointerHandlerRegistry?.register(
      route: route,
      structuralKey: structuralKey,
      handler: { event in
        withImperativeStateOwnerScope(scope) {
          handler(event)
        }
      }
    )
  }

  package func registerPointerWheelHandler(
    route: OwnedRoute,
    structuralKey: Identity? = nil,
    handler: @escaping @MainActor (LocalPointerEvent) -> PointerDispatchOutcome
  ) {
    let scope = dispatchScope
    context.draftPointerHandlerRegistry?.registerWheel(
      route: route,
      structuralKey: structuralKey,
      handler: { event in
        withImperativeStateOwnerScope(scope) {
          handler(event)
        }
      }
    )
  }

  package func registerPointerHoverHandler(
    route: OwnedRoute,
    structuralKey: Identity? = nil,
    handler: @escaping @MainActor @Sendable (HoverPhase) -> Void
  ) {
    let scope = dispatchScope
    context.draftPointerHandlerRegistry?.registerHover(
      route: route,
      structuralKey: structuralKey,
      handler: { phase in
        withImperativeStateOwnerScope(scope) {
          handler(phase)
        }
      }
    )
  }

  // MARK: Termination family

  package func registerTerminationHandler(
    identity: Identity,
    handler: @escaping @MainActor (TerminationRequest) -> TerminationDisposition
  ) {
    let scope = dispatchScope
    context.draftTerminationRegistry?.register(
      identity: identity,
      handler: { request in
        withImperativeStateOwnerScope(scope) {
          handler(request)
        }
      }
    )
  }

  // MARK: Command family

  package func registerKeyCommand(
    at scope: Identity,
    binding: KeyBinding,
    description: String,
    isEnabled: Bool,
    action: @escaping @MainActor @Sendable () -> Void
  ) {
    let dispatchScope = dispatchScope
    context.draftCommandRegistry?.registerKeyCommand(
      at: scope,
      binding: binding,
      description: description,
      isEnabled: isEnabled,
      action: {
        withImperativeStateOwnerScope(dispatchScope) {
          action()
        }
      }
    )
  }

  // MARK: Drop-destination family

  package func registerDropDestination(
    at scope: Identity,
    handler: @escaping @MainActor @Sendable ([DroppedPath], DropContext) -> Bool
  ) {
    let dispatchScope = dispatchScope
    context.draftDropDestinationRegistry?.register(
      at: scope,
      handler: { paths, dropContext in
        withImperativeStateOwnerScope(dispatchScope) {
          handler(paths, dropContext)
        }
      }
    )
  }

  // MARK: Scroll-position family

  /// `currentOffset` is a read-only projection consulted during layout and
  /// deliberately not wrapped; `applyOffset` mutates authored state and
  /// dispatches under the captured scope.
  package func registerScrollPosition(
    identity: Identity,
    axes: AxisSet = [.horizontal, .vertical],
    currentOffset: @escaping @MainActor () -> RegisteredScrollOffset,
    applyOffset: @escaping @MainActor (RegisteredScrollOffset) -> Void,
    bindingSourceID: AnyID? = nil,
    currentCollectionAnchor: @escaping @MainActor () -> CollectionScrollAnchor? = { nil },
    revealTarget: (@MainActor (ScrollTargetQuery, UnitPoint?) -> Bool?)? = nil,
    collectionTargetIndex: (@MainActor (ScrollTargetQuery) -> Int?)? = nil,
    scrollToEdge: (@MainActor (Edge) -> Bool)? = nil
  ) {
    let scope = dispatchScope
    var wrappedReveal: (@MainActor (ScrollTargetQuery, UnitPoint?) -> Bool?)?
    if let revealTarget {
      wrappedReveal = { query, anchor in
        withImperativeStateOwnerScope(scope) {
          revealTarget(query, anchor)
        }
      }
    }
    var wrappedEdge: (@MainActor (Edge) -> Bool)?
    if let scrollToEdge {
      wrappedEdge = { edge in
        withImperativeStateOwnerScope(scope) {
          scrollToEdge(edge)
        }
      }
    }
    // Deferred collection resolution can finish under a child's ambient node.
    // The scroll route and its replay record belong to the resolved container.
    let ownerNode = context.viewGraph?.node(at: identity) ?? ViewNodeContext.current
    ViewNodeContext.withValue(ownerNode) {
      context.draftScrollPositionRegistry?.register(
        identity: identity,
        axes: axes,
        currentOffset: currentOffset,
        applyOffset: { offset in
          withImperativeStateOwnerScope(scope) {
            applyOffset(offset)
          }
        },
        bindingSourceID: bindingSourceID,
        currentCollectionAnchor: currentCollectionAnchor,
        revealTarget: wrappedReveal,
        collectionTargetIndex: collectionTargetIndex,
        scrollToEdge: wrappedEdge
      )
    }
  }

  // MARK: Lifecycle family

  package func registerAppearHandler(
    identity: Identity,
    ordinal: Int,
    handler: @escaping @MainActor @Sendable () -> Void
  ) -> LifecycleHandlerID? {
    let scope = dispatchScope
    return context.draftLifecycleRegistry?.registerAppear(
      identity: identity,
      ordinal: ordinal,
      handler: {
        withImperativeStateOwnerScope(scope) {
          handler()
        }
      }
    )
  }

  package func registerDisappearHandler(
    identity: Identity,
    ordinal: Int,
    handler: @escaping @MainActor @Sendable () -> Void
  ) -> LifecycleHandlerID? {
    let scope = dispatchScope
    return context.draftLifecycleRegistry?.registerDisappear(
      identity: identity,
      ordinal: ordinal,
      handler: {
        withImperativeStateOwnerScope(scope) {
          handler()
        }
      }
    )
  }

  package func registerChangeHandler(
    identity: Identity,
    ordinal: Int,
    handler: @escaping @MainActor @Sendable () -> Void
  ) -> LifecycleHandlerID? {
    let scope = dispatchScope
    return context.draftLifecycleRegistry?.registerChange(
      identity: identity,
      ordinal: ordinal,
      handler: {
        withImperativeStateOwnerScope(scope) {
          handler()
        }
      }
    )
  }

  // MARK: Task family

  package func registerTask(
    identity: Identity,
    descriptor: TaskDescriptor,
    operation: @escaping @MainActor @Sendable () async -> Void
  ) {
    let scope = dispatchScope
    context.draftTaskRegistry?.register(
      identity: identity,
      registration: .init(
        descriptor: descriptor,
        operation: {
          await withImperativeStateOwnerScope(scope) {
            await operation()
          }
        }
      )
    )
  }

  // MARK: Preference-observation family

  package func registerPreferenceObservation<K: PreferenceKey>(
    identity: Identity,
    key: K.Type,
    value: K.Value,
    observedSubtree: ResolvedNode? = nil,
    action: @escaping @MainActor (K.Value) -> Void
  ) where K.Value: Equatable {
    let scope = dispatchScope
    context.draftPreferenceObservationRegistry?.register(
      identity: identity,
      key: key,
      value: value,
      observedSubtree: observedSubtree,
      action: { newValue in
        withImperativeStateOwnerScope(scope) {
          action(newValue)
        }
      }
    )
  }
}
