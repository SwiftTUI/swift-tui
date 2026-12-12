extension DrawExtractor {
  func tableCommands(
    for payload: TablePayload,
    in bounds: CellRect,
    hostsCommittedItems: Bool = false,
    columnWidths: [Int]? = nil,
    placedLayout: TableVisibleLayout? = nil,
    effectiveOpacity: Double = 1
  ) -> [DrawCommand] {
    guard bounds.size.width > 0, bounds.size.height > 0 else {
      return []
    }

    // The ancestor opacity cascade applies at emission: segment styles are
    // baked into the (possibly placed) layout product with the payload's own
    // chrome factor already folded in, so the inherited factor multiplies on
    // top.
    func fadedText(_ style: TextStyle) -> TextStyle {
      guard effectiveOpacity != 1 else {
        return style
      }
      var faded = style
      faded.opacity = faded.opacity * effectiveOpacity
      return faded
    }
    func fadedShape(_ style: AnyShapeStyle) -> AnyShapeStyle {
      effectiveOpacity == 1 ? style : style.opacity(effectiveOpacity)
    }

    var commands: [DrawCommand] = []
    if let backgroundStyle = payload.backgroundStyle {
      commands.append(
        .fill(
          bounds: bounds,
          geometry: .rectangle,
          insetAmount: 0,
          style: fadedShape(backgroundStyle),
          mode: .full
        )
      )
    }

    // The placed product when there is one — that is what keeps a tall row's
    // borders on the same cells as its content. The recompute stays for
    // payload-only callers, whose rows are all one cell tall.
    let layout =
      placedLayout
      ?? CollectionVisibleLayout.visibleTableLayout(
        for: payload,
        in: bounds,
        columnWidths: columnWidths
      )
    let contentBounds = layout.contentBounds
    let lines = layout.lines

    for line in lines {
      var lineBounds = CellRect(
        origin: .init(
          x: contentBounds.origin.x,
          y: SaturatingConversion.adding(contentBounds.origin.y, line.yOffset)),
        size: .init(width: contentBounds.size.width, height: max(1, line.height))
      )
      if let clip = layout.bodyClip, line.role == .row {
        guard let visible = lineBounds.intersection(clip) else { continue }
        lineBounds = visible
      }

      if let backgroundStyle = line.backgroundStyle {
        commands.append(
          .fill(
            bounds: lineBounds,
            geometry: .rectangle,
            insetAmount: 0,
            style: fadedShape(backgroundStyle),
            mode: .full
          )
        )
      }

      let segments: [TableDisplaySegment]
      if hostsCommittedItems, line.role == .row, line.segments.count >= 2 {
        // Keep the row's outer border behind committed cell nodes. Column
        // separators are drawn between the hosted cell frames below.
        let borderStyle = TextStyle(
          foregroundStyle: payload.borderStyle ?? payload.style.borderStyle
            ?? .semantic(.separator),
          opacity: payload.opacity
        )
        let widths = layout.widths
        segments = CollectionVisibleLayout.rowSegments(
          cells: widths.map { width in
            .init(content: String(repeating: " ", count: width), style: .init())
          },
          borderStyle: borderStyle,
          glyphs: payload.style.borderGlyphs
        )
      } else {
        segments = line.segments
      }

      // A hosted row taller than one cell needs its outer border on every cell
      // it spans, not just its first — the border is chrome the table owns,
      // and the committed child only paints the interior.
      let cellCount = hostsCommittedItems && line.role == .row ? lineBounds.size.height : 1
      // A table clips its commands to its bounds, and no surface has a row
      // past the raster's per-axis cap, so only rows inside both can be
      // painted. A row measured at an extreme height (STUI-1333) would
      // otherwise emit a border per cell of its `Int.max` extent; every
      // paintable row is emitted as before.
      let paintableTop = max(bounds.origin.y, 0)
      let paintableBottom = max(paintableTop, min(bounds.maxY, Rasterizer.maximumSurfaceExtent))
      let reachableCells = (0..<max(1, cellCount)).clamped(
        to: SaturatingConversion.subtracting(
          paintableTop, lineBounds.origin.y)..<SaturatingConversion.subtracting(
            paintableBottom, lineBounds.origin.y))
      for cellOffset in reachableCells {
        var cursorX = lineBounds.origin.x
        let lineMaxX = lineBounds.maxX

        for segment in segments {
          let segmentWidth = layoutText(for: segment.content, width: nil).size.width
          guard segmentWidth > 0 else {
            continue
          }
          if cursorX >= lineMaxX {
            break
          }

          let visibleWidth = min(segmentWidth, lineMaxX - cursorX)
          guard visibleWidth > 0 else {
            continue
          }

          commands.append(
            .text(
              bounds: .init(
                origin: .init(x: cursorX, y: lineBounds.origin.y + cellOffset),
                size: .init(width: visibleWidth, height: 1)
              ),
              content: segment.content,
              style: fadedText(segment.style),
              lineLimit: 1,
              truncationMode: .tail,
              wrappingStrategy: .wordBoundary
            )
          )
          cursorX += segmentWidth
        }
      }
    }

    return commands
  }
}
