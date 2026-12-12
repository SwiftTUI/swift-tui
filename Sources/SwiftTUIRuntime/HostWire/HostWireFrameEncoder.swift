import SwiftTUICore

// `HostWireImageFormat` and the image-attachment encoding cluster live in
// `HostWireImageEncoder.swift`. `encodeRect` and `jsonString` are widened to
// `package` (still namespaced under `HostWireFrameEncoder`) so that file can
// reach them.
//
// This encoder is a *format adapter* over the shared `HostWireFrameModel`
// (F18): every emitted value — traversal, style table, link runs, semantic
// projections — is read from the model, while the RS-framed hand-rolled JSON
// byte shape (key order, tuple arities, whitespace) stays owned here and
// frozen by the transport fixtures. It lives in the runtime (not the WASI
// bridge) because the wire is host-neutral: the WASI/WebHost transports and
// the converged Android host all emit it (convergence proposal
// 2026-07-22-002).

package enum HostWireFrameEncoder {
  package static func encodeClipboard(
    _ text: String
  ) -> String {
    // recovery-ok: the rejection record says it to the host.
    guard let bytes = try? HostWireBudget.jsonStringBytes(text),
      bytes <= HostWireBudget.recordBytes - "\u{001E}clipboard:{\"text\":}".utf8.count
    else { return HostWireBudget.rejectionRecord }
    return "\u{001E}clipboard:{\"text\":\(jsonString(text))}\n"
  }

  /// Throws when the text of the issue is larger than a record.
  package static func encodeRuntimeIssue(
    _ issue: RuntimeIssue
  ) throws(HostWireBudget.Exceeded) -> String {
    let strings = [
      issue.severity.rawValue, issue.code, issue.message, issue.description,
      issue.origin.rawValue, issue.identity?.path ?? "", issue.viewType ?? "",
    ]
    var bytes = 128
    for string in strings {
      let count = try HostWireBudget.jsonStringBytes(string)
      guard count <= HostWireBudget.recordBytes - bytes else { throw .limit }
      bytes += count
    }
    var fields = [
      "\"severity\":\(jsonString(issue.severity.rawValue))",
      "\"code\":\(jsonString(issue.code))",
      "\"message\":\(jsonString(issue.message))",
      "\"description\":\(jsonString(issue.description))",
      "\"origin\":\(jsonString(issue.origin.rawValue))",
    ]
    if let identity = issue.identity {
      fields.append("\"identity\":\(jsonString(identity.path))")
    }
    if let viewType = issue.viewType {
      fields.append("\"viewType\":\(jsonString(viewType))")
    }
    return "\u{001E}runtimeIssue:{\(fields.joined(separator: ","))}\n"
  }

  package static func encodeFrameDiagnostic(
    _ record: FrameDiagnosticRecord
  ) -> String {
    let fields = FrameDiagnosticsTSVFormatting.fields(for: record)
    let prefix =
      "\u{001E}frameDiagnostic:{"
      + "\"format\":\"swift-tui-frame-diagnostics-v1\","
      + "\"header\":[\(FrameDiagnosticsTSVFormatting.headerFields.map(jsonString).joined(separator: ","))],"
      + "\"fields\":["
    let suffix = "]}"
    var bytes = prefix.utf8.count + suffix.utf8.count + max(0, fields.count - 1)
    for field in fields {
      // recovery-ok: the rejection record says it to the host.
      guard let count = try? HostWireBudget.jsonStringBytes(field),
        count <= HostWireBudget.recordBytes - bytes
      else { return HostWireBudget.rejectionRecord }
      bytes += count
    }
    return prefix + fields.map(jsonString).joined(separator: ",") + suffix + "\n"
  }

  package static func encode(
    _ surface: RasterSurface
  ) -> String {
    var state = HostWireCapabilities().negotiatedEncodingState()
    return encode(surface, damage: nil, state: &state)
  }

  package static func encode(
    _ surface: RasterSurface,
    damage: HostDamage?
  ) -> String {
    var state = HostWireCapabilities().negotiatedEncodingState()
    return encode(surface, damage: damage, state: &state)
  }

  package static func encode(
    _ surface: RasterSurface,
    fallbackBackground: Color = TerminalAppearance.fallback.backgroundColor,
    state: inout HostWireEncodingState
  ) -> String {
    encode(
      surface,
      sequence: nil,
      semanticSnapshot: nil,
      focusedIdentity: nil,
      damage: nil,
      fallbackBackground: fallbackBackground,
      state: &state
    )
  }

  package static func encode(
    _ surface: RasterSurface,
    damage: HostDamage?,
    fallbackBackground: Color = TerminalAppearance.fallback.backgroundColor,
    state: inout HostWireEncodingState
  ) -> String {
    encode(
      surface,
      sequence: nil,
      semanticSnapshot: nil,
      focusedIdentity: nil,
      damage: damage,
      fallbackBackground: fallbackBackground,
      state: &state
    )
  }

  package static func encode(
    _ frame: SemanticFrame
  ) -> String {
    var state = HostWireCapabilities().negotiatedEncodingState()
    return encode(frame, state: &state)
  }

  package static func encode(
    _ frame: SemanticFrame,
    fallbackBackground: Color = TerminalAppearance.fallback.backgroundColor,
    state: inout HostWireEncodingState
  ) -> String {
    encode(
      HostWireFrameModel(frame.hostProjection),
      fallbackBackground: fallbackBackground,
      state: &state
    )
  }

  package static func encode(
    _ surface: RasterSurface,
    sequence: SemanticFrameSequence?,
    semanticSnapshot: SemanticSnapshot?,
    focusedIdentity: Identity?,
    damage: HostDamage?,
    preferredLayoutSize: CellSize? = nil,
    fallbackBackground: Color = TerminalAppearance.fallback.backgroundColor,
    state: inout HostWireEncodingState
  ) -> String {
    encode(
      HostWireFrameModel(
        surface: surface,
        sequence: sequence,
        semanticSnapshot: semanticSnapshot,
        focusedIdentity: focusedIdentity,
        damage: damage,
        preferredLayoutSize: preferredLayoutSize
      ),
      fallbackBackground: fallbackBackground,
      state: &state
    )
  }

  package struct EncodingOutcome {
    package var record: String
    package var failureDescription: String?
    package var runtimeIssue: RuntimeIssue? = nil
  }

  package static func encode(
    _ model: HostWireFrameModel,
    fallbackBackground: Color,
    state: inout HostWireEncodingState
  ) -> String {
    let output = encodeReportingFailure(
      model, fallbackBackground: fallbackBackground, state: &state)
    if let issue = output.runtimeIssue { RunLog.current.reportWithoutScene(issue) }
    return output.record
  }

  package static func encodeReportingFailure(
    _ model: HostWireFrameModel,
    fallbackBackground: Color,
    state: inout HostWireEncodingState
  ) -> EncodingOutcome {
    var candidate = state
    do {
      try HostWireBudget.validate(model)
      let output = try encodeAdmitted(
        model, fallbackBackground: fallbackBackground, state: &candidate)
      candidate.omitsAccessibility = false
      state = candidate
      return EncodingOutcome(record: output)
    } catch {
      // recovery-ok: the record that takes the place of the frame is an issue.
      if error is HostWireBudget.Exceeded, !model.accessibilityNodes.isEmpty {
        let fallback = model.omittingAccessibilityTree()
        // A failed attempt may have interned styles/images or advanced its
        // generation. Retry from the last delivered state, not that candidate.
        var retry = state
        do {
          try HostWireBudget.validate(fallback)
          let output = try encodeAdmitted(
            fallback, fallbackBackground: fallbackBackground, state: &retry)
          let issue = state.omitsAccessibility ? nil : HostWireBudget.accessibilityOmissionIssue
          retry.omitsAccessibility = true
          state = retry
          return EncodingOutcome(record: output, runtimeIssue: issue)
        } catch {
          // recovery-ok: the first error answers below.
          // Non-accessibility overflow keeps the established rejection policy.
        }
      }
      state.hasBaseline = false
      return EncodingOutcome(
        record: HostWireBudget.rejectionRecord,
        failureDescription: "Host wire allocation budget exceeded: \(error)")
    }
  }

  private static func encodeAdmitted(
    _ model: HostWireFrameModel,
    fallbackBackground: Color,
    state: inout HostWireEncodingState
  ) throws -> String {
    guard state.deltaEnabled else {
      let generation = state.nextGen()
      return try encodeFull(
        model,
        fallbackBackground: fallbackBackground,
        epochID: state.epochID,
        generation: generation,
        geometryRevisionsEnabled: state.geometryRevisionsEnabled,
        sharedViewportEnabled: state.sharedViewportEnabled,
        announcesDebugBuild: state.announcesDebugBuild,
        knownImageIDs: &state.knownImageIDs
      ).output
    }

    switch model.deltaDecision(for: state) {
    case .full:
      let generation = state.nextGen()
      let full = try encodeFull(
        model,
        fallbackBackground: fallbackBackground,
        epochID: state.epochID,
        generation: generation,
        geometryRevisionsEnabled: state.geometryRevisionsEnabled,
        sharedViewportEnabled: state.sharedViewportEnabled,
        announcesDebugBuild: state.announcesDebugBuild,
        knownImageIDs: &state.knownImageIDs
      )
      state.rebaseline(onFrameStyles: full.styles, gridSize: model.gridSize)
      return full.output
    case .delta(let damage):
      if let output = try encodeDelta(
        model,
        damage: damage,
        fallbackBackground: fallbackBackground,
        state: &state
      ) {
        state.recordDeltaBaseline(gridSize: model.gridSize)
        return output
      }
      let generation = state.nextGen()
      let full = try encodeFull(
        model,
        fallbackBackground: fallbackBackground,
        epochID: state.epochID,
        generation: generation,
        geometryRevisionsEnabled: state.geometryRevisionsEnabled,
        sharedViewportEnabled: state.sharedViewportEnabled,
        announcesDebugBuild: state.announcesDebugBuild,
        knownImageIDs: &state.knownImageIDs
      )
      state.rebaseline(onFrameStyles: full.styles, gridSize: model.gridSize)
      return full.output
    }
  }

  private static func encodeFull(
    _ model: HostWireFrameModel,
    fallbackBackground: Color,
    epochID: HostWireEpochID,
    generation: HostWireGeneration,
    geometryRevisionsEnabled: Bool,
    sharedViewportEnabled: Bool,
    announcesDebugBuild: Bool,
    knownImageIDs: inout Set<ImageWireID>
  ) throws -> (output: String, styles: HostWireStyleTable) {
    var styles = HostWireStyleTable(gridSize: model.gridSize)
    var rows: [String] = []
    rows.reserveCapacity(model.surface.cells.count)
    var rowBytes = 0
    for row in model.surface.cells {
      guard let encoded = encodeRow(row, width: model.gridSize.width, interningInto: &styles) else {
        preconditionFailure("one full frame exceeded its grid-sized wire-style budget")
      }
      rowBytes += encoded.utf8.count + 1
      guard rowBytes <= HostWireBudget.recordBytes else { throw HostWireBudget.Exceeded.limit }
      rows.append(encoded)
    }
    let accessibilityTree = try encodeAccessibilityTree(model.accessibilityNodes)
    let accessibilityAnnouncements = try encodeAccessibilityAnnouncements(
      model.accessibilityAnnouncements
    )
    let scrollRegions = try encodeScrollRegions(model.scrollRegions)

    var json = HostWireRecord("\u{001E}surface:{")
    json += "\"version\":\(HostWireSchema.recordVersion)"
    json += ",\"epoch\":\(epochID.rawValue)"
    json += ",\"gen\":\(generation.rawValue)"
    if geometryRevisionsEnabled {
      json += ",\"geometryRevision\":\(model.geometryRevision?.rawValue ?? 0)"
    }
    if sharedViewportEnabled, let revision = model.viewportRevision {
      json += ",\"viewportRevision\":\(revision)"
    }
    if announcesDebugBuild { json += ",\"debugBuild\":true" }
    if let sequence = model.sequence {
      json += ",\"sequence\":\(sequence.rawValue)"
    }
    json += ",\"width\":\(max(0, model.gridSize.width))"
    json += ",\"height\":\(max(0, model.gridSize.height))"
    json += ",\"styles\":["
    json += try HostWireBudget.joined(styles.encodedElements)
    json += "]"
    json += ",\"rows\":["
    json += rows.joined(separator: ",")
    json += "]"
    json += ",\"images\":["
    json += try encodeImagesBounded(
      model.imageAttachments,
      fallbackBackground: fallbackBackground,
      knownImageIDs: &knownImageIDs,
      paintLayers: model.surface.paintLayers
    ).joined(separator: ",")
    json += "]"
    if let damage = model.damage {
      json += ",\"damage\":"
      json += try encodeDamage(damage)
    }
    if !model.paragraphs.isEmpty {
      let paragraphs = try HostWireBudget.collect(
        model.paragraphs.lazy.map { paragraph in
          "{\"id\":\(jsonString(paragraph.identity.path)),\"rect\":\(encodeRect(paragraph.rect))}"
        })
      json += ",\"paragraphs\":[" + paragraphs.joined(separator: ",") + "]"
    }
    if !accessibilityTree.isEmpty {
      json += ",\"accessibilityTree\":["
      json += accessibilityTree.joined(separator: ",")
      json += "]"
    }
    if !accessibilityAnnouncements.isEmpty {
      json += ",\"accessibilityAnnouncements\":["
      json += accessibilityAnnouncements.joined(separator: ",")
      json += "]"
    }
    if !scrollRegions.isEmpty {
      json += ",\"scrollRegions\":["
      json += scrollRegions.joined(separator: ",")
      json += "]"
    }
    json += try encodeAdditiveFields(for: model)
    json += "}\n"
    return (try json.finish(), styles)
  }

  private static func encodeDelta(
    _ model: HostWireFrameModel,
    damage: HostDamage,
    fallbackBackground: Color,
    state: inout HostWireEncodingState
  ) throws -> String? {
    var candidate = state
    // Captured before the interning loop grows the table: everything at or
    // after this index is new in *this* record.
    let styleBase = state.persistentStyles.count
    var deltaRows: [String] = []
    deltaRows.reserveCapacity(model.deltaRowIndexes.count)
    var rowBytes = 0
    for rowIndex in model.deltaRowIndexes {
      guard
        let encodedRow = encodeRow(
          model.row(at: rowIndex), width: model.gridSize.width,
          interningInto: &candidate.persistentStyles
        )
      else {
        return nil
      }
      rowBytes += encodedRow.utf8.count + 32
      guard rowBytes <= HostWireBudget.recordBytes else { throw HostWireBudget.Exceeded.limit }
      deltaRows.append("[\(rowIndex),\(encodedRow)]")
    }
    let accessibilityTree = try encodeAccessibilityTree(model.accessibilityNodes)
    let accessibilityAnnouncements = try encodeAccessibilityAnnouncements(
      model.accessibilityAnnouncements
    )
    let scrollRegions = try encodeScrollRegions(model.scrollRegions)
    let baselineGeneration = HostWireGeneration(rawValue: candidate.recordsEncoded)
    let generation = candidate.nextGen()

    var json = HostWireRecord("\u{001E}surface:{")
    json += "\"version\":\(HostWireSchema.recordVersion)"
    json += ",\"encoding\":\"delta\""
    json += ",\"epoch\":\(candidate.epochID.rawValue)"
    json += ",\"gen\":\(generation.rawValue)"
    json += ",\"baselineGen\":\(baselineGeneration.rawValue)"
    if candidate.geometryRevisionsEnabled {
      json += ",\"geometryRevision\":\(model.geometryRevision?.rawValue ?? 0)"
    }
    if candidate.sharedViewportEnabled, let revision = model.viewportRevision {
      json += ",\"viewportRevision\":\(revision)"
    }
    if let sequence = model.sequence {
      json += ",\"sequence\":\(sequence.rawValue)"
    }
    json += ",\"width\":\(max(0, model.gridSize.width))"
    json += ",\"height\":\(max(0, model.gridSize.height))"
    if candidate.styleAppendEnabled {
      // Negotiated append shape: the styles array carries only what this
      // record added, and `stylesBase` is where the consumer must splice it
      // onto its retained table. Measured at Stage SV, the full retransmit was
      // 69.7% of late-record bytes in a style-churning epoch.
      json += ",\"stylesBase\":\(styleBase)"
      json += ",\"styles\":["
      json += try HostWireBudget.joined(
        candidate.persistentStyles.encodedElements.dropFirst(styleBase))
      json += "]"
    } else {
      json += ",\"styles\":["
      json += try HostWireBudget.joined(candidate.persistentStyles.encodedElements)
      json += "]"
    }
    json += ",\"deltaRows\":["
    json += deltaRows.joined(separator: ",")
    json += "]"
    json += ",\"images\":["
    json += try encodeImagesBounded(
      model.imageAttachments,
      fallbackBackground: fallbackBackground,
      knownImageIDs: &candidate.knownImageIDs,
      paintLayers: model.surface.paintLayers
    ).joined(separator: ",")
    json += "]"
    json += ",\"damage\":"
    json += try encodeDamage(damage)
    if !model.paragraphs.isEmpty {
      let paragraphs = try HostWireBudget.collect(
        model.paragraphs.lazy.map { paragraph in
          "{\"id\":\(jsonString(paragraph.identity.path)),\"rect\":\(encodeRect(paragraph.rect))}"
        })
      json += ",\"paragraphs\":[" + paragraphs.joined(separator: ",") + "]"
    }
    if !accessibilityTree.isEmpty {
      json += ",\"accessibilityTree\":["
      json += accessibilityTree.joined(separator: ",")
      json += "]"
    }
    if !accessibilityAnnouncements.isEmpty {
      json += ",\"accessibilityAnnouncements\":["
      json += accessibilityAnnouncements.joined(separator: ",")
      json += "]"
    }
    if !scrollRegions.isEmpty {
      json += ",\"scrollRegions\":["
      json += scrollRegions.joined(separator: ",")
      json += "]"
    }
    json += try encodeAdditiveFields(for: model)
    json += "}\n"
    state = candidate
    return try json.finish()
  }

  /// The F19 additive fields, shared by the full and delta record shapes. All
  /// of them are optional object keys so deployed decoders ignore rather than
  /// reject them, and none of them move the `version` literal — see the
  /// `HostWireSchema` wire-evolution policy.
  private static func encodeAdditiveFields(
    for model: HostWireFrameModel
  ) throws -> String {
    var json = HostWireRecord("")
    if !model.dragRegions.isEmpty {
      json += ",\"dragRegions\":["
      json += model.dragRegions.map(encodeRect).joined(separator: ",")
      json += "]"
    }
    if let request = model.accessibilityFocusRequest {
      json +=
        ",\"accessibilityFocusRequest\":{\"generation\":\(jsonString(String(request.generation)))"
      if let target = request.target { json += ",\"target\":\(jsonString(target))" }
      json += "}"
    }
    if let response = model.accessibilityActionResponse {
      json +=
        ",\"accessibilityActionResponse\":{\"requestID\":\(jsonString(String(response.requestID))),\"target\":\(jsonString(response.target)),\"result\":\(jsonString(response.result.rawValue))}"
    }
    if let links = try encodeLinks(for: model) {
      json += ",\"links\":[\(links.rows)]"
      json += ",\"linkTargets\":[\(links.targets)]"
    }
    if let focusIndicator = model.focusIndicator,
      focusIndicator.focusedIdentity != nil
    {
      json += ",\"focusIndicator\":\(encodeFocusIndicator(focusIndicator))"
    }
    if let preferredLayoutSize = model.preferredLayoutSize {
      json += ",\"preferredGridWidth\":\(preferredLayoutSize.width)"
      json += ",\"preferredGridHeight\":\(preferredLayoutSize.height)"
    }
    if let terminalStyle = model.terminalStyle {
      json += ",\"terminalStyle\":\(encodeTerminalStyle(terminalStyle))"
    }
    return try json.finish()
  }

  /// The resolved terminal appearance, emitted only on streams whose host
  /// consumes a runtime-owned style (the converged Android path); browser
  /// hosts own their appearance and never receive the key, so browser-path
  /// bytes are unchanged. Additive-optional per the wire-evolution policy.
  private static func encodeTerminalStyle(
    _ style: TerminalRenderStyle
  ) -> String {
    let appearance = style.appearance
    return "{"
      + "\"foregroundColor\":{\"hex\":\(jsonString(appearance.foregroundColor.hexString(format: .rrggbbaa)))},"
      + "\"backgroundColor\":{\"hex\":\(jsonString(appearance.backgroundColor.hexString(format: .rrggbbaa)))},"
      + "\"tintColor\":{\"hex\":\(jsonString(appearance.tintColor.hexString(format: .rrggbbaa)))}"
      + "}"
  }

  /// Per-row hyperlink runs plus a deduplicated URL table. The run and
  /// target derivation lives in `HostWireFrameModel`; this formats the
  /// frozen `[y,[[start,span,target]…]]` tuple shape.
  private static func encodeLinks(
    for model: HostWireFrameModel
  ) throws -> (rows: String, targets: String)? {
    let table = model.linkTable()
    guard !table.rows.isEmpty else {
      return nil
    }
    let rows = try HostWireBudget.collect(
      table.rows.lazy.map { row in
        let runs = row.runs.map { run in
          "[\(run.start),\(run.span),\(run.target)]"
        }.joined(separator: ",")
        return "[\(row.y),[\(runs)]]"
      })
    return (
      rows.joined(separator: ","),
      try HostWireBudget.joined(table.targets.lazy.map(jsonString))
    )
  }

  private static func encodeFocusIndicator(
    _ focusIndicator: FocusIndicator
  ) -> String {
    var fields: [String] = []
    if let focusedIdentity = focusIndicator.focusedIdentity {
      fields.append("\"focusedIdentity\":\(jsonString(focusedIdentity.path))")
    }
    fields.append(
      "\"semantics\":\(jsonString(HostWireSchema.focusSemanticsToken(focusIndicator.semantics)))")
    fields.append("\"prefersTextInput\":\(focusIndicator.prefersTextInput ? "true" : "false")")
    fields.append("\"hasFocusedRegion\":\(focusIndicator.hasFocusedRegion ? "true" : "false")")
    return "{" + fields.joined(separator: ",") + "}"
  }

  private static func encodeDamage(
    _ damage: HostDamage
  ) throws -> String {
    let fields = [
      "\"textRows\":[\(try HostWireBudget.joined(damage.textRows.lazy.map(encodeDamageTextRow)))]",
      "\"requiresFullTextRepaint\":\(damage.requiresFullTextRepaint ? "true" : "false")",
      "\"requiresFullGraphicsReplay\":\(damage.requiresFullGraphicsReplay ? "true" : "false")",
    ]
    return "{" + fields.joined(separator: ",") + "}"
  }

  private static func encodeDamageTextRow(
    _ row: HostDamage.TextRow
  ) -> String {
    let ranges = row.columnRanges.map { range in
      "[\(range.lowerBound),\(range.upperBound)]"
    }.joined(separator: ",")
    return "[\(row.row),[\(ranges)]]"
  }

  /// One wire row: continuation cells are skipped (their lead cell's span
  /// covers them) and each emitted cell's style is interned through the
  /// shared `HostWireStyleTable` — the full path interns into the frame
  /// table, the delta path into the persistent cross-frame epoch.
  private static func encodeRow(
    _ row: [RasterCell],
    width: Int,
    interningInto styles: inout HostWireStyleTable
  ) -> String? {
    var encodedCells: [String] = []
    encodedCells.reserveCapacity(row.count)

    for (x, cell) in row.enumerated() {
      guard !cell.isContinuation else {
        continue
      }
      guard let styleIndex = styles.index(for: cell.style) else {
        return nil
      }
      encodedCells.append(
        "[\(x),\(jsonString(String(cell.character))),\(HostWireFrameModel.visibleSpan(cell, at: x, width: width)),\(styleIndex)]"
      )
    }

    return "[" + encodedCells.joined(separator: ",") + "]"
  }

  private static func encodeAccessibilityProperties(_ properties: AccessibilityProperties) -> String
  {
    var fields: [String] = []
    if let value = properties.selected {
      fields.append("\"selected\":" + (value ? "true" : "false"))
    }
    if let value = properties.expanded {
      fields.append("\"expanded\":" + (value ? "true" : "false"))
    }
    if let value = properties.popup {
      fields.append("\"popup\":" + jsonString(value.rawValue))
    }
    if let value = properties.modal {
      fields.append("\"modal\":" + (value ? "true" : "false"))
    }
    if let value = properties.required {
      fields.append("\"required\":" + (value ? "true" : "false"))
    }
    if let value = properties.invalid {
      fields.append("\"invalid\":" + (value ? "true" : "false"))
    }
    if let value = properties.busy {
      fields.append("\"busy\":" + (value ? "true" : "false"))
    }
    if let value = properties.readOnly {
      fields.append("\"readOnly\":" + (value ? "true" : "false"))
    }
    if let value = properties.description {
      fields.append("\"description\":" + jsonString(value))
    }
    if let value = properties.valueDescription {
      fields.append("\"valueDescription\":" + jsonString(value))
    }
    if let value = properties.language {
      fields.append("\"language\":" + jsonString(value))
    }
    if let value = properties.headingLevel {
      fields.append("\"headingLevel\":" + String(value))
    }
    if let value = properties.level {
      fields.append("\"level\":" + String(value))
    }
    if let value = properties.positionInSet {
      fields.append("\"positionInSet\":" + String(value))
    }
    if let value = properties.setSize {
      fields.append("\"setSize\":" + String(value))
    }
    if let value = properties.rowIndex {
      fields.append("\"rowIndex\":" + String(value))
    }
    if let value = properties.columnIndex {
      fields.append("\"columnIndex\":" + String(value))
    }
    if let value = properties.rowCount {
      fields.append("\"rowCount\":" + String(value))
    }
    if let value = properties.columnCount {
      fields.append("\"columnCount\":" + String(value))
    }
    if let value = properties.rowSpan {
      fields.append("\"rowSpan\":" + String(value))
    }
    if let value = properties.columnSpan {
      fields.append("\"columnSpan\":" + String(value))
    }
    if let value = properties.textKind {
      fields.append("\"textKind\":" + jsonString(value.rawValue))
    }
    if let value = properties.sort {
      fields.append("\"sort\":" + jsonString(value.rawValue))
    }
    if let value = properties.labelledBy {
      fields.append(
        "\"labelledBy\":" + "["
          + value.map { jsonString($0.strippingEntityOccurrences.path) }.joined(separator: ",")
          + "]")
    }
    if let value = properties.describedBy {
      fields.append(
        "\"describedBy\":" + "["
          + value.map { jsonString($0.strippingEntityOccurrences.path) }.joined(separator: ",")
          + "]")
    }
    if let value = properties.errorMessage {
      fields.append(
        "\"errorMessage\":" + "["
          + value.map { jsonString($0.strippingEntityOccurrences.path) }.joined(separator: ",")
          + "]")
    }
    if let value = properties.controls {
      fields.append(
        "\"controls\":" + "["
          + value.map { jsonString($0.strippingEntityOccurrences.path) }.joined(separator: ",")
          + "]")
    }
    if let value = properties.owns {
      fields.append(
        "\"owns\":" + "["
          + value.map { jsonString($0.strippingEntityOccurrences.path) }.joined(separator: ",")
          + "]")
    }
    if let value = properties.flowTo {
      fields.append(
        "\"flowTo\":" + "["
          + value.map { jsonString($0.strippingEntityOccurrences.path) }.joined(separator: ",")
          + "]")
    }
    if let value = properties.activeDescendant {
      fields.append("\"activeDescendant\":" + jsonString(value.strippingEntityOccurrences.path))
    }
    return "{" + fields.joined(separator: ",") + "}"
  }

  private static func encodeAccessibilityTree(
    _ nodes: [HostWireFrameModel.WireAccessibilityNode]
  ) throws -> [String] {
    try HostWireBudget.collect(
      nodes.lazy.map { node in
        var fields = [
          "\"id\":\(jsonString(node.idPath))",
          "\"rect\":\(encodeRect(node.rect))",
          "\"role\":\(jsonString(node.roleToken))",
          "\"isFocused\":\(node.isFocused ? "true" : "false")",
        ]
        if !node.navigationCategories.isEmpty {
          fields.append(
            "\"navigationCategories\":[\(node.navigationCategories.map(jsonString).joined(separator: ","))]"
          )
        }
        if node.isAccessibilityFocused {
          fields.append("\"isAccessibilityFocused\":true")
        }
        if let parentIDPath = node.parentIDPath {
          fields.append("\"parentId\":\(jsonString(parentIDPath))")
        }
        if let label = node.label {
          fields.append("\"label\":\(jsonString(label))")
        }
        if let hint = node.hint {
          fields.append("\"hint\":\(jsonString(hint))")
        }
        if node.hidden {
          fields.append("\"hidden\":true")
        }
        if let liveRegionToken = node.liveRegionToken {
          fields.append("\"liveRegion\":\(jsonString(liveRegionToken))")
        }
        if let cursorAnchor = node.cursorAnchor {
          fields.append("\"cursorAnchor\":\(encodePoint(cursorAnchor))")
        }
        if let properties = node.properties {
          fields.append("\"properties\":\(encodeAccessibilityProperties(properties))")
        }
        if let target = node.actionTarget, let control = node.control {
          fields.append("\"actionTarget\":\(jsonString(target))")
          fields.append(
            "\"actions\":[\(control.actions.map { jsonString($0.rawValue) }.joined(separator: ","))]"
          )
          fields.append("\"isEnabled\":\(node.isEnabled ? "true" : "false")")
          if control.opensLink { fields.append("\"opensLink\":true") }
          if !control.customActions.isEmpty {
            fields.append(
              "\"customActions\":[\(control.customActions.map(jsonString).joined(separator: ","))]")
          }
          if let selection = control.selection {
            let options = selection.options.map { option in
              let rect =
                node.selectionOptionRects[option.id].map { ",\"rect\":\(encodeRect($0))" } ?? ""
              return "{\"id\":\(jsonString(option.id)),\"label\":\(jsonString(option.label)),"
                + "\"isEnabled\":\(option.isEnabled ? "true" : "false")\(rect)}"
            }.joined(separator: ",")
            fields.append(
              "\"selection\":{\"pattern\":\(jsonString(selection.pattern.rawValue)),"
                + "\"options\":[\(options)]}")
          }
          if let selection = node.textSelection, node.roleToken != "secureField" {
            fields.append("\"textSelection\":[\(selection[0]),\(selection[1])]")
          }
          if let value = control.value, node.roleToken != "secureField" {
            let kind: String
            let encoded: String?
            switch value {
            case .boolean(let flag):
              kind = "boolean"
              encoded = flag ? "true" : "false"
            case .number(let number):
              kind = "number"
              encoded = number.isFinite ? String(number) : nil
            case .text(let text):
              kind = "text"
              encoded = jsonString(text)
            }
            if let encoded {
              fields.append("\"value\":{\"type\":\(jsonString(kind)),\"value\":\(encoded)}")
            }
          }
          for (key, value) in [
            ("valueMin", control.minimum), ("valueMax", control.maximum),
            ("valueStep", control.step),
          ] {
            if let value, value.isFinite { fields.append("\(jsonString(key)):\(value)") }
          }
        } else if !node.isEnabled {
          // The enabled state comes from the environment, not the control, so
          // a disabled non-control node (a group or heading under `.disabled`)
          // must still say so; hosts read an absent key as enabled.
          fields.append("\"isEnabled\":false")
        }
        return "{" + fields.joined(separator: ",") + "}"
      })
  }

  /// Encodes per-region scroll extents for scroll-chaining: the viewport rect,
  /// the current clamped offset, and the total content size. The browser host
  /// recomputes the per-direction scroll headroom from these (mirroring the
  /// `min(max(0, offset), max(0, content - viewport))` clamp) to decide whether
  /// to capture the wheel or let it chain to the page. See
  /// `docs/proposals/EMBEDDED_WEB_SCROLL_CHAINING.md` in the coordination root.
  private static func encodeScrollRegions(
    _ regions: [HostWireFrameModel.WireScrollRegion]
  ) throws -> [String] {
    try HostWireBudget.collect(
      regions.lazy.map { region in
        "{"
          + "\"id\":\(jsonString(region.idPath)),"
          + "\"rect\":\(encodeRect(region.viewportRect)),"
          + "\"offset\":\(encodePoint(region.contentOffset)),"
          + "\"content\":[\(region.contentSize.width),\(region.contentSize.height)]"
          + "}"
      })
  }

  private static func encodeAccessibilityAnnouncements(
    _ announcements: [HostWireFrameModel.WireAnnouncement]
  ) throws -> [String] {
    try HostWireBudget.collect(
      announcements.lazy.map { announcement in
        "{"
          + "\"message\":\(jsonString(announcement.message)),"
          + "\"politeness\":\(jsonString(announcement.politenessToken))"
          + "}"
      })
  }

  // Widened from `private` to `package` so `HostWireImageEncoder.swift` can
  // encode image attachment rects.
  package static func encodeRect(
    _ rect: CellRect
  ) -> String {
    "[\(rect.origin.x),\(rect.origin.y),\(rect.size.width),\(rect.size.height)]"
  }

  private static func encodePoint(
    _ point: CellPoint
  ) -> String {
    "[\(point.x),\(point.y)]"
  }

  // Widened from `private` to `package` so `HostWireImageEncoder.swift` can
  // JSON-escape image IDs and base64 payloads.
  package static func jsonString(
    _ text: String
  ) -> String {
    JSONStringEncoding.quoted(text)
  }
}
