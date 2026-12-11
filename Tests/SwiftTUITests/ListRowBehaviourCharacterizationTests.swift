import Testing

@_spi(Testing) @testable import SwiftTUICore
@_spi(Runners) @testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// Stage 0 of "Lists and lazy stacks: what matching SwiftUI entails" (org plan
/// 2026-12-08-001, item V13):
/// what an author observes TODAY in the two spellings of a collection.
///
/// - The windowed spelling is `List(data) { row }` and `Table(data) { cells }`.
/// - The eager spelling is `List { ForEach(data) { row } }` and
///   `Table { ForEach(data) { TableRow } }`.
///
/// The tests cover selection with a tag that is not the element ID, row state
/// after a row scrolls out and back, `onAppear`, `onDisappear` and task
/// cancellation while scrolling, focusability, and ideal width. Stage 2 moves
/// the eager spelling of a single `ForEach` to the windowed behaviour, so each
/// pair of tests shows what an author would see change. The stage numbers are
/// listed in `ListRealizationCharacterizationSupport.swift`.
///
/// Some tests use `forcingIndexedDataSource()`. It sets the package flag that
/// stage 2 removes, and shows what the windowed path does with builder content
/// that no public spelling can give it today.
@MainActor
@Suite(.serialized)
struct ListRowBehaviourCharacterizationTests {
  private let items = realizationItems(40)
  private let tableColumns = [TableColumn("Name", width: 12)]

  // MARK: - Selection with a tag that is not the element ID

  // (a) In the eager spelling the authored tag is the selected value: a click
  //     on row 3 writes 103, and each Down arrow writes the next tag.
  // (b) Stage 1 keeps this and makes it true for the windowed path. Stage 2
  //     moves this spelling to the windowed path.
  @Test("List { ForEach { row.tag(id + 100) } } selects the authored tag")
  func eagerListSelectsTheAuthoredTag() throws {
    let items = items
    let selection = SetDSelection<Int?>(nil)
    let harness = try SetDLiveHarness("RowTagEagerList", size: .init(width: 30, height: 10)) {
      List(selection: selection.binding) {
        ForEach(items) { item in Text(item.label).tag(item.id + 100) }
      }
    }
    defer { harness.shutdown() }
    #expect(try selectionJourney(selection, harness) == [103, 104, 105])
    #expect(selection.writes == 3)
    #expect(issueCodes(harness).isEmpty)
  }

  // (a) In the data spelling the selected value is the element ID. An authored
  //     tag on the row is ignored: a click on row 3 writes 3, not 103. No
  //     issue is reported, although the row has the authored tag and the ID
  //     tag that the initializer adds.
  // (b) Stage 1 (tags behave as in SwiftUI, by reference experiment 4).
  @Test("List(data, selection:) { row.tag(id + 100) } selects the element ID")
  func dataListSelectsTheElementIDAndIgnoresTheAuthoredTag() throws {
    let items = items
    let selection = SetDSelection<Int?>(nil)
    let harness = try SetDLiveHarness("RowTagDataList", size: .init(width: 30, height: 10)) {
      List(items, selection: selection.binding) { item in
        Text(item.label).tag(item.id + 100)
      }
    }
    defer { harness.shutdown() }
    #expect(try selectionJourney(selection, harness) == [3, 4, 5])
    #expect(selection.writes == 3)
    #expect(issueCodes(harness).isEmpty)
  }

  // (a) Builder content on the windowed path selects the element ID, like the
  //     data spelling: the authored tag is ignored and no issue is reported.
  //     The plan expected such a row to stop selecting. It keeps selecting,
  //     with a different value.
  // (b) Stage 1 must change this before stage 2 removes the flag.
  @Test("List { ForEach { row.tag(id + 100) } } on the windowed path selects the element ID")
  func windowedBuilderListSelectsTheElementID() throws {
    let items = items
    let selection = SetDSelection<Int?>(nil)
    let harness = try SetDLiveHarness("RowTagForcedList", size: .init(width: 30, height: 10)) {
      List(selection: selection.binding) {
        ForEach(items) { item in Text(item.label).tag(item.id + 100) }
      }
      .forcingIndexedDataSource()
    }
    defer { harness.shutdown() }
    #expect(try selectionJourney(selection, harness) == [3, 4, 5])
    #expect(selection.writes == 3)
    #expect(issueCodes(harness).isEmpty)
  }

