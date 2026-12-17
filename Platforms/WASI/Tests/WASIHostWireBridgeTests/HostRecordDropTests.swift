@_spi(Launch) import SwiftTUIRuntime
import Testing

@testable import SwiftTUIWASIHostWireBridge

/// What the host wire's input parser does with a record that it does not apply.
///
/// Each record is followed by a key record, which shows that the parser drops
/// only that record and goes on with the next one.
@Suite
struct HostRecordDropTests {
  static let next = HostWireInputRecord.input(.key(KeyPress(.tab)))

  static let unreadable: [(String, HostRecordDropReason)] = [
    ("nonsense", .unknownRecord),
    ("geometry:1:0:24:9:18", .malformedGeometry),
    ("geometry:1:80:24:9", .malformedGeometry),
    ("geometry:1:80:24:9:18:", .malformedGeometry),
    ("geometry:1:80:24:9:18:0", .malformedGeometry),
    ("geometry:1:80:24:9:18:2", .malformedGeometry),
    ("resize:80", .malformedResize),
    ("resize:80:twentyfour", .malformedResize),
    ("resize:1000000:1000000", .rejectedSize),
    ("resize:80:24:0:18", .malformedResize),
    ("style:%%%", .malformedStyle),
    ("caps:{", .malformedCapabilities),
    ("resync:{", .malformedResync),
    ("key:character:%E6%BC:0", .malformedKey),
    ("key:tab", .malformedKey),
    ("mouse:down:1:2:none:0:0:0", .malformedMouse),
    ("mouse:wobbled:1:2:none:0:0:0", .malformedMouse),
    ("mouse:moved:nan:2:none:0:0:0", .malformedMouse),
    ("mouseGeometry:0:moved:1:2:none:0:0:0", .malformedMouse),
    ("mouseViewport:1:0:moved:1:2:none:0:0:0", .malformedMouse),
    ("pointer", .malformedPointer),
    ("paste:100%", .malformedPaste),
    ("accessibility:target:explode", .malformedAccessibilityAction),
    ("accessibility:target:setValue:number:nan", .malformedAccessibilityAction),
  ]

  static let unsupported = ["key:MediaPlay:0", "pointer:hovering=1"]

  @Test("a record that cannot be read has no effect and a reason", arguments: unreadable)
  func dropped(record: String, reason: HostRecordDropReason) {
    var parser = HostWireInputParser(session: 7)
    #expect(parser.feedRecords(Self.bytes(record) + Self.bytes("key:tab:0")) == [Self.next])
    #expect(parser.bufferedCommandBytes.isEmpty)
    #expect(parser.drops.reasons == [reason])
  }

  @Test("a record of a newer host has no effect and is not an error", arguments: unsupported)
  func ignored(record: String) {
    var parser = HostWireInputParser(session: 7)
    #expect(parser.feedRecords(Self.bytes(record) + Self.bytes("key:tab:0")) == [Self.next])
    #expect(parser.drops.reasons.isEmpty)
  }

  @Test("a record that is not UTF-8 is dropped")
  func invalidUTF8() {
    var parser = HostWireInputParser()
    #expect(
      parser.feedRecords([0x1E, 0xFF, 0x0A] + Self.bytes("key:tab:0")) == [Self.next])
    #expect(parser.drops.reasons == [.invalidUTF8])
  }

  @Test("a record that another one interrupts is dropped")
  func interrupted() {
    var parser = HostWireInputParser()
    #expect(
      parser.feedRecords(Array("\u{1E}resize:8".utf8) + Self.bytes("key:tab:0")) == [Self.next])
    #expect(parser.drops.reasons == [.interruptedRecord])
  }

  @Test("a record over the budget is dropped to its end")
  func oversized() {
    var parser = HostWireInputParser()
    let body = [UInt8](repeating: 0x61, count: HostWireBudget.recordBytes + 1)
    #expect(parser.feedRecords([0x1E] + body + [0x0A] + Self.bytes("key:tab:0")) == [Self.next])
    #expect(parser.drops.reasons == [.oversizedRecord])
  }

  @Test("a geometry record that lost its race has no effect")
  func staleGeometry() {
    var parser = HostWireInputParser(fixedCapabilities: .init(geometryRevisions: true))
    #expect(parser.feedRecords(Self.bytes("geometry:2:80:24:9:18")).count == 1)
    #expect(parser.feedRecords(Self.bytes("geometry:1:80:24:9:18")).isEmpty)
    #expect(parser.drops.reasons.isEmpty)
  }

  @Test("malformed or unsupported modifiers cannot trigger unmodified actions")
  func unreadableModifiers() {
    var parser = HostWireInputParser()
    #expect(parser.feedRecords(Self.bytes("key:tab:shift")).isEmpty)
    for mask in ["8", "15", "-1", "+4", "256", "01", ""] {
      #expect(parser.feedRecords(Self.bytes("key:character:a:" + mask)).isEmpty)
    }
    #expect(parser.drops.reasons == [.malformedModifiers])
  }

  @Test("an issue shows a record of settings, and only the length of a person's text")
  func secrets() {
    let mailbox = RuntimeIssueMailbox.Contents()
    var parser = HostWireInputParser()
    for record in ["resize:80", "paste:secret%", "accessibility:1:field:setValue:text:secret%"] {
      _ = parser.feedRecords(Self.bytes(record))
      _ = parser.feedRecords(Self.bytes(record))
      parser.reportDrops(to: mailbox)
    }
    let issues = mailbox.drain()
    #expect(issues.allSatisfy { $0.typedCode == .Input.unreadableHostRecord })
    #expect(issues.allSatisfy { $0.origin == .host })
    #expect(
      issues.map(\.detail) == ["resize:80", "paste, 13 bytes", "accessibility, 43 bytes"])
    #expect(mailbox.takeRepeats().map(\.repeatCount) == [1, 1, 1])
  }

  @Test("a terminal sequence between two records is reported with the records")
  func terminalInput() {
    let mailbox = RuntimeIssueMailbox.Contents()
    var parser = HostWireInputParser()
    #expect(
      parser.feedRecords(Array("\u{1B}[97;0u".utf8) + Self.bytes("key:tab:0")) == [Self.next])
    parser.reportDrops(to: mailbox)
    #expect(mailbox.pending.map(\.typedCode) == [.Input.unreadableTerminalInput])
  }

  private static func bytes(_ record: String) -> [UInt8] { Array("\u{1E}\(record)\n".utf8) }
}
