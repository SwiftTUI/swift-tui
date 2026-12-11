import Testing

@_spi(Testing) @testable import SwiftTUICore
@_spi(Runners) @testable import SwiftTUIRuntime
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
///   the `onAppear` calls, a plain `VStack` with no frame, and the builder
///   spelling of each arrangement.
@MainActor
@Suite(.serialized)
struct UnboundedRealizationCharacterizationTests {
  private let items = realizationItems(300)
  private let columns = [TableColumn("Name")]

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

  // MARK: - The data spelling of List

  // (a) `List(data)` in a `VStack` evaluates all 300 row closures, because the
  //     stack asks for the list's ideal height, and reports
  //     `collection.unboundedRealization`. Only the drawn rows appear: four
  //     between two siblings, six when the list is alone in the stack.
  // (b) Stage 6.
  @Test("List(data) in a VStack realizes every row, and only the drawn rows appear")
  func dataListInAStackRealizesEveryRow() throws {
    let withSiblings = try observeRealization("unbounded-list-data-siblings") { log in
      VStack(alignment: .leading, spacing: 0) {
        Text("head")
        List(items) { item in log.row(item.label) }
        Text("foot")
      }
    }
    #expect(
      withSiblings
        == RealizationShape(
          realization: .indexed, rows: 300, evaluated: 300, appears: 4,
          issues: ["collection.unboundedRealization"]))