  // (a) A row with two tags in the eager spelling selects the outer tag, and
  //     no issue is reported: the row counts as having one tag. The data
  //     initializer adds its ID tag outside the row, which is why the data
  //     spelling above selects the ID.
  // (b) Stage 1.
  @Test("List { ForEach { row.tag(id + 100).tag(id) } } selects the outer tag")
  func eagerListWithTwoTagsSelectsTheOuterTag() throws {
    let items = items
    let selection = SetDSelection<Int?>(nil)
    let harness = try SetDLiveHarness("RowTagEagerTwoTags", size: .init(width: 30, height: 10)) {
      List(selection: selection.binding) {
        ForEach(items) { item in Text(item.label).tag(item.id + 100).tag(item.id) }
      }
    }
    defer { harness.shutdown() }
    #expect(try selectionJourney(selection, harness) == [3, 4, 5])
    #expect(selection.writes == 3)
    #expect(issueCodes(harness).isEmpty)
  }

  // (a) A tag of another type than the element ID (a `String` tag on elements
  //     with an `Int` ID, the shape of `ListInShortFrame.swift` in the
  //     examples) selects in the eager spelling.
  // (b) Stage 1 keeps this. Stage 2 moves this spelling to the windowed path.
  @Test("List { ForEach { row.tag(String) } } over Int IDs selects the authored tag")
  func eagerListSelectsATagOfAnotherType() throws {
    let items = items
    let selection = SetDSelection<String?>(nil)
    let harness = try SetDLiveHarness("RowTagEagerString", size: .init(width: 30, height: 10)) {
      List(selection: selection.binding) {
        ForEach(items) { item in Text(item.label).tag("tag-\(item.id)") }
      }
    }
    defer { harness.shutdown() }
    #expect(try selectionJourney(selection, harness) == ["tag-3", "tag-4", "tag-5"])
    #expect(selection.writes == 3)
    #expect(issueCodes(harness).isEmpty)
  }

  // (a) The same list on the windowed path does not select at all: a click and
  //     the arrow keys write nothing, and no issue is reported.
  // (b) Stage 1 must change this before stage 2 removes the flag.
  @Test("List { ForEach { row.tag(String) } } over Int IDs on the windowed path selects nothing")
  func windowedBuilderListWithATagOfAnotherTypeSelectsNothing() throws {
    let items = items
    let selection = SetDSelection<String?>(nil)
    let harness = try SetDLiveHarness("RowTagForcedString", size: .init(width: 30, height: 10)) {
      List(selection: selection.binding) {
        ForEach(items) { item in Text(item.label).tag("tag-\(item.id)") }
      }
      .forcingIndexedDataSource()
    }
    defer { harness.shutdown() }
    #expect(try selectionJourney(selection, harness) == [nil, nil, nil])
    #expect(selection.writes == 0)
    #expect(issueCodes(harness).isEmpty)
  }

  // (a) A selectable list whose rows have no tag: the eager spelling reports
  //     `collection.missingSelectionTag` and selects nothing. On the windowed
  //     path the same rows select nothing and report nothing, because only
  //     the eager path checks tags. `NodeHostedCollectionRowsTests` pins the
  //     eager issue codes for static rows.
  // (b) Stage 1 moves tag diagnostics to realization.
  @Test("List(selection:) { ForEach { row } } without tags reports only in the eager spelling")
  func untaggedRowsReportOnlyInTheEagerSpelling() throws {
    let items = items
    let eagerSelection = SetDSelection<Int?>(nil)
    let eager = try SetDLiveHarness("RowTagNoneEager", size: .init(width: 30, height: 10)) {
      List(selection: eagerSelection.binding) {
        ForEach(items) { item in Text(item.label) }
      }
    }
    defer { eager.shutdown() }
    #expect(issueCodes(eager) == ["collection.missingSelectionTag"])
    #expect(try selectionJourney(eagerSelection, eager) == [nil, nil, nil])
    #expect(eagerSelection.writes == 0)

    let windowedSelection = SetDSelection<Int?>(nil)
    let windowed = try SetDLiveHarness("RowTagNoneForced", size: .init(width: 30, height: 10)) {
      List(selection: windowedSelection.binding) {
        ForEach(items) { item in Text(item.label) }
      }
      .forcingIndexedDataSource()
    }
    defer { windowed.shutdown() }
    #expect(try selectionJourney(windowedSelection, windowed) == [nil, nil, nil])
    #expect(windowedSelection.writes == 0)
    #expect(issueCodes(windowed).isEmpty)
  }

