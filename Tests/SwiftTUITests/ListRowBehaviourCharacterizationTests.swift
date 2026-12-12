import Testing

@_spi(Testing) @testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// What an author observes in a collection that shows rows of data: selection
/// with and without tags, row state after a row scrolls out and back,
/// `onAppear`, `onDisappear` and task cancellation while scrolling,
/// focusability, and ideal width.
///
/// Each test runs for the two spellings of the same content, which behave the
/// same: `List(data) { row }` and `List { ForEach(data) { row } }`, and the
/// matching pair for `Table`.
@MainActor
@Suite(.serialized)
struct ListRowBehaviourCharacterizationTests {
  private let items = realizationItems(40)
  private let tableColumns = [TableColumn("Name", width: 12)]

  // MARK: - Selection

  // The authored tag is the selected value (SwiftUI reference experiment 4):
  // a click on row 3 writes 103, and each Down arrow writes the next tag.
  @Test("a row's tag is its selection value, not the ID", arguments: CollectionSpelling.allCases)
  func listSelectsTheAuthoredTag(_ spelling: CollectionSpelling) throws {
    let items = items
    let selection = SetDSelection<Int?>(nil)
    let harness = try SetDLiveHarness("RowTagList\(spelling)", size: .init(width: 30, height: 10)) {
      switch spelling {
      case .data:
        List(items, selection: selection.binding) { item in
          Text(item.label).tag(item.id + 100)
        }
      case .builder:
        List(selection: selection.binding) {
          ForEach(items) { item in Text(item.label).tag(item.id + 100) }
        }
      }
    }
    defer { harness.shutdown() }
    #expect(try selectionJourney(selection, harness) == [103, 104, 105])
    #expect(selection.writes == 3)
    #expect(issueCodes(harness).isEmpty)
  }

  // A row with two tags of the selection's type selects the inner one
  // (reference experiment 9). No issue is reported.
  @Test("List { ForEach { row.tag(id + 100).tag(id) } } selects the inner tag")
  func listRowWithTwoTagsSelectsTheInnerTag() throws {
    let items = items
    let selection = SetDSelection<Int?>(nil)
    let harness = try SetDLiveHarness("RowTagTwoTags", size: .init(width: 30, height: 10)) {
      List(selection: selection.binding) {
        ForEach(items) { item in Text(item.label).tag(item.id + 100).tag(item.id) }
      }
    }
    defer { harness.shutdown() }
    #expect(try selectionJourney(selection, harness) == [103, 104, 105])
    #expect(selection.writes == 3)
    #expect(issueCodes(harness).isEmpty)
  }

  // The tag has the type of the selection, and the type of the element ID does
  // not matter: a `String` tag on elements with an `Int` ID is the shape of
  // `ListInShortFrame.swift` in the examples.
  @Test("List { ForEach { row.tag(String) } } over Int IDs selects the tag")
  func listSelectsATagOfAnotherTypeThanTheID() throws {
    let items = items
    let selection = SetDSelection<String?>(nil)
    let harness = try SetDLiveHarness("RowTagString", size: .init(width: 30, height: 10)) {
      List(selection: selection.binding) {
        ForEach(items) { item in Text(item.label).tag("tag-\(item.id)") }
      }
    }
    defer { harness.shutdown() }
    #expect(try selectionJourney(selection, harness) == ["tag-3", "tag-4", "tag-5"])
    #expect(selection.writes == 3)
    #expect(issueCodes(harness).isEmpty)
  }

  // A row without a tag has the ID of its element as its value. Nothing is
  // reported. `NodeHostedCollectionRowsTests` pins the issue for a static row,
  // which has no element.
  @Test("a row without a tag selects the ID", arguments: CollectionSpelling.allCases)
  func untaggedRowSelectsTheElementID(_ spelling: CollectionSpelling) throws {
    let items = items
    let selection = SetDSelection<Int?>(nil)
    let harness = try SetDLiveHarness("RowTagNone\(spelling)", size: .init(width: 30, height: 10)) {
      switch spelling {
      case .data:
        List(items, selection: selection.binding) { item in Text(item.label) }
      case .builder:
        List(selection: selection.binding) { ForEach(items) { item in Text(item.label) } }
      }
    }
    defer { harness.shutdown() }
    #expect(try selectionJourney(selection, harness) == [3, 4, 5])
    #expect(selection.writes == 3)
    #expect(issueCodes(harness).isEmpty)
  }

