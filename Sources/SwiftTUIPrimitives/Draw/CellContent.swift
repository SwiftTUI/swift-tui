/// A terminal glyph with independently optional foreground and background colors.
///
/// Use this value with ``CanvasContext/setCell(_:at:)`` or ``TileStyle/Pattern``.
/// An omitted color inherits the corresponding paint from the canvas or tile.
public struct CellContent: Equatable, Sendable {
  /// The glyph written into the terminal cell.
  public var character: Character

  /// Optional foreground color for the glyph.
  public var foreground: Color?

  /// Optional background color for the cell.
  public var background: Color?

  public init(
    character: Character = " ",
    foreground: Color? = nil,
    background: Color? = nil
  ) {
    self.character = character
    self.foreground = foreground
    self.background = background
  }
}

/// The original name for ``CellContent``.
@available(*, deprecated, renamed: "CellContent")
public typealias CanvasCell = CellContent
