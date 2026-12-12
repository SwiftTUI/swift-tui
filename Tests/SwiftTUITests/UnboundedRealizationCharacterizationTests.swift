import Testing

@_spi(Testing) @testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// What a lazy stack, a `List` and a `Table` do when nothing bounds the
/// scrolling axis (org plan 2026-12-08-001, item V14).
///
/// A lazy stack with no scroll view around it has the size of its content and
/// realizes every row. A collection has no size of its own: a stack gives it
/// the space that is left, and it takes none where its parent proposes none.
/// The SwiftUI reference experiments show the same for both.
///
/// Every shape has 300 rows and runs in a 30 x 10 terminal, unless its test
/// says otherwise. The tests of `List` and `Table` run for the two spellings
/// of the same content, which behave the same.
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

  // A `LazyVStack` with no enclosing scroll view evaluates all 300 row
  // closures, and all 300 rows appear, although ten lines are drawn. A sibling
  // in an enclosing `VStack` changes nothing.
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

  // The same `LazyVStack` inside a `ScrollView` evaluates 12 row closures and
  // 10 rows appear: the reference for the test above.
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

  // A `List` in a `VStack` takes the lines that its siblings leave and stays
  // windowed. With no sibling it behaves as if it had no stack around it.
  @Test(
    "a List in a VStack fills the space left and realizes its window",
    arguments: CollectionSpelling.allCases)
  func listInAStackRealizesItsWindow(spelling: CollectionSpelling) throws {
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
          realization: .indexed, rows: 300, evaluated: 5, appears: 4, issues: []))

    let alone = try observeRealization("unbounded-list-alone-\(spelling)") { log in
      VStack(alignment: .leading, spacing: 0) {
        list(spelling, log)
      }
    }
    let bare = try observeRealization("unbounded-list-bare-\(spelling)") { log in
      list(spelling, log)
    }
    #expect(alone == bare)

    let harness = try SetDLiveHarness("ListInStack", size: .init(width: 30, height: 10)) {
      VStack(alignment: .leading, spacing: 0) {
        Text("head")
        list(spelling, RealizationLog())
        Text("foot")
      }
    }
    defer { harness.shutdown() }
    #expect(harness.lines.first?.contains("head") == true, "\(harness.frame)")
    #expect(harness.lines.last?.contains("foot") == true, "\(harness.frame)")
  }

  // A list that resolved its rows follows the same rule, however few they are.
  @Test("a List of three static rows in a VStack fills the space left")
  func shortListInAStackFillsTheSpaceLeft() throws {
    let harness = try SetDLiveHarness("ShortListInStack", size: .init(width: 30, height: 10)) {
      VStack(alignment: .leading, spacing: 0) {
        List {
          Text("r000")
          Text("r001")
          Text("r002")
        }
        Text("foot")
      }
    }
    defer { harness.shutdown() }
    #expect(harness.tokens(prefix: "r") == ["r000", "r001", "r002"])
    #expect(harness.lines.last?.contains("foot") == true, "\(harness.frame)")
  }

  @Test(
    "a List with no proposed height takes no space and shows no row",
    arguments: CollectionSpelling.allCases)
  func listWithNoProposedHeightIsEmpty(spelling: CollectionSpelling) throws {
    let empty = RealizationShape(
      realization: .indexed, rows: 300, evaluated: 0, appears: 0, issues: [])
    let fixed = try observeRealization("unbounded-list-fixed-\(spelling)") { log in
      list(spelling, log).fixedSize()
    }
    #expect(fixed == empty)
    let vertical = try observeRealization("unbounded-list-fixed-vertical-\(spelling)") { log in
      list(spelling, log).fixedSize(horizontal: false, vertical: true)
    }
    #expect(vertical == empty)
    // A custom layout, as the scroll view has, measures its content once at its
    // own size. That evaluates the rows of one window, and none of them appears.
    let scrolled = try observeRealization("unbounded-list-scroll-\(spelling)") { log in
      ScrollView { list(spelling, log) }
    }
    #expect(
      scrolled
        == RealizationShape(
          realization: .indexed, rows: 300, evaluated: 7, appears: 0, issues: []))
  }

  // An authored height gives a list in a scroll view its window back.
  @Test(
    "a List with a height in a ScrollView realizes its window",
    arguments: CollectionSpelling.allCases)
  func listWithAHeightInAScrollView(spelling: CollectionSpelling) throws {
    let shape = try observeRealization("unbounded-list-scroll-frame-\(spelling)") { log in
      ScrollView { list(spelling, log).frame(height: 8) }
    }
    #expect(
      shape
        == RealizationShape(
          realization: .indexed, rows: 300, evaluated: 5, appears: 4, issues: []))
  }

  // The list is taller than the viewport around it and has more rows than it
  // can show, so it scrolls by itself under the pointer and the rows that it
  // scrolls to are drawn.
  @Test(
    "a List taller than the ScrollView around it draws the rows it scrolled to",
    arguments: CollectionSpelling.allCases)
  func tallListInAScrollViewScrollsItsRows(spelling: CollectionSpelling) throws {
    let harness = try SetDLiveHarness("TallListInScroll", size: .init(width: 30, height: 10)) {
      ScrollView { list(spelling, RealizationLog()).frame(height: 30) }
    }
    defer { harness.shutdown() }
    let before = harness.tokens(prefix: "r")
    #expect(before.first == "r000")
    for _ in 0..<40 { try harness.wheel(at: .init(x: 5, y: 5), deltaY: 1) }
    let after = harness.tokens(prefix: "r")
    #expect(after.count >= before.count, "\(harness.frame)")
    #expect((after.first ?? "") > (before.last ?? ""), "\(harness.frame)")
  }

  // MARK: - Table

  // A `Table` in a `VStack` behaves like a `List`.
  @Test(
    "a Table in a VStack fills the space left and realizes its window",
    arguments: CollectionSpelling.allCases)
  func tableInAStackRealizesItsWindow(spelling: CollectionSpelling) throws {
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
          realization: .indexed, rows: 300, evaluated: 3, appears: 2, issues: []))
  }

  @Test(
    "a Table with no proposed height takes no space and shows no row",
    arguments: CollectionSpelling.allCases)
  func tableWithNoProposedHeightIsEmpty(spelling: CollectionSpelling) throws {
    let empty = RealizationShape(
      realization: .indexed, rows: 300, evaluated: 0, appears: 0, issues: [])
    let fixed = try observeRealization("unbounded-table-fixed-\(spelling)") { log in
      table(spelling, log).fixedSize()
    }
    #expect(fixed == empty)
    let scrolled = try observeRealization("unbounded-table-scroll-\(spelling)") { log in
      ScrollView { table(spelling, log) }
    }
    #expect(
      scrolled
        == RealizationShape(
          realization: .indexed, rows: 300, evaluated: 4, appears: 0, issues: []))
  }

  // MARK: - Sharing the space of a stack

  @Test("two collections in a stack share its space")
  func collectionsShareAStack() throws {
    let artifacts = DefaultRenderer().render(
      VStack(spacing: 0) {
        List(items) { item in Text(item.label) }
        Text("between")
        Table(items, columns: columns) { item in Text(item.label) }
      },
      context: .init(identity: testIdentity("SharedStack")),
      proposal: .init(width: 30, height: 21))
    let sizes = placedCollections(in: artifacts.placedTree).map(\.bounds.size)
    #expect(sizes == [.init(width: 30, height: 10), .init(width: 30, height: 10)])
  }
}

/// The `List` and `Table` nodes of a placed tree, in order.
private func placedCollections(in root: PlacedNode) -> [PlacedNode] {
  if root.semanticMetadata.hostedCollectionContainer != nil { return [root] }
  return root.children.flatMap(placedCollections(in:))
}
