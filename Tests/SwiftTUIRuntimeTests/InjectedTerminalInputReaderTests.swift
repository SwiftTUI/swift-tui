import Synchronization
import Testing

@_spi(Launch) @testable import SwiftTUIRuntime

@Suite
struct InjectedTerminalInputReaderTests {
  @Test("cancelled streams retire their escape flush without consuming the parser buffer")
  func cancellationRetiresEscapeFlush() async {
    let reader = InjectedTerminalInputReader(mouseFlushScheduling: .manual)
    let stream = reader.inputEvents()
    reader.send([0x1B])
    let consumer = Task { for await _ in stream {} }
    consumer.cancel()
    await consumer.value
    reader.flushPendingEscapeDisambiguation()
    let replacement = reader.inputEvents()
    reader.send([0x61])
    reader.finish()
    var events: [InputEvent] = []
    for await event in replacement { events.append(event) }
    #expect(events == [.key(KeyPress(.character("a"), modifiers: .alt))])
  }

  @Test("injected Ctrl+^ preserves input in the following chunk")
  func recordSeparatorKeepsInput() async {
    let reader = InjectedTerminalInputReader()
    let stream = reader.inputEvents()
    reader.send([0x1E])
    reader.send(Array("hi".utf8))
    reader.finish()
    var events: [InputEvent] = []
    for await event in stream { events.append(event) }
    #expect(
      events == [
        .key(.init(.character("^"), modifiers: .ctrl)), .key(.character("h")),
        .key(.character("i")),
      ])
  }

  @Test("injected input reader flushes pointer bursts before later key input")
  func injectedReaderFlushesPointerBurstsBeforeLaterKeyInput() async {
    let inputReader = InjectedTerminalInputReader()

    // Create the stream before spawning the consumer: `inputEvents()`
    // installs the continuation synchronously, so `send`/`finish` below can
    // never race the setup drain's yields against `finish()` truncating the
    // stream (KNOWN-TEST-FLAKES entry 14's serialized runs exposed this).
    let eventStream = inputReader.inputEvents()
    let eventsTask = Task {
      var events: [InputEvent] = []
      for await event in eventStream {
        events.append(event)
      }
      return events
    }

    let scrollSequence: [UInt8] = [
      0x1B, 0x5B, 0x3C, 0x36, 0x35, 0x3B, 0x35, 0x3B, 0x37, 0x4D,
    ]

    for _ in 0..<20 {
      inputReader.send(scrollSequence)
    }
    inputReader.send(Array("q".utf8))
    inputReader.finish()

    let events = await eventsTask.value

    let mouseEvents = Array(events.dropLast())

    #expect(!mouseEvents.isEmpty)
    #expect(events.last == .key(.character("q")))
    #expect(
      mouseEvents.allSatisfy { event in
        guard case .mouse(let mouseEvent) = event,
          case .scrolled(let deltaX, let deltaY) = mouseEvent.kind
        else {
          return false
        }
        return deltaX == 0
          && deltaY > 0
          && mouseEvent.location.cell == CellPoint(x: 4, y: 6)
          && mouseEvent.location.precision == .cell
      }
    )
    #expect(
      mouseEvents.reduce(0) { partial, event in
        guard case .mouse(let mouseEvent) = event,
          case .scrolled(_, let deltaY) = mouseEvent.kind
        else {
          return partial
        }
        return partial + deltaY
      } == 20
    )
  }

  @Test("injected input reader exposes manual coalesced pointer flush")
  func injectedReaderExposesManualCoalescedPointerFlush() async {
    let inputReader = InjectedTerminalInputReader()
    let eventStream = inputReader.inputEvents()

    let eventsTask = Task {
      var events: [InputEvent] = []
      for await event in eventStream {
        events.append(event)
      }
      return events
    }

    let scrollSequence: [UInt8] = [
      0x1B, 0x5B, 0x3C, 0x36, 0x35, 0x3B, 0x35, 0x3B, 0x37, 0x4D,
    ]

    inputReader.send(scrollSequence)
    let flushedEvents = inputReader.flushPendingCoalescedMouseEvents()
    inputReader.finish()

    let events = await eventsTask.value

    #expect(events == flushedEvents)
    #expect(flushedEvents.count == 1)
    guard case .mouse(let mouseEvent)? = flushedEvents.first else {
      Issue.record("expected flushed coalesced mouse event, got \(flushedEvents)")
      return
    }
    guard case .scrolled(let deltaX, let deltaY) = mouseEvent.kind else {
      Issue.record("expected flushed scroll event, got \(mouseEvent.kind)")
      return
    }
    #expect(deltaX == 0)
    #expect(deltaY == 1)
    #expect(mouseEvent.location.cell == CellPoint(x: 4, y: 6))
    #expect(mouseEvent.location.precision == .cell)
  }

  @Test("injected input reader parses terminal-pixel mouse coordinates when configured")
  func injectedReaderParsesTerminalPixelMouseCoordinatesWhenConfigured() async {
    let metrics = CellPixelMetrics(width: 8, height: 16, source: .reported)
    let inputReader = InjectedTerminalInputReader(
      mouseCoordinateMode: .pixels(metrics: metrics, source: .terminalPixels)
    )

    // Create the stream before spawning the consumer: `inputEvents()`
    // installs the continuation synchronously, so `send`/`finish` below can
    // never race the setup drain's yields against `finish()` truncating the
    // stream (KNOWN-TEST-FLAKES entry 14's serialized runs exposed this).
    let eventStream = inputReader.inputEvents()
    let eventsTask = Task {
      var events: [InputEvent] = []
      for await event in eventStream {
        events.append(event)
      }
      return events
    }

    inputReader.send(Array("\u{001B}[<0;17;33Mq".utf8))
    inputReader.finish()

    let events = await eventsTask.value

    #expect(
      events == [
        .mouse(
          MouseEvent(
            kind: .down(.primary),
            location: .subCell(
              location: Point(x: 2.0, y: 2.0),
              source: .terminalPixels,
              metrics: metrics,
              rawPixel: PixelPoint(x: 16, y: 32)
            )
          )
        ),
        .key(.character("q")),
      ])
  }

  // The Android event pump consumes the reader through its direct handler,
  // so no stream ever finishes there: `finish()` (the host's stop) must reach
  // the pump through `onFinish`, or the run loop never learns input ended.
  @Test("finishing the injected reader reports end of input to its direct handler once")
  func finishReportsEndOfInputToDirectHandlerOnce() {
    let inputReader = InjectedTerminalInputReader()
    let log = Mutex<[String]>([])
    inputReader.installDirectHandler { event in
      log.withLock { $0.append("event \(event)") }
    } onFinish: {
      log.withLock { $0.append("finished") }
    }

    inputReader.send(.key(.character("a")))
    inputReader.finish()
    inputReader.finish()
    inputReader.send(.key(.character("b")))

    #expect(log.withLock { $0 } == ["event \(InputEvent.key(.character("a")))", "finished"])
  }

  @Test("a direct handler installed after finish receives buffered input, then end of input")
  func directHandlerInstalledAfterFinishDrainsThenEnds() {
    let inputReader = InjectedTerminalInputReader()
    inputReader.send([.key(.character("a")), .key(.character("b"))])
    inputReader.finish()

    let log = Mutex<[String]>([])
    inputReader.installDirectHandler { event in
      log.withLock { $0.append("event \(event)") }
    } onFinish: {
      log.withLock { $0.append("finished") }
    }

    #expect(
      log.withLock { $0 } == [
        "event \(InputEvent.key(.character("a")))",
        "event \(InputEvent.key(.character("b")))",
        "finished",
      ]
    )
  }

  @Test("clearing the direct handler also detaches its end-of-input report")
  func clearedDirectHandlerIsNotToldOfFinish() {
    let inputReader = InjectedTerminalInputReader()
    let finishCount = Mutex(0)
    inputReader.installDirectHandler { _ in
    } onFinish: {
      finishCount.withLock { $0 += 1 }
    }

    inputReader.clearDirectHandler()
    inputReader.finish()

    #expect(finishCount.withLock { $0 } == 0)
  }
}
