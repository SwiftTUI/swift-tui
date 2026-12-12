import Foundation
@_spi(Testing) import SwiftTUITestSupport
import Testing

@_spi(Testing) @testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// F1 pass 3 (STUI-1282), area 1: integer extremes in public layout arguments.
///
/// Every layout argument is a cell count of type `Int`. SwiftUI never
/// terminates for an extreme frame, padding or offset magnitude, and wave 2's
/// FW-E repair (STUI-741 class) states that caller-supplied numeric values must
/// not trap. Each case renders once through `DefaultRenderer` inside an exit
/// test, so a trap is observed as an abnormal exit of the child process.
@MainActor
@Suite(.serialized)
struct AdversarialSetCLayoutBoundsTests {
  @Test func setC201UniformIntMaxPaddingRenders() async {
    await #expect(processExitsWith: .success) {
      await MainActor.run { _ = setCBoundsLines(Text("a").padding(Int.max), "201") }
    }
  }

  @Test func setC202SingleEdgeIntMaxPaddingRenders() async {
    await #expect(processExitsWith: .success) {
      await MainActor.run { _ = setCBoundsLines(Text("a").padding(.leading, Int.max), "202") }
    }
  }

  @Test func setC203IntMinPaddingRenders() async {
    await #expect(processExitsWith: .success) {
      await MainActor.run { _ = setCBoundsLines(Text("a").padding(Int.min), "203") }
    }
  }

  @Test func setC204TopIntMaxPaddingRenders() async {
    await #expect(processExitsWith: .success) {
      await MainActor.run { _ = setCBoundsLines(Text("a").padding(.top, Int.max), "204") }
    }
  }

  @Test func setC205IntMaxStackSpacingRenders() async {
    await #expect(processExitsWith: .success) {
      await MainActor.run {
        _ = setCBoundsLines(
          HStack(spacing: Int.max) {
            Text("a")
            Text("b")
            Text("c")
          }, "205")
      }
    }
  }

  @Test func setC206IntMinStackSpacingRenders() async {
    await #expect(processExitsWith: .success) {
      await MainActor.run {
        _ = setCBoundsLines(
          VStack(spacing: Int.min) {
            Text("a")
            Text("b")
            Text("c")
          }, "206")
      }
    }
  }

  @Test func setC207IntMaxFrameWidthInStackRenders() async {
    await #expect(processExitsWith: .success) {
      await MainActor.run {
        _ = setCBoundsLines(
          HStack {
            Text("a").frame(width: Int.max)
            Text("b")
          }, "207")
      }
    }
  }

  @Test func setC208IntMaxSpacerMinimumRenders() async {
    await #expect(processExitsWith: .success) {
      await MainActor.run {
        _ = setCBoundsLines(
          VStack {
            Spacer(minLength: Int.max)
            Text("a")
          }, "208")
      }
    }
  }

  @Test func setC209IntMaxIntrinsicMinimumRenders() async {
    await #expect(processExitsWith: .success) {
      await MainActor.run {
        _ = setCBoundsLines(
          HStack {
            Text("a").minimumIntrinsicSize(width: Int.max)
            Text("b")
          }, "209")
      }
    }
  }

  @Test func setC210IntMinOffsetRenders() async {
    await #expect(processExitsWith: .success) {
      await MainActor.run { _ = setCBoundsLines(Text("a").offset(x: Int.min), "210") }
    }
  }

  @Test func setC211IntMaxOffsetRenders() async {
    await #expect(processExitsWith: .success) {
      await MainActor.run {
        _ = setCBoundsLines(Text("a").offset(x: Int.max, y: Int.max), "211")
      }
    }
  }

  @Test func setC212IntMaxPositionRenders() async {
    await #expect(processExitsWith: .success) {
      await MainActor.run { _ = setCBoundsLines(Text("a").position(x: Int.max, y: 0), "212") }
    }
  }

  @Test func setC213IntMaxSafeAreaPaddingRenders() async {
    await #expect(processExitsWith: .success) {
      await MainActor.run { _ = setCBoundsLines(Text("a").safeAreaPadding(Int.max), "213") }
    }
  }

  @Test func setC214IntMaxSafeAreaInsetSpacingRenders() async {
    await #expect(processExitsWith: .success) {
      await MainActor.run {
        _ = setCBoundsLines(
          Text("a").safeAreaInset(edge: .bottom, spacing: Int.max) { Text("b") }, "214")
      }
    }
  }

  @Test func setC215IntMaxTableColumnWidthRenders() async {
    await #expect(processExitsWith: .success) {
      await MainActor.run {
        _ = setCBoundsLines(
          Table(
            [SetCBoundsRow(id: 1), SetCBoundsRow(id: 2)],
            columns: [TableColumn("A", width: Int.max), TableColumn("B", width: 3)]
          ) { row in
            Text("a\(row.id)")
            Text("b\(row.id)")
          }, "215")
      }
    }
  }

  // Pin: the documented clamp of a non-positive line limit holds at Int.min.
  @Test func setC216IntMinLineLimitClampsToOneLine() {
    let lines = setCBoundsLines(Text("a b c").lineLimit(Int.min).frame(width: 1), "216")
    let painted = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    #expect(painted.count == 1, "\(lines)")
  }

  // MARK: - Wave 4 FW-I regressions (STUI-1303, STUI-777, STUI-780, STUI-796)

  /// STUI-777: an extreme offset or position inside a parent at a non-zero
  /// origin lays out, extracts semantics and rasterizes. The far child paints
  /// nothing, exactly as a merely distant one does, and keeps its focus region.
  @Test(arguments: SetCExtremePlacement.allCases)
  func extremePlacementInsideOriginParentMatchesDistantPlacement(
    _ placement: SetCExtremePlacement
  ) throws {
    let extreme = try setCOriginParentFrame(placement, extreme: true)
    let distant = try setCOriginParentFrame(placement, extreme: false)
    #expect(extreme.frame == distant.frame)
    let rows = extreme.frame.split(separator: "\n", omittingEmptySubsequences: false)
    #expect(rows.count == 6)
    #expect(rows[1].hasPrefix(" top"))
    let extremeRegion = try #require(extreme.semantics.focusRegions.first)
    let distantRegion = try #require(distant.semantics.focusRegions.first)
    #expect(extreme.semantics.focusRegions.count == 1)
    if placement.isPositive {
      #expect(extremeRegion.rect.origin.x >= distantRegion.rect.origin.x)
    } else {
      #expect(extremeRegion.rect.origin.x <= distantRegion.rect.origin.x)
    }
  }

  /// STUI-1303: the extreme layout arguments render beside siblings in a parent
  /// at a non-zero origin; the parent's first row is unchanged.
  @Test(arguments: 0..<11)
  func extremeLayoutArgumentInsideOriginParentRenders(_ index: Int) throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("setCBoundsParent", "\(index)"),
      size: .init(width: 20, height: 6)
    ) { setCOriginParent(setCExtremeLayoutArgument(index)) }
    defer { harness.shutdown() }
    let rows = harness.frame.split(separator: "\n", omittingEmptySubsequences: false)
    #expect(rows.count == 6)
    #expect(rows[1].hasPrefix(" top"), "\(rows)")
  }

  /// STUI-1303: saturated sums are the measured extents, not a trap.
  @Test func extremePaddingMeasuresSaturated() {
    let maximum = DefaultRenderer().render(
      Text("a").padding(Int.max), context: .init(identity: testIdentity("setCSat", "max")),
      proposal: .init(width: 20, height: 4))
    #expect(maximum.measuredTree.measuredSize == CellSize(width: .max, height: .max))
    let spacing = DefaultRenderer().render(
      HStack(spacing: Int.max) {
        Text("a")
        Text("b")
      }, context: .init(identity: testIdentity("setCSat", "spacing")),
      proposal: .init(width: 20, height: 4))
    #expect(spacing.measuredTree.measuredSize.width == .max)
    // A one-shot render keeps the stack's natural extent, held at the cap.
    #expect(
      spacing.rasterSurface.size == CellSize(width: Rasterizer.maximumSurfaceExtent, height: 4))
  }

  /// STUI-780: a stack's share rounding stays exact for proposals above
  /// `Int.max / 2`, in the per-child surplus branch (a rigid 3 x 1 child
  /// before flexible ones) and the per-child deficit branch (bounded children
  /// whose ideals exceed the proposal).
  @Test(arguments: [Int.max, Int.max / 2 + 1], [true, false])
  func stackSharesUnderHugeProposals(main: Int, horizontal: Bool) throws {
    let proposal =
      horizontal
      ? ProposedSize(width: .finite(main), height: .finite(1))
      : ProposedSize(width: .finite(1), height: .finite(main))
    let ids = (0..<3).map { testIdentity("setCShare", "\($0)") }
    func mainLength(_ node: PlacedNode) -> Int {
      horizontal ? node.bounds.size.width : node.bounds.size.height
    }

    let surplusRoot = SetCShareStack(horizontal: horizontal) {
      Rectangle().fill(Color.green).frame(width: 3, height: 1).id(ids[0])
      Rectangle().fill(Color.red).id(ids[1])
      Rectangle().fill(Color.blue).id(ids[2])
    }
    let surplus = DefaultRenderer().render(
      surplusRoot, context: .init(identity: testIdentity("setCShare", "surplus")),
      proposal: proposal)
    let surplusLengths = try ids.map { try #require(setCFind($0, in: surplus.placedTree)) }
      .map(mainLength)
    #expect(surplusLengths[0] == (horizontal ? 3 : 1))
    #expect(surplusLengths.reduce(0) { $0 &+ $1 } == main)
    #expect(abs(surplusLengths[1] - surplusLengths[2]) <= 1)

    let ideal = ProposedDimension.finite(Int.max / 2 + 1)
    func bounded(_ color: Color) -> some View {
      Rectangle().fill(color).frame(
        idealWidth: horizontal ? ideal : nil, maxWidth: horizontal ? ideal : nil,
        idealHeight: horizontal ? nil : ideal, maxHeight: horizontal ? nil : ideal)
    }
    let deficitRoot = SetCShareStack(horizontal: horizontal) {
      bounded(.red).id(ids[0])
      bounded(.blue).id(ids[1])
    }
    let deficit = DefaultRenderer().render(
      deficitRoot, context: .init(identity: testIdentity("setCShare", "deficit")),
      proposal: proposal)
    let deficitLengths = try ids.prefix(2).map {
      try #require(setCFind($0, in: deficit.placedTree))
    }
    .map(mainLength)
    #expect(deficitLengths.reduce(0) { $0 &+ $1 } == main)
    #expect(abs(deficitLengths[0] - deficitLengths[1]) <= 1)
  }

  /// STUI-796: an interactive surface never exceeds the host's proposal;
  /// content beyond it clips. A one-shot render keeps its natural extent (the
  /// set B layout pins rely on it), held at the surface cap.
  @Test func interactiveSurfaceNeverExceedsTheHostProposal() throws {
    func rows() -> some View {
      VStack(alignment: .leading, spacing: 0) {
        ForEach(0..<100, id: \.self) { Text("row \($0)") }
      }
    }
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("setCSurface", "interactive"),
      size: .init(width: 20, height: 4)
    ) { rows() }
    defer { harness.shutdown() }
    let presented = harness.frame.split(separator: "\n", omittingEmptySubsequences: false)
    #expect(presented.count == 4)
    #expect(presented.first?.hasPrefix("row 0") == true)
    let snapshot = DefaultRenderer().render(
      rows(), context: .init(identity: testIdentity("setCSurface", "rows")),
      proposal: .init(width: 20, height: 4)
    ).rasterSurface
    #expect(snapshot.size == CellSize(width: 20, height: 100))
    let wide = DefaultRenderer().render(
      Text("a").padding(.leading, Int.max),
      context: .init(identity: testIdentity("setCSurface", "wide")),
      proposal: .init(width: 20, height: 4)
    ).rasterSurface
    #expect(wide.size == CellSize(width: Rasterizer.maximumSurfaceExtent, height: 4))
  }

  /// STUI-796: an unproposed dimension keeps its natural extent below the
  /// documented bound and never allocates beyond it.
  @Test func unproposedRasterSurfaceKeepsNaturalExtentUpToTheBound() {
    let natural = DefaultRenderer().render(
      VStack(alignment: .leading, spacing: 0) {
        ForEach(0..<100, id: \.self) { Text("row \($0)") }
      }, context: .init(identity: testIdentity("setCSurface", "natural"))
    ).rasterSurface
    #expect(natural.size == CellSize(width: 6, height: 100))
    let tall = DefaultRenderer().render(
      Rectangle().fill(Color.red).frame(width: 1, height: Int.max),
      context: .init(identity: testIdentity("setCSurface", "tall"))
    ).rasterSurface
    #expect(tall.size == CellSize(width: 1, height: Rasterizer.maximumSurfaceExtent))
    let far = DefaultRenderer().render(
      Text("a").padding(.top, Int.max),
      context: .init(identity: testIdentity("setCSurface", "far"))
    ).rasterSurface
    #expect(far.size == CellSize(width: 1, height: Rasterizer.maximumSurfaceExtent))
    // A child offset past the cap cannot be shown, so it does not size the
    // surface; the offset view keeps its own one cell.
    let offscreen = DefaultRenderer().render(
      Text("a").offset(x: Int.max),
      context: .init(identity: testIdentity("setCSurface", "offscreen"))
    ).rasterSurface
    #expect(offscreen.size == CellSize(width: 1, height: 1))
    // The sizing rule, without allocating the largest surfaces it allows.
    #expect(
      Rasterizer.boundedSurfaceSize(.init(width: .max, height: .max), maximum: nil)
        == CellSize(width: Rasterizer.maximumSurfaceExtent, height: 16))
    #expect(
      Rasterizer.boundedSurfaceSize(.init(width: 120, height: 50_000), maximum: nil)
        == CellSize(width: 120, height: Rasterizer.maximumSurfaceCellCount / 120))
    #expect(
      Rasterizer.boundedSurfaceSize(
        .init(width: 40, height: 10_002), maximum: .init(width: 40, height: 16))
        == CellSize(width: 40, height: 16))
    #expect(
      Rasterizer.boundedSurfaceSize(.init(width: 80, height: 24), maximum: nil)
        == CellSize(width: 80, height: 24))
  }

  /// STUI-796's acceptance: a menu far taller than the terminal presents a
  /// 40×16 surface at 40×16. Before the bound, 100 items presented 102 rows.
  /// The 10,000-item form of the acceptance passes too but takes minutes in a
  /// debug build, so the committed case uses 300 items (wave-4 FW-I evidence).
  @Test func tallMenuPresentsTheTerminalSize() throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("setCSurface", "menu"),
      size: .init(width: 40, height: 16)
    ) {
      Menu("Commands") {
        ForEach(0..<300, id: \.self) { Text("Item \($0)") }
      }
    }
    defer { harness.shutdown() }
    let frame = try harness.clickText("Commands")
    #expect(frame.contains("Item 0"))
    let rows = frame.split(separator: "\n", omittingEmptySubsequences: false)
    #expect(rows.count == 16)
  }

  // MARK: - Wave 4 FW-M regressions (STUI-1333)

  /// STUI-1333: a lazy stack lays out an extreme spacing exactly as its eager
  /// twin does (FW-I repaired the eager stack's sums): the same frame and the
  /// same measured size, in both axes. The in-range spacings are the controls
  /// that make the twin a valid oracle.
  @Test(arguments: [Int.max, Int.min, Int.max / 2, 0, 1], [false, true])
  func lazyStackMatchesEagerTwinAtExtremeSpacing(spacing: Int, horizontal: Bool) {
    func render(_ view: some View) -> RenderResult {
      DefaultRenderer().render(
        view, context: .init(identity: testIdentity("setCLazyTwin")),
        proposal: .init(width: 20, height: 6))
    }
    let lazy =
      horizontal
      ? render(AnyView(LazyHStack(spacing: spacing) { setCTwinRows() }))
      : render(AnyView(LazyVStack(spacing: spacing) { setCTwinRows() }))
    let eager =
      horizontal
      ? render(AnyView(HStack(spacing: spacing) { setCTwinRows() }))
      : render(AnyView(VStack(spacing: spacing) { setCTwinRows() }))
    #expect(lazy.rasterSurface.lines == eager.rasterSurface.lines)
    #expect(lazy.measuredTree.measuredSize == eager.measuredTree.measuredSize)
  }

  /// STUI-1333: windowed and exhaustive lazy stacks with an extreme spacing or
  /// extreme row geometry render inside a scroll view and take wheel, click,
  /// page, End and Home input. The interactive surface stays the host's size,
  /// and an extreme spacing still shows the first row at the top.
  @Test(arguments: SetCExtremeLazyStack.allCases)
  func extremeLazyStackScrollsInsideAScrollView(_ shape: SetCExtremeLazyStack) throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("setCLazy", "\(shape)"),
      size: .init(width: 20, height: 6)
    ) { shape.view }
    defer { harness.shutdown() }
    if let prefix = shape.firstFramePrefix {
      #expect(harness.frame.hasPrefix(prefix), "\(harness.frame)")
    }
    var frames = [harness.frame]
    frames.append(try harness.scrollPointer(at: .init(x: 1, y: 1), deltaX: 2, deltaY: 3))
    frames.append(try harness.click(.init(x: 1, y: 0)))
    for key in [KeyPress(.pageDown), KeyPress(.end), KeyPress(.pageUp), KeyPress(.home)] {
      frames.append(try harness.pressKey(key))
    }
    frames.append(try harness.scrollPointer(at: .init(x: 1, y: 1), deltaX: -2, deltaY: -3))
    for frame in frames {
      #expect(frame.split(separator: "\n", omittingEmptySubsequences: false).count == 6)
    }
  }

  /// STUI-1333: `scrollTo` targets in a lazy stack whose offsets saturate
  /// resolve without trapping, and scrolling back to the first row shows it.
  @Test(arguments: [true, false])
  func scrollToInsideSaturatedLazyStack(tallRows: Bool) throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("setCLazyScrollTo", "\(tallRows)"),
      size: .init(width: 20, height: 8)
    ) {
      ScrollViewReader { proxy in
        VStack(alignment: .leading, spacing: 0) {
          HStack {
            Button("last") { proxy.scrollTo(99, anchor: .top) }
            Button("first") { proxy.scrollTo(0, anchor: .top) }
          }
          ScrollView {
            LazyVStack(alignment: .leading, spacing: tallRows ? 0 : Int.max) {
              ForEach(0..<100, id: \.self) { row in
                Text("row \(row)")
                  .frame(height: tallRows ? Int.max : 1, alignment: .top)
                  .id(row)
              }
            }
          }
        }
      }
    }
    defer { harness.shutdown() }
    #expect(harness.frame.contains("row 0"))
    _ = try harness.clickText("last")
    let back = try harness.clickText("first")
    #expect(back.contains("row 0"), "\(back)")
  }

  /// STUI-1333: a List or Table row measured at an extreme height renders,
  /// takes selection, page, End and wheel input, and keeps the host-sized
  /// surface, hosted directly, inside a scroll view, eager or indexed.
  @Test(arguments: SetCExtremeCollection.allCases)
  func extremeCollectionRowRenders(_ shape: SetCExtremeCollection) throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("setCCollection", "\(shape)"),
      size: .init(width: 20, height: 8)
    ) { shape.view }
    defer { harness.shutdown() }
    var frames = [harness.frame]
    frames.append(try harness.click(.init(x: 2, y: 2)))
    for key in shape.keys {
      frames.append(try harness.pressKey(key))
    }
    frames.append(try harness.scrollPointer(at: .init(x: 2, y: 2), deltaY: 3))
    frames.append(try harness.scrollPointer(at: .init(x: 2, y: 2), deltaY: -3))
    frames.append(try harness.render())
    for frame in frames {
      #expect(frame.split(separator: "\n", omittingEmptySubsequences: false).count == 8)
    }
  }

  /// STUI-1333: `scrollTo` across rows framed at `Int.max`, or whose heights
  /// sum past it, resolves in a List and a Table on a host-sized surface.
  /// Scrolling back to the first row shows it whenever the content's extent
  /// is representable (twenty rows of 10^12 cells). Past `Int.max` every
  /// later row starts at the saturated line, so the round trip is not
  /// asserted there (wave-4 FW-M evidence, oracle note O5).
  @Test(arguments: [false, true], [Int.max, Int.max / 4, 1_000_000_000_000])
  func scrollToAcrossExtremeCollectionRows(table: Bool, tall: Int) throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("setCCollectionScrollTo", "\(table)"),
      size: .init(width: 20, height: 10)
    ) {
      ScrollViewReader { proxy in
        VStack(alignment: .leading, spacing: 0) {
          HStack {
            Button("last") { proxy.scrollTo(19) }
            Button("first") { proxy.scrollTo(0) }
          }
          if table {
            Table(Array(0..<20), id: \.self, columns: [TableColumn("Name", width: 12)]) { row in
              Text("row \(row)").frame(height: tall, alignment: .top).id(row)
            }
          } else {
            List {
              ForEach(0..<20, id: \.self) { row in
                Text("row \(row)").frame(height: tall, alignment: .top).id(row)
              }
            }
          }
        }
      }
    }
    defer { harness.shutdown() }
    #expect(harness.frame.contains("row 0"), "\(harness.frame)")
    let last = try harness.clickText("last")
    let back = try harness.clickText("first")
    for frame in [last, back] {
      #expect(frame.split(separator: "\n", omittingEmptySubsequences: false).count == 10)
    }
    if !tall.multipliedReportingOverflow(by: 20).overflow {
      #expect(last.contains("row 19"), "\(last)")
      #expect(back.contains("row 0"), "\(back)")
    }
  }

  /// STUI-1333: a row taller than the viewport by an extreme amount is shown
  /// and selected exactly as one taller by an in-range amount: the same first
  /// frame, and the same selections under arrow keys. Rows are selected by
  /// index, so saturated heights below the viewport cannot change them.
  @Test(arguments: [false, true])
  func extremeTallRowMatchesInRangeTallRow(table: Bool) throws {
    func run(tall: Int) throws -> (frame: String, selections: [Int?]) {
      let box = SetCSelectionBox()
      let harness = try StressRuntimeHarness(
        rootIdentity: testIdentity("setCTallRow", "\(table)"),
        size: .init(width: 20, height: 8)
      ) { setCTallRowCollection(table: table, tall: tall, box: box) }
      defer { harness.shutdown() }
      let frame = harness.frame
      _ = try harness.clickText("row 0")
      var selections = [box.selection]
      for _ in 0..<3 {
        _ = try harness.pressKey(.init(.arrowDown))
        selections.append(box.selection)
      }
      _ = try harness.pressKey(.init(.arrowUp))
      selections.append(box.selection)
      return (frame, selections)
    }
    let extreme = try run(tall: Int.max)
    let inRange = try run(tall: 100)
    #expect(extreme.frame == inRange.frame)
    #expect(extreme.selections == inRange.selections)
    #expect(extreme.selections == [0, 1, 2, 3, 2])
  }

  /// STUI-1333: directional focus moves to and from an automatic focus target
  /// at an extreme offset, position or frame exactly as to a distant twin.
  /// Native-style activation-only buttons use Tab; custom focusable content
  /// exercises the directional geometry fallback (STUI-1524).
  @Test(arguments: SetCFarFocus.allCases)
  func directionalFocusReachesExtremeGeometryLikeADistantTwin(_ shape: SetCFarFocus) throws {
    func run(extreme: Bool) throws -> [Identity?] {
      let harness = try StressRuntimeHarness(
        rootIdentity: testIdentity("setCFarFocus", "\(shape)"),
        size: .init(width: 20, height: 6)
      ) { shape.view(extreme: extreme) }
      defer { harness.shutdown() }
      _ = try harness.pressKey(.init(.tab))
      var focused = [harness.runLoop.focusTracker.currentFocusIdentity]
      for key in shape.keys {
        _ = try harness.pressKey(.init(key))
        focused.append(harness.runLoop.focusTracker.currentFocusIdentity)
      }
      return focused
    }
    let extreme = try run(extreme: true)
    #expect(extreme == (try run(extreme: false)))
    #expect(Set(extreme.compactMap { $0 }).count >= 2, "focus never moved: \(extreme)")
  }

  /// STUI-1333: a click inside a focusable region framed at `Int.max` that
  /// holds a smaller focusable descendant under the click leaves focus to the
  /// descendant, as the region's 10,000-cell twin does; a click outside the
  /// descendant focuses the region in both.
  @Test func clickFocusOnExtremeRegionMatchesDistantTwin() throws {
    func run(extent: Int) throws -> [Identity?] {
      let harness = try StressRuntimeHarness(
        rootIdentity: testIdentity("setCClickFocus"),
        size: .init(width: 20, height: 6)
      ) {
        VStack(alignment: .leading, spacing: 0) {
          Text("inner").focusable()
        }
        .frame(width: extent, height: extent, alignment: .topLeading)
        .focusable()
        .frame(width: 20, height: 6, alignment: .topLeading)
      }
      defer { harness.shutdown() }
      var focused: [Identity?] = []
      for point in [Point(x: 1, y: 0), Point(x: 8, y: 3), Point(x: 2, y: 0)] {
        _ = try harness.click(point)
        focused.append(harness.runLoop.focusTracker.currentFocusIdentity)
      }
      return focused
    }
    let extreme = try run(extent: Int.max)
    #expect(extreme == (try run(extent: 10_000)))
  }

  /// STUI-1333: scrolling content that holds a saturated coordinate places it
  /// afresh instead of translating the reused placement, so production and
  /// the DEBUG layout shadow agree (the shadow oracle asserts on divergence).
  @Test(arguments: [false, true])
  func scrolledSaturatedContentMatchesAFreshPlacement(list: Bool) throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("setCSaturatedScroll", "\(list)"),
      size: .init(width: 20, height: 8)
    ) {
      ScrollView {
        if list {
          List {
            Text("a").padding(Int.max)
            Text("b")
          }
          .frame(height: Int.max)
        } else {
          VStack {
            Text("x")
            Text("a").padding(Int.max)
            Text("b")
          }
        }
      }
    }
    defer { harness.shutdown() }
    for delta in [3, -2, 1] {
      let frame = try harness.scrollPointer(at: .init(x: 1, y: 1), deltaY: delta)
      #expect(frame.split(separator: "\n", omittingEmptySubsequences: false).count == 8)
    }
  }
}

