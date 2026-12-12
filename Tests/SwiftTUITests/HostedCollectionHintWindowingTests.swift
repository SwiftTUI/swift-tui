import SwiftTUITestSupport
import Testing

@_spi(Testing) @testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// Stage S2 of the scroll-currency program (root plan
/// `docs/plans/2026-07-28-007-collection-scroll-currency-plan.md`): a
/// viewport-backed collection under a non-finite height proposal windows
/// against the enclosing scroll layout's declared measure viewport instead of
/// collapsing to full-dataset realization (register item D17).
@MainActor
@Suite(.serialized)
struct HostedCollectionHintWindowingTests {
  @Test(
    "a scrolled collection after header content draws and routes its visible rows",
    arguments: [false, true])
  func headerBeforeHostedCollection(list: Bool) throws {
    let box = SetDSelection<String?>(nil)
    let rows = setDRows(400)
    let harness = try SetDLiveHarness("HostedHeader-\(list)", size: .init(width: 30, height: 24)) {
      ScrollViewReader { proxy in
        VStack(spacing: 0) {
          Button("jump") { _ = proxy.scrollTo(y: 80) }
          ScrollView {
            VStack(spacing: 0) {
              Text("header").frame(height: 40)
              if list {
                List(rows, selection: box.binding) { Text($0.id) }
              } else {
                Table(rows, selection: box.binding, columns: [TableColumn("Name")]) { Text($0.id) }
                  .tableHeaders(.hidden)
              }
            }
          }.scrollIndicators(.hidden).frame(height: 22)
        }
      }
    }
    defer { harness.shutdown() }
    try harness.clickText("jump")
    let visible = harness.tokens(prefix: "r")
    try #require(visible.count >= 8, "\(harness.frame)")
    #expect(harness.actionRegistrationCount < 150)
    let row = visible[visible.count - 2]
    try harness.clickText(row)
    #expect(box.value == row)
  }

  @Test("a hosted table after a lazy stack keeps a bounded interactive window")
  func tableFollowingLazyStack() throws {
    let rows = setDRows(200)
    let box = SetDSelection<String?>(nil)
    let harness = try SetDLiveHarness("HostedSibling", size: .init(width: 30, height: 24)) {
      ScrollViewReader { proxy in
        VStack(spacing: 0) {
          Button("jump") { _ = proxy.scrollTo(edge: .bottom) }
          ScrollView {
            VStack(spacing: 0) {
              LazyVStack { ForEach(0..<10, id: \.self) { Text("header \($0)") } }
              Table(rows, selection: box.binding, columns: [TableColumn("Name")]) { Text($0.id) }
                .tableHeaders(.hidden)
            }
          }.scrollIndicators(.hidden).frame(height: 22)
        }
      }
    }
    defer { harness.shutdown() }
    #expect(harness.actionRegistrationCount < 150)
    try harness.clickText("jump")
    #expect(harness.tokens(prefix: "r").last == "r199")
    #expect(harness.actionRegistrationCount < 150)
    try harness.clickText("r199")
    #expect(box.value == "r199")
  }

  @Test(
    "scrollTo reveals an existing or newly appended row through an enclosing scroll view",
    arguments: [false, true])
  func revealHostedTableRow(appended: Bool) throws {
    let harness = try SetDLiveHarness(
      "HostedTarget-\(appended)", size: .init(width: 30, height: 12)
    ) {
      HostedTargetTable()
    }
    defer { harness.shutdown() }
    try harness.clickText(appended ? "append" : "far")
    #expect(harness.frame.contains(appended ? "r200" : "r150"), "\(harness.frame)")
  }

