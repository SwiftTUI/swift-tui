package import SwiftTUICore

// The state owner scope — runtime identity carried across a resolve pass.
//
// `StateOwnerScope` is the task-local that travels alongside view resolution:
// it names the view currently authoring (`viewIdentity`), its structural
// position (`structuralIdentity`), the focused values in scope, and the live
// `ViewNode` backing it. `@State` storage, bindings, and imperative callbacks
// all key off this identity, so the graph-scoped identity helpers that map a
// view identity into per-graph storage live here too.
//
// Split out of `State.swift` so that file stays focused on the `@State`
// property wrapper and its backing storage. `StateSlotOrdinals` stays with
// `State.swift` — it is storage-slot machinery, not state-owner-scope
// machinery. The `DefaultFocusOrdinalTracker` that this scope carries is
// declared beside default focus, in `Focus/DefaultFocus.swift`.

/// A registered node's handle is the only source of its graph scope. A
/// detached scope can still carry a graph ID for focused value lookup,
/// without granting access to a state slot.
private enum StateOwnerRegistration: Sendable {
  case registered(StateOwnerHandle)
  case detached(StateGraphScopeID?)

  init(handle: StateOwnerHandle?, graphScope: StateGraphScopeID?) {
    if let handle {
      self = .registered(handle)
    } else {
      self = .detached(graphScope)
    }
  }

  var handle: StateOwnerHandle? {
    guard case .registered(let handle) = self else { return nil }
    return handle
  }

  var graphScope: StateGraphScopeID? {
    switch self {
    case .registered(let handle): handle.graphScope
    case .detached(let graphScope): graphScope
    }
  }
}

@MainActor
package struct StateOwnerScope {
  /// Owner identity — used for invalidation routing, `@State` ownership,
  /// and follow-up identity captured by control action closures. Stable
  /// across per-iteration content expansion inside containers like
  /// `ForEach`; identifies the view struct currently authoring, not the
  /// structural position of a repeated child.
  var viewIdentity: Identity
  /// Structural identity — the authoring "position" in the view tree.
  /// Identity-deriving modifiers such as `.panel()` read this so they
  /// can distinguish per-iteration instances inside a `ForEach`. At the
  /// outermost authoring scope this equals `viewIdentity`; container
  /// iteration (e.g. `ForEach`) is the only context that diverges them.
  var structuralIdentity: Identity
  var structuralPath: StructuralPath
  var focusedValues: FocusedValues
  // Captured authoring scopes identify an owner; they do not own its lifetime.
  // Controls stored in a node's evaluator may capture an ancestor's scope.
  // The graph owns live nodes and stateOwnerHandle rejects retired owners.
  weak var viewNode: SwiftTUICore.ViewNode?
  /// The node that authored this scope. A detached author can have an
  /// ID before it has a handle. Rebasing onto a live host preserves the
  /// author's ID for capture matching and adopts the host's handle for
  /// storage. The two IDs can then differ, including after capture.
  let authoringNodeID: SwiftTUICore.ViewNodeID?
  private let registration: StateOwnerRegistration
  /// Stable graph + owner-node address for stateful property wrappers. It
  /// never follows authored identity into a new entity lifetime.
  var stateOwnerHandle: StateOwnerHandle? { registration.handle }
  var stateGraphScope: StateGraphScopeID? { registration.graphScope }
  var defaultFocusOrdinalTracker: DefaultFocusOrdinalTracker = .init()
  /// When this context is a per-mount rebase of a captured enclosing scope
  /// (an identity modifier's `resolveOwnedWork`), the owner the capture named
  /// before the rebase. A modifier chain about to reinstall a construction
  /// capture with this same owner is looking at the scope this context was
  /// derived from — the ambient rebase is the mount-specific refinement and
  /// must win, or every mount of a shared view value collapses onto the one
  /// captured owner (stress state identity 004).
  var rebasedFromOwnerNodeID: SwiftTUICore.ViewNodeID?

  /// Primary initializer. `structuralIdentity` defaults to `viewIdentity`
  /// so non-iterating construction sites (the common case) need not
  /// distinguish the two — they're equal. `ForEach` is the only writer
  /// that currently diverges them by supplying a per-iteration
  /// `structuralIdentity`.
  init(
    viewIdentity: Identity,
    structuralIdentity: Identity? = nil,
    structuralPath: StructuralPath? = nil,
    focusedValues: FocusedValues,
    viewNode: SwiftTUICore.ViewNode? = nil,
    authoringNodeID: SwiftTUICore.ViewNodeID? = nil,
    stateOwnerHandle: StateOwnerHandle? = nil,
    stateGraphScope: StateGraphScopeID? = nil,
    defaultFocusOrdinalTracker: DefaultFocusOrdinalTracker = .init(),
    rebasedFromOwnerNodeID: SwiftTUICore.ViewNodeID? = nil
  ) {
    self.viewIdentity = viewIdentity
    let resolvedStructuralPath =
      structuralPath ?? structuralIdentity.map(StructuralPath.init(identity:))
      ?? StructuralPath(identity: viewIdentity)
    self.structuralPath = resolvedStructuralPath
    self.structuralIdentity = structuralIdentity ?? resolvedStructuralPath.identityProjection
    self.focusedValues = focusedValues
    self.viewNode = viewNode
    self.authoringNodeID = authoringNodeID ?? viewNode?.viewNodeID
    let resolvedHandle = stateOwnerHandle ?? viewNode?.stateOwnerHandle
    if let stateGraphScope, let resolvedHandle {
      precondition(
        stateGraphScope == resolvedHandle.graphScope,
        "StateOwnerScope state graph scope and owner handle diverged"
      )
    }
    registration = .init(
      handle: resolvedHandle,
      graphScope: stateGraphScope ?? viewNode?.ownerGraph.map(StateGraphScopeID.init))
    self.defaultFocusOrdinalTracker = defaultFocusOrdinalTracker
    self.rebasedFromOwnerNodeID = rebasedFromOwnerNodeID
  }
}