/// The far placements STUI-777 names, each beside a distant twin that paints
/// the same (nothing) without saturating.
enum SetCExtremePlacement: CaseIterable, Sendable, CustomTestStringConvertible {
  case offsetMinX, offsetMax, offsetMin, positionMax, positionMin

  var testDescription: String { "\(self)" }

  var isPositive: Bool { self == .offsetMax || self == .positionMax }

  @MainActor
  func view(extreme: Bool) -> AnyView {
    let far = 10_000
    let button = Button("a") {}
    switch self {
    case .offsetMinX:
      return AnyView(button.offset(x: extreme ? .min : -far))
    case .offsetMax:
      return AnyView(button.offset(x: extreme ? .max : far, y: extreme ? .max : far))
    case .offsetMin:
      return AnyView(button.offset(x: extreme ? .min : -far, y: extreme ? .min : -far))
    case .positionMax:
      return AnyView(button.position(x: extreme ? .max : far, y: extreme ? .max : far))
    case .positionMin:
      return AnyView(button.position(x: extreme ? .min : -far, y: extreme ? .min : -far))
    }
  }
}

@MainActor
private func setCOriginParent<V: View>(_ content: V) -> some View {
  VStack(alignment: .leading, spacing: 0) {
    Text("top")
    HStack(spacing: 1) {
      Text("L")
      content
      Text("R")
    }
    Text("bottom")
  }
  .padding(1)
}

