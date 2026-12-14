import SwiftTUICore
import SwiftTUIViews

enum AnimationTransitionOverlay {
  typealias ResolvedInjection = (childIndex: Int, snapshot: ResolvedNode)

  /// Interpolates from a starting opacity toward removal modifiers.
  ///
  /// `progress == 0` means the removal is just starting from the displayed
  /// state; `progress == 1` means the removal reached the target modifiers.
  /// - Parameter edgeBasis: the box an edge-relative `move` is measured
  ///   against — the departing view's own frozen placed size on the placed
  ///   path, the render surface on the pre-layout resolved fallback. See
  ///   ``TransitionModifiers/resolvedOffset(edgeBasis:)``.
  static func interpolatedRemovalModifiers(
    from startOpacity: Double,
    startScale: TransitionScaleEffect? = nil,
    to target: TransitionModifiers,
    progress: Double,
    edgeBasis: CellSize? = nil
  ) -> TransitionModifiers {
    var result = TransitionModifiers.identity
    if let targetOpacity = target.opacity {
      result.opacity = startOpacity + (targetOpacity - startOpacity) * progress
    }
    if target.hasOffsetEffect {
      let targetOffset = target.resolvedOffset(edgeBasis: edgeBasis)
      // A spring overshoots past 1, so an extreme offset saturates.
      result.offsetX = SaturatingConversion.int(
        Double(targetOffset.x) * progress, rounding: .toNearestOrAwayFromZero)
      result.offsetY = SaturatingConversion.int(
        Double(targetOffset.y) * progress, rounding: .toNearestOrAwayFromZero)
    }
    if let targetScale = target.scale
      ?? startScale.map({
        TransitionScaleEffect(scale: 1.0, anchor: $0.anchor)
      })
    {
      let initial = startScale ?? TransitionScaleEffect(scale: 1.0, anchor: targetScale.anchor)
      result.scale = TransitionScaleEffect(
        scale: initial.scale + (targetScale.scale - initial.scale) * progress,
        anchor: UnitPoint(
          x: initial.anchor.x + (targetScale.anchor.x - initial.anchor.x) * progress,
          y: initial.anchor.y + (targetScale.anchor.y - initial.anchor.y) * progress)
      )
    }
    return result
  }

  /// Sample the four independent axes of a departing transition. A push's
  /// offset can keep moving forward while its opacity reverses.
  static func removalSample(
    _ entry: RemovalEntry, animation: Animation, elapsed: Duration, progress: Double,
    edgeBasis: CellSize?, readingVelocity: Bool = false
  ) -> TransitionEffectSample {
    let target = entry.transition.removalModifiers()
    let offset = target.resolvedOffset(edgeBasis: edgeBasis)
    func sample(_ start: TransitionScalarSample?, from: Double, to: Double)
      -> TransitionScalarSample
    {
      (start ?? .init(value: from)).sample(
        toward: to, animation: animation, elapsed: elapsed,
        state: entry.customState, progress: progress, readingVelocity: readingVelocity)
    }
    var result = TransitionEffectSample()
    if target.opacity != nil || entry.handoff.opacity != nil {
      result.opacity = sample(
        entry.handoff.opacity, from: entry.startOpacity, to: target.opacity ?? 1)
    }
    if target.hasOffsetEffect || entry.handoff.x != nil {
      result.x = sample(entry.handoff.x, from: 0, to: Double(offset.x))
      result.y = sample(entry.handoff.y, from: 0, to: Double(offset.y))
    }
    if target.scale != nil || entry.startScale != nil {
      result.scale = sample(
        entry.handoff.scale, from: entry.startScale?.scale ?? 1,
        to: target.scale?.scale ?? 1)
    }
    return result
  }

  static func removalModifiers(
    _ entry: RemovalEntry, animation: Animation, elapsed: Duration, progress: Double,
    edgeBasis: CellSize?
  ) -> TransitionModifiers {
    var modifiers = interpolatedRemovalModifiers(
      from: entry.startOpacity, startScale: entry.startScale,
      to: entry.transition.removalModifiers(), progress: progress, edgeBasis: edgeBasis)
    guard entry.handoff.opacity != nil || entry.handoff.x != nil || entry.handoff.scale != nil
    else {
      return modifiers
    }
    let sample = removalSample(
      entry, animation: animation, elapsed: elapsed, progress: progress,
      edgeBasis: edgeBasis)
    modifiers.opacity = sample.opacity?.value
    modifiers.offsetX = sample.x.map {
      SaturatingConversion.int($0.value, rounding: .toNearestOrAwayFromZero)
    }
    modifiers.offsetY = sample.y.map {
      SaturatingConversion.int($0.value, rounding: .toNearestOrAwayFromZero)
    }
    if let scale = sample.scale { modifiers.scale?.scale = scale.value }
    return modifiers
  }

