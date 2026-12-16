public import SwiftTUICore

/// A reusable transformation applied to a view's content.
///
/// A modifier is a value type — a struct or an enum — for the same reason a
/// ``View`` is: its composed body evaluates through a private per-mount copy
/// the state passes bind.
@MainActor
public protocol ViewModifier {
  associatedtype Body: View
  typealias Content = ViewModifierContent<Self>

  @ViewBuilder
  func body(content: Content) -> Body

  /// Value-type conformance guard; never implement it. The unconstrained
  /// extension below witnesses it for every struct and enum, and the
  /// `Self: AnyObject` overload is unavailable, so a class conformance fails
  /// to compile (plan 2026-08-29-001).
  @_documentation(visibility: internal)
  static var _viewModifierValueTypeWitness: Void { get }
}

extension ViewModifier {
  @_documentation(visibility: internal)
  public static var _viewModifierValueTypeWitness: Void { () }
}

extension ViewModifier where Self: AnyObject {
  @_documentation(visibility: internal)
  @available(
    *, unavailable,
    message:
      "SwiftTUI view modifiers must be value types (a struct or an enum); a class cannot conform to ViewModifier"
  )
  public static var _viewModifierValueTypeWitness: Void { () }
}

extension ViewModifier where Body == Never {
  public func body(content _: Content) -> Body {
    fatalError("\(Self.self) is a primitive modifier and does not expose a composed body.")
  }
}