  // (a) `Table` follows `List`: the eager spelling selects the authored tag,
  //     and the data spelling selects the element ID and ignores an authored
  //     tag on the row's cell.
  // (b) Stage 1.
  @Test("Table: the eager spelling selects the authored tag, the data spelling the element ID")
  func tableSelectsTheAuthoredTagOnlyInTheEagerSpelling() throws {
    let items = items
    let columns = tableColumns
    let eagerSelection = SetDSelection<Int?>(nil)
    let eager = try SetDLiveHarness("RowTagEagerTable", size: .init(width: 30, height: 12)) {
      Table(selection: eagerSelection.binding, columns: columns) {
        ForEach(items) { item in TableRow { Text(item.label) }.tag(item.id + 100) }
      }
    }
    defer { eager.shutdown() }
    #expect(try selectionJourney(eagerSelection, eager) == [103, 104, 105])
    #expect(issueCodes(eager).isEmpty)

    let dataSelection = SetDSelection<Int?>(nil)
    let data = try SetDLiveHarness("RowTagDataTable", size: .init(width: 30, height: 12)) {
      Table(items, selection: dataSelection.binding, columns: columns) { item in
        Text(item.label).tag(item.id + 100)
      }
    }
    defer { data.shutdown() }
    #expect(try selectionJourney(dataSelection, data) == [3, 4, 5])
    #expect(issueCodes(data).isEmpty)
  }

  // (a) Builder rows of a `Table` on the windowed path: a tag of the ID's type
  //     is ignored and the element ID is selected. A tag of another type
  //     selects nothing, where the eager spelling selects the tag. No issue
  //     is reported.
  // (b) Stage 1 must change this before stage 2 removes the flag.
  @Test("Table { ForEach { TableRow.tag } } on the windowed path does not select the authored tag")
  func windowedBuilderTableDoesNotSelectTheAuthoredTag() throws {
    let items = items
    let columns = tableColumns
    let sameType = SetDSelection<Int?>(nil)
    let forced = try SetDLiveHarness("RowTagForcedTable", size: .init(width: 30, height: 12)) {
      Table(selection: sameType.binding, columns: columns) {
        ForEach(items) { item in TableRow { Text(item.label) }.tag(item.id + 100) }
      }
      .forcingIndexedDataSource()
    }
    defer { forced.shutdown() }
    #expect(try selectionJourney(sameType, forced) == [3, 4, 5])
    #expect(issueCodes(forced).isEmpty)

    let otherType = SetDSelection<String?>(nil)
    let forcedString = try SetDLiveHarness(
      "RowTagForcedTableString", size: .init(width: 30, height: 12)
    ) {
      Table(selection: otherType.binding, columns: columns) {
        ForEach(items) { item in TableRow { Text(item.label) }.tag("tag-\(item.id)") }
      }
      .forcingIndexedDataSource()
    }
    defer { forcedString.shutdown() }
    #expect(try selectionJourney(otherType, forcedString) == [nil, nil, nil])
    #expect(otherType.writes == 0)
    #expect(issueCodes(forcedString).isEmpty)

    let eagerOtherType = SetDSelection<String?>(nil)
    let eagerString = try SetDLiveHarness(
      "RowTagEagerTableString", size: .init(width: 30, height: 12)
    ) {
      Table(selection: eagerOtherType.binding, columns: columns) {
        ForEach(items) { item in TableRow { Text(item.label) }.tag("tag-\(item.id)") }
      }
    }
    defer { eagerString.shutdown() }
    #expect(try selectionJourney(eagerOtherType, eagerString) == ["tag-3", "tag-4", "tag-5"])
    #expect(issueCodes(eagerString).isEmpty)
  }

  // MARK: - Row state after a row scrolls out and back

  // Each journey presses the button of row 2, scrolls away by a wheel delta
  // and scrolls back, in a new run loop for each delta. An outcome has one
  // letter for each delta: `y` or `n`. In a `parkFocus` journey a click on a
  // button outside the collection takes the keyboard focus out of the pressed
  // row before the collection scrolls. In the other journeys the pressed
  // button keeps the focus.

