extension Text {
  /// Marks independent text as a paragraph for accessibility.
  ///
  /// The paragraph keeps its authored wrapping, placement and spacing.
  /// Ordinary text and explicit newlines do not imply paragraph boundaries.
  public func paragraph() -> some View {
    var text = self
    text.semanticMetadata.isParagraph = true
    return text
  }
}
