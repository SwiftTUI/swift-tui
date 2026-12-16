package enum TreeWalkStep {
  case descend
  case skipChildren
  case stop
}

extension DeeplyNestedValueTree {
  /// Visits the root at depth zero, then each subtree in child order. A slice
  /// shares its parent's array, so a wide branch costs just one saved cursor
  /// and a chain of single children needs no saved cursors at all.
  @inlinable
  package func walkPreorder(_ visit: (Self, Int) -> TreeWalkStep) {
    guard case .descend = visit(self, 0) else { return }
    var pending: [(siblings: ArraySlice<Self>, depth: Int)] = []
    var siblings = _treeChildren[...]
    var depth = 1
    while true {
      if siblings.isEmpty {
        guard let next = pending.popLast() else { return }
        (siblings, depth) = next
      }
      let index = siblings.startIndex
      switch visit(siblings[index], depth) {
      case .stop:
        return
      case .skipChildren:
        siblings = siblings.dropFirst()
      case .descend:
        let children = siblings[index]._treeChildren
        siblings = siblings.dropFirst()
        if !children.isEmpty {
          if !siblings.isEmpty { pending.append((siblings, depth)) }
          siblings = children[...]
          depth += 1
        }
      }
    }
  }
}
