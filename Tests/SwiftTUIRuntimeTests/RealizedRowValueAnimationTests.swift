import SwiftTUIRuntime
@_spi(Testing) import SwiftTUITestSupport
import SwiftTUIViews
import Testing

/// A constant-size gauge isolates the data a row body receives from movement
/// of the row itself. Only row zero changes, even in a thousand-row source.
@MainActor
@Suite struct RealizedRowValueAnimationTests {
  enum Container: CaseIterable, Sendable {
    case eager, lazy, list, table
  }

  @MainActor
  private final class Log {
    var indices: Set<Int> = []
    var values: [Double] = []
    var completions = 0
  }

  private struct Gauge: View, Animatable {
    let index: Int
    var level: Double
    let log: Log

    nonisolated var animatableData: Double {
      get { level }
      set { level = newValue }
    }

    var body: some View {
      let _ = record()
      let marks = max(0, min(8, Int((level * 8).rounded())))
      Text(
        "\(index):" + String(repeating: "#", count: marks)
          + String(repeating: ".", count: 8 - marks)
      )
      .frame(width: 14, height: 1, alignment: .leading)
    }

    private func record() {
      if index == 0 { log.values.append(level) }
    }
  }

  private struct Scene: View {
    let container: Container
    let log: Log
    @State private var full = false

    var body: some View {
      VStack(alignment: .leading, spacing: 0) {
        Text("animate").focusable()
          .onKeyPress(.character("a")) { _ in
            withAnimation(.linear(duration: .milliseconds(330))) {
              full.toggle()
            } completion: {
              log.completions += 1
            }
            return .handled
          }
          .onKeyPress(.character("p")) { _ in
            full.toggle()
            return .handled
          }
        switch container {
        case .eager:
          VStack(alignment: .leading, spacing: 0) { row(0) }
        case .lazy:
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
              ForEach(0..<1_000, id: \.self) { row($0) }
            }
          }.frame(height: 6)
        case .list:
          List(0..<1_000, id: \.self) { row($0) }.frame(height: 6)
        case .table:
          Table(0..<1_000, id: \.self, columns: [.init("Level", width: 14)]) { row($0) }
            .frame(height: 6)
        }
      }
    }

    private func row(_ index: Int) -> some View {
      let _ = log.indices.insert(index)
      return Gauge(index: index, level: index == 0 && full ? 1 : 0, log: log)
    }
  }

  @Test("each visible gauge draws its sample on the eager schedule", arguments: Container.allCases)
  func samples(container: Container) throws {
    let log = Log()
    let harness = try RunLoopTestHarness(size: .init(width: 32, height: 8)) {
      Scene(container: container, log: log)
    }
    defer { harness.shutdown() }

    func check(_ value: Double, _ marks: String) {
      #expect(log.values.last == value, "\(log.values)")
      #expect(harness.lines.contains { $0.contains("0:" + marks) }, "\(harness.lines)")
    }
    check(0, "........")
    log.values.removeAll()
    try harness.press(KeyPress(.character("a")))
    check(0, "........")
    #expect(try harness.advance(by: .milliseconds(165)) == 5)
    check(0.5, "####....")
    #expect(log.completions == 0)
    #expect(try harness.advance(by: .milliseconds(165)) == 5)
    check(1, "########")
    #expect(Set(log.values.map { Int(($0 * 10).rounded()) }) == Set(0...10))
    #expect(log.completions == 1)
    #expect(harness.nextWake == nil)
    try harness.press(KeyPress(.character("p")))
    check(0, "........")
    #expect(harness.nextWake == nil)
    #expect(log.indices.count < 100)
  }

  @Test(
    "scrolling the gauge away settles it once and re-entry reads the model",
    arguments: [Container.lazy, .list, .table])
  func eviction(container: Container) throws {
    let log = Log()
    let harness = try RunLoopTestHarness(size: .init(width: 32, height: 8)) {
      Scene(container: container, log: log)
    }
    defer { harness.shutdown() }
    try harness.press(KeyPress(.character("a")))
    try harness.advance(by: .milliseconds(99))
    #expect(harness.lines.contains { $0.contains("0:##......") }, "\(harness.lines)")
    #expect(log.completions == 0)
    let location = Point(x: 4.5, y: 4.5)
    try harness.send(.init(kind: .scrolled(deltaX: 0, deltaY: 90), location: location))
    #expect(!harness.lines.contains { $0.contains("#") }, "\(harness.lines)")
    #expect(log.completions == 1)
    #expect(harness.nextWake == nil)
    log.values.removeAll()
    try harness.send(.init(kind: .scrolled(deltaX: 0, deltaY: -90), location: location))
    #expect(harness.lines.contains { $0.contains("0:########") }, "\(harness.lines)")
    #expect(!log.values.isEmpty && log.values.allSatisfy { $0 == 1 })
    try harness.advance(by: .seconds(1))
    #expect(log.completions == 1)
    #expect(harness.nextWake == nil)
    #expect(log.indices.count < 100)
  }
}
