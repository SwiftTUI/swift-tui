@_spi(Testing) import SwiftTUIPrimitives

/// Lowers placed nodes into draw commands.
package struct DrawExtractor: Sendable {
  package init() {}

  /// Extracts a draw tree from a placed tree.
  package func extract(from placed: borrowing PlacedNode) -> DrawNode {
    extractIteratively(from: placed, retained: nil)
  }

  package func extract(
    from placed: borrowing PlacedNode,
    retained input: RetainedDrawExtractionInput?
  ) -> DrawNode {
    if let input, input.proof == .wholeTreeIdentical {
      return input.previousDraw
    }
    return extractIteratively(from: placed, retained: input)
  }
}

private struct BorderMask {
  var bounds: CellRect
  var geometry: ShapeGeometry
  var insetAmount: Int
  var strokeWidth: Int
}

/// Placed-to-draw projection for one node.
///
/// The draw phase owns the command tree it emits, but it reads geometry,
/// clipping policy, layout text policy, draw metadata, environment style, and
/// payload snapshots from the current placed node. Grouping those reads keeps
/// the projection boundary explicit without changing `PlacedNode` storage.
private struct DrawPhaseProjection {
  var viewNodeID: ViewNodeID?
  var identity: Identity
  var environmentSnapshot: EnvironmentSnapshot
  var bounds: CellRect
  var layoutMetadata: LayoutMetadata
  var contentViewport: CellRect?
  var drawMetadata: DrawMetadata
  var isTransient: Bool
  var drawEffects: DrawEffects
  var drawPayload: DrawPayload
  var layoutBehavior: LayoutBehavior
  var hostedCollectionContainer: HostedCollectionContainerMetadata?
  var hostedTableColumnWidths: [Int]?
  var hostedListVisibleLayout: ListVisibleLayout?
  var hostedTableVisibleLayout: TableVisibleLayout?

  /// Whether the node is a rule, which draws its own line and so takes
  /// neither a border stroke nor a border-inset background.
  var drawsRule: Bool {
    switch drawPayload {
    case .rule:
      true
    default:
      false
    }
  }
}

private enum ExtractionStep {
  case descend(
    node: PlacedNode,
    inheritedBorderMask: BorderMask?,
    isInBackgroundSubtree: Bool,
    inheritedOpacity: Double
  )
  case assemble(
    node: PlacedNode,
    inheritedBorderMask: BorderMask?,
    isInBackgroundSubtree: Bool,
    inheritedOpacity: Double,
    children: [PlacedNode]
  )
}

extension DrawExtractor {
  private func extractIteratively(
    from root: PlacedNode,
    retained input: RetainedDrawExtractionInput?
  ) -> DrawNode {
    var steps: [ExtractionStep] = [
      .descend(
        node: root,
        inheritedBorderMask: nil,
        isInBackgroundSubtree: false,
        inheritedOpacity: 1
      )
    ]
    steps.reserveCapacity(root.subtreeNodeCount * 2)

    var builtNodes: [DrawNode] = []
    builtNodes.reserveCapacity(root.subtreeNodeCount)

    while let step = steps.popLast() {
      switch step {
      case .descend(
        let node, let inheritedBorderMask, let isInBackgroundSubtree, let inheritedOpacity
      ):
        if node.semanticMetadata.accessibilityStructure?.isVirtual == true {
          builtNodes.append(
            DrawNode(
              viewNodeID: node.viewNodeID, identity: node.identity,
              // Semantic geometry can exceed the visual primary. It must not
              // contribute an extent to the raster surface, even without paint.
              environmentSnapshot: node.environmentSnapshot, bounds: .zero))
          continue
        }
        // The reuse proof already verified the inherited opacity at this
        // subtree root matches the previous frame's, so reusing under a
        // steady ancestor fade is sound (see `collectReusablePhaseSubtrees`).
        if inheritedBorderMask == nil,
          !isInBackgroundSubtree,
          input?.proof.canReuseSubtree(rootedAt: node.identity) == true,
          let previousDraw = input?.previousDrawNode(for: node),
          !previousDraw.hasInheritedDrawContext
        {
          builtNodes.append(previousDraw)
          continue
        }

        let children = Array(node.children)
        let overlayBorderMask = overlayBorderMask(
          kind: node.kind,
          children: children
        )

        steps.append(
          .assemble(
            node: node,
            inheritedBorderMask: inheritedBorderMask,
            isInBackgroundSubtree: isInBackgroundSubtree,
            inheritedOpacity: inheritedOpacity,
            children: children
          )
        )

        // Children inherit the node's effective factor: the product of every
        // ancestor `.opacity` including this node's own.
        let childInheritedOpacity =
          inheritedOpacity * (node.drawMetadata.explicitOpacity ?? 1)
        for index in children.indices.reversed() {
          steps.append(
            .descend(
              node: children[index],
              inheritedBorderMask: inheritedBorderMaskForChild(
                forChildAt: index,
                kind: node.kind,
                inheritedBorderMask: inheritedBorderMask,
                overlayBorderMask: overlayBorderMask
              ),
              isInBackgroundSubtree: isInBackgroundSubtreeForChild(
                forChildAt: index,
                kind: node.kind,
                inheritedValue: isInBackgroundSubtree
              ),
              inheritedOpacity: childInheritedOpacity
            )
          )
        }
      case .assemble(
        let node,
        let inheritedBorderMask,
        let isInBackgroundSubtree,
        let inheritedOpacity,
        let children
      ):
        let childCount = children.count
        let childNodes: [DrawNode] =
          if childCount == 0 {
            []
          } else {
            Array(builtNodes.suffix(childCount))
          }
        if childCount > 0 {
          builtNodes.removeLast(childCount)
        }

        builtNodes.append(
          makeDrawNode(
            from: node,
            children: children,
            childNodes: childNodes,
            inheritedBorderMask: inheritedBorderMask,
            isInBackgroundSubtree: isInBackgroundSubtree,
            inheritedOpacity: inheritedOpacity
          )
        )
      }
    }

    return builtNodes.removeLast()
  }