// The four "content" types of a modifier:
//
// | Type                     | Surface | Role                                              |
// | ------------------------ | ------- | ------------------------------------------------- |
// | `ModifiedContent`        | public  | Stores a view and the modifier applied to it.     |
// |                          |         | `modifier(_:)` returns one. A SwiftUI name.       |
// | `ViewModifierContent`    | public  | The `content` argument of `body(content:)`: an    |
// |                          |         | opaque carrier of the modified view. A modifier   |
// |                          |         | names it `Content`.                               |
// | `ModifierResolveInputs`  | package | What a modifier resolves: the base view and the   |
// |                          |         | scope it was captured under. A primitive modifier |
// |                          |         | takes one. `ViewModifierContent` wraps one.       |
// | `PlaceholderContentView` | public  | The stand-in that a closure-taking modifier, for  |
// |                          |         | example `animation(_:body:)`, gives to its        |
// |                          |         | closure. A SwiftUI name.                          |
@MainActor
package struct ModifierResolveInputs<Base: View> {
  package let base: Base
  package let authoringScope: CapturedSubviewScope?
  /// True when the `ModifiedContent` this content belongs to animates as a
  /// whole, so the base already holds the `animatableData` to present and is
  /// not an animation site of its own.
  package var baseAnimatableDataIsPresented = false

  package init(base: Base, authoringScope: CapturedSubviewScope?) {
    self.base = base
    self.authoringScope = authoringScope
  }

  private func applyStateOwnerScope<Result>(
    _ body: () -> Result
  ) -> Result {
    // An ambient context carrying a per-mount rebase of THIS chain's captured
    // enclosing scope (an outer identity modifier's `resolveOwnedWork`) must stay
    // in effect: the construction capture is per view VALUE, so reinstalling
    // it under a value mounted at several identities would collapse every
    // mount's `@State` onto the one captured owner (stress state identity
    // 004). The origin check keeps this narrow — an ambient rebased from a
    // DIFFERENT scope (foreign capture hosting) still yields to the capture.
    if let captured = authoringScope?.stateOwnerScope {
      if let ambient = currentStateOwnerScope(),
        let origin = ambient.rebasedFromOwnerNodeID,
        origin == captured.authoringNodeID,
        ambient.authoringNodeID != captured.authoringNodeID
      {
        return body()
      }
      return withStateOwnerScope(captured) {
        body()
      }
    }
    return withStateOwnerScope(nil) {
      body()
    }
  }

  package func withDynamicPropertyAuthoringScope<Result>(
    in context: ResolveContext,
    graphNode: SwiftTUICore.ViewNode?,
    _ body: () -> Result
  ) -> Result {
    applyStateOwnerScope {
      let scope = dynamicPropertyStateOwnerScope(
        for: context,
        current: currentStateOwnerScope(),
        viewNode: graphNode
      )
      return withStateOwnerScope(scope, body)
    }
  }

  package func preparedDynamicPropertyContext(
    in fallback: ResolveContext
  ) -> ResolveContext? {
    ForwardedDynamicPropertyPreparationScope.preparedContext(
      for: base,
      fallback: fallback,
      graphNode: ViewNodeContext.current
    )
  }

  private func contentResolveContext(
    in context: ResolveContext
  ) -> ResolveContext {
    guard baseAnimatableDataIsPresented else {
      return dynamicPropertyContentContext(in: context)
    }
    var contentContext = dynamicPropertyContentContext(in: context)
    contentContext.animatableDataPresentedByEnclosure = true
    return contentContext
  }

  private func dynamicPropertyContentContext(
    in context: ResolveContext
  ) -> ResolveContext {
    if let prepared = preparedDynamicPropertyContext(in: context) {
      return prepared
    }
    // Default/structural/entity-routing modifiers cannot prepare their base
    // at the outer wrapper: only this actual content edge knows its node and
    // path. Prepare the whole forwarded value here so a base that is itself a
    // DynamicProperty receives its root update as well as its nested updates,
    // then let the central resolver consume that exact preparation.
    _ = prepareDynamicProperties(in: context)
    return context
  }

  private func applyOwnedStateOwnerScope<Result>(
    in context: ResolveContext,
    _ body: () -> Result
  ) -> Result {
    let rebased = authoringScope?.stateOwnerScope.map { scope in
      StateOwnerScope(
        viewIdentity: context.identity,
        structuralIdentity: context.structuralPath.identityProjection,
        structuralPath: context.structuralPath,
        focusedValues: context.focusedValues,
        viewNode: ViewNodeContext.current,
        authoringNodeID: ViewNodeContext.current?.viewNodeID ?? scope.authoringNodeID,
        stateOwnerHandle: ViewNodeContext.current?.stateOwnerHandle ?? scope.stateOwnerHandle,
        stateGraphScope: ViewNodeContext.current?.ownerGraph.map(StateGraphScopeID.init)
          ?? scope.stateGraphScope,
        defaultFocusOrdinalTracker: scope.defaultFocusOrdinalTracker,
        rebasedFromOwnerNodeID: scope.authoringNodeID
      )
    }
    return withStateOwnerScope(rebased) {
      body()
    }
  }

  package func resolveElementsWork(in context: ResolveContext) -> ResolveWork<[ResolvedNode]> {
    applyStateOwnerScope {
      resolveNodeWork(base, in: contentResolveContext(in: context)).map {
        consumeDeclaredChild(
          $0, resolvedUnder: context.identity,
          in: context.viewGraph, policy: .declaredBuilder)
      }
    }
  }

  /// Resolves the base to the views it declares, as a container that the
  /// base were written in would take them.
  ///
  /// A base that only arranges other views (a `Group`, the views of a
  /// builder) gets no graph node of its own this way, as it gets none in a
  /// container. With a node of its own, a base that emits one view hands
  /// that view up stamped with the base's node, and the view changes graph
  /// node whenever the number of views crosses between one and two. Any
  /// other base resolves as ``resolveElementsWork(in:)`` resolves it.
  package func resolveDeclaredElementsWork(
    in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    guard base is any DeclaredChildrenView else {
      return resolveElementsWork(in: context)
    }
    return applyStateOwnerScope {
      resolveDeclaredChildrenWork(
        base, in: contentResolveContext(in: context), kindName: .group)
    }
  }

  /// Runs a user-authored closure carried by the modifier *value* under the
  /// authoring scope captured when the modifier was constructed (the
  /// enclosing body). Dynamic-property reads inside such closures must reach
  /// the authoring owner's state slots: the ambient context during a
  /// modifier's resolve names the node currently evaluating, which — below a
  /// child node boundary, or on a selective re-resolution that never re-ran
  /// the authoring body — is NOT the closure's owner, so an unwrapped read
  /// would seed and then forever serve a foreign node's slot (the
  /// stale-`@State`-binding family; `HandlerDescriptorIntake`'s
  /// construction-scope preference is the dispatch-side twin of this seam).
  /// A modifier with no captured scope leaves the ambient context untouched.
  package func withAuthoredClosureScope<Result>(
    _ body: () -> Result
  ) -> Result {
    guard let scope = authoringScope?.stateOwnerScope else {
      return body()
    }
    return withStateOwnerScope(scope) {
      body()
    }
  }

  package func resolveWork(in context: ResolveContext) -> ResolveWork<ResolvedNode> {
    applyStateOwnerScope {
      resolveNodeWork(base, in: contentResolveContext(in: context))
    }
  }

  package func resolveOwnedWork(in context: ResolveContext) -> ResolveWork<ResolvedNode> {
    applyOwnedStateOwnerScope(in: context) {
      resolveNodeWork(base, in: contentResolveContext(in: context)).map { completed in
        var resolved = completed
        resolved.structuralPath = context.structuralPath
        return resolved
      }
    }
  }

  package func prepareDynamicProperties(
    in context: ResolveContext
  ) -> DynamicPropertyUpdateResult {
    let routeIdentity = entityRouteIdentity(for: base, in: context)
    let graphNode: SwiftTUICore.ViewNode?
    if let routeIdentity,
      let routed = context.viewGraph?.nodeForEntityIdentity(routeIdentity)
    {
      graphNode = routed
    } else {
      graphNode = context.viewGraph?.prepareDynamicPropertyUpdate(
        identity: context.identity,
        entityIdentity: routeIdentity
      )
    }
    let forwardedContext = AdditionalDynamicPropertyUpdateContext(
      resolveContext: context,
      graphNode: graphNode
    )
    // The prepared copy is what the nested central resolve must consume, so
    // it is recorded with the certificate and substituted there (plan
    // 2026-08-30-001 §3.5). `self` stays untouched: this value is a per-edge
    // carrier, and the authored `base` is still the memo/reuse witness.
    var prepared = base
    let result = EnvironmentValuesStorage.binding(context.environmentValues) {
      ViewNodeContext.withCurrentValue(graphNode) {
        withDynamicPropertyAuthoringScope(
          in: context,
          graphNode: graphNode
        ) {
          runForwardedDynamicPropertyUpdates(on: &prepared, in: forwardedContext)
        }
      }
    }
    ForwardedDynamicPropertyPreparationScope.record(
      prepared,
      context: context,
      graphNode: graphNode,
      result: result
    )
    return result
  }
}

