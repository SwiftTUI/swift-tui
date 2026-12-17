/// Builds the source map from complete paragraphs. Every offset is in Swift
/// Characters, including the single grapheme formed by CR followed by LF.
package enum TextInputLayoutMapBuilder {
  package static func build(
    for text: String, width: Int?, options: TextInputLayoutOptions = .init(), isPrompt: Bool = false
  ) -> TextInputLayoutMap {
    TextInputLayoutMap(
      lines: rows(for: text[...], width: width, options: options, isPrompt: isPrompt),
      width: width)
  }

  static func rows(
    for text: Substring, width: Int?, options: TextInputLayoutOptions, isPrompt: Bool = false,
    continuingWord: Bool = false
  ) -> [TextInputLayoutLine] {
    var output = Builder(
      width: width.map { max(1, $0) }, options: options, isPrompt: isPrompt,
      continuingWord: continuingWord)
    var paragraph: [Character] = []
    for character in text {
      paragraph.append(character)
      if character.isNewline && character != "\u{2028}" {
        output.appendParagraph(paragraph)
        paragraph.removeAll(keepingCapacity: true)
      }
    }
    output.appendParagraph(paragraph)
    return output.lines
  }

  /// Never put terminal control bytes into the drawing payload. Tab
  /// expansion still needs the tab's identity until its row has been chosen.
  package static func displayedCharacter(_ character: Character) -> Character {
    guard let scalar = character.unicodeScalars.first, character != "\t" else { return character }
    switch scalar.value {
    case 0..<32:
      return Unicode.Scalar(0x2400 + scalar.value).map(Character.init) ?? "�"
    case 127: return "␡"
    case 128...159: return "�"
    default: return character
    }
  }

  private struct Builder {
    let width: Int?
    let options: TextInputLayoutOptions
    let isPrompt: Bool
    let continuingWord: Bool
    var lines: [TextInputLayoutLine] = []
    var sourceStart = 0
    var utf16Start = 0
    var utf8Start = 0

    mutating func appendParagraph(_ paragraph: [Character]) {
      let paragraphRow = lines.count
      let bidi = TextBidiParagraph(paragraph, direction: options.writingDirection)
      var logicalStart = 0
      for index in paragraph.indices where paragraph[index].isNewline {
        appendLine(
          paragraph, range: logicalStart..<index, terminated: true, paragraphRow: paragraphRow,
          bidi: bidi)
        logicalStart = index + 1
      }
      if logicalStart < paragraph.count || paragraph.isEmpty || paragraph.last == "\u{2028}" {
        appendLine(
          paragraph, range: logicalStart..<paragraph.count, terminated: false,
          paragraphRow: paragraphRow, bidi: bidi)
      }
    }

    mutating func appendLine(
      _ paragraph: [Character], range: Range<Int>, terminated: Bool,
      paragraphRow: Int, bidi: TextBidiParagraph
    ) {
      let clusters = range.map { index in
        let display = TextInputLayoutMapBuilder.displayedCharacter(paragraph[index])
        return SourceIndexedCluster(
          sourceIndex: index,
          cluster: .init(character: display, cellWidth: cellWidth(of: display)))
      }
      let rows: [[SourceIndexedCluster]]
      if continuingWord, let width {
        // The preceding row already split this word. Resume the same marker
        // policy from that point, including its final, possibly shorter row.
        rows = wrapWordLikeClusters(clusters, width: width, continuing: true)
      } else {
        rows = wrapTextLineClusters(
          clusters, width: width, wrappingStrategy: .wordBoundary, editorOptions: options)
      }
      var start = range.lowerBound
      for (rowIndex, row) in rows.enumerated() {
        let final = rowIndex == rows.count - 1
        let end =
          final
          ? range.upperBound + (terminated ? 1 : 0)
          : rows[rowIndex + 1].lazy.compactMap(\.sourceIndex).first ?? range.upperBound
        let edge: TextInputBreak = final ? (terminated ? .hard : .end) : .soft
        appendRow(
          row, in: paragraph, range: start..<end, edge: edge,
          paragraphRow: paragraphRow, bidi: bidi)
        start = end
      }
    }

    mutating func appendRow(
      _ row: [SourceIndexedCluster], in paragraph: [Character], range: Range<Int>,
      edge: TextInputBreak, paragraphRow: Int, bidi: TextBidiParagraph
    ) {
      let leading = row.first.flatMap { $0.sourceIndex == nil ? $0.character : nil }
      let trailing = row.last.flatMap { $0.sourceIndex == nil ? $0.character : nil }
      let padding = leading == nil ? 0 : 1
      let count = row.count - padding - (trailing == nil ? 0 : 1)
      let rtl = bidi.baseLevel % 2 == 1
      let prefix = rtl ? trailing : leading
      let suffix = rtl ? leading : trailing
      var x = prefix == nil ? 0 : 1
      var output: [TextInputLayoutCluster] = []
      output.reserveCapacity(count)
      let ordering = bidi.order(in: range.lowerBound..<(range.lowerBound + count))
      var inverse: [Int]? = ordering == nil ? nil : Array(repeating: 0, count: count)
      var runs: [TextInputVisualRun] = []
      var runStart = 0
      for visual in 0..<count {
        let logical = ordering?.indices[visual] ?? visual
        let level = ordering?.levels[logical] ?? 0
        let wrapped = row[logical + padding]
        let character =
          level % 2 == 0 ? wrapped.character : mirroredCharacter(wrapped.character)
        let start = isPrompt ? 0 : logical
        let end = isPrompt ? 0 : logical + 1
        output.append(
          TextInputLayoutCluster(
            textRange: TextRange(TextOffset(start)..<TextOffset(end)), display: character,
            cellWidth: wrapped.cellWidth, originX: x, level: level))
        inverse?[logical] = visual
        if let ordering,
          visual + 1 == count || ordering.levels[ordering.indices[visual + 1]] != level
        {
          let lower = min(logical, ordering.indices[runStart])
          let length = visual + 1 - runStart
          runs.append(
            .init(
              logical: lower..<(lower + length), visual: runStart..<(visual + 1), level: level))
          runStart = visual + 1
        }
        x += wrapped.cellWidth
      }
      if suffix != nil { x += 1 }

      var utf16 = [0]
      var utf8 = [0]
      if !isPrompt {
        utf16.reserveCapacity(range.count + 1)
        utf8.reserveCapacity(range.count + 1)
        for index in range {
          utf16.append(utf16[utf16.count - 1] + paragraph[index].utf16.count)
          utf8.append(utf8[utf8.count - 1] + paragraph[index].utf8.count)
        }
      }
      lines.append(
        TextInputLayoutLine(
          sourceStart: sourceStart, utf16Start: utf16Start, utf16Boundaries: utf16,
          utf8Start: utf8Start, utf8Boundaries: utf8, paragraphRow: paragraphRow,
          contentCount: isPrompt ? 0 : count, origin: .init(x: 0, y: lines.count),
          cellWidth: x, breakKind: edge, isRightToLeft: rtl,
          leadingMarker: prefix, trailingMarker: suffix,
          relativeClusters: output, logicalToVisual: inverse, reorderedRuns: runs))
      sourceStart += utf16.count - 1
      utf16Start += utf16.last ?? 0
      utf8Start += utf8.last ?? 0
    }
  }
}