@MainActor
private func setCOriginParentFrame(
  _ placement: SetCExtremePlacement,
  extreme: Bool
) throws -> (frame: String, semantics: SemanticSnapshot) {
  let harness = try StressRuntimeHarness(
    rootIdentity: testIdentity("setCOrigin", "\(placement)"),
    size: .init(width: 20, height: 6)
  ) { setCOriginParent(placement.view(extreme: extreme)) }
  defer { harness.shutdown() }
  return (harness.frame, harness.runLoop.routingSemanticSnapshot)
}

@MainActor
private func setCExtremeLayoutArgument(_ index: Int) -> AnyView {
  switch index {
  case 0: AnyView(Text("a").padding(Int.max))
  case 1: AnyView(Text("a").padding(Int.min))
  case 2: AnyView(Text("a").padding(.leading, Int.max).padding(.top, Int.max))
  case 3: AnyView(Text("a").padding(Int.max).padding(Int.max))
  case 4:
    AnyView(
      HStack(spacing: Int.max) {
        Text("a")
        Text("b")
      })
  case 5:
    AnyView(
      VStack(spacing: Int.min) {
        Text("a")
        Text("b")
      })
  case 6: AnyView(Text("a").frame(width: Int.max, height: Int.max))
  case 7:
    AnyView(
      VStack {
        Spacer(minLength: Int.max)
        Text("a")
      })
  case 8: AnyView(Text("a").safeAreaPadding(Int.max))
  case 9: AnyView(Text("a").safeAreaInset(edge: .leading, spacing: Int.max) { Text("b") })
  default:
    AnyView(
      Text("a").padding(.trailing, Int.max).border(style: .single, placement: .outset, sides: .all))
  }
}

