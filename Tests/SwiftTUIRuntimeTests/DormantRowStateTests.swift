import Testing

@_spi(Testing) @testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// When a row of a windowed collection that scrolled out keeps its `@State`,
/// and when it loses it. The state belongs to the element: it stays while the
/// element is in the data, and goes with it.
///
/// `ListRowBehaviourCharacterizationTests` covers the distances for `List`,
/// `Table` and `LazyVStack`.
@MainActor
@Suite(.serialized)
struct DormantRowStateTests {
  private final class Model {
    var ids = Array(0..<60)
    var shows = true
  }

  // MARK: - Distance

  @Test("a row keeps its state over ten thousand rows")
  func rowKeepsItsStateOverALongDistance() throws {
    let harness = try SetDLiveHarness("DormantFar", size: .init(width: 30, height: 8)) {
      List(0..<10_000, id: \.self) { RealizationCounterRow(index: $0) }
    }
    defer { harness.shutdown() }
    try harness.clickText("c002=0")
    let wheelCell = try #require(harness.cell(of: "c003"))
    try harness.wheel(at: wheelCell, deltaY: 9_000)
    try #require(harness.frame.contains("c9000=0"))
    try harness.clickText("c9001=0")
    try harness.wheel(at: wheelCell, deltaY: -9_000)
    #expect(harness.frame.contains("c002=1"))
    try harness.wheel(at: wheelCell, deltaY: 9_000)
    #expect(harness.frame.contains("c9001=1"))
  }

  // State of any depth in the row stays, and so does the state that a row has
  // beside the state of its first view.
  @Test("a row keeps the state of each view in it")
  func rowKeepsTheStateOfEachView() throws {
    let harness = try SetDLiveHarness("DormantDeep", size: .init(width: 40, height: 8)) {
      List(0..<60, id: \.self) { index in
        HStack {
          VStack { RealizationCounterRow(index: index) }
          RealizationCounterRow(index: index + 100)
        }
      }
    }
    defer { harness.shutdown() }
    try harness.clickText("c002=0")
    try harness.clickText("c102=0")
    try harness.clickText("c102=1")
    let wheelCell = try #require(harness.cell(of: "c003"))
    try harness.wheel(at: wheelCell, deltaY: 40)
    try #require(!harness.frame.contains("c002="))
    try harness.wheel(at: wheelCell, deltaY: -40)
    #expect(harness.frame.contains("c002=1"))
    #expect(harness.frame.contains("c102=2"))
  }

  // MARK: - The data changes while the row is away

  @Test("a row that moved in the data keeps its state")
  func movedRowKeepsItsState() throws {
    let model = Model()
    let harness = try pressedAndScrolledAway("DormantMove", model)
    defer { harness.shutdown() }
    model.ids.remove(at: 2)
    model.ids.insert(2, at: 1)
    model.ids.removeLast(10)
    try harness.renderRoot()
    try scrollBack(harness)
    #expect(harness.tokens(prefix: "c").starts(with: ["c000", "c002", "c001"]))
    #expect(harness.frame.contains("c002=1"))
    #expect(harness.frame.contains("c001=0"))
  }

  @Test("a row whose element left the data loses its state")
  func removedRowLosesItsState() throws {
    let model = Model()
    let harness = try pressedAndScrolledAway("DormantRemove", model)
    defer { harness.shutdown() }
    model.ids.remove(at: 2)
    try harness.renderRoot()
    model.ids.insert(2, at: 2)
    try harness.renderRoot()
    try scrollBack(harness)
    #expect(harness.frame.contains("c002=0"))
  }

  @Test("the rows of a list that left the tree lose their state")
  func removedListLosesTheStateOfItsRows() throws {
    let model = Model()
    let harness = try pressedAndScrolledAway("DormantToggle", model)
    defer { harness.shutdown() }
    model.shows = false
    try harness.renderRoot()
    try #require(harness.tokens(prefix: "c").isEmpty)
    model.shows = true
    try harness.renderRoot()
    try scrollBack(harness)
    #expect(harness.frame.contains("c002=0"), "\(harness.frame)")
  }

  // MARK: - A collection that is dormant itself

  // The state of a tab that is not shown is kept with its tab. The state of
  // the rows out of the window is part of it.
  @Test("a hidden tab keeps the state of the rows that were out of the window")
  func hiddenTabKeepsDormantRowState() throws {
    let tab = SetDSelection(0)
    let harness = try SetDLiveHarness("DormantTab", size: .init(width: 40, height: 14)) {
      TabView(selection: tab.binding) {
        Tab("Rows", value: 0) {
          List(0..<60, id: \.self) { RealizationCounterRow(index: $0) }
        }
        Tab("Other", value: 1) { Text("other tab") }
      }
    }
    defer { harness.shutdown() }
    try harness.clickText("c002=0")
    let wheelCell = try #require(harness.cell(of: "c003"))
    try harness.wheel(at: wheelCell, deltaY: 40)
    try #require(!harness.frame.contains("c002="))
    tab.value = 1
    try harness.renderRoot()
    try #require(harness.frame.contains("other tab"))
    tab.value = 0
    try harness.renderRoot()
    try harness.wheel(at: wheelCell, deltaY: -60)
    #expect(harness.frame.contains("c002=1"))
  }

  // MARK: - What the host holds

  @Test("the host holds the state of the rows that have state, and nothing for the others")
  func hostHoldsOnlyRowsWithState() throws {
    let stateless = try SetDLiveHarness("DormantNone", size: .init(width: 30, height: 8)) {
      List(0..<60, id: \.self) { Text(setDPadded($0, "c")) }
    }
    defer { stateless.shutdown() }
    let wheelCell = try #require(stateless.cell(of: "c003"))
    try stateless.wheel(at: wheelCell, deltaY: 40)
    #expect(dormantRowCount(stateless) == nil)

    let model = Model()
    let stateful = try pressedAndScrolledAway("DormantSome", model)
    defer { stateful.shutdown() }
    let count = try #require(dormantRowCount(stateful))
    #expect((4...12).contains(count), "held \(count) rows")
    try scrollBack(stateful)
    model.ids.removeAll { $0 > 10 }
    try stateful.renderRoot()
    #expect((dormantRowCount(stateful) ?? 0) <= 7)
  }

  // MARK: - Journeys

  /// A list of counters over the model's IDs, with one press on row 2 and
  /// scrolled 40 rows away.
  private func pressedAndScrolledAway(
    _ name: String, _ model: Model
  ) throws -> SetDLiveHarness<some View> {
    let harness = try SetDLiveHarness(name, size: .init(width: 30, height: 8)) {
      if model.shows {
        List(model.ids, id: \.self) { RealizationCounterRow(index: $0) }
      }
    }
    try harness.clickText("c002=0")
    try #require(harness.frame.contains("c002=1"))
    try harness.wheel(at: try #require(harness.cell(of: "c003")), deltaY: 40)
    try #require(!harness.frame.contains("c002="))
    return harness
  }

  private func scrollBack<Content: View>(_ harness: SetDLiveHarness<Content>) throws {
    try harness.wheel(at: .init(x: 2, y: 3), deltaY: -60)
    try #require(harness.frame.contains("c000="))
  }

  private func dormantRowCount<Content: View>(_ harness: SetDLiveHarness<Content>) -> Int? {
    harness.runLoop.routingSemanticSnapshot.scrollRoutes.first
      .flatMap { harness.runLoop.renderer.viewGraph.node(at: $0.identity) }?
      .dormantRowStates?.rowCount
  }
}
