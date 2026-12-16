/// Placed identities and lifecycle metadata in preorder, with transient
/// subtrees omitted. Depth preserves child position without making the graph
/// depend on the render tree. Flat storage also bounds the cost of destroying
/// the projection when the lifecycle plan has been computed.
package struct ViewportVisibilitySummary: Sendable {
  package struct Entry: Sendable {
    let depth: Int
    let identity: Identity
    let lifecycleMetadata: LifecycleMetadata

    package init(depth: Int, identity: Identity, lifecycleMetadata: LifecycleMetadata) {
      self.depth = depth
      self.identity = identity
      self.lifecycleMetadata = lifecycleMetadata
    }
  }

  let entries: [Entry]

  package init(entries: [Entry]) {
    self.entries = entries
  }

  /// The resolved and placed trees match by child position until an indexed
  /// source. There, placement alone knows which rows are visible. Consume the
  /// entire placed range, then resume matching at the next sibling.
  func forEachVisibleRow(in resolved: ResolvedNode, _ visit: (Entry) -> Void) {
    var siblings: [ArraySlice<ResolvedNode>] = [[resolved]]
    var indexedDepth: Int?
    for entry in entries {
      if let indexedDepth, entry.depth > indexedDepth {
        visit(entry)
        continue
      }
      indexedDepth = nil
      while siblings.count > entry.depth + 1 { siblings.removeLast() }
      // Extra placed children of an ordinary container have no resolved peer.
      guard entry.depth < siblings.count, let node = siblings[entry.depth].popFirst() else {
        continue
      }
      if node.usesIndexedChildSource {
        indexedDepth = entry.depth
        visit(entry)
      } else {
        siblings.append(node.children[...])
      }
    }
  }
}
