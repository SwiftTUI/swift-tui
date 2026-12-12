@_spi(Testing) import SwiftTUIPrimitives

extension LayoutEngine {
  /// Eager lists use item indices, including headers and footers. Capture their
  /// measured layout just as the indexed path captures its realized row window.
  func measuredHostedListAllocation(
    for resolved: ResolvedNode,
    childSizes: [ChildAllocation],
    measuredSize: CellSize
  ) -> HostedCollectionAllocationSnapshot? {
    guard case .intrinsic = resolved.layoutBehavior,
      resolved.semanticMetadata.hostedCollectionContainer?.kind == .list,
      resolved.indexedChildSource == nil,
      case .list(let payload) = resolved.drawPayload
    else {
      return nil
    }
    return HostedCollectionAllocationSnapshot(
      sourceIndices: Array(childSizes.indices),
      listLayout: payload.style.visibleListLayout(
        for: payload,
        in: CellRect(origin: .zero, size: measuredSize),
        itemSizes: childSizes
      )
    )
  }

  /// The size of a `List` or a `Table`: the space its parent proposes.
  ///
  /// A collection scrolls inside that space and never grows to its rows. It has
  /// no size of its own, so it takes nothing on an axis where the parent
  /// proposes none: inside a scroll view, under `.fixedSize()`, and while a
  /// stack asks for ideal sizes.
  func measuredCollectionSize(for proposal: ProposedSize) -> CellSize {
    func length(_ dimension: ProposedDimension) -> Int {
      switch dimension {
      case .finite(let value): max(0, value)
      case .unspecified, .infinity: 0
      }
    }
    return CellSize(width: length(proposal.width), height: length(proposal.height))
  }
}