  @Test(
    "vacuous hosted hints cannot poison a later finite measurement",
    arguments: [false, true], [false, true])
  func vacuousHintDoesNotCacheExhaustiveRows(table: Bool, wrapped: Bool) throws {
    @ViewBuilder func content() -> some View {
      if table {
        Table(0..<100, id: \.self, columns: [.init("Value", width: 8)]) { Text("row \($0)") }
      } else {
        List(0..<100, id: \.self) { Text("row \($0)") }
      }
    }
    var node = Resolver().resolve(content(), in: .init(identity: testIdentity("VacuousHosted")))
    if wrapped {
      node = ResolvedNode(
        identity: testIdentity("Wrapper"), kind: .view(.init("Wrapper")),
        children: [node], layoutBehavior: .frame(width: nil, height: nil, alignment: .topLeading))
    }
    let engine = LayoutEngine(cache: MeasurementCache())
    let pass = LayoutPassContext(layoutReuse: nil)
    let proposal = ProposedSize(width: .finite(12), height: .unspecified)
    let first = pass.withMeasureViewportHint(
      .init(
        axes: [.vertical], contentOffset: .zero, viewportSize: .init(width: 12, height: 0))
    ) {
      engine.measure(node, proposal: proposal, passContext: pass)
    }
    #expect(first.consumesMeasureViewport)
    let hint = MeasureViewportHint(
      axes: [.vertical], contentOffset: .zero,
      viewportSize: .init(width: 12, height: 5))
    let second = pass.withMeasureViewportHint(hint) {
      let result = engine.measure(node, proposal: proposal, passContext: pass)
      #expect(pass.claimCurrentMeasureViewportHint(for: testIdentity("Other")) == nil)
      return result
    }
    #expect(second.containsWindowedMeasurement)
    let coldPass = LayoutPassContext(layoutReuse: nil)
    let cold = coldPass.withMeasureViewportHint(hint) {
      LayoutEngine().measure(node, proposal: proposal, passContext: coldPass)
    }
    #expect(second == cold)
  }