package enum StateOwnerScopeStorage {
  @TaskLocal static var taskLocalCurrent: StateOwnerScope?
  /// Stack-lean ambient slot; see ``stackLeanResolveProfile``.
  @MainActor static var leanCurrent: StateOwnerScope?

  @MainActor
  static var current: StateOwnerScope? {
    // Lean reads fall back to the task-local: async scopes (task-closure
    // dispatch, async frame protocol) always bind task-locally — a plain
    // slot would leak across interleaved jobs at suspension points — and a
    // slot-only read would leave their binding invisible, degrading every
    // state write inside a `.task` closure to a detached seed box (no
    // invalidation — the WASI Game-of-Life freeze). Sync binds always
    // restore on exit, so a non-nil slot is genuinely the innermost scope.
    stackLeanResolveProfile ? (leanCurrent ?? taskLocalCurrent) : taskLocalCurrent
  }
}

@MainActor
package func currentStateOwnerScope() -> StateOwnerScope? {
  StateOwnerScopeStorage.current
}

@MainActor
func graphScopeID(for context: StateOwnerScope?) -> StateGraphScopeID? {
  context?.stateGraphScope
    ?? context?.viewNode?.ownerGraph.map(StateGraphScopeID.init)
}

@MainActor
package func stateStorageOwner(
  for context: StateOwnerScope
) -> StateOwnerHandle? {
  context.stateOwnerHandle ?? context.viewNode?.stateOwnerHandle
}

/// The node a container's own dynamic properties declare their storage on,
/// and the identity a capture of that storage refreshes toward.
package struct DeclarationStorageOwner {
  package var handle: StateOwnerHandle
  package var identity: Identity
}

