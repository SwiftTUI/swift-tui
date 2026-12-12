/// Which items of a windowed list are rows.
///
/// Layout counts the items of a list: it realizes, measures and places them,
/// and the headers, the footers and the breaks of sections are items too.
/// Selection, navigation and scroll anchors count rows.
package struct CollectionItemPlaces: Equatable, Sendable {
  /// The items that are no rows, in order.
  package private(set) var others: [Int] = []

  package init() {}

  /// Adds an item that is no row. It stands after the ones already here.
  package mutating func append(_ item: Int) {
    precondition(item > (others.last ?? -1), "Items are added in order.")
    others.append(item)
  }

  package func itemIndex(ofRow row: Int) -> Int {
    // `others[position] - position` rows stand before the item at `position`.
    var lower = 0
    var upper = others.count
    while lower < upper {
      let middle = lower + (upper - lower) / 2
      if others[middle] - middle <= row { lower = middle + 1 } else { upper = middle }
    }
    return SaturatingConversion.adding(row, lower)
  }

  /// The row that is the item at `item`, or `nil` for an item that is no row.
  package func rowIndex(ofItem item: Int) -> Int? {
    let position = position(atOrAfter: item)
    return position < others.count && others[position] == item ? nil : item - position
  }

  /// The rows among `items`.
  package func rows(inItems items: Range<Int>) -> Range<Int> {
    (items.lowerBound - position(atOrAfter: items.lowerBound))..<(items.upperBound
      - position(atOrAfter: items.upperBound))
  }

  /// The place in ``others`` of the first one at or after `item`.
  package func position(atOrAfter item: Int) -> Int {
    var lower = 0
    var upper = others.count
    while lower < upper {
      let middle = lower + (upper - lower) / 2
      if others[middle] < item { lower = middle + 1 } else { upper = middle }
    }
    return lower
  }
}

/// The headers, the footers and the breaks between the rows of a windowed
/// list. The payload of such a list has no entry for a row, only their number.
package struct ListSectionItems: Equatable, Sendable {
  package private(set) var places = CollectionItemPlaces()
  private var payloads: [ListItemPayload] = []
  /// For each payload, the number of the section that follows it. Breaks that
  /// stand next to each other start one section.
  private var sections: [Int] = []

  package init() {}

  package var count: Int { payloads.count }
  package var isEmpty: Bool { payloads.isEmpty }

  package mutating func append(_ payload: ListItemPayload, at item: Int) {
    let startsSection =
      payload.kind == .sectionBreak
      && !(payloads.last?.kind == .sectionBreak && places.others.last == item - 1)
    places.append(item)
    payloads.append(payload)
    sections.append((sections.last ?? 0) + (startsSection ? 1 : 0))
  }

  /// The header, the footer or the break at `item`, or `nil` for a row.
  package subscript(item: Int) -> ListItemPayload? {
    let position = places.position(atOrAfter: item)
    guard position < payloads.count, places.others[position] == item else { return nil }
    return payloads[position]
  }

  /// The number of the section that `item` is in, or `nil` for a break.
  package func sectionIndex(ofItem item: Int) -> Int? {
    if self[item]?.kind == .sectionBreak { return nil }
    let position = places.position(atOrAfter: item)
    return position == 0 ? 0 : sections[position - 1]
  }

  /// The items of each section, without the breaks between them.
  package func sectionRanges(itemCount: Int) -> [Range<Int>] {
    var ranges: [Range<Int>] = []
    var start = 0
    for (item, payload) in zip(places.others, payloads) where payload.kind == .sectionBreak {
      if item > start { ranges.append(start..<item) }
      start = item + 1
    }
    if itemCount > start { ranges.append(start..<itemCount) }
    return ranges
  }

  /// The items that no row separator follows because one of these stands next
  /// to the separator's place: a separator is drawn between two rows only.
  package var itemsWithoutSeparator: Set<Int> {
    var items: Set<Int> = []
    for item in places.others {
      items.insert(item)
      if item > 0 { items.insert(item - 1) }
    }
    return items
  }

  package func isEquivalentForMeasurement(to other: Self) -> Bool {
    places == other.places && payloads.isEquivalentForMeasurement(to: other.payloads)
  }
}