  private func makeDrawNode(
    from placed: borrowing PlacedNode,
    children: [PlacedNode],
    childNodes: [DrawNode],
    inheritedBorderMask: BorderMask?,
    isInBackgroundSubtree: Bool,
    inheritedOpacity: Double
  ) -> DrawNode {
    let projection = drawPhaseProjection(from: placed)
    let bounds = projection.bounds
    let drawMetadata = projection.drawMetadata
    let effectiveOpacity = effectiveOpacity(of: projection, inheritedOpacity: inheritedOpacity)

    // `commands` paint before the node's children and `postCommands` after
    // them.
    var commands: [DrawCommand] = []
    appendBackgroundFill(
      to: &commands, projection: projection, effectiveOpacity: effectiveOpacity,
      inheritedBorderMask: inheritedBorderMask)
    appendPayloadCommands(
      to: &commands, projection: projection, effectiveOpacity: effectiveOpacity)
    var postCommands = appendScrollIndicators(
      to: &commands, projection: projection, children: children,
      effectiveOpacity: effectiveOpacity)
    appendBorderStroke(to: &commands, projection: projection, effectiveOpacity: effectiveOpacity)

    // Inset-placement border commands must paint AFTER the child's own
    // content, because their edge glyphs overdraw the outermost rows and
    // columns of the child's frame.  Outset placements do
    // not overlap the child (outset grows the outer frame) and
    // can safely paint before children.  Route inset borders into
    // `postCommands` so the rasterizer's paint walk visits them after
    // the subtree has been fully drawn.
    let isolatedBorder = appendLayoutBorder(
      to: &commands, postCommands: &postCommands, projection: projection,
      effectiveOpacity: effectiveOpacity)

    var clippedChildNodes = clippedChildren(
      childNodes, projection: projection,
      // Reserved tracks are outside the content viewport. Clip the content
      // to that same rect so horizontal overflow cannot erase either thumb.
      scrollContentClip: drawMetadata.scrollIndicatorAppearance != nil
        ? placed.scrollViewportRect : nil)
    // A node faded to nothing paints nothing, as in SwiftUI. A cell holds one
    // glyph, so a glyph written at zero opacity would still erase the content
    // beneath it.
    let paints = effectiveOpacity > 0
    if paints, let border = isolatedBorder {
      // Like its command, an isolated inset border paints after the node's
      // children and an outset one before them.
      clippedChildNodes.insert(
        border.node, at: border.placement == .inset ? clippedChildNodes.endIndex : 0)
    }
    return DrawNode(
      viewNodeID: projection.viewNodeID,
      identity: projection.identity,
      environmentSnapshot: projection.environmentSnapshot,
      bounds: bounds,
      clipBounds: clipBounds(of: projection),
      metadata: drawMetadata,
      drawEffects: projection.drawEffects.removingIdlePlacement,
      commands: paints
        ? maskedBackgroundCommands(
          commands,
          in: bounds,
          inheritedBorderMask: inheritedBorderMask,
          isInBackgroundSubtree: isInBackgroundSubtree
        ) : [],
      postCommands: paints ? postCommands : [],
      children: clippedChildNodes,
      hasInheritedDrawContext: inheritedBorderMask != nil || isInBackgroundSubtree,
      isTransient: projection.isTransient
    )
  }

