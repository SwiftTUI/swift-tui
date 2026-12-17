/// The Unicode Bidirectional Algorithm, UAX #9 (Unicode 18.0), through I2.
/// Paragraph resolution precedes wrapping. L1 and L2 run on each broken row.
/// Rule numbers refer to https://www.unicode.org/reports/tr9/tr9-52.html.
struct TextBidiResolver {
  typealias Class = TextBidiClass
  let original: [Class]
  let baseLevel: UInt8
  private let scalars: [UInt32]
  private let matchingEnd: [Int: Int]
  private let firstStrong: [Int: Class]
  private var types: [Class]
  private(set) var levels: [UInt8]

  init(scalars: [UInt32], classes: [Class], requestedLevel: UInt8?) {
    // BD9, P2, P3 and X5c. Only the innermost active isolate sees each
    // strong character. The paragraph uses the sentinel key -1.
    var isolates: [Int] = []
    var ends: [Int: Int] = [:]
    var strong: [Int: Class] = [:]
    for (index, type) in classes.enumerated() {
      switch type {
      case .lri, .rli, .fsi: isolates.append(index)
      case .pdi:
        if let start = isolates.popLast() { ends[start] = index }
      case .l, .r, .al:
        let scope = isolates.last ?? -1
        if strong[scope] == nil { strong[scope] = type == .l ? .l : .r }
      default: break
      }
    }
    let base = requestedLevel ?? (strong[-1] == .r ? 1 : 0)
    baseLevel = base
    original = classes
    types = classes
    self.scalars = scalars
    matchingEnd = ends
    firstStrong = strong
    levels = Array(repeating: base, count: classes.count)
    resolveExplicitLevels()
    resolveIsolatingRunSequences()
  }

  private struct Status {
    var level: UInt8
    var override: Class?
    var isolate = false
  }

  /// X1–X8. Track overflowing embeddings separately so unmatched PDF/PDI
  /// never pop a valid isolate or an unrelated outer context.
  private mutating func resolveExplicitLevels() {
    var stack = [Status(level: baseLevel)]
    var overflowIsolates = 0
    var overflowEmbeddings = 0
    var validIsolates = 0
    for (index, type) in original.enumerated() {
      let top = stack[stack.count - 1]
      levels[index] = top.level
      switch type {
      case .rle, .rlo, .lre, .lro, .rli, .lri, .fsi:
        let isolate = type.isIsolate
        let right =
          type == .rle || type == .rlo || type == .rli
          || (type == .fsi && firstStrong[index] == .r)
        if isolate, let override = top.override { types[index] = override }
        let level = top.level + ((top.level % 2 == 1) == right ? 2 : 1)
        if level <= 125, overflowIsolates == 0, overflowEmbeddings == 0 {
          let override: Class? = type == .rlo ? .r : type == .lro ? .l : nil
          stack.append(Status(level: level, override: override, isolate: isolate))
          if isolate { validIsolates += 1 }
        } else if isolate {
          overflowIsolates += 1
        } else if overflowIsolates == 0 {
          overflowEmbeddings += 1
        }
      case .pdi:
        if overflowIsolates > 0 {
          overflowIsolates -= 1
        } else if validIsolates > 0 {
          overflowEmbeddings = 0
          while stack.count > 1 {
            if stack.removeLast().isolate { break }
          }
          validIsolates -= 1
        }
        let resumed = stack[stack.count - 1]
        levels[index] = resumed.level
        if let override = resumed.override { types[index] = override }
      case .pdf:
        if overflowIsolates == 0 {
          if overflowEmbeddings > 0 {
            overflowEmbeddings -= 1
          } else if !top.isolate, stack.count > 1 {
            stack.removeLast()
          }
        }
      case .b: levels[index] = baseLevel
      case .bn: break
      default:
        if let override = top.override { types[index] = override }
      }
    }
  }

  /// X9 and X10. Build level runs over the filtered sequence. A run
  /// ending at an isolate initiator continues at the matching PDI, skipping
  /// its contents. sos/eos always use the original explicit levels.
  private mutating func resolveIsolatingRunSequences() {
    let active = original.indices.filter { !original[$0].removed }
    let explicit = levels
    var runs: [Range<Int>] = []
    var starts: [Int: Int] = [:]
    var start = 0
    while start < active.count {
      var end = start + 1
      while end < active.count, explicit[active[end]] == explicit[active[start]] { end += 1 }
      starts[active[start]] = runs.count
      runs.append(start..<end)
      start = end
    }
    var visited = Array(repeating: false, count: runs.count)
    for index in runs.indices where !visited[index] {
      var run = index
      let first = runs[run].lowerBound
      let before = first == 0 ? baseLevel : explicit[active[first - 1]]
      let sos = Class.direction(at: max(explicit[active[first]], before))
      var indices: [Int] = []
      while true {
        visited[run] = true
        indices.append(contentsOf: active[runs[run]])
        let last = active[runs[run].upperBound - 1]
        guard let end = matchingEnd[last], let next = starts[end], next > run else { break }
        run = next
      }
      let next = runs[run].upperBound
      let last = active[next - 1]
      let after =
        next == active.count || original[last].isIsolate ? baseLevel : explicit[active[next]]
      let eos = Class.direction(at: max(explicit[last], after))
      resolveRun(indices: indices, sos: sos, eos: eos)
    }
  }

