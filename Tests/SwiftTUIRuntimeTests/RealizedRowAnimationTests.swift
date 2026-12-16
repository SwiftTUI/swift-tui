import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport
import SwiftTUIViews
import Testing

@MainActor
@Suite struct RealizedRowAnimationTests {
  enum Mode: CaseIterable, Sendable {
    case withAnimation, transaction, valueGate, outerOpacity
  }

  private final class Realizations {
    var indices: Set<Int> = []
  }

  private struct Scene: View {
    let list: Bool
    let mode: Mode
    let realized: Realizations
    @State private var changed = false
    nonisolated var curve: Animation { .linear(duration: .seconds(1)) }

    var body: some View {
      VStack(alignment: .leading, spacing: 0) {
        Text("animate").focusable().onKeyPress(.character("a")) { _ in
          switch mode {
          case .withAnimation, .outerOpacity: withAnimation(curve) { changed.toggle() }
          case .transaction, .valueGate: changed.toggle()
          }
          return .handled
        }
        if list {
          List(0..<1_000, id: \.self) { row($0) }.frame(height: 6)
        } else {
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
              ForEach(0..<1_000, id: \.self) { row($0) }
            }
          }
        }
      }
    }

    @ViewBuilder private func row(_ index: Int) -> some View {
      let _ = realized.indices.insert(index)
      let text = Text("X\(index)").foregroundStyle(Color.white)
      switch mode {
      case .withAnimation: text.offset(x: changed ? 8 : 0)
      case .transaction:
        text.offset(x: changed ? 8 : 0).transaction { $0.animation = curve }
      case .valueGate:
        text.offset(x: changed ? 8 : 0).animation(curve, value: changed)
      case .outerOpacity:
        text.transaction { $0.disablesAnimations = true }.opacity(changed ? 0.9 : 0.1)
      }
    }
  }

  @Test(
    "visible lazy rows paint the midpoint and endpoint without visiting the dataset",
    arguments: [false, true], Mode.allCases)
  func rowPresentation(list: Bool, mode: Mode) throws {
    let realized = Realizations()
    let harness = try RunLoopTestHarness(size: .init(width: 32, height: 8)) {
      Scene(list: list, mode: mode, realized: realized)
    }
    defer { harness.shutdown() }

    func sample() throws -> (x: Int, brightness: Double) {
      for line in harness.frame.cells {
        if let x = line.firstIndex(where: { $0.character == "X" }) {
          return (x, line[x].style?.foregroundColor?.red ?? 1)
        }
      }
      throw IssueError.noVisibleRow
    }

    let start = try sample()
    try harness.press(KeyPress(.character("a")))
    try harness.advance(by: .milliseconds(500))
    let middle = try sample()
    try harness.advance(by: .milliseconds(600))
    let end = try sample()
    if mode == .outerOpacity {
      #expect(start.brightness < middle.brightness && middle.brightness < end.brightness)
    } else {
      #expect(middle.x > start.x && middle.x < end.x)
      #expect(end.x == start.x + 8)
    }
    #expect(realized.indices.count < 100)
  }

  private enum IssueError: Error { case noVisibleRow }
}

extension RealizedRowAnimationTests {
  enum Control: CaseIterable, Sendable { case list, table }

  @MainActor
  private final class RowLog {
    var built: Set<Int> = []
    var builds = 0
    var taps: [Int] = []
    var completions = 0
    var progress: [Double] = []

    func recordBuild(_ index: Int) {
      built.insert(index)
      builds += 1
    }
  }

  private struct MembershipScene: View {
    let control: Control
    let count: Int
    let log: RowLog
    var attachedCurve = false
    @State private var filtered = false