  /// The opacity every command the node emits carries.
  ///
  /// The multiplicative cascade: every command this node emits carries the
  /// product of the ancestor chain's `.opacity` factors including its own.
  /// An unfaded tree (`effectiveOpacity == 1`) emits byte-identical commands
  /// to the uncascaded output. Text styles always carried the node's own
  /// factor, so they take `effectiveOpacity` directly; shape styles carried
  /// no factor at all (`.opacity` on a shape leaf was silently dropped) and
  /// gain it through the multiplicative `AnyShapeStyle.opacity` wrap.
  private func effectiveOpacity(
    of projection: DrawPhaseProjection,
    inheritedOpacity: Double
  ) -> Double {
    let authoredOpacity = inheritedOpacity * (projection.drawMetadata.explicitOpacity ?? 1)
    // Preserve zero/hidden and disabled content. Children still inherit the
    // authored cascade so a scoped preference override can restore its fade.
    let style = projection.environmentSnapshot.style
    return style.accessibilityPreferences.reduceTransparency == true
      && style.isEnabled && authoredOpacity > 0 ? 1 : authoredOpacity
  }

  private func faded(_ style: AnyShapeStyle, by effectiveOpacity: Double) -> AnyShapeStyle {
    effectiveOpacity == 1 ? style : style.opacity(effectiveOpacity)
  }

  /// Appends the node's background fill, inset to sit inside its own border
  /// when it has one.
  private func appendBackgroundFill(
    to commands: inout [DrawCommand],
    projection: DrawPhaseProjection,
    effectiveOpacity: Double,
    inheritedBorderMask: BorderMask?
  ) {
    guard let backgroundStyle = projection.drawMetadata.backgroundStyle else { return }
    let drawsRule = projection.drawsRule
    let defaultFillMode: ShapeFillMode =
      if let borderStrokeStyle = projection.drawMetadata.borderStrokeStyle,
        projection.drawMetadata.borderShapeStyle != nil,
        !drawsRule
      {
        .interior(strokeWidth: borderStrokeStyle.legacyLineWidth)
      } else if projection.drawMetadata.borderShapeStyle != nil, !drawsRule {
        .interior(strokeWidth: 1)
      } else {
        .full
      }
    let maskedBackgroundFill = maskedBackgroundFillCommand(
      bounds: projection.bounds,
      style: faded(backgroundStyle, by: effectiveOpacity),
      defaultMode: defaultFillMode,
      inheritedBorderMask: inheritedBorderMask
    )
    commands.append(
      .fill(
        bounds: maskedBackgroundFill.bounds,
        geometry: maskedBackgroundFill.geometry,
        insetAmount: maskedBackgroundFill.insetAmount,
        style: maskedBackgroundFill.style,
        mode: maskedBackgroundFill.mode
      )
    )
  }

  /// Appends the node's scroll indicators when they reserve their own space,
  /// and returns them instead when they overlay the content: an overlaid
  /// thumb paints after content so text cannot erase it.
  private func appendScrollIndicators(
    to commands: inout [DrawCommand],
    projection: DrawPhaseProjection,
    children: [PlacedNode],
    effectiveOpacity: Double
  ) -> [DrawCommand] {
    let indicatorCommands = scrollIndicatorCommands(
      bounds: projection.bounds,
      drawMetadata: projection.drawMetadata,
      children: children,
      effectiveOpacity: effectiveOpacity
    )
    if projection.drawMetadata.scrollIndicatorAppearance?.reservesSpace == false {
      return indicatorCommands
    }
    commands.append(contentsOf: indicatorCommands)
    return []
  }

