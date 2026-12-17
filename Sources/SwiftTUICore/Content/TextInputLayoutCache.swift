extension String {
  /// A binding can return a copy sharing the editor's storage. Swift's
  /// ordinary equality also accepts canonically equivalent spellings, but
  /// those can have different UTF-8 and UTF-16 offsets in this source.
  package func hasSameEditingBytes(as other: String) -> Bool {
    isTriviallyIdentical(to: other)
      || (utf8.count == other.utf8.count && utf8.elementsEqual(other.utf8))
  }
}

/// An editor-owned cache. Two proposed widths are common while ScrollView
/// decides whether to reserve a vertical track. The transform is applied to
/// a value copy, so a wheel event cannot invalidate any row geometry.
package final class TextInputLayoutCache: Sendable {
  private struct Document: Sendable {
    var text: String
    var revision: UInt64?

    func matches(_ other: Document) -> Bool {
      if let revision, let current = other.revision {
        return revision == current && text.utf8.count == other.text.utf8.count
      }
      return text.hasSameEditingBytes(as: other.text)
    }
  }

  private struct Entry: Sendable {
    var source: Document
    var width: Int?
    var options: TextInputLayoutOptions
    var isPrompt: Bool
    var layout: TextInputLayoutMap
    var isASCIIWord: Bool
  }

  private struct Change: Sendable {
    var before: Document
    var after: Document
    var replaced: Range<Int>
    var insertedBytes: Int
    var insertsASCIIWord: Bool
    var insertsInlineASCII: Bool
  }

  private struct Storage: Sendable {
    var entries: [Entry] = []
    var change: Change?
    var mask: (count: Int, text: String)?
    var reflows = 0
    var incrementalReflows = 0
    var reusedRows = 0
  }

  private let storage = PlatformLock(uncheckedState: Storage())

  package init() {}

  /// Retain only the repeated mask. Building a projection after a selection
  /// change must neither inspect nor retain the secure source characters.
  package func maskedSource(count: Int) -> String {
    storage.withLock { state in
      if let mask = state.mask, mask.count == count { return mask.text }
      let text = String(repeating: "•", count: max(0, count))
      state.mask = (count, text)
      return text
    }
  }

  package var reflowCount: Int { storage.withLock { $0.reflows } }
  package var incrementalReflowCount: Int { storage.withLock { $0.incrementalReflows } }
  package var reusedRowGeometryCount: Int { storage.withLock { $0.reusedRows } }

  /// Hints are only consumed when both source snapshots and the splice's
  /// byte delta match. A transformed binding or an intervening edit can
  /// always be laid out from scratch.
  package func recordChange(
    from oldText: String, to newText: String, replacing range: Range<Int>,
    with replacement: String, revision: UInt64? = nil
  ) {
    storage.withLock { state in
      let word = replacement.utf8.allSatisfy(isASCIILetterOrDigit)
      state.change = Change(
        before: Document(text: oldText, revision: revision.map { $0 &- 1 }),
        after: Document(text: newText, revision: revision),
        replaced: range, insertedBytes: replacement.utf8.count,
        insertsASCIIWord: word,
        insertsInlineASCII: word
          || replacement.utf8.allSatisfy { $0 == 9 || (32...126).contains($0) })
    }
  }

  package func layout(
    for text: String, viewport: TextInputViewport?,
    options: TextInputLayoutOptions = .init(), revision: UInt64? = nil
  ) -> TextInputLayoutMap {
    var result = layout(
      for: text, width: viewport?.viewportRect.size.width, options: options, revision: revision)
    if let viewport {
      result.viewport = CellRect(
        origin: viewport.contentPoint(forScreenPoint: viewport.viewportRect.origin),
        size: viewport.viewportRect.size)
    }
    return result
  }

  package func layout(
    for text: String, width: Int?, options: TextInputLayoutOptions = .init(),
    isPrompt: Bool = false, revision: UInt64? = nil
  ) -> TextInputLayoutMap {
    let source = Document(text: text, revision: revision)
    let width = options.wrapping == .none ? nil : width
    func isSingleWord(_ layout: TextInputLayoutMap) -> Bool {
      !isPrompt && width != nil && options.writingDirection != .rightToLeft
        && layout.lines.last?.paragraphRow == 0 && text.utf8.allSatisfy(isASCIILetterOrDigit)
    }
    return storage.withLock { state in
      let previous = state.entries.firstIndex {
        $0.width == width && $0.options == options && $0.isPrompt == isPrompt
      }
      if let previous, state.entries[previous].source.matches(source) {
        return state.entries[previous].layout
      }

      state.reflows += 1
      let layout: TextInputLayoutMap
      let isASCIIWord: Bool
      if !isPrompt, let previous, let change = state.change,
        state.entries[previous].source.matches(change.before), source.matches(change.after),
        let updated = Self.reflow(
          change, in: state.entries[previous], reusedRows: &state.reusedRows)
      {
        layout = updated
        isASCIIWord =
          change.insertsASCIIWord
          && (state.entries[previous].isASCIIWord
            || (!change.replaced.isEmpty && isSingleWord(layout)))
        state.incrementalReflows += 1
      } else {
        layout = TextInputLayoutMapBuilder.build(
          for: text, width: width, options: options, isPrompt: isPrompt)
        isASCIIWord = isSingleWord(layout)
      }
      if let previous { state.entries.remove(at: previous) }
      state.entries.insert(
        Entry(
          source: source, width: width, options: options, isPrompt: isPrompt, layout: layout,
          isASCIIWord: isASCIIWord),
        at: 0)
      if state.entries.count > 3 { state.entries.removeLast() }
      return layout
    }
  }

  /// Graphemes can resegment on either side of an edit. Start at a stable
  /// paragraph boundary and include the paragraph containing the old end.
  /// A preceding CR can absorb an inserted LF, so include that row too.
  private static func reflow(
    _ change: Change, in entry: Entry, reusedRows: inout Int
  ) -> TextInputLayoutMap? {
    let map = entry.layout
    let range = change.replaced
    guard range.lowerBound >= 0, range.upperBound <= map.textCount else { return nil }
    let first = map.rowIndex(for: .init(offset: TextOffset(range.lowerBound)))
    let last = map.rowIndex(for: .init(offset: TextOffset(range.upperBound)))
    let lines = map.lines
    let byteStart =
      lines[first].utf8Start
      + lines[first].utf8Boundaries[range.lowerBound - lines[first].sourceStart]
    let byteEnd =
      lines[last].utf8Start
      + lines[last].utf8Boundaries[range.upperBound - lines[last].sourceStart]
    let delta = change.after.text.utf8.count - change.before.text.utf8.count
    guard byteEnd - byteStart + delta == change.insertedBytes else { return nil }

    if let width = entry.width, width > 0,
      let restart = stablePrefix(change, in: entry, width: width, first: first), restart > 0
    {
      reusedRows += restart
      return reflowASCIITail(
        change, in: entry, width: width, first: first, last: last,
        restart: restart, reusedRows: &reusedRows)
    }

    var from = lines[first].paragraphRow
    if from > 0, range.lowerBound == lines[from].sourceStart {
      from = lines[from - 1].paragraphRow
    }
    var to = last + 1
    while to < lines.count, lines[to].paragraphRow < to { to += 1 }
    let lowerByte = lines[from].utf8Start
    let upperByte = to == lines.count ? change.after.text.utf8.count : lines[to].utf8Start + delta
    let text = change.after.text
    guard lowerByte <= upperByte, upperByte <= text.utf8.count,
      let lower = text.utf8.index(text.startIndex, offsetBy: lowerByte).samePosition(in: text),
      let upper = text.utf8.index(text.startIndex, offsetBy: upperByte).samePosition(in: text)
    else { return nil }
    var replacement = TextInputLayoutMapBuilder.rows(
      for: text[lower..<upper], width: entry.width, options: entry.options)
    // The following paragraph already owns the row after this separator.
    if to < lines.count {
      guard replacement.last?.sourceRange.isEmpty == true else { return nil }
      replacement.removeLast()
    }
    var result = Array(lines[..<from])
    result.reserveCapacity(lines.count - (to - from) + replacement.count)
    for var row in replacement {
      row.origin.y += from
      row.paragraphRow += from
      row.sourceStart += lines[from].sourceStart
      row.utf16Start += lines[from].utf16Start
      row.utf8Start += lowerByte
      result.append(row)
    }
    if to < lines.count, let previous = result.last {
      let rowDelta = result.count - to
      let characterDelta = previous.sourceEnd - lines[to].sourceStart
      let utf16Delta =
        previous.utf16Start + (previous.utf16Boundaries.last ?? 0) - lines[to].utf16Start
      for var row in lines[to...] {
        row.origin.y += rowDelta
        row.paragraphRow += rowDelta
        row.sourceStart += characterDelta
        row.utf16Start += utf16Delta
        row.utf8Start += delta
        result.append(row)
      }
    }
    return TextInputLayoutMap(lines: result, width: entry.width)
  }

  /// Find a row where wrapping can resume within a single ASCII paragraph.
  /// A byte per grapheme excludes combining characters, CRLF and non-ASCII
  /// scalars. Newlines and direction overrides stay on the paragraph path.
  private static func stablePrefix(
    _ change: Change, in entry: Entry, width: Int, first: Int
  ) -> Int? {
    let map = entry.layout
    if entry.isASCIIWord, change.insertsASCIIWord {
      // Only the end of an unbroken, one-cell word can change wrap shape.
      // Leave a full width for the normal wrapper, including the row where
      // the final continuation marker may change.
      let length = min(map.textCount, change.after.text.utf8.count)
      guard width < length else { return nil }
      return map.rowIndex(for: .init(offset: TextOffset(length - width - 1)))
    }
    guard first > 1, change.insertsInlineASCII,
      entry.options.writingDirection != .rightToLeft,
      map.lines.last?.paragraphRow == 0, map.textCount == change.before.text.utf8.count
    else { return nil }
    if entry.options.wrapping == .grapheme { return first - 1 }

    // A word's width decides whether the preceding space is elided. Two
    // earlier elisions guarantee the complete word that forced the earlier
    // break is unchanged. Re-evaluate everything from that word onward.
    var sawBreak = false
    for row in map.lines[..<first].indices.reversed() where !map.lines[row].consumedRange.isEmpty {
      if sawBreak { return row + 1 }
      sawBreak = true
    }
    return nil
  }

  /// Share unchanged rows. Within a continuous letter/digit token an
  /// insertion can shift glyphs, but each still occupies one cell with the
  /// same origin and source offsets. Update just those display characters.
  private static func reflowASCIITail(
    _ change: Change, in entry: Entry, width: Int, first: Int, last: Int,
    restart: Int, reusedRows: inout Int
  ) -> TextInputLayoutMap {
    let lines = entry.layout.lines
    let start = lines[restart].sourceStart
    let text = change.after.text
    let bytes = text.utf8
    let delta = bytes.count - change.before.text.utf8.count
    let suffix = bytes.index(bytes.startIndex, offsetBy: start)
    let tail: [TextInputLayoutLine]
    let resume: Int
    if first > restart, entry.options.wrapping == .word,
      let match = matchingBreak(
        change, in: entry, start: start, last: last, delta: delta)
    {
      (tail, resume) = match
      reusedRows += lines.count - resume
    } else {
      tail = TextInputLayoutMapBuilder.rows(
        for: text[suffix...], width: width, options: entry.options,
        continuingWord: lines[restart].leadingMarker != nil)
      resume = lines.count
    }
    var result: [TextInputLayoutLine] = []
    result.reserveCapacity(restart + tail.count + (lines.count - resume))
    result.append(contentsOf: lines[..<restart])
    if first < restart {
      let range = change.replaced
      let end = range.count == change.insertedBytes ? min(range.upperBound, start) : start
      var byte = bytes.index(bytes.startIndex, offsetBy: range.lowerBound)
      for row in first..<restart {
        let base = lines[row].sourceStart
        guard base < end else { break }
        let lower = max(range.lowerBound, base) - base
        let upper = min(end, lines[row].sourceEnd) - base
        var clusters = lines[row].relativeClusters
        for i in lower..<upper {
          clusters[i].display = Character(Unicode.Scalar(bytes[byte]))
          bytes.formIndex(after: &byte)
        }
        result[row].relativeClusters = clusters
      }
    }
    func append(_ rows: ArraySlice<TextInputLayoutLine>, shift: Int) {
      for var line in rows {
        line.origin.y = result.count
        line.sourceStart += shift
        line.utf8Start += shift
        line.utf16Start += shift
        result.append(line)
      }
    }
    append(tail[...], shift: start)
    append(lines[resume...], shift: delta)
    return TextInputLayoutMap(lines: result, width: width)
  }

  /// Probe a bounded number of following rows. Stop at the start of
  /// unchanged whitespace, so the wrapper sees only complete tokens.
  /// If both layouts break at the same elided separator past the edit,
  /// the next token starts a fresh row in both and the suffix is reusable.
  private static func matchingBreak(
    _ change: Change, in entry: Entry, start: Int, last: Int, delta: Int
  ) -> (rows: [TextInputLayoutLine], resume: Int)? {
    let lines = entry.layout.lines
    let lookahead = 16
    guard lines.count - last > 2 * lookahead,
      let limit = lines[(last + 1)...(last + lookahead)].last(where: { !$0.consumedRange.isEmpty })
    else { return nil }
    // Bound speculative work even when a paste inserted many new rows or
    // an unusually long token moved the restart point far back.
    let end = limit.consumedRange.lowerBound.rawValue + delta
    guard end > start, end - start <= 8_192 else { return nil }
    let text = change.after.text
    let lower = text.utf8.index(text.startIndex, offsetBy: start)
    let upper = text.utf8.index(text.startIndex, offsetBy: end)
    let rows = TextInputLayoutMapBuilder.rows(
      for: text[lower..<upper], width: entry.width, options: entry.options)
    for (index, row) in rows.dropLast().enumerated() where !row.consumedRange.isEmpty {
      let offset = start + row.sourceEnd - delta
      guard offset >= change.replaced.upperBound else { continue }
      let resume = entry.layout.rowIndex(for: .init(offset: TextOffset(offset)))
      if resume > 0, lines[resume].sourceStart == offset,
        !lines[resume - 1].consumedRange.isEmpty
      {
        return (Array(rows[...index]), resume)
      }
    }
    return nil
  }
}
