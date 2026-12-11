import Testing

@testable import SwiftTUIGraph

@Suite("TaskLifecycleDiff policy")
struct TaskLifecycleDiffTests {
  private func task(_ id: String, priority: ViewTaskPriority = .medium) -> TaskDescriptor {
    TaskDescriptor(id: id, priority: priority)
  }

  @Test("stable identity diffs by set difference in array order")
  func stableIdentityDiffsBySetDifference() {
    let diff = TaskLifecycleDiff.between(
      previous: [task("a"), task("b"), task("c")],
      current: [task("b"), task("d"), task("e")],
      identityChanged: false
    )
    #expect(diff.cancels == [task("a"), task("c")])
    #expect(diff.starts == [task("d"), task("e")])
    #expect(!diff.cancelsKeyToCurrentIdentity)
  }

  @Test("unchanged tasks emit nothing")
  func unchangedTasksEmitNothing() {
    let tasks = [task("a"), task("b")]
    let diff = TaskLifecycleDiff.between(
      previous: tasks,
      current: tasks,
      identityChanged: false
    )
    #expect(diff.cancels.isEmpty)
    #expect(diff.starts.isEmpty)
    #expect(!diff.cancelsKeyToCurrentIdentity)
  }

  @Test("identity churn cancels prior tasks and starts current tasks")
  func identityChurnCancelsPriorTasksAndStartsCurrentTasks() {
    let diff = TaskLifecycleDiff.between(
      previous: [task("a"), task("b")],
      current: [task("c")],
      identityChanged: true
    )
    #expect(diff.cancels == [task("a"), task("b")])
    #expect(diff.starts == [task("c")])
    #expect(diff.cancelsKeyToCurrentIdentity)
  }

  @Test("identity churn restarts an otherwise unchanged task")
  func identityChurnRestartsUnchangedTask() {
    let unchanged = task("a")
    let diff = TaskLifecycleDiff.between(
      previous: [unchanged],
      current: [unchanged],
      identityChanged: true
    )
    #expect(diff.cancels == [unchanged])
    #expect(diff.starts == [unchanged])
    #expect(diff.cancelsKeyToCurrentIdentity)
  }

  @Test("identity churn with no previous tasks still starts a genuine first appearance")
  func identityChurnWithEmptyPreviousStartsFreshTask() {
    // A node that held no tasks while its resolved identity churned (the
    // reduce-motion → restore transition of PhaseAnimator: the loop task is
    // absent while reduced, then reappears under a churned conditional-branch
    // identity when motion returns) must still start a task that appears this
    // frame. There is nothing to cancel, but the current descriptor still
    // begins its new identity lifetime.
    let diff = TaskLifecycleDiff.between(
      previous: [],
      current: [task("a")],
      identityChanged: true
    )
    #expect(diff.cancels.isEmpty)
    #expect(diff.starts == [task("a")])
    #expect(diff.cancelsKeyToCurrentIdentity)
  }

  @Test("identity churn removing every task cancels keyed to the current identity")
  func identityChurnRemovingEveryTaskCancelsToCurrentIdentity() {
    let diff = TaskLifecycleDiff.between(
      previous: [task("a"), task("b")],
      current: [],
      identityChanged: true
    )
    #expect(diff.cancels == [task("a"), task("b")])
    #expect(diff.starts.isEmpty)
    #expect(diff.cancelsKeyToCurrentIdentity)
  }

  @Test("a descriptor differing only by priority cancels and restarts")
  func priorityChangeCancelsAndRestarts() {
    let diff = TaskLifecycleDiff.between(
      previous: [task("a", priority: .medium)],
      current: [task("a", priority: .high)],
      identityChanged: false
    )
    #expect(diff.cancels == [task("a", priority: .medium)])
    #expect(diff.starts == [task("a", priority: .high)])
  }

  @Test("empty previous starts everything; empty current cancels everything")
  func emptyEdges() {
    let firstMount = TaskLifecycleDiff.between(
      previous: [],
      current: [task("a")],
      identityChanged: false
    )
    #expect(firstMount.cancels.isEmpty)
    #expect(firstMount.starts == [task("a")])

    let removal = TaskLifecycleDiff.between(
      previous: [task("a")],
      current: [],
      identityChanged: false
    )
    #expect(removal.cancels == [task("a")])
    #expect(removal.starts.isEmpty)
    #expect(!removal.cancelsKeyToCurrentIdentity)
  }

  // MARK: - What makes two descriptors equal

  private func modifierTask(
    owner: [String] = ["Root"], ordinal: Int = 0, token: UInt64? = 1,
    priority: ViewTaskPriority = .medium
  ) -> TaskDescriptor {
    TaskDescriptor(
      owner: Identity(components: owner), ordinal: ordinal, token: token, detachedType: nil,
      priority: priority)
  }

  @Test("descriptors are equal when the owner, the id and the priority are equal")
  func equalityComparesOwnerIDAndPriority() {
    #expect(modifierTask() == modifierTask())
    #expect(modifierTask() != modifierTask(owner: ["Other"]))
    #expect(modifierTask() != modifierTask(ordinal: 1))
    #expect(modifierTask() != modifierTask(token: 2))
    #expect(modifierTask() != modifierTask(priority: .high))
  }

  @Test("the display label takes no part in equality")
  func equalityIgnoresTheDisplayLabel() {
    let made = modifierTask()
    let authored = task(made.displayLabel)

    #expect(made.displayLabel == "Root#task[id:1]")
    #expect(authored.displayLabel == made.displayLabel)
    #expect(authored != made)

    let diff = TaskLifecycleDiff.between(previous: [made], current: [authored])
    #expect(diff.cancels == [made])
    #expect(diff.starts == [authored])
  }

  @Test("a task without a graph is told apart by the type of its task ID")
  func equalityComparesDetachedTypes() {
    func descriptor(_ type: Any.Type) -> TaskDescriptor {
      TaskDescriptor(
        owner: Identity(components: ["Root"]), ordinal: 0, token: nil, detachedType: type,
        priority: .medium)
    }
    #expect(descriptor(Int.self) == descriptor(Int.self))
    #expect(descriptor(Int.self) != descriptor(String.self))
    #expect(descriptor(Int.self).displayLabel == "Root#task[id:Swift.Int]")
  }
}