  // The builder spelling selects the tag of the row. The data spelling
  // selects the element ID: its closure makes the cells of a row, and a tag on
  // a cell is not the tag of the row. A `Table` in SwiftUI selects the ID too.
  @Test("Table: a tag on the row is the selected value, a tag on a cell is not")
  func tableSelectsTheTagOfTheRowAndNotOfACell() throws {
    let items = items
    let columns = tableColumns
    let rowSelection = SetDSelection<Int?>(nil)
    let rows = try SetDLiveHarness("RowTagTable", size: .init(width: 30, height: 12)) {
      Table(selection: rowSelection.binding, columns: columns) {
        ForEach(items) { item in TableRow { Text(item.label) }.tag(item.id + 100) }
      }
    }
    defer { rows.shutdown() }
    #expect(try selectionJourney(rowSelection, rows) == [103, 104, 105])
    #expect(issueCodes(rows).isEmpty)

    let cellSelection = SetDSelection<Int?>(nil)
    let cells = try SetDLiveHarness("RowTagTableCell", size: .init(width: 30, height: 12)) {
      Table(items, selection: cellSelection.binding, columns: columns) { item in
        Text(item.label).tag(item.id + 100)
      }
    }
    defer { cells.shutdown() }
    #expect(try selectionJourney(cellSelection, cells) == [3, 4, 5])
    #expect(issueCodes(cells).isEmpty)
  }

  @Test("Table { ForEach { TableRow.tag(String) } } over Int IDs selects the tag")
  func tableSelectsATagOfAnotherTypeThanTheID() throws {
    let items = items
    let columns = tableColumns
    let selection = SetDSelection<String?>(nil)
    let harness = try SetDLiveHarness("RowTagTableString", size: .init(width: 30, height: 12)) {
      Table(selection: selection.binding, columns: columns) {
        ForEach(items) { item in TableRow { Text(item.label) }.tag("tag-\(item.id)") }
      }
    }
    defer { harness.shutdown() }
    #expect(try selectionJourney(selection, harness) == ["tag-3", "tag-4", "tag-5"])
    #expect(selection.writes == 3)
    #expect(issueCodes(harness).isEmpty)
  }

  // MARK: - Row state after a row scrolls out and back

  // Each journey presses the button of row 2, scrolls away by a wheel delta
  // and scrolls back, in a new run loop for each delta. An outcome has one
  // letter for each delta: `y` or `n`. In a `parkFocus` journey a click on a
  // button outside the collection takes the keyboard focus out of the pressed
  // row before the collection scrolls. In the other journeys the pressed
  // button keeps the focus.
  //
  // A row keeps its `@State` at every distance (SwiftUI reference experiment
  // 5), in a list, a table and a lazy stack. The distance decides only when the
  // row leaves the window. With the focus in the row, a delta of 3 leaves a
  // list or a table one row short, so row 2 is still drawn.
  // `DormantRowStateTests` has the cases beside scrolling.

