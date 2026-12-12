@_spi(Testing) import SwiftTUIPrimitives

extension LayoutEngine {
  func placementRequests(
    for resolved: ResolvedNode,
    measured: MeasuredNode,
    in bounds: CellRect,
    viewportContext: LazyStackViewportContext?,
    passContext: LayoutPassContext?
  ) -> [PlacementRequest] {
    if let boundary = resolved.layoutRealizedContent {
      return layoutRealizedPlacementRequests(
        boundary,
        measured: measured,
        in: bounds,
        passContext: passContext
      )
    }

    switch resolved.layoutBehavior {
    case .intrinsic:
      if let hostedCollection = resolved.semanticMetadata.hostedCollectionContainer {
        switch hostedCollection.kind {
        case .list:
          if case .list(let payload) = resolved.drawPayload {
            return hostedListPlacementRequests(
              for: resolved,
              measured: measured,
              payload: payload,
              in: bounds,
              passContext: passContext
            )
          }
        case .table:
          if case .table(let payload) = resolved.drawPayload {
            return hostedTablePlacementRequests(
              for: resolved,
              measured: measured,
              payload: payload,
              in: bounds,
              passContext: passContext
            )
          }
        }
      }
      let childCount = min(resolved.children.count, measured.childMeasurements.count)
      if resolved.children.count != measured.childMeasurements.count {
        passContext?.recordPlacementChildMismatch(
          identity: resolved.identity,
          behavior: "intrinsic",
          childCount: resolved.children.count,
          measurementCount: measured.childMeasurements.count
        )
      }
      return (0..<childCount).map { index in
        let childMeasurement = measured.childMeasurements[index]
        return PlacementRequest(
          resolved: resolved.children[index],
          measured: childMeasurement,
          bounds: CellRect(origin: bounds.origin, size: childMeasurement.measuredSize)
        )
      }
    case .overlay(let alignment):
      let childCount = min(resolved.children.count, measured.childMeasurements.count)
      if resolved.children.count != measured.childMeasurements.count {
        passContext?.recordPlacementChildMismatch(
          identity: resolved.identity, behavior: "overlay",
          childCount: resolved.children.count, measurementCount: measured.childMeasurements.count)
      }
      let alignmentMetrics = overlayAlignmentMetrics(
        for: resolved.children,
        childMeasurements: measured.childMeasurements,
        alignment: alignment,
        passContext: passContext
      )
      return (0..<childCount).map { index in
        let childMeasurement = measured.childMeasurements[index]
        let childDimensions = viewDimensions(
          for: resolved.children[index],
          measured: childMeasurement,
          passContext: passContext
        )
        return PlacementRequest(
          resolved: resolved.children[index],
          measured: childMeasurement,
          bounds: CellRect(
            origin: CellPoint(
              x: SaturatingConversion.adding(
                bounds.origin.x,
                alignmentMetrics.horizontal.offset(of: childDimensions, on: alignment.horizontal)),
              y: SaturatingConversion.adding(
                bounds.origin.y,
                alignmentMetrics.vertical.offset(of: childDimensions, on: alignment.vertical))
            ),
            size: childMeasurement.measuredSize
          )
        )
      }
    case .stack(
      axis: .vertical, let spacing, let horizontalAlignment,
      verticalAlignment: _
    ):
      return stackPlacementRequests(
        for: resolved,
        measured: measured,
        in: bounds,
        axis: .vertical,
        spacing: spacing,
        horizontalAlignment: horizontalAlignment,
        verticalAlignment: .center,
        passContext: passContext
      )
    case .stack(
      axis: .horizontal, let spacing,
      horizontalAlignment: _, let verticalAlignment
    ):
      return stackPlacementRequests(
        for: resolved,
        measured: measured,
        in: bounds,
        axis: .horizontal,
        spacing: spacing,
        horizontalAlignment: .center,
        verticalAlignment: verticalAlignment,
        passContext: passContext
      )
    case .lazyStack(
      axis: .vertical, let spacing, let horizontalAlignment,
      verticalAlignment: _
    ):
      return lazyStackPlacementRequests(
        for: resolved,
        measured: measured,
        in: bounds,
        axis: .vertical,
        spacing: spacing,
        horizontalAlignment: horizontalAlignment,
        verticalAlignment: .center,
        viewportContext: viewportContext,
        passContext: passContext
      )
    case .lazyStack(
      axis: .horizontal, let spacing,
      horizontalAlignment: _, let verticalAlignment
    ):
      return lazyStackPlacementRequests(
        for: resolved,
        measured: measured,
        in: bounds,
        axis: .horizontal,
        spacing: spacing,
        horizontalAlignment: .center,
        verticalAlignment: verticalAlignment,
        viewportContext: viewportContext,
        passContext: passContext
      )
    case .padding(let insets):
      guard let childMeasurement = measured.childMeasurements.first,
        let child = resolved.children.first
      else {
        if resolved.children.isEmpty != measured.childMeasurements.isEmpty {
          passContext?.recordPlacementChildMismatch(
            identity: resolved.identity,
            behavior: "padding",
            childCount: resolved.children.count,
            measurementCount: measured.childMeasurements.count
          )
        }
        return []
      }

      return [
        .init(
          resolved: child,
          measured: childMeasurement,
          bounds: CellRect(
            origin: CellPoint(
              x: SaturatingConversion.adding(bounds.origin.x, insets.leading),
              y: SaturatingConversion.adding(bounds.origin.y, insets.top)
            ),
            size: CellSize(
              width: max(0, SaturatingConversion.subtracting(bounds.size.width, insets.horizontal)),
              height: max(0, SaturatingConversion.subtracting(bounds.size.height, insets.vertical))
            )
          )
        )
      ]
    case .safeAreaIgnoring(let insets, _):
      guard let childMeasurement = measured.childMeasurements.first,
        let child = resolved.children.first
      else {
        if resolved.children.isEmpty != measured.childMeasurements.isEmpty {
          passContext?.recordPlacementChildMismatch(
            identity: resolved.identity,
            behavior: "safeAreaIgnoring",
            childCount: resolved.children.count,
            measurementCount: measured.childMeasurements.count
          )
        }
        return []
      }

      return [
        .init(
          resolved: child,
          measured: childMeasurement,
          bounds: CellRect(
            origin: CellPoint(
              x: SaturatingConversion.subtracting(bounds.origin.x, insets.leading),
              y: SaturatingConversion.subtracting(bounds.origin.y, insets.top)
            ),
            size: CellSize(
              width: SaturatingConversion.adding(bounds.size.width, insets.horizontal),
              height: SaturatingConversion.adding(bounds.size.height, insets.vertical)
            )
          )
        )
      ]
    case .safeAreaInset(let edge, let alignment, let spacing, let safeArea):
      return safeAreaInsetPlacementRequests(
        for: resolved,
        measured: measured,
        in: bounds,
        edge: edge,
        alignment: alignment,
        spacing: spacing,
        safeArea: safeArea,
        passContext: passContext
      )
    case .border(let set, let placement, _, _, _, _, let sides):
      guard let childMeasurement = measured.childMeasurements.first,
        let child = resolved.children.first
      else {
        if resolved.children.isEmpty != measured.childMeasurements.isEmpty {
          passContext?.recordPlacementChildMismatch(
            identity: resolved.identity,
            behavior: "border",
            childCount: resolved.children.count,
            measurementCount: measured.childMeasurements.count
          )
        }
        return []
      }

      if placement == .inset, bounds.size.width > 0, bounds.size.height > 0,
        childMeasurement.measuredSize.width > 0, childMeasurement.measuredSize.height > 0
      {
        let occupied = borderEdgeCells(set: set, sides: sides)
        if occupied.horizontal >= bounds.size.width || occupied.vertical >= bounds.size.height {
          passContext?.recordRuntimeIssue(
            .init(
              severity: .warning,
              code: .Layout.insetBorderOccludesContent,
              message: "The inset border leaves no interior cells for its content. "
                + "Add padding or use placement: .outset to keep the content visible.",
              identity: resolved.identity, source: "border"))
        }
      }
      let insets = borderLayoutInsets(
        set: set,
        placement: placement,
        sides: sides
      )
      return [
        .init(
          resolved: child,
          measured: childMeasurement,
          bounds: CellRect(
            origin: CellPoint(
              x: SaturatingConversion.adding(bounds.origin.x, insets.leading),
              y: SaturatingConversion.adding(bounds.origin.y, insets.top)
            ),
            size: CellSize(
              width: max(0, SaturatingConversion.subtracting(bounds.size.width, insets.horizontal)),
              height: max(0, SaturatingConversion.subtracting(bounds.size.height, insets.vertical))
            )
          )
        )
      ]
    case .frame(_, _, let alignment), .flexibleFrame(_, _, _, _, _, _, let alignment):
      guard let childMeasurement = measured.childMeasurements.first,
        let child = resolved.children.first
      else {
        if resolved.children.isEmpty != measured.childMeasurements.isEmpty {
          passContext?.recordPlacementChildMismatch(
            identity: resolved.identity,
            behavior: "frame",
            childCount: resolved.children.count,
            measurementCount: measured.childMeasurements.count
          )
        }
        return []
      }

      let childOrigin =
        if resolved.kind == .view(.hostedTableCell),
          childMeasurement.measuredSize.width > bounds.size.width
        {
          bounds.origin
        } else {
          simpleAlignedOrigin(
            for: child,
            measured: childMeasurement,
            in: bounds,
            alignment: alignment,
            passContext: passContext
          )
            ?? alignedOrigin(
              for: viewDimensions(
                for: child, measured: childMeasurement, passContext: passContext),
              in: bounds,
              alignment: alignment
            )
        }
      let childSize =
        if resolved.kind == .view(.hostedTableCell) {
          CellSize(width: bounds.size.width, height: childMeasurement.measuredSize.height)
        } else {
          childMeasurement.measuredSize
        }
      return [
        .init(
          resolved: child,
          measured: childMeasurement,
          bounds: CellRect(origin: childOrigin, size: childSize)
        )
      ]
    case .offset(let x, let y):
      guard let childMeasurement = measured.childMeasurements.first,
        let child = resolved.children.first
      else {
        if resolved.children.isEmpty != measured.childMeasurements.isEmpty {
          passContext?.recordPlacementChildMismatch(
            identity: resolved.identity,
            behavior: "offset",
            childCount: resolved.children.count,
            measurementCount: measured.childMeasurements.count
          )
        }
        return []
      }

      return [
        .init(
          resolved: child,
          measured: childMeasurement,
          bounds: CellRect(
            origin: .init(
              x: SaturatingConversion.adding(bounds.origin.x, x),
              y: SaturatingConversion.adding(bounds.origin.y, y)
            ),
            size: childMeasurement.measuredSize
          )
        )
      ]
    case .position(let x, let y):
      guard let childMeasurement = measured.childMeasurements.first,
        let child = resolved.children.first
      else {
        if resolved.children.isEmpty != measured.childMeasurements.isEmpty {
          passContext?.recordPlacementChildMismatch(
            identity: resolved.identity,
            behavior: "position",
            childCount: resolved.children.count,
            measurementCount: measured.childMeasurements.count
          )
        }
        return []
      }
      let childSize = childMeasurement.measuredSize
      return [
        .init(
          resolved: child,
          measured: childMeasurement,
          bounds: CellRect(
            origin: .init(
              x: SaturatingConversion.adding(
                bounds.origin.x, Self.positionedOffset(centre: x, length: childSize.width)),
              y: SaturatingConversion.adding(
                bounds.origin.y, Self.positionedOffset(centre: y, length: childSize.height))
            ),
            size: childSize
          )
        )
      ]
    case .decoration(let primaryIndex, let alignment):
      return decorationPlacementRequests(
        for: resolved,
        measured: measured,
        in: bounds,
        primaryIndex: primaryIndex,
        alignment: alignment,
        passContext: passContext
      )
    case .viewThatFits:
      guard
        let selectedIndex = measured.containerAllocationSnapshot?.selectedChildIndex,
        measured.childMeasurements.indices.contains(selectedIndex),
        resolved.children.indices.contains(selectedIndex)
      else {
        // A recorded selection that indexes outside either list is a
        // resolve/measure divergence — the chosen child silently vanishes.
        // No selection at all (empty ViewThatFits) is legitimate.
        if let selectedIndex = measured.containerAllocationSnapshot?.selectedChildIndex,
          !measured.childMeasurements.indices.contains(selectedIndex)
            || !resolved.children.indices.contains(selectedIndex)
        {
          passContext?.recordPlacementChildMismatch(
            identity: resolved.identity,
            behavior: "viewThatFits(selected: \(selectedIndex))",
            childCount: resolved.children.count,
            measurementCount: measured.childMeasurements.count
          )
        }
        return []
      }

      let childMeasurement = measured.childMeasurements[selectedIndex]
      return [
        .init(
          resolved: resolved.children[selectedIndex],
          measured: childMeasurement,
          bounds: CellRect(origin: bounds.origin, size: childMeasurement.measuredSize)
        )
      ]
    case .custom:
      return []
    }
  }

