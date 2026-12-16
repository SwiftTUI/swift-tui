package struct RetainedReuseSuppressionScope: Equatable, Sendable {
  package var suppressesAll: Bool
  package var identities: Set<Identity>
  /// Focus/press-leg members (runtime focus readers plus the old/new
  /// focus/press identities). They match exactly like `identities` — self,
  /// ancestors, and descendants — except that a descendant sitting below a
  /// focus-indicator-inert slot *declared by the matched member itself* is
  /// exempt (see `suppresses(identity:isFocusIndicatorDescendantExempt:)`).
  package var focusIndicatorMembers: Set<Identity>
  /// Old/new focus/press identities whose root path carries NO runtime-focus
  /// side-field reader: nothing that resolves on that path can vary with the
  /// move (descendant readers compare at-or-below themselves; bake/wrapper
  /// readers ride the wholesale readers union), so these members deny no
  /// reuse and queue no dirty work. They still count toward `isEmpty` —
  /// a frame whose focus move produced only chrome-only members must keep
  /// its finite focus/press coverage instead of falling back to the
  /// root-forced path.
  package var chromeOnlyFocusMembers: Set<Identity>
  package static let none = Self()
  package static let all = Self(suppressesAll: true)

  package init(
    suppressesAll: Bool = false,
    identities: Set<Identity> = [],
    focusIndicatorMembers: Set<Identity> = [],
    chromeOnlyFocusMembers: Set<Identity> = []
  ) {
    self.suppressesAll = suppressesAll
    self.identities = identities
    self.focusIndicatorMembers = focusIndicatorMembers
    self.chromeOnlyFocusMembers = chromeOnlyFocusMembers
  }

  package var isEmpty: Bool {
    !suppressesAll && identities.isEmpty && focusIndicatorMembers.isEmpty
      && chromeOnlyFocusMembers.isEmpty
  }

  package mutating func formUnionFocusIndicatorMembers(
    _ newIdentities: Set<Identity>
  ) {
    guard !suppressesAll else {
      return
    }
    focusIndicatorMembers.formUnion(newIdentities)
  }

  package mutating func insertFocusIndicatorMember(_ identity: Identity) {
    guard !suppressesAll else {
      return
    }
    focusIndicatorMembers.insert(identity)
  }

  package mutating func insertChromeOnlyFocusMember(_ identity: Identity) {
    guard !suppressesAll else {
      return
    }
    chromeOnlyFocusMembers.insert(identity)
  }

  /// Whether retained reuse is suppressed for `identity`.
  ///
  /// Cone members (`identities`) match self, ancestors, and descendants.
  /// Focus-indicator members match the same way, except a *descendant-only*
  /// match may be exempted by the predicate — called as
  /// `(member, identity)` — when the identity sits below a
  /// focus-indicator-inert slot the member itself declared. A match as
  /// self-or-ancestor is never exempt (the member must recompute, and its
  /// ancestor chain must stay denied so evaluation reaches it), and one
  /// non-exempting matching member keeps the identity suppressed.
  package func suppresses(
    identity: Identity,
    isFocusIndicatorDescendantExempt: (Identity, Identity) -> Bool
  ) -> Bool {
    if suppressesAll {
      return true
    }
    if identities.contains(where: { suppressedIdentity in
      identity.isAncestor(of: suppressedIdentity)
        || identity.isDescendant(of: suppressedIdentity)
    }) {
      return true
    }
    var descendantOnlyMembers: [Identity] = []
    for member in focusIndicatorMembers {
      if identity.isAncestor(of: member) {
        // Self-inclusive: covers `identity == member` too.
        return true
      }
      if identity.isDescendant(of: member) {
        descendantOnlyMembers.append(member)
      }
    }
    guard !descendantOnlyMembers.isEmpty else {
      return false
    }
    return descendantOnlyMembers.contains { member in
      !isFocusIndicatorDescendantExempt(member, identity)
    }
  }
}

/// Runtime gate that prevented selective dirty evaluation for a frame.
package enum SelectiveEvaluationDisabledReason: String, Sendable {
  case selectiveEvaluationNotEnabled = "selective_evaluation_not_enabled"
  case frameStateForceRoot = "frame_state_force_root"
  case contextForceRoot = "context_force_root"
  case focusChanged = "focus_changed"
  case pressedChanged = "pressed_changed"
  case proposalChanged = "proposal_changed"
  case rootInvalidated = "root_invalidated"
  case runtimeEnvironmentChanged = "runtime_environment_changed"

  package var diagnosticName: String {
    rawValue
  }
}

