import SwiftTUICore
import Synchronization

/// A tokenizer can tailor the Unicode default for a dictionary language.
/// Its input is one whitespace-delimited run. Ranges use Character offsets.
public struct TextWordTokenizer: Sendable {
  enum Configuration: Equatable, Sendable {
    case unicode
    case dictionary(Set<String>)
    case custom
  }

  let configuration: Configuration
  fileprivate final class Identity: Sendable {}
  fileprivate let identity = Identity()
  private let tokenize: @Sendable (String) -> [Range<Int>]

  /// Creates a local tokenizer. The editor discards invalid and overlapping ranges.
  public init(_ tokenize: @escaping @Sendable (String) -> [Range<Int>]) {
    self.init(.custom, tokenize)
  }

  private init(
    _ configuration: Configuration, _ tokenize: @escaping @Sendable (String) -> [Range<Int>]
  ) {
    self.configuration = configuration
    self.tokenize = tokenize
  }

  /// Swift's Unicode word boundaries, including intraword apostrophes,
  /// numeric punctuation and identifier connectors.
  public static let unicode = Self(.unicode) { token in
    var start = token.startIndex
    var offset = 0
    var result: [Range<Int>] = []
    for boundary in token.matches(of: /\b/.wordBoundaryKind(.default)) {
      let end = boundary.range.lowerBound
      guard start < end else { continue }
      let run = token[start..<end]
      let next = offset + run.count
      if run.unicodeScalars.contains(where: {
        $0 == "_" || $0.properties.isAlphabetic || $0.properties.numericType != nil
      }) {
        result.append(offset..<next)
      }
      start = end
      offset = next
    }
    return result
  }

  /// Splits a run using longest matches in a locale-specific word list.
  /// Unrecognized spans fall back to Unicode word boundaries.
  public static func dictionary(_ words: Set<String>) -> Self {
    let lengths = Set(words.lazy.filter { !$0.isEmpty }.map(\.count)).sorted(by: >)
    return Self(.dictionary(words)) { token in
      let letters = Array(token)
      var ranges: [Range<Int>] = []
      var start = 0
      var offset = 0
      func flush() {
        guard start < offset else { return }
        for range in unicode.ranges(in: String(letters[start..<offset])) {
          ranges.append((start + range.lowerBound)..<(start + range.upperBound))
        }
      }
      while offset < letters.count {
        if let length = lengths.first(where: {
          $0 <= letters.count - offset && words.contains(String(letters[offset..<(offset + $0)]))
        }) {
          flush()
          ranges.append(offset..<(offset + length))
          offset += length
          start = offset
        } else {
          offset += 1
        }
      }
      flush()
      return ranges
    }
  }

  /// Returns ordered, nonoverlapping word ranges in this run.
  public func ranges(in token: String) -> [Range<Int>] {
    let count = token.count
    var end = 0
    return tokenize(token).filter { range in
      guard !range.isEmpty, range.lowerBound >= end, range.upperBound <= count else {
        return false
      }
      end = range.upperBound
      return true
    }
  }
}

extension TextInputSource {
  /// Separators occupy a source grapheme. The character immediately before
  /// a separator belongs to the preceding line, the one after it to the next.
  func line(at offset: Int, paragraph: Bool = false, includingBreak: Bool = false) -> Range<Int> {
    run(at: offset, separatedBy: paragraph ? .paragraph : .line, includingBreak: includingBreak)
  }

  func selectedLines(_ selection: TextSelection) -> Range<Int> {
    let range = selection.range.offsets
    let start = line(at: range.lowerBound).lowerBound
    let last = max(range.lowerBound, range.upperBound - 1)
    return start..<line(at: last, includingBreak: true).upperBound
  }

  func word(
    at offset: Int, tokenizer: TextWordTokenizer = .unicode
  ) -> Range<Int>? {
    if let next = adjacentWord(at: offset, forward: true, tokenizer: tokenizer),
      next.contains(offset)
    {
      return next
    }
    if let previous = adjacentWord(at: offset, forward: false, tokenizer: tokenizer),
      previous.upperBound == offset
    {
      return previous
    }
    return nil
  }

  /// Only tokenize the runs being crossed. Looking up one word in a large
  /// document does not flatten the entire source into a Character array.
  func adjacentWord(
    at offset: Int, forward: Bool, tokenizer: TextWordTokenizer = .unicode
  ) -> Range<Int>? {
    var position = min(max(offset, 0), count)
    while forward ? position < count : position > 0 {
      let offset = forward ? position : position - 1
      if text[index(at: offset)].isWhitespace {
        let spaces = run(at: offset, separatedBy: .nonWhitespace)
        position = forward ? spaces.upperBound : spaces.lowerBound
        continue
      }
      let token = run(at: offset, separatedBy: .whitespace)
      let spans: [Range<Int>]
      if token.count > 512, let longWordCache {
        spans = longWordCache.ranges(in: token, tokenizer: tokenizer) { substring(token) }
      } else {
        spans = tokenizer.ranges(in: substring(token))
      }
      let relative = position - token.lowerBound
      var low = 0
      var high = spans.count
      while low < high {
        let mid = low + (high - low) / 2
        if forward ? spans[mid].upperBound <= relative : spans[mid].lowerBound < relative {
          low = mid + 1
        } else {
          high = mid
        }
      }
      let selected = forward ? low : low - 1
      if spans.indices.contains(selected) {
        let match = spans[selected]
        return (token.lowerBound + match.lowerBound)..<(token.lowerBound + match.upperBound)
      }
      position = forward ? token.upperBound : token.lowerBound
    }
    return nil
  }

  func words(tokenizer: TextWordTokenizer = .unicode) -> [Range<Int>] {
    var words: [Range<Int>] = []
    var start = text.startIndex
    var offset = 0
    func append(until end: String.Index) {
      guard start < end else { return }
      let run = String(text[start..<end])
      for range in tokenizer.ranges(in: run) {
        words.append((offset + range.lowerBound)..<(offset + range.upperBound))
      }
      offset += run.count
    }
    for index in text.indices where text[index].isWhitespace {
      append(until: index)
      start = text.index(after: index)
      offset += 1
    }
    append(until: text.endIndex)
    return words
  }
}

/// Cache one large run per immutable source. A spelling request can share
/// the source with a live view. Invoke application code outside the lock
/// and retain only the tokenizer's identity, never the application closure.
final class LongWordCache: Sendable {
  private struct Entry: Sendable {
    let range: Range<Int>
    let tokenizer: TextWordTokenizer.Identity
    let spans: [Range<Int>]
  }

  private let entry = Mutex<Entry?>(nil)

  func ranges(in range: Range<Int>, tokenizer: TextWordTokenizer, load: () -> String) -> [Range<
    Int
  >] {
    if let cached = entry.withLock({ $0 }), cached.range == range,
      cached.tokenizer === tokenizer.identity
    {
      return cached.spans
    }
    let result = tokenizer.ranges(in: load())
    entry.withLock { $0 = Entry(range: range, tokenizer: tokenizer.identity, spans: result) }
    return result
  }
}
