@_spi(Testing) import SwiftTUIPrimitives

extension LayoutEngine {
  package func placedNode(
    from resolved: ResolvedNode,
    bounds: CellRect,
    measured: MeasuredNode,
    children: [PlacedNode],
    viewportContext: LazyStackViewportContext? = nil
  ) -> PlacedNode {
    let contentBounds = resolvedContentBounds(
      for: resolved,
      bounds: bounds,
      measured: measured,
      children: children
    )

    var node = PlacedNode(
      viewNodeID: resolved.viewNodeID,
      identity: resolved.identity,
      resolvedMetadata: .init(
        resolved: resolved,
        semanticRole: semanticRole(for: resolved)
      ),
      bounds: bounds,
      contentBounds: contentBounds,
      children: children
    )
    node.lazyChildScrollEstimates = lazyChildScrollEstimates(
      for: resolved,
      bounds: bounds,
      measured: measured,
      placedChildren: children
    )
    node.lazyStackAllocationSnapshot = measured.containerAllocationSnapshot?.lazyStack
    if node.lazyStackAllocationSnapshot != nil
      || measured.containerAllocationSnapshot?.hostedCollection?.measuredWindow != nil
    {
      var metadata = node.placementMetadata
      metadata.indexedContainerPlacementViewport = viewportContext
      node.placementMetadata = metadata
    }
    node.hostedCollectionTableColumnWidths =
      measured.containerAllocationSnapshot?
      .hostedCollection?.tableColumnWidths
    node.scrollViewportRect = scrollViewportRect(for: resolved, bounds: bounds)
    if let appearance = resolved.drawMetadata.scrollIndicatorAppearance,
      let content = children.first
    {
      // Publish the same content extent and viewport used by scroll layout.
      // Including the outer inset or indicator track in the viewport would
      // make wheel, key, and pointer clamping stop before the final cells.
      // Scroll layout clamps to its measured primary content. Decorative
      // overflow is painted and clipped, but does not enlarge that extent.
      node.contentBounds = content.bounds
      if let viewport = content.placementMetadata.parentScrollViewportRect {
        node.scrollViewportRect = viewport
      } else {
        let innerBounds = appearance.insetBounds(bounds)
        let insets = resolvedScrollIndicatorInsets(
          viewportRect: innerBounds, contentBounds: content.contentBoundsForParent,
          axes: resolved.drawMetadata.scrollIndicatorAxes ?? [],
          reservesSpace: appearance.reservesSpace)
        node.scrollViewportRect = .init(
          origin: innerBounds.origin,
          size: .init(
            width: max(0, innerBounds.size.width - insets.trailing),
            height: max(0, innerBounds.size.height - insets.bottom)))
      }
    }
    if case .list(let payload) = resolved.drawPayload,
      resolved.semanticMetadata.hostedCollectionContainer?.kind == .list
    {
      node.hostedListVisibleLayout = hostedListVisibleLayout(
        for: resolved,
        measured: measured,
        payload: payload,
        in: bounds
      )
    }
    if case .table(let payload) = resolved.drawPayload,
      resolved.semanticMetadata.hostedCollectionContainer?.kind == .table
    {
      node.hostedTableVisibleLayout = hostedTableVisibleLayout(
        measured: measured,
        payload: payload,
        in: bounds
      )
    }
    if let clip = node.hostedListVisibleLayout?.bodyClip ?? node.hostedTableVisibleLayout?.bodyClip
    {
      for index in node.children.indices {
        node.children[index].clipBounds =
          node.children[index].clipBounds.map {
            $0.intersection(clip) ?? .init(origin: clip.origin, size: .zero)
          } ?? clip
      }
    }
    // Chaining uses the measured body extent and its usable window. Fixed
    // chrome occupies viewport cells but does not scroll with the rows.
    if let navigation = node.hostedListVisibleLayout?.scrollMetadata?.navigation
      ?? node.hostedTableVisibleLayout?.scrollMetadata?.navigation
    {
      let viewportHeight = (node.scrollViewportRect ?? bounds).size.height
      let fixedHeight = max(0, viewportHeight - navigation.visibleLines.count)
      node.contentBounds.size.height = SaturatingConversion.adding(
        navigation.geometry.displayLineCount, fixedHeight)
    }
    return node
  }

