import Foundation
@_spi(Host) import SwiftTUI
@_spi(Host) import SwiftTUIRuntime
import Testing

/// Pins the `surface` record against ``HostWireSchema`` in both directions:
/// a fully-populated frame must emit exactly the manifest's key sets, so a
/// field the encoder drops (the F19 class: `hyperlink`, accessibility
/// `hidden`, `focusIndicator`, preferred grid size all shipped silently
/// missing on web) and a manifest entry the encoder never learned both fail.
@Suite
struct HostWireTotalityTests {
  @Test("Accessibility wire tokens preserve associated values and live-region vocabulary")
  func accessibilityWireTokens() {
    #expect(AccessibilityRole.heading(level: 2).wireToken == "heading(level: 2)")
    #expect(AccessibilityRole.custom("x").wireToken == "custom(x)")
    #expect(AccessibilityPoliteness.allCases.map(\.wireToken) == ["off", "polite", "assertive"])
  }

  @Test("canonical geometry corpus is produced by the shared encoder")
  func geometryFixtureMatchesEncoderOutput() throws {
    let caps = HostWireCapabilities(
      acceptsDeltaFrames: true, styleAppend: true, geometryRevisions: true)
    var state = caps.negotiatedEncodingState(epochID: 701)
    var frame = Self.fullyPopulatedFrame()
    var cases: [[String: Any]] = []
    func append(_ name: String, revision: UInt64, expected: String = "surface") {
      frame.hostGeometryStamp = .init(session: 1, revision: .init(rawValue: revision))
      let record = HostWireFrameEncoder.encode(frame, state: &state)
      cases.append([
        "name": name, "record": record, "expected": expected, "geometryRevision": revision,
      ])
      frame.sequence = frame.sequence.next
      frame.rasterDamage = HostDamage()
    }
    append("acknowledgement", revision: 0)
    append("first-layout", revision: 1)
    append("same-grid-font", revision: 2)
    append("late-old-layout", revision: 1)
    append("latest-layout", revision: 3)
    // Skip one delivery to exercise the actual delta-gap recovery guard.
    _ = HostWireFrameEncoder.encode(frame, state: &state)
    append("lost-baseline", revision: 3, expected: "surfaceDropped")
    state.requestResync(.init(scope: .keyframe))
    append("recovered-keyframe", revision: 3)
    state = caps.negotiatedEncodingState(epochID: 702)
    append("new-session-acknowledgement", revision: 0)
    append("maximum-safe-revision", revision: HostGeometryRequest.maximumRevision)
    let corpus: [String: Any] = [
      "schemaVersion": 1,
      "producer": "SwiftTUIRuntime.HostWireFrameEncoder",
      "generator": "HostWireTotalityTests.geometryFixtureMatchesEncoderOutput",
      "cases": cases,
    ]
    var bytes = try JSONSerialization.data(
      withJSONObject: corpus, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    bytes.append(0x0A)
    let url = Self.fixtureURL("web-geometry-revisions.json")
    if ProcessInfo.processInfo.environment["SWIFTTUI_REGENERATE_TRANSPORT_FIXTURES"] == "1" {
      try bytes.write(to: url)
    }
    #expect(try Data(contentsOf: url) == bytes)
  }

  @Test("drag ownership respects covered cells, scroll bodies and the viewport")
  func dragHitTargets() throws {
    var frame = Self.fullyPopulatedFrame()
    let scroll = try #require(frame.semantics.scrollRoutes.first)
    let tap = Identity(components: ["tap"])
    let drag = Identity(components: ["drag"])
    let viewport = CellRect(origin: .zero, size: frame.raster.size)
    frame.semantics.interactionRegions = [
      .init(
        identity: scroll.identity, rect: viewport, routeID: .init(identity: scroll.identity),
        captureOnPress: true),
      .init(
        identity: drag, rect: .init(origin: .init(x: -1, y: 1), size: .init(width: 8, height: 2)),
        routeID: .init(identity: drag), hitTestOrder: 1, captureOnPress: true),
      .init(
        identity: tap, rect: .init(origin: .init(x: 1, y: 1), size: .init(width: 2, height: 1)),
        routeID: .init(identity: tap), hitTestOrder: 2),
    ]
    let record = try Self.decodedSurfaceFrame(HostWireFrameEncoder.encode(frame))
    #expect(record["dragRegions"] as? [[Int]] == [[0, 1, 1, 1], [3, 1, 1, 1]])
  }

  @Test("secure wire snapshots omit selection even if a producer supplies native metadata")
  func secureSelectionIsOmitted() throws {
    var frame = Self.fullyPopulatedFrame()
    frame.semantics.accessibilityNodes[0].role = .secureField
    let record = try Self.decodedSurfaceFrame(HostWireFrameEncoder.encode(frame))
    let nodes = try #require(record["accessibilityTree"] as? [[String: Any]])
    #expect(nodes.first?["textSelection"] == nil)
  }

  @Test("an editor panel borrows the browser cursor without hiding selection or placement")
  func panelCursor() throws {
    var frame = Self.fullyPopulatedFrame()
    frame.semantics.accessibilityNodes[0].hidden = false
    frame.semantics.accessibilityNodes[0].isEnabled = true
    frame.semantics.accessibilityNodes[0].role = .textEditor
    func encoded(_ negotiated: Bool) throws -> [String: Any] {
      var state = HostWireCapabilities(editingInputV2: negotiated)
        .negotiatedEncodingState(epochID: 1)
      return try Self.decodedSurfaceFrame(
        HostWireFrameEncoder.encode(
          HostWireFrameModel(frame.hostProjection),
          fallbackBackground: TerminalAppearance.fallback.backgroundColor,
          state: &state))
    }
    func node(_ record: [String: Any]) throws -> [String: Any] {
      try #require((record["accessibilityTree"] as? [[String: Any]])?.first)
    }
    let open = try encoded(true)
    let visible = try node(open)
    #expect(visible["cursorAnchor"] == nil)
    #expect(visible["textSelection"] as? [Int] == [4, 1])
    let editing = try #require(open["editingInputV2"] as? [String: Any])
    #expect(editing["caret"] as? [Int] == [3, 0, 1, 1])
    #expect(editing["selectionRects"] as? [[Int]] == [[0, 0, 4, 1]])
    let legacy = try node(encoded(false))
    #expect(legacy["cursorAnchor"] as? [Int] == [1, 0])
    frame.semantics.browserEditing = nil
    let closed = try node(encoded(true))
    #expect(closed["cursorAnchor"] as? [Int] == [1, 0])
  }

  @Test("emitted wire vocabularies equal the frozen manifest sets")
  func emittedWireVocabulariesEqualTheFrozenManifestSets() {
    #expect(
      HostWireSchema.focusSemanticsTokens
        == ["none", "automatic", "activate", "edit"])
    #expect(
      HostWireSchema.politenessTokens
        == ["off", "polite", "assertive"])
    #expect(
      HostWireSchema.liveRegionTokens
        == ["off", "polite", "assertive"])
    #expect(
      HostWireSchema.imageFormatTokens
        == ["png", "jpeg", "gif"])
    #expect(
      HostWireSchema.scalingModeTokens
        == ["stretch", "fit", "fill"])
    #expect(
      HostWireSchema.DeliveryUplink.resyncScopeTokens
        == ["keyframe", "images"])

    #expect(
      Set(FocusIndicator.Semantics.allCases.map(HostWireSchema.focusSemanticsToken))
        == HostWireSchema.focusSemanticsTokens)
    #expect(
      Set(AccessibilityPoliteness.allCases.map(\.description))
        == HostWireSchema.politenessTokens)
    #expect(
      Set(AccessibilityPoliteness.allCases.map(\.description))
        == HostWireSchema.liveRegionTokens)
    #expect(
      Set(HostWireImageFormat.allCases.map(\.rawValue))
        == HostWireSchema.imageFormatTokens)
    #expect(
      Set(ImageScalingMode.allCases.map(\.rawValue))
        == HostWireSchema.scalingModeTokens)
  }

  @Test(
    "a fully-populated full frame emits exactly the manifest key sets", arguments: [false, true])
  func fullFrameEmitsExactlyTheManifestSurface(panelActive: Bool) throws {
    var state = HostWireCapabilities(
      geometryRevisions: true, sharedViewport: true, editingInputV2: true
    )
    .negotiatedEncodingState(epochID: 1)
    state.announcesDebugBuild = true
    let record = try Self.decodedSurfaceFrame(
      HostWireFrameEncoder.encode(
        HostWireFrameModel(Self.fullyPopulatedFrame(panelActive: panelActive).hostProjection),
        fallbackBackground: TerminalAppearance.fallback.backgroundColor,
        state: &state
      )
    )

    #expect(
      Set(record.keys)
        == HostWireSchema.WebWire.fullFrameKeys
        .union(HostWireSchema.WebWire.fullFrameOptionalKeys)
    )
    #expect(record["version"] as? Int == 4)
    #expect(record["debugBuild"] as? Bool == true)
    let editing = try #require(record["editingInputV2"] as? [String: Any])
    // An open panel prevents rebasing typing. Check both legal shapes
    // against the manifest, including the absence of the other flag.
    let omitted = panelActive ? "typingTransformed" : "panelActive"
    #expect(Set(editing.keys) == HostContract.editingInputV2Fields.subtracting([omitted]))
    #expect(editing[panelActive ? "panelActive" : "typingTransformed"] as? Bool == true)
    let capture = try #require(editing["capture"] as? [[String: Any]])
    #expect(capture.compactMap { $0["modifiers"] as? Int } == [9, 4])
    #expect(editing["generation"] as? String == "2")
    #expect(editing["acknowledged"] as? String == "3")
    #expect((editing["clipboard"] as? [String: Any])?["text"] as? String == "abcd")
    #expect(record["dragRegions"] as? [[Int]] == [[0, 0, 2, 1]])

    let styles = try #require(record["styles"] as? [Any])
    let styleObjects = styles.compactMap { $0 as? [String: Any] }
    #expect(!styleObjects.isEmpty)
    let styleKeys = styleObjects.reduce(into: Set<String>()) { $0.formUnion($1.keys) }
    #expect(styleKeys == HostWireSchema.WebWire.styleKeys)
    let underline = try #require(
      styleObjects.compactMap { $0["underline"] as? [String: Any] }.first
    )
    #expect(Set(underline.keys) == HostWireSchema.WebWire.lineStyleKeys)

    for row in try #require(record["rows"] as? [[Any]]) {
      for cell in row {
        let tuple = try #require(cell as? [Any])
        #expect(tuple.count == HostWireSchema.WebWire.cellTupleArity)
      }
    }

    let images = try #require(record["images"] as? [[String: Any]])
    #expect(Set(try #require(images.first).keys) == HostWireSchema.WebWire.imageKeys)

    let damage = try #require(record["damage"] as? [String: Any])
    #expect(Set(damage.keys) == HostWireSchema.WebWire.damageKeys)

    let nodes = try #require(record["accessibilityTree"] as? [[String: Any]])
    #expect(
      Set(try #require(nodes.first).keys) == HostWireSchema.WebWire.accessibilityNodeKeys
    )

    let properties = try #require(nodes.first?["properties"] as? [String: Any])
    #expect(Set(properties.keys) == HostWireSchema.WebWire.accessibilityPropertyKeys)
    #expect(properties["selected"] as? Bool == true)
    #expect(properties["textKind"] as? String == "paragraph")
    #expect(properties["controls"] as? [String] == ["root/related"])
    #expect(properties["language"] as? String == "Detail é\nquoted \"text\"")
    let control = try #require(nodes.first)
    #expect(control["actionTarget"] as? String == "fixture-token")
    #expect(control["actions"] as? [String] == ["focus", "setValue", "custom"])
    #expect(control["customActions"] as? [String] == ["Reset"])
    #expect(control["isEnabled"] as? Bool == false)
    #expect(control["isAccessibilityFocused"] as? Bool == true)
    #expect(control["navigationCategories"] as? [String] == ["Comparisons"])
    let assistiveFocus = try #require(record["accessibilityFocusRequest"] as? [String: Any])
    #expect(Set(assistiveFocus.keys) == ["generation", "target"])
    #expect(assistiveFocus["generation"] as? String == String(UInt64.max))
    #expect(assistiveFocus["target"] as? String == "fixture-token")
    let value = try #require(control["value"] as? [String: Any])
    #expect(value["type"] as? String == "text")
    #expect(value["value"] as? String == "Current")
    #expect(control["valueMax"] as? Double == 10)
    #expect(control["textSelection"] as? [Int] == [4, 1])

    let announcements = try #require(record["accessibilityAnnouncements"] as? [[String: Any]])
    #expect(
      Set(try #require(announcements.first).keys)
        == HostWireSchema.WebWire.accessibilityAnnouncementKeys
    )

    let scrollRegions = try #require(record["scrollRegions"] as? [[String: Any]])
    #expect(
      Set(try #require(scrollRegions.first).keys) == HostWireSchema.WebWire.scrollRegionKeys
    )

    let focusIndicator = try #require(record["focusIndicator"] as? [String: Any])
    #expect(Set(focusIndicator.keys) == HostWireSchema.WebWire.focusIndicatorKeys)
    #expect(
      focusIndicator["semantics"] as? String == HostWireSchema.focusSemanticsToken(.edit)
    )
    #expect(focusIndicator["prefersTextInput"] as? Bool == true)
    #expect(focusIndicator["hasFocusedRegion"] as? Bool == true)
    #expect(focusIndicator["focusedIdentity"] as? String == "root/field")

    #expect(record["preferredGridWidth"] as? Int == 9)
    #expect(record["preferredGridHeight"] as? Int == 8)
  }

  @Test("hyperlink cells emit deduplicated link targets and per-row runs")
  func hyperlinkCellsEmitLinkRunsAndTargets() throws {
    let record = try Self.decodedSurfaceFrame(
      HostWireFrameEncoder.encode(Self.fullyPopulatedFrame())
    )

    let targets = try #require(record["linkTargets"] as? [String])
    #expect(targets == ["https://a.example/docs", "https://b.example"])

    let links = try #require(record["links"] as? [[Any]])
    #expect(links.count == 2)
    for linkRow in links {
      #expect(linkRow.count == HostWireSchema.WebWire.linkRowTupleArity)
      for run in try #require(linkRow[1] as? [[Any]]) {
        #expect(run.count == HostWireSchema.WebWire.linkRunTupleArity)
      }
    }
    // Row 0: an "ab" run on target 0, then "c" on target 1. Row 1: the wide
    // lead cell's span covers its continuation — one two-column run.
    let rowZeroRuns = try #require(links[0][1] as? [[Int]])
    #expect(links[0][0] as? Int == 0)
    #expect(rowZeroRuns == [[0, 2, 0], [2, 1, 1]])
    let rowOneRuns = try #require(links[1][1] as? [[Int]])
    #expect(links[1][0] as? Int == 1)
    #expect(rowOneRuns == [[0, 2, 0]])
  }

  @Test("a fully-populated delta frame emits exactly the manifest key sets")
  func deltaFrameEmitsExactlyTheManifestSurface() throws {
    // Every optional delta key must be emitted for the manifest comparison to
    // be exact, and `stylesBase` appears only under a negotiated
    // `styleAppend` — so the fully-populated delta is a fully-negotiated one.
    var state = HostWireCapabilities(
      acceptsDeltaFrames: true, styleAppend: true, geometryRevisions: true, sharedViewport: true,
      editingInputV2: true
    )
    .negotiatedEncodingState(epochID: 2)
    _ = HostWireFrameEncoder.encode(
      HostWireFrameModel(Self.fullyPopulatedFrame().hostProjection),
      fallbackBackground: TerminalAppearance.fallback.backgroundColor,
      state: &state
    )

    let record = try Self.decodedSurfaceFrame(
      HostWireFrameEncoder.encode(
        HostWireFrameModel(
          Self.fullyPopulatedFrame(
            sequence: 100,
            panelActive: false,
            damage: HostDamage(
              textRows: [HostDamage.TextRow(row: 0, columnRanges: [0..<2])]
            )
          ).hostProjection
        ),
        fallbackBackground: TerminalAppearance.fallback.backgroundColor,
        state: &state
      )
    )

    #expect(record["version"] as? Int == 4)
    #expect(record["encoding"] as? String == "delta")
    let editing = try #require(record["editingInputV2"] as? [String: Any])
    #expect(editing["typingTransformed"] as? Bool == true)
    #expect(editing["panelActive"] == nil)
    #expect(
      Set(record.keys)
        == HostWireSchema.WebWire.deltaFrameKeys
        .union(HostWireSchema.WebWire.deltaFrameOptionalKeys)
    )
    for deltaRow in try #require(record["deltaRows"] as? [[Any]]) {
      for cell in try #require(deltaRow[1] as? [[Any]]) {
        #expect(cell.count == HostWireSchema.WebWire.cellTupleArity)
      }
    }
  }

  @Test("additive fields do not change the version of a raster frame")
  func additiveFieldsDoNotChangeTheVersion() throws {
    let record = try Self.decodedSurfaceFrame(
      HostWireFrameEncoder.encode(Self.linkedRasterSurface())
    )

    // Decoders match the version exactly; additive fields must not move it
    // (see the HostWireSchema wire-evolution policy).
    #expect(record["version"] as? Int == 4)
    #expect(record["links"] != nil)
    #expect(record["linkTargets"] != nil)
    #expect(
      Set(record.keys)
        == HostWireSchema.WebWire.fullFrameKeys.union(["epoch", "gen", "links", "linkTargets"])
    )
  }

  @Test("default frames emit only delivery stamps among optional fields")
  func defaultFramesEmitOnlyDeliveryStampsAmongOptionalFields() throws {
    let record = try Self.decodedSurfaceFrame(
      HostWireFrameEncoder.encode(
        RasterSurface(size: CellSize(width: 2, height: 1), lines: ["ok"])
      )
    )

    #expect(Set(record.keys) == HostWireSchema.WebWire.fullFrameKeys.union(["epoch", "gen"]))
    #expect(record["version"] as? Int == 4)
  }

  @Test("hidden is emitted only for hidden accessibility nodes")
  func hiddenEmitsOnlyWhenTrue() throws {
    let identity = Identity(components: ["root", "row"])
    let record = try Self.decodedSurfaceFrame(
      HostWireFrameEncoder.encode(
        SemanticFrame(
          sequence: 7,
          raster: RasterSurface(size: CellSize(width: 2, height: 1), lines: ["ok"]),
          semantics: SemanticSnapshot(
            accessibilityNodes: [
              AccessibilityNode(
                identity: identity,
                rect: CellRect(origin: .zero, size: CellSize(width: 2, height: 1)),
                role: .group,
                hidden: true
              ),
              AccessibilityNode(
                identity: identity.child(.named("visible")),
                rect: CellRect(origin: .zero, size: CellSize(width: 2, height: 1)),
                role: .group
              ),
            ]
          ),
          focusedIdentity: nil
        )
      )
    )

    let nodes = try #require(record["accessibilityTree"] as? [[String: Any]])
    #expect(nodes.count == 2)
    #expect(nodes[0]["hidden"] as? Bool == true)
    #expect(nodes[1]["hidden"] == nil)
  }

  @Test("the canonical shared totality fixture matches the encoder output")
  func canonicalFixtureMatchesEncoderOutput() throws {
    // `Fixtures/Transport/host-wire-totality.txt` is the cross-repo
    // canonical fixture: swift-tui-web's decoder tests parse a byte-identical
    // copy, and the coordination root's transport_fixture_sync gate keeps the
    // copies in lockstep — so this pin is what makes an encoder change
    // propagate loudly to the sibling repo instead of silently drifting.
    // Regenerate with SWIFTTUI_REGENERATE_TRANSPORT_FIXTURES=1, then re-run the
    // sync flow described in swift-tui-org/docs/swift-tui/DEVELOPMENT.md.
    var state = HostWireEncodingState(deltaEnabled: false, epochID: 1)
    let encoded = HostWireFrameEncoder.encode(
      HostWireFrameModel(Self.fullyPopulatedFrame().hostProjection),
      fallbackBackground: TerminalAppearance.fallback.backgroundColor,
      state: &state
    )
    let url = Self.fixtureURL("host-wire-totality.txt")

    if ProcessInfo.processInfo.environment["SWIFTTUI_REGENERATE_TRANSPORT_FIXTURES"] == "1" {
      try encoded
        .replacingOccurrences(of: "\u{001E}", with: "\\u001E")
        .write(to: url, atomically: true, encoding: .utf8)
    }

    let fixture = try String(contentsOf: url, encoding: .utf8)
      .replacingOccurrences(of: "\\u001E", with: "\u{001E}")
    #expect(encoded == fixture)
  }

  @Test("the canonical composited-image fixture matches the encoder output")
  func compositedImageFixtureMatchesEncoderOutput() throws {
    // `Fixtures/Transport/host-wire-composited-image.txt` byte-pins the
    // image pre-blend contract: an attachment carrying `compositing` metadata
    // is replaced on the wire by the deterministic blended PNG payload
    // (stable `blend:png:` content-hash ID, blended bytes, visible bounds).
    // swift-tui-web parses a byte-identical copy and the coordination root's
    // transport_fixture_sync gate keeps the copies in lockstep. Regenerate
    // with SWIFTTUI_REGENERATE_TRANSPORT_FIXTURES=1.
    var state = HostWireEncodingState(deltaEnabled: false, epochID: 1)
    let encoded = HostWireFrameEncoder.encode(
      Self.compositedImageFrame(),
      state: &state
    )

    // Red-proof that the pre-blend path engaged: a compositing-tagged
    // attachment must emit the blended payload, not its raw source bytes.
    let record = try Self.decodedSurfaceFrame(encoded)
    let images = try #require(record["images"] as? [[String: Any]])
    let imageID = try #require(images.first?["id"] as? String)
    #expect(imageID.hasPrefix("blend:png:"))
    #expect(images.first?["format"] as? String == "png")
    #expect(images.first?["dataBase64"] != nil)

    let url = Self.fixtureURL("host-wire-composited-image.txt")
    if ProcessInfo.processInfo.environment["SWIFTTUI_REGENERATE_TRANSPORT_FIXTURES"] == "1" {
      try encoded
        .replacingOccurrences(of: "\u{001E}", with: "\\u001E")
        .write(to: url, atomically: true, encoding: .utf8)
    }

    let fixture = try String(contentsOf: url, encoding: .utf8)
      .replacingOccurrences(of: "\\u001E", with: "\u{001E}")
    #expect(encoded == fixture)
  }

  // MARK: - Fixtures

  private static func fixtureURL(
    _ filename: String
  ) -> URL {
    URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("Fixtures")
      .appendingPathComponent("Transport")
      .appendingPathComponent(filename)
  }

  /// Every host-serialized field populated to a distinctive non-default value,
  /// including the fields the web wire historically dropped: hyperlinks, a
  /// hidden accessibility node, an `.edit` focus region, and a preferred
  /// layout size.
  private static func fullyPopulatedFrame(
    sequence: SemanticFrameSequence = 99,
    panelActive: Bool = true,
    damage: HostDamage? = HostDamage(
      textRows: [HostDamage.TextRow(row: 1, columnRanges: [0..<2])]
    )
  ) -> SemanticFrame {
    let focused = Identity(components: ["root", "field"])
    var controlNode = AccessibilityNode(
      identity: focused, parentIdentity: Identity(components: ["root"]),
      rect: CellRect(origin: .zero, size: CellSize(width: 4, height: 1)),
      role: .textField, label: "Field", hint: "Type here", hidden: true,
      liveRegion: .polite, cursorAnchor: CellPoint(x: 1, y: 0))
    controlNode.properties = .init(
      selected: true,
      expanded: true,
      popup: .dialog,
      modal: true,
      required: true,
      invalid: true,
      busy: true,
      readOnly: true,
      description: "Detail é\nquoted \"text\"",
      valueDescription: "Detail é\nquoted \"text\"",
      language: "Detail é\nquoted \"text\"",
      headingLevel: 2,
      level: 2,
      positionInSet: 2,
      setSize: 2,
      rowIndex: 2,
      columnIndex: 2,
      rowCount: 2,
      columnCount: 2,
      rowSpan: 2,
      columnSpan: 2,
      textKind: .paragraph,
      sort: .ascending,
      labelledBy: [Identity(components: ["root", "related"])],
      describedBy: [Identity(components: ["root", "related"])],
      errorMessage: [Identity(components: ["root", "related"])],
      controls: [Identity(components: ["root", "related"])],
      owns: [Identity(components: ["root", "related"])],
      flowTo: [Identity(components: ["root", "related"])],
      activeDescendant: Identity(components: ["root", "related"])
    )
    controlNode.textInput = .init(
      selection: 1..<4, insertionOffset: 1)
    controlNode.actionTarget = "fixture-token"
    controlNode.control = .init(
      actions: [.focus, .setValue, .custom], value: .text("Current"),
      minimum: 0, maximum: 10, step: 1,
      selection: .init(
        pattern: .menu, options: [.init(id: "choice-1", label: "First", isEnabled: true)]),
      customActions: ["Reset"], opensLink: true)
    controlNode.isEnabled = false
    controlNode.isAccessibilityFocused = true
    controlNode.navigationCategories = ["Comparisons"]
    var frame = SemanticFrame(
      sequence: sequence,
      raster: Self.linkedRasterSurface(),
      semantics: SemanticSnapshot(
        interactionRegions: [
          InteractionRegion(
            identity: focused, rect: .init(origin: .zero, size: .init(width: 2, height: 1)),
            routeID: RouteID(identity: focused), captureOnPress: true)
        ],
        focusRegions: [
          FocusRegion(
            identity: focused,
            rect: CellRect(origin: .zero, size: CellSize(width: 4, height: 1)),
            focusInteractions: .edit
          )
        ],
        scrollRoutes: [
          ScrollRoute(
            identity: Identity(components: ["root", "list"]),
            viewportRect: CellRect(origin: .zero, size: CellSize(width: 4, height: 2)),
            contentBounds: CellRect(origin: .zero, size: CellSize(width: 4, height: 9)),
            contentOffset: CellPoint(x: 0, y: 2)
          )
        ],
        accessibilityNodes: [controlNode],
        accessibilityAnnouncements: [
          AccessibilityAnnouncement(message: "Ready", politeness: .assertive)
        ]
      ),
      focusedIdentity: focused,
      rasterDamage: damage,
      preferredLayoutSize: CellSize(width: 9, height: 8)
    )
    frame.semantics.browserEditing = .init(
      target: "fixture-token", generation: 2, revision: 6, acknowledged: 3, accepted: true,
      capture: [
        .init(.arrowRight, modifiers: [.command, .shift]), .init(.character("z"), modifiers: .ctrl),
      ],
      editor: .textEditor, editable: true, panelActive: panelActive,
      clipboard: .init(id: 7, operation: .cut, text: "abcd", clientID: nil),
      placement: .init(
        selection: 0..<4, insertionOffset: 4,
        anchorBounds: .init(origin: .zero, size: .init(width: 1, height: 1)),
        caretBounds: .init(origin: .init(x: 3, y: 0), size: .init(width: 1, height: 1)),
        selectionRects: [.init(origin: .zero, size: .init(width: 4, height: 1))],
        visibleRange: 0..<6),
      typingTransformed: true)
    frame.semantics.accessibilityFocusRequest = .init(
      generation: UInt64.max, target: "fixture-token")
    frame.semantics.accessibilityActionResponse = .init(
      requestID: 7, target: "fixture-token", result: .accepted)
    frame.hostGeometryStamp = .init(session: 0, revision: 0, viewportRevision: 1)
    return frame
  }

  /// Four columns, two rows: an "ab" link run and a "c" link on row 0, a wide
  /// lead + continuation pair sharing a link on row 1, plus a fully-populated
  /// text style and a decodable PNG image attachment.
  private static func linkedRasterSurface() -> RasterSurface {
    let styled = ResolvedTextStyle(
      foregroundColor: .red,
      backgroundColor: .black,
      emphasis: [.bold, .italic],
      underlineStyle: TextLineStyle(pattern: .double, color: .yellow),
      strikethroughStyle: TextLineStyle(pattern: .dot, color: .red),
      opacity: 0.75
    )
    return RasterSurface(
      size: CellSize(width: 4, height: 2),
      cells: [
        [
          RasterCell(character: "a", style: styled, hyperlink: "https://a.example/docs"),
          RasterCell(character: "b", hyperlink: "https://a.example/docs"),
          RasterCell(character: "c", hyperlink: "https://b.example"),
          RasterCell(character: "d"),
        ],
        [
          RasterCell(character: "宽", spanWidth: 2, hyperlink: "https://a.example/docs"),
          RasterCell(
            character: " ", spanWidth: 0, continuationLeadX: 0,
            hyperlink: "https://a.example/docs"),
          RasterCell(character: "e"),
          RasterCell(character: " "),
        ],
      ],
      imageAttachments: [
        RasterImageAttachment(
          identity: Identity(components: ["root", "image"]),
          bounds: CellRect(origin: .zero, size: CellSize(width: 1, height: 1)),
          source: .data(Self.redPixelPNGBytes()),
          resolvedReference: .embeddedImage(Self.redPixelPNGBytes()),
          pixelSize: PixelSize(width: 1, height: 1),
          opacity: 0.375
        )
      ]
    )
  }

  /// One compositing-tagged attachment over a captured blue backdrop. The
  /// blend inputs are exact-arithmetic by construction (opaque red source,
  /// `.normal` blend) so the blended PNG bytes are platform-stable and safe
  /// to byte-freeze.
  private static func compositedImageFrame() -> SemanticFrame {
    let pngBytes = Self.redPixelPNGBytes()
    let bounds = CellRect(origin: .zero, size: CellSize(width: 1, height: 1))
    return SemanticFrame(
      sequence: 41,
      raster: RasterSurface(
        size: CellSize(width: 2, height: 1),
        cells: [[RasterCell(character: "i"), RasterCell(character: " ")]],
        imageAttachments: [
          RasterImageAttachment(
            identity: Identity(components: ["root", "blend"]),
            bounds: bounds,
            source: .data(pngBytes),
            resolvedReference: .embeddedImage(pngBytes),
            pixelSize: PixelSize(width: 2, height: 2),
            cellPixelSize: PixelSize(width: 2, height: 2),
            scalingMode: .fit,
            opacity: 0.5,
            compositing: RasterImageCompositing(
              blendMode: .normal,
              destinationBackdrop: RasterImageBackdrop(
                bounds: bounds,
                cells: [RasterImageBackdropCell(backgroundColor: .blue)]
              ),
              cellPixelSize: PixelSize(width: 2, height: 2),
              backdropSignature: 0xF18
            )
          )
        ]
      ),
      semantics: SemanticSnapshot(),
      focusedIdentity: nil
    )
  }

  private static func redPixelPNGBytes() -> [UInt8] {
    Array(
      Data(
        base64Encoded:
          "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAEElEQVR4AQEFAPr/AP8AAP8FAAH/+lyI0QAAAABJRU5ErkJggg=="
      )!
    )
  }

  private static func decodedSurfaceFrame(
    _ output: String
  ) throws -> [String: Any] {
    let prefix = "\u{001E}surface:"
    let line = output.trimmingCharacters(in: .newlines)
    #expect(line.hasPrefix(prefix))
    let json = String(line.dropFirst(prefix.count))
    let decoded = try JSONSerialization.jsonObject(with: Data(json.utf8))
    return try #require(decoded as? [String: Any])
  }
}