  @Test("a list row keeps its @State when it scrolls out", arguments: CollectionSpelling.allCases)
  func listKeepsRowStateWhenTheRowScrollsOut(_ spelling: CollectionSpelling) throws {
    func outcome(_ deltas: [Int], parkFocus: Bool) throws -> RowStateOutcome {
      try rowStateOutcome(
        "RowStateList\(spelling)", size: .init(width: 30, height: 8), deltas: deltas,
        parkFocus: parkFocus
      ) {
        switch spelling {
        case .data: List(0..<60, id: \.self) { RealizationCounterRow(index: $0) }
        case .builder:
          List { ForEach(0..<60, id: \.self) { RealizationCounterRow(index: $0) } }
        }
      }
    }
    #expect(
      try outcome([2, 3, 4, 40], parkFocus: true)
        == RowStateOutcome(drawnWhileAway: "ynnn", kept: "yyyy"))
    #expect(
      try outcome([3, 4], parkFocus: false) == RowStateOutcome(drawnWhileAway: "yn", kept: "yy"))
  }

  @Test("ScrollView { LazyVStack { ForEach } }: a row keeps its @State when it scrolls out")
  func lazyStackKeepsRowStateWhenTheRowScrollsOut() throws {
    func outcome(_ deltas: [Int], parkFocus: Bool) throws -> RowStateOutcome {
      try rowStateOutcome(
        "RowStateLazyStack", size: .init(width: 30, height: 8), deltas: deltas,
        parkFocus: parkFocus
      ) {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(0..<60, id: \.self) { RealizationCounterRow(index: $0) }
          }
        }
      }
    }
    #expect(
      try outcome([2, 3, 4, 5, 40], parkFocus: true)
        == RowStateOutcome(drawnWhileAway: "ynnnn", kept: "yyyyy"))
    #expect(
      try outcome([4, 5], parkFocus: false) == RowStateOutcome(drawnWhileAway: "nn", kept: "yy"))
  }

  @Test("a table row keeps its @State when it scrolls out", arguments: CollectionSpelling.allCases)
  func tableKeepsRowStateWhenTheRowScrollsOut(_ spelling: CollectionSpelling) throws {
    let columns = tableColumns
    func outcome(_ deltas: [Int], parkFocus: Bool) throws -> RowStateOutcome {
      try rowStateOutcome(
        "RowStateTable\(spelling)", size: .init(width: 30, height: 12), deltas: deltas,
        parkFocus: parkFocus
      ) {
        switch spelling {
        case .data:
          Table(0..<60, id: \.self, columns: columns) { RealizationCounterRow(index: $0) }
        case .builder:
          Table(columns: columns) {
            ForEach(0..<60, id: \.self) { index in
              TableRow { RealizationCounterRow(index: index) }
            }
          }
        }
      }
    }
    #expect(
      try outcome([2, 3, 4, 40], parkFocus: true)
        == RowStateOutcome(drawnWhileAway: "ynnn", kept: "yyyy"))
    #expect(
      try outcome([3, 4], parkFocus: false) == RowStateOutcome(drawnWhileAway: "yn", kept: "yy"))
  }

  // MARK: - onAppear, onDisappear and tasks while scrolling

  // Only the four drawn rows are mounted. A row that scrolls out reports
  // `onDisappear` and its task is cancelled. A row that scrolls in reports
  // `onAppear` and starts a task, again each time it returns.
  // `NodeHostedCollectionRowsTests` pins that the pairs balance, and these
  // counts add the task cancellation.
  @Test(
    "list rows appear and disappear with the window, and their tasks are cancelled",
    .timeLimit(.minutes(1)), arguments: CollectionSpelling.allCases)
  func listRowsAppearAndDisappearWithTheWindow(_ spelling: CollectionSpelling) async throws {
    let items = realizationItems(60)
    let log = RealizationLog()
    let harness = try SetDLiveHarness(
      "RowLifeList\(spelling)", size: .init(width: 30, height: 8)
    ) {
      switch spelling {
      case .data: List(items) { item in log.taskRow(item.label) }
      case .builder: List { ForEach(items) { item in log.taskRow(item.label) } }
      }
    }
    defer { harness.shutdown() }
    let wheelCell = try #require(harness.cell(of: "r001"))

    #expect(
      await lifecycle(log, harness, starts: 4, cancels: 0)
        == RowLifecycle(
          mounted: ["r000", "r001", "r002", "r003"], appears: 4, disappears: 0, taskStarts: 4,
          taskCancels: 0, activeTasks: 4))

    try harness.wheel(at: wheelCell, deltaY: 1)
    #expect(
      await lifecycle(log, harness, starts: 5, cancels: 1)
        == RowLifecycle(
          mounted: ["r001", "r002", "r003", "r004"], appears: 5, disappears: 1, taskStarts: 5,
          taskCancels: 1, activeTasks: 4))

    try harness.wheel(at: wheelCell, deltaY: 30)
    #expect(
      await lifecycle(log, harness, starts: 9, cancels: 5)
        == RowLifecycle(
          mounted: ["r031", "r032", "r033", "r034"], appears: 9, disappears: 5, taskStarts: 9,
          taskCancels: 5, activeTasks: 4))

    try harness.wheel(at: wheelCell, deltaY: -31)
    #expect(
      await lifecycle(log, harness, starts: 13, cancels: 9)
        == RowLifecycle(
          mounted: ["r000", "r001", "r002", "r003"], appears: 13, disappears: 9, taskStarts: 13,
          taskCancels: 9, activeTasks: 4))
  }

  // `ScrollView { LazyVStack { ForEach } }` mounts the eight rows in view.
  // Rows report `onDisappear` and lose their task when they leave the view, and
  // report `onAppear` again when they return. `SwiftUISurfaceTests` pins the
  // transitions of a lazy stack, and these counts add the task cancellation.
  @Test(
    "ScrollView { LazyVStack { ForEach } }: rows appear and disappear with the viewport",
    .timeLimit(.minutes(1)))
  func lazyStackRowsAppearAndDisappearWithTheViewport() async throws {
    let items = realizationItems(60)
    let log = RealizationLog()
    let harness = try SetDLiveHarness("RowLifeLazyStack", size: .init(width: 30, height: 8)) {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          ForEach(items) { item in log.taskRow(item.label) }
        }
      }
    }
    defer { harness.shutdown() }
    let wheelCell = try #require(harness.cell(of: "r001"))
    func labels(_ range: Range<Int>) -> [String] { range.map { setDPadded($0, "r") } }

    #expect(
      await lifecycle(log, harness, starts: 8, cancels: 0)
        == RowLifecycle(
          mounted: labels(0..<8), appears: 8, disappears: 0, taskStarts: 8, taskCancels: 0,
          activeTasks: 8))

    try harness.wheel(at: wheelCell, deltaY: 1)
    #expect(
      await lifecycle(log, harness, starts: 9, cancels: 1)
        == RowLifecycle(
          mounted: labels(1..<9), appears: 9, disappears: 1, taskStarts: 9, taskCancels: 1,
          activeTasks: 8))

    try harness.wheel(at: wheelCell, deltaY: 30)
    #expect(
      await lifecycle(log, harness, starts: 17, cancels: 9)
        == RowLifecycle(
          mounted: labels(31..<39), appears: 17, disappears: 9, taskStarts: 17, taskCancels: 9,
          activeTasks: 8))

    try harness.wheel(at: wheelCell, deltaY: -31)
    #expect(
      await lifecycle(log, harness, starts: 25, cancels: 17)
        == RowLifecycle(
          mounted: labels(0..<8), appears: 25, disappears: 17, taskStarts: 25, taskCancels: 17,
          activeTasks: 8))
  }

  // A table mounts the drawn rows only: four at the top of the data, and three
  // after a scroll, because the scroll indicator takes a line. A row that
  // leaves reports `onDisappear` and its task is cancelled.
  @Test(
    "table rows appear and disappear with the window, and their tasks are cancelled",
    .timeLimit(.minutes(1)), arguments: CollectionSpelling.allCases)
  func tableRowsAppearAndDisappearWithTheWindow(_ spelling: CollectionSpelling) async throws {
    let items = realizationItems(60)
    let columns = tableColumns
    let log = RealizationLog()
    let harness = try SetDLiveHarness(
      "RowLifeTable\(spelling)", size: .init(width: 30, height: 12)
    ) {
      switch spelling {
      case .data: Table(items, columns: columns) { item in log.taskRow(item.label) }
      case .builder:
        Table(columns: columns) {
          ForEach(items) { item in TableRow { log.taskRow(item.label) } }
        }
      }
    }
    defer { harness.shutdown() }
    let wheelCell = try #require(harness.cell(of: "r001"))

    #expect(
      await lifecycle(log, harness, starts: 4, cancels: 0)
        == RowLifecycle(
          mounted: ["r000", "r001", "r002", "r003"], appears: 4, disappears: 0, taskStarts: 4,
          taskCancels: 0, activeTasks: 4))

    try harness.wheel(at: wheelCell, deltaY: 1)
    #expect(
      await lifecycle(log, harness, starts: 4, cancels: 1)
        == RowLifecycle(
          mounted: ["r001", "r002", "r003"], appears: 4, disappears: 1, taskStarts: 4,
          taskCancels: 1, activeTasks: 3))

    try harness.wheel(at: wheelCell, deltaY: 30)
    #expect(
      await lifecycle(log, harness, starts: 7, cancels: 4)
        == RowLifecycle(
          mounted: ["r031", "r032", "r033"], appears: 7, disappears: 4, taskStarts: 7,
          taskCancels: 4, activeTasks: 3))

    try harness.wheel(at: wheelCell, deltaY: -31)
    #expect(
      await lifecycle(log, harness, starts: 11, cancels: 7)
        == RowLifecycle(
          mounted: ["r000", "r001", "r002", "r003"], appears: 11, disappears: 7, taskStarts: 11,
          taskCancels: 7, activeTasks: 4))
  }

  // MARK: - Focusability

  // A list with no selection binding has no row to focus, so the list itself
  // is the tab stop that takes Page Down. T-09 in
  // `CollectionScrollCurrencyTests` pins the focus region. This test adds the
  // Tab order.
  @Test("a list without selection is a tab stop", arguments: CollectionSpelling.allCases)
  func listWithoutSelectionIsATabStop(_ spelling: CollectionSpelling) throws {
    let items = items
    let harness = try SetDLiveHarness(
      "RowFocusList\(spelling)", size: .init(width: 30, height: 14)
    ) {
      VStack(spacing: 0) {
        Button("before") {}
        Group {
          switch spelling {
          case .data: List(items) { item in Text(item.label) }
          case .builder: List { ForEach(items) { item in Text(item.label) } }
          }
        }
        .frame(height: 6)
        Button("after") {}
      }
    }
    defer { harness.shutdown() }
    #expect(try collectionIsAFocusRegion(harness))
    #expect(harness.runLoop.focusTracker.focusRegions.count == 3)
    #expect(try tabStops(harness) == ["collection", "after", "before", "collection"])
    #expect(harness.tokens(prefix: "r") == ["r000", "r001"])
    try harness.key(.pageDown)
    #expect(harness.tokens(prefix: "r") == ["r001", "r002"])
  }

  // A list with a selection binding is not a tab stop. Its drawn rows are the
  // focus regions, and Tab enters the list at row 0.
  @Test("a list with selection focuses its rows", arguments: CollectionSpelling.allCases)
  func listWithSelectionFocusesItsRows(_ spelling: CollectionSpelling) throws {
    let items = items
    let selection = SetDSelection<Int?>(nil)
    let harness = try SetDLiveHarness(
      "RowFocusListSelection\(spelling)", size: .init(width: 30, height: 14)
    ) {
      VStack(spacing: 0) {
        Button("before") {}
        Group {
          switch spelling {
          case .data: List(items, selection: selection.binding) { item in Text(item.label) }
          case .builder:
            List(selection: selection.binding) {
              ForEach(items) { item in Text(item.label).tag(item.id) }
            }
          }
        }
        .frame(height: 6)
        Button("after") {}
      }
    }
    defer { harness.shutdown() }
    #expect(try !collectionIsAFocusRegion(harness))
    #expect(try rowFocusRegions(harness) == ["ListRow[0]", "ListRow[1]"])
    #expect(try tabStops(harness) == ["ListRow[0]", "after", "before", "ListRow[0]"])
  }

  // A table is a tab stop with and without a selection binding: the table
  // itself takes focus, not its rows.
  @Test("a table is a tab stop", arguments: CollectionSpelling.allCases, [false, true])
  func tableIsATabStop(_ spelling: CollectionSpelling, isSelectable: Bool) throws {
    let items = items
    let columns = [TableColumn("Name")]
    let selection = SetDSelection<Int?>(nil)
    let harness = try SetDLiveHarness(
      "RowFocusTable\(spelling)\(isSelectable)", size: .init(width: 30, height: 14)
    ) {
      VStack(spacing: 0) {
        Button("before") {}
        Group {
          switch (spelling, isSelectable) {
          case (.data, false): Table(items, columns: columns) { item in Text(item.label) }
          case (.data, true):
            Table(items, selection: selection.binding, columns: columns) { item in
              Text(item.label)
            }
          case (.builder, false):
            Table(columns: columns) { ForEach(items) { item in TableRow { Text(item.label) } } }
          case (.builder, true):
            Table(selection: selection.binding, columns: columns) {
              ForEach(items) { item in TableRow { Text(item.label) }.tag(item.id) }
            }
          }
        }
        .frame(height: 8)
        Button("after") {}
      }
    }
    defer { harness.shutdown() }
    #expect(try collectionIsAFocusRegion(harness))
    #expect(try tabStops(harness) == ["collection", "after", "before", "collection"])
  }

  // MARK: - Ideal width

  // A content-sized list takes its width from the rows of the window. The
  // column of a marker after the list is 8 at the top, 23 while the wide row
  // 30 is in the window, and 8 again after the list scrolls back: the list
  // grows and shrinks as it scrolls.
  @Test(
    "List.fixedSize(horizontal:): the width follows the rows in the window",
    arguments: CollectionSpelling.allCases)
  func listWidthFollowsTheRowsInTheWindow(_ spelling: CollectionSpelling) throws {
    let harness = try SetDLiveHarness(
      "RowWidthList\(spelling)", size: .init(width: 40, height: 8)
    ) {
      HStack(spacing: 0) {
        Group {
          switch spelling {
          case .data: List(0..<60, id: \.self) { Text(widthLabel($0)) }
          case .builder: List { ForEach(0..<60, id: \.self) { Text(widthLabel($0)) } }
          }
        }
        .fixedSize(horizontal: true, vertical: false)
        Text("#")
      }
    }
    defer { harness.shutdown() }
    #expect(try markerColumns(harness) == [8, 23, 8])
  }

  // A content-sized `ScrollView { LazyVStack }` behaves like the list: the
  // marker is at column 5, then 20, then 5 again.
  @Test("ScrollView { LazyVStack }.fixedSize(horizontal:): the width follows the rows in view")
  func lazyStackWidthFollowsTheRowsInView() throws {
    let harness = try SetDLiveHarness("RowWidthLazyStack", size: .init(width: 40, height: 8)) {
      HStack(spacing: 0) {
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(0..<60, id: \.self) { Text(widthLabel($0)) }
          }
        }
        .fixedSize(horizontal: true, vertical: false)
        Text("#")
      }
    }
    defer { harness.shutdown() }
    #expect(try markerColumns(harness) == [5, 20, 5])
  }

  // A content-sized table grows when a wide row enters the window and does NOT
  // shrink back: the marker is at column 8, then 23, and stays at 23. C-08 in
  // `CollectionScrollCharacterizationTests` pins the column-width ratchet.
  @Test(
    "Table.fixedSize(horizontal:): the width grows with a wide row and stays",
    arguments: CollectionSpelling.allCases)
  func tableWidthOnlyGrows(_ spelling: CollectionSpelling) throws {
    let columns = [TableColumn("Name")]
    let harness = try SetDLiveHarness(
      "RowWidthTable\(spelling)", size: .init(width: 40, height: 12)
    ) {
      HStack(spacing: 0) {
        Group {
          switch spelling {
          case .data: Table(0..<60, id: \.self, columns: columns) { Text(widthLabel($0)) }
          case .builder:
            Table(columns: columns) {
              ForEach(0..<60, id: \.self) { index in TableRow { Text(widthLabel(index)) } }
            }
          }
        }
        .fixedSize(horizontal: true, vertical: false)
        Text("#")
      }
    }
    defer { harness.shutdown() }
    #expect(try markerColumns(harness) == [8, 23, 23])
  }
}

