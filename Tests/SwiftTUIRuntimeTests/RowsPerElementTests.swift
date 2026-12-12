import Testing

@_spi(Testing) @testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// A `List` or a `Table` whose elements make several rows each. The collection
/// makes one row of each view that an element yields, and realizes the elements
/// near the viewport when that number is the same for each of them.
/// `ListRealizationCharacterizationTests` counts the realized elements.
@MainActor
@Suite(.serialized)
struct RowsPerElementTests {
  private let size = CellSize(width: 30, height: 12)
  private let wheelDeltas = [1, 1, 3, 10, 100, -1, -100]

  // MARK: - The drawn rows

  // A loop makes the same rows, and the collection resolves them all.
  @Test("a list draws the rows of each element one under the other")
  func listFramesMatchTheResolvedList() throws {
    let windowed = try SetDLiveHarness("ElementRowsWindowed", size: size) {
      List {
        Text("head")
        ForEach(0..<20, id: \.self) { index in
          Text(setDPadded(index, "a"))
          TallRow(index: index)
          Text(setDPadded(index, "c"))
        }
      }
    }
    defer { windowed.shutdown() }
    let resolved = try SetDLiveHarness("ElementRowsResolved", size: size) {
      List {
        Text("head")
        for index in 0..<20 {
          Text(setDPadded(index, "a"))
          TallRow(index: index)
          Text(setDPadded(index, "c"))
        }
      }
    }
    defer { resolved.shutdown() }
    #expect(windowed.frame == resolved.frame, "\(windowed.frame)\n\(resolved.frame)")
    for deltaY in wheelDeltas {
      try windowed.wheel(at: CellPoint(x: 8, y: 5), deltaY: deltaY)
      try resolved.wheel(at: CellPoint(x: 8, y: 5), deltaY: deltaY)
      #expect(
        windowed.frame == resolved.frame, "wheel \(deltaY)\n\(windowed.frame)\n\(resolved.frame)")
    }
  }

  @Test("a table draws the rows of each element one under the other")
  func tableFramesMatchTheResolvedTable() throws {
    let columns = [TableColumn("Name", width: 8), TableColumn("Kind", width: 8)]
    let windowed = try SetDLiveHarness("ElementTableWindowed", size: size) {
      Table(columns: columns) {
        ForEach(0..<20, id: \.self) { index in
          TableRow {
            Text(setDPadded(index, "a"))
            Text("first")
          }
          TableRow {
            Text(setDPadded(index, "b"))
            Text("second")
          }
        }
      }
    }
    defer { windowed.shutdown() }
    let resolved = try SetDLiveHarness("ElementTableResolved", size: size) {
      Table(columns: columns) {
        for index in 0..<20 {
          TableRow {
            Text(setDPadded(index, "a"))
            Text("first")
          }
          TableRow {
            Text(setDPadded(index, "b"))
            Text("second")
          }
        }
      }
    }
    defer { resolved.shutdown() }
    #expect(windowed.frame == resolved.frame, "\(windowed.frame)\n\(resolved.frame)")
    for deltaY in wheelDeltas {
      try windowed.wheel(at: CellPoint(x: 8, y: 6), deltaY: deltaY)
      try resolved.wheel(at: CellPoint(x: 8, y: 6), deltaY: deltaY)
      #expect(
        windowed.frame == resolved.frame, "wheel \(deltaY)\n\(windowed.frame)\n\(resolved.frame)")
    }
  }

  @Test("elements without a view make no row")
  func elementsWithoutAViewMakeNoRow() throws {
    let harness = try SetDLiveHarness("ElementRowsNone", size: size) {
      List {
        Text("head")
        ForEach(0..<300, id: \.self) { _ in EmptyView() }
        Text("tail")
      }
      .listStyle(.plain)
    }
    defer { harness.shutdown() }
    let head = try #require(harness.cell(of: "head"))
    #expect(harness.cell(of: "tail")?.y == head.y + 2, "\(harness.frame)")
    #expect(harness.runLoop.reportedRuntimeIssues.isEmpty)
  }

  // MARK: - Selection

  @Test("each row of an element selects its own tag")
  func eachRowSelectsItsOwnTag() throws {
    let selection = SetDSelection<Int?>(nil)
    let harness = try SetDLiveHarness("ElementRowsTags", size: size) {
      List(0..<500, id: \.self, selection: selection.binding) { index in
        Text(setDPadded(index, "a")).tag(index * 10)
        Text(setDPadded(index, "b")).tag(index * 10 + 1)
      }
    }
    defer { harness.shutdown() }
    try harness.clickText("b000")
    var values = [selection.value]
    for key in [Key.arrowDown, .arrowDown, .arrowDown, .arrowUp] {
      try harness.key(key)
      values.append(selection.value)
    }
    #expect(values == [1, 10, 11, 20, 11])
    #expect(harness.runLoop.reportedRuntimeIssues.isEmpty)
  }

  @Test("a selection set in code names the second row of an element that is not realized")
  func selectionSetInCodeNamesASecondRow() throws {
    let selection = SetDSelection<Int?>(4001)
    IndexedChildRealizationProbe.reset()
    let harness = try SetDLiveHarness("ElementRowsSetInCode", size: size) {
      List(0..<500, id: \.self, selection: selection.binding) { index in
        Text(setDPadded(index, "a")).tag(index * 10)
        Text(setDPadded(index, "b")).tag(index * 10 + 1)
      }
    }
    defer { harness.shutdown() }
    #expect(harness.frame.contains("b400"), "\(harness.frame)")
    #expect(IndexedChildRealizationProbe.realizedChildCount < 30)
    try harness.key(.tab)
    try harness.key(.arrowDown)
    #expect(selection.value == 4010)
  }

  // Reference experiment 10.
  @Test("the untagged rows of an element have its ID and are selected together")
  func untaggedRowsSelectTheElement() throws {
    let selection = SetDSelection<Int?>(nil)
    let harness = try SetDLiveHarness("ElementRowsUntagged", size: size) {
      List(0..<40, id: \.self, selection: selection.binding) { index in
        Text(setDPadded(index, "a"))
        Text(setDPadded(index, "b"))
      }
    }
    defer { harness.shutdown() }
    try harness.clickText("b001")
    #expect(selection.value == 1)
    #expect(markedRows(harness) == ["a001", "b001"], "\(harness.frame)")
    try harness.clickText("a002")
    #expect(selection.value == 2)
    #expect(markedRows(harness) == ["a002", "b002"], "\(harness.frame)")
    var values: [Int?] = []
    for key in [Key.arrowDown, .arrowDown, .arrowUp, .arrowUp, .arrowUp] {
      try harness.key(key)
      values.append(selection.value)
    }
    // The focus stops at each row, and the value stays when the element does.
    #expect(values == [2, 3, 2, 2, 1])
    #expect(markedRows(harness) == ["a001", "b001"], "\(harness.frame)")
  }

  // A table has no focused row: its keys start at the selected value.
  @Test("the arrow keys step a table over the untagged rows of an element")
  func tableStepsOverTheRowsOfAnElement() throws {
    let selection = SetDSelection<Int?>(nil)
    let harness = try SetDLiveHarness("ElementTableUntagged", size: size) {
      Table(selection: selection.binding, columns: [TableColumn("Name", width: 8)]) {
        ForEach(0..<40, id: \.self) { index in
          TableRow { Text(setDPadded(index, "a")) }
          TableRow { Text(setDPadded(index, "b")) }
        }
      }
    }
    defer { harness.shutdown() }
    try harness.key(.tab)
    var values: [Int?] = []
    for key in [Key.arrowDown, .arrowDown, .arrowDown, .arrowUp] {
      try harness.key(key)
      values.append(selection.value)
    }
    #expect(values == [0, 1, 2, 1])
    // A table shows a selected row by its colours.
    func style(_ label: String) -> ResolvedTextStyle? {
      harness.cell(of: label).flatMap { harness.raster?.cells[$0.y][$0.x].style }
    }
    #expect(style("a001") == style("b001"))
    #expect(style("a001") != style("b000"))
  }

  @Test("a tagged row and an untagged row of one element are two values")
  func taggedRowBesideAnUntaggedOne() throws {
    let selection = SetDSelection<Int?>(nil)
    let harness = try SetDLiveHarness("ElementRowsMixed", size: size) {
      List(0..<40, id: \.self, selection: selection.binding) { index in
        Text(setDPadded(index, "a")).tag(index + 100)
        Text(setDPadded(index, "b"))
      }
    }
    defer { harness.shutdown() }
    try harness.clickText("b001")
    #expect(selection.value == 1)
    #expect(markedRows(harness) == ["b001"], "\(harness.frame)")
    try harness.clickText("a001")
    #expect(selection.value == 101)
    #expect(markedRows(harness) == ["a001"], "\(harness.frame)")
  }

  /// The labels of the rows that are drawn as selected.
  private func markedRows<Content: View>(_ harness: SetDLiveHarness<Content>) -> [String] {
    harness.frame.split(separator: "\n").compactMap { line in
      guard let marker = line.firstIndex(of: "▌") else { return nil }
      return String(line[marker...].dropFirst(2).prefix(4))
    }
  }

  // MARK: - State and scrolling

  @Test("each row of an element keeps its own state")
  func rowsKeepTheirOwnState() throws {
    let harness = try SetDLiveHarness("ElementRowsState", size: size) {
      List(0..<200, id: \.self) { index in
        RealizationCounterRow(index: index)
        RealizationCounterRow(index: index + 500)
      }
    }
    defer { harness.shutdown() }
    try harness.clickText("c001=0")
    try harness.clickText("c501=0")
    try harness.clickText("c501=1")
    let wheelCell = try #require(harness.cell(of: "c000"))
    // The first row of element 1 leaves the window and the second one stays.
    try harness.wheel(at: wheelCell, deltaY: 3)
    try #require(!harness.frame.contains("c001="))
    #expect(harness.frame.contains("c501=2"), "\(harness.frame)")
    try harness.clickText("c501=2")
    try harness.wheel(at: wheelCell, deltaY: 100)
    try #require(!harness.frame.contains("c501="))
    try harness.wheel(at: wheelCell, deltaY: -200)
    #expect(harness.frame.contains("c001=1"), "\(harness.frame)")
    #expect(harness.frame.contains("c501=3"), "\(harness.frame)")
  }

  @Test("a scroll command to an element reaches its first row")
  func scrollCommandReachesTheFirstRow() throws {
    let harness = try SetDLiveHarness("ElementRowsScrollTo", size: size) {
      ScrollViewReader { proxy in
        VStack(alignment: .leading, spacing: 0) {
          Button("jump") { _ = proxy.scrollTo(30, anchor: .top) }
          List(0..<100, id: \.self) { index in
            Text(setDPadded(index, "a"))
            Text(setDPadded(index, "b"))
          }
        }
      }
    }
    defer { harness.shutdown() }
    try harness.clickText("jump")
    #expect(harness.tokens(prefix: "a").first == "a030", "\(harness.frame)")
    #expect(harness.tokens(prefix: "b").first == "b030", "\(harness.frame)")
  }

  // MARK: - The diagnostic

  // SwiftUI also calls the row closure of each element to count these rows
  // (reference experiment 3). One view around the content ends that.
  @Test("a varying number of rows is reported for a collection, and for no stack")
  func varyingRowCountIsReported() throws {
    func issues<Content: View>(_ name: String, @ViewBuilder _ content: @escaping () -> Content)
      throws -> [RuntimeIssue]
    {
      let harness = try SetDLiveHarness(name, size: size, content: content)
      defer { harness.shutdown() }
      return harness.runLoop.reportedRuntimeIssues.issues.filter {
        $0.typedCode == .Collection.varyingRowCount
      }
    }
    let varying = try issues("VaryingList") {
      List(0..<300, id: \.self) { index in
        if index.isMultiple(of: 2) { Text(setDPadded(index, "r")) }
      }
    }
    #expect(varying.map(\.origin) == [.app])
    let contained = try issues("VaryingContained") {
      List(0..<300, id: \.self) { index in
        HStack { if index.isMultiple(of: 2) { Text(setDPadded(index, "r")) } }
      }
    }
    #expect(contained.isEmpty)
    let stack = try issues("VaryingStack") {
      ScrollView {
        LazyVStack {
          ForEach(0..<300, id: \.self) { index in
            if index.isMultiple(of: 2) { Text(setDPadded(index, "r")) }
          }
        }
      }
    }
    #expect(stack.isEmpty)
  }
}

private struct TallRow: View {
  let index: Int

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(setDPadded(index, "b"))
      if index.isMultiple(of: 3) { Text("more") }
    }
  }
}