/// The runtime-owned root environment values the run loop refreshes into every
/// frame's root context (see `RunLoop.resolveContext(for:)`), excluding
/// focus/press/focused-values (which have their own dirty-frontier machinery)
/// and terminal size (covered by the proposal comparison). A change here must
/// force root evaluation: environment readers anywhere in the tree may depend
/// on these values, selective frames have no reader-invalidation path for
/// them, and such changes (theme flips, appearance reloads, capability
/// renegotiation) are far too rare to justify one.
package struct RuntimeRootEnvironmentSignature: Equatable, Sendable {
  package var terminalAppearance: TerminalAppearance
  package var theme: Theme?
  package var cellPixelMetrics: CellPixelMetrics
  package var pointerInputCapabilities: PointerInputCapabilities
  package var renderingReduceMotion: Bool
  package var accessibilityPreferences: AccessibilityPreferences
  package var cursorFollowsFocus: Bool

  package init(environmentValues: EnvironmentValues) {
    terminalAppearance = environmentValues.terminalAppearance
    theme = environmentValues.theme
    cellPixelMetrics = environmentValues.cellPixelMetrics
    pointerInputCapabilities = environmentValues.pointerInputCapabilities
    renderingReduceMotion = environmentValues.renderingReduceMotion
    accessibilityPreferences = environmentValues.accessibilityPreferences
    cursorFollowsFocus = environmentValues.cursorFollowsFocus
  }
}