  /// Appends the stroke of a node that names a border paint. A rule draws
  /// its own line instead.
  private func appendBorderStroke(
    to commands: inout [DrawCommand],
    projection: DrawPhaseProjection,
    effectiveOpacity: Double
  ) {
    guard let borderShapeStyle = projection.drawMetadata.borderShapeStyle,
      !projection.drawsRule
    else { return }
    commands.append(
      .stroke(
        bounds: projection.bounds,
        geometry: .rectangle,
        insetAmount: 0,
        style: faded(borderShapeStyle, by: effectiveOpacity),
        // Control chrome that names a border paint but no stroke keeps its
        // rounded corners. The public default stroke is square.
        strokeStyle: projection.drawMetadata.borderStrokeStyle ?? .rounded,
        strokeBorder: true,
        backgroundStyle: nil
      )
    )
  }

  /// Appends the commands that draw the node's own payload.
  private func appendPayloadCommands(
    to commands: inout [DrawCommand],
    projection: DrawPhaseProjection,
    effectiveOpacity: Double
  ) {
    let bounds = projection.bounds
    switch projection.drawPayload {
    case .none:
      break
    case .text(let content):
      commands.append(
        textCommand(for: content, projection: projection, effectiveOpacity: effectiveOpacity))
    case .textFigure(let payload):
      let renderedFigure = TextFigureSupport.render(
        payload,
        boundsWidth: bounds.size.width,
        environment: projection.environmentSnapshot.style
      )
      commands.append(
        .styledPreformattedText(
          bounds: bounds,
          lines: renderedFigure.styledLines,
          style: textStyle(from: projection.drawMetadata, effectiveOpacity: effectiveOpacity)
        )
      )
    case .richText(let payload):
      commands.append(
        .richText(
          bounds: bounds,
          payload: fadedRichTextPayload(payload, effectiveOpacity: effectiveOpacity),
          lineLimit: projection.layoutMetadata.lineLimit,
          truncationMode: projection.layoutMetadata.textTruncationMode ?? .tail,
          wrappingStrategy: projection.layoutMetadata.textWrappingStrategy ?? .wordBoundary
        )
      )
    case .image(let payload):
      var fadedPayload = payload
      fadedPayload.opacity *= effectiveOpacity
      commands.append(
        .image(
          bounds: bounds,
          identity: projection.identity,
          payload: fadedPayload
        )
      )
    case .list(let payload):
      commands.append(
        contentsOf: listCommands(
          for: payload,
          in: bounds,
          hostsCommittedItems: projection.hostedCollectionContainer?.kind == .list,
          placedLayout: projection.hostedListVisibleLayout,
          effectiveOpacity: effectiveOpacity
        )
      )
    case .table(let payload):
      commands.append(
        contentsOf: tableCommands(
          for: payload,
          in: bounds,
          hostsCommittedItems: projection.hostedCollectionContainer?.kind == .table,
          columnWidths: projection.hostedTableColumnWidths,
          placedLayout: projection.hostedTableVisibleLayout,
          effectiveOpacity: effectiveOpacity
        )
      )
    case .shape(let payload):
      commands.append(
        shapeCommand(for: payload, projection: projection, effectiveOpacity: effectiveOpacity))
    case .rule(let strokeStyle):
      commands.append(
        .rule(
          bounds: bounds,
          style: faded(
            projection.drawMetadata.borderShapeStyle
              ?? projection.drawMetadata.foregroundStyle
              ?? .semantic(.separator),
            by: effectiveOpacity
          ),
          strokeStyle: strokeStyle ?? projection.drawMetadata.borderStrokeStyle ?? .init(),
          stackAxis: projection.drawMetadata.leafStackAxis
        )
      )
    case .canvas(let payload):
      var fadedPayload = payload
      fadedPayload.opacity *= effectiveOpacity
      commands.append(
        .canvas(
          bounds: bounds,
          payload: fadedPayload,
          foregroundStyle: projection.drawMetadata.foregroundStyle ?? .semantic(.foreground)
        )
      )
    case .foreignSurface(let payload):
      commands.append(
        .foreignSurface(
          bounds: bounds,
          payload: payload
        )
      )
    }
  }

