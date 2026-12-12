import Testing

@_spi(Testing) @testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// Stage 0 of "Lists and lazy stacks: what matching SwiftUI entails" (org plan
/// 2026-12-08-001, item V14):
/// what a lazy stack, a `List` and a `Table` do TODAY when nothing bounds the
/// scrolling axis.
///
/// Stage 6 sets the rule for an unbounded axis from the SwiftUI reference
/// experiments, and retires `eagerLargeCollection`. Every test here is
/// expected to change at stage 6, unless its comment names another stage.
///
/// Every shape has 300 rows and runs in a 30 x 10 terminal.
///
/// Tests that exist already, and what these tests add to them:
///
/// - `SwiftUISurfaceTests.lazyStacksOutsideScrollViewMatchTheirEagerCounterparts`
///   and `LazyStackViewportCacheTests.unhostedLazyStackPlacesEveryRow` pin the
///   drawn output and the placement of a lazy stack with no scroll view, for
///   rows that all fit. These tests add the row closures evaluated, the
///   `onAppear` calls and the absence of a diagnostic when the rows do not fit.
/// - T-20, T-21 and "a bounded stack can request an unbounded collection
///   ideal" in `HostedCollectionHintWindowingTests`, and setD177 in
///   `AdversarialSetDRuntimeIssueModeTests`, pin the realized-row count and
///   the `unboundedRealization` issue for the data spelling. These tests add
///   the `onAppear` calls and a plain `VStack` with no frame.
///
/// The tests of `List` and `Table` run for the two spellings of the same
/// content, which behave the same.
@MainActor
@Suite(.serialized)
struct UnboundedRealizationCharacterizationTests {
  private let items = realizationItems(300)
  private let columns = [TableColumn("Name")]

  /// A list of every item, in one of its two spellings.
  @ViewBuilder
  private func list(_ spelling: CollectionSpelling, _ log: RealizationLog) -> some View {
    switch spelling {
    case .data: List(items) { item in log.row(item.label) }
    case .builder: List { ForEach(items) { item in log.row(item.label) } }
    }
  }

  /// A table of every item, in one of its two spellings.
  @ViewBuilder
  private func table(_ spelling: CollectionSpelling, _ log: RealizationLog) -> some View {
    switch spelling {
    case .data:
      Table(items, columns: columns) { item in log.row(item.label) }
    case .builder:
      Table(columns: columns) {
        ForEach(items) { item in TableRow { log.row(item.label) } }
      }
    }
  }

  // MARK: - Lazy stacks

  // (a) A `LazyVStack` with no enclosing scroll view evaluates all 300 row
  //     closures, and all 300 rows appear, although ten lines are drawn. It
  //     reports no issue: `unboundedRealization` exists for `List` and `Table`
  //     only. A sibling in an enclosing `VStack` changes nothing.
  // (b) Stage 6.
  @Test("LazyVStack outside a ScrollView realizes every row and reports nothing")
  func lazyStackOutsideAScrollViewRealizesEveryRow() throws {
    let bare = try observeRealization("unbounded-lazy-bare") { log in
      LazyVStack(alignment: .leading, spacing: 0) {
        ForEach(items) { item in log.row(item.label) }
      }
    }
    let everyRow = RealizationShape(
      realization: .indexed, rows: 300, evaluated: 300, appears: 300, issues: [])
    #expect(bare == everyRow)

    let inStack = try observeRealization("unbounded-lazy-in-stack") { log in
      VStack(alignment: .leading, spacing: 0) {
        Text("head")
        LazyVStack(alignment: .leading, spacing: 0) {
          ForEach(items) { item in log.row(item.label) }
        }
      }
    }
    #expect(inStack == everyRow)
  }

