/// Source-only queries choose the start of the next wrapped row by
/// default. A live editor supplies both endpoints' affinities explicitly.
package func wrappedTextCursorAnchor(_ text: String, offset: Int, width: Int) -> CellPoint {
  let map = TextInputLayoutMapBuilder.build(for: text, width: width)
  return map.caretPoint(for: TextInputPosition(offset: TextOffset(offset)))
}

package func wrappedTextCursorAnchors(_ text: String, width: Int) -> [CellPoint] {
  let map = TextInputLayoutMapBuilder.build(for: text, width: width)
  return (0...map.textCount).map {
    map.caretPoint(for: TextInputPosition(offset: TextOffset($0)))
  }
}