  /// The rect scroll routing should treat as a collection's viewport: the rows
  /// it actually draws, not its full bounds. See
  /// ``PlacedNode/scrollViewportRect``.
  private func scrollViewportRect(
    for resolved: ResolvedNode,
    bounds: CellRect
  ) -> CellRect? {
    switch resolved.drawPayload {
    case .list(let payload):
      return payload.style.viewportBackedListContentBounds(for: payload, in: bounds)
    case .table(let payload):
      return CollectionVisibleLayout.viewportBackedTableContentBounds(for: payload, in: bounds)
    case .none, .text, .textFigure, .richText, .image, .shape, .rule, .canvas, .foreignSurface:
      return nil
    }
  }

  /// Estimated frames for a lazy container's never-placed children. A
  /// `scrollTo` aimed at an out-of-window lazy row has no placed frame, but
  /// the allocation snapshot already computed the exact offset placement
  /// would assign — publish it so the scroll command can target it and let
  /// materialization catch up once the viewport arrives.
  private func lazyChildScrollEstimates(
    for resolved: ResolvedNode,
    bounds: CellRect,
    measured: MeasuredNode,
    placedChildren: [PlacedNode]
  ) -> [LazyChildScrollEstimate]? {
    guard
      case .lazyStack = resolved.layoutBehavior,
      let snapshot = measured.containerAllocationSnapshot?.lazyStack,
      snapshot.childIdentities.count == snapshot.childMainOffsets.count,
      !snapshot.childIdentities.isEmpty
    else {
      return nil
    }

    let placedIdentities = Set(placedChildren.map(\.identity))
    let crossLength = max(
      0, SaturatingConversion.adding(snapshot.crossLeading, snapshot.crossTrailing))
    var estimates: [LazyChildScrollEstimate] = []
    estimates.reserveCapacity(max(0, snapshot.childIdentities.count - placedChildren.count))
    for (index, identity) in snapshot.childIdentities.enumerated()
    where !placedIdentities.contains(identity) {
      if snapshot.exactElementIndices.contains(index),
        snapshot.fragments?.contains(where: { $0.elementIndex == index }) != true
      {
        continue
      }
      let rect: CellRect =
        switch snapshot.axis {
        case .vertical:
          CellRect(
            origin: CellPoint(
              x: bounds.origin.x,
              y: SaturatingConversion.adding(bounds.origin.y, snapshot.childMainOffsets[index])
            ),
            size: CellSize(width: crossLength, height: snapshot.childMainLengths[index])
          )
        case .horizontal:
          CellRect(
            origin: CellPoint(
              x: SaturatingConversion.adding(bounds.origin.x, snapshot.childMainOffsets[index]),
              y: bounds.origin.y
            ),
            size: CellSize(width: snapshot.childMainLengths[index], height: crossLength)
          )
        }
      estimates.append(LazyChildScrollEstimate(identity: identity, rect: rect))
      estimates[estimates.count - 1].isEstimated = !snapshot.exactElementIndices.contains(index)
    }
    return estimates.isEmpty ? nil : estimates
  }

  package func combinedContentBounds(
    parentBounds: CellRect,
    children: [PlacedNode]
  ) -> CellRect {
    children.reduce(parentBounds) { partial, child in
      union(partial, child.contentBoundsForParent)
    }
  }

  package func union(
    _ lhs: CellRect,
    _ rhs: CellRect
  ) -> CellRect {
    let minX = min(lhs.origin.x, rhs.origin.x)
    let minY = min(lhs.origin.y, rhs.origin.y)
    let maxX = max(lhs.maxX, rhs.maxX)
    let maxY = max(lhs.maxY, rhs.maxY)

    return CellRect(
      origin: .init(x: minX, y: minY),
      size: .init(
        width: SaturatingConversion.subtracting(maxX, minX),
        height: SaturatingConversion.subtracting(maxY, minY))
    )
  }

  /// The cells a hosted collection's rows known to be taller than one cell add
  /// to its content at one line for each row. Without them the extent that the
  /// collection's own scroll route publishes ended before the last rows.
  private func knownTallRowExtraCells(in measured: MeasuredNode) -> Int {
    (measured.containerAllocationSnapshot?.hostedCollection?.tallRowHeights ?? [:])
      .reduce(0) { partial, entry in
        SaturatingConversion.adding(
          partial, max(0, SaturatingConversion.subtracting(entry.value, 1)))
      }
  }

