/// Sizing policies for content that is authored during resolve but realized
/// only after layout has concrete geometry.
package enum LayoutDependentContentSizingPolicy: Equatable, Sendable {
  case fillsProposal(unspecifiedIdeal: CellSize)

  package func measuredSize(for proposal: ProposedSize) -> CellSize {
    switch self {
    case .fillsProposal(let unspecifiedIdeal):
      return CellSize(
        width: measuredDimension(proposal.width, ideal: unspecifiedIdeal.width),
        height: measuredDimension(proposal.height, ideal: unspecifiedIdeal.height)
      )
    }
  }

  private func measuredDimension(
    _ dimension: ProposedDimension,
    ideal: Int
  ) -> Int {
    switch dimension {
    case .finite(let value):
      return max(0, value)
    case .unspecified, .infinity:
      return max(0, ideal)
    }
  }
}

/// The geometry available when layout realizes a layout-realized content boundary.
package struct LayoutRealizationContext: Equatable, Sendable {
  package var boundaryIdentity: Identity
  package var proposal: ProposedSize
  package var bounds: CellRect
  package var safeAreaInsets: EdgeInsets
  package var cellPixelMetrics: CellPixelMetrics
  package var pointerInputCapabilities: PointerInputCapabilities
  package var placedFrameTable: PlacedFrameTable

  package init(
    boundaryIdentity: Identity,
    proposal: ProposedSize,
    bounds: CellRect,
    safeAreaInsets: EdgeInsets,
    cellPixelMetrics: CellPixelMetrics,
    pointerInputCapabilities: PointerInputCapabilities,
    placedFrameTable: PlacedFrameTable = .init()
  ) {
    self.boundaryIdentity = boundaryIdentity
    self.proposal = proposal
    self.bounds = bounds
    self.safeAreaInsets = safeAreaInsets
    self.cellPixelMetrics = cellPixelMetrics
    self.pointerInputCapabilities = pointerInputCapabilities
    self.placedFrameTable = placedFrameTable
  }
}

package struct LayoutDependentContentSignature: Equatable, Sendable {
  package var boundaryIdentity: Identity
  package var proposal: ProposedSize
  package var bounds: CellRect
  package var safeAreaInsets: EdgeInsets
  package var cellPixelMetrics: CellPixelMetrics
  package var pointerInputCapabilities: PointerInputCapabilities
  package var placedFrameTable: PlacedFrameTable

  package init(_ context: LayoutRealizationContext) {
    boundaryIdentity = context.boundaryIdentity
    proposal = context.proposal
    bounds = context.bounds
    safeAreaInsets = context.safeAreaInsets
    cellPixelMetrics = context.cellPixelMetrics
    pointerInputCapabilities = context.pointerInputCapabilities
    placedFrameTable = context.placedFrameTable
  }
}

package struct LayoutDependentContentRealization: Sendable {
  package var signature: LayoutDependentContentSignature
  package var children: [ResolvedNode]

  package init(
    signature: LayoutDependentContentSignature,
    children: [ResolvedNode]
  ) {
    self.signature = signature
    self.children = children
  }
}

@MainActor
package protocol LayoutDependentContentRealizer: AnyObject, Sendable {
  func realize(in context: LayoutRealizationContext) -> [ResolvedNode]
}

/// A layout-callable handle that realizes authored content once concrete
/// geometry is known.
package final class LayoutDependentContentHandle: Sendable {
  private let realizer: any LayoutDependentContentRealizer

  package init(
    _ realizer: any LayoutDependentContentRealizer
  ) {
    self.realizer = realizer
  }

  package func realize(
    in context: LayoutRealizationContext
  ) -> [ResolvedNode] {
    withCheckedMainActorAccess("LayoutDependentContentHandle.realize(in:)") {
      realizer.realize(in: context)
    }
  }
}

package struct LayoutRealizedContentBoundary: Sendable {
  package var identity: Identity
  package var sizingPolicy: LayoutDependentContentSizingPolicy
  package var safeAreaInsets: EdgeInsets
  package var cellPixelMetrics: CellPixelMetrics
  package var pointerInputCapabilities: PointerInputCapabilities
  package var debugName: String
  package var handle: LayoutDependentContentHandle

  package init(
    identity: Identity,
    sizingPolicy: LayoutDependentContentSizingPolicy,
    safeAreaInsets: EdgeInsets,
    cellPixelMetrics: CellPixelMetrics,
    pointerInputCapabilities: PointerInputCapabilities,
    debugName: String,
    handle: LayoutDependentContentHandle
  ) {
    self.identity = identity
    self.sizingPolicy = sizingPolicy
    self.safeAreaInsets = safeAreaInsets
    self.cellPixelMetrics = cellPixelMetrics
    self.pointerInputCapabilities = pointerInputCapabilities
    self.debugName = debugName
    self.handle = handle
  }

  package var equivalenceSignature: String {
    "\(identity.path)#\(debugName)#\(sizingPolicy)"
  }
}

