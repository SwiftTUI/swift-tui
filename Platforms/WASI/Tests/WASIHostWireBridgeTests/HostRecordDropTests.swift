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

  static let unreadable = [
    "nonsense",
    "geometry:1:0:24:9:18",
    "resize:80",
    "resize:80:twentyfour",
    "resize:1000000:1000000",
    "resize:80:24:0:18",
    "style:%%%",
    "caps:{",
    "resync:{",
    "key:character:%E6%BC:0",
    "key:tab",
    "mouse:down:1:2:none:0:0:0",
    "mouse:wobbled:1:2:none:0:0:0",
    "mouse:moved:nan:2:none:0:0:0",
    "mouseGeometry:0:moved:1:2:none:0:0:0",
    "mouseViewport:1:0:moved:1:2:none:0:0:0",
    "paste:100%",
    "accessibility:target:explode",
    "accessibility:target:setValue:number:nan",
  ]

  static let unsupported = ["key:MediaPlay:0", "pointer:hovering=1"]

  @Test("a record that the parser drops has no effect", arguments: unreadable + unsupported)
  func dropped(record: String) {
    var parser = HostWireInputParser(session: 7)
    #expect(parser.feedRecords(Self.bytes(record) + Self.bytes("key:tab:0")) == [Self.next])
    #expect(parser.bufferedCommandBytes.isEmpty)
  }

  @Test("a record that is not UTF-8 is dropped")
  func invalidUTF8() {
    var parser = HostWireInputParser()
    #expect(
      parser.feedRecords([0x1E, 0xFF, 0x0A] + Self.bytes("key:tab:0")) == [Self.next])
  }

  @Test("a record that another one interrupts is dropped")
  func interrupted() {
    var parser = HostWireInputParser()
    #expect(
      parser.feedRecords(Array("\u{1E}resize:8".utf8) + Self.bytes("key:tab:0")) == [Self.next])
  }

  @Test("a record over the budget is dropped to its end")
  func oversized() {
    var parser = HostWireInputParser()
    let body = [UInt8](repeating: 0x61, count: HostWireBudget.recordBytes + 1)
    #expect(parser.feedRecords([0x1E] + body + [0x0A] + Self.bytes("key:tab:0")) == [Self.next])
  }

  @Test("a geometry record that lost its race has no effect")
  func staleGeometry() {
    var parser = HostWireInputParser(fixedCapabilities: .init(geometryRevisions: true))
    #expect(parser.feedRecords(Self.bytes("geometry:2:80:24:9:18")).count == 1)
    #expect(parser.feedRecords(Self.bytes("geometry:1:80:24:9:18")).isEmpty)
  }

  @Test("a key record with modifiers that are not a number arrives without modifiers")
  func unreadableModifiers() {
    var parser = HostWireInputParser()
    #expect(parser.feedRecords(Self.bytes("key:tab:shift")) == [Self.next])
  }

  private static func bytes(_ record: String) -> [UInt8] { Array("\u{1E}\(record)\n".utf8) }
}
