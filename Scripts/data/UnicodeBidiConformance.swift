// A standalone driver for the two normative UAX #9 conformance files.
// Scripts/generate_editor_unicode.py verifies their digests before invoking this.
private struct ConformanceFailure: Error {}

@main
private struct UnicodeBidiConformance {
  private static let names: [String: TextBidiClass] = {
    var result: [String: TextBidiClass] = [:]
    for id in UInt8.min...UInt8.max {
      if let type = TextBidiClass(rawValue: id) {
        result[String(describing: type).uppercased()] = type
      }
    }
    return result
  }()

  private var cases = 0
  private var failures = 0
  private var expectedLevels: [UInt8?] = []
  private var expectedOrder: [Int] = []

  static func main() throws {
    var runner = Self()
    while let line = readLine() {
      if line.isEmpty || line.hasPrefix("#") { continue }
      try runner.read(line)
    }
    print("\(runner.cases) cases, \(runner.failures) mismatches")
    if runner.cases == 0 || runner.failures != 0 { throw ConformanceFailure() }
  }

  private mutating func read(_ line: String) throws {
    if line.hasPrefix("@Levels:") {
      expectedLevels = line.split(whereSeparator: \.isWhitespace).dropFirst().map { UInt8($0) }
      return
    }
    if line.hasPrefix("@Reorder:") {
      expectedOrder = line.split(whereSeparator: \.isWhitespace).dropFirst().compactMap { Int($0) }
      return
    }
    if line.hasPrefix("@") { return }
    let fields = line.split(separator: ";", omittingEmptySubsequences: false)
    switch fields.count {
    case 5:
      let scalars = fields[0].split(separator: " ").compactMap { UInt32($0, radix: 16) }
      expectedLevels = fields[3].split(separator: " ").map { UInt8($0) }
      expectedOrder = fields[4].split(separator: " ").compactMap { Int($0) }
      try check(
        line, scalars: scalars, types: scalars.map(TextBidiClass.classify),
        requested: fields[1] == "2" ? nil : UInt8(fields[1]), expected: UInt8(fields[2]))
    case 2:
      let types = fields[0].split(separator: " ").compactMap { Self.names[String($0)] }
      let scalars = Array(repeating: UInt32(0), count: types.count)
      guard let mask = Int(fields[1].filter { !$0.isWhitespace }, radix: 16) else {
        throw ConformanceFailure()
      }
      let levels: [(Int, UInt8?)] = [(1, nil), (2, 0), (4, 1)]
      for (flag, level) in levels where flag & mask != 0 {
        try check(line, scalars: scalars, types: types, requested: level, expected: nil)
      }
    default: throw ConformanceFailure()
    }
  }

  private mutating func check(
    _ line: String, scalars: [UInt32], types: [TextBidiClass],
    requested: UInt8?, expected: UInt8?
  ) throws {
    guard types.count == expectedLevels.count else { throw ConformanceFailure() }
    let resolution = TextBidiResolver(
      scalars: scalars, classes: types, requestedLevel: requested)
    let visual = TextBidiOrdering(
      levels: resolution.levels, types: types, baseLevel: resolution.baseLevel)
    let order = visual.indices.filter { !types[$0].removed }
    let levels: [UInt8?] = types.indices.map { types[$0].removed ? nil : visual.levels[$0] }
    cases += 1
    if levels != expectedLevels || order != expectedOrder
      || (expected ?? resolution.baseLevel) != resolution.baseLevel
    {
      if failures < 10 {
        print("Mismatch", line, "base", resolution.baseLevel, "levels", levels, "order", order)
      }
      failures += 1
    }
  }
}
