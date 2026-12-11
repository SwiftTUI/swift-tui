/// Builds the runtime-facing commit effects from resolved structure and semantics.
package struct CommitEffectsBuilder {
  package init() {}

  /// Builds the lifecycle and handler-installation work of a frame.
  package func build(
    semantics: SemanticSnapshot,
    transaction: TransactionSnapshot = .init(),
    lifecycleEvents: [LifecycleCommitEntry] = []
  ) -> CommitEffects {
    let lifecycle = lifecycleEvents.map(lifecycleCommitEntry)
    let handlerInstallations = semantics.interactionRegions.map {
      HandlerInstallation(handlerID: $0.routeID)
    }
    return CommitEffects(
      transaction: transaction,
      semanticSnapshot: semantics,
      lifecycle: lifecycle,
      handlerInstallations: handlerInstallations
    )
  }

  private func lifecycleCommitEntry(
    from event: LifecycleCommitEntry
  ) -> LifecycleCommitEntry {
    let operation: LifecycleCommitOperation =
      switch event.operation {
      case .appear(let handlerIDs):
        .appear(handlerIDs: handlerIDs)
      case .disappear(let handlerIDs):
        .disappear(handlerIDs: handlerIDs)
      case .change(let handlerIDs):
        .change(handlerIDs: handlerIDs)
      case .taskStart(let descriptor):
        .taskStart(descriptor)
      case .taskCancel(let descriptor):
        .taskCancel(descriptor)
      case .taskTransfer(let source, let descriptor):
        .taskTransfer(from: source, descriptor: descriptor)
      }

    return .init(
      viewNodeID: event.viewNodeID,
      identity: event.identity,
      operation: operation
    )
  }
}
