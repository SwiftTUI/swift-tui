import Testing

@testable import SwiftTUIRuntime

@Suite struct InjectedInputOwnershipTests {
  @Test func expiredPasteReturnsToKeyboardInput() async {
    let reader = InjectedTerminalInputReader(mouseFlushScheduling: .manual)
    let stream = reader.inputEvents()
    reader.send(Array("\u{1B}[200~text".utf8))
    reader.flushPendingEscapeDisambiguation()
    reader.send(Array("x".utf8))
    reader.finish()
    var events: [InputEvent] = []
    for await event in stream { events.append(event) }
    #expect(events == [.paste(.init(content: "text")), .key(.init(.character("x")))])
  }
}