/// The owner a container's own dynamic properties declare their storage on:
/// the node the container evaluates on.
///
/// A scope normally names that node as its state owner, and the two agree.
/// They part when a body runs under an enclosing view's scope:
///
/// - A scope rebased onto another node keeps naming the enclosing owner: a
///   style body, a scoped `AnyView` payload, a layout-realized root.
/// - A reinstalled capture of that scope names no node at all: an authored
///   label or content slot, whose root view evaluates on the slot's node
///   without a scope of its own.
///
/// The scope names the enclosing owner so that state the enclosing view
/// captured and the handlers it registered stay where they were. The
/// container's own declarations still belong to the node evaluating it. The
/// enclosing owner is shared by every container its view hosts and a slot is
/// keyed by declaration site alone, so declaring there gave every styled
/// control of one view, and every label of one view type, the same slot.
///
/// Both passes that bind a declaration read this: the update pass, which
/// binds the wrapper's box, and the capture-bind pass, which binds the copy.
@MainActor
package func declarationStorageOwner(
  for context: StateOwnerScope
) -> DeclarationStorageOwner? {
  if let hosted = hostedDeclaringNode(for: context) {
    return DeclarationStorageOwner(handle: hosted.handle, identity: hosted.node.identity)
  }
  return stateStorageOwner(for: context).map {
    DeclarationStorageOwner(handle: $0, identity: context.viewIdentity)
  }
}

/// ``declarationStorageOwner(for:)`` without the refresh identity, for the
/// wrappers that bind a slot and need nothing else. It runs for every
/// wrapper of every view, so it avoids copying an identity it would drop.
@MainActor
package func declarationStorageOwnerHandle(
  for context: StateOwnerScope
) -> StateOwnerHandle? {
  hostedDeclaringNode(for: context)?.handle ?? stateStorageOwner(for: context)
}

/// The node evaluating the container, when it is not the owner the scope
/// names. The common case is that the scope names the evaluating node, so
/// the node IDs are compared before the node is asked for its handle, which
/// costs a graph lookup.
@MainActor
private func hostedDeclaringNode(
  for context: StateOwnerScope
) -> (node: SwiftTUICore.ViewNode, handle: StateOwnerHandle)? {
  guard let node = context.viewNode ?? ViewNodeContext.current,
    node.viewNodeID != context.stateOwnerHandle?.ownerNodeID,
    let handle = node.stateOwnerHandle
  else {
    return nil
  }
  return (node, handle)
}

/// Resolves the live owner node a state owner scope names, for property
/// wrappers whose accesses run outside any resolve pass (a `.task` loop, a
/// gesture or action callback). During a resolve pass the enclosing graph is
/// the source of truth; the captured scope must match it so a scoped subtree
/// never reaches into a different graph than the one resolving it. Outside a
/// resolve pass the live graph is recovered from the captured scope via
/// `LiveViewGraphRegistry` — weak, so a retired graph yields nil and the
/// caller falls back to its seed storage.
@MainActor
package func liveAuthoringOwnerNode(
  stateOwnerHandle: StateOwnerHandle?
) -> SwiftTUICore.ViewNode? {
  guard let stateOwnerHandle else {
    return nil
  }

  if ViewNodeContext.current != nil {
    guard let currentGraph = ViewNodeContext.current?.ownerGraph else {
      return nil
    }
    guard stateOwnerHandle.graphScope == StateGraphScopeID(currentGraph) else {
      return nil
    }
    return currentGraph.nodeForViewNodeID(stateOwnerHandle.ownerNodeID)
  }
  return LiveViewGraphRegistry.node(for: stateOwnerHandle)
}

package struct CapturedStateOwnerScopeSnapshot: Sendable {
  package let viewIdentity: Identity
  package let structuralIdentity: Identity
  package let structuralPath: StructuralPath
  package let focusedValues: FocusedValues
  package let authoringNodeID: SwiftTUICore.ViewNodeID?
  private let registration: StateOwnerRegistration
  package var stateOwnerHandle: StateOwnerHandle? { registration.handle }
  package var stateGraphScope: StateGraphScopeID? { registration.graphScope }

  @MainActor
  package init?(_ context: StateOwnerScope? = currentStateOwnerScope()) {
    guard let context else {
      return nil
    }
    viewIdentity = context.viewIdentity
    structuralIdentity = context.structuralIdentity
    structuralPath = context.structuralPath
    focusedValues = context.focusedValues
    authoringNodeID = context.authoringNodeID
    registration = .init(handle: context.stateOwnerHandle, graphScope: graphScopeID(for: context))
  }

  @MainActor
  package var stateOwnerScope: StateOwnerScope {
    let defaultFocusOrdinalTracker = DefaultFocusOrdinalTracker()
    defaultFocusOrdinalTracker.freeze()
    return StateOwnerScope(
      viewIdentity: viewIdentity,
      structuralIdentity: structuralIdentity,
      structuralPath: structuralPath,
      focusedValues: focusedValues,
      viewNode: nil,
      authoringNodeID: authoringNodeID,
      stateOwnerHandle: stateOwnerHandle,
      stateGraphScope: stateGraphScope,
      defaultFocusOrdinalTracker: defaultFocusOrdinalTracker
    )
  }
}

