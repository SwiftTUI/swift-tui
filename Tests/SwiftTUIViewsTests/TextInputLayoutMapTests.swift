import Testing

@testable import SwiftTUICore
@testable import SwiftTUIViews

@Suite
struct TextInputLayoutMapTests {
  @Test("caret point tracks single-line offsets")
  func caretPointTracksSingleLineOffsets() {
    let display = TextInputDisplay(
      value: TextInputValue(text: "abc", selection: .caret(at: TextOffset(0))),
      traits: .singleLine,
      prompt: nil,
      isFocused: true,
      cursorFollowsFocus: false,
      width: nil
    )

    #expect(display.layoutMap.caretPoint(for: TextOffset(0)) == CellPoint(x: 0, y: 0))
    #expect(display.layoutMap.caretPoint(for: TextOffset(2)) == CellPoint(x: 2, y: 0))
    #expect(display.layoutMap.caretPoint(for: TextOffset(3)) == CellPoint(x: 3, y: 0))
  }

  @Test("nearest offset uses cell midpoints")
  func nearestOffsetUsesCellMidpoints() {
    let display = TextInputDisplay(
      value: TextInputValue(text: "abcd", selection: .caret(at: TextOffset(0))),
      traits: .singleLine,
      prompt: nil,
      isFocused: true,
      cursorFollowsFocus: false,
      width: nil
    )

    #expect(display.layoutMap.nearestOffset(to: CellPoint(x: 0, y: 0)) == TextOffset(0))
    #expect(display.layoutMap.nearestOffset(to: CellPoint(x: 2, y: 0)) == TextOffset(2))
    #expect(display.layoutMap.nearestOffset(to: CellPoint(x: 20, y: 0)) == TextOffset(4))
  }

  @Test("wide grapheme occupies two cells")
  func wideGraphemeOccupiesTwoCells() {
    let wide = "\u{754C}"
    let display = TextInputDisplay(
      value: TextInputValue(text: "a" + wide + "b", selection: .caret(at: TextOffset(0))),
      traits: .singleLine,
      prompt: nil,
      isFocused: true,
      cursorFollowsFocus: false,
      width: nil
    )

    #expect(display.layoutMap.caretPoint(for: TextOffset(1)) == CellPoint(x: 1, y: 0))
    #expect(display.layoutMap.caretPoint(for: TextOffset(2)) == CellPoint(x: 3, y: 0))
    #expect(display.layoutMap.caretPoint(for: TextOffset(3)) == CellPoint(x: 4, y: 0))
  }

  @Test("explicit newlines create new layout lines")
  func explicitNewlinesCreateNewLayoutLines() {
    let display = TextInputDisplay(
      value: TextInputValue(text: "ab\ncd", selection: .caret(at: TextOffset(0))),
      traits: .multiline,
      prompt: nil,
      isFocused: true,
      cursorFollowsFocus: false,
      width: nil
    )

    #expect(display.layoutMap.lines.count == 2)
    #expect(display.layoutMap.caretPoint(for: TextOffset(3)) == CellPoint(x: 0, y: 1))
    #expect(display.layoutMap.caretPoint(for: TextOffset(5)) == CellPoint(x: 2, y: 1))
  }

  @Test("trailing newline creates empty final line")
  func trailingNewlineCreatesEmptyFinalLine() {
    let display = TextInputDisplay(
      value: TextInputValue(text: "ab\n", selection: .caret(at: TextOffset(3))),
      traits: .multiline,
      prompt: nil,
      isFocused: true,
      cursorFollowsFocus: false,
      width: nil
    )

    #expect(display.layoutMap.lines.count == 2)
    #expect(display.layoutMap.lines[1].sourceRange == TextRange(TextOffset(3)..<TextOffset(3)))
    #expect(display.layoutMap.caretPoint(for: TextOffset(3)) == CellPoint(x: 0, y: 1))
  }