@MainActor
package protocol PrimitiveViewModifier: ViewModifier where Body == Never {
  func makeResolveWork<Base: View>(
    content: ModifierResolveInputs<Base>, in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]>

  func resolve<Base: View>(
    content: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> [ResolvedNode]
}

/// A primitive modifier that resolves its content at its own node, under a
/// context it derives from the one it was given: an environment write, a
/// composed action.
///
/// `ModifiedContent` updates its content's dynamic properties before the
/// modifier resolves, and it can do that only under the exact context the
/// content will see. This protocol is where a modifier states that context;
/// the requirement has no default, so a conforming modifier cannot omit it.
///
/// A primitive modifier that does not conform states nothing. Structural,
/// entity-routing, and arbitrary-context modifiers are in that group. Their
/// content updates at the nested central resolve, which owns the update and
/// the lease, and a content with a dynamic-property surface denies the outer
/// reuse door. `ContextEditingModifierTotalityTests` lists every modifier that
/// edits its content's context and still states nothing.
@MainActor
package protocol ContextEditingPrimitiveViewModifier: PrimitiveViewModifier {
  /// Returns the exact same-node context in which this modifier resolves its
  /// content.
  ///
  /// The result must keep the identity and the structural path of `context`.
  /// `ModifiedContent` treats a result that moves either as uncertified.
  func dynamicPropertyContentPreparation<Base: View>(
    content: ModifierResolveInputs<Base>,
    in context: ResolveContext
  ) -> ResolveContext
}

extension PrimitiveViewModifier {
  package func makeResolveWork<Base: View>(
    content: ModifierResolveInputs<Base>, in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    .deferred { .value(resolve(content: content, in: context)) }
  }
}

package protocol IterativePrimitiveViewModifier: PrimitiveViewModifier {}

extension IterativePrimitiveViewModifier {
  package func resolve<Base: View>(
    content: ModifierResolveInputs<Base>, in context: ResolveContext
  ) -> [ResolvedNode] {
    makeResolveWork(content: content, in: context).run()
  }
}

/// Keep the base and its scope together across type erasure. A composed
/// modifier sees the same carrier type for every base it can be applied to.
@MainActor
protocol ComposedModifierInputs {
  func resolveContent(in context: ResolveContext) -> ResolveWork<[ResolvedNode]>
  func compareInputs(to other: any ComposedModifierInputs) -> MemoComparison?
}

extension ModifierResolveInputs: ComposedModifierInputs {
  func resolveContent(in context: ResolveContext) -> ResolveWork<[ResolvedNode]> {
    _ = prepareDynamicProperties(in: context)
    return resolveElementsWork(in: context)
  }

  func compareInputs(to other: any ComposedModifierInputs) -> MemoComparison? {
    guard let other = other as? Self,
      baseAnimatableDataIsPresented == other.baseAnimatableDataIsPresented
    else { return .changed }
    switch (authoringScope, other.authoringScope) {
    case (nil, nil): break
    case (let lhs?, let rhs?) where lhs.matchesForMemo(rhs): break
    default: return .changed
    }
    // The carrier has not prepared its base yet. A value comparison cannot
    // certify the result of a dynamic-property update that has not run.
    // A forced render can also reach this carrier. Do not hide a nested
    // reference-identity plan behind its erased type.
    guard !hasDynamicPropertyUpdateSurface(base),
      !hasDynamicPropertyUpdateSurface(other.base),
      MemoComparisonPlanCache.mayServeUnderUncertifiedEmptyInvalidation(Base.self)
    else { return nil }
    return MemoValueComparator.compareForReuse(base, other.base)
  }
}

public struct ViewModifierContent<Modifier: ViewModifier>: PrimitiveView, IterativeResolvableView {
  // Keep the existential behind a concrete field. Dynamic-property discovery
  // would otherwise walk the erased inputs on every carrier evaluation.
  private struct Storage {
    let inputs: any ComposedModifierInputs
  }
  private let storage: Storage

  package init<Base: View>(
    base: Base,
    authoringScope: CapturedSubviewScope?,
    baseAnimatableDataIsPresented: Bool = false
  ) {
    var inputs = ModifierResolveInputs(
      base: base,
      authoringScope: authoringScope
    )
    inputs.baseAnimatableDataIsPresented = baseAnimatableDataIsPresented
    storage = Storage(inputs: inputs)
  }

  public var body: Never {
    fatalError("ViewModifier.Content is an opaque modifier-content carrier.")
  }

  package func makeResolveWork(in context: ResolveContext) -> ResolveWork<[ResolvedNode]> {
    // A composed modifier may place this carrier at any point in its body (or
    // omit it). The resolve work of a view calls `makeResolveWork(in:)` of a
    // `ResolvableView` directly (`lowerOrEvaluateBody`), so
    // this carrier itself is the only exact pre-content seam: prepare here,
    // then let the nested central resolve consume the result.
    var context = context
    let key = ObjectIdentifier(SampledBodyScope.self)
    if !context.transaction.customValues.isEmpty,
      let scope = context.transaction.customValues[key]?.unwrap(as: SampledBodyScope.self),
      scope.modifier == ObjectIdentifier(Modifier.self)
    {
      context.transaction.customValues[key] = nil
      if context.transaction.animationRequest == .inherit {
        context.transaction.animationRequest = .animate(scope.animation)
      }
    }
    return storage.inputs.resolveContent(in: context)
  }
}

extension ViewModifierContent: ForwardedMemoValue {
  package func compareMemoInputs(to other: Any) -> MemoComparison? {
    guard let other = other as? Self else { return .changed }
    return storage.inputs.compareInputs(to: other.storage.inputs)
  }
}

public struct ModifiedContent<Content, Modifier> {
  public var content: Content
  public var modifier: Modifier
  package var authoringScope: CapturedSubviewScope

  @MainActor
  public init(content: Content, modifier: Modifier) {
    self.content = content
    self.modifier = modifier
    authoringScope = makeCapturedSubviewScope()
  }
}

extension ModifiedContent: View where Content: View, Modifier: ViewModifier {
  public var body: some View {
    // Primitive modifiers resolve their content directly and have no body to
    // bind. Trap before capture binding: Swift 6.3.3 crashes while optimizing
    // that unreachable path for some variadic content with actor checks on.
    if Modifier.Body.self == Never.self {
      fatalError("A primitive modifier does not expose a composed body.")
    }
    // Capture-bind pass (plan 2026-08-20-001): the modifier is a forwarded
    // payload — `updateAdditionalDynamicProperties` runs its `@State` as its
    // own root with root-relative paths — so it binds as its own root here,
    // at the seam its body runs, under the same ambient scope. Binding it as
    // a nested field of this wrapper would append a field path the update
    // pass never claims (the outer walk excludes fields 0/1 for the same
    // reason).
    let bound = bindingForwardedDynamicPropertyCaptures(modifier)
    // A `ModifiedContent` whose content and modifier both conform to
    // `Animatable` animates as one value: the resolver wrote the presented
    // data into this copy, content included, so the content is not a second
    // animation site.
    let carrier = ViewModifierContent<Modifier>(
      base: content,
      authoringScope: authoringScope,
      baseAnimatableDataIsPresented: AnimatableSiteDetection.kind(of: Self.self) == .view
    )
    #if DEBUG
      return withBodyChangeScope(bound, kind: .modifier) {
        bound.body(content: carrier)
      }
    #else
      return bound.body(content: carrier)
    #endif
  }
}

extension ModifiedContent: AdditionalDynamicPropertyUpdating
where Content: View, Modifier: ViewModifier {
  package func ownsDynamicPropertyTraversal(ofStoredFieldAt index: Int) -> Bool {
    // The modifier is forwarded here. Content is either prepared under an
    // explicitly certified same-node primitive context, or updated by the
    // actual structural/composed carrier. Outer reflection must never walk it
    // under a guessed node/path first.
    index == 0 || index == 1
  }

  package mutating func updateAdditionalDynamicProperties(
    in context: AdditionalDynamicPropertyUpdateContext
  ) -> DynamicPropertyUpdateResult {
    // In place: `body` reads `self.modifier`, and this value IS the working
    // copy the body evaluation consumes, so a wrapper's stored mutation in a
    // composed modifier is visible to the modifier body that runs next.
    var result = runForwardedDynamicPropertyUpdates(on: &modifier, in: context)
    guard let contextEditing = modifier as? any ContextEditingPrimitiveViewModifier else {
      // A composed modifier may place Content anywhere in an arbitrary body,
      // and a primitive modifier that states no content context is
      // structural, entity-routing, or keeps its context edit to its own
      // resolve. The outer wrapper cannot invent a preparation context for
      // either. Deny outer reuse; the content updates once at its real node:
      // the ViewModifierContent carrier, or the primitive's content edge,
      // which enters resolveNode with the exact child or routed context.
      return hasDynamicPropertyUpdateSurface(content)
        ? result.merging(.uncertified)
        : result
    }

    let inputs = ModifierResolveInputs(
      base: content,
      authoringScope: authoringScope
    )
    let contentContext = contextEditing.dynamicPropertyContentPreparation(
      content: inputs,
      in: context.resolveContext
    )
    guard
      contentContext.identity == context.resolveContext.identity,
      contentContext.structuralPath == context.resolveContext.structuralPath
    else {
      // A stated context that moves the node is fail-closed.
      return hasDynamicPropertyUpdateSurface(content)
        ? result.merging(.uncertified)
        : result
    }
    result = result.merging(inputs.prepareDynamicProperties(in: contentContext))
    return result
  }

  package func hasAdditionalDynamicPropertyUpdateSurface() -> Bool {
    hasDynamicPropertyUpdateSurface(content)
      || hasDynamicPropertyUpdateSurface(modifier)
  }
}

extension ModifiedContent: ViewModifier where Content: ViewModifier, Modifier: ViewModifier {
  public func body(content: ViewModifierContent<Self>) -> some View {
    content
      .modifier(self.content)
      .modifier(modifier)
  }
}

extension ModifiedContent: IterativeResolvableView, ResolvableView
where Content: View, Modifier: PrimitiveViewModifier {
  package func makeResolveWork(in context: ResolveContext) -> ResolveWork<[ResolvedNode]> {
    let inputs = ModifierResolveInputs(
      base: content,
      authoringScope: authoringScope
    )
    if let perElement = modifier as? any PerElementViewModifier {
      // A source has no realized identities yet. Carry even built-in
      // transitions to the rows so registration happens at realization.
      // Section metadata, including separator visibility, belongs to
      // the section node even when the section supplies lazy rows.
      let role =
        context.collectsRowSources
        ? SwiftTUIViews.collectionContentRole(of: Content.self) : .row
      let forwardToRows = role.hasRowSource && !(role.isSection && modifier is DrawMetadataModifier)
      if forwardToRows
        || (perElement.distributesOverElements
          && viewDistributesElements(
            Content.self, forTransition: modifier is TransitionRegistrationModifier))
      {
        return perElement.distribute(inputs, in: context)
      }
    }
    return withDynamicPropertyUpdateScope(modifier, for: context) {
      modifier.makeResolveWork(content: inputs, in: context)
    }
  }
}

extension ModifiedContent: EntityRouteProvidingView
where Content: View, Modifier: ViewModifier {
  package func resolveEntityRouteIdentity(in context: ResolveContext) -> EntityIdentity? {
    // A `.id(_:)` sets the identity of the *entire* modified view up to that
    // point, so modifiers applied outside it (e.g. `.task`, `.onAppear`) belong
    // to the same entity and must resolve their view node through the same
    // entity route. When this wrapper's own modifier does not provide the route,
    // forward the one carried by the wrapped content so the outer wrappers bind
    // to the entity node in the same render as an `.id` rebind instead of the
    // departing structural-slot node.
    if let entityModifier = modifier as? any EntityRouteProvidingModifier {
      return entityModifier.resolveEntityRouteIdentity(in: context)
    }
    return contentEntityRouteProvider?.resolveEntityRouteIdentity(in: context)
  }

  package var providesHostEscapingEntityRoute: Bool {
    // Mirrors the forwarding cascade above: escaping-ness is a property of
    // whichever provider actually supplies the route.
    if let entityModifier = modifier as? any EntityRouteProvidingModifier {
      return entityModifier.providesHostEscapingEntityRoute
    }
    return contentEntityRouteProvider?.providesHostEscapingEntityRoute ?? false
  }

  private var contentEntityRouteProvider: (any EntityRouteProvidingView)? {
    // A transition body mounts its content below a TransitionContent node.
    // Forwarding the content's .id to the body root would let the content
    // reclaim that same graph node from inside the boundary (STUI-1606).
    if let registration = modifier as? TransitionRegistrationModifier,
      registration.transition.bodyBox != nil
    {
      return nil
    }
    return content as? any EntityRouteProvidingView
  }
}

extension ModifiedContent: Sendable where Content: Sendable, Modifier: Sendable {}

extension ModifiedContent: Identifiable where Content: Identifiable {
  public typealias ID = Content.ID

  public var id: Content.ID {
    content.id
  }
}

extension ModifiedContent: ActionScope where Content: ActionScope {}

extension ModifiedContent: Equatable where Content: Equatable, Modifier: Equatable {
  public static func == (
    lhs: ModifiedContent<Content, Modifier>,
    rhs: ModifiedContent<Content, Modifier>
  ) -> Bool {
    lhs.content == rhs.content
      && lhs.modifier == rhs.modifier
  }
}

extension ModifiedContent: Animatable where Content: Animatable, Modifier: Animatable {
  public typealias AnimatableData = AnimatablePair<Content.AnimatableData, Modifier.AnimatableData>

  public var animatableData: AnimatableData {
    get {
      .init(content.animatableData, modifier.animatableData)
    }
    set {
      content.animatableData = newValue.first
      modifier.animatableData = newValue.second
    }
  }
}

extension View {
  public func modifier<M: ViewModifier>(
    _ modifier: M
  ) -> ModifiedContent<Self, M> {
    ModifiedContent(
      content: self,
      modifier: modifier
    )
  }
}

extension ViewModifier {
  public func concat<M: ViewModifier>(
    _ modifier: M
  ) -> ModifiedContent<Self, M> {
    ModifiedContent(
      content: self,
      modifier: modifier
    )
  }
}
