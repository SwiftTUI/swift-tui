import Synchronization

/// Fingerprint of a lazy container's element-identity sequence, compared by
/// the resolve/measure/place equivalence gates to prove the container's data
/// membership and order unchanged.
///
/// Equality is byte-exact: the `(elementCount, contentHash)` prefilter can
/// only *reject* (paths equal implies both match), and a prefilter tie falls
/// back to comparing the joined element-identity paths — a hash collision can
/// never prove a false equivalence. The O(1) fast path on the *equal* side is
/// storage identity: sources that adopt a container's retained identity
/// artifacts across resolves share the storage box, so the common
/// unchanged-data comparison never touches the path bytes (F145; the joined
/// string was previously rebuilt per resolve and compared byte-wise per
/// equivalence check).
package struct IndexedChildMeasurementSignature: Equatable, Sendable,
  CustomDebugStringConvertible
{
  package let elementCount: Int
  private let contentHash: Int
  private let storage: Storage

  private final class Storage: Sendable {
    let joinedElementPaths: String
    /// The fingerprints this one joins. Empty for the fingerprint of one source.
    let parts: [IndexedChildMeasurementSignature]

    init(joinedElementPaths: String) {
      self.joinedElementPaths = joinedElementPaths
      parts = []
    }

    init(parts: [IndexedChildMeasurementSignature]) {
      joinedElementPaths = ""
      self.parts = parts
    }
  }

  package init(elementPaths: some Sequence<String>) {
    var joined = ""
    var hasher = Hasher()
    var count = 0
    for path in elementPaths {
      if count > 0 {
        joined.append("|")
      }
      joined.append(path)
      hasher.combine(path)
      count += 1
    }
    elementCount = count
    contentHash = hasher.finalize()
    storage = Storage(joinedElementPaths: joined)
  }

  /// The fingerprint of the elements of several sources, one after another.
  /// It shares the storage of each part, so that a container whose sources
  /// retain their fingerprints does not read the path of each element again.
  package init(joining parts: [Self]) {
    elementCount = parts.reduce(0) { $0 + $1.elementCount }
    var hasher = Hasher()
    for part in parts { hasher.combine(part.contentHash) }
    contentHash = hasher.finalize()
    storage = Storage(parts: parts)
  }

  package static func == (lhs: Self, rhs: Self) -> Bool {
    if lhs.storage === rhs.storage {
      return true
    }
    guard lhs.elementCount == rhs.elementCount, lhs.contentHash == rhs.contentHash else {
      return false
    }
    return lhs.storage.joinedElementPaths == rhs.storage.joinedElementPaths
      && lhs.storage.parts == rhs.storage.parts
  }

  /// The storage box's identity — lets tests pin that adoption shares the box
  /// (the pointer-equal fast path) rather than merely comparing equal.
  package var storageIdentifier: ObjectIdentifier {
    ObjectIdentifier(storage)
  }

  package var debugDescription: String {
    storage.parts.isEmpty
      ? storage.joinedElementPaths : storage.parts.map(\.debugDescription).joined(separator: "|")
  }
}

/// Marker for the per-container identity artifacts a lazy indexed-child
/// source retains across container resolves (F145). Concrete conformers live
/// with the sources (the authoring layer); the graph only stores them on the
/// hosting `ViewNode`, keyed by the container's child-context identity.
/// Entries are pure derived memoization — the adopting source content-verifies
/// them (element ids + identity root + entity scope) before use, so a stale
/// entry can only miss, never corrupt.
@MainActor
package protocol RetainedIndexedChildSourceArtifacts: AnyObject {
  /// The last frame in which the container declared a source over these
  /// elements.
  var declaredFrameID: UInt64 { get }
  /// Whether `element` is one of the source's elements.
  func contains(_ element: EntityIdentity) -> Bool
}