  @Test("width-limited map rows match the rendered word-boundary wrap")
  func widthLimitedMapMatchesRenderedWrap() {
    let text = "alpha beta gamma"
    let display = TextInputDisplay(
      value: TextInputValue(text: text, selection: .caret(at: TextOffset(0))),
      traits: .multiline,
      prompt: nil,
      isFocused: true,
      cursorFollowsFocus: false,
      width: 7
    )
    let map = display.layoutMap

    // The renderer wraps at word boundaries; the movement map must produce
    // the same rows or Up/Down and click-to-caret target rows the renderer
    // never drew (F140).
    let rendered = layoutText(for: text, width: 7).lines.map(\.text)
    #expect(rendered == ["alpha", "beta", "gamma"])
    let mapRows = map.lines.map { line in String(line.clusters.map(\.display)) }
    #expect(mapRows == rendered)

    // "alpha beta gamma": 'b' of "beta" is offset 6 and renders at row 1
    // column 0; 'g' of "gamma" is offset 11 at row 2 column 0.
    let bOffset = TextOffset(6)
    #expect(map.caretPoint(for: bOffset) == CellPoint(x: 0, y: 1))
    let down = map.verticalOffset(from: bOffset, delta: 1, preferredVisualColumn: nil)
    #expect(down.offset == TextOffset(11))
    let up = map.verticalOffset(from: bOffset, delta: -1, preferredVisualColumn: nil)
    #expect(up.offset == TextOffset(0))
    #expect(map.nearestOffset(to: CellPoint(x: 0, y: 2)) == TextOffset(11))

    // The separator space swallowed at the wrap point belongs to the row it
    // followed: the caret there renders at that row's end, like the renderer
    // (which draws nothing for it).
    #expect(map.caretPoint(for: TextOffset(5)) == CellPoint(x: 5, y: 0))
  }

  @Test("continuation-marker rows keep caret columns aligned with rendered cells")
  func continuationMarkerRowsAlignCaretColumns() {
    let text = "abcdef"
    let display = TextInputDisplay(
      value: TextInputValue(text: text, selection: .caret(at: TextOffset(0))),
      traits: .multiline,
      prompt: nil,
      isFocused: true,
      cursorFollowsFocus: false,
      width: 3
    )
    let map = display.layoutMap

    // An over-wide word splits with continuation markers; the rendered rows
    // are "ab–" / "–c–" / "–d–" / "–ef".
    #expect(layoutText(for: text, width: 3).lines.map(\.text) == ["ab–", "–c–", "–d–", "–ef"])
    #expect(map.lines.map { String($0.clusters.map(\.display)) } == ["ab", "c", "d", "ef"])

    // Markers occupy cells but own no source offsets: content on a
    // continuation row starts at column 1, after the leading marker, and a
    // caret INSIDE a row's content renders at marker-adjusted columns.
    // Boundary offsets keep the map's end-of-row affinity (the newline-gap
    // policy): the caret between 'b' and 'c' renders at the end of row 0.
    #expect(map.caretPoint(for: TextOffset(2)) == CellPoint(x: 2, y: 0))
    #expect(map.caretPoint(for: TextOffset(3)) == CellPoint(x: 2, y: 1))
    #expect(map.caretPoint(for: TextOffset(5)) == CellPoint(x: 2, y: 3))
    #expect(map.caretPoint(for: TextOffset(6)) == CellPoint(x: 3, y: 3))
    // Clicking the leading marker cell resolves to the row's first source
    // offset.
    #expect(map.nearestOffset(to: CellPoint(x: 0, y: 1)) == TextOffset(2))
  }

  @Test("wrapped text retains source ranges")
  func wrappedTextRetainsSourceRanges() {
    let display = TextInputDisplay(
      value: TextInputValue(text: "abcde", selection: .caret(at: TextOffset(0))),
      traits: .multiline,
      prompt: nil,
      isFocused: true,
      cursorFollowsFocus: false,
      width: 3
    )

    // An unbroken over-wide word splits mid-word with continuation markers,
    // exactly as the renderer draws it: "ab–" / "–c–" / "–de".
    #expect(display.layoutMap.lines.count == 3)
    #expect(display.layoutMap.lines[0].sourceRange == TextRange(TextOffset(0)..<TextOffset(2)))
    #expect(display.layoutMap.lines[1].sourceRange == TextRange(TextOffset(2)..<TextOffset(3)))
    #expect(display.layoutMap.lines[2].sourceRange == TextRange(TextOffset(3)..<TextOffset(5)))
    #expect(display.layoutMap.caretPoint(for: TextOffset(4)) == CellPoint(x: 2, y: 2))
  }

