import Testing

@_spi(Testing) @testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// A `List` or a `Table` whose rows come from several places: more than one
/// `ForEach`, single rows beside them, an outline, or a view that holds any of
/// these. `ListRealizationCharacterizationTests` counts the rows that such a
/// collection realizes. These tests cover what the rows do.
@MainActor
@Suite(.serialized)
struct SeveralRowSourcesTests {
  private final class Model {
    var showsFirst = false
  }

  private let size = CellSize(width: 30, height: 12)

  // MARK: - The drawn rows

  // A loop makes the same rows as a `ForEach`, and the list resolves them all.
  @Test("rows on demand are drawn as rows that resolved with the list", arguments: [0, 5, 100])
  func framesMatchTheResolvedList(deltaY: Int) throws {
    let onDemand = try SetDLiveHarness("SourcesOnDemand\(deltaY)", size: size) {
      List {
        Text("head")
        ForEach(0..<20, id: \.self) { Text(setDPadded($0, "r")) }
        Text("half")
        ForEach(20..<40, id: \.self) { Text(setDPadded($0, "r")) }
        Text("tail")
      }
    }
    defer { onDemand.shutdown() }
    let resolved = try SetDLiveHarness("SourcesResolved\(deltaY)", size: size) {
      List {
        Text("head")
        for index in 0..<20 { Text(setDPadded(index, "r")) }
        Text("half")
        for index in 20..<40 { Text(setDPadded(index, "r")) }
        Text("tail")
      }
    }
    defer { resolved.shutdown() }
    let wheelCell = try #require(onDemand.cell(of: "r001"))
    try onDemand.wheel(at: wheelCell, deltaY: deltaY)
    try resolved.wheel(at: wheelCell, deltaY: deltaY)
    #expect(onDemand.frame == resolved.frame)
    #expect(onDemand.frame.contains(deltaY == 100 ? "tail" : "r006"), "\(onDemand.frame)")
  }

  // MARK: - Selection

  @Test("a change of value highlights both rows and a move within it highlights one")
  func keyboardHighlightOfSharedValue() throws {
    let selection = SetDSelection<Int?>(nil)
    let harness = try SetDLiveHarness("SharedValue", size: size) {
      List(0..<4, id: \.self, selection: selection.binding) { index in
        Text("a\(index)")
        Text("b\(index)")
      }
    }
    defer { harness.shutdown() }
    func highlighted() -> [String] {
      ["a0", "b0", "a1", "b1"].filter { harness.frame.contains("▌ " + $0) }
    }
    try harness.clickText("a0")
    #expect(selection.value == 0)
    #expect(highlighted() == ["a0", "b0"], "\(harness.frame)")
    try harness.key(.arrowDown)
    #expect(selection.value == 0)
    #expect(highlighted() == ["b0"], "\(harness.frame)")
    try harness.key(.arrowDown)
    #expect(selection.value == 1)
    #expect(highlighted() == ["a1", "b1"], "\(harness.frame)")
    try harness.key(.arrowDown)
    #expect(highlighted() == ["b1"], "\(harness.frame)")
    try harness.key(.arrowUp)
    #expect(highlighted() == ["a1"], "\(harness.frame)")
    try harness.clickText("b0")
    #expect(selection.value == 0)
    #expect(highlighted() == ["a0", "b0"], "\(harness.frame)")
  }

  @Test("the arrow keys move from source to source and pass a row with no value")
  func arrowKeysMoveAcrossSources() throws {
    let selection = SetDSelection<Int?>(nil)
    let harness = try SetDLiveHarness("SourcesKeys", size: size) {
      List(selection: selection.binding) {
        Text("head").tag(-1)
        ForEach(0..<3, id: \.self) { Text(setDPadded($0, "r")) }
        Text("half")
        ForEach(10..<40, id: \.self) { Text(setDPadded($0, "r")) }
      }
    }
    defer { harness.shutdown() }
    try harness.clickText("r001")
    var values = [selection.value]
    for key in [Key.arrowDown, .arrowDown, .arrowUp, .arrowUp, .arrowUp, .arrowUp] {
      try harness.key(key)
      values.append(selection.value)
    }
    #expect(values == [1, 2, 10, 2, 1, 0, -1])
  }