  /// Builds the resolved-level fallback snapshot for a removal overlay.
  ///
  /// This keeps transient marking coupled to modifier application so callers
  /// cannot accidentally re-inject a semantic/lifecycle-visible removal clone.
  static func resolvedRemovalSnapshot(
    from snapshot: ResolvedNode,
    applying modifiers: TransitionModifiers
  ) -> ResolvedNode {
    var copy = snapshot
    markTransient(&copy)
    applyTransitionModifiersRecursively(modifiers, to: &copy)
    return copy
  }

  /// Walks the current tree and injects removal snapshots at their previous
  /// parent identity and child index. If the previous index exceeds the
  /// current children count, the snapshot is appended at the end.
  static func injectResolvedRemovals(
    into tree: ResolvedNode,
    injectionsByParent: [Identity: [ResolvedInjection]]
  ) -> ResolvedNode {
    var node = tree
    // Recurse first so child injections happen before parent-level
    // splicing; this preserves the visual order of nested removals.
    var children = node.children.map { child in
      injectResolvedRemovals(into: child, injectionsByParent: injectionsByParent)
    }
    if let injections = injectionsByParent[node.identity] {
      let sorted = injections.sorted { $0.childIndex < $1.childIndex }
      for injection in sorted {
        let insertIndex = min(injection.childIndex, children.count)
        children.insert(injection.snapshot, at: insertIndex)
      }
    }
    node.children = children
    return node
  }

  private static func markTransient(_ node: inout ResolvedNode) {
    node.isTransient = true
    node.structuralEdgeRole = .transientRemovalOverlay
    node.surfaceComposition.role = .transientRemovalOverlay
    var children = node.children
    for i in children.indices {
      markTransient(&children[i])
    }
    node.setChildrenPreservingDerivedState(children)
  }

  /// Applies transition modifiers to the overlay subtree root.
  ///
  /// Opacity applies at the root only: draw extraction multiplies every
  /// ancestor's factor into descendant commands (the multiplicative opacity
  /// cascade), so a root write fades the whole overlay subtree exactly once —
  /// a recursive write here would square the fade. Offset applies only at the
  /// subtree root, either by rewriting an intrinsic root, composing with an
  /// existing offset, or wrapping non-offset layout in a stable private
  /// offset node.
  private static func applyTransitionModifiersRecursively(
    _ modifiers: TransitionModifiers,
    to node: inout ResolvedNode
  ) {
    if let opacity = modifiers.opacity {
      var drawMetadata = node.drawMetadata
      let base = drawMetadata.baseStyle.explicitOpacity ?? 1.0
      drawMetadata.baseStyle.explicitOpacity = base * opacity
      node.drawMetadata = drawMetadata
    }

    let offsetX = modifiers.offsetX ?? 0
    let offsetY = modifiers.offsetY ?? 0
    guard offsetX != 0 || offsetY != 0 else { return }

    switch node.layoutBehavior {
    case .intrinsic:
      node.layoutBehavior = .offset(x: offsetX, y: offsetY)

    case .offset(let existingX, let existingY):
      node.setLayoutBehaviorPreservingDerivedState(
        .offset(x: existingX + offsetX, y: existingY + offsetY)
      )

    case .stack, .lazyStack, .overlay, .padding, .safeAreaIgnoring, .safeAreaInset, .border, .frame,
      .position, .flexibleFrame, .decoration, .viewThatFits, .custom:
      // The freshly built wrapper is unstamped, and the ancestor install at
      // the top of this function preserves derived state — so an overlay
      // subtree can carry `subtreeRuntimeNodeIDsStamped == true` parents
      // above this unstamped node.  That is tolerated because overlay trees
      // feed the frame tail only and never re-enter graph applies; do not
      // route an overlay-derived tree back into `ViewNode.apply`.
      let wrapperIdentity = Identity(
        components: node.identity.components + ["__transitionOffset"]
      )
      var wrapped = ResolvedNode(
        identity: wrapperIdentity,
        structuralEdgeRole: .transientRemovalOverlay,
        kind: .view(.transitionOffset),
        children: [node],
        environmentSnapshot: node.environmentSnapshot,
        transactionSnapshot: node.transactionSnapshot,
        layoutBehavior: .offset(x: offsetX, y: offsetY),
        surfaceComposition: .init(role: .transientRemovalOverlay)
      )
      wrapped.isTransient = node.isTransient
      node = wrapped
    }
  }
}
