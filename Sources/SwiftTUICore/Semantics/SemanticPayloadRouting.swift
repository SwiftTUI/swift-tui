@_spi(Testing) import SwiftTUIPrimitives

extension SemanticExtractor {
  func appendPayloadSemantics(
    for node: PlacedNode,
    scopePath: [Identity],
    sectionIdentity: Identity?,
    modalFocusScopePath: [Identity]?,
    clippedTo clipRect: CellRect?,
    sealingParentOnChain: Bool,
    allowsPointerHitTesting: Bool,
    interactionRegions: inout [InteractionRegion],
    focusRegions: inout [FocusRegion],
    nextHitTestOrder: inout Int
  ) {
    switch node.drawPayload {
    case .textFigure:
      break
    case .richText(let payload):
      appendRichTextSemantics(
        for: node,
        payload: payload,
        scopePath: scopePath,
        sectionIdentity: sectionIdentity,
        modalFocusScopePath: modalFocusScopePath,
        clippedTo: clipRect,
        sealingParentOnChain: sealingParentOnChain,
        allowsPointerHitTesting: allowsPointerHitTesting,
        interactionRegions: &interactionRegions,
        focusRegions: &focusRegions,
        nextHitTestOrder: &nextHitTestOrder
      )
    case .list(let payload):
      appendListSemantics(
        for: node,
        payload: payload,
        scopePath: scopePath,
        sectionIdentity: sectionIdentity,
        modalFocusScopePath: modalFocusScopePath,
        clippedTo: clipRect,
        sealingParentOnChain: sealingParentOnChain,
        allowsPointerHitTesting: allowsPointerHitTesting,
        interactionRegions: &interactionRegions,
        focusRegions: &focusRegions,
        nextHitTestOrder: &nextHitTestOrder
      )
    case .table(let payload):
      appendTableSemantics(
        for: node,
        payload: payload,
        clippedTo: clipRect,
        allowsPointerHitTesting: allowsPointerHitTesting,
        interactionRegions: &interactionRegions,
        nextHitTestOrder: &nextHitTestOrder
      )
    case .none, .rule, .shape, .text, .image, .canvas, .foreignSurface:
      break
    }
  }

  func appendScrollIndicatorSemantics(
    for node: PlacedNode,
    scopePath: [Identity],
    sectionIdentity: Identity?,
    modalFocusScopePath: [Identity]?,
    clippedTo clipRect: CellRect?,
    allowsPointerHitTesting: Bool,
    interactionRegions: inout [InteractionRegion],
    focusRegions: inout [FocusRegion],
    nextHitTestOrder: inout Int
  ) {
    guard let axes = node.drawMetadata.scrollIndicatorAxes else {
      return
    }

    for axis in [ScrollIndicatorAxis.vertical, .horizontal] {
      guard
        let metrics = resolvedScrollIndicatorMetrics(
          viewportRect: node.drawMetadata.scrollIndicatorAppearance?.insetBounds(node.bounds)
            ?? node.bounds,
          contentBounds: node.contentBounds,
          axes: axes,
          axis: axis,
          reservesSpace: node.drawMetadata.scrollIndicatorAppearance?.reservesSpace ?? true,
          contentViewportRect: node.drawMetadata.scrollIndicatorAppearance != nil
            ? node.scrollViewportRect : nil
        ),
        let clippedRect = clippedRect(for: metrics.rect, clippedTo: clipRect)
      else {
        continue
      }

      let identity: Identity
      switch axis {
      case .vertical:
        identity = verticalScrollIndicatorIdentity(for: node.identity)
      case .horizontal:
        identity = horizontalScrollIndicatorIdentity(for: node.identity)
      }

      if allowsPointerHitTesting {
        interactionRegions.append(
          InteractionRegion(
            identity: identity,
            rect: clippedRect,
            route: primaryRoute(for: identity, ownerNodeID: node.viewNodeID),
            hitTestOrder: nextHitTestOrder,
            captureOnPress: true
          )
        )
        nextHitTestOrder += 1
      }
      focusRegions.append(
        FocusRegion(
          identity: identity,
          rect: clippedRect,
          focusInteractions: .edit,
          scopePath: scopePath,
          sectionIdentity: sectionIdentity,
          modalFocusScopePath: modalFocusScopePath,
          ownerNodeID: node.viewNodeID,
          ownerIdentity: node.identity
        )
      )
    }
  }

