import SwiftTUICore

/// One row of a collection that resolved every row: the tag that names the
/// row's selection value (`nil` for a row that cannot be selected), the row's
/// identity, and whether the row takes input.
package struct HostedCollectionRowSelection: Sendable {
  package var tag: SelectionTag?
  package var identity: Identity
  package var isEnabled: Bool

  package init(tag: SelectionTag?, identity: Identity, isEnabled: Bool = true) {
    self.tag = tag
    self.identity = identity
    self.isEnabled = isEnabled
  }
}

/// The rows of one resolved `List` or `Table`, in dataset order, as selection
/// sees them.
///
/// A collection that resolved every row answers from memory. A windowed one
/// answers for one row at a time, and realizes a row only when nothing cheaper
/// tells its tag: a read never costs the whole dataset.
@MainActor
struct HostedCollectionRows<SelectionValue: Hashable & Sendable> {
  /// The rows of one `ForEach`, or of the views beside it.
  private struct Segment {
    var source: any CollectionRowSource
    var start: Int
    /// Whether a row can carry a tag that the selection takes. When it cannot,
    /// the element ID is the value of each row.
    var readsRowTags: Bool

    var indices: Range<Int> { start..<(start + source.count) }
  }

  private enum Storage {
    case resolved([HostedCollectionRowSelection])
    /// The segments in order, and all their rows as one source. After
    /// ``hosted(by:)`` that source decorates the rows, which decides whether a
    /// row takes input.
    case indexed([Segment], any IndexedChildSource)
  }

  private let storage: Storage
  private let policy: CollectionSelectionPolicy<SelectionValue>
  let count: Int

  init(
    resolved rows: [HostedCollectionRowSelection],
    policy: CollectionSelectionPolicy<SelectionValue>
  ) {
    storage = .resolved(rows)
    self.policy = policy
    count = rows.count
  }

  /// The rows of `sources` one after another, which `joined` has as one source.
  init(
    sources: [any CollectionRowSource],
    joined: any IndexedChildSource,
    policy: CollectionSelectionPolicy<SelectionValue>
  ) {
    var segments: [Segment] = []
    var start = 0
    for source in sources where source.count > 0 {
      let declaration = source.rowTagDeclaration
      segments.append(
        Segment(
          source: source, start: start,
          readsRowTags: policy.isSelectable
            && (declaration.hasErasedView
              || declaration.valueTypes.contains(where: policy.takesTag(of:)))
        ))
      start += source.count
    }
    storage = .indexed(segments, joined)
    self.policy = policy
    count = start
  }

  private init(storage: Storage, count: Int, policy: CollectionSelectionPolicy<SelectionValue>) {
    self.storage = storage
    self.count = count
    self.policy = policy
  }

  /// The same rows, realized through the collection's decorated source.
  func hosted(by source: (any IndexedChildSource)?) -> Self {
    guard case .indexed(let segments, _) = storage, let source else { return self }
    return Self(storage: .indexed(segments, source), count: count, policy: policy)
  }

  var indices: Range<Int> { 0..<count }

  private func segment(at index: Int, in segments: [Segment]) -> Segment {
    var lower = 0
    var upper = segments.count - 1
    while lower < upper {
      let middle = (lower + upper + 1) / 2
      if segments[middle].start <= index { lower = middle } else { upper = middle - 1 }
    }
    return segments[lower]
  }

  func identity(at index: Int) -> Identity {
    switch storage {
    case .resolved(let rows): rows[index].identity
    case .indexed(_, let joined): joined.elementIdentity(at: index)
    }
  }

  /// The tag that names the row's selection value, or `nil` when the row
  /// cannot be selected: the row's own tag when the selection takes its type,
  /// else the ID of the row's element when the selection takes that type.
  func tag(at index: Int) -> SelectionTag? {
    switch storage {
    case .resolved(let rows): rows[index].tag
    case .indexed(let segments, _): tag(at: index, in: segment(at: index, in: segments))
    }
  }

  private func tag(at index: Int, in segment: Segment) -> SelectionTag? {
    guard policy.isSelectable else { return nil }
    if let tag = ownTag(at: index, in: segment) { return tag }
    return segment.source.elementSelectionTag(at: index - segment.start).flatMap { tag in
      policy.value(from: tag) == nil ? nil : tag
    }
  }

  /// The row's own tag, when the selection takes one.
  private func ownTag(at index: Int, in segment: Segment) -> SelectionTag? {
    guard segment.readsRowTags else { return nil }
    let row = index - segment.start
    for tag in segment.source.rowTags(at: row) {
      guard let value = policy.value(from: tag) else { continue }
      segment.source.rowValueIndex(of: SelectionValue.self)?.record(value, at: row)
      return tag
    }
    return nil
  }

  /// Whether the row at `index` of a windowed collection carries a tag, of any
  /// type.
  func hasOwnTag(at index: Int) -> Bool {
    guard case .indexed(let segments, _) = storage else { return false }
    let segment = segment(at: index, in: segments)
    return !segment.source.rowTags(at: index - segment.start).isEmpty
  }

