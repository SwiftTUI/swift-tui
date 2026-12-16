import SwiftTUICore
import Testing

@Suite
struct AccessibilityTextInputLayoutTests {
  @Test(arguments: ["\u{85}", "\u{2028}", "\u{2029}", "\u{B}", "\u{C}"])
  func unicodeNewlineAtEndMovesCursorToNextRenderedLine(_ suffix: String) {
    let text = "ABC" + suffix
    #expect(
      wrappedTextCursorAnchor(text, offset: text.count, width: 20)
        == CellPoint(x: 0, y: 1))
  }

  @Test
  func directedSelectionUsesSourceUTF16Offsets() {
    let text = "A😀e\u{301}\nZ"
    let forward = accessibilityTextInput(.init(text: text, anchor: 1, head: 3))
    let backward = accessibilityTextInput(.init(text: text, anchor: 3, head: 1))
    #expect(forward.selection == 1..<5)
    #expect(forward.insertionOffset == 5)
    #expect(backward.selection == forward.selection)
    #expect(backward.insertionOffset == 1)
    #expect(forward != backward)
  }

  @Test
  func selectionClampsAtBothEndsOfTheSource() {
    let empty = accessibilityTextInput(.init(text: "", anchor: -1, head: 1))
    #expect(empty.selection == 0..<0)
    #expect(empty.insertionOffset == 0)
    let full = accessibilityTextInput(.init(text: "a🦊", anchor: .max, head: .min))
    #expect(full.selection == 0..<3)
    #expect(full.insertionOffset == 0)
  }

  @Test
  func emptyLogicalLinesRetainDistinctCaretRows() {
    #expect(
      wrappedTextCursorAnchors("ab\n\ncd\n", width: 10) == [
        .init(x: 0, y: 0), .init(x: 1, y: 0), .init(x: 2, y: 0),
        .init(x: 0, y: 1), .init(x: 0, y: 2), .init(x: 1, y: 2),
        .init(x: 2, y: 2), .init(x: 0, y: 3),
      ])
  }
}