  private func textCommand(
    for content: String,
    projection: DrawPhaseProjection,
    effectiveOpacity: Double
  ) -> DrawCommand {
    if let presentation = projection.layoutMetadata.textInputPresentation {
      return presentation.draw(
        bounds: projection.bounds, viewport: projection.contentViewport,
        style: textStyle(from: projection.drawMetadata, effectiveOpacity: effectiveOpacity))
    }
    if let roll = projection.drawMetadata.textRoll, roll.isRolling, roll.text == content {
      // A content-transition roll in flight: the intermediate glyphs of
      // each column, per-column dimmed, as rich-text runs in the node's
      // own style. Same cells, same layout as the plain string.
      return .richText(
        bounds: projection.bounds,
        payload: TextRollRendering.payload(
          for: roll,
          style: textStyle(from: projection.drawMetadata, effectiveOpacity: effectiveOpacity)
        ),
        lineLimit: projection.layoutMetadata.lineLimit,
        truncationMode: projection.layoutMetadata.textTruncationMode ?? .tail,
        wrappingStrategy: projection.layoutMetadata.textWrappingStrategy ?? .wordBoundary
      )
    }
    return .text(
      bounds: projection.bounds,
      content: content,
      style: textStyle(from: projection.drawMetadata, effectiveOpacity: effectiveOpacity),
      lineLimit: projection.layoutMetadata.lineLimit,
      truncationMode: projection.layoutMetadata.textTruncationMode ?? .tail,
      wrappingStrategy: projection.layoutMetadata.textWrappingStrategy ?? .wordBoundary
    )
  }

  private func shapeCommand(
    for payload: ShapePayload,
    projection: DrawPhaseProjection,
    effectiveOpacity: Double
  ) -> DrawCommand {
    switch payload.operation {
    case .fill(let style, let mode):
      return .fill(
        bounds: projection.bounds,
        geometry: payload.geometry,
        insetAmount: payload.insetAmount,
        style: faded(
          style ?? projection.drawMetadata.foregroundStyle ?? .semantic(.foreground),
          by: effectiveOpacity),
        mode: mode
      )
    case .stroke(let style, let strokeStyle, let strokeBorder, let backgroundStyle):
      return .stroke(
        bounds: projection.bounds,
        geometry: payload.geometry,
        insetAmount: payload.insetAmount,
        style: faded(
          style
            ?? projection.drawMetadata.borderShapeStyle
            ?? projection.drawMetadata.foregroundStyle
            ?? .semantic(strokeBorder ? .separator : .foreground),
          by: effectiveOpacity
        ),
        strokeStyle: strokeStyle,
        strokeBorder: strokeBorder,
        backgroundStyle: fadedBorderBackground(
          backgroundStyle,
          effectiveOpacity: effectiveOpacity
        )
      )
    }
  }

  /// Emits the border a `.border` layout behavior reserved cells for.
  ///
  /// An outset border paints before the node's children and an inset one
  /// after them. A border with its own cell-layer effect is returned as a
  /// separate node instead, for the caller to place among the children.
  private func appendLayoutBorder(
    to commands: inout [DrawCommand],
    postCommands: inout [DrawCommand],
    projection: DrawPhaseProjection,
    effectiveOpacity: Double
  ) -> (node: DrawNode, placement: BorderPlacement)? {
    guard
      case .border(
        let set,
        let placement,
        let foreground,
        let background,
        let blend,
        let blendPhase,
        let sides
      ) = projection.layoutBehavior
    else { return nil }
    let paint = fadedBorderPaint(
      foreground: foreground, blend: blend, projection: projection,
      effectiveOpacity: effectiveOpacity)
    // The layout behavior owns the glyph palette, because the palette decides
    // how many cells the border reserves. The draw metadata owns the rest.
    var stroke = projection.drawMetadata.layoutBorderStroke ?? StrokeStyle(borderSet: set)
    stroke.borderSet = set
    let borderCommand: DrawCommand = .border(
      bounds: projection.bounds,
      stroke: stroke,
      foreground: paint.foreground,
      background: fadedBorderBackground(background, effectiveOpacity: effectiveOpacity),
      blend: paint.blend,
      blendPhase: blendPhase,
      sides: sides
    )
    if let pass = projection.drawMetadata.layoutBorderEffect {
      var metadata = DrawMetadata()
      metadata.layoutBorderEffect = pass
      return (
        DrawNode(
          identity: projection.identity.child(.named("borderStroke")),
          environmentSnapshot: projection.environmentSnapshot, bounds: projection.bounds,
          metadata: metadata,
          drawEffects: .init([.cellLayer(pass)]), commands: [borderCommand],
          isTransient: projection.isTransient), placement
      )
    }
    if placement == .inset {
      postCommands.append(borderCommand)
    } else {
      commands.append(borderCommand)
    }
    return nil
  }

