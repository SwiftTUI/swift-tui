import Testing

@_spi(Testing) @testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// A `List` with sections whose rows come from a `ForEach`: the list realizes
/// its rows on demand, and the headers, the footers and the breaks stand in
/// its line model.
///
/// A loop makes the same rows as a `ForEach`, and a list of loops resolves
/// them all. Several tests compare the two frame by frame.
@MainActor
@Suite(.serialized)
struct SectionedListTests {
  enum Style: CaseIterable, Sendable {
    case plain
    case insetGrouped
    case compact

    @MainActor var listStyle: AnyListStyle {
      switch self {
      case .plain: .plain
      case .insetGrouped: .insetGrouped
      case .compact: AnyListStyle(CompactListStyle())
      }
    }
  }

  enum RowHeights: CaseIterable, Sendable {
    /// Each row, header and footer is one cell tall.
    case equal
    /// Every fifth row has three cells, and headers and footers have two.
    case mixed
  }

  private let size = CellSize(width: 30, height: 12)

  // MARK: - The drawn lines

  @Test(
    "a windowed list draws what a list that resolved its rows draws",
    arguments: Style.allCases, RowHeights.allCases)
  func framesMatchTheResolvedList(style: Style, heights: RowHeights) throws {
    let windowedSelection = SetDSelection<Int?>(nil)
    let windowed = try SetDLiveHarness("SectionsWindowed\(style)\(heights)", size: size) {
      List(selection: windowedSelection.binding) {
        ForEach(0..<4, id: \.self) { section in
          Section {
            ForEach(rowIDs(of: section), id: \.self) { SectionRow(id: $0, heights: heights) }
          } header: {
            SectionChrome(text: "head\(section)", heights: heights)
          } footer: {
            SectionChrome(text: "foot\(section)", heights: heights)
          }
        }
      }
      .listStyle(style.listStyle)
    }
    defer { windowed.shutdown() }
    let resolvedSelection = SetDSelection<Int?>(nil)
    let resolved = try SetDLiveHarness("SectionsResolved\(style)\(heights)", size: size) {
      List(selection: resolvedSelection.binding) {
        for section in 0..<4 { ResolvedSection(section: section, heights: heights) }
      }
      .listStyle(style.listStyle)
    }
    defer { resolved.shutdown() }

    func compare(_ step: String) {
      #expect(
        windowed.frame == resolved.frame,
        "\(step)\nwindowed:\n\(windowed.frame)\nresolved:\n\(resolved.frame)")
      #expect(windowedSelection.value == resolvedSelection.value, "\(step)")
    }
    compare("first frame")
    let wheelCell = CellPoint(x: 8, y: 5)
    // The place of a row after rows that the window has not measured is an
    // estimate of one cell each, so the mixed heights take no jump into them.
    let jump = heights == .equal ? 30 : 100
    for deltaY in [1, 1, 2, 7, 1, jump, -3, 100, -1, -1, -12, -100] {
      try windowed.wheel(at: wheelCell, deltaY: deltaY)
      try resolved.wheel(at: wheelCell, deltaY: deltaY)
      compare("wheel \(deltaY)")
    }
    try windowed.clickText("r001")
    try resolved.clickText("r001")
    compare("click")
    for key in [
      Key.arrowDown, .arrowDown, .arrowDown, .pageDown, .arrowDown, .end, .pageUp, .home,
      .arrowDown,
    ] {
      try windowed.key(key)
      try resolved.key(key)
      compare("\(key)")
    }
  }

  @Test(
    "in a ScrollView the sections keep their boxes and their places",
    arguments: Style.allCases)
  func framesMatchInAScrollView(style: Style) throws {
    let windowed = try SetDLiveHarness("SectionsScrollWindowed\(style)", size: size) {
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          Text("above")
          List {
            ForEach(0..<4, id: \.self) { section in
              Section("head\(section)") {
                ForEach(rowIDs(of: section), id: \.self) { SectionRow(id: $0, heights: .equal) }
              }
            }
          }
          .listStyle(style.listStyle)
          .frame(height: 70)
          Text("below")
        }
      }
    }
    defer { windowed.shutdown() }
    let resolved = try SetDLiveHarness("SectionsScrollResolved\(style)", size: size) {
      ScrollView {
        VStack(alignment: .leading, spacing: 0) {
          Text("above")
          List {
            for section in 0..<4 { ResolvedTitledSection(section: section) }
          }
          .listStyle(style.listStyle)
          .frame(height: 70)
          Text("below")
        }
      }
    }
    defer { resolved.shutdown() }
    #expect(windowed.frame == resolved.frame, "\(windowed.frame)\n\(resolved.frame)")
    let wheelCell = CellPoint(x: 8, y: 5)
    for deltaY in [1, 4, 9, 3, 20, -6, 100, -100] {
      try windowed.wheel(at: wheelCell, deltaY: deltaY)
      try resolved.wheel(at: wheelCell, deltaY: deltaY)
      #expect(
        windowed.frame == resolved.frame, "wheel \(deltaY)\n\(windowed.frame)\n\(resolved.frame)")
    }
  }

  // MARK: - Realization

  @Test("a list with sections realizes a viewport of rows")
  func sectionsRealizeAViewport() throws {
    let shape = try observeRealization("sections-large") { log in
      List {
        Section("first") { ForEach(0..<5_000, id: \.self) { log.row("a\($0)") } }
        Section("second") { ForEach(5_000..<10_000, id: \.self) { log.row("b\($0)") } }
      }
    }
    #expect(shape.realization == .indexed)
    #expect(shape.rows == 10_000)
    #expect(shape.evaluated < 12)
    #expect(shape.appears < 12)
    #expect(shape.issues.isEmpty)
  }

  @Test("a header and a footer appear and disappear with the window")
  func chromeFollowsTheWindow() throws {
    let log = RealizationLog()
    let harness = try SetDLiveHarness("SectionsLifecycle", size: size) {
      List {
        Section {
          ForEach(0..<40, id: \.self) { Text(setDPadded($0, "r")) }
        } header: {
          log.row("header")
        } footer: {
          log.row("footer")
        }
      }
    }
    defer { harness.shutdown() }
    #expect(log.mounted == ["header"])
    let wheelCell = try #require(harness.cell(of: "r003"))
    try harness.wheel(at: wheelCell, deltaY: 20)
    #expect(log.mounted.isEmpty)
    try harness.wheel(at: wheelCell, deltaY: 100)
    #expect(log.mounted == ["footer"])
  }

  // MARK: - Content

  @Test("sections without rows and rows without a section keep their places")
  func emptySectionsAndLooseRows() throws {
    let harness = try SetDLiveHarness("SectionsEmpty", size: .init(width: 30, height: 20)) {
      List {
        ForEach(0..<2, id: \.self) { Text(setDPadded($0, "r")) }
        Section("empty") { ForEach(0..<0, id: \.self) { Text("\($0)") } }
        Section {
          ForEach(0..<0, id: \.self) { Text("\($0)") }
        } header: {
          EmptyView()
        }
        Section("last") { ForEach(10..<12, id: \.self) { Text(setDPadded($0, "r")) } }
      }
      .listStyle(CompactListStyle())
    }
    defer { harness.shutdown() }
    let shown = harness.lines.prefix(6).map { $0.filter { $0 != " " } }
    #expect(shown == ["r000", "r001", "empty", "last", "r010", "r011"])
  }

  @Test("a state in a header updates the header, and rows keep their state")
  func stateInAHeader() throws {
    let harness = try SetDLiveHarness("SectionsState", size: size) {
      List {
        Section {
          ForEach(0..<40, id: \.self) { RealizationCounterRow(index: $0) }
        } header: {
          RealizationCounterRow(index: 900)
        }
      }
    }
    defer { harness.shutdown() }
    try harness.clickText("c900=0")
    #expect(harness.frame.contains("c900=1"), "\(harness.frame)")
    try harness.clickText("c002=0")
    #expect(harness.frame.contains("c002=1"))
    let wheelCell = try #require(harness.cell(of: "c003"))
    try harness.wheel(at: wheelCell, deltaY: 25)
    try #require(!harness.frame.contains("c900="))
    try harness.wheel(at: wheelCell, deltaY: -100)
    #expect(harness.frame.contains("c900=1"))
    #expect(harness.frame.contains("c002=1"))
  }

  @Test("a hidden section separator takes no line")
  func hiddenSectionSeparatorTakesNoLine() throws {
    func gap(_ visibility: Visibility, padded: Bool = false) throws -> Int {
      let harness = try SetDLiveHarness(
        "SectionsSeparator\(visibility)", size: .init(width: 30, height: 20)
      ) {
        let second = Section {
          ForEach(2..<40, id: \.self) { Text(setDPadded($0, "r")) }
        } header: {
          Text("two")
        }
        List {
          Section {
            ForEach(0..<2, id: \.self) { Text(setDPadded($0, "r")) }
          } header: {
            Text("one")
          }
          if padded {
            second.padding(.leading, 1).listSectionSeparator(visibility)
          } else {
            second.listSectionSeparator(visibility)
          }
        }
        .listStyle(.plain)
      }
      defer { harness.shutdown() }
      let last = try #require(harness.cell(of: "r001"))
      let header = try #require(harness.cell(of: "two"))
      return header.y - last.y
    }
    #expect(try gap(.automatic) == 2)
    #expect(try gap(.hidden) == 1)
    #expect(try gap(.automatic, padded: true) == 2)
    #expect(try gap(.hidden, padded: true) == 1)
  }

  // MARK: - Finding rows

  @Test("a scroll command and a selection set in code reach a row of a later section")
  func rowsOfALaterSectionAreFound() throws {
    let selection = SetDSelection<Int?>(325)
    let harness = try SetDLiveHarness("SectionsReveal", size: size) {
      ScrollViewReader { proxy in
        VStack(alignment: .leading, spacing: 0) {
          Button("jump") { _ = proxy.scrollTo(130, anchor: .top) }
          List(selection: selection.binding) {
            ForEach(0..<4, id: \.self) { section in
              Section("head\(section)") {
                ForEach((section * 100)..<(section * 100 + 40), id: \.self) {
                  Text(setDPadded($0, "r"))
                }
              }
            }
          }
          .listStyle(CompactListStyle())
        }
      }
    }
    defer { harness.shutdown() }
    #expect(harness.frame.contains("r325"), "\(harness.frame)")
    try harness.clickText("jump")
    let button = try #require(harness.cell(of: "jump"))
    // The first line under the button is the upper overflow indicator.
    #expect(harness.cell(of: "r130")?.y == button.y + 2, "\(harness.frame)")
  }

  @Test("assistive technology reads the place of a row in its section")
  func rowsNameTheirPlaceInTheSection() throws {
    let nodes = DefaultRenderer().render(
      List {
        Section("First section") {
          Text("Zero")
          ForEach(0..<30, id: \.self) { Text(setDPadded($0, "r")) }
        }
        Section("Second section") { Text("Last") }
      }, proposal: .init(width: 40, height: 12)
    ).semanticSnapshot.accessibilityNodes
    let items = nodes.filter { $0.role == .custom("listitem") }
    #expect(items.count >= 4, "\(nodes.map { "\($0.role) \($0.label ?? "-")" })")
    #expect(
      items.prefix(3).map { $0.properties?.description } == [
        "First section, item 1 of 31", "First section, item 2 of 31",
        "First section, item 3 of 31",
      ])
    #expect(nodes.filter { $0.label == "First section" }.count == 1)
  }
}

