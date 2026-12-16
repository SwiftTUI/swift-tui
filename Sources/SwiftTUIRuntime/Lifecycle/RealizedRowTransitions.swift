import SwiftTUICore
import SwiftTUIViews

/// The window of indexed content the last placement actually used. Measurement
/// may ask a source for more rows than it places. A declaration from such a
/// probe must neither play an insertion nor leave an image on departure.
struct RealizedRowTransitions: Sendable {
  struct Host: Sendable {
    var source: any IndexedChildSource
    var transaction: TransactionSnapshot
  }

  struct Declaration: Sendable {
    var row: IndexedRowContext
    var root: ResolvedNode
    var nodeID: ViewNodeID?
    var transition: AnyTransition
  }

  struct Entry: Sendable {
    var declaration: Declaration
    var host: Identity
    var nodeID: ViewNodeID
    var parent: Identity
  }

  struct Origin: Sendable {
    var value: AnyAnimatable
    var animation: TransitionAnimationOverride
    var transaction: TransactionSnapshot
  }

  /// The source's existing ID index answers membership without building a row.
  var hosts: [Identity: Host] = [:]
  var previousHosts: [Identity: Host] = [:]
  var placed: Set<Identity> = []
  var entries: [Identity: Entry] = [:]
  var pending: [Identity: Declaration] = [:]
  var origins: [AnimationKey: Origin] = [:]

  struct Changes {
    var inserted: [Entry] = []
    var removed: [(entry: Entry, parent: Identity)] = []
    var evicted: Set<Identity> = []
  }

  /// Compare the old and new placements *and* their sources. A row can leave
  /// the screen without leaving the data. Within a row present in both
  /// placements, the presence of each conditional child is independent.
  @MainActor
  mutating func reconcile(
    placed live: Set<Identity>, entries next: [Identity: Entry]
  ) -> Changes {
    var changes = Changes()
    for (identity, entry) in next where !placed.contains(identity) {
      let row = entry.declaration.row
      guard let previous = previousHosts[entry.host],
        placed.contains(row.identity)
          || previous.source.elementIndex(forSelectionTag: row.tag) == nil
      else { continue }
      changes.inserted.append(entry)
    }
    for (identity, entry) in entries where !live.contains(identity) {
      changes.evicted.insert(identity)
      let row = entry.declaration.row
      guard let current = hosts[entry.host],
        live.contains(row.identity) || current.source.elementIndex(forSelectionTag: row.tag) == nil
      else { continue }
      let parent = live.contains(entry.parent) ? entry.parent : entry.host
      changes.removed.append((entry, parent))
    }
    placed = live
    entries = next
    previousHosts = hosts
    pending.removeAll(keepingCapacity: true)
    origins.removeAll(keepingCapacity: true)
    return changes
  }
}