  private func hostedListPlacementRequests(
    for resolved: ResolvedNode,
    measured: MeasuredNode,
    payload: ListPayload,
    in bounds: CellRect,
    passContext: LayoutPassContext?
  ) -> [PlacementRequest] {
    let indexedSource = resolved.indexedChildSource
    let sourceIndices = measured.containerAllocationSnapshot?.hostedCollection?.sourceIndices ?? []
    let childCount =
      indexedSource == nil
      ? min(resolved.children.count, measured.childMeasurements.count)
      : min(sourceIndices.count, measured.childMeasurements.count)
    if indexedSource == nil, resolved.children.count != measured.childMeasurements.count {
      passContext?.recordPlacementChildMismatch(
        identity: resolved.identity,
        behavior: "hostedList",
        childCount: resolved.children.count,
        measurementCount: measured.childMeasurements.count
      )
    }

    // The measured product, translated — not a fresh derivation. Recomputing
    // here is the fallback for a parent that stretched the collection past the
    // size it was measured at, where the measured line set no longer covers
    // the bounds.
    let layout = hostedListVisibleLayout(
      for: resolved,
      measured: measured,
      payload: payload,
      in: bounds
    )
    var requests: [PlacementRequest] = []
    var placedItemIndices: Set<Int> = []
    for line in layout.lines {
      guard let itemIndex = line.itemIndex,
        placedItemIndices.insert(itemIndex).inserted
      else {
        continue
      }

      let measurementIndex: Int
      let child: ResolvedNode
      if let indexedSource {
        guard let index = sourceIndices.firstIndex(of: itemIndex), index < childCount else {
          continue
        }
        measurementIndex = index
        child = indexedSource.child(at: itemIndex)
      } else {
        guard itemIndex < childCount else {
          continue
        }
        measurementIndex = itemIndex
        child = resolved.children[itemIndex]
      }
      let childMeasurement = measured.childMeasurements[measurementIndex]
      let markerWidth = line.rowIndex == nil || !payload.showsSelectionMarker ? 0 : 2
      let origin = CellPoint(
        x: SaturatingConversion.adding(layout.contentBounds.origin.x, markerWidth),
        y: SaturatingConversion.adding(layout.contentBounds.origin.y, line.yOffset)
      )
      let childBounds = CellRect(origin: origin, size: childMeasurement.measuredSize)
      if childBounds.origin.y < bounds.maxY, childBounds.maxY > bounds.origin.y {
        requests.append(
          PlacementRequest(
            resolved: child,
            measured: childMeasurement,
            bounds: childBounds
          )
        )
      }
    }
    return requests
  }

