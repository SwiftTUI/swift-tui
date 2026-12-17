/// Full, locale-independent Unicode case folding. Fold one source grapheme
/// at a time so expanded matches keep their original selection boundaries.
enum EditorCaseFolding {
  static func fold(_ character: Character) -> String {
    if let byte = character.asciiValue {
      return String(Unicode.Scalar((65...90).contains(byte) ? byte + 32 : byte))
    }
    var result = ""
    for scalar in character.unicodeScalars {
      if let expansion = EditorCaseFoldData.expansions[scalar.value] {
        result.append(expansion)
      } else {
        result.unicodeScalars.append(foldScalar(scalar))
      }
    }
    return result
  }

  private static func foldScalar(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
    let value = scalar.value
    let ranges = EditorCaseFoldData.ranges
    var lower = 0
    var upper = ranges.count
    while lower < upper {
      let mid = (lower + upper) / 2
      let range = ranges[mid]
      if value < range.first {
        upper = mid
      } else if value > range.last {
        lower = mid + 1
      } else {
        let delta = value - range.first
        guard delta % range.stride == 0 else { return scalar }
        return Unicode.Scalar(range.mapped + delta) ?? scalar
      }
    }
    return scalar
  }
}
