/// The base writing direction of a paragraph. Embedded runs retain their own direction.
///
/// The editor resolves directional runs before wrapping and orders each
/// displayed row visually. Horizontal arrows and row edges follow that
/// order. A copied selection preserves the logical source order.
public enum TextEditorWritingDirection: Hashable, Sendable {
  /// Infer each paragraph's direction from its first strong character.
  /// A paragraph without a strong character defaults to left-to-right.
  case automatic
  /// Lay out each paragraph with a left-to-right base direction.
  case leftToRight
  /// Lay out each paragraph with a right-to-left base direction.
  case rightToLeft
}

/// Resolve direction by scalar, then keep each extended grapheme intact for
/// cell layout. Invisible controls retain zero-width source stops for editing.
struct TextBidiParagraph {
  let baseLevel: UInt8
  private let types: [TextBidiClass]
  private let levels: [UInt8]

  init(_ characters: [Character], direction: TextEditorWritingDirection) {
    // With no strong RTL or formatting scalar, the default LTR paragraph
    // has identity ordering. Skip the bidi working arrays for ASCII text.
    guard direction == .rightToLeft || !characters.allSatisfy(\.isASCII) else {
      baseLevel = 0
      types = []
      levels = []
      return
    }
    var scalars: [UInt32] = []
    var starts: [Int] = []
    starts.reserveCapacity(characters.count)
    scalars.reserveCapacity(characters.count)
    for character in characters {
      starts.append(scalars.count)
      scalars.append(contentsOf: character.unicodeScalars.map(\.value))
    }
    let classes = scalars.map(TextBidiClass.classify)
    let requested: UInt8? =
      switch direction {
      case .automatic: nil
      case .leftToRight: 0
      case .rightToLeft: 1
      }
    let resolved = TextBidiResolver(scalars: scalars, classes: classes, requestedLevel: requested)
    baseLevel = resolved.baseLevel
    types = starts.map { classes[$0] }
    levels = starts.map { resolved.levels[$0] }
  }

  func order(in range: Range<Int>) -> TextBidiOrdering? {
    guard !levels.isEmpty, !range.isEmpty else { return nil }
    return TextBidiOrdering(
      levels: Array(levels[range]), types: Array(types[range]), baseLevel: baseLevel)
  }
}

struct TextBidiOrdering {
  let levels: [UInt8]
  let indices: [Int]

  init(levels input: [UInt8], types: [TextBidiClass], baseLevel: UInt8) {
    // L1. Reset trailing separators and whitespace using the original
    // bidi classes, before either overrides or neutral resolution.
    var levels = input
    var trailing = true
    for i in types.indices.reversed() {
      let type = types[i]
      if type.removed { continue }
      if type == .s || type == .b {
        trailing = true
      } else if type != .ws && type != .pdi && !type.isIsolate {
        trailing = false
      }
      if trailing { levels[i] = baseLevel }
    }
    // Reinsert X9 controls for source indexing. Assign the previous visible
    // level so they cannot split a run and change its visual ordering.
    for i in types.indices where types[i].removed {
      levels[i] = i == 0 ? baseLevel : levels[i - 1]
    }
    self.levels = levels
    // L2. Reverse consecutive ranges at each level, from the maximum
    // through the lowest odd level. Graphemes stay atomic (L3).
    var order = Array(types.indices)
    var level = levels.max() ?? 0
    while level > 0 {
      var index = 0
      while index < levels.count {
        guard levels[index] >= level else {
          index += 1
          continue
        }
        let start = index
        while index < levels.count, levels[index] >= level { index += 1 }
        order[start..<index].reverse()
      }
      level -= 1
    }
    indices = order
  }
}

/// L4. Substitute a paired glyph only in the painted projection. The
/// logical source and any combining marks stay untouched.
func mirroredCharacter(_ character: Character) -> Character {
  let scalars = character.unicodeScalars
  guard let first = scalars.first, let paired = TextBidiData.mirrors[first.value],
    let replacement = Unicode.Scalar(paired)
  else { return character }
  var result = String(replacement)
  result.unicodeScalars.append(contentsOf: scalars.dropFirst())
  return result.first ?? character
}
