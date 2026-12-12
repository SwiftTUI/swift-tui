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
  private enum Storage {
    case resolved([HostedCollectionRowSelection])
    case indexed(any CollectionRowSource)
  }

  private let storage: Storage
  private let policy: CollectionSelectionPolicy<SelectionValue>
  /// The windowed rows with their collection's decoration, which decides
  /// whether a row takes input.
  private let hosted: (any IndexedChildSource)?
  /// Whether a row can carry a tag that the selection takes. When it cannot,
  /// the element ID is the value of each row.
  private let readsRowTags: Bool
  let count: Int

  init(
    resolved rows: [HostedCollectionRowSelection],
    policy: CollectionSelectionPolicy<SelectionValue>
  ) {
    storage = .resolved(rows)
    self.policy = policy
    hosted = nil
    readsRowTags = false
    count = rows.count
  }

  init(
    source: any CollectionRowSource,
    policy: CollectionSelectionPolicy<SelectionValue>
  ) {
    self.init(source: source, hosted: nil, policy: policy)
  }

  private init(
    source: any CollectionRowSource,
    hosted: (any IndexedChildSource)?,
    policy: CollectionSelectionPolicy<SelectionValue>
  ) {
    storage = .indexed(source)
    self.policy = policy
    self.hosted = hosted
    let declaration = source.rowTagDeclaration
    readsRowTags =
      policy.isSelectable
      && (declaration.hasErasedView || declaration.valueTypes.contains(where: policy.takesTag(of:)))
    count = source.count
  }

  /// The same rows, realized through the collection's decorated source.
  func hosted(by source: (any IndexedChildSource)?) -> Self {
    guard case .indexed(let base) = storage else { return self }
    return Self(source: base, hosted: source, policy: policy)
  }

  var indices: Range<Int> { 0..<count }

  func identity(at index: Int) -> Identity {
    switch storage {
    case .resolved(let rows): rows[index].identity
    case .indexed(let source): source.elementIdentity(at: index)
    }
  }

  /// The tag that names the row's selection value, or `nil` when the row
  /// cannot be selected: the row's own tag when the selection takes its type,
  /// else the ID of the row's element when the selection takes that type.
  func tag(at index: Int) -> SelectionTag? {
    switch storage {
    case .resolved(let rows):
      return rows[index].tag
    case .indexed(let source):
      guard policy.isSelectable else { return nil }
      if let tag = ownTag(at: index, in: source) { return tag }
      return source.elementSelectionTag(at: index).flatMap { tag in
        policy.value(from: tag) == nil ? nil : tag
      }
    }
  }

  /// The row's own tag, when the selection takes one.
  private func ownTag(at index: Int, in source: any CollectionRowSource) -> SelectionTag? {
    guard readsRowTags else { return nil }
    for tag in source.rowTags(at: index) {
      guard let value = policy.value(from: tag) else { continue }
      source.rowValueIndex(of: SelectionValue.self).record(value, at: index)
      return tag
    }
    return nil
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
    case .indexed(let source):
      let row = (hosted ?? source).child(at: index)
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
    if case .indexed = storage, !readsRowTags {
      // The element ID is the value of each row, and the IDs have one type.
      return count > 0 && tag(at: 0) != nil ? 0 : nil
    }
    return indices.first { tag(at: $0) != nil }
  }

  /// The selected row, or the first one in dataset order when the selection
  /// holds several.
  var selectedIndex: Int? {
    switch storage {
    case .resolved(let rows):
      rows.firstIndex { $0.tag.map(policy.contains) == true }
    case .indexed(let source):
      rows(naming: policy.selectedValues, in: source).min()
    }
  }

  /// Each row whose value the selection holds.
  var selectedIndices: Set<Int> {
    switch storage {
    case .resolved(let rows):
      Set(rows.indices.filter { rows[$0].tag.map(policy.contains) == true })
    case .indexed(let source):
      Set(rows(naming: policy.selectedValues, in: source))
    }
  }

  /// The first row that `value` names.
  func index(of value: SelectionValue) -> Int? {
    switch storage {
    case .resolved(let rows):
      rows.firstIndex { $0.tag.flatMap(policy.value(from:)) == value }
    case .indexed(let source):
      rows(naming: [value], in: source).first
    }
  }

  /// The row that each of `values` names, for the values that name one.
  ///
  /// The element ID and the place a tag was last seen are tried first, at a
  /// constant cost for each value. Only a value that neither finds costs a
  /// pass over the rows, once for a value that no row has. That pass calls row
  /// closures and realizes nothing: a tag that only a realized row can show is
  /// found once its row has been realized.
  private func rows(
    naming values: [SelectionValue],
    in source: any CollectionRowSource
  ) -> [Int] {
    var found: [Int] = []
    var missing: Set<SelectionValue> = []
    let lastSeen = readsRowTags ? source.rowValueIndex(of: SelectionValue.self) : nil
    for value in values {
      let candidates = [
        source.elementIndex(forSelectionTag: SelectionTag(value: value)), lastSeen?.rows[value],
      ]
      if let index = candidates.lazy.compactMap({ $0 }).first(where: {
        indices.contains($0) && tag(at: $0).flatMap(policy.value(from:)) == value
      }) {
        found.append(index)
      } else if let lastSeen, !lastSeen.absentValues.contains(value) {
        missing.insert(value)
      }
    }
    guard !missing.isEmpty, source.rowTagDeclaration.isReadableFromValue else { return found }
    for index in indices {
      guard let value = tag(at: index).flatMap(policy.value(from:)),
        missing.remove(value) != nil
      else { continue }
      found.append(index)
      if missing.isEmpty { break }
    }
    lastSeen?.absentValues.formUnion(missing)
    return found
  }
}
