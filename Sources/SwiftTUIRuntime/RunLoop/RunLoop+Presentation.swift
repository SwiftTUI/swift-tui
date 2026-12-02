import SwiftTUICore
import SwiftTUIViews

package enum PresentationSurfaceRoleError: Error, Equatable, Sendable {
  case missingTerminalCommandSurface
  case missingRasterPresentationSurface
}

extension RunLoop {
  package var usesTerminalCursorForTextInput: Bool {
    runtimeConfiguration.output == .tui
      && presentationSurface is any TerminalCursorFocusPresentationSurface
  }

  package func presentCommittedFrame(
    _ artifacts: FrameArtifacts,
    damage: PresentationDamage?,
    geometry: HostGeometryStamp? = nil
  ) throws -> TerminalPresentationMetrics {
    if runtimeConfiguration.output == .json {
      return try presentJSONFrame(
        artifacts,
        focusedIdentity: focusTracker.currentFocusIdentity
      )
    }

    func present() throws -> PresentationMetrics {
      try presentSurfaceFrame(artifacts, damage: damage, geometry: geometry)
    }
    guard runtimeConfiguration.output == .tui,
      let terminal = presentationSurface as? any TerminalCursorFocusPresentationSurface
    else { return try present() }

    let point: CellPoint?
    if runtimeConfiguration.cursorFollowsFocus {
      point = AccessibilityRuntimePolicy().focusedCursorPoint(
        in: artifacts.semanticSnapshot, focusedIdentity: focusTracker.currentFocusIdentity)
    } else {
      point = focusedTextInputCaret(in: artifacts.semanticSnapshot)
      // On leaving a text input, hide its caret once.
      guard point != nil || terminalCursorFocusShowsCursor else { return try present() }
    }
    let metrics = try terminal.withCursorFocus(at: point, presenting: present)
    terminalCursorFocusShowsCursor = point != nil
    return metrics
  }

  private func presentSurfaceFrame(
    _ artifacts: FrameArtifacts, damage: PresentationDamage?, geometry: HostGeometryStamp?
  ) throws -> PresentationMetrics {
    if let semanticHostFrameSurface =
      presentationSurface as? any SemanticHostFramePresentationSurface
    {
      let sequence = nextSemanticHostFrameSequence
      nextSemanticHostFrameSequence &+= 1
      var frame = SemanticHostFrame(
        sequence: sequence,
        raster: artifacts.rasterSurface,
        semantics: semanticSnapshotWithScrollOffsets(artifacts.semanticSnapshot),
        focusedIdentity: focusTracker.currentFocusIdentity,
        rasterDamage: damage,
        preferredLayoutSize: preferredHostLayoutSize(for: artifacts)
      )
      frame.hostGeometryStamp = geometry
      return try semanticHostFrameSurface.present(frame)
    } else if let damageAwareHost = presentationSurface as? any DamageAwarePresentationSurface {
      return try damageAwareHost.present(
        artifacts.rasterSurface,
        damage: damage
      )
    } else if let rasterSurface = presentationSurface as? any RasterPresentationSurface {
      return try rasterSurface.present(artifacts.rasterSurface)
    } else {
      throw PresentationSurfaceRoleError.missingRasterPresentationSurface
    }
  }

  /// Returns the snapshot with each scroll route's `contentOffset` populated
  /// from the live scroll-position registry, so every `SemanticHostFrame` host
  /// (web, Android, native SwiftUI) can publish per-region scroll-extent
  /// metadata: viewport rect, live offset, and content size. Hosts use it for
  /// scroll-chaining (web) and may use it for native nested-scroll routing.
  /// Returns the snapshot unchanged when it has no scrollable regions. Applied
  /// only on the `SemanticHostFrame` presentation path; the stored/committed
  /// snapshot is left untouched so frame-reuse equality is unaffected. See
  /// `docs/proposals/EMBEDDED_WEB_SCROLL_CHAINING.md` and
  /// `docs/plans/2026-06-19-001-cross-host-scrolling-plan.md` in the
  /// coordination root.
  private func semanticSnapshotWithScrollOffsets(
    _ snapshot: SemanticSnapshot
  ) -> SemanticSnapshot {
    var enriched = snapshot
    enriched.accessibilityActionResponse = latestAccessibilityActionResponse
    guard !snapshot.scrollRoutes.isEmpty else { return enriched }
    enriched.scrollRoutes = localScrollPositionRegistry.routesWithCurrentOffsets(
      snapshot.scrollRoutes
    )
    return enriched
  }

  /// The focused text input's caret cell. A SecureField withholds its
  /// `textInput` value but still anchors the cursor at its caret.
  private func focusedTextInputCaret(
    in semanticSnapshot: SemanticSnapshot
  ) -> CellPoint? {
    guard let focusedIdentity = focusTracker.currentFocusIdentity,
      let node = semanticSnapshot.accessibilityNodes.first(where: {
        ($0.actionIdentity ?? $0.identity) == focusedIdentity
      }),
      node.textInput != nil || node.role == .secureField
    else {
      return nil
    }
    return node.cursorAnchor
  }

  private func presentJSONFrame(
    _ artifacts: FrameArtifacts,
    focusedIdentity: Identity?
  ) throws -> TerminalPresentationMetrics {
    let output = JSONFrameRenderer().render(
      surface: artifacts.rasterSurface,
      semanticSnapshot: artifacts.semanticSnapshot,
      focusedIdentity: focusedIdentity
    )
    guard
      let terminalCommandSurface =
        presentationSurface as? any TerminalCommandPresentationSurface
    else {
      throw PresentationSurfaceRoleError.missingTerminalCommandSurface
    }
    try terminalCommandSurface.write(output)
    return metrics(forWrittenOutput: output)
  }

  private func metrics(
    forWrittenOutput output: String
  ) -> TerminalPresentationMetrics {
    let bytesWritten = output.utf8.count
    let linesTouched = output.utf8.reduce(0) { partial, byte in
      partial + (byte == 0x0A ? 1 : 0)
    }
    return TerminalPresentationMetrics(
      bytesWritten: bytesWritten,
      linesTouched: linesTouched,
      cellsChanged: max(0, bytesWritten - linesTouched),
      strategy: .fullRepaint
    )
  }
}

private func preferredHostLayoutSize(
  for artifacts: FrameArtifacts
) -> CellSize? {
  preferredWindowContentSize(
    resolved: artifacts.resolvedTree,
    measured: artifacts.measuredTree
  )
}

private func preferredWindowContentSize(
  resolved: ResolvedNode,
  measured: MeasuredNode
) -> CellSize? {
  if resolved.typeDiscriminator == ObjectIdentifier(WindowHostLayout.self) {
    let childMeasurements = measured.childMeasurements
    guard !childMeasurements.isEmpty else {
      return measured.measuredSize
    }

    return childMeasurements.reduce(into: CellSize.zero) { partial, child in
      partial.width = max(partial.width, child.measuredSize.width)
      partial.height = max(partial.height, child.measuredSize.height)
    }
  }

  for (resolvedChild, measuredChild) in zip(resolved.children, measured.childMeasurements) {
    if let size = preferredWindowContentSize(
      resolved: resolvedChild,
      measured: measuredChild
    ) {
      return size
    }
  }

  return nil
}
