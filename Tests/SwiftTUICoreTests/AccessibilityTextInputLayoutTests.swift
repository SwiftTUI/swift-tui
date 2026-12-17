import Testing

@testable import SwiftTUICore

@Suite
struct AccessibilityTextInputLayoutTests {
  @Test("Editor snapshots require exact bytes even for equal Unicode strings")
  func exactSourceBytes() {
    let text = String(repeating: "👩‍🚀e\u{301}\r\n", count: 1_000)
    let copy = text
    let separate = String(decoding: Array(text.utf8), as: UTF8.self)
    #expect(text.hasSameEditingBytes(as: copy))
    #expect(text.hasSameEditingBytes(as: separate))
    #expect(!text.hasSameEditingBytes(as: text + "a"))
    #expect(!"ab".hasSameEditingBytes(as: "ac"))
    #expect(!"é".hasSameEditingBytes(as: "e\u{301}"))
    let acute = "e\u{301}\u{327}"
    let cedilla = "e\u{327}\u{301}"
    #expect(acute == cedilla)
    #expect(acute.utf8.count == cedilla.utf8.count)
    #expect(!acute.hasSameEditingBytes(as: cedilla))
  }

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

extension AccessibilityTextInputLayoutTests {
  private func rect(_ x: Int, _ y: Int, _ width: Int, _ height: Int = 1) -> CellRect {
    CellRect(origin: .init(x: x, y: y), size: .init(width: width, height: height))
  }

  private func content(
    _ text: String, anchor: Int, head: Int, options: TextInputLayoutOptions = .init()
  ) -> TextInputLayoutContent {
    .init(
      text: text,
      selection: .init(
        anchor: .init(anchor), head: .init(head), headAffinity: .upstream),
      options: options, cache: .init(), isFocused: true, cursorFollowsFocus: false)
  }

  @Test("Placement converts source offsets and clips visible spans at the same inset")
  func placedSelection() throws {
    let input = content("x\nA🦊e\u{301}B\nxyz", anchor: 8, head: 3)
    let viewport = TextInputViewport(
      viewportRect: rect(4, 3, 8, 2), contentBounds: rect(4, 2, 8, 3),
      clippedViewportRect: rect(5, 3, 3))
    let placed = placedTextInput(input, viewport: viewport, exposesSource: true)
    let entry = try #require(placed.textInput)
    #expect(placed.anchor == .init(x: 5, y: 3))
    #expect(entry.insertionOffset == 3)
    #expect(entry.selection == 3..<10)
    #expect(entry.anchorBounds == nil)
    #expect(entry.caretBounds == rect(5, 3, 1))
    #expect(entry.selectionRects == [rect(5, 3, 3)])
    #expect(entry.visibleRange == 3..<7)
    let map = input.layout(width: 8)
    #expect(map.nearestOffset(to: viewport.contentPoint(forScreenPoint: placed.anchor)) == .init(3))
    let click = viewport.contentLocation(forScreenLocation: .init(x: 5.9, y: 3.75))
    #expect(map.nearestPosition(toLocation: click).offset == .init(3))
    #expect(placedTextInput(input, viewport: viewport, exposesSource: false).textInput == nil)
  }

  @Test("A clipped head retains its reveal point and publishes no visible cursor")
  func hiddenCaret() throws {
    let input = content("one\ntwo\nthree", anchor: 0, head: 0)
    for viewport in [rect(2, 3, 6), rect(2, 3, 0), rect(2, 3, 1, 0)] {
      let entry = placedTextInput(
        input, viewport: .init(viewportRect: viewport, contentBounds: rect(2, 2, 6, 3)),
        exposesSource: true)
      let metadata = try #require(entry.textInput)
      #expect(entry.anchor == .init(x: 2, y: 2))
      #expect(metadata.caretBounds == nil)
      #expect(metadata.selectionRects.isEmpty)
      #expect(metadata.visibleRange == (viewport.isEmpty ? nil : 4..<8))
    }
  }

