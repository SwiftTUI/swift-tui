private struct ViewGraphViewportLifecycleEventPlan {
  var events: [LifecycleCommitEntry]
  var nodesByKey: [ViewportLifecycleKey: LifecycleStateNode]
  var order: [ViewportLifecycleKey]
}

@MainActor
enum ViewGraphLifecyclePlanner {
  static func plan(
    resolved: ResolvedNode,
    placed: ViewportVisibilitySummary?,
    input: ViewGraphLifecyclePlanningInput
  ) -> ViewGraphFrameLifecycleEventPlan {
    let viewportPlan = viewportLifecycleEventPlan(
      from: resolved,
      placed: placed,
      previousViewportLifecycleNodesByKey: input.viewportLifecycleNodesByKey,
      previousViewportLifecycleOrder: input.viewportLifecycleOrder,
      nodeIDByIdentity: input.nodeIDByIdentity
    )
    let (
      viewportTaskCancels,
      viewportTaskTransfers,
      viewportDisappears,
      viewportAppears,
      viewportChanges,
      viewportTaskStarts
    ) =
      partitionLifecycleEvents(viewportPlan.events)
    let changeEvents = input.changeHandlerIDsByIdentity.map { identity, handlerIDs in
      LifecycleCommitEntry(
        viewNodeID: input.nodeIDByIdentity[identity],
        identity: identity,
        operation: .change(handlerIDs: handlerIDs)
      )
    }

    return ViewGraphFrameLifecycleEventPlan(
      events:
        input.stableTaskCancelEvents
        + input.structuralTaskCancelEvents
        + viewportTaskCancels
        + viewportTaskTransfers
        + input.structuralDisappearEvents
        + viewportDisappears
        + input.structuralAppearEvents
        + viewportAppears
        + changeEvents
        + viewportChanges
        + input.stableTaskStartEvents
        + viewportTaskStarts,
      viewportLifecycleNodesByKey: viewportPlan.nodesByKey,
      viewportLifecycleOrder: viewportPlan.order
    )
  }

  private static func collectViewportLifecycleEvents(
    from resolved: ResolvedNode,
    placed: ViewportVisibilitySummary?,
    viewportLifecycleNodesByKey: inout [ViewportLifecycleKey: LifecycleStateNode],
    seenKeys: inout Set<ViewportLifecycleKey>,
    order: inout [ViewportLifecycleKey],
    nodeIDByIdentity: [Identity: ViewNodeID],
    previousKeyByIdentity: [Identity: ViewportLifecycleKey],
    taskTransfers: inout [LifecycleCommitEntry],
    taskCancels: inout [LifecycleCommitEntry],
    appears: inout [LifecycleCommitEntry],
    taskStarts: inout [LifecycleCommitEntry]
  ) {
    if resolved.usesIndexedChildSource,
      let placed
    {
      recordViewportLifecycleVisibility(
        of: placed,
        viewportLifecycleNodesByKey: &viewportLifecycleNodesByKey,
        seenKeys: &seenKeys,
        nodeIDByIdentity: nodeIDByIdentity,
        order: &order,
        previousKeyByIdentity: previousKeyByIdentity,
        taskTransfers: &taskTransfers,
        taskCancels: &taskCancels,
        appears: &appears,
        taskStarts: &taskStarts
      )
      return
    }

    for (index, child) in resolved.children.enumerated() {
      collectViewportLifecycleEvents(
        from: child,
        placed: placed?.children.indices.contains(index) == true
          ? placed?.children[index]
          : nil,
        viewportLifecycleNodesByKey: &viewportLifecycleNodesByKey,
        seenKeys: &seenKeys,
        order: &order,
        nodeIDByIdentity: nodeIDByIdentity,
        previousKeyByIdentity: previousKeyByIdentity,
        taskTransfers: &taskTransfers,
        taskCancels: &taskCancels,
        appears: &appears,
        taskStarts: &taskStarts
      )
    }
  }