  @Test("T-20: ScrollView { List } realizes only the hinted window")
  func scrollViewListIsWindowed() {
    IndexedChildRealizationProbe.reset()
    let artifacts = DefaultRenderer().render(
      ScrollView {
        List(0..<2_000, id: \.self) { row in
          Text("«\(row)»")
        }
      },
      context: .init(identity: testIdentity("HintWindowedList"), applyEnvironmentValues: false),
      proposal: .init(width: .finite(20), height: .finite(12))
    )

    #expect(
      IndexedChildRealizationProbe.realizedChildCount <= 32,
      """
      flipped from C-07: realized \(IndexedChildRealizationProbe.realizedChildCount) rows for a \
      12-line viewport
      """
    )
    #expect(artifacts.rasterSurface.lines.joined(separator: "\n").contains("«0»"))
    #expect(
      !artifacts.diagnostics.runtime.issues.map(\.code).contains("collection.unboundedRealization"),
      "a hinted collection is bounded, so it must not report the cliff"
    )
  }

  @Test("T-21: a .fixedSize() collection realizes everything and reports the cliff once")
  func unboundedRealizationIsReportedOnce() {
    IndexedChildRealizationProbe.reset()
    let artifacts = DefaultRenderer().render(
      List(0..<200, id: \.self) { row in
        Text("«\(row)»")
      }
      .fixedSize(),
      context: .init(identity: testIdentity("UnboundedList"), applyEnvironmentValues: false),
      proposal: .init(width: .finite(20), height: .finite(12))
    )

    // `.fixedSize()` is a deliberate request for the true ideal height, so the
    // realization stays complete — the cliff is reported, not estimated away.
    #expect(IndexedChildRealizationProbe.realizedChildCount == 200)
    let cliffIssues = artifacts.diagnostics.runtime.issues.filter {
      $0.typedCode == .Collection.unboundedRealization
    }
    #expect(cliffIssues.count == 1, "exactly one issue per identity per pass")
  }

  @Test("a bounded stack can request an unbounded collection ideal")
  func boundedStackStillReportsExhaustiveIdealProbe() {
    IndexedChildRealizationProbe.reset()
    let artifacts = DefaultRenderer().render(
      VStack(spacing: 0) {
        Text("Header")
        List(0..<100, id: \.self) { Text("row \($0)") }
          .frame(maxHeight: .infinity)
        Text("Footer")
      }
      .frame(width: 20, height: 8),
      context: .init(identity: testIdentity("BoundedStackList"), applyEnvironmentValues: false),
      proposal: .init(width: 20, height: 8)
    )

    // The stack asks for each child's ideal height before allocating its
    // finite space. This diagnostic reports real work during that probe,
    // even though neither the authored frame nor the final viewport is unbounded.
    #expect(IndexedChildRealizationProbe.realizedChildCount == 100)
    #expect(artifacts.rasterSurface.size == .init(width: 20, height: 8))
    #expect(artifacts.rasterSurface.lines.joined(separator: "\n").contains("Footer"))
    #expect(
      artifacts.diagnostics.runtime.issues.filter {
        $0.typedCode == .Collection.unboundedRealization
      }.count == 1)
  }

  @Test("T-22: the measured size still reports the full virtual content height")
  func measuredSizeReportsVirtualHeight() throws {
    // The enclosing ScrollView needs the true content extent to clamp
    // scrolling, and the viewport-backed ideal is arithmetic over the row
    // count — so windowing the realization must not shrink it.
    let artifacts = DefaultRenderer().render(
      ScrollView {
        List(0..<2_000, id: \.self) { row in
          Text("«\(row)»")
        }
      },
      context: .init(identity: testIdentity("HintWindowedExtent"), applyEnvironmentValues: false),
      proposal: .init(width: .finite(20), height: .finite(12))
    )

    let route = try #require(artifacts.semanticSnapshot.scrollRoutes.first)
    #expect(
      route.contentBounds.size.height >= 2_000,
      "content extent must stay virtual: \(route.contentBounds.size.height)"
    )
  }

  @Test("T-23: a Table under the hint is windowed too")
  func tableIsWindowedUnderHint() {
    IndexedChildRealizationProbe.reset()
    _ = DefaultRenderer().render(
      ScrollView {
        Table(0..<2_000, id: \.self, columns: [.init("Value", width: 10)]) { row in
          Text("«\(row)»")
        }
      },
      context: .init(identity: testIdentity("HintWindowedTable"), applyEnvironmentValues: false),
      proposal: .init(width: .finite(24), height: .finite(12))
    )

    #expect(
      IndexedChildRealizationProbe.realizedChildCount <= 32,
      "realized \(IndexedChildRealizationProbe.realizedChildCount) table rows"
    )
  }

  @Test(
    "T-25: a tall row keeps its cells after the window stops realizing it",
    arguments: [false, true])
  func tallRowKeepsItsCellsOutsideTheWindow(isTable: Bool) throws {
    // The window realizes only the rows around the offset. A row measured
    // taller than one cell used to fall back to one cell as soon as it left
    // the window, so the content extent shrank (a scroll view at its bottom
    // edge snapped back) and every later row jumped up by the lost cells.
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("TallRowRetention", isTable ? "Table" : "List"),
      size: .init(width: 24, height: 8)
    ) {
      TallRowScrollFixture(isTable: isTable)
    }
    defer { harness.shutdown() }

    func contentHeight() throws -> Int {
      try #require(
        harness.runLoop.routingSemanticSnapshot.scrollRoutes.map(\.contentBounds.size.height)
          .max())
    }
    let initialHeight = try contentHeight()
    #expect(harness.frame.contains("+0"), "the tall row starts realized:\n\(harness.frame)")
    let point = try #require(harness.point(forText: "«0»"))

    var previousLines = tallRowFixtureLines(harness.frame)
    for notch in 1...24 {
      _ = try harness.scrollPointer(at: point, deltaY: 1)
      let lines = tallRowFixtureLines(harness.frame)
      for (row, line) in lines {
        guard let previousLine = previousLines[row] else {
          continue
        }
        #expect(
          line == previousLine - 1,
          "notch \(notch) moved row \(row) by \(previousLine - line) lines:\n\(harness.frame)")
      }
      previousLines = lines
      #expect(
        try contentHeight() == initialHeight,
        "notch \(notch) changed the content extent:\n\(harness.frame)")
    }
    #expect(
      (previousLines.keys.min() ?? 0) > 8, "the tall row scrolled well out of the window")
  }

  @Test("T-24: the hint window is recomputed from the current offset")
  func hintWindowTracksTheOffset() {
    // The stale-window guard's arithmetic, exercised directly: a windowed
    // product is valid only for the window its hint produced, so an
    // offset-only change must yield a different window (which is what makes
    // the measurement-reuse deny leg fire).
    let engine = LayoutEngine()
    func window(offsetY: Int) -> Range<Int>? {
      engine.hostedCollectionHintWindow(
        hint: MeasureViewportHint(
          axes: .vertical,
          contentOffset: .init(x: 0, y: offsetY),
          viewportSize: .init(width: 20, height: 10)
        ),
        count: 2_000,
        rowStride: 1
      )
    }

    let atTop = window(offsetY: 0)
    let scrolled = window(offsetY: 500)
    #expect(atTop != scrolled)
    #expect(atTop?.lowerBound == 0)
    #expect(scrolled?.lowerBound == 499)
    #expect((scrolled?.count ?? 0) <= 13, "viewport plus bounded overscan")
    #expect(
      engine.hostedCollectionHintWindow(hint: nil, count: 2_000, rowStride: 1) == nil,
      "no hint means no window — the caller must fall back, not guess"
    )
  }

  @Test("T-26: known tall rows push the hint window's anchor row down")
  func hintWindowCountsKnownTallRows() {
    let engine = LayoutEngine()
    // Row 2 spans lines 2...6 and row 3 starts at line 7.
    let tallRowHeights = [2: 5]
    let geometry = CollectionScrollGeometry(rowCount: 2_000, rowSpan: 1, rowHeights: tallRowHeights)
    #expect(geometry.row(atOrBeforeLine: 1) == 1)
    #expect(geometry.row(atOrBeforeLine: 6) == 2)
    #expect(geometry.row(atOrBeforeLine: 7) == 3)
    #expect(geometry.lineRange(forRow: 2) == 2..<7)
    #expect(geometry.displayLineCount == 2_004)
    // With separators the row after the tall one starts past its separator.
    let separated = CollectionScrollGeometry(
      rowCount: 2_000, rowSpan: 2, rowHeights: tallRowHeights)
    #expect(separated.row(atOrBeforeLine: 9) == 2)
    #expect(separated.row(atOrBeforeLine: 10) == 3)
    #expect(separated.lineRange(forRow: 2) == 4..<9)
    #expect(separated.displayLineCount == 4_003)

    let window = engine.hostedCollectionHintWindow(
      hint: MeasureViewportHint(
        axes: .vertical,
        contentOffset: .init(x: 0, y: 40),
        viewportSize: .init(width: 20, height: 10)
      ),
      count: 2_000,
      rowStride: 1,
      tallRowHeights: tallRowHeights
    )
    #expect(window?.lowerBound == 35, "line 40 is row 36 once row 2's four extra cells count")
  }
}