  @Test("selection rects span explicit and wrapped lines")
  func selectionRectsSpanExplicitAndWrappedLines() {
    let multilineDisplay = TextInputDisplay(
      value: TextInputValue(
        text: "ab\ncd",
        selection: TextSelection(anchor: TextOffset(1), head: TextOffset(4))
      ),
      traits: .multiline,
      prompt: nil,
      isFocused: true,
      cursorFollowsFocus: false,
      width: nil
    )
    let wrappedDisplay = TextInputDisplay(
      value: TextInputValue(
        text: "abcdef",
        selection: TextSelection(anchor: TextOffset(2), head: TextOffset(5))
      ),
      traits: .multiline,
      prompt: nil,
      isFocused: true,
      cursorFollowsFocus: false,
      width: 3
    )

    #expect(
      multilineDisplay.selectionRects
        == [
          CellRect(origin: CellPoint(x: 1, y: 0), size: CellSize(width: 1, height: 1)),
          CellRect(origin: CellPoint(x: 0, y: 1), size: CellSize(width: 1, height: 1)),
        ]
    )
    // "abcdef" at width 3 renders "ab–" / "–c–" / "–d–" / "–ef"; the
    // selection [2, 5) covers 'c', 'd', and 'e' at their marker-adjusted
    // columns.
    #expect(
      wrappedDisplay.selectionRects
        == [
          CellRect(origin: CellPoint(x: 1, y: 1), size: CellSize(width: 1, height: 1)),
          CellRect(origin: CellPoint(x: 1, y: 2), size: CellSize(width: 1, height: 1)),
          CellRect(origin: CellPoint(x: 1, y: 3), size: CellSize(width: 1, height: 1)),
        ]
    )
  }

  @Test("focused range selection suppresses synthetic caret")
  func focusedRangeSelectionSuppressesSyntheticCaret() {
    let display = TextInputDisplay(
      value: TextInputValue(
        text: "hello",
        selection: TextSelection(anchor: TextOffset(1), head: TextOffset(4))
      ),
      traits: .singleLine,
      prompt: nil,
      isFocused: true,
      cursorFollowsFocus: false,
      width: nil
    )

    #expect(display.displayText == "hello")
    #expect(!display.shouldDrawSyntheticCaret)
    #expect(display.displayRuns.map(\.text).joined() == "hello")
    #expect(display.displayRuns.map(\.isSelected) == [false, true, false])
  }

  @Test("selection rendering is focused-only and keeps secure text redacted")
  func selectionRenderingIsFocusedOnlyAndKeepsSecureTextRedacted() {
    let secureSelection = TextSelection(anchor: TextOffset(1), head: TextOffset(4))
    let secureDisplay = TextInputDisplay(
      value: TextInputValue(text: "secret", selection: secureSelection),
      traits: .secureField,
      prompt: nil,
      isFocused: true,
      cursorFollowsFocus: false,
      width: nil
    )
    let unfocusedDisplay = TextInputDisplay(
      value: TextInputValue(
        text: "visible", selection: TextSelection(anchor: TextOffset(1), head: TextOffset(4))),
      traits: .singleLine,
      prompt: nil,
      isFocused: false,
      cursorFollowsFocus: false,
      width: nil
    )

    #expect(
      secureDisplay.displayRuns.map(\.text).joined() == String(repeating: "\u{2022}", count: 6)
    )
    #expect(secureDisplay.displayRuns.map(\.isSelected) == [false, true, false])
    #expect(!secureDisplay.displayText.contains("secret"))
    #expect(unfocusedDisplay.displayRuns.map(\.isSelected) == [false])
  }

  @Test("secure projection masks display but keeps source offsets")
  func secureProjectionMasksDisplayButKeepsSourceOffsets() {
    let display = TextInputDisplay(
      value: TextInputValue(text: "pass", selection: .caret(at: TextOffset(2))),
      traits: .secureField,
      prompt: nil,
      isFocused: true,
      cursorFollowsFocus: false,
      width: nil
    )

    #expect(display.displayText == String(repeating: "\u{2022}", count: 4))
    #expect(display.shouldDrawSyntheticCaret)
    #expect(display.displayRuns.filter(\.isSelected).map(\.text) == ["•"])
    #expect(display.layoutMap.caretPoint(for: TextOffset(2)) == CellPoint(x: 2, y: 0))
    #expect(display.caretAnchor == CellPoint(x: 2, y: 0))
  }

  @Test("T244: a mid-text caret preserves text and its display coordinates")
  func midTextCaretDoesNotAppendMarker() {
    for (text, caretGlyph) in [("abc", "b"), ("a界b", "界")] {
      let display = TextInputDisplay(
        value: TextInputValue(text: text, selection: .caret(at: TextOffset(1))),
        traits: .singleLine, prompt: nil, isFocused: true, cursorFollowsFocus: false, width: nil)
      #expect(display.displayText == text)
      #expect(display.caretAnchor == CellPoint(x: 1, y: 0))
      #expect(display.shouldDrawSyntheticCaret)
      #expect(display.displayRuns.filter(\.isSelected).map(\.text) == [caretGlyph])
    }
  }

  @Test("T244: a newline caret uses its own line")
  func newlineCaretUsesItsOwnLine() {
    let display = TextInputDisplay(
      value: TextInputValue(text: "a\nb", selection: .caret(at: TextOffset(1))),
      traits: .singleLine, prompt: nil, isFocused: true, cursorFollowsFocus: false, width: nil)
    #expect(display.displayText == "a_\nb")
    #expect(display.caretAnchor == CellPoint(x: 1, y: 0))
  }

  @Test("synthetic caret is suppressed when cursor follows focus")
  func syntheticCaretIsSuppressedWhenCursorFollowsFocus() {
    let value = TextInputValue(text: "abc", selection: .caret(at: TextOffset(3)))
    let normalDisplay = TextInputDisplay(
      value: value,
      traits: .singleLine,
      prompt: nil,
      isFocused: true,
      cursorFollowsFocus: false,
      width: nil
    )
    let cursorDisplay = TextInputDisplay(
      value: value,
      traits: .singleLine,
      prompt: nil,
      isFocused: true,
      cursorFollowsFocus: true,
      width: nil
    )

    #expect(normalDisplay.shouldDrawSyntheticCaret)
    #expect(normalDisplay.displayText == "abc_")
    #expect(!cursorDisplay.shouldDrawSyntheticCaret)
    #expect(cursorDisplay.displayText == "abc")
    #expect(cursorDisplay.caretAnchor == CellPoint(x: 3, y: 0))
  }
}