// MARK: - Journeys

/// Clicks row 3 and presses Down twice. Returns the selection after each step.
@MainActor
private func selectionJourney<Value: Hashable, Content: View>(
  _ selection: SetDSelection<Value?>, _ harness: SetDLiveHarness<Content>
) throws -> [Value?] {
  try harness.clickText("r003")
  var values = [selection.value]
  for _ in 0..<2 {
    try harness.key(.arrowDown)
    values.append(selection.value)
  }
  return values
}

/// The distinct codes of the runtime issues that the run loop reported.
@MainActor
private func issueCodes<Content: View>(_ harness: SetDLiveHarness<Content>) -> [String] {
  Set(harness.runLoop.reportedRuntimeIssues.map(\.code)).sorted()
}

/// What happened to the count of row 2, with one letter (`y` or `n`) for each
/// wheel delta of the journey.
private struct RowStateOutcome: Equatable, CustomStringConvertible {
  /// Whether row 2 was still drawn while the collection was scrolled away.
  var drawnWhileAway: String
  /// Whether the count of row 2 survived the journey.
  var kept: String

  var description: String { "drawn while away \(drawnWhileAway), kept \(kept)" }
}

/// Runs the row-state journey once for each delta, each in a new run loop.
///
/// The journey presses the button of row 2, scrolls by the delta and scrolls
/// back. The collection is beside a `park` button. With `parkFocus`, a click
/// on that button takes the keyboard focus out of the pressed row before the
/// collection scrolls.
@MainActor
private func rowStateOutcome<Collection: View>(
  _ name: String, size: CellSize, deltas: [Int], parkFocus: Bool,
  @ViewBuilder collection: @escaping () -> Collection
) throws -> RowStateOutcome {
  var outcome = RowStateOutcome(drawnWhileAway: "", kept: "")
  for delta in deltas {
    let harness = try SetDLiveHarness(
      "\(name)\(parkFocus ? "Parked" : "Focused")\(delta)", size: size
    ) {
      HStack(spacing: 0) {
        collection()
        Button("park") {}
      }
    }
    defer { harness.shutdown() }

    try harness.clickText("c002=0")
    try #require(harness.frame.contains("c002=1"))
    let pressed = try #require(harness.runLoop.focusTracker.currentFocusIdentity)
    if parkFocus {
      try harness.clickText("park")
      try #require(harness.runLoop.focusTracker.currentFocusIdentity != pressed)
    }
    let wheelCell = try #require(harness.cell(of: "c003"))
    try harness.wheel(at: wheelCell, deltaY: delta)
    outcome.drawnWhileAway += harness.frame.contains("c002=") ? "y" : "n"
    try harness.wheel(at: wheelCell, deltaY: -delta)
    try #require(harness.frame.contains("c000=0"))
    try #require(harness.frame.contains("c002="))
    outcome.kept += harness.frame.contains("c002=1") ? "y" : "n"
  }
  return outcome
}