  @Test("A full right edge uses the trailing cell for the cursor without rewrapping")
  func fullEdgeCursor() throws {
    let input = content("abcdef", anchor: 4, head: 4, options: .init(wrapping: .grapheme))
    let bounds = rect(5, 2, 4, 2)
    let placed = placedTextInput(
      input, viewport: .init(viewportRect: bounds, contentBounds: bounds), exposesSource: true)
    let metadata = try #require(placed.textInput)
    #expect(input.size(width: 4) == bounds.size)
    #expect(metadata.selection == 4..<4)
    #expect(metadata.caretBounds == rect(8, 2, 1))
    guard
      case .styledPreformattedText(let drawn, let rows, _) =
        input.draw(bounds: bounds, viewport: bounds, style: .init())
    else {
      Issue.record("Expected preformatted editor rows")
      return
    }
    #expect(drawn == bounds)
    #expect(rows.map(\.content) == ["abcd", "ef"])
    let indicator = try #require(rows.first?.runs.last)
    #expect(indicator.content == "d")
    #expect(indicator.style.emphasis == .reverse)
    #expect(indicator.style.underlineStyle != nil)
    #expect(input.cache.reflowCount == 1)
  }

  @Test("Decoration cells are excluded from the selected text and its rectangles")
  func separatorAndMarkerRendering() throws {
    let input = content("ab  cd\nabcde", anchor: 0, head: 12)
    let bounds = rect(1, 2, 3, 5)
    guard
      case .styledPreformattedText(_, let rows, _) =
        input.draw(bounds: bounds, viewport: bounds, style: .init())
    else {
      Issue.record("Expected preformatted editor rows")
      return
    }
    #expect(rows.map(\.content) == ["ab·", "cd↵", "ab–", "–c–", "–de"])
    let selected = rows.map { line in
      line.runs.filter { $0.style.emphasis == .reverse }.map(\.content).joined()
    }
    #expect(selected == ["ab·", "cd↵", "ab", "c", "de"])
    let placed = placedTextInput(
      input, viewport: .init(viewportRect: bounds, contentBounds: bounds), exposesSource: true)
    let metadata = try #require(placed.textInput)
    #expect(metadata.anchorBounds == rect(1, 2, 1))
    #expect(metadata.caretBounds == rect(3, 6, 1))
    #expect(metadata.selection == 0..<12)
    #expect(
      metadata.selectionRects == [
        rect(1, 2, 3), rect(1, 3, 3), rect(1, 4, 2), rect(2, 5, 1), rect(2, 6, 2),
      ])
  }

  @Test("A horizontal viewport paints only its visible cells with partial wide clusters blanked")
  func horizontalWindow() throws {
    let input = content(
      "abcdef\n界a\tb界z\n0123456789", anchor: 6, head: 13,
      options: .init(wrapping: .none))
    let bounds = rect(1, 0, 11, 3)
    let window = rect(2, 1, 5)
    guard
      case .styledPreformattedText(let visible, let rows, _) =
        input.draw(bounds: bounds, viewport: window, style: .init())
    else {
      Issue.record("Expected preformatted editor rows")
      return
    }
    #expect(visible == window)
    #expect(rows.map(\.content) == [" a b "])
    let placed = placedTextInput(
      input, viewport: .init(viewportRect: window, contentBounds: bounds), exposesSource: true)
    let metadata = try #require(placed.textInput)
    #expect(metadata.selectionRects == [window])
    #expect(metadata.visibleRange == 7..<12)
  }

