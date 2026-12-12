import Testing

@testable import SwiftTUICore

/// The rows of a windowed list among its items, and the lines of both.
struct CollectionItemPlacesTests {
  /// Items of kinds that an ordinary array could hold, and some that only an
  /// odd content makes: no item at all, no row, and section items side by side.
  private static let contents: [[ListItemPayload.Kind]] = [
    [],
    [.header],
    [.row, .row, .row],
    [.header, .row, .row, .footer],
    [.header, .footer, .sectionBreak, .sectionBreak, .header, .row],
    [.row, .sectionBreak, .row, .row, .footer, .sectionBreak, .header, .header, .row, .footer],
    [.sectionBreak, .row, .sectionBreak],
  ]

  private func sectionItems(in kinds: [ListItemPayload.Kind]) -> ListSectionItems {
    var items = ListSectionItems()
    for (index, kind) in kinds.enumerated() where kind != .row {
      items.append(.init(kind: kind, text: "\(index)"), at: index)
    }
    return items
  }

  @Test("rows and items lead to each other", arguments: Self.contents)
  func rowsAndItemsLeadToEachOther(kinds: [ListItemPayload.Kind]) {
    let places = sectionItems(in: kinds).places
    let rows = kinds.indices.filter { kinds[$0] == .row }
    #expect(rows.indices.map(places.itemIndex(ofRow:)) == rows)
    #expect(kinds.indices.map(places.rowIndex(ofItem:)) == kinds.indices.map(rows.firstIndex(of:)))
    for lower in 0...kinds.count {
      for upper in lower...kinds.count {
        #expect(places.rows(inItems: lower..<upper).count == rows.count { (lower..<upper) ~= $0 })
      }
    }
  }

  @Test(
    "the section items say what stands at an item and in which section", arguments: Self.contents)
  func sectionItemsNameTheirSection(kinds: [ListItemPayload.Kind]) {
    let items = sectionItems(in: kinds)
    #expect(kinds.indices.map { items[$0]?.kind ?? .row } == kinds)
    let ranges = items.sectionRanges(itemCount: kinds.count)
    #expect(ranges.flatMap(Array.init) == kinds.indices.filter { kinds[$0] != .sectionBreak })
    for (range, next) in zip(ranges, ranges.dropFirst()) {
      #expect(items.sectionIndex(ofItem: range.lowerBound) != nil)
      #expect(
        items.sectionIndex(ofItem: range.lowerBound) != items.sectionIndex(ofItem: next.lowerBound))
    }
    for range in ranges {
      #expect(Set(range.map(items.sectionIndex(ofItem:))).count == 1)
    }
  }

  /// The geometry of a list that has an entry for each item gives the same
  /// answers: the lines of its rows are measured one by one.
  @Test("the geometry of rows among section items", arguments: Self.contents, [1, 2])
  func geometryMatchesMeasuredLines(kinds: [ListItemPayload.Kind], span: Int) {
    let items = sectionItems(in: kinds)
    let heights = [0: 2, 3: 4, 5: 1]
    var cursor = 0
    var rowRanges: [Range<Int>] = []
    for (index, kind) in kinds.enumerated() {
      let height = heights[index] ?? 1
      if kind == .row { rowRanges.append(cursor..<(cursor + height)) }
      cursor += height
      if span == 2, kind == .row, index + 1 < kinds.count, kinds[index + 1] == .row { cursor += 1 }
    }
    let measured = CollectionScrollGeometry(rowRanges: rowRanges, displayLineCount: cursor)
    let geometry = CollectionScrollGeometry(
      rowCount: rowRanges.count, rowSpan: span, rowHeights: heights,
      hiddenSeparators: items.itemsWithoutSeparator, places: items.places)
    #expect(geometry.rowCount == measured.rowCount)
    #expect(geometry.items.rowCount == kinds.count)
    #expect(geometry.displayLineCount == measured.displayLineCount)
    for row in rowRanges.indices {
      #expect(geometry.lineRange(forRow: row) == measured.lineRange(forRow: row))
    }
    for line in 0...max(1, cursor) {
      #expect(geometry.row(atOrAfterLine: line) == measured.row(atOrAfterLine: line))
      #expect(geometry.row(atOrBeforeLine: line) == measured.row(atOrBeforeLine: line))
    }
  }
}
