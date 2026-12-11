import Testing

@testable import SwiftTUIGraph

/// The graph's record of dirty work: what enters it, what reads it, and what
/// carries it across a checkpoint restore.
@MainActor
@Suite("ViewGraph dirty ledger")
struct ViewGraphDirtyLedgerTests {
  // MARK: Scheduled evaluation paths

  @Test("a node that is not scheduled has no scheduled evaluation path")
  func unscheduledNodeHasNoScheduledPath() {
    let tree = DirtyLedgerTree()

    #expect(!tree.graph.hasScheduledEvaluationPath(to: tree.leaf))
    #expect(!tree.graph.hasScheduledEvaluationPath(to: testIdentity("Elsewhere")))
  }

  @Test("a scheduled node and a scheduled ancestor both give a scheduled evaluation path")
  func scheduledNodeAndAncestorGiveScheduledPath() {
    let tree = DirtyLedgerTree()

    tree.graph.scheduleEvaluation(of: [tree.branch])

    #expect(tree.graph.hasScheduledEvaluationPath(to: tree.branch))
    #expect(tree.graph.hasScheduledEvaluationPath(to: tree.leaf))
    #expect(!tree.graph.hasScheduledEvaluationPath(to: tree.sibling))
    #expect(!tree.graph.hasScheduledEvaluationPath(to: tree.root))
  }

  @Test("a dirty ancestor that is not scheduled gives no scheduled evaluation path")
  func dirtyUnscheduledAncestorGivesNoScheduledPath() throws {
    let tree = DirtyLedgerTree()

    try #require(tree.graph.nodeIfExists(for: tree.branch)).markDirty()

    #expect(!tree.graph.hasScheduledEvaluationPath(to: tree.leaf))
  }

  @Test("a scheduled ancestor that is already clean gives no scheduled evaluation path")
  func scheduledCleanAncestorGivesNoScheduledPath() throws {
    let tree = DirtyLedgerTree()

    tree.graph.scheduleEvaluation(of: [tree.branch])
    try #require(tree.graph.nodeIfExists(for: tree.branch)).isDirty = false

    #expect(!tree.graph.hasScheduledEvaluationPath(to: tree.leaf))
  }

  @Test("the scheduled evaluation path crosses an island seam to its host")
  func scheduledPathCrossesIslandSeam() throws {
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

    tree.graph.scheduleEvaluation(of: [tree.branch])

    #expect(tree.graph.hasScheduledEvaluationPath(to: island))
  }

  @Test("an entry left to the root pass gives no scheduled evaluation path")
  func entryLeftToTheRootPassGivesNoScheduledPath() {
    let tree = DirtyLedgerTree()

    tree.graph.denyReuseForRootPass([tree.branch])

    #expect(tree.graph.nodeIfExists(for: tree.branch)?.isDirty == true)
    #expect(!tree.graph.hasScheduledEvaluationPath(to: tree.leaf))
  }

  // MARK: Checkpoints

  @Test("a checkpoint round trip keeps an entry left to the root pass")
  func checkpointRoundTripKeepsEntryLeftToTheRootPass() throws {
    let tree = DirtyLedgerTree()
    tree.graph.denyReuseForRootPass([tree.leaf])
    let before = tree.graph.debugTotalStateSnapshot()
    #expect(before.dirtyIdentities == [tree.leaf])
    #expect(before.scheduledIdentities.isEmpty)
    let checkpoint = tree.graph.makeCheckpoint()

    tree.runFrame()
    #expect(!tree.graph.hasDirtyWork)
    tree.graph.denyReuseForRootPass([tree.sibling])

    tree.graph.restoreCheckpoint(checkpoint)

    #expect(tree.graph.debugTotalStateSnapshot() == before)
    #expect(tree.graph.hasDirtyWork)
    #expect(try #require(tree.graph.nodeIfExists(for: tree.leaf)).isDirty)
  }

  @Test("a state mutation overlay keeps an entry left to the root pass")
  func stateMutationOverlayKeepsEntryLeftToTheRootPass() throws {
    let tree = DirtyLedgerTree()
    let baseline = tree.graph.makeCheckpoint()
    tree.graph.denyReuseForRootPass([tree.leaf])

    let overlay = tree.graph.stateMutationOverlay(restorableInto: baseline)
    tree.graph.restoreCheckpoint(baseline)
    #expect(!tree.graph.hasDirtyWork)

    tree.graph.applyStateMutationOverlay(overlay)

    let restored = tree.graph.debugTotalStateSnapshot()
    #expect(restored.dirtyIdentities == [tree.leaf])
    #expect(restored.scheduledIdentities.isEmpty)
    #expect(try #require(tree.graph.nodeIfExists(for: tree.leaf)).isDirty)
  }

  // MARK: Planning without a plan

  @Test("evaluation with no plan passed plans the scheduled work again")
  func evaluationWithoutPlanPlansAgain() {
    let tree = DirtyLedgerTree()
    let log = tree.recordEvaluations()

    tree.graph.beginFrame()
    tree.graph.scheduleEvaluation(of: [tree.leaf])

    #expect(tree.graph.evaluateDirtyNodes(using: nil))
    #expect(log.evaluated == [tree.leaf])
  }

  @Test("evaluation with no plan passed starts once at a scheduled root")
  func evaluationWithoutPlanStartsAtScheduledRoot() {
    // The shape of a frame that must evaluate from the root: the invalidated
    // nodes deny reuse, the root is scheduled, and the caller passes no plan.
    let tree = DirtyLedgerTree()
    let log = tree.recordEvaluations()

    tree.graph.beginFrame()
    tree.graph.denyReuseForRootPass([tree.leaf, tree.sibling])
    tree.graph.scheduleEvaluation(of: [tree.root])

    #expect(tree.graph.evaluateDirtyNodes(using: nil))
    #expect(log.evaluated == [tree.root])
  }

  @Test("evaluation with no plan passed and no dirty work runs the root evaluator")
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