extension ResolvedNode {
  package func applyingLayoutDependentRealizations(
    _ realizations: [Identity: [ResolvedNode]]
  ) -> ResolvedNode {
    rewritingLayoutRealizations(using: realizations, forWorker: false) ?? self
  }

  package func layoutRealizationWorkerSnapshot(
    using realizations: [Identity: [ResolvedNode]]
  ) -> ResolvedNode? {
    rewritingLayoutRealizations(using: realizations, forWorker: true)
  }

  /// Descend into the selected children, then rebuild only changed paths.
  /// An outer reader's result can still contain the previous children of an
  /// inner reader that realized later in the same layout pass.
  private func rewritingLayoutRealizations(
    using realizations: [Identity: [ResolvedNode]], forWorker: Bool
  ) -> ResolvedNode? {
    // The summary also counts indexed worker children. Zero rules out a
    // rewrite, but a positive count still requires checking ordinary children.
    guard customLayoutFallbackSummary.layoutRealizedContentCount > 0 else { return nil }

    struct Frame {
      var children: [ResolvedNode]
      var nextIndex = 0
      var changed = false
      var workerBoundary = false
      var keys: Set<ObjectIdentifier> = []
    }

    func start(_ node: ResolvedNode) -> Frame {
      guard node.layoutRealizedContent != nil else { return Frame(children: node.children) }
      let realized = realizations[node.identity] ?? []
      if forWorker {
        // A worker can replace only a single-child boundary. Still inspect
        // the existing children of other boundaries for nested snapshots.
        guard realized.count == 1 else { return Frame(children: node.children) }
        return Frame(children: realized, changed: true, workerBoundary: true)
      }
      return Frame(
        children: realized, changed: true,
        keys: Self.preferenceKeys(of: node.children).union(Self.preferenceKeys(of: realized)))
    }

    func finish(_ node: ResolvedNode, _ frame: inout Frame) -> ResolvedNode {
      var copy = node
      if frame.workerBoundary, let boundary = node.layoutRealizedContent {
        // For a snapshot the replacement's keys are those of its final
        // children, after any nested boundaries have been rewritten.
        frame.keys = Self.preferenceKeys(of: node.children).union(
          Self.preferenceKeys(of: frame.children))
        copy.layoutRealizedContent = nil
        copy.layoutBehavior = boundary.sizingPolicy.workerSnapshotLayoutBehavior
      }
      copy.replaceChildren(frame.children, refoldingPreferenceKeys: frame.keys)
      return copy
    }

    // Keep the node itself in its parent's array. Only the first changed
    // child of each parent needs to copy that array.
    var parents: [Frame] = []
    var frame = start(self)
    while true {
      if frame.nextIndex < frame.children.count {
        let index = frame.nextIndex
        frame.nextIndex += 1
        guard frame.children[index].customLayoutFallbackSummary.layoutRealizedContentCount > 0
        else { continue }
        parents.append(frame)
        frame = start(frame.children[index])
        continue
      }
      guard var parent = parents.popLast() else {
        return frame.changed ? finish(self, &frame) : nil
      }
      if frame.changed {
        let index = parent.nextIndex - 1
        parent.children[index] = finish(parent.children[index], &frame)
        parent.changed = true
        if !parent.workerBoundary { parent.keys.formUnion(frame.keys) }
      }
      frame = parent
    }
  }

  /// Replaces `children` with a frame-tail rewrite of them (a realization or
  /// its worker snapshot) and re-folds only `refoldedKeys`.
  ///
  /// `preferenceValues` is the fold of the children plus this node's own
  /// declarations: a `.preference` modifier's value, or a `TabView`'s
  /// departing-tab archive refresh request. The `children` setter re-derives
  /// every key from the children alone, which drops those declarations
  /// (STUI-1237: the arriving tab's `GeometryReader` cost the departing tab its
  /// archive refresh). For a key no rewritten child carries, before or after,
  /// the fold below is unchanged, so the resolved value stays exact. A key the
  /// rewritten children carry is re-folded from them as before.
  private mutating func replaceChildren(
    _ newChildren: [ResolvedNode],
    refoldingPreferenceKeys refoldedKeys: Set<ObjectIdentifier>
  ) {
    let resolvedPreferences = preferenceValues
    children = newChildren
    preferenceValues = resolvedPreferences.replacingEntries(
      for: refoldedKeys, from: preferenceValues)
  }

  private static func preferenceKeys(of nodes: [ResolvedNode]) -> Set<ObjectIdentifier> {
    nodes.reduce(into: Set<ObjectIdentifier>()) { $0.formUnion($1.preferenceValues.keyIdentifiers) }
  }

}

extension LayoutDependentContentSizingPolicy {
  fileprivate var workerSnapshotLayoutBehavior: LayoutBehavior {
    switch self {
    case .fillsProposal(let unspecifiedIdeal):
      return .flexibleFrame(
        minWidth: nil,
        idealWidth: .finite(unspecifiedIdeal.width),
        maxWidth: .infinity,
        minHeight: nil,
        idealHeight: .finite(unspecifiedIdeal.height),
        maxHeight: .infinity,
        alignment: .topLeading
      )
    }
  }
}