/// Value-owned inputs for one resolve pass.
///
/// Stored evaluator closures can outlive the frame where they were first
/// captured. The renderer updates a shared ``FrameResolveInputBox`` with this
/// value before graph evaluation so reused evaluators can observe the current
/// frame's invalidation and proposal inputs without owning the renderer's
/// previous-frame selector state.
package struct FrameResolveInputs {
  package var invalidatedIdentities: Set<Identity>
  package var invalidationSummary: InvalidationSummary
  package var environmentValues: EnvironmentValues
  package var environment: EnvironmentSnapshot
  package var focusedValues: FocusedValues
  package var transaction: TransactionSnapshot
  package var animationSegments: [AnimationInvalidationSegment]
  /// The state readers explicitly named by a write, before this pass can
  /// re-index them at the branch their body now produces (STUI-1351).
  package private(set) var animationReaderIdentities: [ViewNodeID: Identity] = [:]
  package var resolveWorkMetricsRecorder: ResolveWorkMetricsRecorder?
  package var proposal: ProposedSize
  package var usesSelectiveEvaluation: Bool
  package var environmentRequiresRootEvaluation: Bool
  package var selectiveEvaluationDisabledReasons: [SelectiveEvaluationDisabledReason]
  /// The reasons that callers requested root evaluation of this frame for,
  /// taken from the frame resolve state and sorted for deterministic
  /// diagnostics. They attribute this frame's `frame_state_force_root`
  /// disabled reason. Empty when no caller requested root evaluation.
  package var requestedRootEvaluationReasons: [RootEvaluationReason]
  /// Retained-reuse suppression for reuse-unsafe identities this frame.
  ///
  /// The run loop sets this on frames where some reached nodes must recompute
  /// even if they are disjoint from ordinary invalidation: focus/press runtime
  /// readers and the old/new focus or press identities.
  package var retainedReuseSuppressionScope: RetainedReuseSuppressionScope

  package init(
    invalidatedIdentities: Set<Identity>,
    invalidationSummary: InvalidationSummary,
    environmentValues: EnvironmentValues,
    environment: EnvironmentSnapshot,
    focusedValues: FocusedValues,
    transaction: TransactionSnapshot,
    animationSegments: [AnimationInvalidationSegment] = [],
    resolveWorkMetricsRecorder: ResolveWorkMetricsRecorder?,
    proposal: ProposedSize,
    usesSelectiveEvaluation: Bool,
    environmentRequiresRootEvaluation: Bool,
    selectiveEvaluationDisabledReasons: [SelectiveEvaluationDisabledReason] = [],
    requestedRootEvaluationReasons: [RootEvaluationReason] = [],
    retainedReuseSuppressionScope: RetainedReuseSuppressionScope = .none
  ) {
    self.invalidatedIdentities = invalidatedIdentities
    self.invalidationSummary = invalidationSummary
    self.environmentValues = environmentValues
    self.environment = environment
    self.focusedValues = focusedValues
    self.transaction = transaction
    self.animationSegments = AnimationInvalidationSegments.normalized(animationSegments)
    self.resolveWorkMetricsRecorder = resolveWorkMetricsRecorder
    self.proposal = proposal
    self.usesSelectiveEvaluation = usesSelectiveEvaluation
    self.environmentRequiresRootEvaluation = environmentRequiresRootEvaluation
    self.selectiveEvaluationDisabledReasons = selectiveEvaluationDisabledReasons
    self.requestedRootEvaluationReasons = requestedRootEvaluationReasons
    self.retainedReuseSuppressionScope = retainedReuseSuppressionScope
  }

  /// Freeze just the readers named by this frame's segments. A navigation
  /// destination can resolve twice in a pass, with the first resolve
  /// changing the reader's index entry before the committed evaluation.
  @MainActor
  package mutating func captureAnimationReaders(in graph: ViewGraph) {
    for segment in animationSegments {
      for identity in segment.identities {
        if let node = graph.node(at: identity), graph.stateReaderIdentity(of: node) == identity {
          animationReaderIdentities[node.viewNodeID] = identity
        }
      }
    }
  }

  /// The transaction a resolve context at `identity` carries this frame: the
  /// deepest animation segment that contains `identity`, else the base.
  package func frameTransaction(for identity: Identity) -> TransactionSnapshot {
    FrameAnimationTransactionPlan(base: transaction, segments: animationSegments)
      .transaction(for: identity)
  }

  /// ``frameTransaction(for:)`` for a context inside `scope`, a node
  /// evaluation that took the transaction of a write to its node's state.
  ///
  /// The write's segment names the identity the node was indexed at: its
  /// previous output's, after a flattening re-key. What the evaluation
  /// produces now can be elsewhere under the node's own identity, as the
  /// other branch of a body-root conditional is. Inside the evaluation the
  /// segment therefore also names the identity the evaluation began at. The
  /// deepest segment that contains `identity` still wins. A scope kept from
  /// an earlier frame names a segment this frame does not have, and selects
  /// nothing.
  package func frameTransaction(
    for identity: Identity,
    within scope: FrameTransactionEvaluationScope?
  ) -> TransactionSnapshot {
    guard let scope,
      scope.root == identity || scope.root.isAncestor(of: identity),
      let index = animationSegments.firstIndex(of: scope.segment),
      !animationSegments[index].identities.contains(scope.root)
    else {
      return frameTransaction(for: identity)
    }
    var segments = animationSegments
    segments[index].identities.insert(scope.root)
    return FrameAnimationTransactionPlan(base: transaction, segments: segments)
      .transaction(for: identity)
  }

  /// Disabled-reason diagnostic names with `frame_state_force_root` enriched
  /// by its attribution, e.g. `frame_state_force_root(focus_sync_rerender)`.
  /// Consumers matching on the plain reason substring keep matching.
  package var diagnosticSelectiveEvaluationDisabledReasonNames: [String] {
    selectiveEvaluationDisabledReasons.map { reason in
      guard reason == .frameStateForceRoot, !requestedRootEvaluationReasons.isEmpty
      else {
        return reason.diagnosticName
      }
      let requested = requestedRootEvaluationReasons.map(\.rawValue).joined(separator: "+")
      return "\(reason.diagnosticName)(\(requested))"
    }
  }

  /// Rewrites ordinary invalidation identities and their animation metadata as
  /// one currency. Segment collisions introduced by the rewrite retain the
  /// original oldest-to-newest latest-wins order. Returns batches whose every
  /// segment the rewrite dropped or displaced so the renderer can park their
  /// completions on its checkpointed animation draft.
  @discardableResult
  package mutating func rewriteInvalidationIdentities(
    _ transform: (Set<Identity>) -> Set<Identity>
  ) -> [AnimationBatchID] {
    let originalBatchIDs = AnimationInvalidationSegments.liveBatchIDs(in: animationSegments)
    let segmentedIdentities = AnimationInvalidationSegments.identityUnion(animationSegments)
    let unsegmentedIdentities = invalidatedIdentities.subtracting(segmentedIdentities)
    animationSegments = AnimationInvalidationSegments.rewritingIdentities(
      in: animationSegments,
      transform
    )
    let rewritten = transform(unsegmentedIdentities).union(
      AnimationInvalidationSegments.identityUnion(animationSegments)
    )
    // The summary walks every ancestor of every identity; an identity-preserving
    // rewrite (the common portal translation) keeps the one already built.
    if rewritten != invalidatedIdentities {
      invalidatedIdentities = rewritten
      invalidationSummary = .init(invalidatedIdentities: rewritten)
    }
    let liveBatchIDs = AnimationInvalidationSegments.liveBatchIDs(in: animationSegments)
    return originalBatchIDs.filter { !liveBatchIDs.contains($0) }
  }
}