  private func appendListSemantics(
    for node: PlacedNode,
    payload: ListPayload,
    scopePath: [Identity],
    sectionIdentity: Identity?,
    modalFocusScopePath: [Identity]?,
    clippedTo clipRect: CellRect?,
    sealingParentOnChain: Bool,
    allowsPointerHitTesting: Bool,
    interactionRegions: inout [InteractionRegion],
    focusRegions: inout [FocusRegion],
    nextHitTestOrder: inout Int
  ) {
    // The placed product when there is one, so semantics rects land on the
    // same cells draw painted and placement positioned.
    let layout =
      node.hostedListVisibleLayout
      ?? payload.style.visibleListLayout(
        for: payload,
        in: node.bounds
      )
    let hostsCommittedRows = node.semanticMetadata.hostedCollectionContainer?.kind == .list

    for line in layout.lines {
      guard let rowIndex = line.rowIndex else {
        continue
      }

      let hostedRow =
        hostsCommittedRows
        ? node.children.first { child in
          child.semanticMetadata.hostedCollectionItem?.role == .listRow(rowIndex: rowIndex)
        }
        : nil
      if hostsCommittedRows,
        hostedRow?.semanticMetadata.hostedCollectionItem?.isSelectable != true
      {
        continue
      }

      let lineRect =
        if let hostedRow {
          CellRect(
            origin: .init(
              x: layout.contentBounds.origin.x,
              y: hostedRow.bounds.origin.y
            ),
            size: .init(
              width: layout.contentBounds.size.width,
              height: max(1, hostedRow.bounds.size.height)
            )
          )
        } else {
          CellRect(
            origin: .init(
              x: layout.contentBounds.origin.x,
              y: SaturatingConversion.adding(layout.contentBounds.origin.y, line.yOffset)
            ),
            size: .init(
              width: layout.contentBounds.size.width,
              height: max(1, line.height)
            )
          )
        }
      guard let clippedRect = clippedRect(for: lineRect, clippedTo: clipRect) else {
        continue
      }

      let identity = listRowIdentity(
        for: node.identity,
        rowIndex: rowIndex,
        rowIdentity: hostedRow?.identity
      )
      if allowsPointerHitTesting {
        interactionRegions.append(
          InteractionRegion(
            identity: identity,
            rect: clippedRect,
            route: primaryRoute(for: identity, ownerNodeID: node.viewNodeID),
            hitTestOrder: nextHitTestOrder,
            captureOnPress: node.semanticMetadata.captureOnPress
          )
        )
        nextHitTestOrder += 1
      }
      if !sealingParentOnChain {
        focusRegions.append(
          FocusRegion(
            identity: identity,
            rect: clippedRect,
            focusInteractions: .activate,
            scopePath: scopePath,
            sectionIdentity: sectionIdentity ?? node.identity,
            modalFocusScopePath: modalFocusScopePath,
            ownerNodeID: node.viewNodeID,
            ownerIdentity: node.identity,
            collectionFocusTarget: hostedRow.map {
              CollectionFocusTarget(itemIdentity: $0.identity, rowIndex: rowIndex)
            },
            compositeTraversalOwner: .init(nodeID: node.viewNodeID, identity: node.identity)
          )
        )
        focusRegions[focusRegions.count - 1].isCollectionEntry =
          rowIndex == payload.selectedRowIndex
      }
    }
  }

  private func appendTableSemantics(
    for node: PlacedNode,
    payload: TablePayload,
    clippedTo clipRect: CellRect?,
    allowsPointerHitTesting: Bool,
    interactionRegions: inout [InteractionRegion],
    nextHitTestOrder: inout Int
  ) {
    guard allowsPointerHitTesting else {
      return
    }
    // The placed product when there is one, so semantics rects land on the
    // same cells draw painted and placement positioned.
    let layout =
      node.hostedTableVisibleLayout
      ?? CollectionVisibleLayout.visibleTableLayout(
        for: payload,
        in: node.bounds,
        columnWidths: node.hostedCollectionTableColumnWidths
      )
    let hostsCommittedRows = node.semanticMetadata.hostedCollectionContainer?.kind == .table

    for line in layout.lines {
      guard line.role == .row, let rowIndex = line.rowIndex else {
        continue
      }

      let hostedRow =
        hostsCommittedRows
        ? node.children.first { child in
          child.semanticMetadata.hostedCollectionItem?.role == .tableRow(rowIndex: rowIndex)
        }
        : nil
      if hostsCommittedRows {
        guard hostedRow?.semanticMetadata.hostedCollectionItem?.isSelectable == true else {
          continue
        }
      } else {
        guard payload.rows.indices.contains(rowIndex), payload.rows[rowIndex].tag != nil else {
          continue
        }
      }

      let lineRect =
        if let hostedRow {
          CellRect(
            origin: .init(
              x: layout.contentBounds.origin.x,
              y: hostedRow.bounds.origin.y
            ),
            size: .init(
              width: layout.contentBounds.size.width,
              height: max(1, hostedRow.bounds.size.height)
            )
          )
        } else {
          CellRect(
            origin: .init(
              x: layout.contentBounds.origin.x,
              y: SaturatingConversion.adding(layout.contentBounds.origin.y, line.yOffset)
            ),
            size: .init(
              width: layout.contentBounds.size.width,
              height: max(1, line.height)
            )
          )
        }
      guard let clippedRect = clippedRect(for: lineRect, clippedTo: clipRect) else {
        continue
      }

      let identity = tableRowIdentity(
        for: node.identity,
        rowIndex: rowIndex,
        rowIdentity: hostedRow?.identity
      )
      interactionRegions.append(
        InteractionRegion(
          identity: identity,
          rect: clippedRect,
          route: primaryRoute(for: identity, ownerNodeID: node.viewNodeID),
          hitTestOrder: nextHitTestOrder,
          captureOnPress: node.semanticMetadata.captureOnPress
        )
      )
      nextHitTestOrder += 1
    }
  }

