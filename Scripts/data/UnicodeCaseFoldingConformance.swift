// Check the runtime lookup against the uncompressed default full mappings,
// including scalars that lie between adjacent case pairs in strided ranges.
@main
private struct UnicodeCaseFoldingConformance {
  static func main() {
    var expected: [UInt32: String] = [:]
    while let line = readLine() {
      let row = line.prefix(while: { $0 != "#" }).split(separator: ";")
      guard row.count >= 3, row[1] == " C" || row[1] == " F" else { continue }
      let start = UInt32(row[0], radix: 16)!
      var mapping = ""
      for value in row[2].split(separator: " ") {
        mapping.unicodeScalars.append(Unicode.Scalar(UInt32(value, radix: 16)!)!)
      }
      expected[start] = mapping
    }
    precondition(!expected.isEmpty)
    var count = 0
    for code in UInt32(0)...0x10FFFF {
      guard let scalar = Unicode.Scalar(code) else { continue }
      let folded = EditorCaseFolding.fold(Character(scalar))
      let target = expected[code] ?? String(scalar)
      precondition(
        folded.utf8.elementsEqual(target.utf8), "case fold mismatch for \(scalar.debugDescription)")
      count += 1
    }
    print("\(count) scalars, \(expected.count) full mappings")
  }
}
