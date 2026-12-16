import SwiftTUICore

/// Fixed host-wire allocation limits. Native terminal grids are independent.
package enum HostWireBudget {
  package static let recordBytes = HostContract.recordBytes
  package static let gridDimension = HostContract.gridDimension
  package static let gridCells = HostContract.gridCells
  package static let images = HostContract.images
  package static let metadataEntries = HostContract.metadataEntries
  package static let cellTextBytes = HostContract.cellTextBytes
  package static let styleBytes = HostContract.styleBytes
  package static let rasterDimension = HostContract.rasterDimension
  package static let rasterPixels = HostContract.rasterPixels
  /// The largest magnitude of a pointer coordinate (in cells) or wheel delta
  /// on the wire. Far beyond any real pointer, and small enough that the cell
  /// arithmetic that follows stays inside a 32-bit `Int` (wasm32).
  package static let pointerMagnitude = HostContract.pointerMagnitude

  package enum Exceeded: Error { case limit }

  package static let accessibilityOmissionIssue = RuntimeIssue(
    severity: .warning, code: "accessibility.budgetExceeded", origin: .app,
    message: "The accessibility tree exceeds the host wire budget and was omitted. "
      + "The visual frame is still presented; accessibility resumes when the tree fits.")

  package static let rejectionRecord =
    "\u{001E}runtimeIssue:{\"severity\":\"error\",\"code\":\"surface.budgetExceeded\","
    + "\"message\":\"Host wire allocation budget exceeded\","
    + "\"description\":\"The last valid frame is retained; the next admitted frame is a keyframe.\","
    + "\"origin\":\"app\"}\n"

  package static func admits(_ size: CellSize) -> Bool {
    size.width >= 0 && size.height >= 0
      && size.width <= gridDimension && size.height <= gridDimension
      && size.width * size.height <= gridCells
  }

  package static func initialSize(_ size: CellSize) -> CellSize {
    admits(size) ? size : CellSize(width: 80, height: 24)
  }

  /// Renderer damage can name an old grid or contain duplicate rows after
  /// public mutation. Canonicalize only that exceptional case, with storage
  /// bounded by the current grid rather than by the incoming range count.
  package static func clippedDamage(_ damage: HostDamage?, in size: CellSize)
    -> HostDamage?
  {
    guard let damage, admits(size) else { return nil }
    var seen: Set<Int> = []
    if damage.textRows.count <= size.height
      && damage.textRows.allSatisfy({ row in
        row.row >= 0 && row.row < size.height && seen.insert(row.row).inserted
          && row.columnRanges.count <= size.width
          && row.columnRanges.allSatisfy { $0.lowerBound >= 0 && $0.upperBound <= size.width }
      })
    {
      return damage
    }
    // Clipping can repair the wire shape, but cannot certify that the lost
    // damage was irrelevant to the current frame. Keep the canonical rows for
    // diagnostics and require a full repaint whenever coverage was discarded.
    let discardedCoverage = damage.textRows.contains { row in
      row.row < 0 || row.row >= size.height
        || row.columnRanges.contains { $0.lowerBound < 0 || $0.upperBound > size.width }
    }
    var columnsByRow: [Int: [Bool]] = [:]
    for row in damage.textRows where row.row >= 0 && row.row < size.height {
      if columnsByRow[row.row] == nil {
        columnsByRow[row.row] = Array(repeating: false, count: size.width)
      }
      if row.columnRanges.isEmpty {
        columnsByRow[row.row] = Array(repeating: true, count: size.width)
      } else {
        for range in row.columnRanges {
          let lower = max(0, min(size.width, range.lowerBound))
          let upper = max(lower, min(size.width, range.upperBound))
          for column in lower..<upper { columnsByRow[row.row]?[column] = true }
        }
      }
    }
    let rows = columnsByRow.keys.sorted().compactMap { y -> HostDamage.TextRow? in
      guard let columns = columnsByRow[y] else { return nil }
      var ranges: [Range<Int>] = []
      var start: Int?
      for x in 0...size.width {
        if x < size.width && columns[x] {
          if start == nil { start = x }
        } else if let lower = start {
          ranges.append(lower..<x)
          start = nil
        }
      }
      guard !ranges.isEmpty else { return nil }
      return HostDamage.TextRow(row: y, columnRanges: ranges)
    }
    return HostDamage(
      textRows: rows, graphicsInvalidation: damage.graphicsInvalidation,
      requiresFullTextRepaint: damage.requiresFullTextRepaint || discardedCoverage,
      requiresFullGraphicsReplay: damage.requiresFullGraphicsReplay
    )
  }

  /// Admit the expanded paths even when the transport can send a reference.
  /// Carry their wire forms into the encoder, so a chain never builds the
  /// same long prefix again at each descendant.
  static func validate(
    _ model: HostWireFrameModel, relativeAccessibilityPaths: Bool
  ) throws -> [HostWireFrameModel.AccessibilityPath] {
    guard admits(model.gridSize), model.surface.cells.count <= model.gridSize.height,
      model.imageAttachments.count <= images,
      model.accessibilityNodes.count <= metadataEntries,
      model.accessibilityAnnouncements.count <= metadataEntries,
      model.scrollRegions.count <= metadataEntries
    else { throw Exceeded.limit }
    if let revision = model.geometryRevision,
      revision.rawValue > HostGeometryRequest.maximumRevision
    {
      throw Exceeded.limit
    }
    if let revision = model.viewportRevision,
      revision == 0 || revision > HostGeometryRequest.maximumRevision
    {
      throw Exceeded.limit
    }
    if let preferred = model.preferredLayoutSize, !admits(preferred) {
      throw Exceeded.limit
    }
    var stringBytes = 0
    func chargeBytes(_ bytes: Int) throws {
      guard bytes <= recordBytes - stringBytes else { throw Exceeded.limit }
      stringBytes += bytes
    }
    func charge(_ text: String?) throws {
      guard let text else { return }
      try chargeBytes(jsonStringBytes(text))
    }
    var links: Set<String> = []
    for row in model.surface.cells {
      guard row.count <= model.gridSize.width else { throw Exceeded.limit }
      for cell in row where !cell.isContinuation {
        guard String(cell.character).utf8.count <= cellTextBytes else { throw Exceeded.limit }
        if let link = cell.hyperlink, links.insert(link).inserted { try charge(link) }
      }
    }
    var paths: [HostWireFrameModel.AccessibilityPath] = []
    paths.reserveCapacity(model.accessibilityNodes.count)
    var prior: [Identity: (row: Int, bytes: Int)] = [:]
    for (row, node) in model.accessibilityNodes.enumerated() {
      let idBytes: Int
      if relativeAccessibilityPaths,
        let parent = node.parentIdentity, let match = prior[parent],
        let suffix = node.suffix(relativeTo: model.accessibilityNodes[match.row].identity)
      {
        // Both counts include JSON quotes. The concatenation needs one pair.
        idBytes = try match.bytes + jsonStringBytes(suffix) - 2
        try chargeBytes(idBytes + match.bytes)
        paths.append(.relative(parentIndex: match.row, suffix: suffix))
      } else {
        let id = node.identity.path
        let parentID = node.parentIdentity?.path
        idBytes = try jsonStringBytes(id)
        try chargeBytes(idBytes)
        try charge(parentID)
        paths.append(.literal(id: id, parentID: parentID))
      }
      if relativeAccessibilityPaths { prior[node.identity] = (row, idBytes) }
      try charge(node.roleToken)
      try charge(node.label)
      try charge(node.hint)
      try charge(node.liveRegionToken)
      for category in node.navigationCategories { try charge(category) }
      if let target = node.actionTarget, let control = node.control {
        try charge(target)
        if node.roleToken != "secureField", case .text(let text) = control.value {
          try charge(text)
        }
      }
      if let names = node.control?.customActions {
        guard names.count <= metadataEntries else { throw Exceeded.limit }
        for name in names { try charge(name) }
      }
      if let selection = node.control?.selection {
        guard selection.options.count <= metadataEntries else { throw Exceeded.limit }
        for option in selection.options {
          try charge(option.id)
          try charge(option.label)
        }
      }
      if let properties = node.properties {
        try charge(properties.description)
        try charge(properties.valueDescription)
        try charge(properties.language)
        for identity in properties.labelledBy ?? [] { try charge(identity.path) }
        for identity in properties.describedBy ?? [] { try charge(identity.path) }
        for identity in properties.errorMessage ?? [] { try charge(identity.path) }
        for identity in properties.controls ?? [] { try charge(identity.path) }
        for identity in properties.owns ?? [] { try charge(identity.path) }
        for identity in properties.flowTo ?? [] { try charge(identity.path) }
        try charge(properties.activeDescendant?.path)
      }

    }
    for announcement in model.accessibilityAnnouncements {
      try charge(announcement.message)
      try charge(announcement.politenessToken)
    }
    for region in model.scrollRegions { try charge(region.idPath) }
    for image in model.imageAttachments {
      if let size = image.pixelSize {
        guard size.width >= 0, size.height >= 0,
          size.width <= rasterDimension, size.height <= rasterDimension,
          size.width * size.height <= rasterPixels
        else { throw Exceeded.limit }
      }
    }
    try charge(model.focusedIdentity?.path)
    if let damage = model.damage {
      guard damage.textRows.count <= model.gridSize.height else { throw Exceeded.limit }
      for row in damage.textRows {
        guard row.row >= 0, row.row < model.gridSize.height,
          row.columnRanges.count <= model.gridSize.width,
          row.columnRanges.allSatisfy({
            $0.lowerBound >= 0 && $0.upperBound <= model.gridSize.width
          })
        else { throw Exceeded.limit }
      }
    }
    return paths
  }

  /// Checks JSON escaping before constructing the escaped copy.
  package static func jsonStringBytes(_ text: String) throws(Exceeded) -> Int {
    guard text.utf8.count <= recordBytes - 2 else { throw Exceeded.limit }
    if JSONStringEncoding.isUnescapedASCII(text) { return text.utf8.count + 2 }
    var count = 2
    for scalar in text.unicodeScalars {
      count += JSONStringEncoding.byteCount(of: scalar)
      guard count <= recordBytes else { throw Exceeded.limit }
    }
    return count
  }

  /// Stops before retaining a component that would exceed one record's budget.
  package static func collect(_ parts: some Sequence<String>) throws -> [String] {
    var result: [String] = []
    var bytes = 0
    for part in parts {
      let count = part.utf8.count + (result.isEmpty ? 0 : 1)
      guard count <= recordBytes - bytes else { throw Exceeded.limit }
      bytes += count
      result.append(part)
    }
    return result
  }

  package static func joined(_ parts: some Sequence<String>) throws -> String {
    try collect(parts).joined(separator: ",")
  }
}

/// Each append checks UTF-8 size before growing the encoded record.
package struct HostWireRecord {
  private var text: String
  private var count: Int
  private var exceeded = false

  package init(_ prefix: String) {
    text = prefix
    count = prefix.utf8.count
  }

  package static func += (lhs: inout Self, rhs: String) {
    guard !lhs.exceeded else { return }
    let bytes = rhs.utf8.count
    // The terminal LF is the only byte outside the record budget.
    let limit = HostWireBudget.recordBytes + (rhs.hasSuffix("\n") ? 1 : 0)
    guard bytes <= limit - lhs.count else {
      lhs.exceeded = true
      return
    }
    lhs.text += rhs
    lhs.count += bytes
  }

  package func finish() throws -> String {
    guard !exceeded else { throw HostWireBudget.Exceeded.limit }
    return text
  }
}