  @Test("a table selects a row of each source")
  func tableSelectsARowOfEachSource() throws {
    let selection = SetDSelection<Int?>(nil)
    let harness = try SetDLiveHarness("SourcesTable", size: .init(width: 30, height: 20)) {
      Table(selection: selection.binding, columns: [TableColumn("Name", width: 12)]) {
        TableRow { Text("head") }.tag(-1)
        ForEach(0..<2, id: \.self) { index in TableRow { Text(setDPadded(index, "r")) } }
        ForEach(10..<40, id: \.self) { index in TableRow { Text(setDPadded(index, "r")) } }
      }
    }
    defer { harness.shutdown() }
    try harness.clickText("head")
    var values = [selection.value]
    for _ in 0..<3 {
      try harness.key(.arrowDown)
      values.append(selection.value)
    }
    #expect(values == [-1, 0, 1, 10])
  }

  @Test("a selection set in code names a row of the second source")
  func selectionSetInCodeNamesARowOfTheSecondSource() throws {
    let selection = SetDSelection<Int?>(125)
    let harness = try SetDLiveHarness("SourcesSetInCode", size: size) {
      List(selection: selection.binding) {
        ForEach(0..<30, id: \.self) { Text(setDPadded($0, "r")) }
        ForEach(100..<130, id: \.self) { Text(setDPadded($0, "r")) }
      }
    }
    defer { harness.shutdown() }
    #expect(harness.frame.contains("r125"), "\(harness.frame)")
    try harness.key(.tab)
    try harness.key(.arrowDown)
    #expect(selection.value == 126)
  }

  // The list has to resolve these elements to count their rows. Each row still
  // has the ID of its element as its value.
  @Test("each row of an element with a varying number of rows selects the element")
  func rowsOfAVaryingElementSelectTheElement() throws {
    let selection = SetDSelection<Int?>(nil)
    let harness = try SetDLiveHarness("SourcesVarying", size: size) {
      List(selection: selection.binding) {
        ForEach(0..<30, id: \.self) { index in
          Text(setDPadded(index, "r"))
          if index.isMultiple(of: 2) { Text(setDPadded(index, "e")) }
        }
      }
    }
    defer { harness.shutdown() }
    try harness.clickText("r003")
    #expect(selection.value == 3)
    try harness.clickText("e002")
    #expect(selection.value == 2)
    #expect(harness.runLoop.reportedRuntimeIssues.isEmpty)
  }

  // MARK: - Modifiers on a ForEach

  @Test("a modifier on a ForEach reaches each of its rows and no other row")
  func modifierOnAForEachReachesItsRows() throws {
    let selection = SetDSelection<Int?>(nil)
    let harness = try SetDLiveHarness("SourcesModified", size: size) {
      List(selection: selection.binding) {
        ForEach(0..<2, id: \.self) { Text(setDPadded($0, "r")) }
        ForEach(10..<12, id: \.self) { Text(setDPadded($0, "r")) }
          .padding(.leading, 3)
        ForEach(20..<40, id: \.self) { Text(setDPadded($0, "r")) }
          .disabled(true)
      }
    }
    defer { harness.shutdown() }
    let plain = try #require(harness.cell(of: "r001")).x
    #expect(harness.cell(of: "r010")?.x == plain + 3)
    #expect(harness.cell(of: "r011")?.x == plain + 3)
    #expect(harness.cell(of: "r020")?.x == plain)
    try harness.clickText("r011")
    #expect(selection.value == 11)
    try harness.clickText("r021")
    #expect(selection.value == 11)
  }

  @Test("onAppear on a ForEach or a Group runs once, and on a row as the row appears")
  func onAppearOfAStructureRunsOnce() throws {
    var forEachAppears = 0
    var groupAppears = 0
    let log = RealizationLog()
    let harness = try SetDLiveHarness("SourcesOnAppear", size: size) {
      List {
        ForEach(0..<20, id: \.self) { log.row(setDPadded($0, "r")) }
          .onAppear { forEachAppears += 1 }
        Group {
          log.row("half")
          ForEach(20..<40, id: \.self) { log.row(setDPadded($0, "r")) }
        }
        .onAppear { groupAppears += 1 }
      }
    }
    defer { harness.shutdown() }
    #expect(forEachAppears == 1)
    #expect(groupAppears == 1)
    #expect(!log.mounted.contains("half"))
    let wheelCell = try #require(harness.cell(of: "r001"))
    try harness.wheel(at: wheelCell, deltaY: 15)
    #expect(log.mounted.contains("half"))
    #expect(!log.mounted.contains("r000"))
    try harness.wheel(at: wheelCell, deltaY: 100)
    #expect(!log.mounted.contains("half"))
    #expect(forEachAppears == 1)
    #expect(groupAppears == 1)
  }