  private func hostedTablePlacementRequests(
    for resolved: ResolvedNode,
    measured: MeasuredNode,
    payload: TablePayload,
    in bounds: CellRect,
    passContext: LayoutPassContext?
  ) -> [PlacementRequest] {
    let indexedSource = resolved.indexedChildSource
    let sourceIndices = measured.containerAllocationSnapshot?.hostedCollection?.sourceIndices ?? []
    let childCount =
      indexedSource == nil
      ? min(resolved.children.count, measured.childMeasurements.count)
      : min(sourceIndices.count, measured.childMeasurements.count)
    if indexedSource == nil, resolved.children.count != measured.childMeasurements.count {
      passContext?.recordPlacementChildMismatch(
        identity: resolved.identity,
        behavior: "hostedTable",
        childCount: resolved.children.count,
        measurementCount: measured.childMeasurements.count
      )
    }

    // The measured product, translated — not a fresh derivation. Recomputing
    // here is the fallback for a parent that stretched the collection past the
    // size it was measured at, where the measured line set no longer covers
    // the bounds.
    let layout = hostedTableVisibleLayout(
      measured: measured,
      payload: payload,
      in: bounds
    )
    let leftWidth = layoutText(
      for: payload.style.borderGlyphs.left,
      width: nil
    ).size.width
    var requests: [PlacementRequest] = []
    for line in layout.lines {
      guard line.role == .row,
        let rowIndex = line.rowIndex
      else {
        continue
      }
      let measurementIndex: Int
      let child: ResolvedNode
      if let indexedSource {
        guard let index = sourceIndices.firstIndex(of: rowIndex), index < childCount else {
          continue
        }
        measurementIndex = index
        child = indexedSource.child(at: rowIndex)
      } else {
        guard rowIndex < childCount else {
          continue
        }
        measurementIndex = rowIndex
        child = resolved.children[rowIndex]
      }
      let childMeasurement = measured.childMeasurements[measurementIndex]
      let childBounds = CellRect(
        origin: .init(
          x: SaturatingConversion.sum([layout.contentBounds.origin.x, leftWidth, 1]),
          y: SaturatingConversion.adding(layout.contentBounds.origin.y, line.yOffset)
        ),
        size: childMeasurement.measuredSize
      )
      if childBounds.origin.y < bounds.maxY, childBounds.maxY > bounds.origin.y {
        requests.append(
          PlacementRequest(
            resolved: child,
            measured: childMeasurement,
            bounds: childBounds
          )
        )
      }
    }
    return requests
  }