  // (a) In `List(data)` a row loses its `@State` when it scrolls out. With the
  //     focus elsewhere, row 2 is drawn at a delta of 2, keeps its count one
  //     delta further, and has a count of 0 again from a delta of 4. With the
  //     focus in the row, a delta of 3 leaves the list one row short, so row
  //     2 is still drawn. The count is lost at a delta of 4 all the same.
  // (b) Stage 2 gives the builder spelling this behaviour. Reference
  //     experiment 5 sets the rule that both spellings must then follow.
  @Test("List(data): row @State is lost when the row scrolls out")
  func windowedListLosesRowStateWhenTheRowScrollsOut() throws {
    let parked = try rowStateOutcome(
      "RowStateDataList", size: .init(width: 30, height: 8), deltas: [2, 3, 4, 40], parkFocus: true
    ) {
      List(0..<60, id: \.self) { RealizationCounterRow(index: $0) }
    }
    #expect(parked == RowStateOutcome(drawnWhileAway: "ynnn", kept: "yynn"))

    let focused = try rowStateOutcome(
      "RowStateDataList", size: .init(width: 30, height: 8), deltas: [3, 4], parkFocus: false
    ) {
      List(0..<60, id: \.self) { RealizationCounterRow(index: $0) }
    }
    #expect(focused == RowStateOutcome(drawnWhileAway: "yn", kept: "yn"))
  }

  // (a) In `List { ForEach }` every row keeps its `@State`, however far the
  //     list scrolls and wherever the focus is.
  // (b) Stage 2 (this spelling takes the windowed behaviour above).
  @Test("List { ForEach }: row @State survives when the row scrolls out")
  func eagerListKeepsRowStateWhenTheRowScrollsOut() throws {
    let parked = try rowStateOutcome(
      "RowStateEagerList", size: .init(width: 30, height: 8), deltas: [3, 40], parkFocus: true
    ) {
      List { ForEach(0..<48, id: \.self) { RealizationCounterRow(index: $0) } }
    }
    #expect(parked == RowStateOutcome(drawnWhileAway: "nn", kept: "yy"))

    let focused = try rowStateOutcome(
      "RowStateEagerList", size: .init(width: 30, height: 8), deltas: [40], parkFocus: false
    ) {
      List { ForEach(0..<48, id: \.self) { RealizationCounterRow(index: $0) } }
    }
    #expect(focused == RowStateOutcome(drawnWhileAway: "n", kept: "y"))
  }