  /// A layout border's foreground and blend at the node's opacity.
  ///
  /// Default-styled (nil) foreground sides fall back to the theme
  /// foreground at raster time; when fading, substitute that exact color
  /// so the faded border matches the unfaded default hue. A nil
  /// background side means "no background paint" and stays nil.
  private func fadedBorderPaint(
    foreground: BorderEdgeStyle?,
    blend: BorderBlend?,
    projection: DrawPhaseProjection,
    effectiveOpacity: Double
  ) -> (foreground: BorderEdgeStyle?, blend: BorderBlend?) {
    guard effectiveOpacity != 1 else {
      return (foreground, blend)
    }
    let themeForeground = AnyShapeStyle.color(
      projection.environmentSnapshot.style.theme.foreground)
    var edge = foreground ?? .init()
    edge.top = (edge.top ?? themeForeground).opacity(effectiveOpacity)
    edge.right = (edge.right ?? themeForeground).opacity(effectiveOpacity)
    edge.bottom = (edge.bottom ?? themeForeground).opacity(effectiveOpacity)
    edge.left = (edge.left ?? themeForeground).opacity(effectiveOpacity)
    let fadedBlend = blend.map { blend in
      var faded = blend
      faded.stops = faded.stops.map { stop in
        .init(color: stop.color.opacity(effectiveOpacity), location: stop.location)
      }
      return faded
    }
    return (edge, fadedBlend)
  }

  /// The node's children, clipped to a hosted collection's body and to a
  /// scroll view's content viewport when the node has either.
  private func clippedChildren(
    _ childNodes: [DrawNode],
    projection: DrawPhaseProjection,
    scrollContentClip: CellRect?
  ) -> [DrawNode] {
    var clippedChildNodes = childNodes
    if let clip = projection.hostedListVisibleLayout?.bodyClip
      ?? projection.hostedTableVisibleLayout?.bodyClip
    {
      for index in clippedChildNodes.indices {
        clippedChildNodes[index].clipBounds =
          clippedChildNodes[index].clipBounds.map {
            $0.intersection(clip) ?? .init(origin: clip.origin, size: .zero)
          } ?? clip
      }
    }
    if let contentClip = scrollContentClip {
      for index in clippedChildNodes.indices {
        clippedChildNodes[index].clipBounds =
          clippedChildNodes[index].clipBounds.map {
            $0.intersection(contentClip) ?? .init(origin: contentClip.origin, size: .zero)
          } ?? contentClip
      }
    }
    return clippedChildNodes
  }

  /// The node's conservative allocation clip.
  ///
  /// A mask may expand paint beyond the layout slot, but shrinking or empty
  /// masks do not shrink the surface's layout extent. Exact coverage is
  /// evaluated by the raster mask; this is its conservative allocation clip.
  private func clipBounds(of projection: DrawPhaseProjection) -> CellRect? {
    let bounds = projection.bounds
    var clipBounds: CellRect? = projection.drawMetadata.clipsToBounds ? bounds : nil
    for mask in projection.drawMetadata.shapeClips {
      let maskBounds =
        shapeInsetBounds(bounds, by: min(0, mask.insetAmount))
        ?? bounds
      clipBounds =
        clipBounds.map {
          $0.intersection(maskBounds) ?? CellRect(origin: bounds.origin, size: .zero)
        } ?? maskBounds
    }
    return clipBounds
  }

  private func drawPhaseProjection(
    from placed: borrowing PlacedNode
  ) -> DrawPhaseProjection {
    DrawPhaseProjection(
      viewNodeID: placed.viewNodeID,
      identity: placed.identity,
      environmentSnapshot: placed.environmentSnapshot,
      bounds: placed.bounds,
      layoutMetadata: placed.layoutMetadata,
      contentViewport: placed.placementMetadata.parentScrollViewportRect,
      drawMetadata: placed.drawMetadata,
      isTransient: placed.isTransient,
      drawEffects: placed.drawEffects,
      drawPayload: placed.drawPayload,
      layoutBehavior: placed.layoutBehavior,
      hostedCollectionContainer: placed.semanticMetadata.hostedCollectionContainer,
      hostedTableColumnWidths: placed.hostedCollectionTableColumnWidths,
      hostedListVisibleLayout: placed.hostedListVisibleLayout,
      hostedTableVisibleLayout: placed.hostedTableVisibleLayout
    )
  }