  // (a) The same `LazyVStack` inside a `ScrollView` evaluates 12 row closures
  //     and 10 rows appear: the reference for the test above.
  // (b) No stage changes this.
  @Test("LazyVStack inside a ScrollView realizes the window")
  func lazyStackInsideAScrollViewRealizesTheWindow() throws {
    let shape = try observeRealization("unbounded-lazy-in-scroll") { log in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          ForEach(items) { item in log.row(item.label) }
        }
      }
    }
    #expect(
      shape
        == RealizationShape(
          realization: .indexed, rows: 300, evaluated: 12, appears: 10, issues: []))
  }

  // MARK: - List

  // (a) A `List` in a `VStack` evaluates all 300 row closures, because the
  //     stack asks for the list's ideal height, and reports
  //     `collection.unboundedRealization`. Only the drawn rows appear: four
  //     between two siblings, six when the list is alone in the stack.
  // (b) Stage 6.
  @Test(
    "a List in a VStack realizes every row, and only the drawn rows appear",
    arguments: CollectionSpelling.allCases)
  func listInAStackRealizesEveryRow(spelling: CollectionSpelling) throws {
    let withSiblings = try observeRealization("unbounded-list-siblings-\(spelling)") { log in
      VStack(alignment: .leading, spacing: 0) {
        Text("head")
        list(spelling, log)
        Text("foot")
      }
    }
    #expect(
      withSiblings
        == RealizationShape(
          realization: .indexed, rows: 300, evaluated: 300, appears: 4,
          issues: ["collection.unboundedRealization"]))

    let alone = try observeRealization("unbounded-list-alone-\(spelling)") { log in
      VStack(alignment: .leading, spacing: 0) {
        list(spelling, log)
      }
    }
    #expect(
      alone
        == RealizationShape(
          realization: .indexed, rows: 300, evaluated: 300, appears: 6,
          issues: ["collection.unboundedRealization"]))
  }

  // (a) `List.fixedSize()` evaluates all 300 row closures, all 300 rows
  //     appear, and the list reports `collection.unboundedRealization`.
  // (b) Stage 6.
  @Test(
    "List.fixedSize() realizes every row, and every row appears",
    arguments: CollectionSpelling.allCases)
  func listUnderFixedSizeRealizesEveryRow(spelling: CollectionSpelling) throws {
    let shape = try observeRealization("unbounded-list-fixed-\(spelling)") { log in
      list(spelling, log).fixedSize()
    }
    #expect(
      shape
        == RealizationShape(
          realization: .indexed, rows: 300, evaluated: 300, appears: 300,
          issues: ["collection.unboundedRealization"]))
  }

  // (a) `ScrollView { List }` evaluates 12 row closures and reports no
  //     issue. All 12 realized rows appear, although the ten-line viewport
  //     draws nine: here a row appears when it is realized, not when it is
  //     drawn.
  // (b) Stage 6, if the reference experiments change the rule for a `List`
  //     inside a `ScrollView`.
  @Test(
    "ScrollView { List } realizes the window, and every realized row appears",
    arguments: CollectionSpelling.allCases)
  func listInsideAScrollViewRealizesTheWindow(spelling: CollectionSpelling) throws {
    let shape = try observeRealization("unbounded-list-scroll-\(spelling)") { log in
      ScrollView { list(spelling, log) }
    }
    #expect(
      shape
        == RealizationShape(
          realization: .indexed, rows: 300, evaluated: 12, appears: 12, issues: []))

    let harness = try SetDLiveHarness("UnboundedListInScroll", size: .init(width: 30, height: 10)) {
      ScrollView { list(spelling, RealizationLog()) }
    }
    defer { harness.shutdown() }
    #expect(harness.tokens(prefix: "r").count == 9)
  }

  // MARK: - Table

  // (a) A `Table` in a `VStack` behaves like a `List`: it evaluates all
  //     300 row closures, the two drawn rows appear, and it reports
  //     `collection.unboundedRealization`.
  // (b) Stage 6.
  @Test(
    "a Table in a VStack realizes every row, and only the drawn rows appear",
    arguments: CollectionSpelling.allCases)
  func tableInAStackRealizesEveryRow(spelling: CollectionSpelling) throws {
    let shape = try observeRealization("unbounded-table-stack-\(spelling)") { log in
      VStack(alignment: .leading, spacing: 0) {
        Text("head")
        table(spelling, log)
        Text("foot")
      }
    }
    #expect(
      shape
        == RealizationShape(
          realization: .indexed, rows: 300, evaluated: 300, appears: 2,
          issues: ["collection.unboundedRealization"]))
  }

  // (a) `Table.fixedSize()` evaluates all 300 row closures, all 300 rows
  //     appear, and the table reports `collection.unboundedRealization`.
  //     setD177 in `AdversarialSetDRuntimeIssueModeTests` pins the issue. This
  //     test adds the row closures and the `onAppear` calls.
  // (b) Stage 6.
  @Test(
    "Table.fixedSize() realizes every row, and every row appears",
    arguments: CollectionSpelling.allCases)
  func tableUnderFixedSizeRealizesEveryRow(spelling: CollectionSpelling) throws {
    let shape = try observeRealization("unbounded-table-fixed-\(spelling)") { log in
      table(spelling, log).fixedSize()
    }
    #expect(
      shape
        == RealizationShape(
          realization: .indexed, rows: 300, evaluated: 300, appears: 300,
          issues: ["collection.unboundedRealization"]))
  }

  // (a) `ScrollView { Table }` evaluates seven row closures and reports
  //     no issue. All seven realized rows appear, although the ten-line
  //     viewport draws four: as in `ScrollView { List }`, a row appears
  //     when it is realized, not when it is drawn.
  // (b) Stage 6, if the reference experiments change the rule for a
  //     collection inside a `ScrollView`.
  @Test(
    "ScrollView { Table } realizes the window, and every realized row appears",
    arguments: CollectionSpelling.allCases)
  func tableInsideAScrollViewRealizesTheWindow(spelling: CollectionSpelling) throws {
    let shape = try observeRealization("unbounded-table-scroll-\(spelling)") { log in
      ScrollView { table(spelling, log) }
    }
    #expect(
      shape
        == RealizationShape(realization: .indexed, rows: 300, evaluated: 7, appears: 7, issues: []))

    let harness = try SetDLiveHarness("UnboundedTableInScroll", size: .init(width: 30, height: 10))
    {
      ScrollView { table(spelling, RealizationLog()) }
    }
    defer { harness.shutdown() }
    #expect(harness.tokens(prefix: "r").count == 4)
  }
}
