import Testing

@_spi(Testing) @testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// Stage 0 of "Lists and lazy stacks: what matching SwiftUI entails" (org plan
/// 2026-12-08-001, item V13).
///
/// Each test pins what `List` does TODAY with one content shape, so that a
/// later stage changes a test on purpose. The stage numbers are listed in
/// `ListRealizationCharacterizationSupport.swift`.
///
/// Every shape runs in a 30 x 10 terminal. The rounded list style draws six
/// rows there. `observeRealization` reports the realization path, the rows the
/// list reports, the row closures that one render pass evaluates, the
/// `onAppear` calls after the first live frame, and the runtime issues.
///
/// Tests that exist already and pin a part of this:
///
/// - T-45 in `CollectionBookkeepingTests`: a range `ForEach` reports the issue
///   at 300 rows and not at 100, and the data spelling does not report it.
/// - C-09 in `CollectionScrollCharacterizationTests`: a range `ForEach` of
///   2000 rows resolves with an indexed source.
/// - "direct-data List realizes only a viewport-bounded row band" in
///   `NodeHostedCollectionRowsTests`.
///
/// They do not pin the `onAppear` calls, the other shapes below, the row
/// counts, or the exact threshold.
@MainActor
@Suite(.serialized)
struct ListRealizationCharacterizationTests {
  // MARK: - The data initializer