/// What the rows of a collection reported up to one point of a scroll journey.
private struct RowLifecycle: Equatable, CustomStringConvertible {
  /// The rows that have appeared and have not disappeared since.
  var mounted: [String]
  var appears: Int
  var disappears: Int
  var taskStarts: Int
  var taskCancels: Int
  /// The tasks that the run loop's lifecycle coordinator holds.
  var activeTasks: Int

  var description: String {
    "mounted \(mounted.first ?? "-")...\(mounted.last ?? "-") (\(mounted.count)), "
      + "appears \(appears), disappears \(disappears), task starts \(taskStarts), "
      + "task cancels \(taskCancels), active tasks \(activeTasks)"
  }
}

/// Waits until the row tasks report `starts` starts and `cancels`
/// cancellations, then reads the lifecycle counts.
///
/// The wait has no clock. A test that calls this sets a time limit, so that a
/// task event that never comes fails the test.
@MainActor
private func lifecycle<Content: View>(
  _ log: RealizationLog, _ harness: SetDLiveHarness<Content>, starts: Int, cancels: Int
) async -> RowLifecycle {
  await log.tasksReached(starts: starts, cancels: cancels)
  return RowLifecycle(
    mounted: log.mounted,
    appears: log.appears.count,
    disappears: log.disappears.count,
    taskStarts: log.taskStarts.count,
    taskCancels: log.taskCancels.count,
    activeTasks: harness.runLoop.lifecycleCoordinator.activeTaskCount)
}

