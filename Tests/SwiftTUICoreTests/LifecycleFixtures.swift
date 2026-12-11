import Testing

@testable import SwiftTUICore

@MainActor
struct LifecycleDiffFixture: Sendable {
  var previous: ResolvedNode
  var next: ResolvedNode
  var semantics: SemanticSnapshot
  var transaction: TransactionSnapshot

  init(
    previous: ResolvedNode,
    next: ResolvedNode,
    semantics: SemanticSnapshot = .init(),
    transaction: TransactionSnapshot = .init()
  ) {
    self.previous = previous
    self.next = next
    self.semantics = semantics
    self.transaction = transaction
  }

  func commitEffects(
    builder: CommitEffectsBuilder = .init()
  ) -> CommitEffects {
    let graph = ViewGraph()
    _ = graph.runFrame(applying: previous)
    let lifecycleEvents = graph.runFrame(applying: next)

    return builder.build(
      semantics: semantics,
      transaction: transaction,
      lifecycleEvents: lifecycleEvents
    )
  }
}

func lifecycleTree(
  identity: Identity = testIdentity("LifecycleRoot"),
  children: [ResolvedNode] = []
) -> ResolvedNode {
  ResolvedNode(
    identity: identity,
    kind: .root,
    children: children
  )
}

func lifecycleNode(
  _ identity: Identity,
  kind: NodeKind = .view(.init("LifecycleFixture")),
  appearHandlerIDs: [String] = [],
  disappearHandlerIDs: [String] = [],
  task: TaskDescriptor? = nil,
  children: [ResolvedNode] = []
) -> ResolvedNode {
  ResolvedNode(
    identity: identity,
    kind: kind,
    children: children,
    lifecycleMetadata: .init(
      appearHandlerIDs: appearHandlerIDs,
      disappearHandlerIDs: disappearHandlerIDs,
      tasks: task.map { [$0] } ?? []
    )
  )
}

@MainActor
func assertLifecycleDiff(
  previous: ResolvedNode,
  next: ResolvedNode,
  expectedLifecycle: [LifecycleCommitEntry],
  semantics: SemanticSnapshot = .init(),
  transaction: TransactionSnapshot = .init(),
  builder: CommitEffectsBuilder = .init()
) {
  let plan = LifecycleDiffFixture(
    previous: previous,
    next: next,
    semantics: semantics,
    transaction: transaction
  ).commitEffects(builder: builder)

  #expect(plan.lifecycle == expectedLifecycle)
}