private struct SetCShareStack<Content: View>: View {
  let horizontal: Bool
  @ViewBuilder let content: Content

  var body: some View {
    if horizontal {
      HStack(spacing: 0) { content }
    } else {
      VStack(spacing: 0) { content }
    }
  }
}

private func setCFind(_ identity: Identity, in node: PlacedNode) -> PlacedNode? {
  if node.identity == identity { return node }
  for child in node.children {
    if let found = setCFind(identity, in: child) { return found }
  }
  return nil
}

private struct SetCBoundsRow: Identifiable, Sendable {
  var id: Int
}

@MainActor
private func setCBoundsLines<V: View>(_ view: V, _ name: String) -> [String] {
  DefaultRenderer().render(
    view, context: .init(identity: testIdentity("setCBounds", name)),
    proposal: .init(width: 20, height: 4)
  ).rasterSurface.lines
}

@MainActor
@ViewBuilder
private func setCTwinRows() -> some View {
  Text("a")
  Text("bb")
  Text("c")
}

@MainActor
private func setCLazyRows(_ count: Int = 100) -> some View {
  ForEach(0..<count, id: \.self) { Text("row \($0)") }
}

/// Lazy stacks whose windowed or exhaustive arithmetic overflowed (STUI-1333).
enum SetCExtremeLazyStack: CaseIterable, Sendable, CustomTestStringConvertible {
  case spacingMax, spacingMin, horizontalSpacingMax, horizontalSpacingMin, spacingSumOverflows
  case rowPaddingMax, rowFrameHeightMax, rowMinHeightMax, rowPaddingMin, rowTopPaddingMax
  case horizontalRowPaddingMax, stackPaddingMax, stackTopPaddingMax, coldEstimateSpacingMax
  case nestedSpacingMax, positionedRows, rowHeightsSumOverflow