  /// Whether the row at `index` accepts selection and activation.
  ///
  /// Eligibility is authored row content, not a property of an ID. A windowed
  /// collection realizes only the candidate row, never the dataset on each
  /// frame; the source owns and caches the row's lifetime.
  func isEnabled(at index: Int) -> Bool {
    guard indices.contains(index) else { return false }
    switch storage {
    case .resolved(let rows):
      return rows[index].isEnabled
    case .indexed(_, let joined):
      let row = joined.child(at: index)
      return row.environmentSnapshot.style.isEnabled
        && row.semanticMetadata.interactionAvailability.isEnabled
    }
  }

  // MARK: - Finding rows

  /// The nearest row from `index` in `delta`'s direction that can be selected,
  /// takes input and satisfies `accepts`.
  func nextSelectableIndex(
    from index: Int,
    by delta: Int,
    where accepts: (SelectionTag) -> Bool = { _ in true }
  ) -> Int? {
    var candidate = index + delta
    while indices.contains(candidate) {
      if let tag = tag(at: candidate), accepts(tag), isEnabled(at: candidate) {
        return candidate
      }
      candidate += delta
    }
    return nil
  }

  /// The first row that can be selected, enabled or not.
  var firstSelectableIndex: Int? {
    guard policy.isSelectable else { return nil }
    guard case .indexed(let segments, _) = storage else {
      return indices.first { tag(at: $0) != nil }
    }
    for segment in segments {
      // The IDs of one `ForEach` have one type, so when no tag counts, its
      // first row answers for all of them.
      let candidates = segment.readsRowTags ? segment.indices : segment.indices.prefix(1)
      if let index = candidates.first(where: { tag(at: $0, in: segment) != nil }) { return index }
    }
    return nil
  }

  /// The first selected row in dataset order.
  var selectedIndex: Int? { selectedIndices.min() }

  /// Each row whose value the selection holds. Also a selection of one value
  /// can have several: the rows of one element that have no tag share its ID.
  var selectedIndices: Set<Int> {
    switch storage {
    case .resolved(let rows):
      Set(rows.indices.filter { rows[$0].tag.map(policy.contains) == true })
    case .indexed(let segments, _):
      Set(rows(naming: policy.selectedValues, in: segments))
    }
  }

  /// The first row that `value` names.
  func index(of value: SelectionValue) -> Int? {
    switch storage {
    case .resolved(let rows):
      rows.firstIndex { $0.tag.flatMap(policy.value(from:)) == value }
    case .indexed(let segments, _):
      rows(naming: [value], in: segments).min()
    }
  }

  /// The rows that `values` name: for each value, the rows of one element in
  /// each segment that has one.
  private func rows(naming values: [SelectionValue], in segments: [Segment]) -> [Int] {
    segments.flatMap { rows(naming: values, in: $0) }
  }

  /// The rows that `value` names among those that the element of the row at
  /// `index` makes.
  private func rows(
    naming value: SelectionValue, inElementOfRow index: Int, of segment: Segment
  ) -> [Int] {
    segment.source.rowsOfElement(at: index - segment.start)
      .map { $0 + segment.start }
      .filter { tag(at: $0, in: segment).flatMap(policy.value(from:)) == value }
  }

  /// The rows that each of `values` names in `segment`.
  ///
  /// The element ID and the place a tag was last seen are tried first, at a
  /// constant cost for each value. Only a value that neither finds costs a
  /// pass over the rows, once for a value that no row has. That pass calls row
  /// closures and realizes nothing: a tag that only a realized row can show is
  /// found once its row has been realized.
  private func rows(naming values: [SelectionValue], in segment: Segment) -> [Int] {
    let source = segment.source
    var found: [Int] = []
    var missing: Set<SelectionValue> = []
    let lastSeen = segment.readsRowTags ? source.rowValueIndex(of: SelectionValue.self) : nil
    for value in values {
      let candidates = [
        source.elementIndex(forSelectionTag: SelectionTag(value: value)), lastSeen?.rows[value],
      ].compactMap { $0.map { $0 + segment.start } }
      let rows = candidates.lazy.filter(segment.indices.contains)
        .map { self.rows(naming: value, inElementOfRow: $0, of: segment) }
        .first { !$0.isEmpty }
      if let rows {
        found += rows
      } else if segment.readsRowTags, lastSeen?.absentValues.contains(value) != true {
        missing.insert(value)
      }
    }
    guard !missing.isEmpty, source.rowTagDeclaration.isReadableFromValue else { return found }
    for index in segment.indices {
      guard let value = tag(at: index, in: segment).flatMap(policy.value(from:)),
        missing.remove(value) != nil
      else { continue }
      found += rows(naming: value, inElementOfRow: index, of: segment)
      if missing.isEmpty { break }
    }
    lastSeen?.absentValues.formUnion(missing)
    return found
  }
}
