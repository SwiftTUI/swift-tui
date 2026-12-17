import SwiftTUICore

/// Search in source graphemes. The matcher keeps the source boundary for
/// each folded character, so an expansion such as ß → ss may match "ss"
/// but neither half can be selected or replaced on its own.
struct EditorSearch {
  var query = ""
  var matchesCase = false
  var wholeWords = false
  var ranges: [Range<Int>] = []
  var index = 0
  var wrapped = false
  var current: Range<Int>? { ranges.indices.contains(index) ? ranges[index] : nil }

  mutating func update(
    in source: TextInputSource, startingAt offset: Int,
    tokenizer: TextWordTokenizer, backwards: Bool = false
  ) {
    ranges = []
    index = 0
    wrapped = false
    guard !query.isEmpty else { return }
    let needle = matchesCase ? Array(query) : query.flatMap { $0.uppercased().lowercased() }
    guard !needle.isEmpty else { return }

    var starts: Set<Int> = []
    var ends: Set<Int> = []
    if wholeWords {
      for range in source.words(tokenizer: tokenizer) {
        starts.insert(range.lowerBound)
        ends.insert(range.upperBound)
      }
    }
    var fallback = [Int](repeating: 0, count: needle.count)
    var length = 0
    for i in 1..<needle.count {
      while length > 0 && needle[i] != needle[length] { length = fallback[length - 1] }
      if needle[i] == needle[length] { length += 1 }
      fallback[i] = length
    }

    var boundaries = [Int](repeating: 0, count: needle.count)
    var position = 0
    var matched = 0
    func consume(_ character: Character, start: Int, end: Int) {
      boundaries[position] = start
      position = (position + 1) % needle.count
      while matched > 0 && character != needle[matched] { matched = fallback[matched - 1] }
      if character == needle[matched] { matched += 1 }
      guard matched == needle.count else { return }
      let start = boundaries[position]
      if start >= 0 && end >= 0 && (!wholeWords || (starts.contains(start) && ends.contains(end))) {
        ranges.append(start..<end)
        matched = 0
      } else {
        matched = fallback[matched - 1]
      }
    }
    for (offset, original) in source.text.enumerated() {
      if matchesCase {
        consume(original, start: offset, end: offset + 1)
      } else {
        let folded = original.uppercased().lowercased()
        for i in folded.indices {
          consume(
            folded[i], start: i == folded.startIndex ? offset : -1,
            end: folded.index(after: i) == folded.endIndex ? offset + 1 : -1)
        }
      }
    }
    guard !ranges.isEmpty else { return }
    if backwards {
      if let found = ranges.lastIndex(where: { $0.upperBound <= offset }) {
        index = found
      } else {
        index = ranges.count - 1
        wrapped = true
      }
    } else if let found = ranges.firstIndex(where: { $0.lowerBound >= offset }) {
      index = found
    } else {
      wrapped = true
    }
  }

  mutating func step(_ delta: Int) {
    guard !ranges.isEmpty else { return }
    let next = index + delta
    index = (next % ranges.count + ranges.count) % ranges.count
    wrapped = index != next
  }

  var summary: String {
    let wrapped = wrapped ? " · Wrapped" : ""
    return ranges.isEmpty ? "No matches" : "\(index + 1) of \(ranges.count)" + wrapped
  }

  /// Visit unmodified source slices from back to front, then concatenate
  /// once. This preserves original offsets even when a replacement joins a
  /// neighboring grapheme and avoids repeatedly copying the entire document.
  func replacement(
    in value: TextInputValue, with text: String, all: Bool,
    traits: TextInputTraits, reducer: TextInputReducer
  ) -> TextInputMutation? {
    guard let current else { return nil }
    if !all { return reducer.replace(value, range: current, with: text, traits: traits) }
    guard let first = ranges.first, let last = ranges.last,
      text.utf8.count <= (8 * 1024 * 1024) / ranges.count
    else { return nil }
    var suffixes: [Substring] = []
    var end = value.source.index(at: last.upperBound)
    let inserted = text[...]
    for range in ranges.reversed() {
      let upper = value.source.index(at: range.upperBound)
      suffixes.append(value.text[upper..<end])
      suffixes.append(inserted)
      end = value.source.index(at: range.lowerBound)
    }
    let result = suffixes.reversed().joined()
    return reducer.replace(
      value, range: first.lowerBound..<last.upperBound, with: String(result), traits: traits)
  }
}