  private mutating func resolveRun(indices: [Int], sos: Class, eos: Class) {
    let embedding = Class.direction(at: levels[indices[0]])
    var run = indices.map { types[$0] }
    Self.resolveWeak(&run, sos: sos)
    resolveBrackets(&run, indices: indices, embedding: embedding, sos: sos)
    Self.resolveNeutral(&run, embedding: embedding, sos: sos, eos: eos)
    for (local, index) in indices.enumerated() {
      if levels[index] % 2 == 0 {
        // I1
        if run[local] == .r {
          levels[index] += 1
        } else if run[local] == .en || run[local] == .an {
          levels[index] += 2
        }
      } else if run[local] != .r {
        levels[index] += 1  // I2
      }
    }
  }

  private static func resolveWeak(_ run: inout [Class], sos: Class) {
    var previous = sos
    var strong = sos
    for i in run.indices {
      if run[i] == .nsm { run[i] = previous }  // W1
      previous = run[i].isIsolate || run[i] == .pdi ? .on : run[i]
      if run[i] == .l || run[i] == .r || run[i] == .al { strong = run[i] }
      if run[i] == .en, strong == .al { run[i] = .an }  // W2
      if run[i] == .al { run[i] = .r }  // W3
    }
    if run.count > 2 {
      for i in 1..<(run.count - 1) where run[i - 1] == run[i + 1] {
        // W4
        if run[i] == .cs, run[i - 1] == .an || run[i - 1] == .en {
          run[i] = run[i - 1]
        } else if run[i] == .es, run[i - 1] == .en {
          run[i] = .en
        }
      }
    }
    var index = 0
    while index < run.count {
      guard run[index] == .et else {
        index += 1
        continue
      }
      let start = index
      while index < run.count, run[index] == .et { index += 1 }
      // W5
      if (start > 0 && run[start - 1] == .en) || (index < run.count && run[index] == .en) {
        for i in start..<index { run[i] = .en }
      }
    }
    strong = sos
    for i in run.indices {
      switch run[i] {
      case .et, .es, .cs: run[i] = .on  // W6
      case .l, .r: strong = run[i]
      case .en where strong == .l: run[i] = .l  // W7
      default: break
      }
    }
  }

  /// BD16 and N0. Unicode limits nesting to 63 pending opening brackets.
  /// Pairs are resolved in opening order so nested context sees its parent.
  private func resolveBrackets(
    _ run: inout [Class], indices: [Int], embedding: Class, sos: Class
  ) {
    var stack: [(closing: UInt32, start: Int)] = []
    var pairs: [(start: Int, end: Int)] = []
    for i in run.indices where run[i] == .on {
      let scalar = scalars[indices[i]]
      if let closing = TextBidiData.opening[scalar] {
        guard stack.count < 63 else { return }
        stack.append((closing == 0x232A ? 0x3009 : closing, i))
      } else if TextBidiData.closing.contains(scalar),
        let match = stack.lastIndex(where: { $0.closing == (scalar == 0x232A ? 0x3009 : scalar) })
      {
        pairs.append((stack[match].start, i))
        stack.removeSubrange(match...)
      }
    }
    for (start, end) in pairs.sorted(by: { $0.start < $1.start }) {
      var direction: Class?
      for i in (start + 1)..<end {
        if let strong = run[i].neutralContext {
          direction = strong
          if strong == embedding { break }
        }
      }
      guard var resolved = direction else { continue }
      if resolved != embedding {
        resolved = run[..<start].reversed().lazy.compactMap(\.neutralContext).first ?? sos
      }
      for position in [start, end] {
        run[position] = resolved
        var i = position + 1
        while i < run.count, original[indices[i]] == .nsm {
          run[i] = resolved
          i += 1
        }
      }
    }
  }

  private static func resolveNeutral(
    _ run: inout [Class], embedding: Class, sos: Class, eos: Class
  ) {
    var before = sos
    var index = 0
    while index < run.count {
      if let context = run[index].neutralContext {
        before = context
        index += 1
      } else {
        let start = index
        while index < run.count, run[index].neutralContext == nil { index += 1 }
        let after = index < run.count ? run[index].neutralContext ?? eos : eos
        let direction = before == after ? after : embedding  // N1 and N2
        for i in start..<index { run[i] = direction }
      }
    }
  }
}

extension TextBidiClass {
  static func direction(at level: UInt8) -> Self { level % 2 == 0 ? .l : .r }

  var isIsolate: Bool { self == .lri || self == .rli || self == .fsi }

  var removed: Bool {
    switch self {
    case .lre, .rle, .lro, .rlo, .pdf, .bn: true
    default: false
    }
  }

  var neutralContext: Self? {
    switch self {
    case .en, .an, .r: .r
    case .l: .l
    default: nil
    }
  }

  static func classify(_ scalar: UInt32) -> Self {
    let table = TextBidiData.transitions
    var low = 0
    var high = table.count
    while low + 1 < high {
      let middle = low + (high - low) / 2
      if table[middle] >> 5 > scalar {
        high = middle
      } else {
        low = middle
      }
    }
    return Self(rawValue: UInt8(table[low] & 31)) ?? .l
  }
}