/// Indexed child access for data-backed lazy containers.
package protocol IndexedChildSource: Sendable {
  var count: Int { get }
  var identityRoot: Identity { get }
  var measurementSignature: IndexedChildMeasurementSignature { get }
  /// Duplicate IDs in the source membership, including unrealized elements.
  var duplicateEntityIssues: [RuntimeIssue] { get }
  var canRunOnWorker: Bool { get }
  var workerResolvedChildren: [ResolvedNode]? { get }
  /// Shared derived widths survive transitions between live and worker sources.
  var tableColumnWidthRetention: TableColumnWidthRetention? { get }

  func child(at index: Int) -> ResolvedNode

  /// The stack cells one element contributes: a multi-view element (a
  /// TupleView row, a nested ForEach) realizes as a synthesized Group whose
  /// children must join the enclosing stack as individual cells — exactly
  /// the eager path's group-splice arm. Elements that realize to a single
  /// view contribute themselves (the default).
  func childElements(at index: Int) -> [ResolvedNode]

  /// The element's identity WITHOUT realizing it, when the source can
  /// derive one (proposal 2026-07-13-002 Stage 2.2: windowed measurement
  /// synthesizes allocation entries for rows never materialized this frame,
  /// and those entries need identities for scroll-target estimation). The
  /// default realizes — exactly the old behavior; only estimation paths
  /// call this for out-of-window indices, and only on sources that override
  /// it realization-free. Content that re-identifies itself (an interior
  /// `.id(_:)`) can make the derived identity diverge from the realized
  /// node's — benign for the scroll-estimate consumer, which treats these
  /// as best-effort targets.
  func elementIdentity(at index: Int) -> Identity

  /// Estimation cohorts follow source ownership, never a neighboring static header.
  func estimationSegment(at index: Int) -> Identity

  /// A realization-free candidate tag derived from the indexed element ID.
  /// Collection containers use it to locate an initially selected direct-data
  /// row before that row enters the viewport. Authored row metadata remains
  /// authoritative once the element is realized.
  func elementSelectionTag(at index: Int) -> SelectionTag?

  /// The element index carrying `tag`, when the source can answer without a
  /// scan. Locating the selected row of a viewport-backed collection is on the
  /// resolve path of every frame, so an O(dataset) scan there is a per-frame
  /// cost proportional to the dataset rather than the viewport.
  func elementIndex(forSelectionTag tag: SelectionTag) -> Int?

  /// The element index whose derived identity satisfies `query`, or `nil` when
  /// none does. `scrollTo(_:)` reaches an out-of-window collection row through
  /// this: those rows have no placed frame and so no published scroll target,
  /// and publishing an estimate for every row would cost O(dataset) identity
  /// derivations per frame — so the source answers on demand instead, which
  /// only an explicit scroll command pays for.
  func elementIndex(matching query: ScrollTargetQuery) -> Int?

  /// Merges visible table auto-width discoveries with source-retained
  /// monotonic high-water values. A changed column schema resets the cache.
  func retainedTableColumnWidths(
    columns: [TableColumnPayload],
    discovered: [Int]
  ) -> [Int]

  /// Starts a table column-width discovery pass. Until the next
  /// ``applyHostedTableColumnWidths(_:)``, rows come back framed at their own
  /// widths, not at an earlier application's: a `.frame(width:)` cell
  /// measures exactly its frame, so a row realized after an application
  /// could otherwise never widen its column (STUI-1230).
  func beginHostedTableColumnDiscovery()

  /// Applies the allocation's common table widths to cached hosted rows.
  func applyHostedTableColumnWidths(_ widths: [Int])
}

extension IndexedChildSource {
  package var duplicateEntityIssues: [RuntimeIssue] { [] }
  package var canRunOnWorker: Bool { false }
  package var workerResolvedChildren: [ResolvedNode]? { nil }
  package var tableColumnWidthRetention: TableColumnWidthRetention? { nil }

  package func childElements(at index: Int) -> [ResolvedNode] {
    [child(at: index)]
  }

  package func elementIdentity(at index: Int) -> Identity {
    child(at: index).identity
  }

  package func estimationSegment(at index: Int) -> Identity { identityRoot }

  package func elementSelectionTag(at index: Int) -> SelectionTag? {
    nil
  }

  package func elementIndex(forSelectionTag tag: SelectionTag) -> Int? {
    for index in 0..<count where elementSelectionTag(at: index) == tag {
      return index
    }
    return nil
  }

  package func elementIndex(matching query: ScrollTargetQuery) -> Int? {
    guard query.identity != nil || query.explicitIDComponent != nil else {
      return nil
    }
    for index in 0..<count {
      let identity = elementIdentity(at: index)
      if let target = query.identity, identity == target {
        return index
      }
      if let component = query.explicitIDComponent, identity.lastComponent == component {
        return index
      }
    }
    return nil
  }

  package func retainedTableColumnWidths(
    columns: [TableColumnPayload],
    discovered: [Int]
  ) -> [Int] {
    tableColumnWidthRetention?.merge(columns: columns, discovered: discovered)
      ?? discovered.map { min(maximumTableColumnWidth, max(1, $0)) }
  }

  package func beginHostedTableColumnDiscovery() {}

  package func applyHostedTableColumnWidths(_ widths: [Int]) {}
}