  var testDescription: String { "\(self)" }

  /// How the first frame starts: an extreme spacing still shows the first
  /// row at the top. An `Int.min` spacing overlaps every later row onto the
  /// first at an `Int.min` offset and paints what its eager twin paints
  /// (`lazyStackMatchesEagerTwinAtExtremeSpacing`), which is nothing.
  var firstFramePrefix: String? {
    switch self {
    case .spacingMax, .horizontalSpacingMax, .spacingSumOverflows, .rowHeightsSumOverflow: "row 0"
    case .coldEstimateSpacingMax: "header\nrow 0"
    default: nil
    }
  }

  @MainActor
  var view: AnyView {
    switch self {
    case .spacingMax:
      AnyView(ScrollView { LazyVStack(alignment: .leading, spacing: Int.max) { setCLazyRows() } })
    case .spacingMin:
      AnyView(ScrollView { LazyVStack(alignment: .leading, spacing: Int.min) { setCLazyRows() } })
    case .horizontalSpacingMax:
      AnyView(ScrollView(.horizontal) { LazyHStack(spacing: Int.max) { setCLazyRows() } })
    case .horizontalSpacingMin:
      AnyView(ScrollView(.horizontal) { LazyHStack(spacing: Int.min) { setCLazyRows() } })
    case .spacingSumOverflows:
      AnyView(
        ScrollView { LazyVStack(alignment: .leading, spacing: Int.max / 50) { setCLazyRows() } })
    case .rowPaddingMax:
      AnyView(
        ScrollView {
          LazyVStack { ForEach(0..<100, id: \.self) { Text("row \($0)").padding(Int.max) } }
        })
    case .rowFrameHeightMax:
      AnyView(
        ScrollView {
          LazyVStack {
            ForEach(0..<100, id: \.self) { Text("row \($0)").frame(height: Int.max) }
          }
        })
    case .rowMinHeightMax:
      AnyView(
        ScrollView {
          LazyVStack {
            ForEach(0..<100, id: \.self) { Text("row \($0)").frame(minHeight: .finite(Int.max)) }
          }
        })
    case .rowPaddingMin:
      AnyView(
        ScrollView {
          LazyVStack { ForEach(0..<100, id: \.self) { Text("row \($0)").padding(Int.min) } }
        })
    case .rowTopPaddingMax:
      AnyView(
        ScrollView {
          LazyVStack {
            ForEach(0..<100, id: \.self) { Text("row \($0)").padding(.top, Int.max) }
          }
        })
    case .horizontalRowPaddingMax:
      AnyView(
        ScrollView(.horizontal) {
          LazyHStack { ForEach(0..<100, id: \.self) { Text("r\($0)").padding(Int.max) } }
        })
    case .stackPaddingMax:
      AnyView(ScrollView { LazyVStack { setCLazyRows() }.padding(Int.max) })
    case .stackTopPaddingMax:
      AnyView(ScrollView { LazyVStack { setCLazyRows() }.padding(.top, Int.max) })
    case .coldEstimateSpacingMax:
      AnyView(
        VStack(alignment: .leading, spacing: 0) {
          Text("header")
          ScrollView { LazyVStack(alignment: .leading, spacing: Int.max) { setCLazyRows() } }
        })
    case .nestedSpacingMax:
      AnyView(
        ScrollView {
          LazyVStack(spacing: Int.max) {
            ForEach(0..<10, id: \.self) { row in
              LazyHStack(spacing: Int.max) {
                ForEach(0..<10, id: \.self) { Text("\(row).\($0)") }
              }
            }
          }
        })
    case .positionedRows:
      AnyView(
        ScrollView {
          LazyVStack {
            ForEach(0..<100, id: \.self) { row in
              Text("row \(row)").offset(y: row.isMultiple(of: 2) ? Int.max : Int.min)
            }
          }
        })
    case .rowHeightsSumOverflow:
      AnyView(
        ScrollView {
          LazyVStack(alignment: .leading) {
            ForEach(0..<100, id: \.self) { row in
              Text("row \(row)").frame(height: Int.max / 4, alignment: .top)
            }
          }
        })
    }
  }
}

