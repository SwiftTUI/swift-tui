import Testing

@_spi(Testing) @testable import SwiftTUICore
@_spi(Runners) @testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// Stage 0 of "Lists and lazy stacks: what matching SwiftUI entails" (org plan
/// 2026-12-08-001, item V13), for `Table`. The `List` suite is
/// `ListRealizationCharacterizationTests`.
///
/// Each test pins what `Table` does TODAY with one content shape. Every shape
/// runs in a 30 x 10 terminal, where the rounded table style draws three rows
/// below its header. The stage numbers are listed in
/// `ListRealizationCharacterizationSupport.swift`.
///
/// A row of the data spelling is `Table(data, columns:) { cells }`: its
/// closure yields the cells of one row, so an element cannot yield two rows
/// there. The rows-per-element shapes below exist in the builder spelling only.
///
/// Tests that exist already and pin a part of this: the direct-data tests in
/// `NodeHostedCollectionRowsTests` (windowed realization bounds) and T-23 in
/// `HostedCollectionHintWindowingTests`. No test pins `eagerLargeCollection`
/// for `Table`.
@MainActor
@Suite(.serialized)
struct TableRealizationCharacterizationTests {
  private let columns = [TableColumn("Name")]

  // MARK: - The data initializer

  // (a) `Table(data, columns:) { cells }` is windowed: one pass evaluates four
  //     row closures for three drawn rows, three rows appear, and the count of
  //     the data set changes neither number. No issue is reported at 300 rows.
  // (b) No stage changes this. It is the behaviour that stages 2 and 3 move
  //     the builder shapes to.
  @Test("Table(data) { cells } is windowed", arguments: [40, 300])
  func dataInitializerIsWindowed(count: Int) throws {
    let items = realizationItems(count)
    let shape = try observeRealization("table-data-\(count)") { log in
      Table(items, columns: columns) { item in log.row(item.label) }
    }
    #expect(
      shape
        == RealizationShape(
          realization: .indexed, rows: count, evaluated: 4, appears: 3, issues: []))
  }

  // MARK: - One ForEach (stage 2)

  // (a) `Table { ForEach(data) { TableRow } }` is eager: every row closure
  //     runs and every row appears on the first frame. The table reports
  //     `collection.eagerLargeCollection` from 256 rows, and not at 255.
  // (b) Stage 2 makes this shape windowed. Stage 6 retires the issue code.
  @Test("Table { ForEach(data) { TableRow } } is eager and warns from 256 rows")
  func forEachOverDataIsEager() throws {
    for (count, issues) in [
      (40, []), (255, []), (256, ["collection.eagerLargeCollection"]),
    ] as [(Int, [String])] {
      let items = realizationItems(count)
      let shape = try observeRealization("table-foreach-\(count)") { log in
        Table(columns: columns) {
          ForEach(items) { item in TableRow { log.row(item.label) } }
        }
      }
      #expect(
        shape
          == RealizationShape(
            realization: .eager, rows: count, evaluated: count, appears: count, issues: issues))
    }
  }

  // (a) `Table { ForEach(0..<n) { TableRow } }` is eager.
  // (b) Stage 2 makes this shape windowed. Stage 6 retires the issue code.
  @Test("Table { ForEach(0..<n) { TableRow } } is eager")
  func forEachOverRangeIsEager() throws {
    for (count, issues) in [(40, []), (300, ["collection.eagerLargeCollection"])]
      as [(Int, [String])]
    {
      let shape = try observeRealization("table-range-\(count)") { log in
        Table(columns: columns) {
          ForEach(0..<count) { index in TableRow { log.row(setDPadded(index, "r")) } }
        }
      }
      #expect(
        shape
          == RealizationShape(
            realization: .eager, rows: count, evaluated: count, appears: count, issues: issues))
    }
  }

  // (a) `Table { Group { ForEach(data) { TableRow } } }` is eager.
  // (b) Stage 2 makes this shape windowed. Stage 6 retires the issue code.
  @Test("Table { Group { ForEach(data) { TableRow } } } is eager")
  func groupAroundForEachIsEager() throws {
    for (count, issues) in [(40, []), (300, ["collection.eagerLargeCollection"])]
      as [(Int, [String])]
    {
      let items = realizationItems(count)
      let shape = try observeRealization("table-group-\(count)") { log in
        Table(columns: columns) {
          Group { ForEach(items) { item in TableRow { log.row(item.label) } } }
        }
      }
      #expect(
        shape
          == RealizationShape(
            realization: .eager, rows: count, evaluated: count, appears: count, issues: issues))
    }
  }

  // MARK: - Several sources (stage 3)

  // (a) A `ForEach` between two static rows is eager: 42 rows.
  // (b) Stage 3 makes this shape windowed through the compositional source.
  @Test("Table { TableRow; ForEach(data) { TableRow }; TableRow } is eager")
  func forEachBesideStaticRowsIsEager() throws {
    let items = realizationItems(40)
    let shape = try observeRealization("table-static-beside") { log in
      Table(columns: columns) {
        TableRow { log.row("head") }
        ForEach(items) { item in TableRow { log.row(item.label) } }
        TableRow { log.row("tail") }
      }
    }
    #expect(
      shape
        == RealizationShape(realization: .eager, rows: 42, evaluated: 42, appears: 42, issues: []))
  }

  // (a) Two `ForEach` in one table are eager: 80 rows.
  // (b) Stage 3 makes this shape windowed through the compositional source.
  @Test("Table { ForEach(a) { TableRow }; ForEach(b) { TableRow } } is eager")
  func twoForEachAreEager() throws {
    let first = realizationItems(40)
    let second = realizationItems(40, startingAt: 500)
    let shape = try observeRealization("table-two-foreach") { log in
      Table(columns: columns) {
        ForEach(first) { item in TableRow { log.row(item.label) } }
        ForEach(second) { item in TableRow { log.row(item.label) } }
      }
    }
    #expect(
      shape
        == RealizationShape(realization: .eager, rows: 80, evaluated: 80, appears: 80, issues: []))
  }

  // (a) A `ForEach` after a sibling `if` is eager. A true `if` adds one row
  //     and a false `if` adds none.
  // (b) Stage 3 makes this shape windowed through the compositional source.
  @Test(
    "Table { if c { TableRow }; ForEach(data) { TableRow } } is eager", arguments: [true, false])
  func forEachBesideAnIfIsEager(condition: Bool) throws {
    let items = realizationItems(40)
    let shape = try observeRealization("table-if-\(condition)") { log in
      Table(columns: columns) {
        if condition { TableRow { log.row("cond") } }
        ForEach(items) { item in TableRow { log.row(item.label) } }
      }
    }
    let rows = condition ? 41 : 40
    #expect(
      shape
        == RealizationShape(
          realization: .eager, rows: rows, evaluated: rows, appears: rows, issues: []))
  }

  // MARK: - Sections (stage 4)

  // (a) `Table { Section { ForEach } header: {} footer: {} }` is eager and
  //     reports the 40 rows only. The header and the footer are resolved, so
  //     their content is evaluated and appears, but the table draws neither.
  //     `List` draws both (see the `List` suite).
  // (b) Stage 4 (section chrome in the windowed line model).
  @Test("Table { Section { ForEach(data) { TableRow } } header: {} footer: {} } is eager")
  func sectionAroundForEachIsEager() throws {
    let items = realizationItems(40)
    let shape = try observeRealization("table-section") { log in
      Table(columns: columns) {
        Section {
          ForEach(items) { item in TableRow { log.row(item.label) } }
        } header: {
          log.row("header")
        } footer: {
          log.row("footer")
        }
      }
    }
    #expect(
      shape
        == RealizationShape(realization: .eager, rows: 40, evaluated: 42, appears: 42, issues: []))

    let harness = try SetDLiveHarness(
      "RealizationTableSectionFrame", size: .init(width: 30, height: 10)
    ) {
      Table(columns: columns) {
        Section {
          ForEach(items) { item in TableRow { Text(item.label) } }
        } header: {
          Text("header")
        } footer: {
          Text("footer")
        }
      }
    }
    defer { harness.shutdown() }
    #expect(!harness.frame.contains("header"))
    #expect(harness.tokens(prefix: "r") == ["r000", "r001", "r002"])
    let wheelCell = try #require(harness.cell(of: "r001"))
    try harness.wheel(at: wheelCell, deltaY: 100)
    #expect(harness.tokens(prefix: "r").last == "r039")
    #expect(!harness.frame.contains("footer"))
  }

  // MARK: - Rows for each element (stage 5)

  // (a) A nested `ForEach` is eager: 8 groups of 5 elements make 40 rows.
  // (b) Stage 3 gives the table a source for this shape. Stage 5 sets how
  //     many rows an element of the outer `ForEach` makes.
  @Test("Table { ForEach(groups) { ForEach(group.items) { TableRow } } } is eager")
  func nestedForEachIsEager() throws {
    let groups = (0..<8).map { group in
      RealizationGroup(id: group, items: realizationItems(5, startingAt: group * 10))
    }
    let shape = try observeRealization("table-nested") { log in
      Table(columns: columns) {
        ForEach(groups) { group in
          ForEach(group.items) { item in TableRow { log.row(item.label) } }
        }
      }
    }
    #expect(
      shape
        == RealizationShape(realization: .eager, rows: 40, evaluated: 40, appears: 40, issues: []))
  }

  // (a) An element that yields two `TableRow` makes two rows: 40 elements make
  //     80 rows. The 256-row threshold counts rows, not elements.
  // (b) Stage 5 (the rows-per-element rule). Stage 6 retires the issue code.
  @Test("Table { ForEach(data) { TableRow; TableRow } } makes two rows for each element")
  func elementWithTwoRowsMakesTwoRows() throws {
    for (count, issues) in [
      (40, []), (127, []), (128, ["collection.eagerLargeCollection"]),
    ] as [(Int, [String])] {
      let items = realizationItems(count)
      let shape = try observeRealization("table-two-rows-\(count)") { log in
        Table(columns: columns) {
          ForEach(items) { item in
            TableRow { log.row(item.label) }
            TableRow { Text("b\(item.id)") }
          }
        }
      }
      #expect(
        shape
          == RealizationShape(
            realization: .eager, rows: count * 2, evaluated: count, appears: count,
            issues: issues))
    }
  }

  // (a) An element makes as many rows as it yields: even elements yield two
  //     `TableRow` and odd elements one, which makes 60 rows.
  // (b) Stage 5: a varying number of views takes the eager fallback with a
  //     diagnostic. No diagnostic is reported today.
  @Test("Table { ForEach(data) { TableRow; if c { TableRow } } } makes one row for each TableRow")
  func elementWithVaryingRowsMakesOneRowForEachTableRow() throws {
    let items = realizationItems(40)
    let shape = try observeRealization("table-varying") { log in
      Table(columns: columns) {
        ForEach(items) { item in
          TableRow { log.row(item.label) }
          if item.id.isMultiple(of: 2) { TableRow { Text("e\(item.id)") } }
        }
      }
    }
    #expect(
      shape
        == RealizationShape(realization: .eager, rows: 60, evaluated: 40, appears: 40, issues: []))
  }

  // MARK: - Shapes that no stage moves

  // (a) A `ForEach` that carries a modifier is eager, and warns from 256 rows.
  // (b) No stage makes this shape windowed: `ModifiedContent` is not a source.
  //     Stage 6 retires the issue code.
  @Test("Table { ForEach(data) { TableRow }.modifier } is eager")
  func forEachWithAModifierIsEager() throws {
    for (count, issues) in [(40, []), (300, ["collection.eagerLargeCollection"])]
      as [(Int, [String])]
    {
      let items = realizationItems(count)
      let shape = try observeRealization("table-modified-\(count)") { log in
        Table(columns: columns) {
          ForEach(items) { item in TableRow { log.row(item.label) } }
            .foregroundStyle(Color.red)
        }
      }
      #expect(
        shape
          == RealizationShape(
            realization: .eager, rows: count, evaluated: count, appears: count, issues: issues))
    }
  }
}
