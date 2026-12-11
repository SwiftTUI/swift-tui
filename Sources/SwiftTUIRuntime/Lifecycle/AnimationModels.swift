@_spi(Testing) import SwiftTUICore
import SwiftTUIViews

/// Identifies a logical animatable slot on a ``ResolvedNode``.  Each
/// slot maps to a specific writeback destination in ``applyValue``.
///
/// Compound slots (``foregroundShapeStyle``, ``backgroundShapeStyle``,
/// ``borderShapeStyle``, ``shapeFillStyle``, ``shapeStrokeStyle``) carry
/// heterogeneous animatable values — the slot identifies the
/// destination but the wrapped ``AnyAnimatable`` determines the concrete
/// type (Color, LinearGradient, RadialGradient, TileStyle).
///
/// **Where is the slot stored on `ResolvedNode`?** Two separate paths
/// reach the rasterizer:
///
/// - **`.foregroundShapeStyle` / `.backgroundShapeStyle` /
///   `.borderShapeStyle`** — style set by a `.foregroundStyle(_:)` /
///   `.background(_:)` / `.border(_:)` modifier.  Stored on
///   `node.drawMetadata.baseStyle.foregroundStyle` (and friends), or
///   inherited through the environment.  Leaf views like `Text` and
///   `TextFigure` resolve these at paint time.
/// - **`.shapeFillStyle` / `.shapeStrokeStyle`** — style set by a
///   `Shape.fill(_:)` / `Shape.stroke(_:)` / `Shape.strokeBorder(_:)`
///   modifier.  Stored *inside* `node.drawPayload` as
///   `.shape(ShapePayload(operation: .fill(style:mode:)))` (or
///   `.stroke(...)`).  The rasterizer reads this directly and never
///   consults `baseStyle.foregroundStyle` when the shape operation
///   carries a non-nil style.
///
/// These are two independent storage locations for what SwiftUI
/// conceptually treats as "the fill of a shape", and animations
/// targeting one must NOT be confused for the other.  A
/// `Rectangle().fill(LinearGradient(...))` writes to `.shapeFillStyle`;
/// a `Rectangle().foregroundStyle(LinearGradient(...))` writes to
/// `.foregroundShapeStyle`.  Both extract and apply paths here are
/// slot-specific so the two writeback destinations stay separate.
package enum AnimatableSlot: Hashable, Sendable {
  case opacity
  case foregroundShapeStyle
  case tintShapeStyle
  case backgroundShapeStyle
  case borderShapeStyle
  case borderBlendPhase
  case borderForegroundStyle
  case strokeDashPhase
  case shapeTrim
  case padding
  case offset
  case position
  case frameWidth
  case frameHeight
  case shapeFillStyle
  case shapeStrokeStyle
  case shapePath
  /// The custom paths of a node's `clipShape` masks (``ClipMaskPaths``),
  /// which morph as fills of the same shapes do.
  case clipShapePaths
  /// A `Text` node's content-transition roll (`TextRollValue`).
  case textRoll
  case cellPlacement
  /// The `animatableData` of a shape that conforms to `Animatable`, drawn by
  /// a fill or a stroke (an `AnimatableShapeData`). A sample is turned back
  /// into geometry by the shape itself, on the main actor, and written where
  /// a morphed path is written. A shape that does not conform has no such
  /// slot and morphs through ``shapePath``.
  case shapeData
  /// The `animatableData` of the `Animatable` shape of one `clipShape` mask,
  /// by the mask's position among the node's clips. A clip of a shape that
  /// does not conform morphs through ``clipShapePaths``.
  case clipShapeData(Int)
}

extension AnimatableSlot {
  /// Whether the slot holds the data of an `Animatable` shape. Its samples
  /// are data: they become geometry before they reach a node.
  package var holdsShapeData: Bool {
    switch self {
    case .shapeData, .clipShapeData: true
    default: false
    }
  }

  /// Whether the slot is the data of one `clipShape` mask.
  package var isClipShapeData: Bool {
    if case .clipShapeData = self { return true }
    return false
  }
}

/// Keyed identifier for a single active animation.  Carries the view
/// ``Identity`` plus a ``Scope`` discriminator that selects between
/// the tree-slot path, the placed-level insertion paths, the placed-level
/// matched-geometry path, and the body-data path.  Every (identity,
/// scope) pairing can be in flight independently.
package struct AnimationKey: Hashable, Sendable {
  /// Discriminates the per-key payload that lives on ``ActiveAnimation``
  /// and selects which apply path consumes it. The cases have the names of
  /// the cases of ``AnimationKind``.
  package enum Scope: Hashable, Sendable {
    /// One ``AnimatableSlot`` of the node. Each sample is written to that
    /// slot of the resolved tree.
    case treeSlot(AnimatableSlot)
    /// A transition-driven insertion offset animation (placed level).
    case insertionOffset
    /// A transition-driven insertion scale animation (placed level).
    case insertionScale
    /// A matched-geometry translation animation (placed level).
    case matchedGeometry
    /// The `animatableData` of a view or a view modifier that conforms to
    /// `Animatable`, by the site's position at the identity
    /// (`AnimatableValueSite.ordinal`). The sample is not written to any
    /// tree: the site's body is evaluated with it.
    case bodyData(ordinal: Int)
  }

  package var identity: Identity
  package var scope: Scope

  package init(identity: Identity, scope: Scope) {
    self.identity = identity
    self.scope = scope
  }

  /// Convenience initializer for the tree-slot scope, preserving the
  /// pre-Phase-4 call shape `AnimationKey(identity:slot:)` at every
  /// historic call site.
  package init(identity: Identity, slot: AnimatableSlot) {
    self.identity = identity
    self.scope = .treeSlot(slot)
  }

  /// The key of the value animation of `site`.
  package init(site: AnimatableValueSite) {
    identity = site.identity
    scope = .bodyData(ordinal: site.ordinal)
  }

  /// Whether the key names the value animation of an `Animatable` view or
  /// modifier.
  package var isValue: Bool {
    if case .bodyData = scope { return true }
    return false
  }
}