package struct CapturedSubviewScope: Sendable {
  private let snapshot: CapturedStateOwnerScopeSnapshot?

  @MainActor
  package init(
    from context: StateOwnerScope? = currentStateOwnerScope()
  ) {
    snapshot = CapturedStateOwnerScopeSnapshot(context)
  }

  @MainActor
  package var stateOwnerScope: StateOwnerScope? {
    snapshot?.stateOwnerScope
  }

  /// Two equal base values can belong to different authors or different
  /// iterations of one author. Do not substitute a previous owner's scope.
  /// A captured focus publisher can carry a live binding. Keep that case
  /// on the evaluation path.
  func matchesForMemo(_ other: Self) -> Bool {
    switch (snapshot, other.snapshot) {
    case (nil, nil): return true
    case (.some(let lhs), .some(let rhs)):
      return lhs.authoringNodeID == rhs.authoringNodeID
        && lhs.stateOwnerHandle == rhs.stateOwnerHandle
        && lhs.stateGraphScope == rhs.stateGraphScope
        && lhs.viewIdentity == rhs.viewIdentity
        && lhs.structuralIdentity == rhs.structuralIdentity
        && lhs.structuralPath == rhs.structuralPath
        && lhs.focusedValues.isEmpty && rhs.focusedValues.isEmpty
    default: return false
    }
  }
}

@MainActor
package func makeCapturedSubviewScope(
  from context: StateOwnerScope? = currentStateOwnerScope()
) -> CapturedSubviewScope {
  CapturedSubviewScope(from: context)
}

@MainActor
package func makeStateOwnerScope(
  for context: ResolveContext,
  viewNode: SwiftTUICore.ViewNode? = ViewNodeContext.current
) -> StateOwnerScope {
  StateOwnerScope(
    viewIdentity: context.identity,
    structuralPath: context.structuralPath,
    focusedValues: context.focusedValues,
    viewNode: viewNode,
    defaultFocusOrdinalTracker: .init()
  )
}

@MainActor
package func dynamicPropertyStateOwnerScope(
  for context: ResolveContext,
  current: StateOwnerScope? = currentStateOwnerScope(),
  viewNode: SwiftTUICore.ViewNode? = ViewNodeContext.current
) -> StateOwnerScope {
  if let current, current.viewNode === viewNode {
    return StateOwnerScope(
      viewIdentity: context.identity,
      structuralPath: context.structuralPath,
      focusedValues: context.focusedValues,
      viewNode: viewNode,
      authoringNodeID: current.authoringNodeID,
      stateOwnerHandle: current.stateOwnerHandle,
      stateGraphScope: current.stateGraphScope,
      defaultFocusOrdinalTracker: current.defaultFocusOrdinalTracker,
      rebasedFromOwnerNodeID: current.rebasedFromOwnerNodeID
    )
  }

  return makeStateOwnerScope(
    for: context,
    viewNode: viewNode
  )
}

@MainActor
package func makeCapturedStateOwnerScope(
  from context: StateOwnerScope? = currentStateOwnerScope()
) -> StateOwnerScope? {
  CapturedStateOwnerScopeSnapshot(context)?.stateOwnerScope
}

@MainActor
package func makePortalAttachmentStateOwnerScope(
  from context: StateOwnerScope? = currentStateOwnerScope()
) -> StateOwnerScope? {
  makeCapturedStateOwnerScope(from: context)
}

@MainActor
package func makeLazySubviewStateOwnerScope(
  from context: StateOwnerScope? = currentStateOwnerScope()
) -> StateOwnerScope? {
  makeCapturedStateOwnerScope(from: context)
}

@MainActor
package func makeLayoutRealizedStateOwnerScope(
  from context: StateOwnerScope? = currentStateOwnerScope()
) -> StateOwnerScope? {
  makeCapturedStateOwnerScope(from: context)
}