/// Resolve-time aggregate of every layout-offload disqualifier in a subtree.
///
/// `count`/`firstIdentity` keep their original meaning — main-actor-only
/// *custom layouts* — because they feed the `customLayoutFallbackCount`
/// diagnostic channel (TSV column, drop-eligibility blocker). The two
/// additional counters cover the remaining offload disqualifiers so the
/// frame-tail eligibility queries are O(1) summary reads instead of
/// full-tree scans (F35).
package struct CustomLayoutFallbackSummary: Equatable, Sendable {
  package var count: Int
  package var firstIdentity: Identity?
  /// Indexed child sources in the subtree whose `canRunOnWorker` is `false`.
  package var mainActorOnlyIndexedChildSourceCount: Int
  /// Total elements across those sources: the worker-snapshot pre-realization
  /// is O(this), so the offload eligibility budgets against it (proposal
  /// 2026-07-13-002 Stage 2.2b — pre-realizing a large source on the main
  /// actor costs more than offloading the tail can win).
  package var mainActorOnlyIndexedChildSourceElementCount: Int
  /// Layout-realized content boundaries in the subtree.
  package var layoutRealizedContentCount: Int
  /// The deepest chain of nodes whose measurement re-enters the layout
  /// engine on the native stack: every custom layout (regardless of worker
  /// capability, the compatibility recursion) and every hosted-collection
  /// windowing container (`List`/`Table` measure their realized rows through
  /// a native `measure` re-entry per nesting level). The frame tail budgets
  /// this depth against the executing thread's stack before offloading to
  /// the small-stack worker.
  package var maxEngineReentryNestingDepth: Int

  package init(
    count: Int = 0,
    firstIdentity: Identity? = nil,
    mainActorOnlyIndexedChildSourceCount: Int = 0,
    mainActorOnlyIndexedChildSourceElementCount: Int = 0,
    layoutRealizedContentCount: Int = 0,
    maxEngineReentryNestingDepth: Int = 0
  ) {
    self.count = count
    self.firstIdentity = firstIdentity
    self.mainActorOnlyIndexedChildSourceCount = mainActorOnlyIndexedChildSourceCount
    self.mainActorOnlyIndexedChildSourceElementCount =
      mainActorOnlyIndexedChildSourceElementCount
    self.layoutRealizedContentCount = layoutRealizedContentCount
    self.maxEngineReentryNestingDepth = maxEngineReentryNestingDepth
  }

  package mutating func record(_ identity: Identity) {
    count += 1
    if firstIdentity == nil {
      firstIdentity = identity
    }
  }

  package mutating func recordMainActorOnlyIndexedChildSource(elementCount: Int) {
    mainActorOnlyIndexedChildSourceCount += 1
    mainActorOnlyIndexedChildSourceElementCount += elementCount
  }

  package mutating func recordLayoutRealizedContent() {
    layoutRealizedContentCount += 1
  }

  /// Records that the summarized node itself re-enters the engine when
  /// measured — a custom layout or a hosted-collection windowing container:
  /// one nesting level on top of the deepest re-entering chain merged from
  /// its children. Call after every child merge so the maximum is the
  /// child's, not a sibling sum.
  package mutating func recordEngineReentryNestingLevel() {
    maxEngineReentryNestingDepth += 1
  }

  package mutating func merge(_ other: Self) {
    count += other.count
    if firstIdentity == nil {
      firstIdentity = other.firstIdentity
    }
    mainActorOnlyIndexedChildSourceCount += other.mainActorOnlyIndexedChildSourceCount
    mainActorOnlyIndexedChildSourceElementCount +=
      other.mainActorOnlyIndexedChildSourceElementCount
    layoutRealizedContentCount += other.layoutRealizedContentCount
    maxEngineReentryNestingDepth = max(
      maxEngineReentryNestingDepth,
      other.maxEngineReentryNestingDepth
    )
  }
}