  // (a) `List(data) { row }` is windowed: one pass evaluates seven row
  //     closures for six drawn rows, six rows appear, and the count of the
  //     data set changes neither number. No issue is reported at 300 rows.
  // (b) No stage changes this. It is the behaviour that stage 3 moves the
  //     shapes with several sources to.
  @Test("List(data) { row } is windowed", arguments: [40, 300])
  func dataInitializerIsWindowed(count: Int) throws {
    let items = realizationItems(count)
    let shape = try observeRealization("list-data-\(count)") { log in
      List(items) { item in log.row(item.label) }
    }
    #expect(
      shape
        == RealizationShape(
          realization: .indexed, rows: count, evaluated: 7, appears: 6, issues: []))
  }

  // MARK: - One ForEach

  // A list whose content is one `ForEach` is windowed, like the data
  // spelling, over identified data and over a range.
  @Test("List { ForEach(data) { row } } is windowed", arguments: [40, 300])
  func forEachOverDataIsWindowed(count: Int) throws {
    let items = realizationItems(count)
    let overData = try observeRealization("list-foreach-\(count)") { log in
      List { ForEach(items) { item in log.row(item.label) } }
    }
    #expect(overData == windowed(rows: count))
    let overRange = try observeRealization("list-range-\(count)") { log in
      List { ForEach(0..<count) { index in log.row(setDPadded(index, "r")) } }
    }
    #expect(overRange == windowed(rows: count))
  }

  // A `Group` and an `if` add no row, so they do not change that.
  @Test("a Group or an if around the ForEach keeps the list windowed", arguments: [40, 300])
  func structureAroundForEachIsWindowed(count: Int) throws {
    let items = realizationItems(count)
    let group = try observeRealization("list-group-\(count)") { log in
      List { Group { ForEach(items) { item in log.row(item.label) } } }
    }
    #expect(group == windowed(rows: count))
    let condition = true
    let branch = try observeRealization("list-only-if-\(count)") { log in
      List {
        if condition { ForEach(items) { item in log.row(item.label) } }
      }
    }
    #expect(branch == windowed(rows: count))
  }

  // MARK: - Several sources (stage 3)

  // (a) A `ForEach` between two static rows is eager: 42 rows, all evaluated,
  //     all appear.
  // (b) Stage 3 makes this shape windowed through the compositional source.
  @Test("List { row; ForEach(data) { row }; row } is eager")
  func forEachBesideStaticRowsIsEager() throws {
    let items = realizationItems(40)
    let shape = try observeRealization("list-static-beside") { log in
      List {
        log.row("head")
        ForEach(items) { item in log.row(item.label) }
        log.row("tail")
      }
    }
    #expect(
      shape
        == RealizationShape(realization: .eager, rows: 42, evaluated: 42, appears: 42, issues: []))
  }

  // (a) Two `ForEach` in one list are eager: 80 rows, all evaluated, all appear.
  // (b) Stage 3 makes this shape windowed through the compositional source.
  @Test("List { ForEach(a) { row }; ForEach(b) { row } } is eager")
  func twoForEachAreEager() throws {
    let first = realizationItems(40)
    let second = realizationItems(40, startingAt: 500)
    let shape = try observeRealization("list-two-foreach") { log in
      List {
        ForEach(first) { item in log.row(item.label) }
        ForEach(second) { item in log.row(item.label) }
      }
    }
    #expect(
      shape
        == RealizationShape(realization: .eager, rows: 80, evaluated: 80, appears: 80, issues: []))
  }

  // (a) A `ForEach` after a sibling `if` is eager. A true `if` adds one row, a
  //     false `if` without `else` adds none, and an `if`/`else` adds one row
  //     for either branch.
  // (b) Stage 3 makes this shape windowed through the compositional source.
  @Test("List { if c { row }; ForEach(data) { row } } is eager", arguments: [true, false])
  func forEachBesideAnIfIsEager(condition: Bool) throws {
    let items = realizationItems(40)
    let withoutElse = try observeRealization("list-if-\(condition)") { log in
      List {
        if condition { log.row("cond") }
        ForEach(items) { item in log.row(item.label) }
      }
    }
    let rows = condition ? 41 : 40
    #expect(
      withoutElse
        == RealizationShape(
          realization: .eager, rows: rows, evaluated: rows, appears: rows, issues: []))

    let withElse = try observeRealization("list-if-else-\(condition)") { log in
      List {
        if condition { log.row("yes") } else { log.row("no") }
        ForEach(items) { item in log.row(item.label) }
      }
    }
    #expect(
      withElse
        == RealizationShape(realization: .eager, rows: 41, evaluated: 41, appears: 41, issues: []))
  }

  // (a) A `ForEach` after a sibling `switch` is eager: the active case adds
  //     one row.
  // (b) Stage 3 makes this shape windowed through the compositional source.
  @Test("List { switch v { case: row }; ForEach(data) { row } } is eager", arguments: [0, 1, 2])
  func forEachBesideASwitchIsEager(value: Int) throws {
    let items = realizationItems(40)
    let shape = try observeRealization("list-switch-\(value)") { log in
      List {
        switch value {
        case 0: log.row("zero")
        case 1: log.row("one")
        default: log.row("many")
        }
        ForEach(items) { item in log.row(item.label) }
      }
    }
    #expect(
      shape
        == RealizationShape(realization: .eager, rows: 41, evaluated: 41, appears: 41, issues: []))
  }

  // MARK: - Sections (stage 4)

  // (a) `List { Section { ForEach } header: {} footer: {} }` is eager. The
  //     header and the footer are two chrome items, not rows. Their content
  //     is evaluated and appears with all 40 rows on the first frame, where
  //     the header and five rows are drawn. The footer is drawn after the
  //     last row. Chrome does not count toward the 256-row threshold.
  // (b) Stage 4 puts section chrome in the windowed line model. Stage 6
  //     retires the issue code.
  @Test("List { Section { ForEach(data) { row } } header: {} footer: {} } is eager")
  func sectionAroundForEachIsEager() throws {
    for (count, issues) in [
      (40, []), (255, []), (256, ["collection.eagerLargeCollection"]),
    ] as [(Int, [String])] {
      let items = realizationItems(count)
      let shape = try observeRealization("list-section-\(count)") { log in
        List {
          Section {
            ForEach(items) { item in log.row(item.label) }
          } header: {
            log.row("header")
          } footer: {
            log.row("footer")
          }
        }
      }
      #expect(
        shape
          == RealizationShape(
            realization: .eager, rows: count, chrome: 2, evaluated: count + 2,
            appears: count + 2, issues: issues))
    }

    let items = realizationItems(40)
    let harness = try SetDLiveHarness("RealizationSectionFrame", size: .init(width: 30, height: 10))
    {
      List {
        Section {
          ForEach(items) { item in Text(item.label) }
        } header: {
          Text("header")
        } footer: {
          Text("footer")
        }
      }
    }
    defer { harness.shutdown() }
    #expect(harness.frame.contains("header"))
    #expect(harness.tokens(prefix: "r") == ["r000", "r001", "r002", "r003", "r004"])
    let wheelCell = try #require(harness.cell(of: "r001"))
    try harness.wheel(at: wheelCell, deltaY: 100)
    #expect(harness.tokens(prefix: "r").last == "r039")
    #expect(harness.frame.contains("footer"))
  }

  // MARK: - Rows for each element (stage 5)

  // (a) A nested `ForEach` is eager: 8 groups of 5 elements make 40 rows.
  // (b) Stage 3 gives the list a source for this shape. Stage 5 sets how many
  //     rows an element of the outer `ForEach` makes.
  @Test("List { ForEach(groups) { ForEach(group.items) { row } } } is eager")
  func nestedForEachIsEager() throws {
    let groups = (0..<8).map { group in
      RealizationGroup(id: group, items: realizationItems(5, startingAt: group * 10))
    }
    let shape = try observeRealization("list-nested") { log in
      List {
        ForEach(groups) { group in
          ForEach(group.items) { item in log.row(item.label) }
        }
      }
    }
    #expect(
      shape
        == RealizationShape(realization: .eager, rows: 40, evaluated: 40, appears: 40, issues: []))
  }

  // (a) In the builder spelling, an element that yields two views makes two
  //     rows: 40 elements make 80 rows. The 256-row threshold counts rows, not
  //     elements: 128 elements report the issue and 127 do not.
  // (b) Stage 5 (the rows-per-element rule). Stage 6 retires the issue code.
  @Test("List { ForEach(data) { a; b } } makes two rows for each element")
  func builderElementWithTwoViewsMakesTwoRows() throws {
    for (count, issues) in [
      (40, []), (127, []), (128, ["collection.eagerLargeCollection"]),
    ] as [(Int, [String])] {
      let items = realizationItems(count)
      let shape = try observeRealization("list-two-views-\(count)") { log in
        List {
          ForEach(items) { item in
            log.row(item.label)
            Text("b\(item.id)")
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

  // (a) The data spelling makes the same rows as the builder spelling: two
  //     for each element (SwiftUI reference experiment 3).
  // (b) Stage 5 (the rows-per-element rule).
  @Test("List(data) { a; b } makes two rows for each element")
  func dataElementWithTwoViewsMakesTwoRows() throws {
    let items = realizationItems(40)
    let shape = try observeRealization("list-data-two-views") { log in
      List(items) { item in
        log.row(item.label)
        Text("b\(item.id)")
      }
    }
    #expect(
      shape
        == RealizationShape(realization: .eager, rows: 80, evaluated: 40, appears: 40, issues: []))

    let harness = try SetDLiveHarness(
      "RealizationTwoViewsFrame", size: .init(width: 30, height: 10)
    ) {
      List(items) { item in
        Text(item.label)
        Text(setDPadded(item.id, "b"))
      }
    }
    defer { harness.shutdown() }
    #expect(harness.tokens(prefix: "r") == ["r000", "r001", "r002"])
    #expect(harness.tokens(prefix: "b") == ["b000", "b001", "b002"])
  }

  // (a) In the builder spelling, an element makes as many rows as it yields
  //     views. Even elements yield two views and odd elements one: 60 rows.
  //     When odd elements yield no view, they make no row: 20 rows.
  // (b) Stage 5: a varying number of views takes the eager fallback with a
  //     diagnostic. No diagnostic is reported today.
  @Test("List { ForEach(data) { a; if c { b } } } makes one row for each view")
  func builderElementWithVaryingViewsMakesOneRowForEachView() throws {
    let items = realizationItems(40)
    let oneOrTwo = try observeRealization("list-varying") { log in
      List {
        ForEach(items) { item in
          log.row(item.label)
          if item.id.isMultiple(of: 2) { Text("e\(item.id)") }
        }
      }
    }
    #expect(
      oneOrTwo
        == RealizationShape(realization: .eager, rows: 60, evaluated: 40, appears: 40, issues: []))

    let zeroOrOne = try observeRealization("list-varying-empty") { log in
      List {
        ForEach(items) { item in
          if item.id.isMultiple(of: 2) { log.row(item.label) }
        }
      }
    }
    #expect(
      zeroOrOne
        == RealizationShape(realization: .eager, rows: 20, evaluated: 20, appears: 20, issues: []))
  }

  // (a) The data spelling makes the same rows as the builder spelling. An
  //     element that yields no view makes no row, and no blank line.
  // (b) Stage 5: a varying number of views takes the eager fallback with a
  //     diagnostic. No diagnostic is reported today.
  @Test("List(data) { a; if c { b } } makes one row for each view")
  func dataElementWithVaryingViewsMakesOneRowForEachView() throws {
    let items = realizationItems(40)
    let oneOrTwo = try observeRealization("list-data-varying") { log in
      List(items) { item in
        log.row(item.label)
        if item.id.isMultiple(of: 2) { Text("e\(item.id)") }
      }
    }
    #expect(
      oneOrTwo
        == RealizationShape(realization: .eager, rows: 60, evaluated: 40, appears: 40, issues: []))

    let zeroOrOne = try observeRealization("list-data-varying-empty") { log in
      List(items) { item in
        if item.id.isMultiple(of: 2) { log.row(item.label) }
      }
    }
    #expect(
      zeroOrOne
        == RealizationShape(realization: .eager, rows: 20, evaluated: 20, appears: 20, issues: []))

    let harness = try SetDLiveHarness(
      "RealizationVaryingFrame", size: .init(width: 30, height: 10)
    ) {
      List(items) { item in
        if item.id.isMultiple(of: 2) { Text(item.label) }
      }
    }
    defer { harness.shutdown() }
    #expect(harness.tokens(prefix: "r") == ["r000", "r002", "r004", "r006", "r008", "r010"])
    let lineOfFirst = try #require(harness.lines.firstIndex { $0.contains("r000") })
    let lineOfSecond = try #require(harness.lines.firstIndex { $0.contains("r002") })
    #expect(lineOfSecond - lineOfFirst == 1)
  }

  // MARK: - Shapes that no stage moves

  // (a) A `ForEach` that carries a modifier is eager, and warns from 256 rows.
  // (b) No stage makes this shape windowed: `ModifiedContent` is not a source.
  //     Stage 6 retires the issue code.
  @Test("List { ForEach(data) { row }.modifier } is eager")
  func forEachWithAModifierIsEager() throws {
    for (count, issues) in [(40, []), (300, ["collection.eagerLargeCollection"])]
      as [(Int, [String])]
    {
      let items = realizationItems(count)
      let shape = try observeRealization("list-modified-\(count)") { log in
        List {
          ForEach(items) { item in log.row(item.label) }
            .foregroundStyle(Color.red)
        }
      }
      #expect(
        shape
          == RealizationShape(
            realization: .eager, rows: count, evaluated: count, appears: count, issues: issues))
    }
  }

  // An outline is one source of rows, like a `ForEach`.
  @Test("List { OutlineGroup(data) { row } } is windowed")
  func outlineGroupContentIsWindowed() throws {
    let nodes = (0..<40).map { RealizationOutlineNode(id: $0, children: nil) }
    let shape = try observeRealization("list-outline") { log in
      List {
        OutlineGroup(nodes, id: \.id, children: \.children) { node in
          log.row(setDPadded(node.id, "r"))
        }
      }
    }
    #expect(shape == windowed(rows: 40))
  }

  /// The windowed shape of a list of one-line rows: one pass evaluates seven
  /// row closures for the six drawn rows, and those six appear.
  private func windowed(rows: Int) -> RealizationShape {
    RealizationShape(realization: .indexed, rows: rows, evaluated: 7, appears: 6, issues: [])
  }
}

struct RealizationGroup: Identifiable, Hashable, Sendable {
  var id: Int
  var items: [RealizationItem]
}

private struct RealizationOutlineNode: Identifiable, Hashable, Sendable {
  var id: Int
  var children: [RealizationOutlineNode]?
}