  // A view that arranges one view takes the node of that view. The node is a
  // row, so the list and not the view says when it appears.
  @Test("a row that is the only view of a Group or an if appears once, with the window")
  func onlyViewOfAStructureAppearsOnce() throws {
    let log = RealizationLog()
    let harness = try SetDLiveHarness("SourcesOnlyView", size: size) {
      List {
        Group { log.row("top") }
        ForEach(0..<20, id: \.self) { log.row(setDPadded($0, "r")) }
        if log.evaluations.count >= 0 { log.row("half") }
        ForEach(20..<40, id: \.self) { index in
          if index.isMultiple(of: 2) { log.row(setDPadded(index, "r")) }
        }
      }
    }
    defer { harness.shutdown() }
    func count(_ label: String) -> Int { log.appears.count { $0 == label } }
    #expect(count("top") == 1)
    #expect(count("half") == 0)
    #expect(count("r030") == 0)
    let wheelCell = try #require(harness.cell(of: "r001"))
    try harness.wheel(at: wheelCell, deltaY: 100)
    #expect(count("top") == 1)
    #expect(count("r038") == 1)
    #expect(!log.mounted.contains("top"))
    try harness.wheel(at: wheelCell, deltaY: -10)
    #expect(count("half") == 1)
    #expect(log.mounted.contains("half"))
  }

  // MARK: - State

  // The rows belong to a view that has its own state, and the list is not in
  // that view's body.
  @Test("a view that makes rows updates the list when its state changes")
  func stateOfARowMakingViewUpdatesTheList() throws {
    let harness = try SetDLiveHarness("SourcesGrowing", size: size) {
      List {
        GrowingRows()
        Text("tail")
      }
    }
    defer { harness.shutdown() }
    #expect(harness.tokens(prefix: "c") == ["c000", "c001"])
    try harness.clickText("grow")
    #expect(harness.tokens(prefix: "c") == ["c000", "c001", "c002"])
    #expect(harness.frame.contains("tail"))
    try harness.clickText("c001=0")
    #expect(harness.frame.contains("c001=1"))
    try harness.clickText("grow")
    #expect(harness.tokens(prefix: "c") == ["c000", "c001", "c002", "c003"])
    #expect(harness.frame.contains("c001=1"))
  }