/// Sendable resolved-child snapshot for lazy indexed containers that have
/// already materialized their authored children on the main actor.
package struct IndexedChildSourceSnapshot: IndexedChildSource {
  package let identityRoot: Identity
  package let measurementSignature: IndexedChildMeasurementSignature
  private let children: [ResolvedNode]
  package let duplicateEntityIssues: [RuntimeIssue]
  private let elements: [[ResolvedNode]]
  private let identities: [Identity]
  private let tags: [SelectionTag?]
  private let segments: [Identity]
  package let tableColumnWidthRetention: TableColumnWidthRetention?
  private let tableApplication = TableColumnWidthApplication()

  package init(
    identityRoot: Identity,
    measurementSignature: IndexedChildMeasurementSignature,
    children: [ResolvedNode]
  ) {
    self.identityRoot = identityRoot
    self.measurementSignature = measurementSignature
    self.children = children
    duplicateEntityIssues = children.flatMap { $0.duplicateEntityIdentityRuntimeIssues() }
    elements = children.map { [$0] }
    identities = children.map(\.identity)
    tags = children.map { _ in nil }
    segments = children.map { _ in identityRoot }
    tableColumnWidthRetention = TableColumnWidthRetention()
  }

  package init(
    identityRoot: Identity,
    measurementSignature: IndexedChildMeasurementSignature,
    children: [ResolvedNode],
    elements: [[ResolvedNode]],
    identities: [Identity],
    tags: [SelectionTag?],
    segments: [Identity],
    duplicateEntityIssues: [RuntimeIssue] = [],
    tableColumnWidthRetention: TableColumnWidthRetention? = nil
  ) {
    precondition(
      children.count == elements.count && elements.count == identities.count
        && identities.count == tags.count && tags.count == segments.count)
    self.identityRoot = identityRoot
    self.measurementSignature = measurementSignature
    self.children = children
    self.elements = elements
    self.identities = identities
    self.tags = tags
    self.segments = segments
    self.duplicateEntityIssues = duplicateEntityIssues
    self.tableColumnWidthRetention = tableColumnWidthRetention ?? TableColumnWidthRetention()
  }

  package var count: Int {
    children.count
  }

  package var canRunOnWorker: Bool {
    true
  }

  package var workerResolvedChildren: [ResolvedNode]? {
    elements.flatMap { $0 }
  }

  package func child(at index: Int) -> ResolvedNode {
    tableApplication.state.withLock { state in
      guard let widths = state.widths else { return children[index] }
      if let cached = state.children[index] { return cached }
      let child = applyingHostedTableColumnWidths(widths, to: children[index])
      state.children[index] = child
      return child
    }
  }

  package func childElements(at index: Int) -> [ResolvedNode] {
    tableApplication.state.withLock { state in
      guard let widths = state.widths else { return elements[index] }
      return elements[index].map { applyingHostedTableColumnWidths(widths, to: $0) }
    }
  }

  package func beginHostedTableColumnDiscovery() {
    tableApplication.state.withLock {
      $0.widths = nil
      $0.children.removeAll(keepingCapacity: true)
    }
  }

  package func applyHostedTableColumnWidths(_ widths: [Int]) {
    tableApplication.state.withLock {
      $0.widths = widths
      $0.children.removeAll(keepingCapacity: true)
    }
  }
  package func elementIdentity(at index: Int) -> Identity { identities[index] }
  package func elementSelectionTag(at index: Int) -> SelectionTag? { tags[index] }
  package func estimationSegment(at index: Int) -> Identity { segments[index] }
}

/// Source-retained, derived high-water values. Only this small value cache is
/// shared with workers; authored rows and their main-actor resolve contexts are not.
package final class TableColumnWidthRetention: Sendable {
  private struct State {
    var columns: [TableColumnPayload]?
    var widths: [Int] = []
  }
  private let state = Mutex(State())

  package init() {}

  package func merge(columns: [TableColumnPayload], discovered: [Int]) -> [Int] {
    state.withLock { state in
      let bounded = discovered.map { min(maximumTableColumnWidth, max(1, $0)) }
      if state.columns != columns || state.widths.count != bounded.count {
        state.columns = columns
        state.widths = bounded
      } else {
        state.widths = zip(state.widths, bounded).map(max)
      }
      return state.widths
    }
  }
}

private final class TableColumnWidthApplication: Sendable {
  struct State {
    var widths: [Int]?
    var children: [Int: ResolvedNode] = [:]
  }
  let state = Mutex(State())
}

package func applyingHostedTableColumnWidths(
  _ widths: [Int],
  to source: ResolvedNode
) -> ResolvedNode {
  var node = source
  node.children = node.children.enumerated().map { index, child in
    var child = applyingHostedTableColumnWidths(widths, to: child)
    if child.kind == .view(.hostedTableCell),
      case .frame(_, let height, let alignment) = child.layoutBehavior,
      widths.indices.contains(index)
    {
      child.layoutBehavior = .frame(width: widths[index], height: height, alignment: alignment)
    }
    return child
  }
  return node
}

extension ResolvedNode {
  package var usesIndexedChildSource: Bool {
    indexedChildSource != nil
  }
}