  @Test("One visible cell of an unwrapped wide grapheme preserves its whole source range")
  func unwrappedWideGrapheme() throws {
    let input = content("👩‍🚀\t", anchor: 0, head: 1, options: .init(wrapping: .none))
    let bounds = rect(2, 0, 5)
    #expect(input.size(width: nil) == bounds.size)
    for x in 2...4 {
      let window = rect(x, 0, 1)
      let placed = placedTextInput(
        input, viewport: .init(viewportRect: window, contentBounds: bounds), exposesSource: true)
      let metadata = try #require(placed.textInput)
      let showsTab = x == 4
      #expect(metadata.selection == 0..<5)
      #expect(metadata.visibleRange == (showsTab ? 5..<6 : 0..<5))
      #expect(metadata.selectionRects == (showsTab ? [] : [window]))
      guard
        case .styledPreformattedText(_, let rows, _) =
          input.draw(bounds: bounds, viewport: window, style: .init())
      else {
        Issue.record("Expected the visible cell of the selected grapheme")
        return
      }
      #expect(rows.map(\.content) == [showsTab ? " " : "…"])
    }
    #expect(input.cache.reflowCount == 1)
  }

  @Test("Horizontal scrolling clips a selected separator independently of adjacent text")
  func unwrappedSeparator() throws {
    let input = content("abc\n\n", anchor: 3, head: 4, options: .init(wrapping: .none))
    let bounds = rect(2, 0, 4, 3)
    #expect(input.size(width: nil) == bounds.size)
    func projection(_ window: CellRect) throws -> AccessibilityTextInput {
      let model = placedTextInput(
        input, viewport: .init(viewportRect: window, contentBounds: bounds), exposesSource: true)
      return try #require(model.textInput)
    }
    let glyphs = try projection(rect(2, 0, 3))
    #expect(glyphs.visibleRange == 0..<3)
    #expect(glyphs.selectionRects.isEmpty)
    let window = rect(5, 0, 1, 3)
    let cue = try projection(window)
    #expect(cue.visibleRange == 3..<4)
    #expect(cue.selectionRects == [rect(5, 0, 1)])
    guard
      case .styledPreformattedText(_, let rows, _) =
        input.draw(bounds: bounds, viewport: window, style: .init())
    else {
      Issue.record("Expected separator in the final cell")
      return
    }
    #expect(rows.map(\.content) == ["↵", "", ""])
    #expect(input.cache.reflowCount == 1)
  }

  @Test("A selected newline sharing the full edge reports the painted wide glyph")
  func wideSeparator() throws {
    let input = content("界\n", anchor: 1, head: 2)
    let bounds = rect(2, 3, 2, 2)
    let placed = placedTextInput(
      input, viewport: .init(viewportRect: bounds, contentBounds: bounds), exposesSource: true)
    let metadata = try #require(placed.textInput)
    #expect(metadata.selection == 1..<2)
    #expect(metadata.selectionRects == [rect(2, 3, 2)])
    guard
      case .styledPreformattedText(_, let rows, _) =
        input.draw(bounds: bounds, viewport: bounds, style: .init())
    else {
      Issue.record("Expected selected separator at the full edge")
      return
    }
    let cue = try #require(rows.first?.runs.first)
    #expect(cue.content == "界")
    #expect(cue.style.emphasis == .reverse)
    #expect(cue.style.underlineStyle != nil)
  }

  @Test("Spelling marks use logical source ranges on a clipped bidirectional row")
  func spellingOverVisualRuns() throws {
    let input = TextInputLayoutContent(
      text: "abc אבג xyz",
      selection: .init(anchor: .init(3), head: .init(6)), options: .init(),
      cache: .init(), isFocused: true, cursorFollowsFocus: false,
      spellingRanges: [0..<1, 4..<6, 8..<11])
    let bounds = rect(0, 0, 12)
    let clip = rect(3, 0, 6)
    guard
      case .styledPreformattedText(_, let rows, _) =
        input.draw(bounds: bounds, viewport: clip, style: .init())
    else {
      Issue.record("Expected spelling marks on the visible row")
      return
    }
    let row = try #require(rows.first)
    #expect(row.content == " גבא x")
    #expect(row.runs.filter { $0.style.underlineStyle != nil }.map(\.content) == ["בא", "x"])
    #expect(row.runs.filter { $0.style.emphasis == .reverse }.map(\.content) == [" ", "בא"])
  }
}