    let alone = try observeRealization("unbounded-list-data-alone") { log in
      VStack(alignment: .leading, spacing: 0) {
        List(items) { item in log.row(item.label) }
      }
    }
    #expect(
      alone
        == RealizationShape(
          realization: .indexed, rows: 300, evaluated: 300, appears: 6,
          issues: ["collection.unboundedRealization"]))
  }

  // (a) `List(data).fixedSize()` evaluates all 300 row closures, all 300 rows
  //     appear, and the list reports `collection.unboundedRealization`.
  // (b) Stage 6.
  @Test("List(data).fixedSize() realizes every row, and every row appears")
  func dataListUnderFixedSizeRealizesEveryRow() throws {
    let shape = try observeRealization("unbounded-list-data-fixed") { log in
      List(items) { item in log.row(item.label) }.fixedSize()
    }
    #expect(
      shape
        == RealizationShape(
          realization: .indexed, rows: 300, evaluated: 300, appears: 300,
          issues: ["collection.unboundedRealization"]))
  }

  // (a) `ScrollView { List(data) }` evaluates 12 row closures and reports no
  //     issue. All 12 realized rows appear, although the ten-line viewport
  //     draws nine: here a row appears when it is realized, not when it is
  //     drawn.
  // (b) Stage 6, if the reference experiments change the rule for a `List`
  //     inside a `ScrollView`.
  @Test("ScrollView { List(data) } realizes the window, and every realized row appears")
  func dataListInsideAScrollViewRealizesTheWindow() throws {
    let shape = try observeRealization("unbounded-list-data-scroll") { log in
      ScrollView { List(items) { item in log.row(item.label) } }
    }
    #expect(
      shape
        == RealizationShape(
          realization: .indexed, rows: 300, evaluated: 12, appears: 12, issues: []))

    let harness = try SetDLiveHarness("UnboundedListInScroll", size: .init(width: 30, height: 10)) {
      ScrollView { List(items) { item in Text(item.label) } }
    }
    defer { harness.shutdown() }
    #expect(harness.tokens(prefix: "r").count == 9)
  }

  // MARK: - The builder spelling of List

  // The builder spelling is eager in every arrangement: all 300 row closures
  // run and all 300 rows appear. It reports `collection.eagerLargeCollection`
  // and never `collection.unboundedRealization`.
  private let everyBuilderRow = RealizationShape(
    realization: .eager, rows: 300, evaluated: 300, appears: 300,
    issues: ["collection.eagerLargeCollection"])

  // (a) `List { ForEach(data) }` in a `VStack` is eager: all 300 rows appear,
  //     where the data spelling lets only the drawn rows appear.
  // (b) Stage 2 makes the spelling windowed, and then the data-spelling test
  //     above describes it. Stage 6 sets the unbounded-axis rule and retires
  //     the issue code.
  @Test("List { ForEach(data) } in a VStack is eager")
  func builderListInAStackIsEager() throws {
    let shape = try observeRealization("unbounded-list-builder-stack") { log in
      VStack(alignment: .leading, spacing: 0) {
        Text("head")
        List { ForEach(items) { item in log.row(item.label) } }
        Text("foot")
      }
    }
    #expect(shape == everyBuilderRow)
  }

  // (a) `List { ForEach(data) }.fixedSize()` is eager and reports no
  //     `collection.unboundedRealization`.
  // (b) Stage 2, then stage 6, as for the test above.
  @Test("List { ForEach(data) }.fixedSize() is eager")
  func builderListUnderFixedSizeIsEager() throws {
    let shape = try observeRealization("unbounded-list-builder-fixed") { log in
      List { ForEach(items) { item in log.row(item.label) } }.fixedSize()
    }
    #expect(shape == everyBuilderRow)
  }

  // (a) `ScrollView { List { ForEach(data) } }` is eager: the scroll view does
  //     not window the builder spelling.
  // (b) Stage 2, then stage 6, as for the test above.
  @Test("ScrollView { List { ForEach(data) } } is eager")
  func builderListInsideAScrollViewIsEager() throws {
    let shape = try observeRealization("unbounded-list-builder-scroll") { log in
      ScrollView { List { ForEach(items) { item in log.row(item.label) } } }
    }
    #expect(shape == everyBuilderRow)
  }

  // MARK: - Table

  // (a) `Table(data)` in a `VStack` behaves like `List(data)`: it evaluates all
  //     300 row closures, the two drawn rows appear, and it reports
  //     `collection.unboundedRealization`.
  // (b) Stage 6.
  @Test("Table(data) in a VStack realizes every row, and only the drawn rows appear")
  func dataTableInAStackRealizesEveryRow() throws {
    let shape = try observeRealization("unbounded-table-data-stack") { log in
      VStack(alignment: .leading, spacing: 0) {
        Text("head")
        Table(items, columns: columns) { item in log.row(item.label) }
        Text("foot")
      }
    }
    #expect(
      shape
        == RealizationShape(
          realization: .indexed, rows: 300, evaluated: 300, appears: 2,
          issues: ["collection.unboundedRealization"]))
  }

  // (a) `Table(data).fixedSize()` evaluates all 300 row closures, all 300 rows
  //     appear, and the table reports `collection.unboundedRealization`.
  //     setD177 in `AdversarialSetDRuntimeIssueModeTests` pins the issue. This
  //     test adds the row closures and the `onAppear` calls.
  // (b) Stage 6.
  @Test("Table(data).fixedSize() realizes every row, and every row appears")
  func dataTableUnderFixedSizeRealizesEveryRow() throws {
    let shape = try observeRealization("unbounded-table-data-fixed") { log in
      Table(items, columns: columns) { item in log.row(item.label) }.fixedSize()
    }
    #expect(
      shape
        == RealizationShape(
          realization: .indexed, rows: 300, evaluated: 300, appears: 300,
          issues: ["collection.unboundedRealization"]))
  }

  // (a) `ScrollView { Table(data) }` evaluates seven row closures and reports
  //     no issue. All seven realized rows appear, although the ten-line
  //     viewport draws four: as in `ScrollView { List(data) }`, a row appears
  //     when it is realized, not when it is drawn.
  // (b) Stage 6, if the reference experiments change the rule for a
  //     collection inside a `ScrollView`.
  @Test("ScrollView { Table(data) } realizes the window, and every realized row appears")
  func dataTableInsideAScrollViewRealizesTheWindow() throws {
    let shape = try observeRealization("unbounded-table-data-scroll") { log in
      ScrollView { Table(items, columns: columns) { item in log.row(item.label) } }
    }
    #expect(
      shape
        == RealizationShape(realization: .indexed, rows: 300, evaluated: 7, appears: 7, issues: []))

    let harness = try SetDLiveHarness("UnboundedTableInScroll", size: .init(width: 30, height: 10))
    {
      ScrollView { Table(items, columns: columns) { item in Text(item.label) } }
    }
    defer { harness.shutdown() }
    #expect(harness.tokens(prefix: "r").count == 4)
  }

  // (a) The builder spelling of `Table` is eager in a `VStack`: 300 row
  //     closures run, 300 rows appear, and it reports
  //     `collection.eagerLargeCollection`.
  // (b) Stage 2 makes the spelling windowed. Stage 6 sets the unbounded-axis
  //     rule and retires the issue code.
  @Test("Table { ForEach(data) } is eager in a VStack")
  func builderTableIsEagerInAStack() throws {
    let shape = try observeRealization("unbounded-table-builder-stack") { log in
      VStack(alignment: .leading, spacing: 0) {
        Text("head")
        Table(columns: columns) {
          ForEach(items) { item in TableRow { log.row(item.label) } }
        }
        Text("foot")
      }
    }
    #expect(
      shape
        == RealizationShape(
          realization: .eager, rows: 300, evaluated: 300, appears: 300,
          issues: ["collection.eagerLargeCollection"]))
  }
}