  // (a) `ScrollView { LazyVStack { ForEach } }` keeps the `@State` of a row
  //     for a short distance past the viewport and loses it beyond that. Row
  //     2 is out of view from a delta of 3, keeps its count at deltas 3 and 4,
  //     and has lost it from a delta of 5. The focus makes no difference.
  // (b) No numbered stage. Reference experiment 5 sets the rule for lazy
  //     stacks too.
  @Test("ScrollView { LazyVStack { ForEach } }: row @State is lost a few rows past the viewport")
  func lazyStackLosesRowStateAFewRowsPastTheViewport() throws {
    let parked = try rowStateOutcome(
      "RowStateLazyStack", size: .init(width: 30, height: 8), deltas: [2, 3, 4, 5, 40],
      parkFocus: true
    ) {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          ForEach(0..<60, id: \.self) { RealizationCounterRow(index: $0) }
        }
      }
    }
    #expect(parked == RowStateOutcome(drawnWhileAway: "ynnnn", kept: "yyynn"))

    let focused = try rowStateOutcome(
      "RowStateLazyStack", size: .init(width: 30, height: 8), deltas: [4, 5], parkFocus: false
    ) {
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          ForEach(0..<60, id: \.self) { RealizationCounterRow(index: $0) }
        }
      }
    }
    #expect(focused == RowStateOutcome(drawnWhileAway: "nn", kept: "yn"))
  }

  // (a) `Table(data)` loses the `@State` of a row that scrolls out, at the
  //     same deltas as `List(data)`.
  // (b) Stage 2 gives the builder spelling this behaviour.
  @Test("Table(data): row @State is lost when the row scrolls out")
  func windowedTableLosesRowStateWhenTheRowScrollsOut() throws {
    let columns = tableColumns
    let parked = try rowStateOutcome(
      "RowStateDataTable", size: .init(width: 30, height: 12), deltas: [2, 3, 4, 40],
      parkFocus: true
    ) {
      Table(0..<60, id: \.self, columns: columns) { RealizationCounterRow(index: $0) }
    }
    #expect(parked == RowStateOutcome(drawnWhileAway: "ynnn", kept: "yynn"))

    let focused = try rowStateOutcome(
      "RowStateDataTable", size: .init(width: 30, height: 12), deltas: [3, 4], parkFocus: false
    ) {
      Table(0..<60, id: \.self, columns: columns) { RealizationCounterRow(index: $0) }
    }
    #expect(focused == RowStateOutcome(drawnWhileAway: "yn", kept: "yn"))
  }

  // (a) In `Table { ForEach }` every row keeps its `@State`, however far the
  //     table scrolls and wherever the focus is.
  // (b) Stage 2 (this spelling takes the windowed behaviour above).
  @Test("Table { ForEach }: row @State survives when the row scrolls out")
  func eagerTableKeepsRowStateWhenTheRowScrollsOut() throws {
    let columns = tableColumns
    let parked = try rowStateOutcome(
      "RowStateEagerTable", size: .init(width: 30, height: 12), deltas: [3, 40], parkFocus: true
    ) {
      Table(columns: columns) {
        ForEach(0..<48, id: \.self) { index in
          TableRow { RealizationCounterRow(index: index) }
        }
      }
    }
    #expect(parked == RowStateOutcome(drawnWhileAway: "nn", kept: "yy"))

    let focused = try rowStateOutcome(
      "RowStateEagerTable", size: .init(width: 30, height: 12), deltas: [40], parkFocus: false
    ) {
      Table(columns: columns) {
        ForEach(0..<48, id: \.self) { index in
          TableRow { RealizationCounterRow(index: index) }
        }
      }
    }
    #expect(focused == RowStateOutcome(drawnWhileAway: "n", kept: "y"))
  }

  // MARK: - onAppear, onDisappear and tasks while scrolling

  // (a) In `List(data)` only the four drawn rows are mounted. A row that
  //     scrolls out reports `onDisappear` and its task is cancelled. A row
  //     that scrolls in reports `onAppear` and starts a task, again each time
  //     it returns. `NodeHostedCollectionRowsTests` pins that the pairs
  //     balance, and these counts add the task cancellation.
  // (b) No stage changes this. Stage 2 gives it to the builder spelling.
  @Test(
    "List(data): rows appear and disappear with the window, and their tasks are cancelled",
    .timeLimit(.minutes(1)))
  func windowedListRowsAppearAndDisappearWithTheWindow() async throws {
    let items = realizationItems(60)
    let log = RealizationLog()
    let harness = try SetDLiveHarness("RowLifeDataList", size: .init(width: 30, height: 8)) {
      List(items) { item in log.taskRow(item.label) }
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

  // (a) In `List { ForEach }` all 60 rows appear on the first frame and start
  //     60 tasks. Scrolling reports no `onAppear` and no `onDisappear`, and no
  //     task is cancelled.
  // (b) Stage 2 (this spelling takes the windowed behaviour above).
  @Test(
    "List { ForEach }: every row appears once, and scrolling cancels no task",
    .timeLimit(.minutes(1)))
  func eagerListRowsAppearOnceAndStayMounted() async throws {
    let items = realizationItems(60)
    let log = RealizationLog()
    let harness = try SetDLiveHarness("RowLifeEagerList", size: .init(width: 30, height: 8)) {
      List { ForEach(items) { item in log.taskRow(item.label) } }
    }
    defer { harness.shutdown() }
    let wheelCell = try #require(harness.cell(of: "r001"))
    let everyRow = RowLifecycle(
      mounted: items.map(\.label), appears: 60, disappears: 0, taskStarts: 60, taskCancels: 0,
      activeTasks: 60)

    #expect(await lifecycle(log, harness, starts: 60, cancels: 0) == everyRow)
    for delta in [1, 30, -31] {
      try harness.wheel(at: wheelCell, deltaY: delta)
      #expect(await lifecycle(log, harness, starts: 60, cancels: 0) == everyRow)
    }
    #expect(harness.tokens(prefix: "r") == ["r000", "r001", "r002", "r003"])
  }

  // (a) `ScrollView { LazyVStack { ForEach } }` mounts the eight rows in view.
  //     Rows report `onDisappear` and lose their task when they leave the
  //     view, and report `onAppear` again when they return.
  //     `SwiftUISurfaceTests` pins the transitions of a lazy stack, and these
  //     counts add the task cancellation.
  // (b) No stage changes this. It is the model for stages 2 and 3.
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

  // (a) `Table(data)` mounts the drawn rows only: four at the top of the data,
  //     and three after a scroll, because the scroll indicator takes a line.
  //     A row that leaves reports `onDisappear` and its task is cancelled.
  // (b) No stage changes this. Stage 2 gives it to the builder spelling.
  @Test(
    "Table(data): rows appear and disappear with the window, and their tasks are cancelled",
    .timeLimit(.minutes(1)))
  func windowedTableRowsAppearAndDisappearWithTheWindow() async throws {
    let items = realizationItems(60)
    let columns = tableColumns
    let log = RealizationLog()
    let harness = try SetDLiveHarness("RowLifeDataTable", size: .init(width: 30, height: 12)) {
      Table(items, columns: columns) { item in log.taskRow(item.label) }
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

  // (a) In `Table { ForEach }` all 60 rows appear on the first frame and start
  //     60 tasks. Scrolling reports no `onAppear` and no `onDisappear`, and no
  //     task is cancelled.
  // (b) Stage 2.
  @Test(
    "Table { ForEach }: every row appears once, and scrolling cancels no task",
    .timeLimit(.minutes(1)))
  func eagerTableRowsAppearOnceAndStayMounted() async throws {
    let items = realizationItems(60)
    let columns = tableColumns
    let log = RealizationLog()
    let harness = try SetDLiveHarness("RowLifeEagerTable", size: .init(width: 30, height: 12)) {
      Table(columns: columns) {
        ForEach(items) { item in TableRow { log.taskRow(item.label) } }
      }
    }
    defer { harness.shutdown() }
    let wheelCell = try #require(harness.cell(of: "r001"))
    let everyRow = RowLifecycle(
      mounted: items.map(\.label), appears: 60, disappears: 0, taskStarts: 60, taskCancels: 0,
      activeTasks: 60)

    #expect(await lifecycle(log, harness, starts: 60, cancels: 0) == everyRow)
    for delta in [1, 30, -31] {
      try harness.wheel(at: wheelCell, deltaY: delta)
      #expect(await lifecycle(log, harness, starts: 60, cancels: 0) == everyRow)
    }
    #expect(harness.tokens(prefix: "r") == ["r000", "r001", "r002", "r003"])
  }

  // MARK: - Focusability

  // (a) A `List` with no selection binding is a tab stop in the data spelling
  //     and is not one in the builder spelling. Only the focused list takes
  //     Page Down: the data list scrolls and the builder list has no way to
  //     receive the key. T-09 in `CollectionScrollCurrencyTests` pins the
  //     focus region of the data spelling. This test adds the builder
  //     spelling and the Tab order.
  // (b) Stage 2 (the builder list becomes a tab stop).
  @Test("List without selection is a tab stop only in the data spelling")
  func listWithoutSelectionIsATabStopOnlyInTheDataSpelling() throws {
    let items = items
    let data = try SetDLiveHarness("RowFocusDataList", size: .init(width: 30, height: 14)) {
      VStack(spacing: 0) {
        Button("before") {}
        List(items) { item in Text(item.label) }.frame(height: 6)
        Button("after") {}
      }
    }
    defer { data.shutdown() }
    #expect(try collectionIsAFocusRegion(data))
    #expect(data.runLoop.focusTracker.focusRegions.count == 3)
    #expect(try tabStops(data) == ["collection", "after", "before", "collection"])
    #expect(data.tokens(prefix: "r") == ["r000", "r001"])
    try data.key(.pageDown)
    #expect(data.tokens(prefix: "r") == ["r001", "r002"])

    let builder = try SetDLiveHarness("RowFocusBuilderList", size: .init(width: 30, height: 14)) {
      VStack(spacing: 0) {
        Button("before") {}
        List { ForEach(items) { item in Text(item.label) } }.frame(height: 6)
        Button("after") {}
      }
    }
    defer { builder.shutdown() }
    #expect(try !collectionIsAFocusRegion(builder))
    #expect(builder.runLoop.focusTracker.focusRegions.count == 2)
    #expect(try tabStops(builder) == ["after", "before", "after", "before"])
    try builder.key(.pageDown)
    #expect(builder.tokens(prefix: "r") == ["r000", "r001"])
  }

  // (a) A `List` with a selection binding is not a tab stop in either
  //     spelling. Its drawn rows are the focus regions, and Tab enters the
  //     list at row 0.
  // (b) No stage changes this.
  @Test("List with selection focuses its rows in both spellings")
  func listWithSelectionFocusesItsRowsInBothSpellings() throws {
    let items = items
    let dataSelection = SetDSelection<Int?>(nil)
    let data = try SetDLiveHarness("RowFocusDataListSelection", size: .init(width: 30, height: 14))
    {
      VStack(spacing: 0) {
        Button("before") {}
        List(items, selection: dataSelection.binding) { item in Text(item.label) }
          .frame(height: 6)
        Button("after") {}
      }
    }
    defer { data.shutdown() }
    #expect(try !collectionIsAFocusRegion(data))
    #expect(try rowFocusRegions(data) == ["ListRow[0]", "ListRow[1]"])
    #expect(try tabStops(data) == ["ListRow[0]", "after", "before", "ListRow[0]"])

    let builderSelection = SetDSelection<Int?>(nil)
    let builder = try SetDLiveHarness(
      "RowFocusBuilderListSelection", size: .init(width: 30, height: 14)
    ) {
      VStack(spacing: 0) {
        Button("before") {}
        List(selection: builderSelection.binding) {
          ForEach(items) { item in Text(item.label).tag(item.id) }
        }
        .frame(height: 6)
        Button("after") {}
      }
    }
    defer { builder.shutdown() }
    #expect(try !collectionIsAFocusRegion(builder))
    #expect(try rowFocusRegions(builder) == ["ListRow[0]", "ListRow[1]"])
    #expect(try tabStops(builder) == ["ListRow[0]", "after", "before", "ListRow[0]"])
  }

  // (a) A `Table` with no selection binding is a tab stop in the data spelling
  //     and is not one in the builder spelling, like `List`.
  // (b) Stage 2 (the builder table becomes a tab stop).
  @Test("Table without selection is a tab stop only in the data spelling")
  func tableWithoutSelectionIsATabStopOnlyInTheDataSpelling() throws {
    let items = items
    let columns = [TableColumn("Name")]
    let data = try SetDLiveHarness("RowFocusDataTable", size: .init(width: 30, height: 14)) {
      VStack(spacing: 0) {
        Button("before") {}
        Table(items, columns: columns) { item in Text(item.label) }.frame(height: 8)
        Button("after") {}
      }
    }
    defer { data.shutdown() }
    #expect(try collectionIsAFocusRegion(data))
    #expect(try tabStops(data) == ["collection", "after", "before", "collection"])

    let builder = try SetDLiveHarness("RowFocusBuilderTable", size: .init(width: 30, height: 14)) {
      VStack(spacing: 0) {
        Button("before") {}
        Table(columns: columns) {
          ForEach(items) { item in TableRow { Text(item.label) } }
        }
        .frame(height: 8)
        Button("after") {}
      }
    }
    defer { builder.shutdown() }
    #expect(try !collectionIsAFocusRegion(builder))
    #expect(builder.runLoop.focusTracker.focusRegions.count == 2)
    #expect(try tabStops(builder) == ["after", "before", "after", "before"])
  }

  // (a) A `Table` with a selection binding is a tab stop in both spellings:
  //     the table itself takes focus, not its rows.
  // (b) No stage changes this.
  @Test("Table with selection is a tab stop in both spellings")
  func tableWithSelectionIsATabStopInBothSpellings() throws {
    let items = items
    let columns = [TableColumn("Name")]
    let dataSelection = SetDSelection<Int?>(nil)
    let data = try SetDLiveHarness("RowFocusDataTableSelection", size: .init(width: 30, height: 14))
    {
      VStack(spacing: 0) {
        Button("before") {}
        Table(items, selection: dataSelection.binding, columns: columns) { item in
          Text(item.label)
        }
        .frame(height: 8)
        Button("after") {}
      }
    }
    defer { data.shutdown() }
    #expect(try collectionIsAFocusRegion(data))
    #expect(try tabStops(data) == ["collection", "after", "before", "collection"])

    let builderSelection = SetDSelection<Int?>(nil)
    let builder = try SetDLiveHarness(
      "RowFocusBuilderTableSelection", size: .init(width: 30, height: 14)
    ) {
      VStack(spacing: 0) {
        Button("before") {}
        Table(selection: builderSelection.binding, columns: columns) {
          ForEach(items) { item in TableRow { Text(item.label) }.tag(item.id) }
        }
        .frame(height: 8)
        Button("after") {}
      }
    }
    defer { builder.shutdown() }
    #expect(try collectionIsAFocusRegion(builder))
    #expect(try tabStops(builder) == ["collection", "after", "before", "collection"])
  }

  // MARK: - Ideal width

  // (a) A content-sized `List(data)` takes its width from the rows of the
  //     window. The column of a marker after the list is 8 at the top, 23
  //     while the wide row 30 is in the window, and 8 again after the list
  //     scrolls back: the list grows and shrinks as it scrolls.
  // (b) Stage 2 gives the builder spelling this behaviour.
  @Test("List(data).fixedSize(horizontal:): the width follows the rows in the window")
  func windowedListWidthFollowsTheRowsInTheWindow() throws {
    let harness = try SetDLiveHarness("RowWidthDataList", size: .init(width: 40, height: 8)) {
      HStack(spacing: 0) {
        List(0..<60, id: \.self) { Text(widthLabel($0)) }
          .fixedSize(horizontal: true, vertical: false)
        Text("#")
      }
    }
    defer { harness.shutdown() }
    #expect(try markerColumns(harness) == [8, 23, 8])
  }

  // (a) A content-sized `List { ForEach }` measures every row, so the marker
  //     is at column 23 from the first frame and does not move.
  // (b) Stage 2 (this spelling takes the windowed behaviour above).
  @Test("List { ForEach }.fixedSize(horizontal:): the width is that of the widest row")
  func eagerListWidthIsThatOfTheWidestRow() throws {
    let harness = try SetDLiveHarness("RowWidthEagerList", size: .init(width: 40, height: 8)) {
      HStack(spacing: 0) {
        List { ForEach(0..<60, id: \.self) { Text(widthLabel($0)) } }
          .fixedSize(horizontal: true, vertical: false)
        Text("#")
      }
    }
    defer { harness.shutdown() }
    #expect(try markerColumns(harness) == [23, 23, 23])
  }

  // (a) A content-sized `ScrollView { LazyVStack }` behaves like the windowed
  //     list: the marker is at column 5, then 20, then 5 again.
  // (b) No stage changes this.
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

  // (a) A content-sized `Table(data)` grows when a wide row enters the window
  //     and does NOT shrink back: the marker is at column 8, then 23, and
  //     stays at 23. C-08 in `CollectionScrollCharacterizationTests` pins the
  //     column-width ratchet. The eager spelling is at column 23 throughout.
  // (b) Stage 2 gives the builder spelling the data spelling's behaviour.
  @Test("Table.fixedSize(horizontal:): the data spelling grows and stays, the eager one is fixed")
  func tableWidthGrowsOnlyInTheDataSpelling() throws {
    let columns = [TableColumn("Name")]
    let data = try SetDLiveHarness("RowWidthDataTable", size: .init(width: 40, height: 12)) {
      HStack(spacing: 0) {
        Table(0..<60, id: \.self, columns: columns) { Text(widthLabel($0)) }
          .fixedSize(horizontal: true, vertical: false)
        Text("#")
      }
    }
    defer { data.shutdown() }
    #expect(try markerColumns(data) == [8, 23, 23])

    let eager = try SetDLiveHarness("RowWidthEagerTable", size: .init(width: 40, height: 12)) {
      HStack(spacing: 0) {
        Table(columns: columns) {
          ForEach(0..<60, id: \.self) { index in TableRow { Text(widthLabel(index)) } }
        }
        .fixedSize(horizontal: true, vertical: false)
        Text("#")
      }
    }
    defer { eager.shutdown() }
    #expect(try markerColumns(eager) == [23, 23, 23])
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