  package func resolvedContentBounds(
    for resolved: ResolvedNode,
    bounds: CellRect,
    measured: MeasuredNode,
    children: [PlacedNode]
  ) -> CellRect {
    let childContentBounds = combinedContentBounds(
      parentBounds: bounds,
      children: children
    )

    switch resolved.drawPayload {
    case .image:
      return childContentBounds
    case .list(let payload):
      var contentSize = payload.style.listContentSize(for: payload)
      contentSize.height = SaturatingConversion.adding(
        contentSize.height, knownTallRowExtraCells(in: measured))
      if payload.isViewportBacked, payload.style.showsRowSeparators,
        let edges = measured.containerAllocationSnapshot?.hostedCollection?.hiddenRowSeparatorEdges
      {
        contentSize.height -= payload.separatorCount(
          hiddenByRows: hiddenRowSeparators(from: edges, rowCount: payload.itemCount))
      }
      return union(
        childContentBounds,
        CellRect(origin: bounds.origin, size: contentSize)
      )
    case .table(let payload):
      var contentSize = tableContentSize(for: payload)
      contentSize.height = SaturatingConversion.adding(
        contentSize.height, knownTallRowExtraCells(in: measured))
      if payload.isViewportBacked,
        let edges = measured.containerAllocationSnapshot?.hostedCollection?.hiddenRowSeparatorEdges,
        !edges.isEmpty
      {
        contentSize.height -= hiddenRowSeparators(from: edges, rowCount: payload.rowCount).count
      }
      return union(
        childContentBounds,
        CellRect(origin: bounds.origin, size: contentSize)
      )
    case .none, .text, .textFigure, .richText, .shape, .rule, .canvas, .foreignSurface:
      break
    }

    switch resolved.layoutBehavior {
    case .offset(let x, let y):
      if let child = children.first {
        return translated(
          child.contentBoundsForParent,
          by: .init(x: SaturatingConversion.negated(x), y: SaturatingConversion.negated(y))
        )
      }
      return bounds
    case .position:
      // `.position` reserves the full proposed bounds for its
      // absolute placement area.  The content bounds are simply
      // the wrapper's bounds — the child sits somewhere inside
      // that area, but scroll views and parents should see the
      // entire reserved region.
      return bounds
    case .lazyStack(let axis, _, _, _):
      guard
        let snapshot = measured.containerAllocationSnapshot?.lazyStack,
        snapshot.contentMainLength > 0
      else {
        return union(childContentBounds, bounds)
      }

      let contentSize: CellSize =
        switch axis {
        case .vertical:
          .init(
            width: SaturatingConversion.adding(snapshot.crossLeading, snapshot.crossTrailing),
            height: snapshot.contentMainLength
          )
        case .horizontal:
          .init(
            width: snapshot.contentMainLength,
            height: SaturatingConversion.adding(snapshot.crossLeading, snapshot.crossTrailing)
          )
        }
      let contentBounds = CellRect(origin: bounds.origin, size: contentSize)
      return union(childContentBounds, contentBounds)
    case .intrinsic, .stack, .overlay, .padding, .safeAreaIgnoring, .safeAreaInset, .border, .frame,
      .flexibleFrame, .decoration, .viewThatFits, .custom:
      return childContentBounds
    }
  }

  package func semanticRole(for resolved: ResolvedNode) -> SemanticRole {
    if resolved.semanticMetadata.scrollRole != nil {
      return .scroll
    }
    if resolved.participatesInTopLevelFocus
      || resolved.semanticMetadata.participatesInPointerHitTesting
    {
      return .control
    }
    switch resolved.layoutBehavior {
    case .stack, .lazyStack, .overlay, .padding, .safeAreaIgnoring, .safeAreaInset, .border,
      .frame, .offset, .position, .flexibleFrame, .decoration, .viewThatFits, .custom:
      return .container
    case .intrinsic:
      return .generic
    }
  }

  /// Translates a placed subtree by `delta`.
  ///
  /// Iterative post-order rebuild: reached from the frame tail through
  /// `reusedPlacement`'s viewport-translation leg, over deep scroll content,
  /// on the worker's small Dispatch stack. Each frame translates its own node's
  /// geometry immediately and keeps the untranslated children as placeholders;
  /// completed children are written back into the parent frame's value-typed
  /// `children[index]` one at a time, so the tree is rebuilt bottom-up without
  /// call-stack frames. Coordinates saturate at `Int.min` and `Int.max`.
  package func translatedPlacement(
    _ node: PlacedNode,
    by delta: CellPoint
  ) -> PlacedNode {
    // The saturating move never declines a node.
    rebuiltPlacement(node) { translatedNodeItself($0, by: delta, exactly: false) }!
  }