extension TextInputLayoutMapTests {
  private func position(
    _ offset: Int, _ affinity: TextEditorAffinity = .downstream
  ) -> TextInputPosition {
    .init(offset: TextOffset(offset), affinity: affinity)
  }

  private func source(_ range: Range<Int>) -> TextRange {
    TextRange(TextOffset(range.lowerBound)..<TextOffset(range.upperBound))
  }

  private func rect(_ x: Int, _ y: Int, _ width: Int, _ height: Int = 1) -> CellRect {
    CellRect(origin: .init(x: x, y: y), size: .init(width: width, height: height))
  }

  @Test("End and Home retain opposite sides of one soft boundary")
  func softBoundaryAffinity() {
    let map = TextInputLayoutMapBuilder.build(
      for: "abcdef", width: 4, options: .init(showsWrapMarkers: false))
    let end = map.rowEnd(for: position(0))
    let home = map.rowStart(for: position(5))
    #expect(end == position(4, .upstream))
    #expect(home == position(4))
    #expect(map.rowEnd(for: end) == end)
    #expect(map.rowStart(for: home) == home)
    #expect(map.caretPoint(for: end) == .init(x: 4, y: 0))
    #expect(map.caretPoint(for: home) == .init(x: 0, y: 1))
    #expect(map.caretCell(for: end, width: 4) == .init(x: 3, y: 0))
    #expect(map.visualPosition(from: end, delta: 1).offset == TextOffset(5))
    #expect(map.visualPosition(from: home, delta: -1).offset == TextOffset(3))
    #expect(map.nearestPosition(to: .init(x: 4, y: 0)) == end)
    #expect(map.nearestPosition(to: .init(x: 0, y: 1)) == home)
    #expect(TextSelection(anchor: end, head: home).isCollapsed)
    #expect(TextSelection(anchor: home, head: end).range.isEmpty)
    #expect(map.selectionRects(for: source(0..<4)) == [rect(0, 0, 4)])
  }

