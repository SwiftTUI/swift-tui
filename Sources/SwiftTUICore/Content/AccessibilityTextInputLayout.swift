/// Convert the source selection from grapheme boundaries to UTF-16 offsets.
/// Display-only characters, including the synthetic caret, never enter the source text.
package func accessibilityTextInput(_ source: TextInputAccessibilityText) -> AccessibilityTextInput
{
  let head = source.text.prefix(max(0, source.head)).utf16.count
  let anchor =
    source.anchor == source.head
    ? head : source.text.prefix(max(0, source.anchor)).utf16.count
  return AccessibilityTextInput(
    selection: min(anchor, head)..<max(anchor, head), insertionOffset: head)
}

/// Map the protected text leaf's source selection through the placement
/// used for paint. All public offsets are UTF-16 and all bounds are in the
/// screen coordinate system. The reveal anchor remains unclipped so a
/// cursor command can bring an off-screen row back into view.
func placedTextInput(
  _ presentation: TextInputLayoutContent, viewport: TextInputViewport,
  exposesSource: Bool
) -> TextInputAccessibilityEntry {
  let bounds = viewport.contentBounds
  let map = presentation.layout(width: bounds.size.width)
  let selection = presentation.selection
  func localCell(_ position: TextInputPosition) -> CellPoint {
    presentation.isField
      ? map.caretPoint(for: position)
      : map.caretCell(for: position, width: bounds.size.width)
  }

  func toScreen(_ point: CellPoint) -> CellPoint {
    .init(
      x: SaturatingConversion.adding(bounds.origin.x, point.x),
      y: SaturatingConversion.adding(bounds.origin.y, point.y))
  }
  let local = localCell(selection.headPosition)
  let caret = toScreen(local)
  guard exposesSource else {
    return TextInputAccessibilityEntry(anchor: caret, textInput: nil)
  }
  let head = map.utf16Offset(for: selection.head)
  let anchor = map.utf16Offset(for: selection.anchor)
  let clip = viewport.visibleContent
  func visibleCell(_ local: CellPoint) -> CellRect? {
    guard clip.contains(local) else { return nil }
    return CellRect(origin: toScreen(local), size: .init(width: 1, height: 1))
  }
  let rects = map.selectionRects(for: selection.range, clippedTo: clip)
  let visible = map.visibleRange(in: clip)
  let metadata = AccessibilityTextInput(
    selection: min(head, anchor)..<max(head, anchor), insertionOffset: head,
    anchorBounds: visibleCell(localCell(selection.anchorPosition)), caretBounds: visibleCell(local),
    selectionRects: rects.map { CellRect(origin: toScreen($0.origin), size: $0.size) },
    visibleRange: visible.map {
      map.utf16Offset(for: $0.lowerBound)..<map.utf16Offset(for: $0.upperBound)
    })
  return TextInputAccessibilityEntry(anchor: caret, textInput: metadata)
}