  private static func viewportLifecycleEventPlan(
    from resolved: ResolvedNode,
    placed: ViewportVisibilitySummary?,
    previousViewportLifecycleNodesByKey: [ViewportLifecycleKey: LifecycleStateNode],
    previousViewportLifecycleOrder: [ViewportLifecycleKey],
    nodeIDByIdentity: [Identity: ViewNodeID]
  ) -> ViewGraphViewportLifecycleEventPlan {
    var previousKeyByIdentity: [Identity: ViewportLifecycleKey] = [:]
    var ambiguousIdentities: Set<Identity> = []
    // Build once, rather than scanning all prior rows for every visible row.
    // A duplicate identity cannot establish which old owner should migrate.
    for (key, node) in previousViewportLifecycleNodesByKey {
      if previousKeyByIdentity.updateValue(key, forKey: node.identity) != nil {
        ambiguousIdentities.insert(node.identity)
      }
    }
    for identity in ambiguousIdentities {
      previousKeyByIdentity.removeValue(forKey: identity)
    }
    var nodesByKey = previousViewportLifecycleNodesByKey
    var seenKeys: Set<ViewportLifecycleKey> = []
    var order: [ViewportLifecycleKey] = []
    var taskTransfers: [LifecycleCommitEntry] = []
    var taskCancels: [LifecycleCommitEntry] = []
    var disappears: [LifecycleCommitEntry] = []
    var appears: [LifecycleCommitEntry] = []
    var taskStarts: [LifecycleCommitEntry] = []

    collectViewportLifecycleEvents(
      from: resolved,
      placed: placed,
      viewportLifecycleNodesByKey: &nodesByKey,
      seenKeys: &seenKeys,
      order: &order,
      nodeIDByIdentity: nodeIDByIdentity,
      previousKeyByIdentity: previousKeyByIdentity,
      taskTransfers: &taskTransfers,
      taskCancels: &taskCancels,
      appears: &appears,
      taskStarts: &taskStarts
    )

    for key in previousViewportLifecycleOrder.reversed()
    where !seenKeys.contains(key) {
      guard let previousNode = nodesByKey.removeValue(forKey: key) else {
        continue
      }
      for task in previousNode.tasks {
        taskCancels.append(
          .init(
            viewNodeID: previousNode.viewNodeID,
            identity: previousNode.identity,
            operation: .taskCancel(task)
          )
        )
      }
      if !previousNode.disappearHandlerIDs.isEmpty {
        disappears.append(
          .init(
            viewNodeID: previousNode.viewNodeID,
            identity: previousNode.identity,
            operation: .disappear(handlerIDs: previousNode.disappearHandlerIDs)
          )
        )
      }
    }

    return ViewGraphViewportLifecycleEventPlan(
      events: taskCancels + taskTransfers + disappears + appears + taskStarts,
      nodesByKey: nodesByKey,
      order: order
    )
  }

  private static func partitionLifecycleEvents(
    _ events: [LifecycleCommitEntry]
  ) -> (
    taskCancels: [LifecycleCommitEntry],
    taskTransfers: [LifecycleCommitEntry],
    disappears: [LifecycleCommitEntry],
    appears: [LifecycleCommitEntry],
    changes: [LifecycleCommitEntry],
    taskStarts: [LifecycleCommitEntry]
  ) {
    var taskTransfers: [LifecycleCommitEntry] = []
    var taskCancels: [LifecycleCommitEntry] = []
    var disappears: [LifecycleCommitEntry] = []
    var appears: [LifecycleCommitEntry] = []
    var changes: [LifecycleCommitEntry] = []
    var taskStarts: [LifecycleCommitEntry] = []

    for event in events {
      switch event.operation {
      case .taskCancel:
        taskCancels.append(event)
      case .taskTransfer:
        taskTransfers.append(event)
      case .disappear:
        disappears.append(event)
      case .appear:
        appears.append(event)
      case .change:
        changes.append(event)
      case .taskStart:
        taskStarts.append(event)
      }
    }

    return (
      taskCancels,
      taskTransfers,
      disappears,
      appears,
      changes,
      taskStarts
    )
  }

