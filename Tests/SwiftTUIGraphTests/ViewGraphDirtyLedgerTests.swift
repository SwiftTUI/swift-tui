import Testing

@testable import SwiftTUIGraph

/// The graph's record of dirty work: what enters it, what reads it, and what
/// carries it across a checkpoint restore.
@MainActor
@Suite("ViewGraph dirty ledger")
struct ViewGraphDirtyLedgerTests {
  // MARK: Scheduled evaluation paths

  @Test("an unqueued node has no queued evaluation path")
  func unqueuedNodeHasNoQueuedPath() {
    let tree = DirtyLedgerTree()

    #expect(!tree.graph.hasQueuedDirtyEvaluationPath(to: tree.leaf))
    #expect(!tree.graph.hasQueuedDirtyEvaluationPath(to: testIdentity("Elsewhere")))
  }

  @Test("a queued node and a queued ancestor both give a queued evaluation path")
  func queuedNodeAndAncestorGiveQueuedPath() {
    let tree = DirtyLedgerTree()

    tree.graph.queueDirty([tree.branch])

    #expect(tree.graph.hasQueuedDirtyEvaluationPath(to: tree.branch))
    #expect(tree.graph.hasQueuedDirtyEvaluationPath(to: tree.leaf))
    #expect(!tree.graph.hasQueuedDirtyEvaluationPath(to: tree.sibling))
    #expect(!tree.graph.hasQueuedDirtyEvaluationPath(to: tree.root))
  }

  @Test("a dirty ancestor that is not queued gives no queued evaluation path")
  func dirtyUnqueuedAncestorGivesNoQueuedPath() throws {
    let tree = DirtyLedgerTree()

    try #require(tree.graph.nodeIfExists(for: tree.branch)).markDirty()

    #expect(!tree.graph.hasQueuedDirtyEvaluationPath(to: tree.leaf))
  }

  @Test("a queued ancestor that is already clean gives no queued evaluation path")
  func queuedCleanAncestorGivesNoQueuedPath() throws {
    let tree = DirtyLedgerTree()

    tree.graph.queueDirty([tree.branch])
    try #require(tree.graph.nodeIfExists(for: tree.branch)).isDirty = false

    #expect(!tree.graph.hasQueuedDirtyEvaluationPath(to: tree.leaf))
  }

  @Test("the queued evaluation path crosses an island seam to its host")
  func queuedPathCrossesIslandSeam() throws {
    let tree = DirtyLedgerTree()
    let island = testIdentity("Island")
    let host = try #require(tree.graph.nodeIfExists(for: tree.leaf))
    ViewNodeContext.withCurrentValue(host) {
      let node = tree.graph.beginEvaluation(identity: island, invalidator: nil)
      _ = tree.graph.finishEvaluation(
        node,
        resolved: ResolvedNode(identity: island, kind: .view(.init("Island"))),
        accessedStateSlots: 0
      )
    }
    let islandNode = try #require(tree.graph.nodeIfExists(for: island))
    #expect(islandNode.parent == nil)
    #expect(islandNode.evaluationHost === host)

    tree.graph.queueDirty([tree.branch])

    #expect(tree.graph.hasQueuedDirtyEvaluationPath(to: island))
  }

  @Test("an invalidation that only denies reuse gives no queued evaluation path")
  func invalidationAloneGivesNoQueuedPath() {
    let tree = DirtyLedgerTree()

    tree.graph.invalidate([tree.branch])

    #expect(tree.graph.nodeIfExists(for: tree.branch)?.isDirty == true)
    #expect(!tree.graph.hasQueuedDirtyEvaluationPath(to: tree.leaf))
  }

  // MARK: Checkpoints

  @Test("a checkpoint round trip keeps an entry that only denies reuse")
  func checkpointRoundTripKeepsReuseDenialEntry() throws {
    let tree = DirtyLedgerTree()
    tree.graph.invalidate([tree.leaf])
    let before = tree.graph.debugTotalStateSnapshot()
    #expect(before.invalidatedIdentities == [tree.leaf])
    #expect(before.graphLocalDirtyIdentities.isEmpty)
    let checkpoint = tree.graph.makeCheckpoint()

    tree.runFrame()
    #expect(!tree.graph.hasDirtyWork)
    tree.graph.invalidate([tree.sibling])

    tree.graph.restoreCheckpoint(checkpoint)

    #expect(tree.graph.debugTotalStateSnapshot() == before)
    #expect(tree.graph.hasDirtyWork)
    #expect(try #require(tree.graph.nodeIfExists(for: tree.leaf)).isDirty)
  }

