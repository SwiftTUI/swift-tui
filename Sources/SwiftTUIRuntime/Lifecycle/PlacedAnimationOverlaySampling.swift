@_spi(Testing) package import SwiftTUICore
package import SwiftTUIViews

package enum PlacedAnimationOverlaySampling {
  /// - Parameters:
  ///   - adoption: the tree's co-present pairs, when the caller's
  ///     capture already walked the tree; `nil` walks it here.
  ///   - removalsWithAnimatingBody: the removals whose transition body still
  ///     has an animation of its own in flight. Such a removal is not over
  ///     when its own curve ends.
  ///   - removalBodySnapshot: the placed tree a removal that plays a
  ///     transition body draws on this sample, in place of its frozen
  ///     snapshot; `nil` for a removal without a body. It is asked only for
  ///     a removal that draws on this sample, after its end is decided, so a
  ///     body is laid out, and evaluated when it has to be, once for each
  ///     frame that shows it.
  package static func sample(
    removingNodes: [ViewNodeID: RemovalEntry],
    activeAnimations: [AnimationKey: ActiveAnimation],
    registeredAnimations: [AnimationBox: Animation],
    tree: PlacedNode,
    timestamp: MonotonicInstant,
    surfaceSize: CellSize?,
    adoption: [MatchedGeometryAdoptionPair]? = nil,
    removalsWithAnimatingBody: Set<ViewNodeID> = [],
    removalBodySnapshot: (ViewNodeID, RemovalEntry) -> PlacedNode? = { _, _ in nil }
  ) -> PlacedAnimationOverlaySamplingResult {
    let effectiveSurfaceSize = surfaceSize ?? tree.bounds.size
    let adoptionPairs = adoption ?? MatchedGeometryAdoption.pairs(in: tree)
    // Matched travel ends where its destination rests. Adoption is applied
    // before the matched channel, so a destination that is, or sits inside,
    // an adopted non-source rests at its adopted rect; a target read from
    // the un-adopted baseline would carry that displacement twice.
    let hasMatchedTravel =
      activeAnimations.keys.contains { $0.scope == .matchedGeometry }
      || removingNodes.values.contains { $0.matchedTravel != nil }
    let restingTree =
      hasMatchedTravel && !adoptionPairs.isEmpty
      ? restingPlacement(of: tree, pairs: adoptionPairs) : tree
    let removalResult = sampleRemovalOverlays(
      removingNodes: removingNodes,
      registeredAnimations: registeredAnimations,
      restingTree: restingTree,
      timestamp: timestamp,
      surfaceSize: effectiveSurfaceSize,
      removalsWithAnimatingBody: removalsWithAnimatingBody,
      removalBodySnapshot: removalBodySnapshot
    )
    let insertionResult = sampleInsertionOffsets(
      activeAnimations: activeAnimations,
      registeredAnimations: registeredAnimations,
      tree: tree,
      timestamp: timestamp,
      surfaceSize: effectiveSurfaceSize
    )
    let insertionScaleResult = sampleInsertionScales(
      activeAnimations: activeAnimations,
      registeredAnimations: registeredAnimations,
      timestamp: timestamp
    )
    let matchedResult = sampleMatchedGeometryOffsets(
      activeAnimations: activeAnimations,
      registeredAnimations: registeredAnimations,
      restingTree: restingTree,
      timestamp: timestamp
    )

    var activeCustomStates = insertionResult.customStates
    for (key, state) in matchedResult.customStates {
      activeCustomStates[key] = state
    }
    for (key, state) in insertionScaleResult.customStates {
      activeCustomStates[key] = state
    }

    // Adoption follows a source that is itself in flight: a source with a
    // live matched or insertion offset is drawn away from its baseline rect
    // this frame, and its adoptee should sit on the drawn rect.
    let adoptionOffsets = sampleAdoption(
      tree: tree,
      pairs: adoptionPairs,
      liveOffsets: insertionResult.offsets
        + NestedMatchedGeometryPlacement.localOffsets(
          in: tree, absolute: matchedResult.offsets),
      liveScales: insertionScaleResult.scales
    )

    return PlacedAnimationOverlaySamplingResult(
      snapshot: PlacedAnimationOverlaySnapshot(
        removalOverlays: removalResult.overlays,
        insertionOffsets: insertionResult.offsets,
        insertionScales: insertionScaleResult.scales,
        matchedGeometryOffsets: matchedResult.offsets,
        adoptionOffsets: adoptionOffsets
      ),
      removalCustomStates: removalResult.customStates,
      activeAnimationCustomStates: activeCustomStates,
      completedAnimationKeys: insertionResult.completedKeys + insertionScaleResult.completedKeys
        + matchedResult.completedKeys,
      completedRemovalNodeIDs: removalResult.completedNodeIDs
    )
  }

  /// The time-free adoption channel: each co-present non-source moves onto
  /// its source's rect (`MatchedGeometryAdoption`). Pure in its inputs, so
  /// the controller's capture can run the same pairing without a clock.
  package static func sampleAdoption(
    tree: PlacedNode,
    pairs: [MatchedGeometryAdoptionPair]? = nil,
    liveOffsets: [PlacedAnimationOverlayOffset] = [],
    liveScales: [PlacedAnimationOverlayScale] = []
  ) -> [PlacedAnimationOverlayOffset] {
    let pairs = pairs ?? MatchedGeometryAdoption.pairs(in: tree)
    guard !pairs.isEmpty else { return [] }
    return NestedMatchedGeometryPlacement.offsets(
      in: tree, pairs: pairs, liveOffsets: liveOffsets, liveScales: liveScales)
  }

  /// `tree` with its time-free adoption applied: where every node rests
  /// while nothing is in flight.
  private static func restingPlacement(
    of tree: PlacedNode,
    pairs: [MatchedGeometryAdoptionPair]
  ) -> PlacedNode {
    var offsets: [Identity: PlacedAnimationOverlayOffset] = [:]
    for offset in sampleAdoption(tree: tree, pairs: pairs) {
      offsets[offset.identity] = offset
    }
    return offsets.isEmpty ? tree : translatePlacedNodesByIdentity(tree: tree, offsets: offsets)
  }

  private struct RemovalSamplingResult {
    var overlays: [PlacedRemovalOverlaySnapshot] = []
    var customStates: [ViewNodeID: AnimationState] = [:]
    var completedNodeIDs: [ViewNodeID] = []
  }

  private struct OffsetSamplingResult {
    var offsets: [PlacedAnimationOverlayOffset] = []
    var customStates: [AnimationKey: AnimationState] = [:]
    var completedKeys: [AnimationKey] = []
  }

  private struct ScaleSamplingResult {
    var scales: [PlacedAnimationOverlayScale] = []
    var customStates: [AnimationKey: AnimationState] = [:]
    var completedKeys: [AnimationKey] = []
  }

  /// - Parameter restingTree: the placed tree with its time-free adoption
  ///   applied, where a traveling exit overlay's destination rests.
  private static func sampleRemovalOverlays(
    removingNodes: [ViewNodeID: RemovalEntry],
    registeredAnimations: [AnimationBox: Animation],
    restingTree: PlacedNode,
    timestamp: MonotonicInstant,
    surfaceSize: CellSize,
    removalsWithAnimatingBody: Set<ViewNodeID>,
    removalBodySnapshot: (ViewNodeID, RemovalEntry) -> PlacedNode?
  ) -> RemovalSamplingResult {
    var result = RemovalSamplingResult()

    for (viewNodeID, entry) in removingNodes {
      guard let frozenSnapshot = entry.placedSnapshot,
        let parentId = entry.parentIdentity
      else {
        // Nothing to composite (no frozen placed snapshot or no surviving
        // parent) — and neither can ever appear later, so complete the
        // removal now. A skipped entry would strand `removingNodes` and keep
        // the frame pump armed for the rest of the session.
        result.completedNodeIDs.append(viewNodeID)
        continue
      }

      guard let box = entry.animationBox,
        let animation = registeredAnimations[box]
      else {
        // No animation to drive (no `withAnimation` intent, or the box's
        // registration is gone): the exit is instantaneous — complete the
        // removal on this sample instead of skipping it forever.
        result.completedNodeIDs.append(viewNodeID)
        continue
      }

      let elapsed = entry.startTime.duration(to: timestamp)
      let bodyIsAnimating = removalsWithAnimatingBody.contains(viewNodeID)
      let progress: Double
      if let body = entry.body, !body.hasEffectChannel {
        // A removal that plays only a transition body has no curve of its
        // own. It lasts as long as a value of the body animates, so a body
        // with nothing to interpolate is over on its first sample. The curve
        // is evaluated only to carry matched travel.
        guard bodyIsAnimating else {
          result.completedNodeIDs.append(viewNodeID)
          continue
        }
        if entry.matchedTravel != nil {
          var state = entry.customState
          progress = animation.evaluate(elapsed: elapsed, state: &state) ?? 1
          result.customStates[viewNodeID] = state
        } else {
          progress = 0
        }
      } else {
        var state = entry.customState
        let evaluated = animation.evaluate(elapsed: elapsed, state: &state)
        result.customStates[viewNodeID] = state
        if let evaluated {
          progress = evaluated
        } else if bodyIsAnimating {
          // The effects reached their end. The overlay holds it while the
          // values of the body settle.
          progress = 1
        } else {
          // The exit curve finished. The placed pass owns this removal's single
          // evaluation and completion (the resolved tick no longer evaluates or
          // purges placed removals — 016), so record the node for the controller
          // to purge from `removingNodes`.
          result.completedNodeIDs.append(viewNodeID)
          continue
        }
      }

      // The removal draws on this sample. One that plays a transition body
      // draws that body around the frozen content, as it shows now.
      let placedSnapshot = removalBodySnapshot(viewNodeID, entry) ?? frozenSnapshot

      // The departing view leaves across its OWN edge, so the frozen overlay's
      // size is the basis — not the surface, which would fling a small view a
      // whole screen away in the time it should take to clear its own frame.
      let modifiers = AnimationTransitionOverlay.removalModifiers(
        entry, animation: animation, elapsed: elapsed,
        progress: progress, edgeBasis: placedSnapshot.bounds.size)
      let matchedGeometryOffset = entry.matchedTravel.flatMap { travel in
        matchedRemovalOffset(
          travel: travel,
          overlay: placedSnapshot,
          restingTree: restingTree,
          progress: progress
        )
      }
      result.overlays.append(
        .init(
          parentIdentity: parentId,
          childIndex: entry.childIndex,
          snapshot: placedSnapshot,
          modifiers: modifiers,
          matchedGeometryOffset: matchedGeometryOffset
        )
      )
    }

    return result
  }

  /// The departing matched node's placed delta at `progress`: its frozen
  /// rect inside the exit overlay interpolates toward the live counterpart's
  /// resting rect under the same anchor-space rule as the live side
  /// (`interpolatedMatchedRect`), so the two instances coincide while their
  /// transitions cross-fade. The delta is relative to the frozen rect, where
  /// the overlay already sits; the live side's delta is relative to its
  /// resting rect. `nil` when either rect is missing — the overlay then fades
  /// in place.
  private static func matchedRemovalOffset(
    travel: MatchedRemovalTravel,
    overlay: PlacedNode,
    restingTree: PlacedNode,
    progress: Double
  ) -> PlacedAnimationOverlayOffset? {
    guard
      let fromBounds = AnimationTreeQueries.findBounds(
        in: overlay,
        identity: travel.matchedIdentity
      ),
      let toBounds = AnimationTreeQueries.findBounds(
        in: restingTree,
        identity: travel.destinationIdentity
      )
    else {
      return nil
    }
    let rect = interpolatedMatchedRect(
      from: fromBounds,
      to: toBounds,
      properties: travel.properties,
      anchor: travel.anchor,
      progress: progress
    )
    return .init(
      identity: travel.matchedIdentity,
      dx: SaturatingConversion.subtracting(rect.origin.x, fromBounds.origin.x),
      dy: SaturatingConversion.subtracting(rect.origin.y, fromBounds.origin.y),
      size: travel.properties.contains(.size) ? rect.size : nil
    )
  }

  /// - Parameter surfaceSize: the fallback edge basis for an identity with no
  ///   placed rect in `tree` (it resolved away, or the insertion is being
  ///   sampled against a tree that does not contain it). The node's own placed
  ///   size is preferred — see ``TransitionModifiers/resolvedOffset(edgeBasis:)``.
  private static func sampleInsertionOffsets(
    activeAnimations: [AnimationKey: ActiveAnimation],
    registeredAnimations: [AnimationBox: Animation],
    tree: PlacedNode,
    timestamp: MonotonicInstant,
    surfaceSize: CellSize
  ) -> OffsetSamplingResult {
    var result = OffsetSamplingResult()

    for (key, entry) in activeAnimations {
      guard key.scope == .insertionOffset else { continue }
      guard case .insertionOffset(let from) = entry.kind else { continue }
      guard let animation = registeredAnimations[entry.animationBox] else {
        result.completedKeys.append(key)
        continue
      }

      let elapsed = entry.startTime.duration(to: timestamp)
      var state = entry.customState
      let evaluated = animation.evaluate(
        elapsed: elapsed, state: &state, initialVelocity: entry.initialVelocity)
      result.customStates[key] = state

      guard let progress = evaluated else {
        result.completedKeys.append(key)
        continue
      }

      // The arriving view crosses its OWN edge: it starts one view width (or
      // height) outside the slot it is about to occupy and slides into it.
      let edgeBasis =
        AnimationTreeQueries.findBounds(in: tree, identity: key.identity)?.size
        ?? surfaceSize
      let start = from.resolvedOffset(edgeBasis: edgeBasis)
      result.offsets.append(
        .init(
          identity: key.identity,
          dx: SaturatingConversion.int(
            Double(start.x) * (1.0 - progress), rounding: .toNearestOrAwayFromZero),
          dy: SaturatingConversion.int(
            Double(start.y) * (1.0 - progress), rounding: .toNearestOrAwayFromZero)
        )
      )
    }

    return result
  }

  /// Each offset is the destination's displacement from its resting rect in
  /// `restingTree` (its adopted rect, when adoption moves it).
  private static func sampleMatchedGeometryOffsets(
    activeAnimations: [AnimationKey: ActiveAnimation],
    registeredAnimations: [AnimationBox: Animation],
    restingTree: PlacedNode,
    timestamp: MonotonicInstant
  ) -> OffsetSamplingResult {
    var result = OffsetSamplingResult()

    for (key, entry) in activeAnimations {
      guard key.scope == .matchedGeometry else { continue }
      guard case .matchedGeometry(let fromBounds, let properties, let anchor) = entry.kind else {
        continue
      }
      guard let animation = registeredAnimations[entry.animationBox] else {
        result.completedKeys.append(key)
        continue
      }

      let elapsed = entry.startTime.duration(to: timestamp)
      var state = entry.customState
      let evaluated = animation.evaluate(elapsed: elapsed, state: &state)
      result.customStates[key] = state

      guard let progress = evaluated else {
        result.completedKeys.append(key)
        continue
      }

      guard
        let toBounds = AnimationTreeQueries.findBounds(
          in: restingTree,
          identity: key.identity
        )
      else {
        continue
      }

      let rect = interpolatedMatchedRect(
        from: fromBounds,
        to: toBounds,
        properties: properties,
        anchor: anchor,
        progress: progress
      )
      result.offsets.append(
        .init(
          identity: key.identity,
          dx: SaturatingConversion.subtracting(rect.origin.x, toBounds.origin.x),
          dy: SaturatingConversion.subtracting(rect.origin.y, toBounds.origin.y),
          size: properties.contains(.size) ? rect.size : nil
        )
      )
    }

    return result
  }

  private static func sampleInsertionScales(
    activeAnimations: [AnimationKey: ActiveAnimation],
    registeredAnimations: [AnimationBox: Animation],
    timestamp: MonotonicInstant
  ) -> ScaleSamplingResult {
    var result = ScaleSamplingResult()

    for (key, entry) in activeAnimations {
      guard key.scope == .insertionScale else { continue }
      guard case .insertionScale(let from) = entry.kind else { continue }
      guard let animation = registeredAnimations[entry.animationBox] else {
        result.completedKeys.append(key)
        continue
      }

      let elapsed = entry.startTime.duration(to: timestamp)
      var state = entry.customState
      let evaluated = animation.evaluate(
        elapsed: elapsed, state: &state, initialVelocity: entry.initialVelocity)
      result.customStates[key] = state

      guard let progress = evaluated else {
        result.completedKeys.append(key)
        continue
      }

      result.scales.append(
        .init(
          identity: key.identity,
          scale: from.scale + (1.0 - from.scale) * progress,
          anchor: from.anchor
        )
      )
    }

    return result
  }

  /// The rect a matched node renders at for `progress`, in anchor space:
  /// the anchor point tracks from the source's to the destination's when
  /// `.position` is requested, the size interpolates when `.size` is, and
  /// the origin follows from the two. Position and size round separately,
  /// like the earlier translation-only `dx`/`dy`.
  package static func interpolatedMatchedRect(
    from: CellRect,
    to: CellRect,
    properties: MatchedGeometryProperties,
    anchor: UnitPoint,
    progress: Double
  ) -> CellRect {
    // A non-finite anchor or progress (a custom curve may return NaN) has no
    // interpolated rect; the destination stands in instead of trapping.
    guard anchor.x.isFinite, anchor.y.isFinite, progress.isFinite else {
      return to
    }
    func rounded(_ value: Double) -> Int {
      SaturatingConversion.int(value, rounding: .toNearestOrAwayFromZero)
    }
    func anchorPoint(_ rect: CellRect) -> (x: Double, y: Double) {
      (
        Double(rect.origin.x) + anchor.x * Double(rect.size.width),
        Double(rect.origin.y) + anchor.y * Double(rect.size.height)
      )
    }
    let fromAnchor = anchorPoint(from)
    let toAnchor = anchorPoint(to)
    let tracksPosition = properties.contains(.position)
    let tracksSize = properties.contains(.size)

    let anchorX =
      tracksPosition ? fromAnchor.x + (toAnchor.x - fromAnchor.x) * progress : toAnchor.x
    let anchorY =
      tracksPosition ? fromAnchor.y + (toAnchor.y - fromAnchor.y) * progress : toAnchor.y
    let width =
      tracksSize
      ? Double(from.size.width)
        + Double(SaturatingConversion.subtracting(to.size.width, from.size.width)) * progress
      : Double(to.size.width)
    let height =
      tracksSize
      ? Double(from.size.height)
        + Double(SaturatingConversion.subtracting(to.size.height, from.size.height)) * progress
      : Double(to.size.height)

    let roundedWidth = rounded(width)
    let roundedHeight = rounded(height)
    return CellRect(
      origin: CellPoint(
        x: rounded(anchorX - anchor.x * Double(roundedWidth)),
        y: rounded(anchorY - anchor.y * Double(roundedHeight))
      ),
      size: CellSize(width: max(roundedWidth, 0), height: max(roundedHeight, 0))
    )
  }
}
