import Foundation
@_spi(Host) import SwiftTUIRuntime
import Testing

@Suite struct HostWireBudgetTests {
  @Test func pickerOptionGeometryIsKeyedByLiveTokenAtWireBoundary() throws {
    var node = AccessibilityNode(
      identity: Identity(components: ["picker"]),
      rect: .init(origin: .zero, size: .init(width: 20, height: 8)), role: .picker)
    node.actionTarget = "picker-token"
    node.control = .init(
      actions: [.focus, .setValue], value: .text("first"),
      selection: .init(
        pattern: .radioGroup,
        options: [
          .init(id: "first", label: "First", isEnabled: true),
          .init(id: "other", label: "Other", isEnabled: false),
        ]))
    node.selectionOptionRects = [
      "first": .init(origin: .init(x: 1, y: 3), size: .init(width: 17, height: 1)),
      "retired": .init(origin: .zero, size: .init(width: 1, height: 1)),
    ]
    let frame = SemanticFrame(
      sequence: 1,
      raster: RasterSurface(size: .init(width: 1, height: 1), cells: [[.empty]]),
      semantics: SemanticSnapshot(accessibilityNodes: [node]), focusedIdentity: nil)
    let encoded = HostWireFrameEncoder.encode(frame)
    let json = String(encoded.dropFirst("\u{1E}surface:".count))
    let object = try #require(
      JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    let tree = try #require(object["accessibilityTree"] as? [[String: Any]])
    let selection = try #require(tree.first?["selection"] as? [String: Any])
    let options = try #require(selection["options"] as? [[String: Any]])
    #expect(options.count == 2)
    #expect(options[0]["id"] as? String == "first")
    #expect(options[0]["rect"] as? [Int] == [1, 3, 17, 1])
    #expect(options[1]["rect"] == nil)
    #expect(options[1]["isEnabled"] as? Bool == false)
    #expect(!encoded.contains("retired"))
  }

  @Test func secureControlValueIsRedactedAtWireBoundary() throws {
    var node = AccessibilityNode(
      identity: Identity(components: ["secret"]),
      rect: .init(origin: .zero, size: .init(width: 1, height: 1)), role: .secureField)
    node.actionTarget = "secret-token"
    node.control = .init(actions: [.focus, .setValue], value: .text("do-not-serialize"))
    node.properties = .init(required: true, invalid: false)
    let frame = SemanticFrame(
      sequence: 1,
      raster: RasterSurface(size: .init(width: 1, height: 1), cells: [[.empty]]),
      semantics: SemanticSnapshot(accessibilityNodes: [node]), focusedIdentity: nil)
    let encoded = HostWireFrameEncoder.encode(frame)
    #expect(!encoded.contains("do-not-serialize"))
    #expect(!encoded.contains("\"value\":"))
    #expect(encoded.contains("\"required\":true"))
  }

  @Test func relativePathsAreFrameLocalAndLossless() throws {
    let root = Identity(components: ["Root"])
    let group = Identity(components: ["Root", "a/b", "g"])
    let leaf = Identity(components: ["Root", "a/b", "g", "é", "x\n\""])
    let other = Identity(components: ["Other"])
    func row(_ id: Identity, _ parent: Identity? = nil) -> AccessibilityNode {
      AccessibilityNode(identity: id, parentIdentity: parent, rect: .zero, role: .group)
    }
    let first = [row(root), row(group, root), row(leaf, group), row(other, root)]
    let next = [row(group, root), row(leaf, group), row(root)]
    var state = HostWireCapabilities(
      acceptsDeltaFrames: true, relativeAccessibilityPaths: true
    ).negotiatedEncodingState(epochID: 1)

    for (index, nodes) in [first, next].enumerated() {
      let frame = SemanticFrame(
        sequence: 1, raster: .init(size: .init(width: 1, height: 1), lines: ["X"]),
        semantics: .init(accessibilityNodes: nodes), focusedIdentity: nil, rasterDamage: .init()
      )
      let record = HostWireFrameEncoder.encode(frame, state: &state)
      #expect(record.contains("\"encoding\":\"delta\"") == (index == 1))
      let json = Data(record.dropFirst("\u{1E}surface:".count).utf8)
      let object = try #require(JSONSerialization.jsonObject(with: json) as? [String: Any])
      let tree = try #require(object["accessibilityTree"] as? [[String: Any]])
      try #require(tree.count == nodes.count)
      // A reference can only point into the current record. The group at the
      // head of the delta retains its literal parent even after a full frame.
      #expect(tree.first?["id"] as? String == nodes.first?.identity.path)
      var expanded: [String] = []
      var references = 0
      for (node, encoded) in zip(nodes, tree) {
        let id: String
        let parent: String?
        if let tuple = encoded["id"] as? [Any] {
          try #require(tuple.count == 2)
          let offset = try #require(tuple.first as? Int)
          let suffix = try #require(tuple.last as? String)
          try #require(expanded.indices.contains(offset))
          let prefix = expanded[offset]
          #expect(encoded["parentId"] == nil)
          #expect(suffix.hasPrefix("/"))
          references += 1
          parent = prefix
          id = prefix + suffix
        } else {
          id = try #require(encoded["id"] as? String)
          parent = encoded["parentId"] as? String
        }
        #expect(id.utf8.elementsEqual(node.identity.path.utf8))
        #expect(parent == node.parentIdentity?.path)
        expanded.append(id)
      }
      #expect(references == (index == 0 ? 2 : 1))
      let undeclared = HostWireFrameEncoder.encode(frame)
      #expect(!undeclared.contains("\"id\":["))
    }
  }

