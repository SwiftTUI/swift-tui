/// A grapheme-cluster offset into a text input value.
package struct TextOffset: Comparable, Hashable, Sendable {
  package var rawValue: Int

  package init(_ rawValue: Int) {
    self.rawValue = max(0, rawValue)
  }

  package static func < (lhs: TextOffset, rhs: TextOffset) -> Bool {
    lhs.rawValue < rhs.rawValue
  }
}

/// A half-open grapheme-cluster range in a text input value.
package struct TextRange: Equatable, Hashable, Sendable {
  package var lowerBound: TextOffset
  package var upperBound: TextOffset

  package init(
    lowerBound: TextOffset,
    upperBound: TextOffset
  ) {
    self.lowerBound = min(lowerBound, upperBound)
    self.upperBound = max(lowerBound, upperBound)
  }

  package init(_ range: Range<TextOffset>) {
    self.init(
      lowerBound: range.lowerBound,
      upperBound: range.upperBound
    )
  }

  package var isEmpty: Bool {
    lowerBound == upperBound
  }
}

extension TextRange {
  package func clamped(to upperBound: TextOffset) -> TextRange {
    TextRange(
      lowerBound: min(lowerBound, upperBound),
      upperBound: min(self.upperBound, upperBound)
    )
  }

  package func intersects(_ other: TextRange) -> Bool {
    !isEmpty && !other.isEmpty && lowerBound < other.upperBound && other.lowerBound < upperBound
  }
}

/// Which side of a soft wrap or a change in text direction owns an insertion point.
///
/// With continuation markers disabled, `abcdef` fills a four-cell first
/// row with `abcd`. The row end and the start of `ef` share offset four.
/// The first position has upstream affinity and the second has downstream
/// affinity. Typing at either position inserts between `d` and `e`. A
/// selection between these two positions contains no text.
public enum TextEditorAffinity: Hashable, Sendable {
  /// Display the insertion point after the preceding source character.
  case upstream
  /// Display the insertion point before the following source character.
  case downstream
}

/// A grapheme boundary and its preferred visual side.
package struct TextInputPosition: Hashable, Sendable {
  package var offset: TextOffset
  package var affinity: TextEditorAffinity

  package init(offset: TextOffset, affinity: TextEditorAffinity = .downstream) {
    self.offset = offset
    self.affinity = affinity
  }
}

/// Source selection direction and visual affinity are independent. Moving
/// between the two sides of one boundary never selects a source character.
package struct TextSelection: Hashable, Sendable {
  package var anchor: TextOffset
  package var head: TextOffset
  package var anchorAffinity: TextEditorAffinity
  package var headAffinity: TextEditorAffinity

  package init(
    anchor: TextOffset,
    head: TextOffset,
    anchorAffinity: TextEditorAffinity = .downstream,
    headAffinity: TextEditorAffinity = .downstream
  ) {
    self.anchor = anchor
    self.head = head
    self.anchorAffinity = anchorAffinity
    self.headAffinity = headAffinity
  }

  package init(anchor: TextInputPosition, head: TextInputPosition) {
    self.init(
      anchor: anchor.offset, head: head.offset,
      anchorAffinity: anchor.affinity, headAffinity: head.affinity)
  }

  package static func caret(
    at offset: TextOffset, affinity: TextEditorAffinity = .downstream
  ) -> TextSelection {
    TextSelection(anchor: offset, head: offset, anchorAffinity: affinity, headAffinity: affinity)
  }

  package static func caret(at position: TextInputPosition) -> TextSelection {
    TextSelection(anchor: position, head: position)
  }

  package var readerAffinities: TextEditorAffinities {
    get {
      .init(anchorUpstream: anchorAffinity == .upstream, headUpstream: headAffinity == .upstream)
    }
    set {
      anchorAffinity = newValue.anchorUpstream ? .upstream : .downstream
      headAffinity = newValue.headUpstream ? .upstream : .downstream
    }
  }

  package var anchorPosition: TextInputPosition {
    get { TextInputPosition(offset: anchor, affinity: anchorAffinity) }
    set {
      anchor = newValue.offset
      anchorAffinity = newValue.affinity
    }
  }

  package var headPosition: TextInputPosition {
    get { TextInputPosition(offset: head, affinity: headAffinity) }
    set {
      head = newValue.offset
      headAffinity = newValue.affinity
    }
  }

  package var range: TextRange {
    TextRange(lowerBound: anchor, upperBound: head)
  }

  package var isCollapsed: Bool {
    anchor == head
  }
}