  @Test("The selected separator owns its edge cue and every intervening offset")
  func hiddenSeparators() throws {
    let map = TextInputLayoutMapBuilder.build(for: "ab   cd\r\n\n", width: 4)
    #expect(map.lines.map(\.breakKind) == [.soft, .hard, .hard, .end])
    #expect(
      map.lines.map(\.consumedRange) == [
        source(2..<5), source(7..<8), source(8..<9), source(9..<9),
      ])
    #expect(map.rowEnd(for: position(1)).offset == TextOffset(2))
    #expect(map.rowStart(for: position(6)).offset == TextOffset(5))
    #expect(map.rowEnd(for: position(6)).offset == TextOffset(7))
    for index in 0..<9 {
      #expect(map.visualPosition(from: position(index), delta: 1).offset == TextOffset(index + 1))
      #expect(map.visualPosition(from: position(index + 1), delta: -1).offset == TextOffset(index))
    }
    #expect(map.selectionRects(for: source(3..<4)) == [rect(2, 0, 1)])
    #expect(map.selectionRects(for: source(7..<9)) == [rect(2, 1, 1), rect(0, 2, 1)])
    #expect(map.utf16Offset(for: TextOffset(8)) == 9)
    #expect(map.utf16Offset(for: TextOffset(.max)) == 10)
  }

  @Test("Vertical navigation retains cell columns through short rows and wide ties")
  func verticalPreferredColumn() {
    let map = TextInputLayoutMapBuilder.build(for: "abcde\nx\n\na界界\nabcde", width: 8)
    var current = position(4)
    var column: Int?
    for expected in [
      CellPoint(x: 1, y: 1), .init(x: 0, y: 2), .init(x: 5, y: 3), .init(x: 4, y: 4),
    ] {
      let moved = map.verticalPosition(from: current, delta: 1, preferredVisualColumn: column)
      current = moved.position
      column = moved.preferredVisualColumn
      #expect(column == 4)
      #expect(map.caretPoint(for: current) == expected)
    }
    let first = map.verticalPosition(from: current, delta: .min, preferredVisualColumn: column)
    let last = map.verticalPosition(from: current, delta: .max, preferredVisualColumn: column)
    #expect(first.position.offset == TextOffset(0))
    #expect(last.position.offset == TextOffset(map.textCount))
  }

  @Test("Tabs expand in cells while fractional hits and selections remain directed")
  func tabStopsAndPointerFractions() {
    let map = TextInputLayoutMapBuilder.build(
      for: "a\t界\tb", width: 3, options: .init(wrapping: .none))
    #expect(map.contentSize == .init(width: 9, height: 1))
    #expect(map.lines.first?.clusters.map(\.cellWidth) == [1, 3, 2, 2, 1])
    #expect(map.nearestPosition(toLocation: .init(x: 2.49, y: 0)).offset == TextOffset(1))
    #expect(map.nearestPosition(toLocation: .init(x: 2.5, y: 0)).offset == TextOffset(2))
    #expect(map.nearestPosition(to: .init(x: 5, y: 0)).offset == TextOffset(3))
    #expect(map.selectionRects(for: source(1..<2)) == [rect(1, 0, 3)])
    let wrapped = TextInputLayoutMapBuilder.build(
      for: "ab\tx\t", width: 3, options: .init(wrapping: .grapheme, tabWidth: 3))
    #expect(wrapped.lines.map { $0.clusters.map(\.cellWidth) } == [[1, 1, 1], [1, 2]])
  }

  @Test("Width one substitutes one cell per oversized cluster and escapes controls")
  func narrowDisplay() {
    let input = "界e\u{301}👩‍🚀🇸🇪❤️\u{1B}\u{7F}\u{80}"
    for width in [0, 1] {
      let map = TextInputLayoutMapBuilder.build(
        for: input, width: width, options: .init(wrapping: .grapheme))
      #expect(map.textCount == input.count)
      #expect(map.lines.allSatisfy { $0.cellWidth <= 1 })
      #expect(map.lines.flatMap { $0.clusters.map(\.display) } == Array("…e\u{301}………␛␡�"))
      for offset in 0...input.count {
        #expect(map.utf16Offset(for: TextOffset(offset)) == input.prefix(offset).utf16.count)
      }
      if width == 0 {
        #expect(map.selectionRects(for: source(0..<input.count), clippedTo: map.viewport).isEmpty)
      }
    }
  }

  @Test("Mixed directions have two visual insertion sites and disjoint source selection")
  func bidirectionalRunGeometry() {
    let map = TextInputLayoutMapBuilder.build(for: "abc אבג xyz", width: 24)
    #expect(map.lines.map { String($0.clusters.map(\.display)) } == ["abc גבא xyz"])
    #expect(map.caretPoint(for: position(4, .upstream)) == .init(x: 4, y: 0))
    #expect(map.caretPoint(for: position(4)) == .init(x: 7, y: 0))
    #expect(map.visualPosition(from: position(4, .upstream), delta: 1).offset == TextOffset(6))
    #expect(map.visualPosition(from: position(4), delta: -1).offset == TextOffset(5))
    #expect(map.selectionRects(for: source(2..<6)) == [rect(2, 0, 2), rect(5, 0, 2)])
    #expect(
      map.selectionRects(for: source(2..<6), clippedTo: rect(3, 0, 3)) == [
        rect(3, 0, 1), rect(5, 0, 1),
      ])
    let rtl = TextInputLayoutMapBuilder.build(for: "אב(גד)\u{2028}123\u{2029}123", width: 8)
    #expect(rtl.lines.map(\.isRightToLeft) == [true, true, false])
    #expect(rtl.lines.map(\.paragraphRow) == [0, 0, 2])
    #expect(rtl.lines.map { String($0.clusters.map(\.display)) } == ["(דג)בא", "123", "123"])
    #expect(rtl.rowStart(for: position(2)) == position(6, .upstream))
    #expect(rtl.rowEnd(for: position(2)) == position(0))
  }

  @Test(
    "Visual run lookups match selected grapheme cells for every clipped logical range",
    arguments: [
      "ab אבג 123 مرحبا xyz", "אב (EF) 123 😀 ד", "x\u{2067}אב\u{2066}abc\u{2069}ג\u{2069}z",
    ])
  func visualRunLookup(_ text: String) throws {
    let map = TextInputLayoutMapBuilder.build(for: text, width: nil)
    let line = try #require(map.lines.first)
    let clip = rect(2, 0, max(1, line.cellWidth - 4))
    for start in 0..<text.count {
      for end in (start + 1)...text.count {
        let range = source(start..<end)
        var expected: [Int] = []
        for cluster in line.clusters where range.intersects(cluster.textRange) {
          let columns = cluster.originX..<(cluster.originX + cluster.cellWidth)
          expected += columns.clamped(to: clip.origin.x..<clip.maxX)
        }
        let actual = map.selectionRects(for: range, clippedTo: clip).flatMap {
          Array($0.origin.x..<$0.maxX)
        }
        #expect(actual == expected)
      }
    }
  }

  @Test("A logical line end inside a bidi row does not consume an interior visual arrow")
  func mixedParagraphEdges() {
    let map = TextInputLayoutMapBuilder.build(for: "abc אבג\nxyz", width: 15)
    let interior = position(7, .upstream)
    let edge = map.rowEnd(for: position(0))
    #expect(map.caretPoint(for: interior) == .init(x: 4, y: 0))
    #expect(map.caretPoint(for: map.visualPosition(from: interior, delta: 1)) == .init(x: 5, y: 0))
    #expect(map.caretPoint(for: edge) == .init(x: 7, y: 0))
    #expect(map.visualPosition(from: edge, delta: 1) == position(8))
    #expect(map.visualPosition(from: position(8), delta: -1) == edge)
  }

  @Test("Scroll transforms and repeated movement reuse all unchanged row geometry")
  func revisionedGeometryCache() {
    let text = String(repeating: "The quick brown fox\n", count: 100)
    let cache = TextInputLayoutCache()
    for row in 0..<100 {
      let viewport = TextInputViewport(
        viewportRect: rect(8, 5, 16, 6), contentBounds: rect(8, 5 - row, 16, 201))
      let layout = cache.layout(for: text, viewport: viewport, revision: 0)
      #expect(layout.viewport == rect(0, row, 16, 6))
      #expect(layout.rowIndex(for: position(20 * row)) == 2 * row)
      #expect(layout.utf16Offset(for: TextOffset(20 * row)) == 20 * row)
    }
    #expect(cache.reflowCount == 1)
    _ = cache.layout(for: text, width: 15, revision: 0)
    _ = cache.layout(for: text, width: 16, revision: 0)
    #expect(cache.reflowCount == 2)
    let noRevision = TextInputLayoutCache()
    let nfc = noRevision.layout(for: "é", width: 4)
    let nfd = noRevision.layout(for: "e\u{301}", width: 4)
    #expect(nfc.utf16Offset(for: TextOffset(1)) == 1)
    #expect(nfd.utf16Offset(for: TextOffset(1)) == 2)
    #expect(noRevision.reflowCount == 2)
  }

  @Test("Paragraph reflow agrees with a cold layout after boundary-changing replacements")
  func incrementalReflow() {
    let cache = TextInputLayoutCache()
    var state: UInt64 = 0xbade_cafe
    func index(_ limit: Int) -> Int {
      state = state &* 6_364_136_223_846_793_005 &+ 1
      return Int((state >> 32) % UInt64(limit))
    }
    let inserts = [
      "e\u{301}", "\u{301}", "\r", "\n", "\r\n", "אב", "🇸", "\t", "界", "👨‍👩‍👧‍👦", "\u{2028}", "a b c", "",
    ]
    var source = "a\r\nbb\n🇫🇷\u{2028}abc\u{2029}👩‍🚀\nxyz\n"
    for revision in 0...150 {
      if revision > 0 {
        let lower = index(source.count + 1)
        let upper = min(source.count, lower + index(3))
        let inserted = inserts[index(inserts.count)]
        let next = String(source.prefix(lower)) + inserted + source.dropFirst(upper)
        cache.recordChange(
          from: source, to: next, replacing: lower..<upper, with: inserted,
          revision: UInt64(revision))
        source = next
      }
      for width in [1, 5] {
        let actual = cache.layout(for: source, width: width, revision: UInt64(revision))
        let cold = TextInputLayoutMapBuilder.build(for: source, width: width)
        #expect(actual == cold, "edit \(revision), width \(width)")
      }
    }
    #expect(cache.incrementalReflowCount == 300)
  }

  @Test(
    "Resuming a single long word preserves cold row geometry through edits",
    arguments: [1, 2, 3, 4, 5, 8, 17, 80])
  func resumeWord(_ width: Int) {
    for options in [
      TextInputLayoutOptions(), .init(showsWrapMarkers: false),
      .init(wrapping: .grapheme, writingDirection: .leftToRight),
    ] {
      var text = String(repeating: "abC6789", count: max(8, width))
      var revision: UInt64 = 0
      let cache = TextInputLayoutCache()
      _ = cache.layout(for: text, width: width, options: options, revision: revision)
      func edit(_ range: Range<Int>, _ insertion: String) {
        let next =
          String(text.prefix(range.lowerBound)) + insertion + text.dropFirst(range.upperBound)
        revision += 1
        cache.recordChange(
          from: text, to: next, replacing: range, with: insertion, revision: revision)
        text = next
        let incremental = cache.layout(
          for: text, width: width, options: options, revision: revision)
        let cold = TextInputLayoutMapBuilder.build(for: text, width: width, options: options)
        #expect(incremental == cold, "width \(width), edit \(revision)")
      }
      edit(0..<0, "x")
      edit(width..<(width + 3), "abc")
      edit((width - 1)..<(2 * width + 2), "Q")
      edit((text.count - 1)..<text.count, "01234")
      for _ in 0..<(width + 1) { edit(text.count..<text.count, "z") }
      #expect(cache.reusedRowGeometryCount > 0)
      let middle = text.count / 2
      edit(middle..<text.count, "")
      edit(0..<(text.count - 1), "q")
      edit(0..<text.count, String(repeating: "Y", count: 8 * width + 10))
      let before = cache.reusedRowGeometryCount
      edit(width..<width, " ")
      edit(0..<1, "X")
      #expect(cache.reusedRowGeometryCount == before)
      edit(width..<(width + 1), "")
      edit(width..<width, "J")
      let resumed = cache.reusedRowGeometryCount
      #expect(resumed > before)
      edit(1..<2, "א界\u{301}")
      edit(2..<3, "\r\n")
      #expect(cache.reusedRowGeometryCount == resumed)
    }
  }

  @Test("A forced RTL paragraph retains its base level after an ASCII edit")
  func forcedDirectionReflow() {
    let text = String(repeating: "abc123", count: 10)
    let options = TextInputLayoutOptions(writingDirection: .rightToLeft)
    let cache = TextInputLayoutCache()
    _ = cache.layout(for: text, width: 6, options: options)
    let next = text + "q"
    cache.recordChange(from: text, to: next, replacing: text.count..<text.count, with: "q")
    let layout = cache.layout(for: next, width: 6, options: options)
    #expect(layout == TextInputLayoutMapBuilder.build(for: next, width: 6, options: options))
    #expect(cache.reusedRowGeometryCount == 0)
  }

  @Test("Plain prose resumes only at proven word breaks", arguments: [1, 3, 6, 9, 16])
  func resumeProse(_ width: Int) {
    for options in [
      TextInputLayoutOptions(), .init(showsWrapMarkers: false), .init(wrapping: .grapheme),
    ] {
      var text = String(repeating: "a quick\tfox jumped  over-the  lazy dog's tail. ", count: 9)
      let cache = TextInputLayoutCache()
      _ = cache.layout(for: text, width: width, options: options)
      var state: UInt64 = 971
      func index(_ limit: Int) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1
        return Int(state >> 32) % limit
      }
      let inserts = ["a", " ", "\t", "", "over-the-top", "xyz", "  b c ", "!"]
      for step in 0..<36 {
        let lower = step == 0 ? text.count : index(text.count + 1)
        let upper = min(text.count, lower + index(5))
        let insertion = inserts[index(inserts.count)]
        let next = String(text.prefix(lower)) + insertion + text.dropFirst(upper)
        cache.recordChange(from: text, to: next, replacing: lower..<upper, with: insertion)
        text = next
        let cached = cache.layout(for: text, width: width, options: options)
        #expect(
          cached == TextInputLayoutMapBuilder.build(for: text, width: width, options: options))
      }
      #expect(cache.reusedRowGeometryCount > 0)
    }
  }

  @Test("Matching a later word boundary reuses the old suffix at its new origin")
  func resumeUnchangedSuffix() {
    var text = String(repeating: "aa bb cc ", count: 100)
    let cache = TextInputLayoutCache()
    var layout = cache.layout(for: text, width: 9)
    for (range, insertion) in [
      (450..<450, "x"), (450..<451, ""),
      (450..<450, "dd ee ff "), (450..<459, ""),
    ] {
      let before = cache.reusedRowGeometryCount
      let next =
        String(text.prefix(range.lowerBound)) + insertion + text.dropFirst(range.upperBound)
      cache.recordChange(from: text, to: next, replacing: range, with: insertion)
      let previousRows = layout.lines.count
      text = next
      layout = cache.layout(for: text, width: 9)
      #expect(layout == TextInputLayoutMapBuilder.build(for: text, width: 9))
      #expect(cache.reusedRowGeometryCount - before > previousRows - 6)
    }
  }
}
