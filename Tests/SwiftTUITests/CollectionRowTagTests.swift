import Testing

@_spi(Testing) @testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// Which value a row of a windowed `List` or `Table` selects. The rules are
/// SwiftUI's, as `SwiftUIReferenceSelectionExperiments` in the examples
/// repository measures them:
///
/// - A tag whose type is the type of the selected value names the row.
/// - A tag of another type is ignored. `Int?` is another type than `Int`, also
///   for a selection that is an `Int?` binding.
/// - Of several tags that the selection takes, the innermost one counts.
/// - A tag on a view inside a container is not a tag of the row.
/// - A row with no usable tag has the ID of its element as its value, when the
///   selection takes the type of the ID.
/// - A row with neither cannot be selected, and the collection reports it.
@MainActor
@Suite(.serialized)
struct CollectionRowTagTests {
  private let items = realizationItems(40)
  private let columns = [TableColumn("Name", width: 12)]

  // MARK: - Which tag counts

  @Test("a tag of another type than the selection's leaves the element ID as the value")
  func tagOfAnotherTypeLeavesTheID() throws {
    let items = items
    let text = SetDSelection<Int?>(nil)
    let textTag = try SetDLiveHarness("RowTagTextOverInt", size: .init(width: 30, height: 10)) {
      List(items, selection: text.binding) { item in Text(item.label).tag("tag-\(item.id)") }
    }
    defer { textTag.shutdown() }
    #expect(try journey(text, textTag) == [3, 4, 5])
    #expect(codes(textTag).isEmpty)

    let optional = SetDSelection<Int?>(nil)
    let optionalTag = try SetDLiveHarness(
      "RowTagOptionalOverInt", size: .init(width: 30, height: 10)
    ) {
      List(items, selection: optional.binding) { item in
        Text(item.label).tag(Int?.some(item.id + 100))
      }
    }
    defer { optionalTag.shutdown() }
    #expect(try journey(optional, optionalTag) == [3, 4, 5])
    #expect(codes(optionalTag).isEmpty)
  }

