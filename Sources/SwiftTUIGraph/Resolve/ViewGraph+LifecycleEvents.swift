// Lifecycle events: appear, disappear and task events that the evaluation of a
// frame records, and the plan made from them.

extension ViewGraph {
  package func recordLifecycleEvaluationOwner(
    target targetIdentity: Identity,
    resolvedNodeID: ViewNodeID? = nil,
    owner ownerIdentity: Identity
  ) {
    // While a transparent modifier chain unwinds, the identity index can still
    // point at last frame's enclosing node. Delegating that node to an inner
    // evaluation suppresses the diff for tasks added by the outer modifiers.
    // Use the node that produced this element when it is already stamped.
    guard
      let targetNodeID = resolvedNodeID.flatMap({ nodesByNodeID[$0]?.viewNodeID })
        ?? viewNodeID(for: targetIdentity),
      let authoredOwnerNodeID = viewNodeID(for: ownerIdentity)
    else {
      return
    }
    // A modifier can reuse its content after an outer view has absorbed the
    // content's resolved identity. Its finished interior still has an authored
    // node, but only the indexed absorber carries the modifier's lifecycle
    // metadata. Delegating back to that interior suppresses the absorber's
    // task cancellation on a later environment change or removal (STUI-1081).
    // An owner still evaluating has not published its result yet and remains
    // authoritative for the ordinary child-to-enclosing-owner case.
    let ownerNodeID: ViewNodeID
    if authoredOwnerNodeID != targetNodeID,
      let authoredOwner = nodesByNodeID[authoredOwnerNodeID],
      !authoredOwner.isEvaluating,
      authoredOwner.resolvedIdentity.rawValue == targetIdentity
    {
      ownerNodeID = targetNodeID
    } else {
      ownerNodeID = authoredOwnerNodeID
    }
    if let previousOwner = lifecycleEvaluationOwnersByNodeID[targetNodeID],
      previousOwner != ownerNodeID
    {
      lifecycleEvaluationTargetsByOwner[previousOwner]?.remove(targetNodeID)
      if lifecycleEvaluationTargetsByOwner[previousOwner]?.isEmpty == true {
        lifecycleEvaluationTargetsByOwner.removeValue(forKey: previousOwner)
      }
    }

    lifecycleEvaluationOwnersByNodeID[targetNodeID] = ownerNodeID
    lifecycleEvaluationTargetsByOwner[ownerNodeID, default: []].insert(targetNodeID)
    if lifecycleEvaluationTargetsRecordedByOwner[ownerNodeID] != nil {
      lifecycleEvaluationTargetsRecordedByOwner[ownerNodeID, default: []].insert(targetNodeID)
    }
  }

  package func taskDescriptorIdentityToken<ID: Equatable>(
    for identity: Identity,
    ordinal: Int,
    value: ID
  ) -> UInt64 {
    let viewNodeID = findOrCreateNode(for: identity).viewNodeID
    return taskDescriptorIdentityToken(
      for: viewNodeID,
      ordinal: ordinal,
      value: value
    )
  }

  package func taskDescriptorIdentityToken<ID: Equatable>(
    for viewNodeID: ViewNodeID,
    ordinal: Int,
    value: ID
  ) -> UInt64 {
    let key = TaskDescriptorSlotKey(node: viewNodeID, ordinal: ordinal)
    if let slot = taskDescriptorSlot(for: key),
      slot.matches(value)
    {
      return slot.token
    }

    // 64-bit wraparound is deliberately unguarded (F122): unreachable in practice, and the generation-equality oracles assume no value reuse — do not narrow the width.
    nextTaskDescriptorIdentityToken &+= 1
    let token = nextTaskDescriptorIdentityToken
    setTaskDescriptorSlot(
      TaskDescriptorIdentitySlot(
        token: token,
        value: value
      ),
      for: key
    )
    return token
  }

