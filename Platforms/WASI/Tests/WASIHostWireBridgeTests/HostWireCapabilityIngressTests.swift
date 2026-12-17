import Foundation
import SwiftTUI
import SwiftTUIRuntime
import Testing

@testable import SwiftTUIWASIHostWireBridge

/// The `caps:` declaration ingress at the shared input parser, pinned
/// against the canonical cross-repo record fixture the WebSocket client
/// emits. Unknown-command tolerance is asserted alongside because it is the
/// load-bearing half of the pairing contract: a new bundle's `caps:` record
/// against an old server must drop silently, never fail the session.
@Suite
struct HostWireCapabilityIngressTests {
  @Test("resync request parser accepts keyframe and image scopes")
  func resyncRequestParserAcceptsKnownScopes() {
    #expect(
      HostWireResyncRequest.fromRequestJSON(#"{"scope":"keyframe"}"#)
        == HostWireResyncRequest(scope: .keyframe)
    )
    #expect(
      HostWireResyncRequest.fromRequestJSON(#"{"scope":"images","ids":["first","second"]}"#)
        == HostWireResyncRequest(scope: .images(["first", "second"]))
    )
    #expect(
      HostWireResyncRequest.fromRequestJSON(#"{"scope":"images"}"#)
        == HostWireResyncRequest(scope: .images([]))
    )
    #expect(
      HostWireResyncRequest.fromRequestJSON(#"{"scope":"images","ids":[]}"#)
        == HostWireResyncRequest(scope: .images([]))
    )
    #expect(
      HostWireResyncRequest.fromRequestJSON(
        #"{"scope":"images","ids":["\u0061","\uD83D\uDE00"]}"#
      ) == HostWireResyncRequest(scope: .images(["a", "😀"]))
    )
  }

  @Test("resync request parser rejects malformed and unknown scopes")
  func resyncRequestParserRejectsMalformedRequests() {
    #expect(HostWireResyncRequest.fromRequestJSON(#"{"scope":"future"}"#) == nil)
    #expect(HostWireResyncRequest.fromRequestJSON(#"{"scope":"images","ids":[1]}"#) == nil)
    #expect(HostWireResyncRequest.fromRequestJSON(#"{"scope":"keyframe""#) == nil)
    #expect(HostWireResyncRequest.fromRequestJSON(#"{"scope":"images","x":[}}"#) == nil)
    #expect(HostWireResyncRequest.fromRequestJSON(#"{"scope":"images","x":{]}"#) == nil)
    #expect(HostWireResyncRequest.fromRequestJSON(#"{"scope":"images","x":[garbage]}"#) == nil)
    #expect(HostWireResyncRequest.fromRequestJSON(#"{"scope":"images","x":[1,,2]}"#) == nil)
    #expect(HostWireResyncRequest.fromRequestJSON(#"{"scope":"images","x":{"a" 1}}"#) == nil)
    #expect(
      HostWireResyncRequest.fromRequestJSON(
        "{\"scope\":\"images\",\"ids\":[\"raw\ncontrol\"]}"
      ) == nil
    )
  }

  @Test("resync request parser rejects excessive unknown-value nesting")
  func resyncRequestParserRejectsExcessiveNesting() {
    let nestedValue =
      String(repeating: "[", count: 129)
      + "null"
      + String(repeating: "]", count: 129)
    let request = #"{"scope":"images","future":"# + nestedValue + "}"

    #expect(HostWireResyncRequest.fromRequestJSON(request) == nil)
  }

  @Test("shared input parser emits resync control messages")
  func sharedInputParserEmitsResyncControlMessages() {
    var parser = HostWireInputParser()
    let parsed = parser.feed(
      Array(
        ("\u{001E}resync:{\"scope\":\"keyframe\"}\n"
          + "\u{001E}resync:{\"scope\":\"images\",\"ids\":[\"image-a\"]}\n").utf8
      )
    )

    #expect(parsed.events.isEmpty)
    #expect(
      parsed.controlMessages == [
        .resync(.init(scope: .keyframe)),
        .resync(.init(scope: .images(["image-a"]))),
      ]
    )
  }

  @Test("resync requests invalidate only their requested encoder state")
  func resyncRequestsMutateEncodingState() {
    var state = HostWireEncodingState(
      deltaEnabled: true,
      knownImageIDs: ["first", "second"],
      hasBaseline: true,
      baselineSize: .init(width: 2, height: 1),
      epochID: 7
    )

    state.requestResync(.init(scope: .images(["first"])))
    #expect(state.hasBaseline)
    #expect(state.knownImageIDs == ["second"])
    #expect(state.epochID == 7)

    let beforeMalformedImageIDs = state.knownImageIDs
    let beforeMalformedBaseline = state.hasBaseline
    let beforeMalformedGeneration = state.recordsEncoded
    if let malformed = HostWireResyncRequest.fromRequestJSON(
      #"{"scope":"images","x":[}}"#
    ) {
      state.requestResync(malformed)
    }
    #expect(state.knownImageIDs == beforeMalformedImageIDs)
    #expect(state.hasBaseline == beforeMalformedBaseline)
    #expect(state.recordsEncoded == beforeMalformedGeneration)

    state.requestResync(.init(scope: .images([])))
    #expect(state.knownImageIDs.isEmpty)

    state.requestResync(.init(scope: .keyframe))
    #expect(!state.hasBaseline)
    #expect(state.baselineSize == .init(width: 2, height: 1))
    #expect(state.epochID == 7)
  }

  @Test("the canonical caps record fixture parses to a capabilities message")
  func canonicalCapsFixtureParses() throws {
    // `Fixtures/Transport/web-caps-record.txt` is the cross-repo canonical
    // record: swift-tui-web's client encoder pins its emitted bytes against
    // its mirrored copy, and the coordination root's transport_fixture_sync
    // gate keeps the copies in lockstep — so this parse is the Swift half
    // of the round trip.
    let url = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .deletingLastPathComponent()
      .appendingPathComponent("Fixtures")
      .appendingPathComponent("Transport")
      .appendingPathComponent("web-caps-record.txt")
    let fixture = try String(contentsOf: url, encoding: .utf8)
      .replacingOccurrences(of: "\\u001E", with: "\u{001E}")

    var parser = HostWireInputParser()
    let parsed = parser.feed(Array(fixture.utf8))

    #expect(parsed.events.isEmpty)
    #expect(
      parsed.controlMessages == [
        .capabilities(
          HostWireCapabilities(
            acceptsDeltaFrames: true, styleAppend: true, geometryRevisions: true,
            sharedViewport: true, relativeAccessibilityPaths: true, editingInputV2: true)
        )
      ]
    )
  }

  @Test("a malformed caps record is dropped and the session keeps defaults")
  func malformedCapsRecordIsDropped() {
    var parser = HostWireInputParser()
    let parsed = parser.feed(Array("\u{001E}caps:{not json}\n".utf8))

    #expect(parsed.events.isEmpty)
    #expect(parsed.controlMessages.isEmpty)
  }

  @Test("unknown control records are dropped silently")
  func unknownControlRecordsAreDropped() {
    // Load-bearing for forward compatibility: deployed servers must keep
    // tolerating record types they have never heard of, or a newer bundle
    // could never safely declare anything.
    var parser = HostWireInputParser()
    let parsed = parser.feed(
      Array("\u{001E}futureRecord:{\"x\":1}\n\u{001E}key:return:0\n".utf8)
    )

    #expect(parsed.controlMessages.isEmpty)
    #expect(parsed.events == [.key(.init(.return))])
  }

  @Test("the WASI transport carries the capabilities it was constructed with")
  func transportCarriesThreadedCapabilities() {
    // This assertion used to be titled "stores threaded capabilities without
    // reading them" — it certified the defect, because not reading them is
    // exactly how a separately-resolved delta flag contradicted the
    // declaration. What the transport *does* with them is now pinned
    // end-to-end by `HostWireTransportTests`, against emitted bytes.
    let declared = HostWireCapabilities(acceptsDeltaFrames: true)
    let transport = HostWireTransport(
      surfaceSize: .init(width: 2, height: 1),
      renderStyle: .init(appearance: .fallback),
      wireCapabilities: declared
    )
    #expect(transport.wireCapabilities == declared)

    let undeclared = HostWireTransport(
      surfaceSize: .init(width: 2, height: 1),
      renderStyle: .init(appearance: .fallback)
    )
    #expect(undeclared.wireCapabilities == HostWireCapabilities())
  }
}