  @Test("a state mutation overlay keeps an entry that only denies reuse")
  func stateMutationOverlayKeepsReuseDenialEntry() throws {
    let tree = DirtyLedgerTree()
    let baseline = tree.graph.makeCheckpoint()
    tree.graph.invalidate([tree.leaf])

    let overlay = tree.graph.stateMutationOverlay(restorableInto: baseline)
    tree.graph.restoreCheckpoint(baseline)
    #expect(!tree.graph.hasDirtyWork)

    tree.graph.applyStateMutationOverlay(overlay)

    let restored = tree.graph.debugTotalStateSnapshot()
    #expect(restored.invalidatedIdentities == [tree.leaf])
    #expect(restored.graphLocalDirtyIdentities.isEmpty)
    #expect(try #require(tree.graph.nodeIfExists(for: tree.leaf)).isDirty)
  }

  // MARK: Planning without a plan

  @Test("evaluation with no plan passed plans the queued work again")
  func evaluationWithoutPlanPlansAgain() {
    let tree = DirtyLedgerTree()
    let log = tree.recordEvaluations()

    tree.graph.beginFrame()
    tree.graph.queueDirty([tree.leaf])

    #expect(tree.graph.evaluateDirtyNodes(using: nil))
    #expect(log.evaluated == [tree.leaf])
  }

  @Test("evaluation with no plan passed starts once at a queued root")
  func evaluationWithoutPlanStartsAtQueuedRoot() {
    // The shape of a frame that must evaluate from the root: the invalidated
    // nodes deny reuse, the root is queued, and the caller passes no plan.
    let tree = DirtyLedgerTree()
    let log = tree.recordEvaluations()

    tree.graph.beginFrame()
    tree.graph.invalidate([tree.leaf, tree.sibling])
    tree.graph.queueDirty([tree.root])

    #expect(tree.graph.evaluateDirtyNodes(using: nil))
    #expect(log.evaluated == [tree.root])
  }

  @Test("evaluation with no plan passed and no queued work runs the root evaluator")
  func evaluationWithoutPlanOrWorkRunsRootEvaluator() {
    let tree = DirtyLedgerTree()
    let log = tree.recordEvaluations()

    tree.graph.beginFrame()

    #expect(!tree.graph.evaluateDirtyNodes(using: nil))
    #expect(log.evaluated == [DirtyLedgerTree.rootEvaluatorMark])
  }
}

/// A committed tree: a root with a branch that holds one leaf, and a sibling
/// of the branch.
@MainActor
private struct DirtyLedgerTree {
  static let rootEvaluatorMark = testIdentity("RootEvaluator")

  let graph = ViewGraph()
  let root = testIdentity("Root")
  let branch = testIdentity("Root", "Branch")
  let leaf = testIdentity("Root", "Branch", "Leaf")
  let sibling = testIdentity("Root", "Sibling")

  init() {
    runFrame()
  }

  func runFrame() {
    _ = graph.runFrame(
      applying: ResolvedNode(
        identity: root,
        kind: .root,
        children: [
          ResolvedNode(
            identity: branch,
            kind: .view(.init("Branch")),
            children: [ResolvedNode(identity: leaf, kind: .view(.init("Leaf")))]
          ),
          ResolvedNode(identity: sibling, kind: .view(.init("Sibling"))),
        ]
      )
    )
  }

  /// Installs an evaluator on every node, and the root evaluator. Each one
  /// records its call and resolves nothing.
  func recordEvaluations() -> EvaluationLog {
    let log = EvaluationLog()
    graph.setRootEvaluator(rootIdentity: root) {
      log.evaluated.append(Self.rootEvaluatorMark)
    }
    for identity in [root, branch, leaf, sibling] {
      graph.setEvaluator(for: identity) {
        log.evaluated.append(identity)
      }
    }
    return log
  }
}

@MainActor
private final class EvaluationLog {
  var evaluated: [Identity] = []
}
