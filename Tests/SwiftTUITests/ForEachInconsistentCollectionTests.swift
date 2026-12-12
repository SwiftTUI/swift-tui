import SwiftTUICore
@_spi(Testing) import SwiftTUITestSupport
import SwiftTUIViews
import Testing

@testable import SwiftTUIRuntime

/// A collection whose iterator gives more or fewer elements than its indices.
private struct UnevenRows: RandomAccessCollection, Sendable {
  var iterated: Int
  var startIndex: Int { 0 }
  var endIndex: Int { 3 }
  subscript(position: Int) -> Int { position }
  func makeIterator() -> Range<Int>.Iterator { (0..<iterated).makeIterator() }
}

@MainActor
@Suite("A collection that contradicts itself")
struct ForEachInconsistentCollectionTests {
  enum Container: String, CaseIterable, Sendable {
    /// The children are resolved at once, kept for a style, or kept for a
    /// presentation. Each walks the elements itself.
    case stack, controlGroup, sheet
  }

  @Test(
    "ForEach shows the elements that have an ID, and reports the collection",
    arguments: Container.allCases, [2, 4])
  func uneven(in container: Container, iterated: Int) throws {
    let rows = UnevenRows(iterated: iterated)
    let harness = try RunLoopTestHarness(
      size: CellSize(width: 40, height: 12), expecting: [.ForEach.inconsistentCollection]
    ) {
      switch container {
      case .stack:
        VStack(spacing: 0) { ForEach(rows, id: \.self) { Text("row \($0)") } }
      case .controlGroup:
        ControlGroup { ForEach(rows, id: \.self) { Text("row \($0)") } }
      case .sheet:
        Text("page").sheet(isPresented: .constant(true)) {
          ForEach(rows, id: \.self) { Text("row \($0)") }
        }
      }
    }
    let text = harness.frame.lines.joined(separator: "\n")
    let shown = (0..<5).filter { text.contains("row \($0)") }
    #expect(shown == Array(0..<min(iterated, 3)), "\(text)")
    #expect(harness.runtimeIssues.map(\.typedCode) == [.ForEach.inconsistentCollection])
  }
}