  @Test func canonicalUnicodeEqualityCannotChangeWireBytes() throws {
    let composed = Identity(components: ["é"])
    let decomposed = Identity(components: ["e\u{301}"])
    let leaf = Identity(components: ["e\u{301}", "x"])
    let nodes = [
      AccessibilityNode(identity: composed, rect: .zero, role: .group),
      AccessibilityNode(identity: leaf, parentIdentity: composed, rect: .zero, role: .button),
      AccessibilityNode(identity: leaf, parentIdentity: decomposed, rect: .zero, role: .button),
    ]
    let frame = SemanticFrame(
      sequence: 1, raster: .init(size: .init(width: 1, height: 1), lines: ["X"]),
      semantics: .init(accessibilityNodes: nodes), focusedIdentity: nil)
    var compact = HostWireCapabilities(relativeAccessibilityPaths: true).negotiatedEncodingState(
      epochID: 7)
    var literal = HostWireCapabilities().negotiatedEncodingState(epochID: 7)
    let first = HostWireFrameEncoder.encode(frame, state: &compact)
    let second = HostWireFrameEncoder.encode(frame, state: &literal)
    #expect(first.utf8.elementsEqual(second.utf8))
  }

  @Test func compactPathsStillChargeExpandedStringsAndRecoverOnTheNextFrame() {
    let prefix = String(repeating: "a", count: HostWireBudget.recordBytes / 2)
    let parent = Identity(components: [prefix])
    let leaf = Identity(components: [prefix, "x"])
    let nodes = [
      AccessibilityNode(identity: parent, rect: .zero, role: .group),
      AccessibilityNode(identity: leaf, parentIdentity: parent, rect: .zero, role: .button),
    ]
    var state = HostWireCapabilities(relativeAccessibilityPaths: true).negotiatedEncodingState()
    var frame = SemanticFrame(
      sequence: 1, raster: .init(size: .init(width: 1, height: 1), lines: ["X"]),
      semantics: .init(accessibilityNodes: nodes), focusedIdentity: nil)
    let fallback = HostWireFrameEncoder.encodeReportingFailure(
      .init(frame.hostProjection), fallbackBackground: .black, state: &state)
    #expect(fallback.runtimeIssue?.code == "accessibility.budgetExceeded")
    #expect(!fallback.record.contains("accessibilityTree"))
    #expect(fallback.record.contains("\"rows\""))
    #expect(state.recordsEncoded == 1)
    frame.semantics = .init(accessibilityNodes: [
      AccessibilityNode(identity: Identity(components: ["visible"]), rect: .zero, role: .button)
    ])
    #expect(HostWireFrameEncoder.encode(frame, state: &state).contains("\"id\":\"visible\""))
    #expect(!state.omitsAccessibility)
  }

