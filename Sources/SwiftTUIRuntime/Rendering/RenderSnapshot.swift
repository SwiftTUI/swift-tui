/// Public committed-frame product for one-shot rendering.
///
/// `RenderSnapshot` is the stable inspection surface for previews, snapshots,
/// diagnostics, and host adapters. The phase trees used to build it remain
/// package-only implementation detail.
public struct RenderSnapshot: Equatable, Sendable {
  public var rasterSurface: RasterSurface
  public var semanticSnapshot: SemanticSnapshot
  /// The rows that differ from the renderer's previous frame. A host that
  /// shows every frame of this renderer can repaint only these rows.
  public var hostDamage: HostDamage?
  public var diagnostics: FrameDiagnostics
  package var phaseArtifacts: FrameArtifacts?

  public init(
    rasterSurface: RasterSurface,
    semanticSnapshot: SemanticSnapshot,
    hostDamage: HostDamage? = nil,
    diagnostics: FrameDiagnostics = .init()
  ) {
    self.rasterSurface = rasterSurface
    self.semanticSnapshot = semanticSnapshot
    self.hostDamage = hostDamage
    self.diagnostics = diagnostics
    phaseArtifacts = nil
  }

  package init(artifacts: FrameArtifacts) {
    rasterSurface = artifacts.rasterSurface
    semanticSnapshot = artifacts.semanticSnapshot
    hostDamage = artifacts.artifactDamage.map { HostDamage($0) }
    diagnostics = artifacts.diagnostics
    phaseArtifacts = artifacts
  }

  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.rasterSurface == rhs.rasterSurface
      && lhs.semanticSnapshot == rhs.semanticSnapshot
      && lhs.hostDamage == rhs.hostDamage
  }
}

extension RenderSnapshot {
  package var resolvedTree: ResolvedNode {
    requirePhaseArtifacts().resolvedTree
  }

  package var measuredTree: MeasuredNode {
    requirePhaseArtifacts().measuredTree
  }

  package var placedTree: PlacedNode {
    requirePhaseArtifacts().placedTree
  }

  package var drawTree: DrawNode {
    requirePhaseArtifacts().drawTree
  }

  package var commitEffects: CommitEffects {
    requirePhaseArtifacts().commitEffects
  }

  package var drawnIdentities: Set<Identity> {
    requirePhaseArtifacts().drawnIdentities
  }

  private func requirePhaseArtifacts() -> FrameArtifacts {
    guard let phaseArtifacts else {
      preconditionFailure("This RenderSnapshot was not produced by DefaultRenderer.")
    }
    return phaseArtifacts
  }
}

extension FrameArtifacts {
  package var renderSnapshot: RenderSnapshot {
    RenderSnapshot(artifacts: self)
  }
}
