import SwiftTUICore

/// What the content of a `List` resolved to, in order: its rows, and the
/// headers, the footers and the breaks of its sections.
@MainActor
struct ListContent {
  enum Item {
    case rows(CollectedRows)
    /// A header, a footer or a break. It takes a line and is no row.
    case chrome(ListItemPayload, ResolvedNode)
  }

  private(set) var items: [(item: Item, section: Int?)] = []
  /// The title of each section, which is the text of its header.
  private var sectionTitles: [String?] = []
  private var hasEmittedSection = false
  private var previousSectionBottomVisibility: Visibility?

  init(of nodes: [ResolvedNode]) {
    for node in nodes {
      if node.semanticMetadata.sectionRole == .section {
        appendSectionBreak(before: node)
        appendSection(node)
        previousSectionBottomVisibility =
          node.drawMetadata.listStyle?.sectionSeparatorBottomVisibility
        hasEmittedSection = true
      } else if containsRowBoundary(node) {
        appendBoundaries(in: node, section: nil)
      } else {
        items.append((.rows(.row(node)), nil))
      }
    }
  }

  /// The rows in order, without the chrome around them.
  var rows: [CollectedRows] {
    items.compactMap { item, _ in
      if case .rows(let rows) = item { rows } else { nil }
    }
  }

  /// Where the rows of each item stand in their section: the position of the
  /// first one, and the number of rows in the section. `nil` for an item that
  /// is in no section and for chrome.
  var sectionPlaces: [HostedCollectionSection?] {
    var counts = Array(repeating: 0, count: sectionTitles.count)
    for case (.rows(let rows), let section?) in items { counts[section] += rows.count }
    var positions = Array(repeating: 1, count: sectionTitles.count)
    return items.map { item, section in
      guard let section, case .rows(let rows) = item else { return nil }
      defer { positions[section] += rows.count }
      return .init(
        title: sectionTitles[section], position: positions[section], count: counts[section])
    }
  }

  /// The headers, the footers and the breaks among the items of a windowed
  /// list, as a list of `style` shows them: no item stands for a break that
  /// draws nothing. `nil` when the list has none.
  func sectionItems(for style: ResolvedListStyle) -> ListSectionItemNodes? {
    var result = ListSectionItemNodes()
    var itemIndex = 0
    var hasContentSinceBreak = false
    var boxBreak: (payload: ListItemPayload, node: ResolvedNode)?
    func append(_ payload: ListItemPayload, _ node: ResolvedNode) {
      result.payloads.append(payload, at: itemIndex)
      result.nodes.append(node)
      itemIndex += 1
    }
    /// The lower border of one box and the upper border of the next take a
    /// line each.
    func endBoxBreak() {
      hasContentSinceBreak = true
      guard let (payload, node) = boxBreak else { return }
      boxBreak = nil
      for line in 0..<2 {
        var node = node
        node.identity = node.identity.child(.indexed("Line", index: line))
        append(payload, node)
      }
    }
    for (item, _) in items {
      switch item {
      case .rows(let rows):
        guard rows.count > 0 else { continue }
        endBoxBreak()
        itemIndex += rows.count
      case .chrome(let payload, let node) where payload.kind == .sectionBreak:
        if style.boxesEachSection {
          // A section without content has no box.
          if hasContentSinceBreak { boxBreak = (payload, node) }
          hasContentSinceBreak = false
        } else if style.drawsSectionSeparator(for: payload) {
          append(payload, node)
        }
      case .chrome(let payload, let node):
        endBoxBreak()
        append(payload, node)
      }
    }
    return result.nodes.isEmpty ? nil : result
  }

  /// Where the rows stand in their sections.
  var rowSections: ListRowSections {
    var result = ListRowSections()
    for ((item, _), section) in zip(items, sectionPlaces) {
      if case .rows(let rows) = item { result.append(section, count: rows.count) }
    }
    return result
  }

  private mutating func appendSectionBreak(before node: ResolvedNode) {
    guard hasEmittedSection, !items.isEmpty else { return }
    var metadata = SemanticMetadata(isFocusable: false)
    metadata.hostedCollectionItem = .init(role: .listSectionBreak)
    items.append(
      (
        .chrome(
          .init(
            kind: .sectionBreak, text: "",
            sectionSeparators: .init(
              top: node.drawMetadata.listStyle?.sectionSeparatorTopVisibility,
              bottom: previousSectionBottomVisibility)),
          ResolvedNode(
            identity: node.identity.child(.named("ListSectionBreak")),
            kind: .view(.listSectionBreak),
            environmentSnapshot: node.environmentSnapshot,
            transactionSnapshot: node.transactionSnapshot,
            semanticMetadata: metadata,
            intrinsicSize: .init(width: 1, height: 1))), nil
      ))
  }

