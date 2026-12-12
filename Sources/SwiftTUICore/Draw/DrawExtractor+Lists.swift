extension DrawExtractor {
  func listCommands(
    for payload: ListPayload,
    in bounds: CellRect,
    hostsCommittedItems: Bool = false,
    placedLayout: ListVisibleLayout? = nil,
    effectiveOpacity: Double = 1
  ) -> [DrawCommand] {
    // The ancestor opacity cascade applies at emission: line styles are baked
    // into the (possibly placed) layout product with the payload's own chrome
    // factor already folded in, so the inherited factor multiplies on top.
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
    // The placed product when there is one — that is what keeps a tall row's
    // marker and separators on the same cells as its content. The recompute
    // stays for payload-only callers, whose rows are all one cell tall.
    let layout =
      placedLayout
      ?? payload.style.visibleListLayout(
        for: payload,
        in: bounds
      )
    let contentBounds = layout.contentBounds
    guard contentBounds.size.width > 0, contentBounds.size.height > 0 else {
      return listChromeCommands(
        for: payload, in: bounds, layout: layout, effectiveOpacity: effectiveOpacity)
    }

    var commands = listChromeCommands(
      for: payload, in: bounds, layout: layout, effectiveOpacity: effectiveOpacity)
    let lines = layout.lines

    for line in lines {
      var lineBounds = CellRect(
        origin: .init(
          x: contentBounds.origin.x,
          y: SaturatingConversion.adding(contentBounds.origin.y, line.yOffset)),
        size: .init(width: contentBounds.size.width, height: max(1, line.height))
      )
      if let clip = layout.bodyClip, line.itemIndex != nil || line.rowIndex != nil {
        guard let visible = lineBounds.intersection(clip) else { continue }
        lineBounds = visible
      }

      switch line.kind {
      case .text(let content, let style):
        if !hostsCommittedItems || line.itemIndex == nil {
          commands.append(
            .text(
              bounds: lineBounds,
              content: content,
              style: fadedText(style),
              lineLimit: 1,
              truncationMode: line.truncationMode,
              wrappingStrategy: .wordBoundary
            )
          )
        }
      case .row(let marker, let markerStyle, let text, let textStyle, let backgroundStyle):
        if let backgroundStyle {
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

        let markerWidth = layoutText(for: marker, width: nil).size.width
        let markerBounds = CellRect(
          origin: lineBounds.origin,
          size: .init(
            width: min(lineBounds.size.width, markerWidth), height: lineBounds.size.height)
        )
        let textBounds = CellRect(
          origin: .init(
            x: SaturatingConversion.adding(lineBounds.origin.x, markerBounds.size.width),
            y: lineBounds.origin.y),
          size: .init(width: max(0, lineBounds.size.width - markerBounds.size.width), height: 1)
        )

        if markerBounds.size.width > 0 {
          commands.append(
            .text(
              bounds: markerBounds,
              content: marker,
              style: fadedText(markerStyle),
              lineLimit: 1,
              truncationMode: .tail,
              wrappingStrategy: .wordBoundary
            )
          )
        }
        if textBounds.size.width > 0, !hostsCommittedItems {
          commands.append(
            .text(
              bounds: textBounds,
              content: text,
              style: fadedText(textStyle),
              lineLimit: 1,
              truncationMode: line.truncationMode,
              wrappingStrategy: .wordBoundary
            )
          )
        }
      case .separator(let style):
        commands.append(
          .rule(
            bounds: lineBounds,
            style: fadedShape(style),
            strokeStyle: .init(borderSet: .single),
            stackAxis: nil
          )
        )
      }
    }

    return commands
  }

  private func listChromeCommands(
    for payload: ListPayload,
    in bounds: CellRect,
    layout: ListVisibleLayout,
    effectiveOpacity: Double
  ) -> [DrawCommand] {
    guard let container = payload.style.container else {
      return []
    }

    func fadedShape(_ style: AnyShapeStyle) -> AnyShapeStyle {
      effectiveOpacity == 1 ? style : style.opacity(effectiveOpacity)
    }

    let chromeBounds = payload.style.listChromeBounds(for: layout, in: bounds)
    return chromeBounds.flatMap { sectionBounds in
      [
        .fill(
          bounds: sectionBounds,
          geometry: container.geometry,
          insetAmount: container.insetAmount,
          style: fadedShape(payload.backgroundStyle ?? .semantic(.fill)),
          mode: container.fillMode
        ),
        .stroke(
          bounds: sectionBounds,
          geometry: container.geometry,
          insetAmount: container.insetAmount,
          style: fadedShape(payload.borderStyle ?? .semantic(.separator)),
          strokeStyle: container.strokeStyle,
          strokeBorder: container.strokeBorder,
          backgroundStyle: nil
        ),
      ]
    }
  }

  func scrollIndicatorCommands(
    bounds: CellRect,
    drawMetadata: DrawMetadata,
    children: [PlacedNode],
    effectiveOpacity: Double = 1
  ) -> [DrawCommand] {
    guard let axes = drawMetadata.scrollIndicatorAxes,
      let content = children.first
    else {
      return []
    }

    let appearance = drawMetadata.scrollIndicatorAppearance
    let viewportBounds = appearance?.insetBounds(bounds) ?? bounds
    let offsetX = max(
      0, SaturatingConversion.subtracting(viewportBounds.origin.x, content.bounds.origin.x))
    let offsetY = max(
      0, SaturatingConversion.subtracting(viewportBounds.origin.y, content.bounds.origin.y))
    var commands: [DrawCommand] = []
    if let metrics = resolvedScrollIndicatorMetrics(
      viewportRect: viewportBounds,
      contentBounds: content.bounds,
      axes: axes,
      axis: .vertical,
      reservesSpace: appearance?.reservesSpace ?? true,
      contentViewportRect: content.placementMetadata.parentScrollViewportRect
    ) {
      commands.append(
        contentsOf: verticalScrollIndicatorCommands(
          metrics: metrics,
          offset: offsetY,
          glyph: appearance?.verticalGlyph ?? "▐",
          style: scrollIndicatorStyle(
            for: .vertical, drawMetadata: drawMetadata, effectiveOpacity: effectiveOpacity)
        )
      )
    }
    if let metrics = resolvedScrollIndicatorMetrics(
      viewportRect: viewportBounds,
      contentBounds: content.bounds,
      axes: axes,
      axis: .horizontal,
      reservesSpace: appearance?.reservesSpace ?? true,
      contentViewportRect: content.placementMetadata.parentScrollViewportRect
    ) {
      commands.append(
        contentsOf: horizontalScrollIndicatorCommands(
          metrics: metrics,
          offset: offsetX,
          glyph: appearance?.horizontalGlyph ?? "▂",
          style: scrollIndicatorStyle(
            for: .horizontal, drawMetadata: drawMetadata, effectiveOpacity: effectiveOpacity)
        )
      )
    }
    return commands
  }

  private func scrollIndicatorStyle(
    for axis: ScrollIndicatorAxis,
    drawMetadata: DrawMetadata,
    effectiveOpacity: Double
  ) -> TextStyle {
    let indicatorAxis: AxisSet = axis == .vertical ? .vertical : .horizontal
    let foregroundStyle =
      drawMetadata.focusedScrollIndicatorAxes?.contains(indicatorAxis) == true
      ? (drawMetadata.scrollIndicatorAppearance?.focusedForegroundStyle
        ?? drawMetadata.scrollIndicatorForegroundStyle ?? .semantic(.tint))
      : (drawMetadata.scrollIndicatorAppearance?.foregroundStyle ?? .semantic(.muted))
    // The cascade product; equals `drawMetadata.opacity` with no faded
    // ancestor.
    return .init(foregroundStyle: foregroundStyle, opacity: effectiveOpacity)
  }

  private func verticalScrollIndicatorCommands(
    metrics: ScrollIndicatorMetrics,
    offset: Int,
    glyph: String,
    style: TextStyle
  ) -> [DrawCommand] {
    let bounds = metrics.rect

    guard bounds.size.width > 0, bounds.size.height > 0 else {
      return []
    }

    guard let thumbRange = metrics.thumbRange(for: offset) else {
      return []
    }

    let x = bounds.maxX - 1
    return thumbRange.flatMap { y in
      singleCellIndicatorCommand(x: x, y: y, glyph: glyph, style: style)
    }
  }

  private func horizontalScrollIndicatorCommands(
    metrics: ScrollIndicatorMetrics,
    offset: Int,
    glyph: String,
    style: TextStyle
  ) -> [DrawCommand] {
    let bounds = metrics.rect
    let trackWidth = bounds.size.width
    guard trackWidth > 0, bounds.size.height > 0 else {
      return []
    }

    guard let thumbRange = metrics.thumbRange(for: offset) else {
      return []
    }

    let y = bounds.maxY - 1
    return thumbRange.flatMap { x in
      singleCellIndicatorCommand(x: x, y: y, glyph: glyph, style: style)
    }
  }

  private func singleCellIndicatorCommand(
    x: Int,
    y: Int,
    glyph: String,
    style: TextStyle
  ) -> [DrawCommand] {
    guard !glyph.isEmpty else {
      return []
    }

    return [
      .text(
        bounds: .init(origin: .init(x: x, y: y), size: .init(width: 1, height: 1)),
        content: glyph,
        style: style,
        lineLimit: 1,
        truncationMode: .tail,
        wrappingStrategy: .wordBoundary
      )
    ]
  }

}