/// Lists and tables with a row measured at an extreme height (STUI-1333).
enum SetCExtremeCollection: CaseIterable, Sendable, CustomTestStringConvertible {
  case listRowPaddingMax, listRowFrameHeightMax, listRowTopPaddingMax, scrolledList
  case eagerList, scrolledEagerList, sectionHeaderPaddingMax, listPaddingMax, listOfButtons
  case tableRowPaddingMax, tableRowFrameHeightMax, scrolledTable, eagerTable, scrolledEagerTable
  case listRowsSumOverflow, eagerListRowsSumOverflow, tableRowsSumOverflow

  var testDescription: String { "\(self)" }

  /// A table in a scroll view has a frame as high as its saturated content, so
  /// each frame paints, damages and translates its tall row up to
  /// the raster's 65,536-row cap (a debug frame takes about a second); two
  /// keys keep the case inside the test budget.
  var keys: [KeyPress] {
    switch self {
    case .scrolledTable, .scrolledEagerTable: [KeyPress(.arrowDown), KeyPress(.end)]
    default:
      [
        KeyPress(.arrowDown), KeyPress(.pageDown), KeyPress(.end), KeyPress(.pageUp),
        KeyPress(.tab),
      ]
    }
  }

  @MainActor
  var view: AnyView {
    func rows(_ modify: @escaping @MainActor (Text) -> AnyView) -> some View {
      ForEach(0..<30, id: \.self) { modify(Text("row \($0)")).tag($0) }
    }
    func table(_ modify: @escaping @MainActor (Text) -> AnyView) -> some View {
      Table(Array(0..<30), id: \.self, columns: [TableColumn("Name", width: 12)]) { row in
        modify(Text("row\(row)"))
      }
    }
    let selection = Binding<Int?>(get: { nil }, set: { _ in })
    switch self {
    case .listRowPaddingMax:
      return AnyView(List(selection: selection) { rows { AnyView($0.padding(Int.max)) } })
    case .listRowFrameHeightMax:
      return AnyView(List(selection: selection) { rows { AnyView($0.frame(height: Int.max)) } })
    case .listRowTopPaddingMax:
      return AnyView(List(selection: selection) { rows { AnyView($0.padding(.top, Int.max)) } })
    case .scrolledList:
      return AnyView(
        ScrollView { List { rows { AnyView($0.padding(Int.max)) } }.frame(height: Int.max) })
    case .eagerList:
      return AnyView(
        List {
          Text("a").padding(Int.max)
          Text("b")
          Text("c").frame(height: Int.max)
        })
    case .scrolledEagerList:
      return AnyView(
        ScrollView {
          List {
            Text("a").padding(Int.max)
            Text("b")
          }.frame(height: Int.max)
        })
    case .sectionHeaderPaddingMax:
      return AnyView(
        List {
          Section {
            ForEach(0..<10, id: \.self) { Text("row \($0)") }
          } header: {
            Text("head").padding(Int.max)
          }
        })
    case .listPaddingMax:
      return AnyView(List { ForEach(0..<30, id: \.self) { Text("row \($0)") } }.padding(Int.max))
    case .listOfButtons:
      return AnyView(
        List { ForEach(0..<20, id: \.self) { row in Button("b\(row)") {}.padding(Int.max) } })
    case .tableRowPaddingMax:
      return AnyView(table { AnyView($0.padding(Int.max)) })
    case .tableRowFrameHeightMax:
      return AnyView(table { AnyView($0.frame(height: Int.max)) })
    case .scrolledTable:
      return AnyView(
        ScrollView { table { AnyView($0.padding(Int.max)) }.frame(height: Int.max) })
    case .eagerTable:
      return AnyView(
        Table(columns: [TableColumn("A", width: 6), TableColumn("B", width: 6)]) {
          TableRow {
            Text("a").padding(Int.max)
            Text("b")
          }
          TableRow {
            Text("c")
            Text("d").frame(height: Int.max)
          }
        })
    case .scrolledEagerTable:
      return AnyView(
        ScrollView {
          Table(columns: [TableColumn("A", width: 6)]) {
            TableRow { Text("a").padding(Int.max) }
            TableRow { Text("b") }
          }.frame(height: Int.max)
        })
    // Each row is in range; their heights sum past `Int.max`.
    case .listRowsSumOverflow:
      return AnyView(
        List(selection: selection) {
          rows { AnyView($0.frame(height: Int.max / 4, alignment: .top)) }
        })
    case .eagerListRowsSumOverflow:
      return AnyView(
        VStack {
          List {
            Text("a").frame(height: Int.max / 4, alignment: .top)
            Text("b").frame(height: Int.max / 4, alignment: .top)
            Text("c").frame(height: Int.max / 4, alignment: .top)
            Text("d").frame(height: Int.max / 4, alignment: .top)
            Text("e").frame(height: Int.max / 4, alignment: .top)
          }
        })
    case .tableRowsSumOverflow:
      return AnyView(table { AnyView($0.frame(height: Int.max / 4, alignment: .top)) })
    }
  }
}