  private mutating func appendSection(_ node: ResolvedNode) {
    let section = sectionTitles.count
    sectionTitles.append(nil)
    for var child in node.children {
      switch child.semanticMetadata.sectionRole {
      case .header:
        let label = resolvedNodeLabelText(from: child)
        guard !label.isEmpty else { continue }
        sectionTitles[section] = sectionTitles[section] ?? label
        child.semanticMetadata.hostedCollectionItem = .init(role: .listHeader)
        items.append((chrome(.header, text: label, node: child), nil))
      case .footer:
        let label = resolvedNodeLabelText(from: child)
        guard !label.isEmpty else { continue }
        child.semanticMetadata.hostedCollectionItem = .init(role: .listFooter)
        items.append((chrome(.footer, text: label, node: child), nil))
      default:
        for row in child.children {
          if row.semanticMetadata.sectionRole == .section {
            appendSection(row)
          } else if containsRowBoundary(row) {
            appendBoundaries(in: row, section: section)
          } else {
            items.append((.rows(.row(row)), section))
          }
        }
      }
    }
  }

  /// Carries section text attributes into the payload fallback. Hosted headers
  /// and footers retain their child views and use their measured heights.
  private func chrome(_ kind: ListItemPayload.Kind, text: String, node: ResolvedNode) -> Item {
    let textAttributes = flattenedTextLayoutAttributes(from: node)
    return .chrome(
      .init(
        kind: kind,
        text: text,
        style: listItemTextStyle(from: node.drawMetadata),
        lineLimit: textAttributes.lineLimit,
        truncationMode: textAttributes.truncationMode
      ), node)
  }

  /// Adds each row, and each source of rows, at or below `node`.
  private mutating func appendBoundaries(in node: ResolvedNode, section: Int?) {
    var work = [node]
    while let node = work.popLast() {
      if node.semanticMetadata.sectionRole == .section {
        appendSection(node)
      } else if node.semanticMetadata.isHostedCollectionRowBoundary {
        items.append((.rows(CollectedRows(node)), section))
      } else if containsRowBoundary(node) {
        work.append(contentsOf: node.children.reversed())
      } else if node.children.isEmpty || resolvedHostedListRow(from: node).tagCount > 0 {
        items.append((.rows(.row(node)), section))
      } else {
        work.append(contentsOf: node.children.reversed())
      }
    }
  }

  private func containsRowBoundary(_ node: ResolvedNode) -> Bool {
    var work = [node]
    while let current = work.popLast() {
      if current.semanticMetadata.isHostedCollectionRowBoundary { return true }
      work.append(contentsOf: current.children)
    }
    return false
  }
}

/// Where the rows of a windowed list stand in their sections, by the runs of
/// rows that came together.
struct ListRowSections: Sendable {
  private var starts: [Int] = []
  private var sections: [HostedCollectionSection?] = []
  private var rowCount = 0

  /// Adds `count` rows. The first one stands at the place `section` gives.
  mutating func append(_ section: HostedCollectionSection?, count: Int) {
    guard count > 0 else { return }
    starts.append(rowCount)
    sections.append(section)
    rowCount += count
  }

  subscript(row: Int) -> HostedCollectionSection? {
    guard row >= 0, row < rowCount else { return nil }
    var lower = 0
    var upper = starts.count - 1
    while lower < upper {
      let middle = (lower + upper + 1) / 2
      if starts[middle] <= row { lower = middle } else { upper = middle - 1 }
    }
    guard var section = sections[lower] else { return nil }
    section.position += row - starts[lower]
    return section
  }
}

/// The section items of a windowed list with the views that they show.
struct ListSectionItemNodes: Sendable {
  var payloads = ListSectionItems()
  /// Parallel to the items in `payloads`.
  var nodes: [ResolvedNode] = []
}

/// The items of a windowed list with sections: its rows, and the headers, the
/// footers and the breaks between them.
///
/// Layout realizes and places items. What selection, navigation and a scroll
/// command ask about rows goes to the source of the rows.
struct ListItemSource: IndexedChildSource {
  let identityRoot: Identity
  let measurementSignature: IndexedChildMeasurementSignature
  private let rows: any IndexedChildSource
  private let sectionItems: ListSectionItemNodes

  init(
    rows: any IndexedChildSource, sectionItems: ListSectionItemNodes, identityRoot: Identity
  ) {
    self.rows = rows
    self.sectionItems = sectionItems
    self.identityRoot = identityRoot
    measurementSignature = .init(joining: [
      rows.measurementSignature,
      .init(
        elementPaths: zip(sectionItems.payloads.places.others, sectionItems.nodes).map {
          "\($0) \($1.identity.path)"
        }),
    ])
  }

  var count: Int { rows.count + sectionItems.nodes.count }
  var duplicateEntityIssues: [RuntimeIssue] { rows.duplicateEntityIssues }

  func child(at index: Int) -> ResolvedNode {
    let places = sectionItems.payloads.places
    return places.rowIndex(ofItem: index).map(rows.child(at:))
      ?? sectionItems.nodes[places.position(atOrAfter: index)]
  }

  func elementIdentity(at index: Int) -> Identity {
    let places = sectionItems.payloads.places
    return places.rowIndex(ofItem: index).map(rows.elementIdentity(at:))
      ?? sectionItems.nodes[places.position(atOrAfter: index)].identity
  }
}