  private func overlayBorderMask(
    kind: NodeKind,
    children: [PlacedNode]
  ) -> BorderMask? {
    guard kind == .view(.overlay),
      children.count == 2
    else {
      return nil
    }

    return borderMask(for: children[1])
  }

  private func inheritedBorderMaskForChild(
    forChildAt index: Int,
    kind: NodeKind,
    inheritedBorderMask: BorderMask?,
    overlayBorderMask: BorderMask?
  ) -> BorderMask? {
    if kind == .view(.overlay), index == 0, let overlayBorderMask {
      return overlayBorderMask
    }
    return inheritedBorderMask
  }

  private func isInBackgroundSubtreeForChild(
    forChildAt index: Int,
    kind: NodeKind,
    inheritedValue: Bool
  ) -> Bool {
    guard kind == .view(.background) else {
      return inheritedValue
    }
    if index == 0 {
      return true
    }
    return inheritedValue
  }

  private func borderMask(
    for placed: borrowing PlacedNode
  ) -> BorderMask? {
    // Draw-only projection for background/overlay masking. This is not a
    // layout reuse input; placement reuse is keyed by the canonical placed
    // tree and refreshed resolved metadata before draw extraction reads it.
    if case .shape(let payload) = placed.drawPayload,
      case .stroke(_, let strokeStyle, let strokeBorder, _) = payload.operation,
      strokeBorder
    {
      return BorderMask(
        bounds: placed.bounds,
        geometry: payload.geometry,
        insetAmount: payload.insetAmount,
        strokeWidth: max(1, strokeStyle.legacyLineWidth)
      )
    }

    guard placed.drawMetadata.borderShapeStyle != nil else {
      return nil
    }

    return BorderMask(
      bounds: placed.bounds,
      geometry: .rectangle,
      insetAmount: 0,
      strokeWidth: max(1, placed.drawMetadata.borderStrokeStyle?.legacyLineWidth ?? 1)
    )
  }

  private func maskedBackgroundFillCommand(
    bounds: CellRect,
    style: AnyShapeStyle,
    defaultMode: ShapeFillMode,
    inheritedBorderMask: BorderMask?
  ) -> (
    bounds: CellRect,
    geometry: ShapeGeometry,
    insetAmount: Int,
    style: AnyShapeStyle,
    mode: ShapeFillMode
  ) {
    guard let inheritedBorderMask,
      inheritedBorderMask.bounds == bounds
    else {
      return (bounds, .rectangle, 0, style, defaultMode)
    }

    let maskedFill = combinedMaskedFill(
      insetAmount: 0,
      mode: defaultMode,
      inheritedBorderMask: inheritedBorderMask
    )

    return (
      bounds,
      inheritedBorderMask.geometry,
      maskedFill.insetAmount,
      style,
      maskedFill.mode
    )
  }

  private func maskedBackgroundCommands(
    _ commands: [DrawCommand],
    in bounds: CellRect,
    inheritedBorderMask: BorderMask?,
    isInBackgroundSubtree: Bool
  ) -> [DrawCommand] {
    guard isInBackgroundSubtree,
      let inheritedBorderMask
    else {
      return commands
    }

    return commands.map {
      maskedBackgroundCommand(
        $0,
        in: bounds,
        inheritedBorderMask: inheritedBorderMask
      )
    }
  }

