@_spi(Testing) import SwiftTUICore

// Resolve-time steps that `List` and `Table` perform identically. Each
// collection keeps its own orchestration and its own input handlers; only the
// steps with no per-collection variation live here.

extension CollectionSelectionPolicy {
  /// The assistive "activate" action on a row: toggles it under multiple
  /// selection, selects it otherwise, and reports whether membership changed.
  func accessibilityActivation(of tag: SelectionTag) -> AccessibilityActionOutcome {
    let previous = contains(tag)
    _ = isMultiple ? toggle(tag) : select(tag)
    return previous == contains(tag) ? .unchanged : .changed
  }
}