@MainActor
private final class SetCSelectionBox {
  var selection: Int?
  var binding: Binding<Int?> {
    Binding(get: { self.selection }, set: { self.selection = $0 })
  }
}

@MainActor
private func setCTallRowCollection(table: Bool, tall: Int, box: SetCSelectionBox) -> AnyView {
  if table {
    return AnyView(
      Table(
        Array(0..<10), id: \.self, selection: box.binding,
        columns: [TableColumn("Name", width: 12)]
      ) { row in
        Text("row \(row)").padding(.bottom, row == 1 ? tall : 0)
      })
  }
  return AnyView(
    List(selection: box.binding) {
      ForEach(0..<10, id: \.self) { row in
        Text("row \(row)").padding(.bottom, row == 1 ? tall : 0).tag(row)
      }
    })
}

/// Buttons at extreme geometry, each beside a distant twin (STUI-1333).
enum SetCFarFocus: CaseIterable, Sendable, CustomTestStringConvertible {
  case rightToOffsetMaxX, leftToOffsetMinX, downToOffsetMaxY, upToPositionMin, acrossFrameMax
  case mixedOffsets

  var testDescription: String { "\(self)" }

  var keys: [Key] {
    switch self {
    case .rightToOffsetMaxX: [.arrowRight, .arrowLeft, .arrowRight]
    case .leftToOffsetMinX: [.arrowLeft, .arrowRight, .arrowLeft]
    case .downToOffsetMaxY: [.arrowDown, .arrowUp, .arrowDown]
    case .upToPositionMin: [.arrowUp, .arrowLeft, .arrowDown, .arrowRight]
    case .acrossFrameMax: [.arrowRight, .arrowRight, .arrowLeft, .arrowDown, .arrowUp]
    case .mixedOffsets: [.arrowLeft, .arrowLeft, .arrowRight, .arrowRight, .arrowUp, .arrowDown]
    }
  }