private func rowIDs(of section: Int) -> Range<Int> {
  (section * 100)..<(section * 100 + 12)
}

private struct SectionRow: View {
  let id: Int
  let heights: SectionedListTests.RowHeights

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(setDPadded(id, "r"))
      if heights == .mixed, id.isMultiple(of: 5) {
        Text("second line")
        Text("third line")
      }
    }
    .tag(id)
  }
}

private struct SectionChrome: View {
  let text: String
  let heights: SectionedListTests.RowHeights

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(text)
      if heights == .mixed { Text("more \(text)") }
    }
  }
}

/// A section whose rows are in a loop, so that they resolve with the list.
private struct ResolvedSection: View {
  let section: Int
  let heights: SectionedListTests.RowHeights

  var body: some View {
    Section {
      for id in rowIDs(of: section) { SectionRow(id: id, heights: heights) }
    } header: {
      SectionChrome(text: "head\(section)", heights: heights)
    } footer: {
      SectionChrome(text: "foot\(section)", heights: heights)
    }
  }
}

private struct ResolvedTitledSection: View {
  let section: Int

  var body: some View {
    Section("head\(section)") {
      for id in rowIDs(of: section) { SectionRow(id: id, heights: .equal) }
    }
  }
}

private struct CompactListStyle: ListStyle, Equatable {
  @MainActor
  func resolveStyle(for configuration: ListStyleConfiguration) -> ResolvedListStyle {
    ResolvedListStyle(
      contentInsets: .zero, showsRowSeparators: false, showsSectionSeparators: false)
  }
}