  private func maskedBackgroundCommand(
    _ command: DrawCommand,
    in bounds: CellRect,
    inheritedBorderMask: BorderMask
  ) -> DrawCommand {
    switch command {
    case .fill(let commandBounds, _, let insetAmount, let style, let mode)
    where commandBounds == inheritedBorderMask.bounds && commandBounds == bounds:
      let maskedFill = combinedMaskedFill(
        insetAmount: insetAmount,
        mode: mode,
        inheritedBorderMask: inheritedBorderMask
      )
      return .fill(
        bounds: commandBounds,
        geometry: inheritedBorderMask.geometry,
        insetAmount: maskedFill.insetAmount,
        style: style,
        mode: maskedFill.mode
      )
    case .group(let commandBounds, let children):
      return .group(
        bounds: commandBounds,
        children: children.map {
          maskedBackgroundCommand(
            $0,
            in: bounds,
            inheritedBorderMask: inheritedBorderMask
          )
        }
      )
    case .clip(let clipBounds, let child):
      return .clip(
        bounds: clipBounds,
        child: maskedBackgroundCommand(
          child,
          in: bounds,
          inheritedBorderMask: inheritedBorderMask
        )
      )
    case .foreignSurface:
      return command
    default:
      return command
    }
  }

  private func combinedMaskedFill(
    insetAmount: Int,
    mode: ShapeFillMode,
    inheritedBorderMask: BorderMask
  ) -> (insetAmount: Int, mode: ShapeFillMode) {
    // A saturated inset still describes an empty shape. Preserve that
    // result when reserving space for either of the two strokes.
    func reservedWidth(_ inset: Int, _ stroke: Int) -> Int {
      let (sum, overflow) = inset.addingReportingOverflow(stroke)
      return overflow ? (stroke > 0 ? .max : .min) : sum
    }
    let existingReservedWidth =
      switch mode {
      case .full:
        insetAmount
      case .interior(let strokeWidth):
        reservedWidth(insetAmount, strokeWidth)
      }
    let borderReservedWidth =
      reservedWidth(inheritedBorderMask.insetAmount, inheritedBorderMask.strokeWidth)
    let finalReservedWidth = max(existingReservedWidth, borderReservedWidth)
    let finalInsetAmount = max(insetAmount, inheritedBorderMask.insetAmount)
    let additionalInset = max(0, finalReservedWidth - finalInsetAmount)
    let finalMode: ShapeFillMode =
      additionalInset == 0 ? .full : .interior(strokeWidth: additionalInset)
    return (
      insetAmount: finalInsetAmount,
      mode: finalMode
    )
  }
}

// Style precedence in the authoritative draw path:
// 1. Per-node draw metadata wins for directly-authored draw properties such as
//    foreground/background on a concrete node.
// 2. Environment overrides are consulted only when resolving semantic roles
//    like `.foreground` and `.tint`.
// 3. Theme semantic defaults provide the final fallback.
//
// This keeps author-authored node styling stronger than inherited environment
// state, while still allowing environment/theme-driven semantic roles to flow
// through the pipeline in a deterministic order.
private func textStyle(
  from metadata: DrawMetadata,
  effectiveOpacity: Double
) -> TextStyle {
  TextStyle(
    foregroundStyle: metadata.foregroundStyle,
    backgroundStyle: metadata.backgroundStyle,
    emphasis: metadata.emphasis,
    underlineStyle: metadata.underlineStyle,
    strikethroughStyle: metadata.strikethroughStyle,
    // The cascade product. With no faded ancestor this equals the node's own
    // `metadata.opacity`, keeping unfaded commands byte-identical.
    opacity: effectiveOpacity
  )
}

/// Multiplies the cascade factor into every rich-text run. Run styles carry
/// the authoring-time `Text`-value styling (their `opacity` never includes
/// node-level draw metadata), so the node's effective factor applies once.
private func fadedRichTextPayload(
  _ payload: RichTextPayload,
  effectiveOpacity: Double
) -> RichTextPayload {
  guard effectiveOpacity != 1 else {
    return payload
  }
  var faded = payload
  faded.runs = faded.runs.map { run in
    var run = run
    run.style.opacity = run.style.opacity * effectiveOpacity
    return run
  }
  return faded
}

/// Fades the non-nil sides of a border background. A nil side means "no
/// background paint" and must stay nil.
func fadedBorderBackground(
  _ style: BorderBackgroundStyle?,
  effectiveOpacity: Double
) -> BorderBackgroundStyle? {
  guard effectiveOpacity != 1, var faded = style else {
    return style
  }
  faded.top = faded.top?.opacity(effectiveOpacity)
  faded.right = faded.right?.opacity(effectiveOpacity)
  faded.bottom = faded.bottom?.opacity(effectiveOpacity)
  faded.left = faded.left?.opacity(effectiveOpacity)
  return faded
}
