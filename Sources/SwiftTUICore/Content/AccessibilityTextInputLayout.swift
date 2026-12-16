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