/// The identity of the `List` or `Table` between the two buttons.
@MainActor
private func collectionIdentity<Content: View>(
  _ harness: SetDLiveHarness<Content>
) throws -> Identity {
  try #require(harness.runLoop.routingSemanticSnapshot.scrollRoutes.first?.identity)
}

@MainActor
private func collectionIsAFocusRegion<Content: View>(
  _ harness: SetDLiveHarness<Content>
) throws -> Bool {
  let collection = try collectionIdentity(harness)
  return harness.runLoop.focusTracker.focusRegions.contains { $0.identity == collection }
}

/// The focus regions inside the collection, by the last component of their
/// identity.
@MainActor
private func rowFocusRegions<Content: View>(
  _ harness: SetDLiveHarness<Content>
) throws -> [String] {
  let prefix = try collectionIdentity(harness).description + "/"
  return harness.runLoop.focusTracker.focusRegions.map(\.identity.description)
    .filter { $0.hasPrefix(prefix) }
    .map { String($0.dropFirst(prefix.count)) }
}

/// Presses Tab four times from the `before` button and names each stop:
/// `before`, `after`, `collection`, or the last component of a row identity.
@MainActor
private func tabStops<Content: View>(_ harness: SetDLiveHarness<Content>) throws -> [String] {
  let collection = try collectionIdentity(harness)
  let before = try #require(harness.runLoop.focusTracker.currentFocusIdentity)
  #expect(before.description.hasSuffix("VStack[0]"))
  var stops: [String] = []
  for _ in 0..<4 {
    try harness.key(.tab)
    let focus = try #require(harness.runLoop.focusTracker.currentFocusIdentity)
    let name = focus.description
    if focus == collection {
      stops.append("collection")
    } else if name.hasPrefix(collection.description + "/") {
      stops.append(String(name.dropFirst(collection.description.count + 1)))
    } else if name.hasSuffix("VStack[0]") {
      stops.append("before")
    } else if name.hasSuffix("VStack[2]") {
      stops.append("after")
    } else {
      stops.append(name)
    }
  }
  return stops
}

/// The label of row `index` in the width tests. Row 30 is 15 columns wider.
private func widthLabel(_ index: Int) -> String {
  setDPadded(index, "w") + (index == 30 ? "-wide-wide-wide" : "")
}

/// The column of the `#` marker after the collection: at the top, after a
/// scroll that brings the wide row 30 into the window, and back at the top.
@MainActor
private func markerColumns<Content: View>(_ harness: SetDLiveHarness<Content>) throws -> [Int] {
  var columns = [try #require(harness.cell(of: "#")).x]
  let wheelCell = try #require(harness.cell(of: "w001"))
  try harness.wheel(at: wheelCell, deltaY: 30)
  try #require(harness.tokens(prefix: "w").first == "w030")
  columns.append(try #require(harness.cell(of: "#")).x)
  try harness.wheel(at: wheelCell, deltaY: -30)
  try #require(harness.tokens(prefix: "w").first == "w000")
  columns.append(try #require(harness.cell(of: "#")).x)
  return columns
}