/// A node evaluation that took the transaction of a write to its node's
/// state: the identity the evaluation began at, and the frame segment of the
/// write. See ``FrameResolveInputs/frameTransaction(for:within:)``.
package final class FrameTransactionEvaluationScope: Sendable {
  package let root: Identity
  package let segment: AnimationInvalidationSegment

  package init(root: Identity, segment: AnimationInvalidationSegment) {
    self.root = root
    self.segment = segment
  }
}

@MainActor
package final class FrameResolveInputBox {
  package private(set) var inputs: FrameResolveInputs?

  package init() {}

  package func store(_ inputs: FrameResolveInputs) {
    self.inputs = inputs
  }
}

extension FrameResolveInputBox {
  package struct Checkpoint {
    package var inputs: FrameResolveInputs?
  }

  package struct DebugStateSnapshot: Equatable {
    package struct InputSnapshot: Equatable {
      package var invalidatedIdentities: Set<Identity>
      package var invalidationSummary: InvalidationSummary
      package var environment: EnvironmentSnapshot
      package var focusedValues: FocusedValues
      package var transaction: TransactionSnapshot
      package var proposal: ProposedSize
      package var usesSelectiveEvaluation: Bool
      package var environmentRequiresRootEvaluation: Bool
      package var selectiveEvaluationDisabledReasons: [SelectiveEvaluationDisabledReason]
      package var requestedRootEvaluationReasons: [RootEvaluationReason]
      package var retainedReuseSuppressionScope: RetainedReuseSuppressionScope
    }

    package var inputs: InputSnapshot?
  }

  package func makeCheckpoint() -> Checkpoint {
    Checkpoint(inputs: inputs)
  }

  package func restoreCheckpoint(_ checkpoint: Checkpoint) {
    inputs = checkpoint.inputs
  }

  package func debugStateSnapshot() -> DebugStateSnapshot {
    DebugStateSnapshot(
      inputs: inputs.map {
        DebugStateSnapshot.InputSnapshot(
          invalidatedIdentities: $0.invalidatedIdentities,
          invalidationSummary: $0.invalidationSummary,
          environment: $0.environment,
          focusedValues: $0.focusedValues,
          transaction: $0.transaction,
          proposal: $0.proposal,
          usesSelectiveEvaluation: $0.usesSelectiveEvaluation,
          environmentRequiresRootEvaluation: $0.environmentRequiresRootEvaluation,
          selectiveEvaluationDisabledReasons: $0.selectiveEvaluationDisabledReasons,
          requestedRootEvaluationReasons: $0.requestedRootEvaluationReasons,
          retainedReuseSuppressionScope: $0.retainedReuseSuppressionScope
        )
      }
    )
  }
}

