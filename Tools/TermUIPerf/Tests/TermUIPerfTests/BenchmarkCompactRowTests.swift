import SwiftTUI
import Testing

@testable import TermUIPerf

/// The benchmark's settle markers can survive even when borders hide the workload.
@MainActor
struct BenchmarkCompactRowTests {
  @Test("the gallery paints all 24 label/value pairs below the tab strip")
  func gallery() throws {
    let lines = render(GalleryTabSwitchScenario().makeColdRoot(), width: 100, height: 36)
    let rows = lines.dropFirst(4).prefix(24)
    try #require(rows.count == 24)
    for (index, row) in rows.enumerated() {
      #expect(row.count == 100)
      #expect(row.hasPrefix("│t0 row \(index) "))
      #expect(row.hasSuffix(" v\(index)│"))
    }
  }

  @Test("static reuse grids paint complete rows without vertical gaps")
  func grids() {
    let memo = render(MemoEquatableBoundaryScenario().makeColdRoot(), width: 80, height: 48)
    let canvas = render(
      PerfCanvasReuseProbeView(rowCount: 6, columnCount: 4), width: 80, height: 40)
    let narrow = render(
      PerfNarrowInvalidationProbeView(rowCount: 6, columnCount: 4), width: 80, height: 40)
    // One leading pad, count and button, then four extra rows for the Canvas.
    #expect(Array(memo.dropFirst(3).prefix(18)) == grid(rows: 18, columns: 8))
    #expect(Array(canvas.dropFirst(7).prefix(6)) == grid(rows: 6, columns: 4))
    #expect(Array(narrow.dropFirst(3).prefix(6)) == grid(rows: 6, columns: 4))
  }

  @Test("the editing field keeps an interior row even with a tall form", arguments: [24, 64])
  func editing(rows: Int) throws {
    let lines = render(PerfTextEditingView(treeRows: rows), width: 100, height: 36)
    try #require(lines.count >= 36)
    #expect(lines[4].hasPrefix(" │perf-input "))
    #expect(lines[4].hasSuffix("│"))
    if rows == 24 {
      #expect(lines.count == 36)
      for index in 0..<rows {
        let row = lines[index + 7]
        #expect(row.hasPrefix(" │form field \(index) "))
        #expect(row.hasSuffix(" value \(index * 7)│"))
      }
    }
  }

  private func grid(rows: Int, columns: Int) -> [String] {
    (0..<rows).map { row in
      (0..<columns).map { " │r\(row)c\($0)│" }.joined()
    }
  }

  private func render(_ content: some View, width: Int, height: Int) -> [String] {
    let result = DefaultRenderer().render(content, proposal: .init(width: width, height: height))
    #expect(
      !result.diagnostics.runtime.issues.contains {
        $0.typedCode == .Layout.insetBorderOccludesContent
      }
    )
    return result.rasterSurface.lines
  }
}
