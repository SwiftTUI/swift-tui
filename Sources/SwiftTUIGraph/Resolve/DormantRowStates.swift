/// The state of a lazy collection's rows that are out of its window.
///
/// The graph nodes of a row leave with the row. Its `@State` does not: a row
/// keeps its state for as long as its element is in the data, however far the
/// collection scrolls, as in SwiftUI. The node that hosts the collection holds
/// the state slots of such a row until the collection realizes the row again.
///
/// Only the state stays. The tasks, the handlers, the focus and the
/// `onDisappear` of a row follow the window.
@MainActor
package struct DormantRowStates {
  /// The rows by element, under the identity root of the `ForEach` that
  /// declares them.
  private var rowsByRoot: [Identity: [EntityIdentity: HostlessContentState]] = [:]

  package var rowCount: Int { rowsByRoot.values.reduce(0) { $0 + $1.count } }

  mutating func keep(_ state: HostlessContentState, of row: HostedRow) {
    rowsByRoot[row.identityRoot, default: [:]][row.element] = state
  }

  mutating func take(_ row: HostedRow) -> HostlessContentState? {
    rowsByRoot[row.identityRoot]?.removeValue(forKey: row.element)
  }

  /// Drops the rows under `root` whose element `isInData` does not find.
  mutating func removeRows(
    under root: Identity, unless isInData: (EntityIdentity) -> Bool
  ) {
    guard let rows = rowsByRoot[root] else { return }
    rowsByRoot[root] = rows.filter { isInData($0.key) }
  }

  /// Drops the rows of each `ForEach` that `isDeclared` does not find.
  mutating func removeRoots(unless isDeclared: (Identity) -> Bool) {
    rowsByRoot = rowsByRoot.filter { isDeclared($0.key) }
  }
}

/// The element that a realized row of a lazy collection stands for.
package struct HostedRow: Hashable, Sendable {
  /// The identity root of the `ForEach` that declares the row.
  package var identityRoot: Identity
  package var element: EntityIdentity

  package init(identityRoot: Identity, element: EntityIdentity) {
    self.identityRoot = identityRoot
    self.element = element
  }
}

extension DormantRowStates: DormantStateProjecting {
  /// Projects each row on its own, so that a row whose state cannot be
  /// archived does not take the state of the others with it.
  package func dormantStateProjection() -> Self? {
    var projected = Self()
    for (root, rows) in rowsByRoot {
      projected.rowsByRoot[root] = rows.compactMapValues { $0.dormantStateProjection() }
    }
    return projected
  }
}

extension DormantRowStates: HotReloadArchiveProjecting {
  package func hotReloadArchives() -> [DormantStateArchive] {
    rowsByRoot.values.flatMap { $0.values.flatMap { $0.hotReloadArchives() } }
  }
}

extension StateSlotIdentifier {
  /// The slot of a lazy collection's host that holds its ``DormantRowStates``.
  package static let dormantRowStates = StateSlotIdentifier(ordinal: -17_000_000)
}

extension ViewNode {
  /// The state of this collection's rows that are out of its window. `nil`
  /// when no row had state, which is the common case and costs nothing.
  package internal(set) var dormantRowStates: DormantRowStates? {
    get { stateSlotStorage(.dormantRowStates)?.value(as: DormantRowStates.self) }
    set {
      guard let newValue, newValue.rowCount > 0 else {
        stateSlots[.dormantRowStates] = nil
        return
      }
      withPersistentDormantStateSlot {
        setStateSlotSilently(ordinal: StateSlotIdentifier.dormantRowStates.ordinal, value: newValue)
      }
    }
  }

  /// Forgets the state of the rows whose element left the data of the
  /// `ForEach` at `identityRoot`.
  package func forgetRowStates(
    under identityRoot: Identity, unless isInData: (EntityIdentity) -> Bool
  ) {
    guard var states = dormantRowStates else { return }
    states.removeRows(under: identityRoot, unless: isInData)
    dormantRowStates = states
  }
}

extension ViewGraph {
  /// Gives the nodes of `row` the state they had when the row left the window.
  /// The collection calls this before it resolves the row.
  package func restoreRowState(of row: HostedRow, hostedBy host: ViewNode) {
    guard var states = host.dormantRowStates, let state = states.take(row) else { return }
    host.dormantRowStates = states
    for record in state.restorationRecords {
      // A placeholder, as `restoreDormantStateArchive` makes one: resolving
      // the row adopts the nodes the row still declares, and the teardown
      // barrier removes the others.
      let node = prepareDynamicPropertyUpdate(identity: record.identity)
      enqueueTeardownWork(.dormantRestorePlaceholder, for: node.viewNodeID)
      for (identifier, slot) in record.slots {
        node.restoreStateSlot(identifier, slot: slot)
      }
    }
  }

  /// Marks the root node of a realized row, so that the row's state can be
  /// kept when the node leaves.
  package func noteRealizedRow(_ row: HostedRow, resolvedAs resolved: ResolvedNode) {
    guard let nodeID = resolved.viewNodeID ?? nodeIfExists(for: resolved.identity)?.viewNodeID,
      let node = nodeIfExists(for: nodeID), node.hostedRow != row
    else { return }
    node.hostedRow = row
  }

  /// Keeps the state of the row at `root`, which the teardown barrier is about
  /// to remove, when the row's element is still in the collection's data.
  func keepRowState(rootedAt root: ViewNode, hostedBy host: ViewNode) {
    guard let row = root.hostedRow,
      let elements = host.retainedIndexedChildSourceArtifacts(forIdentityRoot: row.identityRoot),
      elements.declaredFrameID == currentFrameID, elements.contains(row.element)
    else { return }
    let records = rowStateRecords(rootedAt: root)
    guard !records.isEmpty else { return }
    var states = host.dormantRowStates ?? DormantRowStates()
    states.keep(HostlessContentState(records: records), of: row)
    host.dormantRowStates = states
  }

  /// Forgets the rows of each `ForEach` that the collection at `host` no
  /// longer declares.
  func forgetUndeclaredRowStates(hostedBy host: ViewNode) {
    guard var states = host.dormantRowStates else { return }
    states.removeRoots { root in
      host.retainedIndexedChildSourceArtifacts(forIdentityRoot: root)?.declaredFrameID
        == currentFrameID
    }
    host.dormantRowStates = states
  }

  /// The state slots of the row's nodes: the live tree below its root, and the
  /// roots that its nodes host detached.
  private func rowStateRecords(rootedAt root: ViewNode) -> [HostlessContentState.Record] {
    var records: [HostlessContentState.Record] = []
    var visited: Set<ViewNodeID> = []
    var pending = [root]
    while let node = pending.popLast() {
      guard visited.insert(node.viewNodeID).inserted,
        !node.visitedThisFrame(currentFrameID)
      else { continue }
      let slots = node.stateSlots.filter {
        $0.value.isInitialized && $0.value.dormantPolicy.survivesDormancy
      }
      if !slots.isEmpty {
        records.append(
          .init(
            identity: node.identity,
            entityIdentity: node.committed.entityIdentity ?? node.lastHomedEntityIdentity,
            slots: slots))
      }
      pending.append(contentsOf: node.liveChildren)
      pending.append(
        contentsOf: lifetimeAnchors.targets(of: .hostedDetached(node.viewNodeID)).sorted()
          .compactMap { nodeIfExists(for: $0) })
    }
    return records
  }
}
