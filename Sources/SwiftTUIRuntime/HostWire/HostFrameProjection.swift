import SwiftTUICore

/// The host-neutral **serialization seam** for a ``SemanticFrame``.
///
/// The browser host and the Android host get a committed frame on one wire,
/// which `HostWireFrameEncoder` writes. The wire carries a
/// defined **subset** of a frame. `HostWireSchema` records which keys carry
/// each stored property of this type. Of ``semantics`` the wire carries what
/// ``HostWireFrameModel`` reads: the accessibility nodes, the announcements,
/// the action response, the focus request, the paragraphs, the scroll routes,
/// the focus indicator, and the drag regions, which are the interaction regions
/// that capture on press. The other records of `SemanticSnapshot` route input
/// or serve diagnostics, and no host gets them. No test asks for a decision
/// when `SemanticSnapshot` gets a new property.
///
/// The projection carries values untransformed. ``HostWireFrameModel`` reads
/// it and derives each emitted value once per frame, and the encoder writes
/// the model. So a frame has one way to the wire, and a new field has one
/// place where it can be forgotten. The projection keeps the full
/// ``semantics`` snapshot and not a copy of the subset.
///
/// `package`-scoped: an internal intermediate, never part of the public API of
/// a host.
package struct HostFrameProjection: Equatable, Sendable {
  package var hostGeometryStamp: HostGeometryStamp?
  /// Monotonic producer sequence; hosts use it to detect stale async work.
  package var sequence: SemanticFrameSequence

  /// The committed raster surface (size, cells, image attachments).
  package var raster: RasterSurface

  /// The measured pre-minimum window content size, for hosts negotiating with an
  /// outer layout system. `nil` when unavailable.
  package var preferredLayoutSize: CellSize?

  /// The frame's semantic snapshot. Carried whole so the shared
  /// ``HostWireFrameModel`` can derive the host-serialized surface
  /// (accessibility nodes, announcements, scroll routes, the focus indicator)
  /// from it once per frame.
  package var semantics: SemanticSnapshot

  /// The focused identity, for per-node `isFocused` attribution.
  package var focusedIdentity: Identity?

  /// Per-frame raster damage relative to the previous committed frame.
  package var rasterDamage: HostDamage?

  /// Projects `frame` for host serialization. The single seam through which the
  /// host wire reads frame and semantic data.
  package init(_ frame: SemanticFrame) {
    hostGeometryStamp = frame.hostGeometryStamp
    sequence = frame.sequence
    raster = frame.raster
    preferredLayoutSize = frame.preferredLayoutSize
    semantics = frame.semantics
    focusedIdentity = frame.focusedIdentity
    rasterDamage = frame.rasterDamage
  }
}

extension SemanticFrame {
  /// The host serialization projection of this frame. See ``HostFrameProjection``.
  package var hostProjection: HostFrameProjection {
    HostFrameProjection(self)
  }
}
