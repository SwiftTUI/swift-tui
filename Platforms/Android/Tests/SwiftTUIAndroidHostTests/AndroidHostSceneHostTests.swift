// Excluded from Windows builds (Windows plan, Stage 6 item 3): the cross-host
// wire-conformance suite drives the Android and WebHost adapters, whose
// modules build empty on Windows (whole-file-guarded).
#if !os(Windows)

  import Foundation
  import SwiftTUIAndroidHost
  @_spi(Testing) import SwiftTUICore
  @_spi(Host) @_spi(Testing) import SwiftTUIRuntime
  import Testing

  @MainActor
  @Test
  func android_host_scene_host_resizes_surface_and_pointer_capabilities() throws {
    let host = try AndroidHostSceneHost(app: AndroidHostTestApp())

    // Touch is Android's scrolling paradigm, so the declaration is live from
    // construction — not only after the first layout reports cell metrics.
    #expect(host.rasterHost.pointerInputCapabilities.supportsScrollPanning)

    host.resize(
      columns: 120,
      rows: 40,
      cellPixelWidth: 9,
      cellPixelHeight: 18
    )

    #expect(host.surfaceSize == CellSize(width: 120, height: 40))
    #expect(host.cellPixelSize == PixelSize(width: 9, height: 18))
    #expect(host.rasterHost.surfaceSize == CellSize(width: 120, height: 40))
    #expect(host.rasterHost.cellPixelSize == PixelSize(width: 9, height: 18))
    #expect(host.rasterHost.pointerInputCapabilities.supportsSubCellLocation)
    #expect(host.rasterHost.pointerInputCapabilities.supportsHover)
    #expect(host.rasterHost.pointerInputCapabilities.supportsPreciseScroll)
    #expect(host.rasterHost.pointerInputCapabilities.supportsScrollPanning)

    for (columns, rows) in [(1025, 1), (257, 256), (Int.max, Int.max)] {
      host.resize(columns: columns, rows: rows, cellPixelWidth: 9, cellPixelHeight: 18)
      #expect(host.surfaceSize == CellSize(width: 120, height: 40))
    }
    for metric in [Double.nan, .infinity, Double(Int.max)] {
      host.resize(columns: 1, rows: 1, cellPixelWidth: metric, cellPixelHeight: 18)
      #expect(host.surfaceSize == CellSize(width: 120, height: 40))
      #expect(host.cellPixelSize == PixelSize(width: 9, height: 18))
    }
  }

  @MainActor
  @Test("a size, a declaration or a resync that the host cannot use is reported")
  func android_host_reports_calls_that_it_cannot_use() throws {
    let host = try AndroidHostSceneHost(app: AndroidHostTestApp())
    let mailbox = RuntimeIssueMailbox.Contents()
    RuntimeIssueMailbox.$substitute.withValue(mailbox) {
      for columns in [1025, 2000] {
        host.resize(columns: columns, rows: 1, cellPixelWidth: 9, cellPixelHeight: 18)
      }
      #expect(!host.declareCapabilities(json: "{"))
      #expect(!host.requestResync(json: "[]"))
    }
    let issues = mailbox.drain()
    #expect(issues.allSatisfy { $0.typedCode == .Input.unreadableHostRecord })
    #expect(
      issues.map(\.reason)
        == [.rejectedSize, .malformedCapabilities, .malformedResync].map {
          (reason: HostRecordDropReason) in RuntimeIssue.Reason(reason)
        })
    #expect(issues.first?.detail == "1025 by 1, cells of 9.0 by 18.0")
    #expect(mailbox.takeRepeats().map(\.repeatCount) == [1])
  }

  @MainActor
  @Test
  func android_host_capability_declaration_is_pre_start_only() throws {
    let host = try AndroidHostSceneHost(app: AndroidHostTestApp())

    #expect(host.wireCapabilities == HostWireCapabilities())
    #expect(!host.declareCapabilities(json: "not json"))
    #expect(host.wireCapabilities == HostWireCapabilities())

    #expect(
      host.declareCapabilities(
        json: "{\"acceptsDeltaFrames\":true}"
      )
    )
    #expect(host.wireCapabilities == HostWireCapabilities(acceptsDeltaFrames: true))

    // Capability-gated emission must never change shape mid-session: once the
    // scene starts, further declarations are rejected and the accepted one
    // stays. This is the Android ingress lifecycle — pre-start only — and it
    // is deliberately narrower than the WebSocket transport's, which accepts a
    // declaration at any time and treats each arrival as a connection epoch.
    host.start()
    defer { host.stop() }
    #expect(!host.declareCapabilities(json: "{\"acceptsDeltaFrames\":false}"))
    #expect(host.wireCapabilities == HostWireCapabilities(acceptsDeltaFrames: true))
  }

  @MainActor
  @Test
  func android_host_abi_declare_capabilities_round_trips() throws {
    let host = try AndroidHostSceneHost(app: AndroidHostTestApp())
    let handle = AndroidHostHandleRegistry.register(host)
    defer {
      swift_tui_android_destroy(handle)
    }

    let declaration = Array("{\"acceptsDeltaFrames\":true}".utf8)
    let accepted = declaration.withUnsafeBufferPointer { buffer in
      unsafe swift_tui_android_declare_capabilities(
        handle, buffer.baseAddress, Int32(buffer.count))
    }

    #expect(accepted == 1)
    #expect(host.wireCapabilities == HostWireCapabilities(acceptsDeltaFrames: true))
    declaration.withUnsafeBufferPointer { buffer in
      // Refusal must happen before dereferencing the advertised oversized span.
      #expect(unsafe swift_tui_android_declare_capabilities(handle, buffer.baseAddress, .max) == 0)
      #expect(unsafe swift_tui_android_request_resync(handle, buffer.baseAddress, .max) == 0)
      unsafe swift_tui_android_send_input(handle, buffer.baseAddress, .max)
    }
  }

  @MainActor
  @Test
  func android_host_abi_resync_invalidates_same_frame_encoding_scratch() async throws {
    let host = try AndroidHostSceneHost(app: AndroidHostTestApp())
    let handle = AndroidHostHandleRegistry.register(host)
    defer {
      swift_tui_android_destroy(handle)
    }
    #expect(host.declareCapabilities(json: "{\"acceptsDeltaFrames\":true}"))

    _ = try host.rasterHost.present(
      SemanticFrame(
        sequence: 7,
        raster: RasterSurface(size: .init(width: 2, height: 1), lines: ["OK"]),
        semantics: .init(),
        focusedIdentity: nil
      )
    )
    await Task.yield()

    func copyRecord() throws -> [String: Any] {
      let required = swift_tui_android_copy_latest_frame(handle, nil, 0)
      #expect(required > 0)
      var bytes = [UInt8](repeating: 0, count: Int(required))
      let copied = bytes.withUnsafeMutableBufferPointer { buffer in
        unsafe swift_tui_android_copy_latest_frame(handle, buffer.baseAddress, required)
      }
      #expect(copied == required)
      return try decodedHostWireRecord(bytes)
    }

    let first = try copyRecord()
    #expect(first["gen"] as? Int == 1)
    #expect(host.consumedFrameEncodeCount == 1)

    let malformed = Array(#"{"scope":"future"}"#.utf8)
    let rejected = malformed.withUnsafeBufferPointer { buffer in
      unsafe swift_tui_android_request_resync(
        handle, buffer.baseAddress, Int32(buffer.count))
    }
    #expect(rejected == 0)
    #expect(host.consumedFrameEncodeCount == 1)

    let request = Array(#"{"scope":"keyframe"}"#.utf8)
    let accepted = request.withUnsafeBufferPointer { buffer in
      unsafe swift_tui_android_request_resync(
        handle, buffer.baseAddress, Int32(buffer.count))
    }
    #expect(accepted == 1)
    #expect(swift_tui_android_request_resync(0, nil, 0) == 0)

    let repaired = try copyRecord()
    #expect(repaired["encoding"] == nil)
    #expect(repaired["epoch"] as? Int == first["epoch"] as? Int)
    #expect(repaired["gen"] as? Int == 2)
    #expect(host.consumedFrameEncodeCount == 2)
  }

  @MainActor
  @Test
  func android_host_encodes_frames_only_at_consumption() async throws {
    let host = try AndroidHostSceneHost(app: AndroidHostTestApp())
    let handle = AndroidHostHandleRegistry.register(host)
    defer {
      swift_tui_android_destroy(handle)
    }

    swift_tui_android_start(handle)
    _ = await host.rasterHost.waitForFrame { frame in
      rasterText(in: frame).contains("Android")
    }
    await Task.yield()

    // Encode-at-copy: a committed-but-unconsumed frame is never serialized —
    // the poll model deliberately skips frames, and skipped frames must not
    // pay encoding (convergence proposal 2026-07-22-002, Stage C0).
    #expect(host.consumedFrameEncodeCount == 0)
    #expect(host.latestFrameBytes == nil)

    // The two-phase ABI handshake (size query, then copy) encodes exactly
    // once for the consumed frame.
    let required = swift_tui_android_copy_latest_frame(handle, nil, 0)
    #expect(required > 0)
    #expect(host.consumedFrameEncodeCount == 1)

    var bytes = [UInt8](repeating: 0, count: Int(required))
    let copied = bytes.withUnsafeMutableBufferPointer { buffer in
      unsafe swift_tui_android_copy_latest_frame(handle, buffer.baseAddress, required)
    }
    #expect(copied == required)
    #expect(host.consumedFrameEncodeCount == 1)

    let record = try decodedHostWireRecord(bytes)
    #expect(rowText(in: record).joined(separator: "\n").contains("Android"))

    swift_tui_android_stop(handle)
  }

  @MainActor
  @Test
  func android_host_declared_host_wire_emits_converged_records() async throws {
    let host = try AndroidHostSceneHost(app: AndroidHostTestApp())
    let handle = AndroidHostHandleRegistry.register(host)
    defer {
      swift_tui_android_destroy(handle)
    }

    // Every Android host receives converged host wire frames since the
    // legacy keyed-JSON wire retired (convergence proposal 2026-07-22-002
    // Stage C4). A declaration that accepts no delta records therefore still
    // gets host wire bytes — full ones.
    #expect(host.declareCapabilities(json: "{\"acceptsDeltaFrames\":false}"))

    _ = try host.rasterHost.present(
      SemanticFrame(
        sequence: 7,
        raster: RasterSurface(size: CellSize(width: 2, height: 1), lines: ["OK"]),
        semantics: SemanticSnapshot(),
        focusedIdentity: nil
      )
    )
    await Task.yield()

    let required = swift_tui_android_copy_latest_frame(handle, nil, 0)
    #expect(required > 0)
    var bytes = [UInt8](repeating: 0, count: Int(required))
    let copied = bytes.withUnsafeMutableBufferPointer { buffer in
      unsafe swift_tui_android_copy_latest_frame(handle, buffer.baseAddress, required)
    }
    #expect(copied == required)

    let record = String(decoding: bytes, as: UTF8.self)
    #expect(record.hasPrefix("\u{001E}surface:"))
    let json = try #require(
      try JSONSerialization.jsonObject(
        with: Data(record.dropFirst("\u{001E}surface:".count).utf8)
      ) as? [String: Any]
    )
    #expect(json["version"] as? Int == 4)
    #expect(json["sequence"] as? Int == 7)
    // The additive terminalStyle key carries the runtime-owned appearance the
    // Compose renderer consumes.
    let terminalStyle = try #require(json["terminalStyle"] as? [String: Any])
    #expect((terminalStyle["backgroundColor"] as? [String: Any])?["hex"] != nil)
    let rows = try #require(json["rows"] as? [[Any]])
    #expect(rows.count == 1)
  }

  @MainActor
  @Test
  func android_host_delta_accumulates_damage_across_skipped_polls() async throws {
    let host = try AndroidHostSceneHost(app: AndroidHostTestApp())
    let handle = AndroidHostHandleRegistry.register(host)
    defer {
      swift_tui_android_destroy(handle)
    }

    #expect(
      host.declareCapabilities(
        json: "{\"acceptsDeltaFrames\":true}"
      )
    )

    func present(
      _ sequence: SemanticFrameSequence,
      lines: [String],
      damageRow: Int?
    ) throws {
      _ = try host.rasterHost.present(
        SemanticFrame(
          sequence: sequence,
          raster: RasterSurface(size: CellSize(width: 2, height: 2), lines: lines),
          semantics: SemanticSnapshot(),
          focusedIdentity: nil,
          rasterDamage: damageRow.map { row in
            HostDamage(
              textRows: [HostDamage.TextRow(row: row, columnRanges: [0..<2])]
            )
          }
        )
      )
    }

    func copyRecord() throws -> [String: Any] {
      let required = swift_tui_android_copy_latest_frame(handle, nil, 0)
      #expect(required > 0)
      var bytes = [UInt8](repeating: 0, count: Int(required))
      let copied = bytes.withUnsafeMutableBufferPointer { buffer in
        unsafe swift_tui_android_copy_latest_frame(handle, buffer.baseAddress, required)
      }
      #expect(copied == required)
      let record = String(decoding: bytes, as: UTF8.self)
      return try #require(
        try JSONSerialization.jsonObject(
          with: Data(record.dropFirst("\u{001E}surface:".count).utf8)
        ) as? [String: Any]
      )
    }

    // Keyframe: first consumed frame after the declaration.
    try present(1, lines: ["ab", "cd"], damageRow: nil)
    await Task.yield()
    let keyframe = try copyRecord()
    #expect(keyframe["version"] as? Int == 4)
    #expect(keyframe["encoding"] == nil)

    // Two commits land between polls; the consumed record's delta must cover
    // BOTH damaged rows — the accumulated, consumption-relative diff that
    // keeps delta sound under the skipping poll (Stage C3).
    try present(2, lines: ["xb", "cd"], damageRow: 0)
    try present(3, lines: ["xb", "cy"], damageRow: 1)
    await Task.yield()
    let delta = try copyRecord()
    #expect(delta["version"] as? Int == 4)
    #expect(delta["encoding"] as? String == "delta")
    let deltaRows = try #require(delta["deltaRows"] as? [[Any]])
    #expect(deltaRows.compactMap { $0.first as? Int }.sorted() == [0, 1])
  }

  @MainActor
  @Test("[characterization D15] unpolled Android damage stays normalized across commits")
  func android_host_unpolled_damage_stays_normalized_across_commits() async throws {
    let host = try AndroidHostSceneHost(app: AndroidHostTestApp())
    let handle = AndroidHostHandleRegistry.register(host)
    defer {
      swift_tui_android_destroy(handle)
    }

    #expect(
      host.declareCapabilities(
        json: "{\"acceptsDeltaFrames\":true}"
      )
    )

    func present(
      _ sequence: SemanticFrameSequence,
      character: Character,
      damage: HostDamage?
    ) throws {
      _ = try host.rasterHost.present(
        SemanticFrame(
          sequence: sequence,
          raster: RasterSurface(
            size: CellSize(width: 1, height: 1),
            cells: [[RasterCell(character: character)]]
          ),
          semantics: SemanticSnapshot(),
          focusedIdentity: nil,
          rasterDamage: damage
        )
      )
    }

    func copyRecordBytes() throws -> [UInt8] {
      let required = swift_tui_android_copy_latest_frame(handle, nil, 0)
      #expect(required > 0)
      var bytes = [UInt8](repeating: 0, count: Int(required))
      let copied = bytes.withUnsafeMutableBufferPointer { buffer in
        unsafe swift_tui_android_copy_latest_frame(handle, buffer.baseAddress, required)
      }
      #expect(copied == required)
      return bytes
    }

    try present(1, character: "A", damage: nil)
    await Task.yield()
    _ = try copyRecordBytes()

    let unpolledCommitCount = 10_000
    let oneCellDamage = HostDamage(
      textRows: [.init(row: 0, columnRanges: [0..<1])]
    )
    for offset in 0..<unpolledCommitCount {
      try present(
        SemanticFrameSequence(rawValue: UInt64(offset + 2)),
        character: offset.isMultiple(of: 2) ? "B" : "C",
        damage: oneCellDamage
      )
    }
    await Task.yield()

    let bytes = try copyRecordBytes()
    let record = try decodedHostWireRecord(bytes)
    let damage = try #require(record["damage"] as? [String: Any])
    let textRows = try #require(damage["textRows"] as? [[Any]])

    // D15 is refuted at implementation HEAD. Although the host's union spells
    // the operation as array concatenation, HostDamage.init normalizes
    // duplicate rows and merges overlapping column ranges on every commit.
    // The public copy seam therefore observes one grid-bounded row after 10,000
    // unpolled commits, not one retained entry per commit.
    #expect(record["encoding"] as? String == "delta")
    #expect(textRows.count == 1)
    #expect(textRows.first?.first as? Int == 0)
    #expect(textRows.first?.dropFirst().first as? [[Int]] == [[0, 1]])
    print(
      "[wire-epoch-sv][D15] unpolledCommits=\(unpolledCommitCount) "
        + "damageTextRows=\(textRows.count) encodedRecordBytes=\(bytes.count)"
    )
  }

  @MainActor
  @Test
  func android_host_abi_start_publishes_first_frame_bytes() async throws {
    let host = try AndroidHostSceneHost(app: AndroidHostTestApp())
    let handle = AndroidHostHandleRegistry.register(host)
    defer {
      swift_tui_android_destroy(handle)
    }

    swift_tui_android_start(handle)

    let frame = await host.rasterHost.waitForFrame { frame in
      rasterText(in: frame).contains("Android")
    }
    #expect(frame.sequence == 0)

    await Task.yield()
    let required = swift_tui_android_copy_latest_frame(handle, nil, 0)
    #expect(required > 0)

    var bytes = [UInt8](repeating: 0, count: Int(required))
    let copied = bytes.withUnsafeMutableBufferPointer { buffer in
      unsafe swift_tui_android_copy_latest_frame(handle, buffer.baseAddress, required)
    }

    #expect(copied == required)
    let record = try decodedHostWireRecord(bytes)
    #expect(record["sequence"] as? Int == 0)
    #expect(rowText(in: record).joined(separator: "\n").contains("Android"))

    swift_tui_android_stop(handle)
  }

  @MainActor
  @Test
  func android_host_sgr_mouse_tap_activates_tab_view_selection() async throws {
    let host = try AndroidHostSceneHost(app: AndroidHostTabTestApp())
    defer {
      host.stop()
    }

    host.start()
    host.resize(
      columns: 80,
      rows: 24,
      cellPixelWidth: 9,
      cellPixelHeight: 18
    )

    let initial = await host.rasterHost.waitForFrame { frame in
      rasterText(in: frame).contains("LOGO pane")
    }
    let counterRegion = try #require(
      initial.semantics.interactionRegions.first { region in
        region.identity.path.contains("TabItem[1]")
      },
      "expected Counter tab interaction region; semantics:\n\(ArtifactTextPrinter().semanticSnapshot(initial.semantics))"
    )
    let tapCell = CellPoint(
      x: counterRegion.rect.origin.x + max(0, counterRegion.rect.size.width / 2),
      y: counterRegion.rect.origin.y
    )

    host.sendInput(sgrPrimaryTapBytes(at: tapCell))

    _ = await host.rasterHost.waitForFrame { frame in
      frame.sequence > initial.sequence && rasterText(in: frame).contains("COUNTER pane")
    }
  }

  @MainActor
  @Test
  func android_host_handle_registry_copies_latest_frame_bytes() async throws {
    let host = try AndroidHostSceneHost(app: AndroidHostTestApp())
    let handle = AndroidHostHandleRegistry.register(host)
    defer {
      swift_tui_android_destroy(handle)
    }

    _ = try host.rasterHost.present(
      SemanticFrame(
        sequence: 7,
        raster: RasterSurface(size: CellSize(width: 2, height: 1), lines: ["OK"]),
        semantics: SemanticSnapshot(),
        focusedIdentity: nil
      )
    )
    await Task.yield()

    let required = swift_tui_android_copy_latest_frame(handle, nil, 0)
    #expect(required > 0)

    var bytes = [UInt8](repeating: 0, count: Int(required))
    let copied = bytes.withUnsafeMutableBufferPointer { buffer in
      unsafe swift_tui_android_copy_latest_frame(handle, buffer.baseAddress, required)
    }

    #expect(copied == required)
    // The converged host wire record is the only Android wire since the
    // legacy keyed-JSON format retired (Stage C4) — no declaration needed.
    let record = try decodedHostWireRecord(bytes)
    #expect(record["sequence"] as? Int == 7)
    #expect(rowText(in: record) == ["OK"])
  }

  @MainActor
  @Test
  func android_host_surfaces_clipboard_write_and_drains_once() throws {
    let host = try AndroidHostSceneHost(app: AndroidHostTestApp())

    // No copy requested yet.
    #expect((unsafe host.copyPendingClipboardText(to: nil, capacity: 0)) == 0)

    // The running app asks the host to place text on the clipboard.
    _ = try host.rasterHost.writeClipboard("hello clipboard")

    let expected = Array("hello clipboard".utf8)
    let required = unsafe host.copyPendingClipboardText(to: nil, capacity: 0)
    #expect(required == expected.count)

    var bytes = [UInt8](repeating: 0, count: required)
    let copied = bytes.withUnsafeMutableBufferPointer { buffer in
      unsafe host.copyPendingClipboardText(to: buffer.baseAddress, capacity: required)
    }
    #expect(copied == required)
    #expect(bytes == expected)

    // Drained: a second copy delivers nothing until the next write.
    #expect((unsafe host.copyPendingClipboardText(to: nil, capacity: 0)) == 0)
  }

  @MainActor
  @Test
  func android_host_clipboard_size_query_does_not_drain() throws {
    let host = try AndroidHostSceneHost(app: AndroidHostTestApp())
    _ = try host.rasterHost.writeClipboard("keep me")
    let expected = Array("keep me".utf8)

    // An undersized buffer is a size query and must not drain.
    var tooSmall = [UInt8](repeating: 0, count: 1)
    let stillNeeded = tooSmall.withUnsafeMutableBufferPointer { buffer in
      unsafe host.copyPendingClipboardText(to: buffer.baseAddress, capacity: 1)
    }
    #expect(stillNeeded == expected.count)
    #expect((unsafe host.copyPendingClipboardText(to: nil, capacity: 0)) == expected.count)
  }

  @MainActor
  @Test
  func android_host_abi_copies_pending_clipboard_text() throws {
    let host = try AndroidHostSceneHost(app: AndroidHostTestApp())
    let handle = AndroidHostHandleRegistry.register(host)
    defer {
      swift_tui_android_destroy(handle)
    }

    _ = try host.rasterHost.writeClipboard("via abi")
    let expected = Array("via abi".utf8)

    let required = swift_tui_android_copy_clipboard_text(handle, nil, 0)
    #expect(required == Int32(expected.count))

    var bytes = [UInt8](repeating: 0, count: Int(required))
    let copied = bytes.withUnsafeMutableBufferPointer { buffer in
      unsafe swift_tui_android_copy_clipboard_text(handle, buffer.baseAddress, required)
    }
    #expect(copied == required)
    #expect(bytes == expected)
    #expect(swift_tui_android_copy_clipboard_text(handle, nil, 0) == 0)
  }

  // STUI-732: an empty write clears the clipboard. A client that takes
  // clipboard text can tell it from "nothing pending", so the host admits it
  // and lets it replace text that has not been drained yet.
  @MainActor
  @Test
  func android_host_empty_clipboard_write_replaces_pending_text_before_the_drain() throws {
    let host = try AndroidHostSceneHost(app: AndroidHostTestApp())
    #expect((unsafe host.takePendingClipboardText(to: nil, capacity: 0)) == nil)

    #expect(try host.rasterHost.writeClipboard("secret"))
    #expect((unsafe host.takePendingClipboardText(to: nil, capacity: 0)) == 6)
    #expect(try host.rasterHost.writeClipboard(""))

    // The empty write is what is pending now: 0 bytes, not "nothing".
    #expect((unsafe host.takePendingClipboardText(to: nil, capacity: 0)) == 0)
    var bytes = [UInt8](repeating: 0xA5, count: 6)
    let copied = bytes.withUnsafeMutableBufferPointer { buffer in
      unsafe host.takePendingClipboardText(to: buffer.baseAddress, capacity: buffer.count)
    }
    #expect(copied == 0)
    #expect(bytes == [UInt8](repeating: 0xA5, count: 6))

    // Delivered exactly once, and the replaced text never surfaces.
    #expect((unsafe host.takePendingClipboardText(to: nil, capacity: 0)) == nil)
    #expect((unsafe host.copyPendingClipboardText(to: nil, capacity: 0)) == 0)
  }

  @MainActor
  @Test
  func android_host_empty_clipboard_write_alone_is_delivered_once() throws {
    let host = try AndroidHostSceneHost(app: AndroidHostTestApp())
    #expect((unsafe host.takePendingClipboardText(to: nil, capacity: 0)) == nil)

    #expect(try host.rasterHost.writeClipboard(""))
    // A size query reports the empty write without draining it.
    #expect((unsafe host.takePendingClipboardText(to: nil, capacity: 0)) == 0)
    #expect((unsafe host.takePendingClipboardText(to: nil, capacity: 0)) == 0)

    // The 1.0 copy operation cannot report an empty write, so it must not
    // drain one either, even when handed a buffer.
    var legacy: UInt8 = 0xA5
    let legacyCopied = withUnsafeMutablePointer(to: &legacy) { pointer in
      unsafe host.copyPendingClipboardText(to: pointer, capacity: 1)
    }
    #expect(legacyCopied == 0)
    #expect(legacy == 0xA5)
    #expect((unsafe host.takePendingClipboardText(to: nil, capacity: 0)) == 0)

    // An empty text needs no capacity: any non-nil buffer drains it.
    var byte: UInt8 = 0xA5
    let copied = withUnsafeMutablePointer(to: &byte) { pointer in
      unsafe host.takePendingClipboardText(to: pointer, capacity: 0)
    }
    #expect(copied == 0)
    #expect(byte == 0xA5)
    #expect((unsafe host.takePendingClipboardText(to: nil, capacity: 0)) == nil)

    // A later non-empty write still flows through the same slot.
    #expect(try host.rasterHost.writeClipboard("next"))
    #expect((unsafe host.takePendingClipboardText(to: nil, capacity: 0)) == 4)
  }

  // A client limited to the ABI 1.0 size/copy convention reads 0 as "nothing
  // pending" and would never deliver an empty write, so the host must not
  // report success for one.
  @MainActor
  @Test
  func android_host_refuses_an_empty_clipboard_write_until_the_client_takes() throws {
    let host = try AndroidHostSceneHost(app: AndroidHostTestApp())

    #expect(try host.rasterHost.writeClipboard("") == false)
    #expect(try host.rasterHost.writeClipboard("kept"))
    #expect(try host.rasterHost.writeClipboard("") == false)
    #expect((unsafe host.copyPendingClipboardText(to: nil, capacity: 0)) == 4)

    // The first take is the declaration; it leaves the pending text alone.
    #expect((unsafe host.takePendingClipboardText(to: nil, capacity: 0)) == 4)
    #expect(try host.rasterHost.writeClipboard(""))
    #expect((unsafe host.takePendingClipboardText(to: nil, capacity: 0)) == 0)
  }

  @MainActor
  @Test
  func android_host_abi_take_tells_an_empty_write_from_nothing_pending() throws {
    let host = try AndroidHostSceneHost(app: AndroidHostTestApp())
    let handle = AndroidHostHandleRegistry.register(host)
    var destroyed = false
    defer {
      if !destroyed { swift_tui_android_destroy(handle) }
    }

    #expect(swift_tui_android_take_clipboard_text(handle, nil, 0) == -1)
    #expect(swift_tui_android_take_clipboard_text(handle &+ 1_000_000, nil, 0) == -1)

    // Non-empty text keeps the size/copy convention of the 1.0 operation.
    #expect(try host.rasterHost.writeClipboard("héllo\nwörld"))
    let expected = Array("héllo\nwörld".utf8)
    #expect(swift_tui_android_take_clipboard_text(handle, nil, 0) == Int32(expected.count))
    var bytes = [UInt8](repeating: 0xA5, count: expected.count)
    let undersized = bytes.withUnsafeMutableBufferPointer { buffer in
      unsafe swift_tui_android_take_clipboard_text(
        handle, buffer.baseAddress, Int32(expected.count - 1))
    }
    #expect(undersized == Int32(expected.count))
    #expect(bytes == [UInt8](repeating: 0xA5, count: expected.count))
    let copied = bytes.withUnsafeMutableBufferPointer { buffer in
      unsafe swift_tui_android_take_clipboard_text(
        handle, buffer.baseAddress, Int32(buffer.count))
    }
    #expect(copied == Int32(expected.count))
    #expect(bytes == expected)
    #expect(swift_tui_android_take_clipboard_text(handle, nil, 0) == -1)

    // A non-empty write followed by an empty one before the drain delivers the
    // empty value; a negative capacity is a zero capacity.
    #expect(try host.rasterHost.writeClipboard("stale"))
    #expect(try host.rasterHost.writeClipboard(""))
    #expect(swift_tui_android_take_clipboard_text(handle, nil, 0) == 0)
    #expect(swift_tui_android_copy_clipboard_text(handle, nil, 0) == 0)
    var byte: UInt8 = 0xA5
    let drained = withUnsafeMutablePointer(to: &byte) { pointer in
      unsafe swift_tui_android_take_clipboard_text(handle, pointer, -1)
    }
    #expect(drained == 0)
    #expect(byte == 0xA5)
    #expect(swift_tui_android_take_clipboard_text(handle, nil, 0) == -1)

    // A write still pending when the handle is destroyed, and one that arrives
    // afterwards, are unreachable: nothing escapes a disposed host.
    #expect(try host.rasterHost.writeClipboard("pending at destroy"))
    swift_tui_android_destroy(handle)
    destroyed = true
    #expect(swift_tui_android_take_clipboard_text(handle, nil, 0) == -1)
    #expect(swift_tui_android_copy_clipboard_text(handle, nil, 0) == 0)
    #expect(try host.rasterHost.writeClipboard("after destroy"))
    #expect(swift_tui_android_take_clipboard_text(handle, nil, 0) == -1)
    #expect(swift_tui_android_copy_clipboard_text(handle, nil, 0) == 0)
  }

  @MainActor
  @Test
  func android_host_tick_abi_is_safe_and_does_not_disturb_frames() async throws {
    let host = try AndroidHostSceneHost(app: AndroidHostTestApp())
    let handle = AndroidHostHandleRegistry.register(host)
    defer {
      swift_tui_android_destroy(handle)
    }

    // The executor-drive ABIs back the Android main-actor pump (which resumes
    // `.task` loops and animation on a platform with no OS run loop). They must
    // always be safe to call: installing the executor and ticking an unknown
    // handle never crash, and `diag` is non-negative. Off-Android the tick is a
    // no-op; on Android it returns the count of drained main-actor jobs.
    swift_tui_android_install_executor()
    #expect(swift_tui_android_tick(0) == 0)
    #expect(swift_tui_android_diag() >= 0)

    swift_tui_android_start(handle)

    // Interleaving a tick must not disturb normal frame production.
    _ = swift_tui_android_tick(handle)
    let frame = await host.rasterHost.waitForFrame { frame in
      rasterText(in: frame).contains("Android")
    }
    #expect(frame.sequence == 0)
    #expect(swift_tui_android_tick(handle) >= 0)

    swift_tui_android_stop(handle)
  }

  private struct AndroidHostTestApp: App {
    var body: some Scene {
      WindowGroup("Android Test") {
        Text("Android")
      }
    }
  }

  private struct AndroidHostTabTestApp: App {
    var body: some Scene {
      WindowGroup("Android Tabs") {
        AndroidHostTabTestView()
      }
    }
  }

  private struct AndroidHostTabTestView: View {
    @State private var selection = "logo"

    var body: some View {
      TabView(selection: $selection) {
        Tab("Logo", value: "logo") {
          Text("LOGO pane")
        }

        Tab("Counter", value: "counter") {
          Text("COUNTER pane")
        }
      }
      .tabViewStyle(.literalTabs)
    }
  }

  private func sgrPrimaryTapBytes(
    at cell: CellPoint
  ) -> [UInt8] {
    let column = cell.x + 1
    let row = cell.y + 1
    return Array("\u{1B}[<0;\(column);\(row)M\u{1B}[<0;\(column);\(row)m".utf8)
  }

  private func rasterText(
    in frame: SemanticFrame
  ) -> String {
    frame.raster.lines.joined(separator: "\n")
  }

  private func decodedHostWireRecord(
    _ bytes: [UInt8]
  ) throws -> [String: Any] {
    let record = String(decoding: bytes, as: UTF8.self)
    #expect(record.hasPrefix("\u{001E}surface:"))
    return try #require(
      try JSONSerialization.jsonObject(
        with: Data(record.dropFirst("\u{001E}surface:".count).utf8)
      ) as? [String: Any]
    )
  }

  /// Joins a converged record's cell tuples back into per-row text.
  private func rowText(
    in record: [String: Any]
  ) -> [String] {
    guard let rows = record["rows"] as? [[Any]] else {
      return []
    }
    return rows.map { row in
      row.compactMap { cell in
        (cell as? [Any])?[1] as? String
      }.joined()
    }
  }

#endif