@MainActor
private struct TallRowScrollFixture: View {
  let isTable: Bool

  var body: some View {
    ScrollView {
      if isTable {
        Table(0..<60, id: \.self, columns: [.init("Value", width: 12)]) { row in
          TallRowFixtureCell(row: row)
        }
      } else {
        List(0..<60, id: \.self) { row in
          TallRowFixtureCell(row: row)
        }
      }
    }
  }
}

/// Row 1 is five lines tall; every other row is one.
@MainActor
private struct TallRowFixtureCell: View {
  let row: Int

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("«\(row)»")
      if row == 1 {
        ForEach(0..<4, id: \.self) { line in
          Text("+\(line)")
        }
      }
    }
  }
}

/// The surface line each visible `«n»`-delimited row index is drawn on.
private func tallRowFixtureLines(_ surface: String) -> [Int: Int] {
  var lines: [Int: Int] = [:]
  for (lineIndex, line) in surface.split(
    omittingEmptySubsequences: false, whereSeparator: \.isNewline
  ).enumerated() {
    var digits: String?
    for character in line {
      if character == "«" {
        digits = ""
      } else if character == "»" {
        if let value = digits.flatMap({ Int($0) }) {
          lines[value] = lineIndex
        }
        digits = nil
      } else if let current = digits {
        digits = character.isNumber ? current + String(character) : nil
      }
    }
  }
  return lines
}

private struct HostedTargetTable: View {
  @State private var rows = setDRows(200)

  var body: some View {
    ScrollViewReader { proxy in
      VStack(spacing: 0) {
        HStack(spacing: 1) {
          Button("far") { _ = proxy.scrollTo("r150") }
          Button("append") {
            rows.append(SetDRow(id: "r200"))
            _ = proxy.scrollTo("r200")
          }
        }
        ScrollView {
          Table(rows, columns: [TableColumn("Name")]) { Text($0.id) }.tableHeaders(.hidden)
        }.scrollIndicators(.hidden).frame(height: 10)
      }
    }
  }
}