  /// `translatedPlacement(_:by:)`, or `nil` when a node's bounds or content
  /// bounds hold saturated geometry (an origin or far edge at `Int.min` or
  /// `Int.max`) or would overflow when moved. Saturating sums do not commute
  /// with a later move, so the retained viewport-translation leg places such a
  /// subtree afresh instead of translating it (STUI-1333).
  package func exactlyTranslatedPlacement(
    _ node: PlacedNode,
    by delta: CellPoint
  ) -> PlacedNode? {
    rebuiltPlacement(node) { translatedNodeItself($0, by: delta, exactly: true) }
  }

  /// The iterative rebuild behind both translations: `translate` moves one
  /// node's own geometry, and a `nil` from it abandons the rebuild.
  private func rebuiltPlacement(
    _ node: PlacedNode,
    translatingEach translate: (PlacedNode) -> PlacedNode?
  ) -> PlacedNode? {
    struct Frame {
      var node: PlacedNode
      var nextChildIndex: Int
    }

    guard let root = translate(node) else {
      return nil
    }
    var stack: [Frame] = [Frame(node: root, nextChildIndex: 0)]
    while true {
      let index = stack.count - 1
      if stack[index].nextChildIndex < stack[index].node.children.count {
        let child = stack[index].node.children[stack[index].nextChildIndex]
        guard let translatedChild = translate(child) else {
          return nil
        }
        stack.append(Frame(node: translatedChild, nextChildIndex: 0))
        continue
      }

      let finished = stack.removeLast().node
      guard let parentIndex = stack.indices.last else {
        return finished
      }
      stack[parentIndex].node.children[stack[parentIndex].nextChildIndex] = finished
      stack[parentIndex].nextChildIndex += 1
    }
  }

  /// Translates one node's own geometry, leaving `children` untouched for the
  /// caller to replace as each is rebuilt. `exactly` declines (`nil`) a node
  /// whose bounds or content bounds cannot move exactly.
  private func translatedNodeItself(
    _ node: PlacedNode,
    by delta: CellPoint,
    exactly: Bool
  ) -> PlacedNode? {
    var translatedNode = node
    if exactly {
      guard let bounds = exactlyTranslated(node.bounds, by: delta),
        let contentBounds = exactlyTranslated(node.contentBounds, by: delta)
      else {
        return nil
      }
      translatedNode.bounds = bounds
      translatedNode.contentBounds = contentBounds
    } else {
      translatedNode.bounds = translated(node.bounds, by: delta)
      translatedNode.contentBounds = translated(node.contentBounds, by: delta)
    }
    translatedNode.clipBounds = node.clipBounds.map { translated($0, by: delta) }
    var metadata = node.placementMetadata
    metadata.scrollViewportRect = metadata.scrollViewportRect.map { translated($0, by: delta) }
    metadata.parentScrollViewportRect = metadata.parentScrollViewportRect.map {
      translated($0, by: delta)
    }
    metadata.hostedListVisibleLayout = metadata.hostedListVisibleLayout?.translated(by: delta)
    metadata.hostedTableVisibleLayout = metadata.hostedTableVisibleLayout?.translated(by: delta)
    translatedNode.placementMetadata = metadata
    translatedNode.lazyChildScrollEstimates = node.lazyChildScrollEstimates.map { estimates in
      estimates.map { estimate in
        var translatedEstimate = LazyChildScrollEstimate(
          identity: estimate.identity,
          rect: translated(estimate.rect, by: delta)
        )
        translatedEstimate.isEstimated = estimate.isEstimated
        return translatedEstimate
      }
    }
    return translatedNode
  }

  private func translated(
    _ rect: CellRect,
    by delta: CellPoint
  ) -> CellRect {
    CellRect(
      origin: .init(
        x: SaturatingConversion.adding(rect.origin.x, delta.x),
        y: SaturatingConversion.adding(rect.origin.y, delta.y)
      ),
      size: rect.size
    )
  }

  /// `rect` moved by `delta`, or `nil` when `rect` holds saturated geometry
  /// (an origin or far edge at `Int.min` or `Int.max`) or the move overflows.
  private func exactlyTranslated(
    _ rect: CellRect,
    by delta: CellPoint
  ) -> CellRect? {
    for edge in [rect.origin.x, rect.origin.y, rect.maxX, rect.maxY]
    where edge == .min || edge == .max {
      return nil
    }
    let (x, xOverflow) = rect.origin.x.addingReportingOverflow(delta.x)
    let (y, yOverflow) = rect.origin.y.addingReportingOverflow(delta.y)
    guard !xOverflow, !yOverflow else {
      return nil
    }
    return CellRect(origin: .init(x: x, y: y), size: rect.size)
  }
}