  @Test("the innermost tag that the selection takes is the row's tag")
  func innermostUsableTagCounts() throws {
    let items = items
    func selected<Row: View>(
      _ name: String, @ViewBuilder _ row: @escaping @MainActor (RealizationItem) -> Row
    ) throws -> [Int?] {
      let selection = SetDSelection<Int?>(nil)
      let harness = try SetDLiveHarness("RowTags\(name)", size: .init(width: 30, height: 10)) {
        List(items, selection: selection.binding, rowContent: row)
      }
      defer { harness.shutdown() }
      let values = try journey(selection, harness)
      #expect(codes(harness).isEmpty, "\(name)")
      return values
    }
    #expect(
      try selected("Two") { Text($0.label).tag($0.id + 100).tag($0.id + 200) } == [103, 104, 105])
    #expect(
      try selected("TextOutside") { Text($0.label).tag($0.id + 100).tag("tag-\($0.id)") }
        == [103, 104, 105])
    #expect(
      try selected("TextInside") { Text($0.label).tag("tag-\($0.id)").tag($0.id + 100) }
        == [103, 104, 105])
    #expect(
      try selected("Padding") { Text($0.label).tag($0.id + 100).padding(.leading, 1).tag($0.id) }
        == [103, 104, 105])
    // The type of the row hides the tags here, so they come from the realized
    // row. An erased row is the case under test.
    #expect(
      try selected("Erased") { AnyView(Text($0.label).tag($0.id + 100).tag("tag-\($0.id)")) }
        == [103, 104, 105])
  }

  @Test("a tag inside a container in the row is not the row's tag")
  func tagInAContainerIsNotTheRowsTag() throws {
    let items = items
    let plain = SetDSelection<Int?>(nil)
    let container = try SetDLiveHarness("RowTagInStack", size: .init(width: 30, height: 10)) {
      List(items, selection: plain.binding) { item in
        HStack { Text(item.label).tag(item.id + 100) }
      }
    }
    defer { container.shutdown() }
    #expect(try journey(plain, container) == [3, 4, 5])

    let erased = SetDSelection<Int?>(nil)
    let erasedContainer = try SetDLiveHarness(
      "RowTagInErasedStack", size: .init(width: 30, height: 10)
    ) {
      List(items, selection: erased.binding) { item in
        // An erased row is the case under test.
        AnyView(HStack { Text(item.label).tag(item.id + 100) })
      }
    }
    defer { erasedContainer.shutdown() }
    #expect(try journey(erased, erasedContainer) == [3, 4, 5])
    #expect(codes(container).isEmpty && codes(erasedContainer).isEmpty)
  }

  @Test("the tag of an outline row is that of its authored content")
  func outlineRowTakesTheTagOfItsContent() throws {
    let items = items
    func selected<Row: View>(
      _ name: String, @ViewBuilder _ row: @escaping (RealizationItem) -> Row
    ) throws -> [Int?] {
      let selection = SetDSelection<Int?>(nil)
      let harness = try SetDLiveHarness("RowTags\(name)", size: .init(width: 30, height: 10)) {
        List(selection: selection.binding) {
          OutlineGroup(items, id: \.id, children: \.noChildren, rowContent: row)
        }
      }
      defer { harness.shutdown() }
      let values = try journey(selection, harness)
      #expect(codes(harness).isEmpty, "\(name)")
      return values
    }
    #expect(try selected("OutlineID") { Text($0.label) } == [3, 4, 5])
    #expect(try selected("OutlineTag") { Text($0.label).tag($0.id + 100) } == [103, 104, 105])
    #expect(try selected("OutlineBody") { TaggingRow(item: $0) } == [103, 104, 105])
  }

  @Test("a Set selection takes the tag of each row")
  func setSelectionTakesTheTag() throws {
    let items = items
    let selection = SetDSelection<Set<Int>>([])
    let harness = try SetDLiveHarness("RowTagSet", size: .init(width: 30, height: 10)) {
      List(items, selection: selection.binding) { item in
        Text(item.label).tag(item.id + 100)
      }
    }
    defer { harness.shutdown() }
    try harness.clickText("r003")
    #expect(selection.value == [103])
    #expect(codes(harness).isEmpty)
  }

  @Test("a tag inside the row view's body is the row's tag")
  func tagInARowViewBodyIsTheRowsTag() throws {
    let items = items
    let selection = SetDSelection<Int?>(nil)
    let harness = try SetDLiveHarness("RowTagInBody", size: .init(width: 30, height: 10)) {
      List(items, selection: selection.binding) { item in TaggingRow(item: item) }
    }
    defer { harness.shutdown() }
    #expect(try journey(selection, harness) == [103, 104, 105])
    #expect(codes(harness).isEmpty)
  }

  @Test("a tag behind AnyView is the row's tag")
  func tagBehindAnyViewIsTheRowsTag() throws {
    let items = items
    let selection = SetDSelection<Int?>(nil)
    let harness = try SetDLiveHarness("RowTagErased", size: .init(width: 30, height: 10)) {
      List(items, selection: selection.binding) { item in
        // An erased row is the case under test.
        AnyView(Text(item.label).tag(item.id + 100))
      }
    }
    defer { harness.shutdown() }
    #expect(try journey(selection, harness) == [103, 104, 105])
    #expect(codes(harness).isEmpty)
  }

  // The number of rows that an erased element makes is in its value, so such a
  // list resolves each element. Its rows have the same values as the others.
  @Test("an untagged row behind AnyView selects the ID of its element", arguments: [false, true])
  func erasedRowSelectsTheID(inTable: Bool) throws {
    let items = items
    let columns = columns
    let selection = SetDSelection<Int?>(nil)
    let harness = try SetDLiveHarness(
      "RowTagErasedID\(inTable)", size: .init(width: 30, height: 12)
    ) {
      // An erased row is the case under test.
      if inTable {
        Table(items, selection: selection.binding, columns: columns) { item in
          AnyView(TableRow { Text(item.label) })
        }
      } else {
        List(items, selection: selection.binding) { item in AnyView(Text(item.label)) }
      }
    }
    defer { harness.shutdown() }
    #expect(try journey(selection, harness) == [3, 4, 5])
    #expect(codes(harness).isEmpty)
  }

  // MARK: - Static rows

  // Reference experiments 4 and 9: a static row has no element whose ID could
  // stand in for a tag.
  @Test("a static row is selected by a tag of its own only", arguments: [false, true])
  func staticRowNeedsATagOfItsOwn(besideAForEach: Bool) throws {
    let selection = SetDSelection<Int?>(nil)
    let harness = try SetDLiveHarness(
      "RowTagStatic\(besideAForEach)", size: .init(width: 30, height: 12)
    ) {
      List(selection: selection.binding) {
        Text("own").tag(5)
        HStack { Text("inside").tag(7) }
        Text("double").tag(9).tag("text")
        if besideAForEach { ForEach(20..<60, id: \.self) { Text("row \($0)") } }
      }
    }
    defer { harness.shutdown() }
    for text in ["own", "inside", "double"] { try harness.clickText(text) }
    #expect(selection.value == 9)
    #expect(selection.writes == 2)
    #expect(codes(harness) == ["collection.missingSelectionTag"])
    if besideAForEach {
      try harness.clickText("row 20")
      #expect(selection.value == 20)
    }
  }

  // MARK: - Rows with no usable value

  @Test("rows whose tag and ID do not match the selection report it and select nothing")
  func rowsWithNoUsableValueReport() throws {
    let items = items
    let untaggedSelection = SetDSelection<String?>(nil)
    let untagged = try SetDLiveHarness("RowTagNoValue", size: .init(width: 30, height: 10)) {
      List(selection: untaggedSelection.binding) {
        ForEach(items) { item in Text(item.label) }
      }
    }
    defer { untagged.shutdown() }
    #expect(codes(untagged) == ["collection.missingSelectionTag"])
    #expect(try journey(untaggedSelection, untagged) == [nil, nil, nil])
    #expect(untaggedSelection.writes == 0)

    let taggedSelection = SetDSelection<String?>(nil)
    let tagged = try SetDLiveHarness("RowTagWrongTable", size: .init(width: 30, height: 12)) {
      Table(selection: taggedSelection.binding, columns: columns) {
        ForEach(items) { item in TableRow { Text(item.label) }.tag(item.id + 100) }
      }
    }
    defer { tagged.shutdown() }
    #expect(codes(tagged) == ["collection.incompatibleSelectionTag"])
    #expect(try journey(taggedSelection, tagged) == [nil, nil, nil])
    #expect(taggedSelection.writes == 0)
  }

  // Only a realized row can report, so a long list reports a bounded number of
  // rows and not its dataset.
  @Test("a windowed list reports only the rows it realized")
  func onlyRealizedRowsReport() throws {
    let items = realizationItems(2_000)
    let selection = SetDSelection<String?>(nil)
    let harness = try SetDLiveHarness("RowTagReports", size: .init(width: 30, height: 10)) {
      List(selection: selection.binding) {
        ForEach(items) { item in Text(item.label) }
      }
    }
    defer { harness.shutdown() }
    let reports = harness.runLoop.reportedRuntimeIssues.issues.filter {
      $0.code == "collection.missingSelectionTag"
    }
    #expect(!reports.isEmpty)
    #expect(reports.count < 40, "reported \(reports.count) rows")
  }

  // MARK: - A selection set in code

  @Test("a selection set in code names a tagged row by its tag and not by its ID")
  func selectionSetInCodeNamesTheTag() throws {
    let items = items
    let byTag = SetDSelection<Int?>(103)
    let tagged = try SetDLiveHarness("RowTagSetTag", size: .init(width: 30, height: 10)) {
      List(items, selection: byTag.binding) { item in Text(item.label).tag(item.id + 100) }
    }
    defer { tagged.shutdown() }
    // The selected row is the one that the next arrow key starts from.
    try tagged.key(.tab)
    try tagged.key(.arrowDown)
    #expect(byTag.value == 104)

    let byID = SetDSelection<Int?>(3)
    let untagged = try SetDLiveHarness("RowTagSetID", size: .init(width: 30, height: 10)) {
      List(items, selection: byID.binding) { item in Text(item.label).tag("tag-\(item.id)") }
    }
    defer { untagged.shutdown() }
    try untagged.key(.tab)
    try untagged.key(.arrowDown)
    #expect(byID.value == 4)

    // The ID of a tagged row selects nothing, so the arrow key starts from the
    // first row, which Tab focused.
    let idOfTagged = SetDSelection<Int?>(3)
    let harness = try SetDLiveHarness("RowTagSetIDOfTagged", size: .init(width: 30, height: 10)) {
      List(items, selection: idOfTagged.binding) { item in Text(item.label).tag(item.id + 100) }
    }
    defer { harness.shutdown() }
    try harness.key(.tab)
    try harness.key(.arrowDown)
    #expect(idOfTagged.value == 101)
  }

  @Test("the row of a far tag is found without realizing the rows before it")
  func farTagIsFoundWithoutRealizingTheDataset() throws {
    let items = realizationItems(10_000)
    let selection = SetDSelection<Int?>(19_000)
    let log = RealizationLog()
    let harness = try SetDLiveHarness("RowTagFar", size: .init(width: 30, height: 10)) {
      List(items, selection: selection.binding) { item in
        log.row(item.label).tag(item.id + 10_000)
      }
    }
    defer { harness.shutdown() }
    #if DEBUG
      #expect(IndexedChildRealizationProbe.realizedChildCount < 100)
    #endif
    try harness.key(.tab)
    try harness.key(.arrowDown)
    #expect(selection.value == 19_001)
    #expect(harness.frame.contains("r9001"), "\(harness.frame)")
    #expect(log.appears.count < 100, "\(log.appears.count) rows appeared")
  }

  @Test("a selection that names no row costs one pass over the rows")
  func absentValueCostsOnePass() throws {
    let items = realizationItems(2_000)
    let selection = SetDSelection<Int?>(21_500)
    let log = RealizationLog()
    let firstTag = SetDSelection(10_000)
    let harness = try SetDLiveHarness("RowTagAbsent", size: .init(width: 30, height: 10)) {
      List(items, selection: selection.binding) { item in
        log.row(item.label).tag(item.id + firstTag.value)
      }
    }
    defer { harness.shutdown() }
    let firstFrame = log.evaluations.count
    #expect(firstFrame >= 2_000)
    try harness.renderRoot()
    #expect(log.evaluations.count - firstFrame < 100)

    // The visible rows show that the tags changed, so the next frame looks for
    // the row again and finds it.
    firstTag.value = 20_000
    try harness.renderRoot()
    let changed = log.evaluations.count
    try harness.renderRoot()
    let found = log.evaluations.count
    #expect(found - changed >= 1_500)
    try harness.renderRoot()
    #expect(log.evaluations.count - found < 100)
  }
}

extension RealizationItem {
  fileprivate var noChildren: [RealizationItem]? { nil }
}

/// A row that gives itself a tag in its body, where the collection cannot read
/// it from the row's value.
private struct TaggingRow: View {
  let item: RealizationItem

  var body: some View {
    Text(item.label).tag(item.id + 100)
  }
}

/// Clicks row 3 and presses Down twice. Returns the selection after each step.
@MainActor
private func journey<Value: Hashable, Content: View>(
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
private func codes<Content: View>(_ harness: SetDLiveHarness<Content>) -> [String] {
  Set(harness.runLoop.reportedRuntimeIssues.issues.map(\.code)).sorted()
}
