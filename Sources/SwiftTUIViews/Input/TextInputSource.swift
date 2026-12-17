import SwiftTUICore

/// Sparse grapheme boundaries shared by all selections over the same string.
/// The byte and UTF-16 columns let native edits and undo use the same index.
/// On replacement only the affected clusters and their neighbors are walked.
package struct TextInputSource: Sendable {
  /// Counts make the next/previous block containing a separator searchable
  /// without rescanning the rest of a long logical line or word.
  enum Separator {
    case line, paragraph, whitespace, nonWhitespace

    func matches(_ character: Character) -> Bool {
      switch self {
      case .line: character.isNewline
      case .paragraph: character.isNewline && character != "\u{2028}"
      case .whitespace: character.isWhitespace
      case .nonWhitespace: !character.isWhitespace
      }
    }
  }

  private struct Stop: Sendable {
    var character = 0
    var byte = 0
    var utf16 = 0
    var spaces = 0
    var lines = 0
    var paragraphs = 0

    func breaks(_ separator: Separator) -> Int {
      switch separator {
      case .line: lines
      case .paragraph: paragraphs
      case .whitespace: spaces
      case .nonWhitespace: character - spaces
      }
    }

    mutating func advance(over cluster: Character) {
      character += 1
      byte += cluster.utf8.count
      utf16 += cluster.utf16.count
      if cluster.isWhitespace {
        spaces += 1
        if cluster.isNewline {
          lines += 1
          if cluster != "\u{2028}" { paragraphs += 1 }
        }
      }
    }
  }

  private let stops: [Stop]
  let longWordCache: LongWordCache?
  package let text: String
  package var count: Int { stops.last?.character ?? 0 }
  package var utf16Count: Int { stops.last?.utf16 ?? 0 }

  package init(_ text: String) {
    self.text = text
    var table = [Stop()]
    var cursor = Stop()
    for character in text {
      cursor.advance(over: character)
      if cursor.character.isMultiple(of: 128) { table.append(cursor) }
    }
    if table.last?.character != cursor.character { table.append(cursor) }
    stops = table
    longWordCache = cursor.character > 512 ? LongWordCache() : nil
  }

  private init(text: String, stops: [Stop]) {
    self.text = text
    self.stops = stops
    longWordCache = (stops.last?.character ?? 0) > 512 ? LongWordCache() : nil
  }

  private func lastStop(where matches: (Stop) -> Bool) -> Int {
    var low = 0
    var high = stops.count
    while low < high {
      let mid = low + (high - low) / 2
      if matches(stops[mid]) { low = mid + 1 } else { high = mid }
    }
    return max(0, low - 1)
  }

  private func index(at stop: Stop) -> String.Index {
    text.utf8.index(text.utf8.startIndex, offsetBy: stop.byte)
  }

  package func index(at offset: Int) -> String.Index {
    let character = min(max(0, offset), count)
    let stop = stops[lastStop { $0.character <= character }]
    return text.index(index(at: stop), offsetBy: character - stop.character)
  }

  /// Returns the run before the next separator. The separator at the
  /// requested position belongs to the preceding run, if included.
  func run(at offset: Int, separatedBy separator: Separator, includingBreak: Bool = false)
    -> Range<Int>
  {
    let offset = max(0, min(count, offset))
    guard let last = stops.last, last.breaks(separator) > 0 else { return 0..<count }
    let base = stops[lastStop { $0.character <= offset }]
    var rank = base.breaks(separator)
    var cursor = index(at: base)
    for _ in base.character..<offset {
      if separator.matches(text[cursor]) { rank += 1 }
      text.formIndex(after: &cursor)
    }

    var lower = 0
    if rank > 0 {
      let end = stops[lastStop { $0.breaks(separator) < rank } + 1]
      lower = min(offset, end.character)
      var i = lower == offset ? cursor : index(at: end)
      while lower > 0 {
        text.formIndex(before: &i)
        if separator.matches(text[i]) { break }
        lower -= 1
      }
    }
    var upper = count
    if rank < last.breaks(separator) {
      let start = stops[lastStop { $0.breaks(separator) <= rank }]
      upper = max(offset, start.character)
      var i = upper == offset ? cursor : index(at: start)
      while upper < count && !separator.matches(text[i]) {
        text.formIndex(after: &i)
        upper += 1
      }
      if includingBreak && upper < count { upper += 1 }
    }
    return lower..<upper
  }

  package func substring(_ range: Range<Int>) -> String {
    String(text[index(at: range.lowerBound)..<index(at: range.upperBound)])
  }

  package func utf16Offset(at character: Int) -> Int {
    let stop = stops[lastStop { $0.character <= character }]
    return stop.utf16 + text[index(at: stop)..<index(at: character)].utf16.count
  }

  package enum Rounding {
    case strict, down, up
  }

  /// Accessibility and ordinary edits require true boundaries. A marked
  /// range may round outward so a candidate cannot split a cluster.
  package func offset(utf16: Int, rounding: Rounding = .strict) -> Int? {
    guard (0...utf16Count).contains(utf16) else { return nil }
    var stop = stops[lastStop { $0.utf16 <= utf16 }]
    var index = index(at: stop)
    while stop.utf16 < utf16 {
      stop.advance(over: text[index])
      text.formIndex(after: &index)
    }
    if stop.utf16 == utf16 { return stop.character }
    switch rounding {
    case .strict: return nil
    case .down: return stop.character - 1
    case .up: return stop.character
    }
  }

  /// A host may commit a complete preedit or accessibility value. Find the
  /// smallest changed span in the original graphemes without retaining either
  /// full snapshot in history. UTF-8 comparison preserves normalization edits.
  func change(to other: Self) -> TextSourceChange? {
    if text.isTriviallyIdentical(to: other.text) { return nil }
    let original = text.utf8
    let updated = other.text.utf8
    let difference = updated.count - original.count
    func matches(_ start: Int, _ end: Int, shift: Int) -> Bool {
      guard start + shift >= 0, end + shift <= updated.count else { return false }
      let lower = original.index(original.startIndex, offsetBy: start)
      let upper = original.index(lower, offsetBy: end - start)
      let next = updated.index(updated.startIndex, offsetBy: start + shift)
      let limit = updated.index(next, offsetBy: end - start)
      return original[lower..<upper].elementsEqual(updated[next..<limit])
    }

    // Skip equal sparse blocks, then examine at most one block on each side.
    var left = stops[0]
    for stop in stops.dropFirst() {
      guard matches(left.byte, stop.byte, shift: 0) else { break }
      left = stop
    }
    var lower = index(at: left)
    while lower < text.endIndex {
      let next = text.index(after: lower)
      let byte = original.distance(from: original.startIndex, to: next)
      guard matches(left.byte, byte, shift: 0) else { break }
      left.character += 1
      left.byte = byte
      lower = next
    }
    if left.character == count && difference == 0 { return nil }
    var right = stops[stops.count - 1]
    for stop in stops.reversed().dropFirst() {
      guard stop.byte + min(0, difference) >= left.byte,
        matches(stop.byte, right.byte, shift: difference)
      else { break }
      right = stop
    }
    var upper = index(at: right)
    while upper > lower {
      let previous = text.index(before: upper)
      let byte = original.distance(from: original.startIndex, to: previous)
      guard byte + difference >= left.byte, matches(byte, right.byte, shift: difference)
      else { break }
      right.character -= 1
      right.byte = byte
      upper = previous
    }
    // A splice can join a neighboring grapheme on the new side. The shared
    // byte runs still end at Unicode scalar boundaries.
    let begin = updated.index(updated.startIndex, offsetBy: left.byte)
    let end = updated.index(updated.startIndex, offsetBy: right.byte + difference)
    return .init(
      byte: left.byte, removed: String(text[lower..<upper]),
      inserted: String(other.text.unicodeScalars[begin..<end]),
      range: left.character..<right.character)
  }

  package func replacing(
    _ range: Range<Int>, with replacement: String
  ) -> (source: Self, caret: Int, change: TextSourceChange) {
    let lower = index(at: range.lowerBound)
    let upper = index(at: range.upperBound)
    let byte = text.utf8.distance(from: text.startIndex, to: lower)
    let change = TextSourceChange(
      byte: byte, removed: String(text[lower..<upper]), inserted: replacement, range: range)
    let edited = replacingBytes(change, reversed: false)
    return (edited.source, edited.caret, change)
  }

  /// Undo addresses the original scalar-aligned UTF-8 patch. After a join
  /// that address can lie *inside* a new grapheme, e.g. after typing an accent.
  package func replacingBytes(
    _ change: TextSourceChange, reversed: Bool
  ) -> (source: Self, caret: Int) {
    let removed = reversed ? change.inserted : change.removed
    let inserted = reversed ? change.removed : change.inserted
    let byte = change.byte
    let insertionEnd = byte + inserted.utf8.count
    let removedEnd = byte + removed.utf8.count
    let delta = insertionEnd - removedEnd
    let lower = text.utf8.index(text.startIndex, offsetBy: byte)
    let upper = text.utf8.index(lower, offsetBy: removed.utf8.count)
    var result = text
    result.unicodeScalars.replaceSubrange(lower..<upper, with: inserted.unicodeScalars)

    // Begin strictly before the replacement. Even a zero-length insertion
    // may combine with the cluster to its left. Resume the old index only
    // after reaching a shared boundary in the unchanged suffix. Regional
    // indicator parity can delay that boundary arbitrarily.
    let first = lastStop { $0.byte < byte }
    var cursor = stops[first]
    var table = Array(stops[...first])
    var resume = lastStop { $0.byte <= removedEnd } + 1
    var caret: Int? = cursor.byte >= insertionEnd ? cursor.character : nil
    var index = result.utf8.index(result.startIndex, offsetBy: cursor.byte)
    while index < result.endIndex {
      cursor.advance(over: result[index])
      result.formIndex(after: &index)
      if caret == nil && cursor.byte >= insertionEnd { caret = cursor.character }
      if cursor.character - (table.last?.character ?? 0) >= 128 { table.append(cursor) }
      while resume < stops.count && stops[resume].byte + delta < cursor.byte { resume += 1 }
      if resume < stops.count && stops[resume].byte + delta == cursor.byte {
        let countDelta = cursor.character - stops[resume].character
        let utf16Delta = cursor.utf16 - stops[resume].utf16
        let spaceDelta = cursor.spaces - stops[resume].spaces
        let lineDelta = cursor.lines - stops[resume].lines
        let paragraphDelta = cursor.paragraphs - stops[resume].paragraphs
        if cursor.character - (table.last?.character ?? 0) >= 64 { table.append(cursor) }
        for original in stops[(resume + 1)...] {
          cursor = Stop(
            character: original.character + countDelta,
            byte: original.byte + delta, utf16: original.utf16 + utf16Delta,
            spaces: original.spaces + spaceDelta, lines: original.lines + lineDelta,
            paragraphs: original.paragraphs + paragraphDelta)
          table.append(cursor)
        }
        break
      }
    }
    if table.last?.byte != cursor.byte { table.append(cursor) }
    return (Self(text: result, stops: table), caret ?? cursor.character)
  }
}

/// A single reversible patch. Keep only the altered bytes, including when
/// the two strings happen to be canonically equivalent in Swift.
package struct TextSourceChange: Equatable, Sendable {
  var byte: Int
  var removed: String
  var inserted: String
  var range: Range<Int>
  var byteCount: Int { removed.utf8.count + inserted.utf8.count }
  var changesBytes: Bool { !removed.hasSameEditingBytes(as: inserted) }
}

extension TextRange {
  package var offsets: Range<Int> { lowerBound.rawValue..<upperBound.rawValue }
  package init(offsets: Range<Int>) {
    self.init(
      lowerBound: TextOffset(offsets.lowerBound), upperBound: TextOffset(offsets.upperBound))
  }
}