  /// The visible layout to place a hosted List against: the measured product
  /// translated into `bounds`, or a fresh derivation when no measured product
  /// covers these bounds (a payload-only caller, or a parent that stretched
  /// the collection past its measured size).
  func hostedListVisibleLayout(
    for resolved: ResolvedNode,
    measured: MeasuredNode,
    payload: ListPayload,
    in bounds: CellRect
  ) -> ListVisibleLayout {
    guard
      let stored = measured.containerAllocationSnapshot?.hostedCollection?.listLayout,
      stored.contentBounds.size.height
        >= listVisibleLayoutHeightRequirement(
          for: payload,
          in: bounds
        )
    else {
      let allocation = measured.containerAllocationSnapshot
      return payload.style.visibleListLayout(
        for: payload,
        in: bounds,
        rowHeights: allocation?.hostedCollection?.tallRowHeights,
        hiddenSeparators: hiddenRowSeparators(
          from: allocation?.hostedCollection?.hiddenRowSeparatorEdges ?? [:],
          rowCount: payload.itemCount),
        itemSizes: resolved.indexedChildSource == nil ? allocation?.childSizes ?? [] : [],
        rowWindow: allocation?.hostedCollection?.measuredWindow
      )
    }
    return stored.translated(by: bounds.origin)
  }