extension HostWireCapabilityIngressTests {
  private static let editingAddress = #""sequence":"1","target":"editor#2","generation":"9""#
  private static let editingKeys = [
    #"key2:{\#(editingAddress),"key":"arrowRight","modifiers":9,"phase":"press"}"#,
    #"key2:{\#(editingAddress),"key":"character","character":"ф","alternate":"a","modifiers":8,"phase":"repeat","capsLock":true}"#,
    #"textEdit2:{\#(editingAddress),"revision":"4","start":1,"end":3,"replacement":"\ud83d\ude00","anchor":3,"head":3,"phase":"commit"}"#,
    #"textEdit2:{\#(editingAddress),"revision":"4","command":"undo"}"#,
    #"clipboardResult2:{\#(editingAddress),"requestID":"7","outcome":"text","text":"a\nb\u001ec"}"#,
    #"clipboardResult2:{\#(editingAddress),"requestID":"18446744073709551615","outcome":"denied"}"#,
    "mouse2:5:6:10:2:1:down:1.5:2.25:primary:0:0:9",
  ]

  private static func editingWire(_ text: String) -> [UInt8] { Array("\u{1e}\(text)\n".utf8) }

  @Test(
    "each v2 record survives every byte boundary and requires a positive declaration",
    arguments: editingKeys)
  func editingFraming(_ record: String) throws {
    let bytes = Self.editingWire(record)
    var legacy = HostWireInputParser()
    #expect(legacy.feedRecords(bytes).isEmpty)
    let caps = HostWireCapabilities(editingInputV2: true, editingConvention: .apple)
    var baseline = HostWireInputParser(session: 7, fixedCapabilities: caps)
    let expected = baseline.feedRecords(bytes)
    try #require(expected.count == 1)
    for offset in 0...bytes.count {
      var parser = HostWireInputParser(session: 7, fixedCapabilities: caps)
      let first = parser.feedRecords(Array(bytes.prefix(offset)))
      let last = parser.feedRecords(Array(bytes.dropFirst(offset)))
      #expect(first + last == expected)
      #expect(parser.bufferedCommandBytes.isEmpty && parser.drops.reasons.isEmpty)
    }
  }

