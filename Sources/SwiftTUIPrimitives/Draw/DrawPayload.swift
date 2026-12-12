/// What a node gives the draw phase to paint.
///
/// A resolved node carries the payload to its placed node, and the draw phase
/// reads it there. A draw node has no payload: it has draw commands.
///
/// A payload has three equality relations. `LayoutBehavior` has the same three
/// under the same names.
///
/// - `==` is full equality. The draw and raster phases and the memo gate use
///   it.
/// - `isEquivalentForMeasurement(to:)` is true when the two payloads cannot
///   measure differently. It ignores what only the draw phase reads, so that
///   the measurement cache survives a change of drawn content.
/// - `isEquivalentForPlacement(to:)` is true when a retained placed node can
///   stand for the new one. For a payload this is `==`, because a placed node
///   carries its payload to the draw phase.
///
/// The payload types inside the cases, such as `ListPayload`, have `==` and
/// `isEquivalentForMeasurement(to:)`. They need no placement relation of their
/// own, because the placement relation of the whole payload is `==`.
@_spi(Testing) public indirect enum DrawPayload: Equatable, Sendable {
  case none
  case text(String)
  case textFigure(TextFigurePayload)
  case richText(RichTextPayload)
  case image(ImagePayload)
  case shape(ShapePayload)
  case rule(StrokeStyle?)
  case list(ListPayload)
  case table(TablePayload)
  case canvas(CanvasPayload)
  case foreignSurface(any ForeignSurfacePayload)
}

extension DrawPayload {
  // The switch has no `default`: a new case does not compile until it has an
  // arm here. With a `default`, a new case would compile and a value of it
  // would be unequal to itself.
  public static func == (lhs: DrawPayload, rhs: DrawPayload) -> Bool {
    switch lhs {
    case .none:
      guard case .none = rhs else { return false }
      return true
    case .text(let lhsContent):
      guard case .text(let rhsContent) = rhs else { return false }
      return lhsContent == rhsContent
    case .textFigure(let lhsPayload):
      guard case .textFigure(let rhsPayload) = rhs else { return false }
      return lhsPayload == rhsPayload
    case .richText(let lhsPayload):
      guard case .richText(let rhsPayload) = rhs else { return false }
      return lhsPayload == rhsPayload
    case .image(let lhsPayload):
      guard case .image(let rhsPayload) = rhs else { return false }
      return lhsPayload == rhsPayload
    case .shape(let lhsPayload):
      guard case .shape(let rhsPayload) = rhs else { return false }
      return lhsPayload == rhsPayload
    case .rule(let lhsStyle):
      guard case .rule(let rhsStyle) = rhs else { return false }
      return lhsStyle == rhsStyle
    case .list(let lhsPayload):
      guard case .list(let rhsPayload) = rhs else { return false }
      return lhsPayload == rhsPayload
    case .table(let lhsPayload):
      guard case .table(let rhsPayload) = rhs else { return false }
      return lhsPayload == rhsPayload
    case .canvas(let lhsPayload):
      guard case .canvas(let rhsPayload) = rhs else { return false }
      return lhsPayload == rhsPayload
    case .foreignSurface(let lhsPayload):
      guard case .foreignSurface(let rhsPayload) = rhs else { return false }
      return lhsPayload.grid == rhsPayload.grid
    }
  }

  /// Whether a retained placed node that carries `other` can stand for a node
  /// that carries this payload.
  ///
  /// This is `==`. A placed node carries its payload to the draw phase, so a
  /// difference that only the draw phase reads must still refuse the retained
  /// node. `ResolvedNode.placementEquivalence` relies on this: after this
  /// relation holds, it treats the payload that `PlacedNode` mirrors as
  /// unchanged.
  package func isEquivalentForPlacement(
    to other: Self
  ) -> Bool {
    self == other
  }
}