  private func appendRichTextSemantics(
    for node: PlacedNode,
    payload: RichTextPayload,
    scopePath: [Identity],
    sectionIdentity: Identity?,
    modalFocusScopePath: [Identity]?,
    clippedTo clipRect: CellRect?,
    sealingParentOnChain: Bool,
    allowsPointerHitTesting: Bool,
    interactionRegions: inout [InteractionRegion],
    focusRegions: inout [FocusRegion],
    nextHitTestOrder: inout Int
  ) {
    guard node.bounds.size.width > 0, node.bounds.size.height > 0, payload.linkCount > 0 else {
      return
    }

    let layout = layoutRichText(
      for: payload,
      options: .init(
        width: node.bounds.size.width,
        lineLimit: node.layoutMetadata.lineLimit,
        truncationMode: node.layoutMetadata.textTruncationMode ?? .tail,
        wrappingStrategy: node.layoutMetadata.textWrappingStrategy ?? .wordBoundary
      )
    )
    var focusRegionIndices: [Identity: Int] = [:]

    for (lineIndex, line) in layout.lines.prefix(node.bounds.size.height).enumerated() {
      var fragmentIdentity: Identity?
      var fragmentStartX: Int?
      var fragmentWidth = 0
      var x = 0

      func flushFragment() {
        guard
          let fragmentIdentity,
          let fragmentStartX,
          fragmentWidth > 0
        else {
          return
        }

        let rect = CellRect(
          origin: .init(
            x: node.bounds.origin.x + fragmentStartX,
            y: node.bounds.origin.y + lineIndex
          ),
          size: .init(width: fragmentWidth, height: 1)
        )
        guard let clippedRect = clippedRect(for: rect, clippedTo: clipRect) else {
          return
        }

        if allowsPointerHitTesting {
          interactionRegions.append(
            InteractionRegion(
              identity: fragmentIdentity,
              rect: clippedRect,
              route: primaryRoute(for: fragmentIdentity, ownerNodeID: node.viewNodeID),
              hitTestOrder: nextHitTestOrder,
              captureOnPress: node.semanticMetadata.captureOnPress
            )
          )
          nextHitTestOrder += 1
        }

        // Focus regions from descendants are suppressed when an ancestor seals
        // focus. Pointer hit-testing stays active because sealing is a keyboard
        // traversal rule, not a mouse interaction rule.
        guard !sealingParentOnChain else {
          return
        }

        if let existingIndex = focusRegionIndices[fragmentIdentity] {
          focusRegions[existingIndex].rect = union(
            focusRegions[existingIndex].rect,
            clippedRect
          )
        } else {
          focusRegionIndices[fragmentIdentity] = focusRegions.count
          focusRegions.append(
            FocusRegion(
              identity: fragmentIdentity,
              rect: clippedRect,
              focusInteractions: .activate,
              scopePath: scopePath,
              sectionIdentity: sectionIdentity,
              modalFocusScopePath: modalFocusScopePath,
              ownerNodeID: node.viewNodeID,
              ownerIdentity: node.identity
            )
          )
        }
      }

      for cluster in line.clusters {
        let clusterWidth = max(1, cluster.cellWidth)
        let clusterIdentity = cluster.runIndex.flatMap { runIndex -> Identity? in
          guard payload.runs.indices.contains(runIndex),
            let identifier = payload.runs[runIndex].linkIdentifier
          else {
            return nil
          }
          return inlineLinkIdentity(
            parent: node.identity,
            identifier: identifier
          )
        }

        if clusterIdentity != fragmentIdentity {
          flushFragment()
          fragmentIdentity = clusterIdentity
          fragmentStartX = clusterIdentity == nil ? nil : x
          fragmentWidth = clusterIdentity == nil ? 0 : clusterWidth
        } else if clusterIdentity != nil {
          fragmentWidth += clusterWidth
        }

        x += clusterWidth
      }

      flushFragment()
    }
  }

  private func clippedRect(
    for rect: CellRect,
    clippedTo clipRect: CellRect?
  ) -> CellRect? {
    if rect.isEmpty {
      return nil
    }
    guard let clipRect else {
      return rect
    }
    return rect.intersection(clipRect)
  }

  private func union(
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
}