@MainActor
package func withStateOwnerScope<Result>(
  _ context: StateOwnerScope?,
  _ apply: () -> Result
) -> Result {
  if stackLeanResolveProfile {
    let saved = StateOwnerScopeStorage.leanCurrent
    StateOwnerScopeStorage.leanCurrent = context
    defer { StateOwnerScopeStorage.leanCurrent = saved }
    return apply()
  }
  return StateOwnerScopeStorage.$taskLocalCurrent.withValue(context) {
    apply()
  }
}

@MainActor
package func withStateOwnerScope<Result>(
  _ context: StateOwnerScope?,
  _ apply: () async -> Result
) async -> Result {
  await StateOwnerScopeStorage.$taskLocalCurrent.withValue(context) {
    await apply()
  }
}

/// A sendable snapshot of the graph-scoped authoring identity an imperative
/// callback should mutate through when it fires outside a resolve pass.
///
/// The snapshot does not retain the `ViewNode`; callbacks recover graph-backed
/// state only through the captured owner handle. Authored identity is
/// retained for invalidation/registration metadata, never as successor proof.
package struct ImperativeStateOwnerScopeSnapshot: Sendable {
  package let viewIdentity: Identity
  package let focusedValues: FocusedValues
  package let authoringNodeID: SwiftTUICore.ViewNodeID?
  private let registration: StateOwnerRegistration
  package var stateOwnerHandle: StateOwnerHandle? { registration.handle }
  package var stateGraphScope: StateGraphScopeID? { registration.graphScope }
  /// The lexical environment at registration. A retained handler can outlive
  /// a memo serve that tolerated a changed key. Dispatch overlays the drift
  /// owed at the registration site, respecting intervening authored writers.
  package private(set) var environmentValues: EnvironmentValues?
  private var registrationSite: (graph: StateGraphScopeID, identity: Identity)?

  @MainActor
  package init?(_ context: StateOwnerScope? = currentStateOwnerScope()) {
    guard let context else {
      return nil
    }
    viewIdentity = context.viewIdentity
    focusedValues = context.focusedValues
    authoringNodeID = context.authoringNodeID
    registration = .init(handle: context.stateOwnerHandle, graphScope: graphScopeID(for: context))
    environmentValues = EnvironmentValuesStorage.current
  }

  package func withEnvironmentValues(
    _ environmentValues: EnvironmentValues?
  ) -> Self {
    var snapshot = self
    snapshot.environmentValues = environmentValues ?? self.environmentValues
    return snapshot
  }

  @MainActor
  package func withRegistrationEnvironment(_ context: ResolveContext) -> Self {
    var snapshot = withEnvironmentValues(context.environmentValues)
    snapshot.registrationSite = context.viewGraph.map { ($0.stateGraphScopeID, context.identity) }
    return snapshot
  }

  @MainActor
  fileprivate var dispatchEnvironment: EnvironmentValues? {
    guard let environmentValues, let registrationSite,
      let graph = LiveViewGraphRegistry.graph(for: registrationSite.graph),
      graph.hasEnvironmentDrift
    else { return environmentValues }
    let drift = graph.environmentDrift(
      for: registrationSite.identity, capturedWriters: environmentValues.authoredEnvironmentWriters)
    return drift.isEmpty ? environmentValues : environmentValues.applyingEnvironmentDrift(drift)
  }

  @MainActor
  fileprivate var stateOwnerScope: StateOwnerScope {
    // Focused values are runtime state, not registration state: prefer the
    // graph scope's live set at fire time so `@FocusedValue`/`@FocusedBinding`
    // reads inside imperative callbacks track focus moves that happened after
    // this snapshot was captured. The captured set remains the fallback for
    // scopes without a live provider (snapshot rendering, retired graphs).
    let liveFocusedValues = stateGraphScope.flatMap {
      LiveFocusedValuesRegistry.currentFocusedValues(for: $0)
    }
    return StateOwnerScope(
      viewIdentity: viewIdentity,
      focusedValues: liveFocusedValues ?? focusedValues,
      authoringNodeID: authoringNodeID,
      stateOwnerHandle: stateOwnerHandle,
      stateGraphScope: stateGraphScope
    )
  }
}