  /// Publishes a node's appear handlers at most once per frame, keyed by the
  /// handler IDs themselves rather than by the emitting node's identity. A
  /// single-child flattening absorber commits a lone
  /// `ForEach` element's resolved node — `lifecycleMetadata` included — as its
  /// own value, so the container and the element's own node both arrive
  /// carrying the element's IDs under different identities (org task T171:
  /// `.onAppear` fired twice for a lone element resolved directly as modifier
  /// content). A handler ID names one registration, so a second event for it
  /// is always the same handler and never a second appearance.
  func appendStructuralAppearEvent(
    identity: Identity,
    handlerIDs: [LifecycleHandlerID]
  ) {
    let operation = LifecycleCommitOperation.appear(handlerIDs: handlerIDs)
    guard !structuralAppearEvents.contains(where: { $0.operation == operation }) else {
      return
    }
    structuralAppearEvents.append(
      LifecycleCommitEntry(identity: identity, operation: operation)
    )
  }

  /// Emits the stable-arm task lifecycle events for a present node by applying
  /// the shared ``TaskLifecycleDiff`` policy to its previous vs current task
  /// descriptors. Shared by the recompute (`finishEvaluation`) and reuse
  /// (`recordReusedSubtree`) paths, which previously mirrored this policy
  /// inline.
  func appendStableTaskLifecycleEvents(
    for node: ViewNode,
    previousResolvedIdentity: ResolvedIdentity,
    didChangeResolvedIdentity: Bool
  ) {
    let diff = TaskLifecycleDiff.between(
      previous: node.previousLifecycleMetadata.tasks,
      current: node.lifecycleMetadata.tasks,
      identityChanged: didChangeResolvedIdentity
    )
    for task in diff.cancels {
      appendTaskCancelEvent(
        viewNodeID: node.viewNodeID,
        identity: (diff.cancelsKeyToCurrentIdentity
          ? node.resolvedIdentity : previousResolvedIdentity).rawValue,
        task: task,
        isStructural: false
      )
    }
    for task in diff.starts {
      appendTaskStartEvent(
        identity: node.resolvedIdentity.rawValue,
        task: task
      )
    }
  }

  func nodeEmitsOwnLifecycleEvents(
    _ node: ViewNode
  ) -> Bool {
    let ownerNodeID = lifecycleEvaluationOwnersByNodeID[node.viewNodeID]
    return ViewGraphLifecycleEventCollector.nodeEmitsOwnLifecycleEvents(
      node,
      ownerNodeID: ownerNodeID,
      ownerExists: ownerNodeID.map { nodesByNodeID[$0] != nil } ?? false
    )
  }

  func appendTaskCancelEvent(
    viewNodeID: ViewNodeID,
    identity: Identity,
    task: TaskDescriptor,
    isStructural: Bool
  ) {
    ViewGraphLifecycleEventCollector.appendTaskCancelEvent(
      viewNodeID: viewNodeID,
      identity: identity,
      task: task,
      isStructural: isStructural,
      buffers: &eventBuffers
    )
  }

  func appendTaskStartEvent(
    identity: Identity,
    task: TaskDescriptor
  ) {
    ViewGraphLifecycleEventCollector.appendTaskStartEvent(
      viewNodeID: viewNodeID(for: identity),
      identity: identity,
      task: task,
      stableTaskStartEvents: &stableTaskStartEvents
    )
  }

  func frameLifecycleEventPlan(
    resolved: ResolvedNode,
    placed: ViewportVisibilitySummary?
  ) -> ViewGraphFrameLifecycleEventPlan {
    ViewGraphLifecycleEventCollector.frameLifecycleEventPlan(
      resolved: resolved,
      placed: placed,
      nodesByNodeID: nodesByNodeID,
      nodeIDByIdentity: nodeIDByIdentity,
      frameOrder: frameOrder,
      viewportLifecycleNodesByKey: viewportLifecycleNodesByKey,
      viewportLifecycleOrder: viewportLifecycleOrder,
      stableTaskCancelEvents: stableTaskCancelEvents,
      stableTaskStartEvents: stableTaskStartEvents,
      structuralAppearEvents: structuralAppearEvents,
      structuralTaskCancelEvents: structuralTaskCancelEvents,
      structuralDisappearEvents: structuralDisappearEvents
    )
  }
}