  @Test("a capability is scoped to the socket and the first valid declaration wins")
  func editingConventionAndLease() throws {
    let declare = Self.editingWire(#"caps:{"editingInputV2":true,"editingConvention":"apple"}"#)
    let override = Self.editingWire(#"caps:{"editingInputV2":false,"editingConvention":"desktop"}"#)
    var parser = HostWireInputParser(session: 7)
    let records = parser.feedRecords(
      declare + override + Self.editingKeys.flatMap(Self.editingWire))
    try #require(records.count == 9)
    guard case .editing(let right) = records[2],
      case .key(let key) = right.operation, case .editing(let alternate) = records[3],
      case .key(let repeatKey) = alternate.operation, case .editing(let commit) = records[4],
      case .editing(let command) = records[5], case .editing(let result) = records[6],
      case .editing(let denied) = records[7], case .input(.mouse(let mouse)) = records[8]
    else {
      Issue.record("Lost a typed browser record")
      return
    }

    #expect(key == KeyPress(.arrowRight, modifiers: [.shift, .command]))
    #expect(key.metadata.convention == .apple && key.metadata.transport == .browser)
    #expect(right.sequence == 1 && right.generation == 9 && right.target == "editor#2")
    #expect(repeatKey == KeyPress(.character("ф"), modifiers: .command))
    #expect(repeatKey.metadata.isRepeat && repeatKey.metadata.capsLock)
    #expect(repeatKey.metadata.baseKey == .character("a"))
    #expect(
      commit.operation
        == .edit(
          .init(
            revision: 4, range: 1..<3, replacement: "😀", anchor: 3, head: 3, phase: .commit)))
    #expect(command.operation == .command(.undo, revision: 4))
    #expect(result.operation == .clipboard(id: 7, outcome: .text("a\nb\u{1e}c")))
    #expect(denied.operation == .clipboard(id: UInt64.max, outcome: .denied))
    #expect(mouse.hostGeometryStamp == .init(session: 7, revision: 5, viewportRevision: 6))
    #expect(mouse.modifiers == [.shift, .command])
    #expect(mouse.pointerID == 10 && mouse.clickCount == 2 && mouse.isTouch)

    var successor = HostWireInputParser(session: 8)
    #expect(successor.feedRecords(Self.editingWire(Self.editingKeys[0])).isEmpty)
    var wasi = HostWireInputParser(fixedCapabilities: .init())
    #expect(wasi.feedRecords(declare + Self.editingWire(Self.editingKeys[0])).count == 1)
  }

  @Test("a bad edit is refused as a unit, and the following record still arrives")
  func invalidEditingRecords() {
    let address = Self.editingAddress
    for invalid in [
      #"key2:{\#(address),"key":"character","character":"a","phase":"press","modifiers":64}"#,
      #"key2:{\#(address),"key":"character","character":"ab","phase":"press","modifiers":8}"#,
      #"key2:{\#(address),"key":"character","character":"\ud800","phase":"press","modifiers":8}"#,
      #"key2:{\#(address),"key":"character","character":"\u0003","phase":"press","modifiers":0}"#,
      #"key2:{\#(address),"key":"return","phase":"release","modifiers":0}"#,
      #"key2:{\#(address),"key":"return","phase":"press","modifiers":0,"modifiers":8}"#,
      #"key2:{\#(address),"key":"return","phase":"press","modifiers":0.0}"#,
      #"key2:{\#(address),"key":"return","phase":"press","modifiers":-1}"#,
      #"key2:{\#(address),"key":"return","phase":"press","modifiers":00}"#,
      #"key2:{\#(address),"key":"f25","phase":"press","modifiers":0}"#,
      #"key2:{\#(address),"key":"end","phase":"press","modifiers":8,"character":"x"}"#,
      #"key2:{\#(address),"key":"end","phase":"press","modifiers":8}[]"#,
      #"key2:{\#(address),"key":"end","phase":"press","modifiers":8,"unknown":null}"#,
      #"textEdit2:{\#(address),"revision":"0","start":9,"end":8,"replacement":"a","anchor":3,"head":1,"phase":"commit"}"#,
      #"textEdit2:{\#(address),"revision":"0","start":0,"end":0,"replacement":"a","anchor":3,"head":1,"phase":"selection"}"#,
      #"textEdit2:{\#(address),"revision":"0","start":0,"end":0,"replacement":"a","anchor":3,"head":2147483648,"phase":"commit"}"#,
      #"textEdit2:{\#(address),"revision":"01","command":"undo"}"#,
      #"textEdit2:{\#(address),"revision":"2","command":"undo","head":3}"#,
      #"clipboardResult2:{\#(address),"requestID":"18446744073709551616","outcome":"denied"}"#,
      #"clipboardResult2:{\#(address),"requestID":"1","outcome":"sent"}"#,
      #"clipboardResult2:{\#(address),"requestID":"2","outcome":"confirmed","text":"x"}"#,
      "mouse2:5:6:1:2:1:down:1:2:primary:0:0:64",
      "mouse2:5:6:1:256:1:down:1:2:primary:0:0:5",
      "mouse2:5:6:1:1:2:down:1:2:primary:0:0:5",
      "mouse:down:1:2:primary:0:0:9", "key:character:a:8",
    ] {
      var parser = HostWireInputParser(fixedCapabilities: .init(editingInputV2: true))
      let records = parser.feedRecords(Self.editingWire(invalid) + Self.editingWire("key:tab:0"))
      #expect(records == [.input(.key(.init(.tab)))], "\(invalid)")
      #expect(parser.drops.reasons.count == 1)
    }
  }

  @Test("drop coordinates must appear as a bounded pair on a range-free paste")
  func editingDrop() throws {
    func parse(_ coordinates: String, phase: String = "paste", end: Int = 0)
      -> [HostWireInputRecord]
    {
      var parser = HostWireInputParser(fixedCapabilities: .init(editingInputV2: true))
      let record =
        #"textEdit2:{\#(Self.editingAddress),"revision":"4","start":0,"end":\#(end),"replacement":"a","anchor":0,"head":0,"phase":"\#(phase)",\#(coordinates)}"#
      return parser.feedRecords(Self.editingWire(record))
    }
    let coordinates = #""dropX":9,"dropY":8"#
    guard case .editing(let input) = parse(coordinates).first,
      case .edit(let edit) = input.operation
    else {
      Issue.record("missing literal paste")
      return
    }
    #expect(edit.dropLocation == .init(x: 9, y: 8))
    #expect(parse(coordinates, phase: "insert").isEmpty)
    #expect(parse(coordinates, end: 1).isEmpty)
    #expect(parse(#""dropX":9"#).isEmpty)
    #expect(parse(#""dropY":8"#).isEmpty)
    #expect(parse(#""dropX":-1,"dropY":8"#).isEmpty)
    #expect(parse(#""dropX":0,"dropY":1024"#).isEmpty)
  }

  @Test("versioned editing limits apply to decoded UTF-8 and diagnostics reveal no contents")
  func editingPayloadLimits() {
    let address = Self.editingAddress
    let secret = String(repeating: "😀", count: HostContract.editingTextBytes / 4)
    var parser = HostWireInputParser(fixedCapabilities: .init(editingInputV2: true))
    func bytes(_ more: String) -> [UInt8] {
      Self.editingWire(
        #"clipboardResult2:{\#(address),"requestID":"2","outcome":"text","text":"\#(secret)\#(more)"}"#
      )
    }
    #expect(parser.feedRecords(bytes("")).count == 1)
    #expect(parser.feedRecords(bytes("x")).isEmpty)
    let mailbox = RuntimeIssueMailbox.Contents()
    parser.reportDrops(to: mailbox)
    #expect(mailbox.drain().first?.detail?.hasPrefix("clipboardResult2, ") == true)
  }
}
