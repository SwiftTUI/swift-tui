extension PlacedNode {
  /// Preserve the positions of ordinary containers, including those without
  /// handlers. A transient removal overlay never occupies a lifecycle slot.
  package var viewportVisibilitySummary: ViewportVisibilitySummary? {
    guard !isTransient else { return nil }
    var entries: [ViewportVisibilitySummary.Entry] = []
    entries.reserveCapacity(subtreeNodeCount)
    walkPreorder { node, depth in
      guard !node.isTransient else { return .skipChildren }
      entries.append(
        .init(depth: depth, identity: node.identity, lifecycleMetadata: node.lifecycleMetadata)
      )
      return .descend
    }
    return ViewportVisibilitySummary(entries: entries)
  }
}