  @Test func diagnosticBudgetIncludesHeaderAndEscaping() {
    let baseline = FrameDiagnosticRecord(frameNumber: 1, causeSummary: "")
    let baselineBytes = HostWireFrameEncoder.encodeFrameDiagnostic(baseline).utf8.count - 1
    let available = HostWireBudget.recordBytes - baselineBytes
    let accepted = FrameDiagnosticRecord(
      frameNumber: 1, causeSummary: String(repeating: "x", count: available))
    #expect(
      HostWireFrameEncoder.encodeFrameDiagnostic(accepted).utf8.count == HostWireBudget
        .recordBytes + 1)
    let oversized = FrameDiagnosticRecord(
      frameNumber: 1, causeSummary: String(repeating: "x", count: available + 1))
    #expect(
      HostWireFrameEncoder.encodeFrameDiagnostic(oversized) == HostWireBudget.rejectionRecord)
  }

  @Test func sharedLimitsAndGridBoundaries() throws {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent("Fixtures/Transport/wire-budget-boundaries.json")
    let fixture = try #require(
      JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    let limits = try #require(fixture["limits"] as? [String: Int])
    #expect(limits["recordBytes"] == HostWireBudget.recordBytes)
    #expect(limits["gridDimension"] == HostWireBudget.gridDimension)
    #expect(limits["gridCells"] == HostWireBudget.gridCells)
    #expect(limits["cellTextBytes"] == HostWireBudget.cellTextBytes)
    #expect(limits["styleBytes"] == HostWireBudget.styleBytes)
    #expect(limits["images"] == HostWireBudget.images)
    #expect(limits["metadataEntries"] == HostWireBudget.metadataEntries)
    for entry in try #require(fixture["cases"] as? [[String: Any]]) {
      let kind = entry["kind"] as? String
      if kind == "grid" || kind == "width" {
        let width = try #require(entry[kind == "grid" ? "width" : "value"] as? Int)
        let height = entry["height"] as? Int ?? 1
        #expect(
          HostWireBudget.admits(.init(width: width, height: height)) == (entry["accepted"] as? Bool)
        )
      }
    }
    #expect(!HostWireBudget.admits(.init(width: Int.max, height: Int.max)))
  }

  @Test func encodedByteBoundaryIncludesPrefixAndExcludesLF() throws {
    for size in [
      HostWireBudget.recordBytes - 1, HostWireBudget.recordBytes, HostWireBudget.recordBytes + 1,
    ] {
      var record = HostWireRecord("\u{1E}")
      record += String(repeating: "é", count: (size - 1) / 2)
      record += String(repeating: "x", count: (size - 1) % 2)
      record += "\n"
      if size <= HostWireBudget.recordBytes {
        #expect(try record.finish().utf8.count == size + 1)
      } else {
        #expect(throws: HostWireBudget.Exceeded.self) { try record.finish() }
      }
    }
  }

  @Test func rejectionDoesNotAdvanceDeliveryStateAndNextFrameIsFull() throws {
    var state = HostWireEncodingState(deltaEnabled: true, styleAppendEnabled: true, epochID: 7)
    let valid = RasterSurface(
      size: .init(width: 1, height: 1), cells: [[RasterCell(character: "a")]])
    _ = HostWireFrameEncoder.encode(valid, state: &state)
    let generation = state.recordsEncoded
    let oversized = RasterSurface(size: .init(width: Int.max, height: 1), cells: [])
    #expect(
      HostWireFrameEncoder.encode(oversized, state: &state) == HostWireBudget.rejectionRecord)
    #expect(state.recordsEncoded == generation)
    #expect(!state.hasBaseline)
    #expect(state.knownImageIDs.isEmpty)
    let output = HostWireFrameEncoder.encode(valid, state: &state)
    #expect(output.contains("\"rows\":"))
    #expect(!output.contains("\"deltaRows\":"))
    #expect(state.recordsEncoded == generation + 1)
    #expect(output.utf8.count <= HostWireBudget.recordBytes + 1)
  }

  @Test func fullImageHistoryAdmitsANewImageWithoutResendingPlacedPayloads() throws {
    func image(_ name: String, _ bytes: [UInt8]) -> RasterImageAttachment {
      let bounds = CellRect(origin: .zero, size: .init(width: 1, height: 1))
      return RasterImageAttachment(
        identity: Identity(components: [name]), bounds: bounds, visibleBounds: bounds,
        source: .data(bytes), resolvedReference: .embeddedImage(bytes),
        pixelSize: .init(width: 1, height: 1), isResizable: false)
    }
    func surface(_ images: [RasterImageAttachment]) -> RasterSurface {
      RasterSurface(size: .init(width: 1, height: 1), lines: [" "], imageAttachments: images)
    }
    // Each large payload fits one record alone; all four together do not.
    let large = (0..<4).map { index in
      image("large\(index)", [0x89, 0x50] + Array(repeating: UInt8(index), count: 900 * 1024))
    }
    let history = (0..<(HostWireBudget.images - large.count)).map { index in
      image("history\(index)", [0x89, 0x51, UInt8(index >> 8), UInt8(index & 0xFF)])
    }
    var state = HostWireEncodingState(deltaEnabled: false, epochID: 9)
    for placement in large {
      #expect(
        HostWireFrameEncoder.encode(surface([placement]), state: &state).contains("dataBase64"))
    }
    #expect(
      HostWireFrameEncoder.encode(surface(history), state: &state).hasPrefix("\u{1E}surface:"))
    #expect(state.knownImageIDs.count == HostWireBudget.images)
    let largeIDs = Set(
      large.compactMap { ImageContentRepository.shared.content(for: $0)?.encodedID })
    #expect(largeIDs.count == large.count)
    #expect(largeIDs.isSubset(of: state.knownImageIDs))

    // A static scene adds one new image in front of the large ones. Forgetting
    // the placed large IDs to admit it would re-send all four payloads in one
    // over-budget record, and a rejected record keeps the history, so every
    // frame of the scene would be rejected alike.
    let scene = surface([image("new", [0x89, 0x52])] + large)
    let first = HostWireFrameEncoder.encode(scene, state: &state)
    #expect(first.hasPrefix("\u{1E}surface:"))
    #expect(first.components(separatedBy: "dataBase64").count == 2)
    #expect(state.knownImageIDs.count == HostWireBudget.images)
    #expect(largeIDs.isSubset(of: state.knownImageIDs))
    let second = HostWireFrameEncoder.encode(scene, state: &state)
    #expect(second.hasPrefix("\u{1E}surface:"))
    #expect(!second.contains("dataBase64"))
  }

  @Test func cellTextBoundaryAndDenseLargeFrame() {
    for bytes in [255, 256, 257] {
      // One extended grapheme with repeated combining scalars.
      let lead = bytes % 2 == 0 ? "é" : "a"
      let text = lead + String(repeating: "\u{301}", count: (bytes - lead.utf8.count) / 2)
      #expect(text.utf8.count == bytes)
      let surface = RasterSurface(
        size: .init(width: 1, height: 1), cells: [[RasterCell(character: Character(text))]])
      let output = HostWireFrameEncoder.encode(surface)
      #expect(
        output.hasPrefix("\u{1E}surface:") == (text.utf8.count <= HostWireBudget.cellTextBytes))
    }
    let surface = RasterSurface(
      size: .init(width: 256, height: 256),
      cells: Array(repeating: Array(repeating: RasterCell(character: "a"), count: 256), count: 256))
    let output = HostWireFrameEncoder.encode(surface)
    #expect(output.hasPrefix("\u{1E}surface:"))
    #expect(output.utf8.count <= HostWireBudget.recordBytes + 1)
  }

  @Test func oversizedEscapingAndClipboardAreRefusedBeforeEncodingCopies() {
    let text = String(repeating: "\u{0}", count: HostWireBudget.recordBytes / 6 + 1)
    #expect(throws: HostWireBudget.Exceeded.self) { try HostWireBudget.jsonStringBytes(text) }
    #expect(HostWireFrameEncoder.encodeClipboard(text) == HostWireBudget.rejectionRecord)
  }

  @Test func rendererDamageIsClippedAndDeduplicatedBeforeWireEncoding() throws {
    var damage = HostDamage(textRows: [.init(row: 0, columnRanges: [-10..<100])])
    damage.textRows.append(.init(row: 0, columnRanges: [0..<1]))
    damage.textRows.append(.init(row: 99))
    let normalized = try #require(
      HostWireBudget.clippedDamage(damage, in: .init(width: 2, height: 1)))
    #expect(normalized.textRows.count == 1)
    #expect(normalized.textRows[0].row == 0)
    #expect(normalized.textRows[0].columnRanges == [0..<2])
    let surface = RasterSurface(size: .init(width: 2, height: 1), lines: ["OK"])
    let record = HostWireFrameEncoder.encode(surface, damage: damage)
    #expect(record.hasPrefix("\u{1E}surface:"))
    #expect(record.contains("\"textRows\":[[0,[[0,2]]]]"))
  }
}