  @MainActor
  func view(extreme: Bool) -> AnyView {
    let far = 10_000
    switch self {
    case .rightToOffsetMaxX:
      return AnyView(
        HStack {
          Text("a").focusable()
          Text("b").focusable().offset(x: extreme ? .max : far)
        })
    case .leftToOffsetMinX:
      return AnyView(
        HStack {
          Text("a").focusable()
          Text("b").focusable().offset(x: extreme ? .min : -far)
        })
    case .downToOffsetMaxY:
      return AnyView(
        VStack {
          Text("a").focusable()
          Text("b").focusable().offset(y: extreme ? .max : far)
        })
    case .upToPositionMin:
      return AnyView(
        VStack {
          Text("a").focusable()
          Text("b").focusable().position(x: extreme ? .min : -far, y: extreme ? .min : -far)
        })
    case .acrossFrameMax:
      return AnyView(
        HStack {
          Text("a").focusable()
          Text("b").focusable().frame(width: extreme ? .max : far, height: extreme ? .max : far)
          Text("c").focusable()
        })
    case .mixedOffsets:
      return AnyView(
        HStack {
          Text("a").focusable().offset(x: extreme ? .max : far, y: extreme ? .max : far)
          Text("b").focusable().offset(x: extreme ? .min : -far, y: extreme ? .min : -far)
          Text("c").focusable()
        })
    }
  }
}