    var body: some View {
      let rows = (filtered ? 1 : 0)..<count
      VStack(alignment: .leading, spacing: 0) {
        Text("filter").focusable().onKeyPress(.character("f")) { _ in
          withAnimation(.linear(duration: .milliseconds(330))) {
            filtered.toggle()
          } completion: {
            log.completions += 1
          }
          return .handled
        }
        switch control {
        case .list:
          List(rows, id: \.self) { row($0) }.frame(height: 6)
        case .table:
          Table(rows, id: \.self, columns: [.init("Rows", width: 12)]) { row($0) }.frame(height: 6)
        }
      }
    }

    private func row(_ index: Int) -> some View {
      log.recordBuild(index)
      return Text(index == 0 ? "Xzero" : "row-\(index)")
        .foregroundStyle(Color.white)
        .onTapGesture { log.taps.append(index) }
        .transition(
          attachedCurve
            ? AnyTransition.opacity.animation(.linear(duration: .milliseconds(330))) : .opacity)
    }
  }

  @Test(
    "data edits fade the requested row without making its image interactive",
    arguments: Control.allCases, [20, 1_000])
  func rowMembership(control: Control, count: Int) throws {
    let log = RowLog()
    let harness = try RunLoopTestHarness(size: .init(width: 32, height: 8)) {
      MembershipScene(control: control, count: count, log: log)
    }
    defer { harness.shutdown() }

    func sample() throws -> (point: Point, brightness: Double) {
      let cells = harness.frame.cells
      let y = try #require(
        cells.firstIndex { $0.contains { $0.character == "X" } },
        "\(harness.lines)")
      let x = try #require(cells[y].firstIndex { $0.character == "X" })
      return (
        Point(x: Double(x) + 0.5, y: Double(y) + 0.5),
        try #require(cells[y][x].style?.foregroundColor?.red)
      )
    }
    let start = try sample()
    let half = Color.white.mixed(with: Theme.default.background, amount: 0.5).red
    try harness.press(KeyPress(.character("f")))
    #expect(try sample().brightness == start.brightness)
    try harness.advance(by: .milliseconds(165))
    let exit = try sample()
    #expect(abs(exit.brightness - half) < 1e-9)
    #expect(log.completions == 0)
    try harness.advance(by: .milliseconds(165))
    #expect(!harness.lines.contains { $0.contains("X") })
    #expect(harness.lines.contains { $0.contains("row-1") })
    #expect(log.completions == 1)
    #expect(harness.nextWake == nil)
    try harness.press(KeyPress(.character("f")))
    #expect(!harness.lines.contains { $0.contains("X") })
    try harness.advance(by: .milliseconds(165))
    #expect(abs(try sample().brightness - half) < 1e-9)
    try harness.advance(by: .milliseconds(165))
    #expect(try sample().brightness == start.brightness)
    #expect(log.completions == 2)
    #expect(harness.nextWake == nil)
    // Clicking changes focus, so exercise input after the key-driven cycle.
    // The old glyph still draws, but only its live replacement gets the tap.
    try harness.press(KeyPress(.character("f")))
    try harness.advance(by: .milliseconds(165))
    #expect(try sample().point == start.point)
    try harness.send(.init(kind: .down(.primary), location: start.point))
    try harness.send(.init(kind: .up(.primary), location: start.point))
    #expect(log.taps == [1])
    try harness.advance(by: .milliseconds(165))
    #expect(log.completions == 3)
    #expect(harness.nextWake == nil)
    #expect(log.built.count < 30)
    // Even rebuilding the entire six-line window on every tick stays
    // below this budget, independently of the size of the data source.
    #expect(log.builds < 300)
  }

  @Test(
    "a quick return replaces the departure and scrolling does not animate membership",
    arguments: Control.allCases)
  func rowReturnAndScroll(control: Control) throws {
    let log = RowLog()
    let harness = try RunLoopTestHarness(size: .init(width: 32, height: 8)) {
      MembershipScene(control: control, count: 1_000, log: log, attachedCurve: true)
    }
    defer { harness.shutdown() }
    func brightness() throws -> Double {
      let matches = harness.frame.cells.flatMap { $0 }.filter { $0.character == "X" }
      #expect(matches.count == 1)
      return try #require(matches.first?.style?.foregroundColor?.red)
    }
    try harness.press(KeyPress(.character("f")))
    try harness.advance(by: .milliseconds(99))
    let before = try brightness()
    try harness.press(KeyPress(.character("f")))
    #expect(abs(try brightness() - before) < 0.01)
    try harness.advance(by: .milliseconds(330))
    #expect(try brightness() == 1)
    #expect(log.completions == 2)
    #expect(harness.nextWake == nil)
    let point = Point(x: 4.5, y: 4.5)
    try harness.send(.init(kind: .scrolled(deltaX: 0, deltaY: 90), location: point))
    #expect(!harness.lines.contains { $0.contains("X") })
    #expect(harness.nextWake == nil)
    try harness.send(.init(kind: .scrolled(deltaX: 0, deltaY: -90), location: point))
    #expect(try brightness() == 1)
    #expect(harness.nextWake == nil)
    #expect(log.built.count < 100)
  }

  private struct Indent: ViewModifier, Animatable {
    var progress: Double
    let log: RowLog

    nonisolated var animatableData: Double {
      get { progress }
      set { progress = newValue }
    }

    func body(content: Content) -> some View {
      let _ = log.progress.append(progress)
      content.padding(.leading, Int((10 * (1 - progress)).rounded()))
    }
  }

  private struct ChildScene: View {
    let lazy: Bool
    let log: RowLog
    @State private var shown = false

    var body: some View {
      VStack(alignment: .leading, spacing: 0) {
        Text("toggle").focusable().onKeyPress(.character("t")) { _ in
          withAnimation(.linear(duration: .milliseconds(800))) {
            shown.toggle()
          } completion: {
            log.completions += 1
          }
          return .handled
        }
        if lazy {
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
              ForEach(0..<1_000, id: \.self) { row($0) }
            }
          }.frame(height: 6)
        } else {
          VStack(alignment: .leading, spacing: 0) { row(0) }
        }
      }
    }

    private func row(_ index: Int) -> some View {
      log.recordBuild(index)
      return HStack(spacing: 0) {
        Text(index == 0 ? "A" : "-")
        if index == 0 && shown {
          Text("X").transition(
            .modifier(
              active: Indent(progress: 0, log: log), identity: Indent(progress: 1, log: log)))
        }
      }.frame(width: 24, height: 1, alignment: .leading)
    }
  }

  @Test(
    "a child in a surviving row plays both phases of its padding transition",
    arguments: [false, true])
  func rowChildTransition(lazy: Bool) throws {
    let log = RowLog()
    let harness = try RunLoopTestHarness(size: .init(width: 32, height: 8)) {
      ChildScene(lazy: lazy, log: log)
    }
    defer { harness.shutdown() }
    func indent() throws -> Int {
      let row = try #require(harness.frame.cells.first { $0.contains { $0.character == "A" } })
      let anchor = try #require(row.firstIndex { $0.character == "A" })
      let child = try #require(row.firstIndex { $0.character == "X" }, "\(harness.lines)")
      return child - anchor - 1
    }
    for inserting in [true, false] {
      log.progress.removeAll()
      try harness.press(KeyPress(.character("t")))
      #expect(try indent() == (inserting ? 10 : 0))
      #expect(try harness.advance(by: .milliseconds(396)) == 12)
      let sample = try #require(log.progress.last)
      #expect(abs(sample - (inserting ? 0.495 : 0.505)) < 1e-9)
      #expect(try indent() == 5)
      #expect(log.completions == (inserting ? 0 : 1))
      #expect(try harness.advance(by: .milliseconds(429)) == 13)
      if inserting {
        #expect(try indent() == 0)
        #expect(log.progress.last == 1)
      } else {
        #expect(!harness.lines.contains { $0.contains("X") })
        #expect(harness.lines.contains { $0.contains("A") })
      }
      #expect(log.completions == (inserting ? 1 : 2))
      #expect(harness.nextWake == nil)
    }
    #expect(log.built.count < 100)
  }
}