/// Previous-frame selector memory used to prepare ``FrameResolveInputs``.
@MainActor
package final class FrameResolveState {
  /// Whether a frame may evaluate only its dirty nodes. It is false until
  /// `DefaultRenderer.enableSelectiveEvaluation()`, which the run loop calls
  /// after it has presented the initial frames.
  package var selectiveEvaluationEnabled: Bool

  /// Whether frames rasterize to at most the proposal's finite dimensions
  /// (STUI-796). An interactive run loop sets this for its renderer, so a host
  /// surface never receives more cells than it has; a one-shot render keeps
  /// its natural extent.
  package var boundsRasterSurfaceToProposal = false

  /// The reasons that callers requested root evaluation of the next frame for.
  /// While the set is not empty, the next call to
  /// ``prepareInputs(from:proposal:)`` forces root evaluation regardless of
  /// whether environment values changed, and takes the reasons. Focus
  /// synchronization, terminal handoff and hot reload request it through the
  /// renderer. A change of the state that the run loop renders does not come
  /// here: the run loop gives that frame's `ScheduledFrame` a
  /// `rootEvaluationReason`.
  package var requestedRootEvaluationReasons: Set<RootEvaluationReason> = []

  /// One-shot retained-reuse suppression consumed by
  /// ``prepareInputs(from:proposal:)``.
  package var retainedReuseSuppressionScope: RetainedReuseSuppressionScope = .none

  private var previousFocusedIdentity: Identity?
  private var previousPressedIdentity: Identity?
  private var previousProposal: ProposedSize?
  private var previousRuntimeRootEnvironment: RuntimeRootEnvironmentSignature?

  package init() {
    selectiveEvaluationEnabled = false
  }

  /// The proposal the most recent prepared frame head consumed, for the
  /// off-screen elision gates. A deadline-only tick whose head would consume
  /// (or has consumed) a proposal that differs from this one must render
  /// rather than elide: `commitElided()` publishes the prepared selector
  /// state — including the latched proposal — without presenting anything,
  /// so eliding such a frame permanently swallows the resize (every later
  /// frame compares equal and layout reuse serves the stale size).
  package var lastPreparedProposal: ProposedSize? { previousProposal }

  /// The single selective-evaluation eligibility formula (F177). Both the
  /// frame-head input preparation below and the portal-translation recompute
  /// (`DefaultRendererFrameHeadCoordinator.translatePresentationPortalInvalidations`)
  /// must agree on these three terms; hand-duplication let them drift
  /// silently. `rootInvalidated` is the caller's root-membership check
  /// against ITS invalidation currency — the raw set at prepare time, the
  /// portal-translated set at recompute time.
  package static func selectiveEvaluationDecision(
    enabled: Bool,
    environmentRequiresRoot: Bool,
    rootInvalidated: Bool
  ) -> Bool {
    enabled && !environmentRequiresRoot && !rootInvalidated
  }

  package func prepareInputs(
    from context: ResolveContext,
    proposal: ProposedSize
  ) -> FrameResolveInputs {
    let newFocused = context.environmentValues.focusedIdentity
    let newPressed = context.environmentValues.pressedIdentity
    let requestedReasons =
      requestedRootEvaluationReasons
      .sorted { $0.rawValue < $1.rawValue }
    let frameStateForceRoot = !requestedReasons.isEmpty
    let contextForceRoot = context.rootEvaluationReason != nil
    let focusChanged = newFocused != previousFocusedIdentity
    let pressedChanged = newPressed != previousPressedIdentity
    let proposalChanged = proposal != previousProposal
    let rootInvalidated = context.invalidatedIdentities.contains(context.identity)
    let suppressionScope = retainedReuseSuppressionScope
    let finiteSuppressionCoversFocusPress =
      !suppressionScope.isEmpty && !suppressionScope.suppressesAll
    let focusChangeRequiresRoot = focusChanged && !finiteSuppressionCoversFocusPress
    let pressedChangeRequiresRoot = pressedChanged && !finiteSuppressionCoversFocusPress
    let runtimeRootEnvironment = RuntimeRootEnvironmentSignature(
      environmentValues: context.environmentValues
    )
    let runtimeEnvironmentChanged =
      previousRuntimeRootEnvironment != nil
      && runtimeRootEnvironment != previousRuntimeRootEnvironment
    let environmentRequiresRootEvaluation =
      frameStateForceRoot
      || contextForceRoot
      || focusChangeRequiresRoot
      || pressedChangeRequiresRoot
      || proposalChanged
      || runtimeEnvironmentChanged
    previousFocusedIdentity = newFocused
    previousPressedIdentity = newPressed
    previousProposal = proposal
    previousRuntimeRootEnvironment = runtimeRootEnvironment
    requestedRootEvaluationReasons.removeAll()
    retainedReuseSuppressionScope = .none

    let usesSelectiveEvaluation = Self.selectiveEvaluationDecision(
      enabled: selectiveEvaluationEnabled,
      environmentRequiresRoot: environmentRequiresRootEvaluation,
      rootInvalidated: rootInvalidated
    )

    var disabledReasons: [SelectiveEvaluationDisabledReason] = []
    if !selectiveEvaluationEnabled {
      disabledReasons.append(.selectiveEvaluationNotEnabled)
    }
    if frameStateForceRoot {
      disabledReasons.append(.frameStateForceRoot)
    }
    if contextForceRoot {
      disabledReasons.append(.contextForceRoot)
    }
    if focusChangeRequiresRoot {
      disabledReasons.append(.focusChanged)
    }
    if pressedChangeRequiresRoot {
      disabledReasons.append(.pressedChanged)
    }
    if proposalChanged {
      disabledReasons.append(.proposalChanged)
    }
    if rootInvalidated {
      disabledReasons.append(.rootInvalidated)
    }
    if runtimeEnvironmentChanged {
      disabledReasons.append(.runtimeEnvironmentChanged)
    }

    return FrameResolveInputs(
      invalidatedIdentities: context.invalidatedIdentities,
      invalidationSummary: context.invalidationSummary,
      environmentValues: context.environmentValues,
      environment: context.environment,
      focusedValues: context.focusedValues,
      transaction: context.transaction,
      animationSegments: context.animationSegments,
      resolveWorkMetricsRecorder: context.resolveWorkMetricsRecorder,
      proposal: proposal,
      usesSelectiveEvaluation: usesSelectiveEvaluation,
      environmentRequiresRootEvaluation: environmentRequiresRootEvaluation,
      selectiveEvaluationDisabledReasons: usesSelectiveEvaluation ? [] : disabledReasons,
      requestedRootEvaluationReasons: requestedReasons,
      retainedReuseSuppressionScope: suppressionScope
    )
  }
}

