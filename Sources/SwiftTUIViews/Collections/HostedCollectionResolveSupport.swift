@_spi(Testing) import SwiftTUICore

// Resolve-time steps that `List` and `Table` perform identically. Each
// collection keeps its own orchestration and its own input handlers; only the
// steps with no per-collection variation live here.

/// Whether the row at `index` accepts selection and activation.
///
/// Eligibility is authored row content, not a property of an ID. An indexed
/// collection realizes only the candidate row on demand, never the dataset on
/// each frame; the source owns and caches the detached row's lifetime.
@MainActor
func hostedCollectionRowIsEnabled(
  at index: Int,
  among rows: [HostedCollectionRowSelection],
  indexedSource: (any IndexedChildSource)?
) -> Bool {
  guard rows.indices.contains(index), rows[index].isEnabled else { return false }
  guard let indexedSource else { return true }
  let row = indexedSource.child(at: index)
  return row.environmentSnapshot.style.isEnabled
    && row.semanticMetadata.interactionAvailability.isEnabled
}

extension CollectionSelectionPolicy {
  /// The first row, in dataset order, whose tag the selection contains.
  func firstSelectedIndex(among rows: [HostedCollectionRowSelection]) -> Int? {
    rows.firstIndex { $0.tag.map(contains) == true }
  }

  /// The selected row of a resolved collection.
  ///
  /// An indexed collection locates it through the source's id index: scanning
  /// every row and asking the policy about each tag is O(dataset) on the
  /// resolve path of every frame (register item D18). The eager path keeps the
  /// scan — it has already materialized every row.
  func selectedIndex(
    among rows: [HostedCollectionRowSelection],
    indexedSource: (any IndexedChildSource)?
  ) -> Int? {
    if let indexedSource {
      return selectedIndex(in: indexedSource)
    }
    return firstSelectedIndex(among: rows)
  }

  /// Every selected row of a resolved collection, for multiple selection.
  func selectedIndices(
    among rows: [HostedCollectionRowSelection],
    indexedSource: (any IndexedChildSource)?
  ) -> Set<Int> {
    if let indexedSource {
      return selectedIndices(in: indexedSource)
    }
    return Set(rows.indices.filter { rows[$0].tag.map(contains) == true })
  }

  /// The assistive "activate" action on a row: toggles it under multiple
  /// selection, selects it otherwise, and reports whether membership changed.
  func accessibilityActivation(of tag: SelectionTag) -> AccessibilityActionOutcome {
    let previous = contains(tag)
    _ = isMultiple ? toggle(tag) : select(tag)
    return previous == contains(tag) ? .unchanged : .changed
  }
}