  @Test("rows keep their state when a row appears before them and when they scroll out")
  func rowsKeepTheirState() throws {
    let model = Model()
    let harness = try SetDLiveHarness("SourcesState", size: size) {
      List {
        if model.showsFirst { Text("first") }
        RealizationCounterRow(index: 900)
        ForEach(0..<3, id: \.self) { RealizationCounterRow(index: $0) }
        ForEach(10..<60, id: \.self) { RealizationCounterRow(index: $0) }
      }
    }
    defer { harness.shutdown() }
    for row in ["c900=0", "c001=0", "c010=0"] { try harness.clickText(row) }
    model.showsFirst = true
    try harness.renderRoot()
    try #require(harness.frame.contains("first"))
    for row in ["c900=1", "c001=1", "c010=1"] { #expect(harness.frame.contains(row)) }
    let wheelCell = try #require(harness.cell(of: "c001"))
    try harness.wheel(at: wheelCell, deltaY: 40)
    try #require(!harness.frame.contains("c010="))
    try harness.wheel(at: wheelCell, deltaY: -40)
    for row in ["c900=1", "c001=1", "c010=1"] { #expect(harness.frame.contains(row)) }
  }

  @Test("an outline beside other rows opens and closes")
  func outlineBesideOtherRowsOpensAndCloses() throws {
    let harness = try SetDLiveHarness("SourcesOutline", size: size) {
      List {
        Text("head")
        OutlineGroup(
          [OutlineNode(id: 0, children: [OutlineNode(id: 1), OutlineNode(id: 2)])],
          id: \.id, children: \.children
        ) { Text(setDPadded($0.id, "r")) }
        Text("tail")
      }
    }
    defer { harness.shutdown() }
    #expect(harness.tokens(prefix: "r") == ["r000", "r001", "r002"])
    let openTail = try #require(harness.cell(of: "tail")).y
    try harness.clickText("▾")
    #expect(harness.tokens(prefix: "r") == ["r000"])
    #expect(harness.cell(of: "tail")?.y == openTail - 2)
    try harness.clickText("▸")
    #expect(harness.tokens(prefix: "r") == ["r000", "r001", "r002"])
    #expect(harness.cell(of: "tail")?.y == openTail)
  }

  private struct PadRows: ViewModifier {
    func body(content: Content) -> some View { content.padding(.leading, 2) }
  }

  private struct FrameRows: ViewModifier {
    func body(content: Content) -> some View { content.frame(height: 2) }
  }

  @Test("modifying the ForEach keeps its rows windowed")
  func modifiedRowsStayWindowed() {
    let count = 300
    var evaluated: Set<Int> = []
    @discardableResult
    func check<V: View>(_ name: String, _ view: V) -> [String] {
      evaluated.removeAll()
      let result = DefaultRenderer().render(
        view, context: .init(identity: testIdentity("ModifiedRows")),
        proposal: .init(width: 32, height: 10))
      let lines = result.rasterSurface.lines
      print("ModifiedRows \(name) evaluated=\(evaluated.count)")
      #expect(lines.joined().contains("r000"), "\(name) \(lines)")
      #expect(!evaluated.isEmpty && evaluated.count < 50, "\(name) \(evaluated.count)")
      #expect(result.diagnostics.runtime.issues.isEmpty, "\(name)")
      return lines
    }
    func checkStacksAndList<V: View>(_ name: String, _ rows: V) -> [[String]] {
      [
        check("list \(name)", List { rows }),
        check("vertical \(name)", ScrollView { LazyVStack { rows } }),
        check("horizontal \(name)", ScrollView(.horizontal) { LazyHStack { rows } }),
      ]
    }
    let rows = ForEach(0..<count) { index in
      let _ = evaluated.insert(index)
      Text(setDPadded(index, "r"))
    }
    let plain = checkStacksAndList("plain", rows)
    let section = Section("Header") { rows }
    let paddedSection = check("padded section", List { section.padding(.leading, 2) })
    #expect(paddedSection.joined().contains("Header"))
    let identified = checkStacksAndList("id", rows.id("group"))
    let transitioned = checkStacksAndList("transition", rows.transition(.opacity))
    let customPadding = checkStacksAndList("custom padding", rows.modifier(PadRows()))
    let customFrame = checkStacksAndList("custom frame", rows.modifier(FrameRows()))
    let padding = checkStacksAndList("padding", rows.padding(.leading, 2))
    let frame = checkStacksAndList("frame", rows.frame(height: 2))
    #expect(identified == plain)
    #expect(transitioned == plain)
    #expect(customPadding == padding)
    #expect(customFrame == frame)
    #expect(padding != plain)
    #expect(frame != plain)
    let tableRows = ForEach(0..<count) { index in
      let _ = evaluated.insert(index)
      TableRow { Text(setDPadded(index, "r")) }
    }
    let columns = [TableColumn("Name")]
    check("table plain", Table(columns: columns) { tableRows })
    check("table id", Table(columns: columns) { tableRows.id("group") })
    check("table transition", Table(columns: columns) { tableRows.transition(.opacity) })
    check("table custom padding", Table(columns: columns) { tableRows.modifier(PadRows()) })
    check("table custom frame", Table(columns: columns) { tableRows.modifier(FrameRows()) })
  }

  // MARK: - Diagnostics

  @Test("each source reports its duplicate IDs")
  func eachSourceReportsItsDuplicates() {
    let rendered = DefaultRenderer().render(
      List {
        ForEach([1, 1, 2], id: \.self) { Text("a\($0)") }
        ForEach([3, 4, 4], id: \.self) { Text("b\($0)") }
      },
      context: .init(identity: testIdentity("SourcesDuplicates")),
      proposal: .init(width: .finite(20), height: .finite(10)))
    let issues = rendered.diagnostics.runtime.issues.filter {
      $0.code == "identity.duplicateEntity"
    }
    #expect(issues.count == 2, "\(issues)")
  }
}

/// A button and a growing number of counters, as the rows of a collection.
private struct GrowingRows: View {
  @State private var count = 2

  var body: some View {
    Button("grow") { count += 1 }
    ForEach(0..<count, id: \.self) { RealizationCounterRow(index: $0) }
  }
}

private struct OutlineNode: Identifiable, Hashable, Sendable {
  var id: Int
  var children: [OutlineNode]?
}
