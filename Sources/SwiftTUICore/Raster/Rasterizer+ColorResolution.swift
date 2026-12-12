extension Rasterizer {
  /// Shared physical-pixel geometry for the Braille and tile capsule paths.
  static func capsuleCapParameters(
    subpixelWidth: Int, subpixelHeight: Int, metrics: CellPixelMetrics
  ) -> (isHorizontal: Bool, radiusX: Int, radiusY: Int) {
    let cellWidth = max(1, (Int128(subpixelWidth) + 1) / 2)
    let cellHeight = max(1, (Int128(subpixelHeight) + 3) / 4)
    let pixelWidth = cellWidth * Int128(metrics.width)
    let pixelHeight = cellHeight * Int128(metrics.height)
    let capRadius = min(pixelWidth, pixelHeight) / 2
    // Preserve the inclusive-bound clamp used by the Braille renderer.
    return (
      pixelWidth >= pixelHeight,
      Int(clamping: max(0, capRadius / Int128(max(1, metrics.width / 2)) - 1)),
      Int(clamping: max(0, capRadius / Int128(max(1, metrics.height / 4)) - 1))
    )
  }

  internal func shapeContains(
    pointX x: Int,
    pointY y: Int,
    in bounds: CellRect,
    geometry: ShapeGeometry,
    fillMode: ShapeFillMode = .full,
    metrics: CellPixelMetrics = .estimated
  ) -> Bool {
    let targetBounds: CellRect
    switch fillMode {
    case .full:
      targetBounds = bounds
    case .interior(let strokeWidth):
      let insetRect = insetBounds(bounds, by: strokeWidth)
      guard insetRect.size.width > 0, insetRect.size.height > 0 else {
        return false
      }
      targetBounds = insetRect
    }

    switch geometry.resolved(
      in: targetBounds.size,
      trimAspectRatio: RectangleStrokeTrack.snappedAspectRatio(metrics.aspectRatio))
    {
    case .rectangle:
      return x >= targetBounds.origin.x
        && x < targetBounds.maxX
        && y >= targetBounds.origin.y
        && y < targetBounds.maxY
    case .circle, .ellipse, .capsule:
      return curvedShapeContains(
        pointX: x,
        pointY: y,
        in: targetBounds,
        geometry: geometry,
        metrics: metrics
      )
    case .roundedRectangle(let cornerRadius):
      if case .interior = fillMode {
        return x >= targetBounds.origin.x
          && x < targetBounds.maxX
          && y >= targetBounds.origin.y
          && y < targetBounds.maxY
      }
      guard targetBounds.origin.x <= x,
        x < targetBounds.maxX,
        targetBounds.origin.y <= y,
        y < targetBounds.maxY
      else {
        return false
      }
      guard cornerRadius > 0, targetBounds.size.width > 1, targetBounds.size.height > 1 else {
        return true
      }
      let minX = targetBounds.origin.x
      let maxX = targetBounds.maxX - 1
      let minY = targetBounds.origin.y
      let maxY = targetBounds.maxY - 1
      let isCorner =
        (x == minX || x == maxX) && (y == minY || y == maxY)
      return !isCorner
    case .trimmed:
      return false  // Only an empty placed frame leaves a recipe unresolved.
    case .path(let boxed, let rule):
      return pathContainsCell(
        boxed.path,
        rule: rule,
        cellRelX: x - targetBounds.origin.x,
        cellRelY: y - targetBounds.origin.y,
        subpixelWidth: targetBounds.size.width * 2,
        subpixelHeight: targetBounds.size.height * 4)
    }
  }

  /// Tests whether the cell at `(x, y)` is inside a curved shape
  /// (``ShapeGeometry/circle``, ``ShapeGeometry/ellipse``,
  /// ``ShapeGeometry/capsule``) at cell resolution.
  ///
  /// The math mirrors the Braille subpixel renderer in
  /// ``paintBrailleShape(geometry:shapeBounds:colorMode:stroke:environment:cells:clip:backgroundStyle:)``
  /// so that a cell the test reports as "inside" is a cell the Braille
  /// rasterizer would actually paint dots into.
  ///
  /// For each cell, the test projects the cell's visual center into the
  /// canvas subpixel grid (every cell is 2 subpixels wide and 4 tall)
  /// and evaluates the same parametric inequality that `fillCircle`,
  /// `fillEllipse`, and `drawCapsule` use.
  internal func curvedShapeContains(
    pointX x: Int,
    pointY y: Int,
    in bounds: CellRect,
    geometry: ShapeGeometry,
    metrics: CellPixelMetrics
  ) -> Bool {
    guard bounds.size.width > 0, bounds.size.height > 0 else {
      return false
    }
    let cellRelX = x - bounds.origin.x
    let cellRelY = y - bounds.origin.y
    guard cellRelX >= 0, cellRelX < bounds.size.width,
      cellRelY >= 0, cellRelY < bounds.size.height
    else {
      return false
    }

    // Project the cell's visual center onto the subpixel grid used by
    // `paintBrailleShape`.  A cell is 2 subpixels wide and 4 tall, so
    // the center of cell (cx, cy) in subpixel space is
    // (cx*2 + 0.5, cy*4 + 1.5).  We compute `subW`, `subH`, and the
    // per-shape center/radius in Int space to match `paintBrailleShape`
    // exactly (which uses Int floor division), then convert to Double
    // only for the parametric test.  This guarantees the pattern-fill
    // silhouette matches the Braille disc silhouette cell-for-cell.
    let subW = bounds.size.width * 2
    let subH = bounds.size.height * 4
    let px = Double(cellRelX * 2) + 0.5
    let py = Double(cellRelY * 4) + 1.5

    switch geometry {
    case .circle:
      // Share the Braille renderer's pixel-aspect correction. A circle in
      // pixel space is an ellipse when its subpixel samples are not square.
      let radii = Self.subpixelCircleRadii(frameCells: bounds.size, metrics: metrics)
      let rx = Double(max(0, radii.rx - 1))
      let ry = Double(max(0, radii.ry - 1))
      guard rx > 0, ry > 0 else { return false }
      let cxSub = Double((subW - 1) / 2)
      let cySub = Double((subH - 1) / 2)
      let dx = (px - cxSub) / rx
      let dy = (py - cySub) / ry
      return dx * dx + dy * dy <= 1
    case .ellipse:
      // Matches `paintBrailleShape`'s ellipse case.
      let radii = Self.subpixelEllipseRadii(frameCells: bounds.size, metrics: metrics)
      let rx = max(0, radii.rx - 1)
      let ry = max(0, radii.ry - 1)
      guard rx > 0, ry > 0 else { return false }
      let cxSub = Double((subW - 1) / 2)
      let cySub = Double((subH - 1) / 2)
      let dx = (px - cxSub) / Double(rx)
      let dy = (py - cySub) / Double(ry)
      return dx * dx + dy * dy <= 1
    case .capsule:
      let cap = Self.capsuleCapParameters(
        subpixelWidth: subW, subpixelHeight: subH, metrics: metrics)
      let rx = Double(cap.radiusX)
      let ry = Double(cap.radiusY)
      func insideCap(centerX: Double, centerY: Double) -> Bool {
        guard rx > 0, ry > 0 else { return false }
        let dx = (px - centerX) / rx
        let dy = (py - centerY) / ry
        return dx * dx + dy * dy <= 1
      }
      // Match the union of both ellipses and the connecting body used by
      // drawCapsule, including pixel aspect correction and overlapping caps.
      if cap.isHorizontal {
        let cy = Double((subH - 1) / 2)
        let left = rx
        let right = Double(subW - 1) - rx
        return insideCap(centerX: left, centerY: cy)
          || insideCap(centerX: right, centerY: cy)
          || (px >= left && px <= right && abs(py - cy) <= ry)
      } else {
        let cx = Double((subW - 1) / 2)
        let top = ry
        let bottom = Double(subH - 1) - ry
        return insideCap(centerX: cx, centerY: top)
          || insideCap(centerX: cx, centerY: bottom)
          || (py >= top && py <= bottom && abs(px - cx) <= rx)
      }
    case .rectangle, .roundedRectangle, .path, .trimmed:
      assertionFailure("curvedShapeContains called with non-curved geometry")
      return false
    }
  }

  internal func insetBounds(_ bounds: CellRect, by inset: Int) -> CellRect {
    shapeInsetBounds(bounds, by: inset) ?? CellRect(origin: bounds.origin, size: .zero)
  }

  /// Returns the background color currently on the raster surface at
  /// the given cell coordinates, or nil if the cell is unstyled or
  /// out of bounds.  Used by ``resolveTextStyle`` to bake fractional
  /// opacity against the actual underlying background (gap item 3).
  internal func currentCellBackground(
    cells: [[RasterCell]],
    x: Int,
    y: Int
  ) -> Color? {
    guard y >= 0, y < cells.count, x >= 0, x < cells[y].count else {
      return nil
    }
    return cells[y][x].style?.backgroundColor
  }

  internal func resolvedTextColorModes(
    for style: TextStyle,
    environment: StyleEnvironmentSnapshot,
    bounds: CellRect
  ) -> (
    foreground: ResolvedShapeColorMode,
    background: ResolvedShapeColorMode?
  ) {
    let foreground = resolvedColorMode(
      from: style.foregroundStyle ?? environment.foregroundStyle ?? .semantic(.foreground),
      environment: environment,
      bounds: bounds
    )
    let background = style.backgroundStyle.map {
      resolvedColorMode(
        from: $0,
        environment: environment,
        bounds: bounds
      )
    }
    return (foreground, background)
  }

  internal func resolveTextStyle(
    _ style: TextStyle,
    foregroundMode: ResolvedShapeColorMode,
    backgroundMode: ResolvedShapeColorMode?,
    environment: StyleEnvironmentSnapshot,
    bounds: CellRect,
    sampleX: Int,
    sampleY: Int,
    width: Int,
    currentCellBackground: Color? = nil
  ) -> ResolvedTextStyle {
    var foregroundColor = resolveColor(
      from: foregroundMode,
      bounds: bounds,
      sampleX: sampleX + max(0, width - 1) / 2,
      sampleY: sampleY
    )
    var backgroundColor = backgroundMode.flatMap {
      resolveColor(
        from: $0,
        bounds: bounds,
        sampleX: sampleX + max(0, width - 1) / 2,
        sampleY: sampleY
      )
    }

    // Bake fractional opacity into the foreground color so animations and
    // `.opacity()` modifiers produce continuously different rendered
    // colors.  Without this, the terminal output only sees the binary
    // SGR "faint" attribute (`TerminalSurfaceRenderer.swift`), which gives
    // a single visible "dimmed" step regardless of progress.
    //
    // Blend target priority:
    // 1. Explicit backgroundColor if set — overrides everything.
    // 2. currentCellBackground — whatever is on the raster surface
    //    at this cell right now (typically the background of whatever
    //    container was drawn first at this position).
    // 3. Theme background — ultimate fallback when nothing has been
    //    drawn at this cell yet.
    //
    // The per-cell path closes a gap where fading text rendered over
    // an opaque colored container silently blended toward the theme
    // background instead of the actual background beneath the cell.
    let opacity =
      environment.accessibilityPreferences.reduceTransparency == true
        && environment.isEnabled && style.opacity > 0 ? 1 : style.opacity
    let bakeOpacityIntoForeground = opacity < 1 && opacity >= 0
    if bakeOpacityIntoForeground, let fg = foregroundColor {
      let blendTarget =
        backgroundColor
        ?? currentCellBackground
        ?? environment.theme.background
      foregroundColor = fg.mixed(with: blendTarget, amount: 1 - opacity)
    }

    var emphasis = style.emphasis
    if environment.renderingReduceMotion { emphasis.remove(.blink) }
    let preferences = environment.accessibilityPreferences
    let palette = preferences.accessibilityPalette ?? .standard
    // Semantic ink is readable by default even when it is used over a
    // selected row or a tinted control surface. Preserve authored paints,
    // fades and disabled treatments unless the user requests an override.
    let semanticInk: Bool =
      switch style.foregroundStyle ?? environment.foregroundStyle ?? .semantic(.foreground) {
      case .semantic(let role):
        !((role == .foreground && environment.foregroundStyle != nil)
          || (role == .tint && environment.tintStyle != nil))
      case .terminalChrome: true
      default: false
      }
    let defaultBackground = backgroundColor ?? currentCellBackground ?? environment.theme.background
    let defaultContrast =
      semanticInk && environment.isEnabled && opacity == 1
      && (foregroundColor?.alpha ?? 1) == 1
      && (foregroundColor ?? environment.theme.foreground).accessibilityDisplayColor
        .contrastRatio(to: defaultBackground.accessibilityDisplayColor) < 4.5
    if preferences.contrast == .increased || palette != .standard || defaultContrast, opacity > 0 {
      // The user-selected policy applies to explicit paints and gradients too.
      // Inspect the composed pair, not the unblended authored color token.
      let under = (currentCellBackground ?? environment.theme.background)
        .composited(over: environment.theme.background)
      var background = (backgroundColor ?? under).composited(over: under)
        .accessibilityMapped(palette).accessibilityDisplayColor
      var foreground = (foregroundColor ?? environment.theme.foreground)
        .composited(over: background).accessibilityMapped(palette)
      if environment.isEnabled {
        let target = preferences.contrast == .increased ? 7.0 : 4.5
        if max(Color.black.contrastRatio(to: background), Color.white.contrastRatio(to: background))
          < target
        {
          // A middle-luminance background cannot support 7:1 with any text.
          // This explicit enhanced-contrast override may change that background.
          let textEndpoint: Color =
            Color.black.contrastRatio(to: background)
              >= Color.white.contrastRatio(to: background) ? .black : .white
          background = background.accessibilityContrasting(with: textEndpoint, target: target)
        }
        foreground = foreground.accessibilityContrasting(with: background, target: target)
        emphasis.remove(.faint)
      }
      foregroundColor = foreground.converted(to: .sRGB, gamutMapping: .clip)
      if preferences.contrast == .increased || palette != .standard {
        backgroundColor = background.converted(to: .sRGB, gamutMapping: .clip)
      }
    }
    func decoration(_ line: TextLineStyle?) -> TextLineStyle? {
      guard var line else { return nil }
      line.color = line.color?.repairedForDrawing()
      if preferences.reduceTransparency == true && environment.isEnabled && opacity > 0 {
        line.color = line.color.map(removingTransparency)
      }
      guard let color = line.color,
        preferences.contrast == .increased || palette != .standard, opacity > 0
      else { return line }
      let background = backgroundColor ?? environment.theme.background
      let mapped = color.composited(over: background).accessibilityMapped(palette)
      line.color =
        environment.isEnabled
        ? mapped.accessibilityContrasting(with: background, target: 3)
        : mapped.accessibilityDisplayColor
      return line
    }
    return ResolvedTextStyle(
      foregroundColor: foregroundColor,
      backgroundColor: backgroundColor,
      emphasis: emphasis,
      underlineStyle: decoration(style.underlineStyle),
      strikethroughStyle: decoration(style.strikethroughStyle),
      // Reset opacity to 1 after baking so that the output does not also
      // emit the SGR "faint" attribute on top of the blended color.
      opacity: bakeOpacityIntoForeground ? 1.0 : opacity
    )
  }

  internal func resolveColor(
    from style: AnyShapeStyle,
    environment: StyleEnvironmentSnapshot,
    bounds: CellRect,
    sampleX: Int,
    sampleY: Int,
    depth: Int = 0
  ) -> Color? {
    resolveColor(
      from: resolvedColorMode(
        from: style,
        environment: environment,
        bounds: bounds,
        depth: depth
      ),
      bounds: bounds,
      sampleX: sampleX,
      sampleY: sampleY
    )
  }

  internal func resolvedColorMode(
    from style: AnyShapeStyle,
    environment: StyleEnvironmentSnapshot,
    bounds: CellRect,
    depth: Int = 0
  ) -> ResolvedShapeColorMode {
    var authored = resolvedAuthoredColorMode(
      from: style, environment: environment, bounds: bounds, depth: depth)
    guard depth == 0 else { return authored }
    let palette = environment.accessibilityPreferences.accessibilityPalette ?? .standard
    if environment.accessibilityPreferences.reduceTransparency == true && environment.isEnabled {
      authored = applyingReducedTransparency(to: authored)
    }
    return palette == .standard ? authored : applyingAccessibilityPalette(palette, to: authored)
  }

  /// Depth counts only semantic/chrome alias resolution, where cycles can
  /// occur. Structural paint composition must not exhaust that budget.
  private func resolvedAuthoredColorMode(
    from style: AnyShapeStyle, environment: StyleEnvironmentSnapshot,
    bounds: CellRect, depth: Int
  ) -> ResolvedShapeColorMode {
    guard depth < 8 else {
      RuntimeIssueMailbox.record(.invalidArgument(.styleNesting))
      return .constant(nil)
    }
    switch style {
    case .color(let color):
      return .constant(color.repairedForDrawing())
    case .linearGradient(var gradient):
      guard let repaired = gradient.gradient.repairedForDrawing() else { return .constant(nil) }
      gradient.gradient = repaired
      return .sampled(gradient)
    case .radialGradient(var gradient):
      guard let repaired = gradient.gradient.repairedForDrawing() else { return .constant(nil) }
      gradient.gradient = repaired
      return .sampledRadial(
        PreparedRadialGradient(
          gradient,
          aspectRatio: environment.cellPixelMetrics.aspectRatio,
          bounds: bounds
        )
      )
    case .angularGradient(var gradient):
      guard let repaired = gradient.gradient.repairedForDrawing() else { return .constant(nil) }
      gradient.gradient = repaired
      return .sampledAngular(
        gradient,
        aspectRatio: environment.cellPixelMetrics.aspectRatio
      )
    case .meshGradient(let authored):
      guard let gradient = authored.repairedForDrawing() else { return .constant(nil) }
      let input = MeshGradientRasterInput(
        width: gradient.width,
        height: gradient.height,
        points: gradient.points,
        colors: gradient.colors,
        background: gradient.background,
        smoothsColors: gradient.smoothsColors,
        colorSpace: gradient.colorSpace == .device ? .device : .perceptual
      )
      return .sampledMesh(
        preparedMeshGradientCache.prepared(
          for: input,
          bounds: bounds
        ))
    case .tileStyle(let tile):
      guard let pattern = tile.patternRepairedForDrawing() else { return .constant(nil) }
      return .tile(
        ResolvedTileColorMode(
          pattern: pattern,
          foreground: resolvedAuthoredColorMode(
            from: tile.foreground.style,
            environment: environment,
            bounds: bounds,
            depth: depth
          ),
          background: tile.background.map {
            resolvedAuthoredColorMode(
              from: $0.style,
              environment: environment,
              bounds: bounds,
              depth: depth
            )
          }
        ))
    case .terminalChrome(let chromeStyle):
      return resolvedAuthoredColorMode(
        from: environment.theme.resolvedStyle(
          for: chromeStyle,
          appearance: environment.appearance
        ),
        environment: environment,
        bounds: bounds,
        depth: depth + 1
      )
    case .semantic(let role):
      let candidate = semanticStyleCandidate(
        for: role,
        environment: environment
      )
      let fallback = semanticStyleFallback(
        for: role,
        environment: environment
      )
      let resolvedStyle = candidate == style ? fallback : candidate
      guard resolvedStyle != style else {
        return .constant(nil)
      }
      return resolvedAuthoredColorMode(
        from: resolvedStyle,
        environment: environment,
        bounds: bounds,
        depth: depth + 1
      )
    case .opacity(let first, let firstAmount):
      var inner = first
      var amount = min(1, max(0, firstAmount))
      while case .opacity(let next, let nextAmount) = inner {
        amount *= min(1, max(0, nextAmount))
        inner = next
      }
      guard amount > 0 else { return .constant(nil) }
      return applyingOpacity(
        amount,
        to: resolvedAuthoredColorMode(
          from: inner, environment: environment, bounds: bounds, depth: depth))
    }
  }

  internal func resolveColor(
    from mode: ResolvedShapeColorMode,
    bounds: CellRect,
    sampleX: Int,
    sampleY: Int
  ) -> Color? {
    switch mode {
    case .opaque(let inner):
      return resolveColor(from: inner, bounds: bounds, sampleX: sampleX, sampleY: sampleY)
        .map(removingTransparency)
    case .accessibility(let inner, let palette):
      return resolveColor(from: inner, bounds: bounds, sampleX: sampleX, sampleY: sampleY)?
        .accessibilityMapped(palette)
    case .constant(let color):
      return color
    case .sampled(let gradient):
      return sample(
        gradient,
        in: bounds,
        x: sampleX,
        y: sampleY
      )
    case .sampledRadial(let prepared):
      // The prepared sampler is bit-exact with the reference for the bounds
      // it was prepared against. A caller sampling under different bounds —
      // none does today — gets the reference so the invariant cannot drift
      // silently; the equivalence switch routes there too.
      guard !Rasterizer.forceReferenceRadialWalk, bounds == prepared.bounds else {
        return sample(
          prepared.gradient,
          in: bounds,
          aspectRatio: prepared.aspectRatio,
          x: sampleX,
          y: sampleY
        )
      }
      return prepared.color(atCellX: sampleX, y: sampleY)
    case .sampledAngular(let gradient, let aspectRatio):
      return sample(
        gradient,
        in: bounds,
        aspectRatio: aspectRatio,
        x: sampleX,
        y: sampleY
      )
    case .sampledMesh(let gradient):
      return gradient.color(atCellX: sampleX, y: sampleY)
    case .tile(let tile):
      // Callers that reduce a tile style to a scalar color use the
      // foreground's representative color when one is available. The
      // per-cell glyph write path bypasses this helper and consults the
      // ``TileStyle`` directly via ``resolvedTileCellStyle``.
      return resolveColor(
        from: tile.foreground,
        bounds: bounds,
        sampleX: sampleX,
        sampleY: sampleY
      )
    }
  }

  internal func resolvedTileCellStyle(
    _ tile: ResolvedTileColorMode,
    cell: CellContent,
    bounds: CellRect,
    sampleX: Int,
    sampleY: Int,
    environment: StyleEnvironmentSnapshot,
    currentBackground: Color?
  ) -> ResolvedTextStyle? {
    let fg =
      cell.foreground
      ?? resolveColor(
        from: tile.foreground,
        bounds: bounds,
        sampleX: sampleX,
        sampleY: sampleY
      )
    let bg =
      cell.background
      ?? tile.background.flatMap {
        resolveColor(
          from: $0,
          bounds: bounds,
          sampleX: sampleX,
          sampleY: sampleY
        )
      }
    guard (fg?.alpha ?? 0) > 0 || (bg?.alpha ?? 0) > 0 else { return nil }
    let resolved = accessibilityGraphicStyle(
      ResolvedTextStyle(
        foregroundColor: fg,
        backgroundColor: bg
      ), environment: environment, currentBackground: currentBackground)
    return resolved.isDefault ? nil : resolved
  }

  internal func resolvedBackgroundTextStyle(
    colorMode: ResolvedShapeColorMode,
    bounds: CellRect,
    x: Int,
    y: Int
  ) -> ResolvedTextStyle? {
    let resolvedStyle = ResolvedTextStyle(
      backgroundColor: resolveColor(
        from: colorMode,
        bounds: bounds,
        sampleX: x,
        sampleY: y
      )
    )
    return resolvedStyle.isDefault ? nil : resolvedStyle
  }

  private func applyingOpacity(
    _ amount: Double,
    to mode: ResolvedShapeColorMode
  ) -> ResolvedShapeColorMode {
    switch mode {
    case .opaque(let inner):
      return .opaque(applyingOpacity(amount, to: inner))
    case .accessibility(let inner, let palette):
      return .accessibility(applyingOpacity(amount, to: inner), palette)
    case .constant(let color):
      return .constant(color?.opacity(amount))
    case .sampled(let gradient):
      return .sampled(
        LinearGradient(
          gradient: Gradient(
            stops: gradient.gradient.stops.map {
              .init(color: $0.color.opacity(amount), location: $0.location)
            }),
          startPoint: gradient.startPoint,
          endPoint: gradient.endPoint
        ))
    case .sampledRadial(let prepared):
      let gradient = prepared.gradient
      return .sampledRadial(
        PreparedRadialGradient(
          RadialGradient(
            gradient: Gradient(
              stops: gradient.gradient.stops.map {
                .init(color: $0.color.opacity(amount), location: $0.location)
              }),
            center: gradient.center,
            startRadius: gradient.startRadius,
            endRadius: gradient.endRadius
          ),
          aspectRatio: prepared.aspectRatio,
          bounds: prepared.bounds))
    case .sampledAngular(let gradient, let aspectRatio):
      return .sampledAngular(
        AngularGradient(
          gradient: Gradient(
            stops: gradient.gradient.stops.map {
              .init(color: $0.color.opacity(amount), location: $0.location)
            }),
          center: gradient.center,
          startAngle: gradient.startAngle,
          endAngle: gradient.endAngle
        ),
        aspectRatio: aspectRatio)
    case .sampledMesh(let gradient):
      return .sampledMesh(gradient.applyingOpacity(amount))
    case .tile(let tile):
      return .tile(
        ResolvedTileColorMode(
          pattern: tile.pattern.mapColors { $0.opacity(amount) },
          foreground: applyingOpacity(amount, to: tile.foreground),
          background: tile.background.map { applyingOpacity(amount, to: $0) }
        ))
    }
  }

  private func applyingAccessibilityPalette(
    _ palette: AccessibilityPalette, to mode: ResolvedShapeColorMode
  ) -> ResolvedShapeColorMode {
    switch mode {
    case .constant(let color):
      return .constant(color?.accessibilityMapped(palette))
    case .tile(let tile):
      // Keep the tile at the outer level so its redundant glyph pattern is
      // preserved by the shape painter, including nested/gradient paints.
      return .tile(
        .init(
          pattern: tile.pattern.mapColors { $0.accessibilityMapped(palette) },
          foreground: applyingAccessibilityPalette(palette, to: tile.foreground),
          background: tile.background.map { applyingAccessibilityPalette(palette, to: $0) }))
    case .sampled, .sampledRadial, .sampledAngular, .sampledMesh, .accessibility, .opaque:
      return .accessibility(mode, palette)
    }
  }

  private func removingTransparency(_ color: Color) -> Color {
    guard color.alpha > 0 else { return color }
    var color = color
    color.alpha = 1
    return color
  }

  private func applyingReducedTransparency(to mode: ResolvedShapeColorMode)
    -> ResolvedShapeColorMode
  {
    switch mode {
    case .constant(let color): return .constant(color.map(removingTransparency))
    case .tile(let tile):
      return .tile(
        .init(
          pattern: tile.pattern.mapColors(removingTransparency),
          foreground: applyingReducedTransparency(to: tile.foreground),
          background: tile.background.map { applyingReducedTransparency(to: $0) }))
    default: return .opaque(mode)
    }
  }

  /// Essential graphic glyphs use a 3:1 pair target. This cannot infer the
  /// meaning of neighboring colors, arbitrary blend effects, or image bytes.
  internal func accessibilityGraphicStyle(
    _ style: ResolvedTextStyle, environment: StyleEnvironmentSnapshot,
    currentBackground: Color?, target: Double = 3
  ) -> ResolvedTextStyle {
    var style = style
    if environment.accessibilityPreferences.reduceTransparency == true && environment.isEnabled {
      style.foregroundColor = style.foregroundColor.map(removingTransparency)
      style.backgroundColor = style.backgroundColor.map(removingTransparency)
    }
    let preferences = environment.accessibilityPreferences
    let palette = preferences.accessibilityPalette ?? .standard
    guard preferences.contrast == .increased || palette != .standard,
      (style.foregroundColor?.alpha ?? 1) > 0
    else { return style }
    let under = (currentBackground ?? environment.theme.background)
      .composited(over: environment.theme.background)
    var background = (style.backgroundColor ?? under).composited(over: under)
      .accessibilityMapped(palette).accessibilityDisplayColor
    var foreground = (style.foregroundColor ?? environment.theme.foreground)
      .composited(over: background).accessibilityMapped(palette)
    if environment.isEnabled {
      if max(Color.black.contrastRatio(to: background), Color.white.contrastRatio(to: background))
        < target
      {
        let endpoint: Color =
          Color.black.contrastRatio(to: background) >= Color.white.contrastRatio(to: background)
          ? .black : .white
        background = background.accessibilityContrasting(with: endpoint, target: target)
      }
      foreground = foreground.accessibilityContrasting(with: background, target: target)
    }
    var result = style
    result.foregroundColor = foreground.accessibilityDisplayColor
    result.backgroundColor = background
    return result
  }

  internal func semanticStyleCandidate(
    for role: SemanticStyleRole,
    environment: StyleEnvironmentSnapshot
  ) -> AnyShapeStyle {
    environment.resolvedStyle(for: role)
  }

  internal func semanticStyleFallback(
    for role: SemanticStyleRole,
    environment: StyleEnvironmentSnapshot
  ) -> AnyShapeStyle {
    environment.themeStyle(for: role)
  }

}

extension Rasterizer.ResolvedShapeColorMode {
  /// Whether `resolveColor(from:bounds:sampleX:sampleY:)` returns the same
  /// colour for every sample position.
  var isPositionIndependent: Bool {
    switch self {
    case .constant:
      true
    case .opaque(let inner), .accessibility(let inner, _):
      inner.isPositionIndependent
    case .tile(let tile):
      // A tile reduces to its foreground when read as a single colour.
      tile.foreground.isPositionIndependent
    case .sampled, .sampledRadial, .sampledAngular, .sampledMesh:
      false
    }
  }
}
