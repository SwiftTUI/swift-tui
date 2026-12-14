@_spi(Testing) import SwiftTUICore
import SwiftTUIViews

package enum AnimationPropertyValueApplication {
  /// Extracts the ``AnimatableSlot`` from a key of the tree-slot scope.
  ///
  /// Traps when called on another scope. Callers must filter to
  /// tree-slot animation kinds before asking for the slot.
  package static func propertySlot(for key: AnimationKey) -> AnimatableSlot {
    guard case .treeSlot(let slot) = key.scope else {
      preconditionFailure(
        "propertySlot(for:) called on a key that is not tree-slot: scope=\(key.scope)"
      )
    }
    return slot
  }

  package static func applyInterpolatedValues(
    tree: ResolvedNode,
    interpolatedByNodeID: [ViewNodeID: [AnimatableSlot: AnyAnimatable]],
    interpolatedIdentityByNodeID: [ViewNodeID: Identity],
    interpolatedByIdentity: [Identity: [AnimatableSlot: AnyAnimatable]],
    parentByIdentity: [Identity: Identity],
    childIndexByIdentity: [Identity: Int],
    visitedNodeCount: inout Int,
    appliedIdentities: inout Set<Identity>
  ) -> ResolvedNode {
    guard !interpolatedByNodeID.isEmpty || !interpolatedByIdentity.isEmpty else {
      return tree
    }

    // Identity-keyed values deliberately retain the legacy full walk: duplicate
    // occurrences of an Identity all receive the value. Entity-keyed values are
    // unique and can use the previous-frame topology to route directly to their
    // current occurrence.
    guard interpolatedByIdentity.isEmpty,
      Set(interpolatedByNodeID.keys) == Set(interpolatedIdentityByNodeID.keys),
      let childIndicesByParent = interpolationRoute(
        targetIdentities: Set(interpolatedIdentityByNodeID.values),
        rootIdentity: tree.identity,
        parentByIdentity: parentByIdentity,
        childIndexByIdentity: childIndexByIdentity
      )
    else {
      return applyInterpolatedValuesFullWalk(
        tree: tree,
        interpolatedByNodeID: interpolatedByNodeID,
        interpolatedByIdentity: interpolatedByIdentity,
        visitedNodeCount: &visitedNodeCount,
        appliedIdentities: &appliedIdentities
      )
    }

    let appliedBeforeRoute = appliedIdentities
    var remainingNodeIDs = Set(interpolatedByNodeID.keys)
    let routed = applyInterpolatedValuesOnRoute(
      tree: tree,
      interpolatedByNodeID: interpolatedByNodeID,
      childIndicesByParent: childIndicesByParent,
      remainingNodeIDs: &remainingNodeIDs,
      visitedNodeCount: &visitedNodeCount,
      appliedIdentities: &appliedIdentities
    )
    guard routed.complete, remainingNodeIDs.isEmpty else {
      // A stale/collapsed topology entry must never drop a sampled value. Throw
      // away the partial routed result and preserve the prior full-walk behavior
      // for this frame.
      appliedIdentities = appliedBeforeRoute
      return applyInterpolatedValuesFullWalk(
        tree: tree,
        interpolatedByNodeID: interpolatedByNodeID,
        interpolatedByIdentity: interpolatedByIdentity,
        visitedNodeCount: &visitedNodeCount,
        appliedIdentities: &appliedIdentities
      )
    }
    return routed.node
  }

  private static func interpolationRoute(
    targetIdentities: Set<Identity>,
    rootIdentity: Identity,
    parentByIdentity: [Identity: Identity],
    childIndexByIdentity: [Identity: Int]
  ) -> [Identity: Set<Int>]? {
    var childIndicesByParent: [Identity: Set<Int>] = [:]
    for targetIdentity in targetIdentities {
      var current = targetIdentity
      var visited: Set<Identity> = []
      while current != rootIdentity {
        guard visited.insert(current).inserted,
          let parent = parentByIdentity[current],
          let childIndex = childIndexByIdentity[current],
          childIndex >= 0
        else {
          return nil
        }
        childIndicesByParent[parent, default: []].insert(childIndex)
        current = parent
      }
    }
    return childIndicesByParent
  }

  private static func applyInterpolatedValuesOnRoute(
    tree: ResolvedNode,
    interpolatedByNodeID: [ViewNodeID: [AnimatableSlot: AnyAnimatable]],
    childIndicesByParent: [Identity: Set<Int>],
    remainingNodeIDs: inout Set<ViewNodeID>,
    visitedNodeCount: inout Int,
    appliedIdentities: inout Set<Identity>
  ) -> (node: ResolvedNode, complete: Bool) {
    visitedNodeCount += 1
    var node = tree
    if let viewNodeID = node.viewNodeID,
      let byNodeID = interpolatedByNodeID[viewNodeID]
    {
      for (slot, value) in byNodeID {
        applyValue(&node, slot: slot, value: value)
      }
      appliedIdentities.insert(node.identity)
      remainingNodeIDs.remove(viewNodeID)
    }

    guard let childIndices = childIndicesByParent[node.identity],
      !childIndices.isEmpty
    else {
      return (node, true)
    }

    var interpolatedChildren = node.children
    for childIndex in childIndices.sorted() {
      guard interpolatedChildren.indices.contains(childIndex) else {
        return (tree, false)
      }
      let routed = applyInterpolatedValuesOnRoute(
        tree: interpolatedChildren[childIndex],
        interpolatedByNodeID: interpolatedByNodeID,
        childIndicesByParent: childIndicesByParent,
        remainingNodeIDs: &remainingNodeIDs,
        visitedNodeCount: &visitedNodeCount,
        appliedIdentities: &appliedIdentities
      )
      guard routed.complete else {
        return (tree, false)
      }
      interpolatedChildren[childIndex] = routed.node
    }
    node.setChildrenPreservingDerivedState(interpolatedChildren)
    return (node, true)
  }

  private static func applyInterpolatedValuesFullWalk(
    tree: ResolvedNode,
    interpolatedByNodeID: [ViewNodeID: [AnimatableSlot: AnyAnimatable]],
    interpolatedByIdentity: [Identity: [AnimatableSlot: AnyAnimatable]],
    visitedNodeCount: inout Int,
    appliedIdentities: inout Set<Identity>
  ) -> ResolvedNode {
    visitedNodeCount += 1
    var node = tree
    // Entity-keyed values follow the node across an identity-changing move and
    // take precedence over any identity-keyed fallback for the same slot.
    var values = interpolatedByIdentity[node.identity]
    if let viewNodeID = node.viewNodeID,
      let byNodeID = interpolatedByNodeID[viewNodeID]
    {
      if values == nil {
        values = byNodeID
      } else {
        values?.merge(byNodeID) { _, entityScoped in entityScoped }
      }
    }
    if let values {
      for (slot, value) in values {
        applyValue(&node, slot: slot, value: value)
      }
      appliedIdentities.insert(node.identity)
    }
    let interpolatedChildren = node.children.map { child in
      applyInterpolatedValuesFullWalk(
        tree: child,
        interpolatedByNodeID: interpolatedByNodeID,
        interpolatedByIdentity: interpolatedByIdentity,
        visitedNodeCount: &visitedNodeCount,
        appliedIdentities: &appliedIdentities
      )
    }
    node.setChildrenPreservingDerivedState(interpolatedChildren)
    return node
  }

  package static func interpolate(
    from: AnyAnimatable,
    to: AnyAnimatable,
    progress: Double
  ) -> AnyAnimatable {
    // Snap to target on type mismatch. The controller should never produce a
    // slot animation where types differ, but `AnyAnimatable` uses nil for a
    // failed interpolation and snapping is the existing defensive behavior.
    from.interpolated(to: to, progress: progress) ?? to
  }

  private static func applyValue(
    _ node: inout ResolvedNode,
    slot: AnimatableSlot,
    value: AnyAnimatable
  ) {
    switch slot {
    case .opacity:
      guard let opacity = value.unwrap(as: Double.self) else { return }
      var drawMetadata = node.drawMetadata
      drawMetadata.baseStyle.explicitOpacity = opacity
      node.drawMetadata = drawMetadata

    case .foregroundShapeStyle:
      guard let style = unwrapShapeStyle(value) else { return }
      var drawMetadata = node.drawMetadata
      drawMetadata.baseStyle.foregroundStyle = style
      node.drawMetadata = drawMetadata

    case .tintShapeStyle:
      guard let style = unwrapShapeStyle(value) else { return }
      node.environmentSnapshot.style.tintStyle = style

    case .backgroundShapeStyle:
      guard let style = unwrapShapeStyle(value) else { return }
      var drawMetadata = node.drawMetadata
      drawMetadata.baseStyle.backgroundStyle = style
      node.drawMetadata = drawMetadata

    case .borderShapeStyle:
      guard let style = unwrapShapeStyle(value) else { return }
      var drawMetadata = node.drawMetadata
      drawMetadata.borderShapeStyle = style
      node.drawMetadata = drawMetadata

    case .borderBlendPhase:
      guard let phase = value.unwrap(as: Double.self) else { return }
      if case .border(
        let set,
        let placement,
        let foreground,
        let background,
        let blend,
        _,
        let sides
      ) = node.layoutBehavior {
        node.setLayoutBehaviorPreservingDerivedState(
          .border(
            set,
            placement: placement,
            foreground: foreground,
            background: background,
            blend: blend,
            blendPhase: phase,
            sides: sides
          )
        )
      }

    case .padding:
      guard let insets = value.unwrap(as: EdgeInsets.self) else { return }
      if case .padding = node.layoutBehavior {
        node.setLayoutBehaviorPreservingDerivedState(.padding(insets))
      }

    case .offset:
      guard let pair = value.unwrap(as: AnimatablePair<Int, Int>.self)
      else { return }
      if case .offset = node.layoutBehavior {
        node.setLayoutBehaviorPreservingDerivedState(
          .offset(x: pair.first, y: pair.second)
        )
      }

    case .position:
      guard let pair = value.unwrap(as: AnimatablePair<Int, Int>.self)
      else { return }
      if case .position = node.layoutBehavior {
        node.setLayoutBehaviorPreservingDerivedState(
          .position(x: pair.first, y: pair.second)
        )
      }

    case .frameWidth:
      guard let width = value.unwrap(as: Int.self) else { return }
      applyFrameWidth(width, to: &node)

    case .frameHeight:
      guard let height = value.unwrap(as: Int.self) else { return }
      applyFrameHeight(height, to: &node)

    case .shapePath:
      guard let path = value.unwrap(as: Path.self),
        case .shape(var payload) = node.drawPayload,
        let geometry = payload.geometry.replacingMorphablePath(with: path)
      else { return }
      payload.geometry = geometry
      node.drawPayload = .shape(payload)

    case .clipShapePaths:
      guard let paths = value.unwrap(as: ClipMaskPaths.self) else { return }
      var drawMetadata = node.drawMetadata
      drawMetadata.shapeClips = paths.applied(to: drawMetadata.shapeClips)
      node.drawMetadata = drawMetadata

    case .shapeFillStyle:
      guard let style = unwrapShapeStyle(value) else { return }
      guard case .shape(var shapePayload) = node.drawPayload,
        case .fill(_, let mode) = shapePayload.operation
      else {
        return
      }
      shapePayload.operation = .fill(style: style, mode: mode)
      node.drawPayload = .shape(shapePayload)

    case .shapeStrokeStyle:
      guard let style = unwrapShapeStyle(value) else { return }
      guard case .shape(var shapePayload) = node.drawPayload,
        case .stroke(_, let strokeStyle, let strokeBorder, let backgroundStyle) =
          shapePayload.operation
      else {
        return
      }
      shapePayload.operation = .stroke(
        style: style,
        strokeStyle: strokeStyle,
        strokeBorder: strokeBorder,
        backgroundStyle: backgroundStyle
      )
      node.drawPayload = .shape(shapePayload)

    case .borderForegroundStyle:
      guard let style = unwrapShapeStyle(value) else { return }
      if case .border(
        let set,
        let placement,
        _,
        let background,
        let blend,
        let blendPhase,
        let sides
      ) = node.layoutBehavior {
        // The paint is not read when a border is measured, so an angle that
        // changes every tick does not invalidate layout.
        node.setLayoutBehaviorPreservingDerivedState(
          .border(
            set,
            placement: placement,
            foreground: BorderEdgeStyle(style),
            background: background,
            blend: blend,
            blendPhase: blendPhase,
            sides: sides
          )
        )
      }

    case .strokeDashPhase:
      guard let phase = value.unwrap(as: Double.self),
        var stroke = AnimatableSnapshot.dashedStroke(of: node)
      else {
        return
      }
      stroke.dashPhase = phase
      AnimatableSnapshot.setStrokeStyle(stroke, on: &node)

    case .shapeTrim:
      guard let interval = value.unwrap(as: AnimatablePair<Double, Double>.self),
        AnimatableSnapshot.shapeStrokeTrim(of: node) != nil,
        var stroke = AnimatableSnapshot.strokeStyle(of: node)
      else {
        return
      }
      // The whole outline goes back to no trim, as a shape resolves it, so a
      // finished draw-on strokes exactly like the untrimmed shape.
      let trim = StrokeTrim(from: interval.first, to: interval.second)
      stroke.trim = trim.isWhole ? nil : trim
      AnimatableSnapshot.setStrokeStyle(stroke, on: &node)

    case .shapeData:
      // The sample was turned into geometry when it was taken
      // (`SampledShapeGeometry`), on the main actor, by the shape itself.
      guard let sampled = value.unwrap(as: SampledShapeGeometry.self),
        case .shape(var payload) = node.drawPayload
      else { return }
      payload.geometry = sampled.geometry
      node.drawPayload = .shape(payload)

    case .clipShapeData(let index):
      guard let sampled = value.unwrap(as: SampledShapeGeometry.self) else { return }
      var drawMetadata = node.drawMetadata
      var clips = drawMetadata.shapeClips
      guard clips.indices.contains(index), clips[index].animatableShape != nil else { return }
      clips[index].geometry = sampled.geometry
      drawMetadata.shapeClips = clips
      node.drawMetadata = drawMetadata

    case .cellPlacement:
      // Parent-relative frames are known only after placement.
      return
    case .textRoll:
      // The roll only decorates a node whose payload is the string it rolls
      // toward; a payload that moved on under an unanimated write keeps its
      // plain draw. The sampled end value (phase 1) clears the decoration.
      guard let roll = value.unwrap(as: TextRollValue.self),
        case .text(let content) = node.drawPayload
      else {
        return
      }
      var drawMetadata = node.drawMetadata
      drawMetadata.textRoll = roll.isRolling && roll.text == content ? roll : nil
      node.drawMetadata = drawMetadata
    }
  }

  /// The value a sample of `slot` is written to a node as.
  ///
  /// A sample of an `Animatable` shape's data is data. The shape turns it
  /// into geometry here, once, on the main actor: this is where `path(in:)`
  /// runs for a sample. Every later write of the sample, including the
  /// re-projection after a late-preference pass, uses that geometry. Any
  /// other slot's sample is written as it is.
  @MainActor
  package static func sampledValue(
    of sample: AnyAnimatable,
    for slot: AnimatableSlot
  ) -> AnyAnimatable {
    guard slot.holdsShapeData,
      let shape = sample.unwrapConforming(to: (any AnimatableShapeValue).self)
    else {
      return sample
    }
    return AnyAnimatable(SampledShapeGeometry(geometry: shape.geometry))
  }

  static func unwrapShapeStyle(_ value: AnyAnimatable) -> AnyShapeStyle? {
    if let color = value.unwrap(as: Color.self) {
      return .color(color)
    }
    if let linear = value.unwrap(as: LinearGradient.self) {
      return .linearGradient(linear)
    }
    if let radial = value.unwrap(as: RadialGradient.self) {
      return .radialGradient(radial)
    }
    if let angular = value.unwrap(as: AngularGradient.self) {
      return .angularGradient(angular)
    }
    if let mesh = value.unwrap(as: MeshGradient.self) {
      return .meshGradient(mesh)
    }
    if let tile = value.unwrap(as: TileStyle.self) {
      return .tileStyle(tile)
    }
    return nil
  }

  private static func applyFrameWidth(_ width: Int, to node: inout ResolvedNode) {
    switch node.layoutBehavior {
    case .frame(_, let height, let alignment):
      node.setLayoutBehaviorPreservingDerivedState(
        .frame(width: width, height: height, alignment: alignment)
      )
    case .flexibleFrame(
      let minWidth, let idealWidth, let maxWidth,
      let minHeight, let idealHeight, let maxHeight,
      let alignment):
      let (newMax, newIdeal, newMin) = replaceFirstFinite(
        width: width,
        dimensions: (maxWidth, idealWidth, minWidth)
      )
      node.setLayoutBehaviorPreservingDerivedState(
        .flexibleFrame(
          minWidth: newMin,
          idealWidth: newIdeal,
          maxWidth: newMax,
          minHeight: minHeight,
          idealHeight: idealHeight,
          maxHeight: maxHeight,
          alignment: alignment
        ))
    case .intrinsic, .stack, .lazyStack, .overlay, .padding, .safeAreaIgnoring, .safeAreaInset,
      .border, .offset, .position, .decoration, .viewThatFits, .custom:
      break
    }
  }

  private static func applyFrameHeight(_ height: Int, to node: inout ResolvedNode) {
    switch node.layoutBehavior {
    case .frame(let width, _, let alignment):
      node.setLayoutBehaviorPreservingDerivedState(
        .frame(width: width, height: height, alignment: alignment)
      )
    case .flexibleFrame(
      let minWidth, let idealWidth, let maxWidth,
      let minHeight, let idealHeight, let maxHeight,
      let alignment):
      let (newMax, newIdeal, newMin) = replaceFirstFinite(
        width: height,
        dimensions: (maxHeight, idealHeight, minHeight)
      )
      node.setLayoutBehaviorPreservingDerivedState(
        .flexibleFrame(
          minWidth: minWidth,
          idealWidth: idealWidth,
          maxWidth: maxWidth,
          minHeight: newMin,
          idealHeight: newIdeal,
          maxHeight: newMax,
          alignment: alignment
        ))
    case .intrinsic, .stack, .lazyStack, .overlay, .padding, .safeAreaIgnoring, .safeAreaInset,
      .border, .offset, .position, .decoration, .viewThatFits, .custom:
      break
    }
  }

  /// Replaces the first `.finite(_)` dimension, searched in max, ideal, then
  /// min order, leaving the other dimensions untouched.
  private static func replaceFirstFinite(
    width value: Int,
    dimensions: (max: ProposedDimension?, ideal: ProposedDimension?, min: ProposedDimension?)
  ) -> (max: ProposedDimension?, ideal: ProposedDimension?, min: ProposedDimension?) {
    if case .finite = dimensions.max {
      return (.finite(value), dimensions.ideal, dimensions.min)
    }
    if case .finite = dimensions.ideal {
      return (dimensions.max, .finite(value), dimensions.min)
    }
    if case .finite = dimensions.min {
      return (dimensions.max, dimensions.ideal, .finite(value))
    }
    return dimensions
  }
}

/// The geometry an `Animatable` shape gave for one animation sample: what a
/// shape-data slot writes to a node. It is a finished value, so it holds no
/// data of its own to animate.
package struct SampledShapeGeometry: Animatable, Equatable, Sendable {
  package var geometry: ShapeGeometry

  package init(geometry: ShapeGeometry) {
    self.geometry = geometry
  }
}