  private static func recordViewportLifecycleVisibility(
    of node: ViewportVisibilitySummary,
    viewportLifecycleNodesByKey: inout [ViewportLifecycleKey: LifecycleStateNode],
    seenKeys: inout Set<ViewportLifecycleKey>,
    nodeIDByIdentity: [Identity: ViewNodeID],
    order: inout [ViewportLifecycleKey],
    previousKeyByIdentity: [Identity: ViewportLifecycleKey],
    taskTransfers: inout [LifecycleCommitEntry],
    taskCancels: inout [LifecycleCommitEntry],
    appears: inout [LifecycleCommitEntry],
    taskStarts: inout [LifecycleCommitEntry]
  ) {
    if !node.lifecycleMetadata.isEmpty {
      let key: ViewportLifecycleKey =
        if let viewNodeID = nodeIDByIdentity[node.identity] {
          .viewNode(viewNodeID)
        } else {
          .identity(node.identity)
        }
      var currentNode = LifecycleStateNode(
        viewNodeID: nodeIDByIdentity[node.identity],
        identity: node.identity,
        appearHandlerIDs: node.lifecycleMetadata.appearIDs,
        disappearHandlerIDs: node.lifecycleMetadata.disappearIDs,
        tasks: node.lifecycleMetadata.tasks
      )
      let previousNode: LifecycleStateNode?
      // Viewport row transfer: a visible row whose identity was recorded
      // under another key takes that record. The key changes when the row's
      // backing node changes, or when the node index gains or loses the
      // identity. The row does not disappear and appear again.
      if viewportLifecycleNodesByKey[key] == nil,
        let previousKey = previousKeyByIdentity[node.identity],
        !seenKeys.contains(previousKey),
        viewportLifecycleNodesByKey[previousKey]?.identity == node.identity,
        let transferredNode = viewportLifecycleNodesByKey.removeValue(forKey: previousKey)
      {
        previousNode = transferredNode
      } else {
        previousNode = viewportLifecycleNodesByKey[key]
      }
      // The identity index can temporarily disappear during flattening. Keep
      // the last concrete task owner until a new one is available.
      if currentNode.viewNodeID == nil {
        currentNode.viewNodeID = previousNode?.viewNodeID
      }
      if seenKeys.insert(key).inserted {
        order.append(key)
      }
      if let previousNode, let source = previousNode.viewNodeID,
        let destination = currentNode.viewNodeID, source != destination
      {
        for task in previousNode.tasks where currentNode.tasks.contains(task) {
          taskTransfers.append(
            .init(
              viewNodeID: destination, identity: currentNode.identity,
              operation: .taskTransfer(from: source, descriptor: task)))
        }
      }

      if previousNode == nil, !currentNode.appearHandlerIDs.isEmpty {
        appears.append(
          .init(
            viewNodeID: currentNode.viewNodeID,
            identity: currentNode.identity,
            operation: .appear(handlerIDs: currentNode.appearHandlerIDs)
          )
        )
      }
      // A row transfer preserves the mounted identity; only changed task
      // descriptors cancel and restart. Cancels still address the old owner.
      let diff = TaskLifecycleDiff.between(
        previous: previousNode?.tasks ?? [],
        current: currentNode.tasks
      )
      for task in diff.cancels {
        taskCancels.append(
          .init(
            viewNodeID: previousNode?.viewNodeID,
            identity: currentNode.identity,
            operation: .taskCancel(task)
          )
        )
      }
      for task in diff.starts {
        taskStarts.append(
          .init(
            viewNodeID: currentNode.viewNodeID,
            identity: currentNode.identity,
            operation: .taskStart(task)
          )
        )
      }

      viewportLifecycleNodesByKey[key] = currentNode
    }

    for child in node.children {
      recordViewportLifecycleVisibility(
        of: child,
        viewportLifecycleNodesByKey: &viewportLifecycleNodesByKey,
        seenKeys: &seenKeys,
        nodeIDByIdentity: nodeIDByIdentity,
        order: &order,
        previousKeyByIdentity: previousKeyByIdentity,
        taskTransfers: &taskTransfers,
        taskCancels: &taskCancels,
        appears: &appears,
        taskStarts: &taskStarts
      )
    }
  }
}
