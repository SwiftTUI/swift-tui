import Testing

@_spi(Testing) @testable import SwiftTUICore
@testable import SwiftTUIRuntime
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
  // (b) No stage changes this.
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

  // MARK: - One ForEach

  // A table whose content is one `ForEach` is windowed, like the data
  // spelling, over identified data, over a range and in a `Group`.
  @Test("Table { ForEach(data) { TableRow } } is windowed", arguments: [40, 300])
  func forEachOverDataIsWindowed(count: Int) throws {
    let items = realizationItems(count)
    let overData = try observeRealization("table-foreach-\(count)") { log in
      Table(columns: columns) {
        ForEach(items) { item in TableRow { log.row(item.label) } }
      }
    }
    #expect(overData == windowed(rows: count))
    let overRange = try observeRealization("table-range-\(count)") { log in
      Table(columns: columns) {
        ForEach(0..<count) { index in TableRow { log.row(setDPadded(index, "r")) } }
      }
    }
    #expect(overRange == windowed(rows: count))
    let group = try observeRealization("table-group-\(count)") { log in
      Table(columns: columns) {
        Group { ForEach(items) { item in TableRow { log.row(item.label) } } }
      }
    }
    #expect(group == windowed(rows: count))
  }

  // MARK: - Rows beside a ForEach

  // A row beside the `ForEach` resolves with the content of the table, so its
  // closure runs for each pass, and appears when the window reaches it.
  @Test("Table { TableRow; ForEach(data) { TableRow }; TableRow } is windowed")
  func forEachBesideStaticRowsIsWindowed() throws {
    let items = realizationItems(40)
    let shape = try observeRealization("table-static-beside") { log in
      Table(columns: columns) {
        TableRow { log.row("head") }
        ForEach(items) { item in TableRow { log.row(item.label) } }
        TableRow { log.row("tail") }
      }
    }
    #expect(shape == windowed(rows: 42, evaluated: 5))
  }

  @Test("Table { ForEach(a) { TableRow }; ForEach(b) { TableRow } } is windowed")
  func twoForEachAreWindowed() throws {
    let first = realizationItems(40)
    let second = realizationItems(40, startingAt: 500)
    let shape = try observeRealization("table-two-foreach") { log in
      Table(columns: columns) {
        ForEach(first) { item in TableRow { log.row(item.label) } }
        ForEach(second) { item in TableRow { log.row(item.label) } }
      }
    }
    #expect(shape == windowed(rows: 80))
  }

  // A true `if` adds one row and a false `if` adds none.
  @Test(
    "Table { if c { TableRow }; ForEach(data) { TableRow } } is windowed",
    arguments: [true, false])
  func forEachBesideAnIfIsWindowed(condition: Bool) throws {
    let items = realizationItems(40)
    let shape = try observeRealization("table-if-\(condition)") { log in
      Table(columns: columns) {
        if condition { TableRow { log.row("cond") } }
        ForEach(items) { item in TableRow { log.row(item.label) } }
      }
    }
    #expect(shape == windowed(rows: condition ? 41 : 40))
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

  // The elements of the outer `ForEach` resolve, and each gives the table one
  // source of rows: 8 groups of 5 elements make 40 rows.
  @Test("Table { ForEach(groups) { ForEach(group.items) { TableRow } } } is windowed")
  func nestedForEachIsWindowed() throws {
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
    #expect(shape == windowed(rows: 40))
  }

  // (a) An element that yields two `TableRow` makes two rows: 40 elements make
  //     80 rows. The 256-row threshold counts rows, not elements. Each element
  //     is evaluated, and two of them appear in the three drawn rows.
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
            realization: .indexed, rows: count * 2, evaluated: count, appears: 2,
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
        == RealizationShape(realization: .indexed, rows: 60, evaluated: 40, appears: 2, issues: []))
  }

  // MARK: - Modifiers

  // A modifier on the `ForEach` goes to each row, so the table stays windowed.
  @Test("Table { ForEach(data) { TableRow }.modifier } is windowed", arguments: [40, 300])
  func forEachWithAModifierIsWindowed(count: Int) throws {
    let items = realizationItems(count)
    let shape = try observeRealization("table-modified-\(count)") { log in
      Table(columns: columns) {
        ForEach(items) { item in TableRow { log.row(item.label) } }
          .foregroundStyle(Color.red)
      }
    }
    #expect(shape == windowed(rows: count))
  }

  /// The windowed shape of a table of one-line rows: one pass evaluates four
  /// row closures for the three drawn rows, and those three appear.
  private func windowed(rows: Int, evaluated: Int = 4) -> RealizationShape {
    RealizationShape(
      realization: .indexed, rows: rows, evaluated: evaluated, appears: 3, issues: [])
  }
}