@MainActor
package func currentImperativeStateOwnerScopeSnapshot() -> ImperativeStateOwnerScopeSnapshot? {
  ImperativeStateOwnerScopeSnapshot()
}

/// A carried lifecycle handler whose view was removed before the handler ran:
/// a committed pass mounted the view and its own focus re-render removed it,
/// and the pass's appear and initial change run after that re-render
/// (STUI-1298). Inside this scope a body-created closure whose captured state
/// owner is gone resolves to that owner's retained, owner-specific storage,
/// as a separately retained `Binding` does. The handler reads back its own
/// writes, which never reach the authored seed or another mount, so they
/// cannot seed a later mount (STUI-1173). A main-actor flag rather than a task
/// local, so tasks a handler starts do not inherit it.
@MainActor
package enum CommittedOwnerHandlerScope {
  package private(set) static var isActive = false

  package static func run(_ body: () -> Void) {
    let enclosing = isActive
    isActive = true
    defer { isActive = enclosing }
    body()
  }
}

/// Explicit handler operation context. Ambient environment alone is not proof
/// of invocation. Task-local storage survives suspension without leaking into
/// another main-actor job; nested nil snapshots preserve the enclosing scope.
package enum HandlerInvocationScope {
  package struct Context: Sendable {
    package var environment: EnvironmentValues?
  }

  @TaskLocal package static var current: Context?

  /// Resolve work nested inside a handler establishes a new evaluation.
  @MainActor
  package static func evaluating<Result>(_ body: () -> Result) -> Result {
    guard current != nil else { return body() }
    return $current.withValue(nil) { body() }
  }
}

@MainActor
package func withImperativeStateOwnerScope<Result>(
  _ snapshot: ImperativeStateOwnerScopeSnapshot?,
  _ apply: () -> Result
) -> Result {
  // A nil snapshot means "registration saw no ambient context", not "clear
  // the context": installing nil here severed a nested dispatch (a user
  // closure firing inside a control's established dispatch context) from the
  // ambient owner, downgrading every `@State` read in the closure to the
  // authored-seed fallback. Preserve the caller's ambient instead.
  guard let snapshot else {
    return apply()
  }
  let environment = snapshot.dispatchEnvironment
  let invocation = HandlerInvocationScope.Context(
    environment: environment ?? HandlerInvocationScope.current?.environment)
  return HandlerInvocationScope.$current.withValue(invocation) {
    withStateOwnerScope(snapshot.stateOwnerScope) {
      withRegistrationEnvironment(environment) {
        apply()
      }
    }
  }
}

@MainActor
package func withImperativeStateOwnerScope<Result>(
  _ snapshot: ImperativeStateOwnerScopeSnapshot?,
  _ apply: () async -> Result
) async -> Result {
  guard let snapshot else {
    return await apply()
  }
  let environment = snapshot.dispatchEnvironment
  let invocation = HandlerInvocationScope.Context(
    environment: environment ?? HandlerInvocationScope.current?.environment)
  return await HandlerInvocationScope.$current.withValue(invocation) {
    await withStateOwnerScope(snapshot.stateOwnerScope) {
      await withRegistrationEnvironment(environment) {
        await apply()
      }
    }
  }
}

/// Establishes the registration-time environment for an imperative dispatch
/// (see ``ImperativeStateOwnerScopeSnapshot/environmentValues``). Snapshots
/// captured without ambient environment leave dispatch behavior unchanged.
@MainActor
private func withRegistrationEnvironment<Result>(
  _ environmentValues: EnvironmentValues?,
  _ apply: () -> Result
) -> Result {
  guard let environmentValues else {
    return apply()
  }
  return EnvironmentValuesStorage.binding(environmentValues) {
    apply()
  }
}

@MainActor
private func withRegistrationEnvironment<Result>(
  _ environmentValues: EnvironmentValues?,
  _ apply: () async -> Result
) async -> Result {
  guard let environmentValues else {
    return await apply()
  }
  return await EnvironmentValuesStorage.asyncBinding(environmentValues) {
    await apply()
  }
}