extension FrameResolveState {
  package struct Checkpoint {
    package var requestedRootEvaluationReasons: Set<RootEvaluationReason>
    package var retainedReuseSuppressionScope: RetainedReuseSuppressionScope
    package var previousFocusedIdentity: Identity?
    package var previousPressedIdentity: Identity?
    package var previousProposal: ProposedSize?
    package var previousRuntimeRootEnvironment: RuntimeRootEnvironmentSignature?
  }

  package func makeCheckpoint() -> Checkpoint {
    Checkpoint(
      requestedRootEvaluationReasons: requestedRootEvaluationReasons,
      retainedReuseSuppressionScope: retainedReuseSuppressionScope,
      previousFocusedIdentity: previousFocusedIdentity,
      previousPressedIdentity: previousPressedIdentity,
      previousProposal: previousProposal,
      previousRuntimeRootEnvironment: previousRuntimeRootEnvironment
    )
  }

  /// Requeue the one-shot work a discarded head took. A sibling has since
  /// committed, so keep both its selector inputs and any newer requests.
  package func requeueInvalidations(from checkpoint: Checkpoint) {
    requestedRootEvaluationReasons.formUnion(checkpoint.requestedRootEvaluationReasons)
    let consumed = checkpoint.retainedReuseSuppressionScope
    if consumed.suppressesAll || retainedReuseSuppressionScope.suppressesAll {
      retainedReuseSuppressionScope = .all
    } else {
      retainedReuseSuppressionScope.identities.formUnion(consumed.identities)
      retainedReuseSuppressionScope.focusIndicatorMembers.formUnion(consumed.focusIndicatorMembers)
      retainedReuseSuppressionScope.chromeOnlyFocusMembers.formUnion(
        consumed.chromeOnlyFocusMembers)
    }
  }

  package func restoreCheckpoint(_ checkpoint: Checkpoint) {
    requestedRootEvaluationReasons = checkpoint.requestedRootEvaluationReasons
    retainedReuseSuppressionScope = checkpoint.retainedReuseSuppressionScope
    previousFocusedIdentity = checkpoint.previousFocusedIdentity
    previousPressedIdentity = checkpoint.previousPressedIdentity
    previousProposal = checkpoint.previousProposal
    previousRuntimeRootEnvironment = checkpoint.previousRuntimeRootEnvironment
  }

  package struct DebugStateSnapshot: Equatable {
    package var requestedRootEvaluationReasons: Set<RootEvaluationReason>
    package var retainedReuseSuppressionScope: RetainedReuseSuppressionScope
    package var previousFocusedIdentity: Identity?
    package var previousPressedIdentity: Identity?
    package var previousProposal: ProposedSize?
    package var previousRuntimeRootEnvironment: RuntimeRootEnvironmentSignature?
  }

  package func debugStateSnapshot() -> DebugStateSnapshot {
    let checkpoint = makeCheckpoint()
    return DebugStateSnapshot(
      requestedRootEvaluationReasons: checkpoint.requestedRootEvaluationReasons,
      retainedReuseSuppressionScope: checkpoint.retainedReuseSuppressionScope,
      previousFocusedIdentity: checkpoint.previousFocusedIdentity,
      previousPressedIdentity: checkpoint.previousPressedIdentity,
      previousProposal: checkpoint.previousProposal,
      previousRuntimeRootEnvironment: checkpoint.previousRuntimeRootEnvironment
    )
  }
}