  private func listVisibleLayoutHeightRequirement(
    for payload: ListPayload,
    in bounds: CellRect
  ) -> Int {
    payload.style.listContentHeight(in: bounds)
  }

  /// The visible layout to place a hosted Table against, on the same terms as
  /// ``hostedListVisibleLayout(for:measured:payload:in:)``.
  ///
  /// Compare the inset area with the measured product. Line widths are baked
  /// from column widths, so a parent stretching either axis invalidates it.
  func hostedTableVisibleLayout(
    measured: MeasuredNode,
    payload: TablePayload,
    in bounds: CellRect
  ) -> TableVisibleLayout {
    guard
      let stored = measured.containerAllocationSnapshot?.hostedCollection?.tableLayout,
      stored.contentBounds.size
        == CollectionVisibleLayout.tableInsetBounds(for: payload, in: bounds).size
    else {
      let hosted = measured.containerAllocationSnapshot?.hostedCollection
      return CollectionVisibleLayout.visibleTableLayout(
        for: payload,
        in: bounds,
        columnWidths: hosted?.tableColumnWidths,
        rowHeights: hosted?.tallRowHeights,
        hiddenSeparators: hiddenRowSeparators(
          from: hosted?.hiddenRowSeparatorEdges ?? [:], rowCount: payload.rowCount)
      )
    }
    return stored.translated(by: bounds.origin)
  }
}

extension LayoutEngine {
  /// The origin offset of a child of `length` cells whose centre is
  /// positioned at `centre` (`.position(x:y:)`). An odd length's exact centre
  /// is half a cell past `length / 2`, so its origin would be half a cell in;
  /// the one centring rule (`alignedOffset`) moves a child that starts half a
  /// cell into a gap toward the leading or top edge and keeps the truncation
  /// toward zero otherwise, as `centredOffset(length:in:)` does in a span of
  /// `2 * centre` cells.
  package static func positionedOffset(centre: Int, length: Int) -> Int {
    let offset = SaturatingConversion.subtracting(centre, length / 2)
    return offset - (length % 2 != 0 && offset > 0 ? 1 : 0)
  }
}
