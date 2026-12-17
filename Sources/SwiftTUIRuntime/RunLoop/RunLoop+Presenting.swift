import SwiftTUICore
import SwiftTUIViews

package enum HostRoleError: Error, Equatable, Sendable {
  case missingTerminalCommandHost
  case missingRasterHost
}

extension RunLoop {
  package var usesTerminalCursorForTextInput: Bool {
    runtimeConfiguration.output == .tui
      && host is any TerminalCursorFocusHost
  }

  package func presentCommittedFrame(
    _ artifacts: FrameArtifacts,
    damage: HostDamage?,
    geometry: HostGeometryStamp? = nil
  ) throws -> HostOutputMetrics {
    if runtimeConfiguration.output == .json {
      return try presentJSONFrame(
        artifacts,
        focusedIdentity: focusTracker.currentFocusIdentity
      )
    }

    func present() throws -> HostOutputMetrics {
      try presentSurfaceFrame(artifacts, damage: damage, geometry: geometry)
    }
    guard runtimeConfiguration.output == .tui,
      let terminal = host as? any TerminalCursorFocusHost
    else { return try present() }

    let point: CellPoint?
    if let focus = focusTracker.currentFocusIdentity,
      liveKeyHandlerRegistry.textEditor(identity: focus)?.panelActive == true
    {
      // The prompt renders its own insertion marker while borrowing focus.
      point = nil
    } else if runtimeConfiguration.cursorFollowsFocus {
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
    _ artifacts: FrameArtifacts, damage: HostDamage?, geometry: HostGeometryStamp?
  ) throws -> HostOutputMetrics {
    if let semanticFrameHost =
      host as? any SemanticFrameHost
    {
      let sequence = nextSemanticFrameSequence
      nextSemanticFrameSequence = sequence.next
      var frame = SemanticFrame(
        sequence: sequence,
        raster: artifacts.rasterSurface,
        semantics: semanticSnapshotWithScrollOffsets(artifacts.semanticSnapshot),
        focusedIdentity: focusTracker.currentFocusIdentity,
        rasterDamage: damage,
        preferredLayoutSize: preferredHostLayoutSize(for: artifacts)
      )
      frame.hostGeometryStamp = geometry
      return try semanticFrameHost.present(frame)
    } else if let damageAwareHost = host as? any DamageAwareHost {
      return try damageAwareHost.present(
        artifacts.rasterSurface,
        damage: damage
      )
    } else if let rasterHost = host as? any RasterHost {
      return try rasterHost.present(artifacts.rasterSurface)
    } else {
      throw HostRoleError.missingRasterHost
    }
  }

  /// Returns the snapshot with each scroll route's `contentOffset` populated
  /// from the live scroll-position registry. The browser uses the viewport
  /// rectangle, live offset and content size for scroll chaining.
  /// Returns the snapshot unchanged when it has no scrollable regions. Applied
  /// only when a `SemanticFrame` is presented; the stored/committed
  /// snapshot is left untouched so frame-reuse equality is unaffected.
  private func semanticSnapshotWithScrollOffsets(
    _ snapshot: SemanticSnapshot
  ) -> SemanticSnapshot {
    var enriched = snapshot
    enriched.accessibilityActionResponse = latestAccessibilityActionResponse
    enriched.browserEditing = browserEditingSnapshot(for: snapshot)
    if host is any TerminalReaderResponseReceiving {
      for node in snapshot.accessibilityNodes {
        guard let identity = node.actionIdentity,
          node.role == .textEditor || node.role == .textField || node.role == .secureField,
          let editor = liveKeyHandlerRegistry.textEditor(identity: identity)
        else { continue }
        enriched.readerVersions[identity] = editor.draftVersion
      }
    }
    guard !snapshot.scrollRoutes.isEmpty else { return enriched }
    enriched.scrollRoutes = liveScrollPositionRegistry.routesWithCurrentOffsets(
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
    if let viewport = semanticSnapshot.textInputViewports[focusedIdentity],
      let point = node.cursorAnchor, !viewport.clippedViewportRect.contains(point)
    {
      return nil
    }
    return node.cursorAnchor
  }

  private func presentJSONFrame(
    _ artifacts: FrameArtifacts,
    focusedIdentity: Identity?
  ) throws -> HostOutputMetrics {
    let output = JSONFrameRenderer().render(
      surface: artifacts.rasterSurface,
      semanticSnapshot: artifacts.semanticSnapshot,
      focusedIdentity: focusedIdentity
    )
    guard
      let terminalCommandHost =
        host as? any TerminalCommandHost
    else {
      throw HostRoleError.missingTerminalCommandHost
    }
    try terminalCommandHost.writeInvalidatingBaseline(output)
    return metrics(forWrittenOutput: output)
  }

  private func metrics(
    forWrittenOutput output: String
  ) -> HostOutputMetrics {
    let bytesWritten = output.utf8.count
    let linesTouched = output.utf8.reduce(0) { partial, byte in
      partial + (byte == 0x0A ? 1 : 0)
    }
    return HostOutputMetrics(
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
