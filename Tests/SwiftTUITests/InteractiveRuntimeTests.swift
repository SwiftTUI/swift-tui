import Foundation
@_spi(Testing) import SwiftTUITestSupport
import SwiftTUIVendorFigletEmbeddedFonts
import Testing

@_spi(Testing) @testable import SwiftTUICore
@_spi(Runners) @testable import SwiftTUIRuntime
@testable import SwiftTUIViews

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#endif

private enum FocusedTitleKey: FocusedValueKey {
  typealias Value = String
}

#if os(Linux)
  private let runningOnLinux = true
#else
  private let runningOnLinux = false
#endif

@MainActor
@Suite
struct InteractiveRuntimeTests {
  private let lifecycleProbeIdentity = testIdentity("LifecycleRuntimeRoot", "RuntimeRoot[0]")

  @Test("state container requests invalidation when state changes")
  func stateContainerRequestsInvalidation() {
    let invalidator = RecordingInvalidator()
    let container = StateContainer(
      initialState: 0,
      invalidationIdentities: [testIdentity("RuntimeRoot")]
    )
    container.invalidator = invalidator

    let didChange = container.mutate { state in
      state = 1
    }

    #expect(didChange)
    #expect(container.state == 1)
    #expect(invalidator.requests == [[testIdentity("RuntimeRoot")]])
  }

  @Test("state container ignores unchanged replacements and mutations")
  func stateContainerIgnoresUnchangedUpdates() {
    let invalidator = RecordingInvalidator()
    let container = StateContainer(
      initialState: 7,
      invalidationIdentities: [testIdentity("RuntimeRoot")]
    )
    container.invalidator = invalidator

    #expect(!container.replace(with: 7))
    #expect(
      !container.mutate { state in
        state = 7
      })
    #expect(container.state == 7)
    #expect(invalidator.requests.isEmpty)
  }

  @Test("focus tracker preserves and wraps focus across regions")
  func focusTrackerWraps() {
    let invalidator = RecordingInvalidator()
    let tracker = FocusTracker(invalidationIdentities: [testIdentity("RuntimeRoot")])
    tracker.invalidator = invalidator

    let regions = [
      focusRegion(testIdentity("first")),
      focusRegion(testIdentity("second")),
      focusRegion(testIdentity("third")),
    ]

    let initialChange = tracker.updateRegions(regions)
    #expect(initialChange)
    #expect(tracker.currentFocusIdentity == testIdentity("first"))

    tracker.focusNext()
    #expect(tracker.currentFocusIdentity == testIdentity("second"))

    tracker.focusNext()
    #expect(tracker.currentFocusIdentity == testIdentity("third"))

    tracker.focusNext()
    #expect(tracker.currentFocusIdentity == testIdentity("first"))

    tracker.focusPrevious()
    #expect(tracker.currentFocusIdentity == testIdentity("third"))
    #expect(invalidator.requests.count == 4)
  }

  @Test(
    "focus tracker falls back to the first remaining region when the focused identity disappears")
  func focusTrackerFallsBackWhenFocusedRegionDisappears() {
    let invalidator = RecordingInvalidator()
    let tracker = FocusTracker(invalidationIdentities: [testIdentity("RuntimeRoot")])
    tracker.invalidator = invalidator

    let first = focusRegion(testIdentity("first"))
    let second = focusRegion(testIdentity("second"))
    let third = focusRegion(testIdentity("third"))

    #expect(tracker.updateRegions([first, second, third]))
    #expect(tracker.currentFocusIdentity == testIdentity("first"))

    _ = tracker.focusNext()
    #expect(tracker.currentFocusIdentity == testIdentity("second"))

    let changed = tracker.updateRegions([first, third])

    #expect(changed)
    #expect(tracker.currentFocusIdentity == testIdentity("first"))
    #expect(
      invalidator.requests.contains([
        testIdentity("second"),
        testIdentity("first"),
      ])
    )
  }

  @Test("focus tracker uses geometry for directional movement and does not wrap")
  func focusTrackerMovesByGeometryWithoutWrapping() {
    let invalidator = RecordingInvalidator()
    let tracker = FocusTracker(invalidationIdentities: [testIdentity("RuntimeRoot")])
    tracker.invalidator = invalidator

    #expect(
      tracker.updateRegions([
        focusRegion(testIdentity("TopLeft"), x: 0, y: 0),
        focusRegion(testIdentity("BottomLeft"), x: 0, y: 2),
        focusRegion(testIdentity("TopRight"), x: 12, y: 0),
        focusRegion(testIdentity("BottomRight"), x: 12, y: 2),
      ]))
    #expect(tracker.currentFocusIdentity == testIdentity("TopLeft"))

    tracker.moveFocus(.right)
    #expect(tracker.currentFocusIdentity == testIdentity("TopRight"))

    tracker.moveFocus(.right)
    #expect(tracker.currentFocusIdentity == testIdentity("TopRight"))

    tracker.moveFocus(.down)
    #expect(tracker.currentFocusIdentity == testIdentity("BottomRight"))

    tracker.moveFocus(.left)
    #expect(tracker.currentFocusIdentity == testIdentity("BottomLeft"))

    tracker.moveFocus(.up)
    #expect(tracker.currentFocusIdentity == testIdentity("TopLeft"))
    #expect(invalidator.requests.count == 4)
  }

  @Test("focus tracker directional movement prefers the current focus section")
  func focusTrackerDirectionalMovementPrefersCurrentSection() {
    let tracker = FocusTracker(invalidationIdentities: [testIdentity("RuntimeRoot")])
    let scopePath = [testIdentity("Root", "Scope")]
    let sectionIdentity = testIdentity("Root", "Scope", "Section")

    #expect(
      tracker.updateRegions([
        focusRegion(
          testIdentity("Root", "Scope", "Section", "Current"),
          x: 0,
          y: 0,
          scopePath: scopePath,
          sectionIdentity: sectionIdentity
        ),
        focusRegion(
          testIdentity("Root", "OtherCloser"),
          x: 6,
          y: 0
        ),
        focusRegion(
          testIdentity("Root", "Scope", "Section", "FarPeer"),
          x: 12,
          y: 0,
          scopePath: scopePath,
          sectionIdentity: sectionIdentity
        ),
      ]))

    tracker.moveFocus(.right)
    #expect(tracker.currentFocusIdentity == testIdentity("Root", "Scope", "Section", "FarPeer"))
  }

  @Test("focus tracker directional movement prefers the deepest shared scope when sections tie")
  func focusTrackerDirectionalMovementPrefersDeepestSharedScope() {
    let tracker = FocusTracker(invalidationIdentities: [testIdentity("RuntimeRoot")])

    #expect(
      tracker.updateRegions([
        focusRegion(
          testIdentity("Root", "Scope", "Nested", "Current"),
          x: 0,
          y: 0,
          scopePath: [testIdentity("Root", "Scope"), testIdentity("Root", "Scope", "Nested")]
        ),
        focusRegion(
          testIdentity("Root", "OutsideCloser"),
          x: 4,
          y: 0
        ),
        focusRegion(
          testIdentity("Root", "Scope", "Peer"),
          x: 8,
          y: 0,
          scopePath: [testIdentity("Root", "Scope")]
        ),
        focusRegion(
          testIdentity("Root", "Scope", "Nested", "Peer"),
          x: 12,
          y: 0,
          scopePath: [testIdentity("Root", "Scope"), testIdentity("Root", "Scope", "Nested")]
        ),
      ]))

    tracker.moveFocus(.right)
    #expect(tracker.currentFocusIdentity == testIdentity("Root", "Scope", "Nested", "Peer"))
  }

  @Test("focused values registry resolves the nearest published ancestor value")
  func focusedValuesRegistryResolvesNearestAncestorValue() {
    let registry = LocalFocusedValuesRegistry()

    var rootValues = FocusedValues()
    rootValues[FocusedTitleKey.self] = "root"
    registry.register(identity: testIdentity("Root"), values: rootValues)

    var sectionValues = FocusedValues()
    sectionValues[FocusedTitleKey.self] = "section"
    registry.register(identity: testIdentity("Root", "Scope", "Section"), values: sectionValues)

    var leafValues = FocusedValues()
    leafValues[FocusedTitleKey.self] = "leaf"
    registry.register(
      identity: testIdentity("Root", "Scope", "Section", "Leaf"), values: leafValues)

    let focusedValues = registry.focusedValues(
      for: testIdentity("Root", "Scope", "Section", "Leaf", "Field"))

    #expect(focusedValues[FocusedTitleKey.self] == "leaf")
  }

  @Test("focus scope and section boundaries are preserved in extracted focus regions")
  func focusScopeAndSectionBoundariesAreCapturedInFocusRegions() {
    let artifacts = DefaultRenderer().render(
      scopeSectionFixture(),
      context: .init(identity: testIdentity("Root"))
    )

    let focusRegions = artifacts.semanticSnapshot.focusRegions

    #expect(
      focusRegions.map(\.identity) == [
        testIdentity("Root", "Scope", "Leading"),
        testIdentity("Root", "Scope", "Section", "First"),
        testIdentity("Root", "Scope", "Section", "Second"),
      ])
    #expect(focusRegions[0].scopePath == [testIdentity("Root", "Scope")])
    #expect(focusRegions[0].sectionIdentity == nil)
    #expect(focusRegions[1].scopePath == [testIdentity("Root", "Scope")])
    #expect(focusRegions[1].sectionIdentity == testIdentity("Root", "Scope", "Section"))
    #expect(focusRegions[2].scopePath == [testIdentity("Root", "Scope")])
    #expect(focusRegions[2].sectionIdentity == testIdentity("Root", "Scope", "Section"))
    #expect(
      !focusRegions.contains(where: {
        $0.identity == testIdentity("Root", "Scope")
          || $0.identity == testIdentity("Root", "Scope", "Section")
      })
    )
  }

  @Test("local action registry dispatches the registered identity handler")
  func localActionRegistryDispatchesIdentityHandler() {
    let registry = LocalActionRegistry()
    final class CounterBox {
      var value = 0
    }

    let value = CounterBox()
    registry.register(identity: testIdentity("counter", "increment")) {
      value.value += 1
      return true
    }

    #expect(registry.dispatch(identity: testIdentity("counter", "increment")))
    #expect(value.value == 1)
  }

  @Test("view node state slots preserve typed values and local invalidation identities")
  func viewNodeStateSlotsPreserveTypedValues() {
    let invalidator = RecordingInvalidator()
    let node = ViewNode(identity: testIdentity("RuntimeRoot"))
    node.beginEvaluation(frameID: 1, invalidator: invalidator)

    let initial: Int = node.stateSlot(ordinal: 0, seed: 0)
    let repeated: Int = node.stateSlot(ordinal: 0, seed: 99)

    #expect(initial == 0)
    #expect(repeated == 0)

    node.setStateSlot(ordinal: 0, value: 3)

    let updated: Int = node.stateSlot(ordinal: 0, seed: 0)
    #expect(updated == 3)
    #expect(invalidator.requests == [[testIdentity("RuntimeRoot")]])
  }

  @Test("key parser handles arrows, backspace, and required controls")
  func keyParserParsesExpectedSequences() {
    var parser = KeyParser()

    #expect(parser.feed([0x1B, 0x5B]).isEmpty)
    #expect(parser.feed([0x43]) == [KeyPress(.arrowRight)])

    let remaining = parser.feed([
      0x1B, 0x5B, 0x41,
      0x1B, 0x5B, 0x42,
      0x7F,
      0x0D,
      0x09,
      0x1B, 0x5B, 0x44,
      0x1B, 0x5B, 0x5A,
      0x20,
      0x71,
      0x03,
    ])

    #expect(
      remaining == [
        KeyPress(.arrowUp),
        KeyPress(.arrowDown),
        KeyPress(.backspace),
        KeyPress(.return),
        KeyPress(.tab),
        KeyPress(.arrowLeft),
        KeyPress(.tab, modifiers: .shift),
        KeyPress(.space),
        KeyPress(.character("q")),
        KeyPress(.character("c"), modifiers: .ctrl),
      ])
  }

  @Test("terminal input parser decodes partial mixed SGR mouse streams")
  func terminalInputParserDecodesMixedMouseStreams() {
    var parser = TerminalInputParser()

    #expect(parser.feed([0x1B, 0x5B, 0x3C, 0x32, 0x30]).isEmpty)

    let events = parser.feed([
      0x3B, 0x31, 0x30, 0x3B, 0x31, 0x32, 0x4D,
      0x71,
      0x1B, 0x5B, 0x3C, 0x36, 0x35, 0x3B, 0x35, 0x3B, 0x37, 0x4D,
      0x1B, 0x5B, 0x3C, 0x33, 0x34, 0x3B, 0x35, 0x3B, 0x37, 0x4D,
      0x1B, 0x5B, 0x3C, 0x33, 0x35, 0x3B, 0x35, 0x3B, 0x37, 0x4D,
      0x1B, 0x5B, 0x3C, 0x30, 0x3B, 0x35, 0x3B, 0x37, 0x6D,
    ])

    #expect(
      events == [
        .mouse(
          .init(
            kind: .down(.primary),
            location: .cellFallback(CellPoint(x: 9, y: 11)),
            modifiers: [.shift, .ctrl]
          )
        ),
        .key(.character("q")),
        .mouse(
          .init(
            kind: .scrolled(deltaX: 0, deltaY: 1),
            location: .cellFallback(CellPoint(x: 4, y: 6))
          )
        ),
        .mouse(
          .init(
            kind: .dragged(.secondary),
            location: .cellFallback(CellPoint(x: 4, y: 6))
          )
        ),
        .mouse(
          .init(
            kind: .moved,
            location: .cellFallback(CellPoint(x: 4, y: 6))
          )
        ),
        .mouse(
          .init(
            kind: .up(.primary),
            location: .cellFallback(CellPoint(x: 4, y: 6))
          )
        ),
      ])
  }

  @Test("input event coalescer collapses pointer bursts without crossing boundaries")
  func inputEventCoalescerCollapsesPointerBursts() {
    let events: [InputEvent] = [
      .mouse(.init(kind: .scrolled(deltaX: 0, deltaY: 1), location: .init(x: 2, y: 3))),
      .mouse(.init(kind: .scrolled(deltaX: 0, deltaY: 2), location: .init(x: 2, y: 3))),
      .mouse(.init(kind: .dragged(.primary), location: .init(x: 4, y: 1))),
      .mouse(.init(kind: .dragged(.primary), location: .init(x: 7, y: 1))),
      .key(.character("q")),
      .mouse(.init(kind: .moved, location: .init(x: 1, y: 1))),
      .mouse(.init(kind: .moved, location: .init(x: 3, y: 1))),
      .mouse(.init(kind: .down(.primary), location: .init(x: 3, y: 1))),
    ]

    #expect(
      coalescedInputEvents(events) == [
        .mouse(.init(kind: .scrolled(deltaX: 0, deltaY: 3), location: .init(x: 2, y: 3))),
        .mouse(.init(kind: .dragged(.primary), location: .init(x: 7, y: 1))),
        .key(.character("q")),
        .mouse(.init(kind: .moved, location: .init(x: 3, y: 1))),
        .mouse(.init(kind: .down(.primary), location: .init(x: 3, y: 1))),
      ])
  }

  @Test(
    "input reader drains nonblocking pointer bursts across multiple reads"
  )
  func inputReaderDrainsPointerBurstsAcrossMultipleReads() async throws {
    var descriptors: [Int32] = [0, 0]
    #expect(openTestPipe(&descriptors, nonblockingRead: true) == 0)

    let readDescriptor = descriptors[0]
    let writeDescriptor = descriptors[1]
    var didCloseReadDescriptor = false
    var didCloseWriteDescriptor = false
    defer {
      if !didCloseReadDescriptor {
        closeTestDescriptor(readDescriptor)
      }
      if !didCloseWriteDescriptor {
        closeTestDescriptor(writeDescriptor)
      }
    }

    let scrollSequence: [UInt8] = [
      0x1B, 0x5B, 0x3C, 0x36, 0x35, 0x3B, 0x35, 0x3B, 0x37, 0x4D,
    ]
    #if os(Windows)
      let burstCount = 52
      let expectedDeltaY = 52
    #else
      // Fit the portable 512-byte pipe capacity while crossing the POSIX
      // reader's 256-byte boundary inside an SGR sequence.
      let burstCount = 51
      let expectedDeltaY = 51
    #endif
    let burstBytes = Array(
      repeating: scrollSequence,
      count: burstCount
    ).flatMap { $0 }

    try writeAllBytes(burstBytes, to: writeDescriptor)
    closeTestDescriptor(writeDescriptor)
    didCloseWriteDescriptor = true

    let inputReader = InputReader(fileDescriptor: readDescriptor)
    let receivedEvents = await Task {
      var events: [InputEvent] = []
      for await event in inputReader.inputEvents() {
        events.append(event)
      }
      return events
    }.value

    closeTestDescriptor(readDescriptor)
    didCloseReadDescriptor = true

    #expect(
      receivedEvents == [
        .mouse(
          .init(
            kind: .scrolled(deltaX: 0, deltaY: expectedDeltaY),
            location: .cellFallback(CellPoint(x: 4, y: 6))
          )
        )
      ])
  }

  @Test(
    "input reader coalesces staggered pointer bursts before yielding"
  )
  func inputReaderCoalescesStaggeredPointerBursts() async throws {
    var descriptors: [Int32] = [0, 0]
    #expect(openTestPipe(&descriptors, nonblockingRead: true) == 0)

    let readDescriptor = descriptors[0]
    let writeDescriptor = descriptors[1]
    var didCloseReadDescriptor = false
    var didCloseWriteDescriptor = false
    defer {
      if !didCloseReadDescriptor {
        closeTestDescriptor(readDescriptor)
      }
      if !didCloseWriteDescriptor {
        closeTestDescriptor(writeDescriptor)
      }
    }

    let scrollSequence: [UInt8] = [
      0x1B, 0x5B, 0x3C, 0x36, 0x35, 0x3B, 0x35, 0x3B, 0x37, 0x4D,
    ]
    let inputReader = InputReader(fileDescriptor: readDescriptor)

    let receivedEventsTask = Task {
      var events: [InputEvent] = []
      for await event in inputReader.inputEvents() {
        events.append(event)
      }
      return events
    }

    let writerTask = Task {
      // Writes race the live reader (the reader task above is already
      // draining), so arrivals interleave with reads — the coverage the
      // pre-buffered burst sibling does not exercise. Deliberately no
      // wall-clock stagger: the assertions below are timing-independent
      // (conservation + no over-production), so pacing the writes against
      // the real 1 ms flush window would only reintroduce load-flakiness
      // without strengthening any invariant.
      for _ in 0..<20 {
        try writeAllBytes(scrollSequence, to: writeDescriptor)
      }
    }

    _ = await writerTask.result
    closeTestDescriptor(writeDescriptor)
    didCloseWriteDescriptor = true
    let receivedEvents = await receivedEventsTask.value

    closeTestDescriptor(readDescriptor)
    didCloseReadDescriptor = true

    #expect(!receivedEvents.isEmpty)
    // No over-production: coalescing can merge events but never invent them,
    // so the count never exceeds the 20 writes regardless of scheduling. The
    // strict "< 20" (coalescing definitely happened) is load-dependent and is
    // proven deterministically by the burst sibling instead; here the real
    // invariant is delta conservation (sum == 20, asserted below).
    #expect(receivedEvents.count <= 20)
    #expect(
      receivedEvents.allSatisfy { event in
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
      receivedEvents.reduce(0) { partial, event in
        guard case .mouse(let mouseEvent) = event,
          case .scrolled(_, let deltaY) = mouseEvent.kind
        else {
          return partial
        }
        return partial + deltaY
      } == 20
    )
  }

  @Test("terminal host enables raw mode and restores saved attributes")
  func terminalHostEnablesAndRestoresRawMode() throws {
    let controller = MockTerminalController()
    let host = TerminalHost(
      inputFileDescriptor: 0,
      outputFileDescriptor: 1,
      fallbackSize: .init(width: 80, height: 24),
      controller: controller,
      capabilityProfile: .previewUnicode
    )

    try host.enableRawMode()
    try host.disableRawMode()

    // Raw mode entered exactly once and its snapshot restored exactly once;
    // what "raw" means bit-for-bit is the platform controller's own
    // behavior now, covered by the real-PTY journeys.
    #expect(controller.enterRawModeCalls == 1)
    #expect(controller.restoreCalls == 1)
    #expect(
      controller.writes.joined()
        == [
          "\u{001B}]10;?\u{0007}",
          "\u{001B}]11;?\u{0007}",
          "\u{001B}]4;1;?\u{0007}",
          "\u{001B}]4;2;?\u{0007}",
          "\u{001B}]4;3;?\u{0007}",
          "\u{001B}]4;4;?\u{0007}",
          "\u{001B}]4;6;?\u{0007}",
          "\u{001B}]4;8;?\u{0007}",
          "\u{001B}[?1049h",
          "\u{001B}[2J",
          "\u{001B}[1;1H",
          "\u{001B}[?25l",
          "\u{001B}[?2004h",
          // Kitty keyboard flags probe (piggybacking DA1). The mock answers
          // nothing, so no enhancement push follows.
          "\u{001B}[?u\u{001B}[c",
          "\u{001B}[2J",
          "\u{001B}[1;1H",
          "\u{001B}[?2004l",
          "\u{001B}[?25h",
          "\u{001B}[0m",
          "\u{001B}[?1049l",
        ].joined())
  }

  @Test("terminal host enables and disables mouse reporting for capable terminals")
  func terminalHostTogglesMouseReportingInRawMode() throws {
    let controller = MockTerminalController()
    let host = TerminalHost(
      inputFileDescriptor: 0,
      outputFileDescriptor: 1,
      fallbackSize: .init(width: 80, height: 24),
      controller: controller,
      capabilityProfile: .trueColor
    )

    try host.enableRawMode()
    try host.disableRawMode()

    #expect(controller.writes.contains("\u{001B}[?1006h\u{001B}[?1002h"))
    #expect(controller.writes.joined().contains("\u{001B}[?1002l\u{001B}[?1006l"))
  }

  @Test("terminal host resets retained presentation state across raw-mode sessions")
  func terminalHostResetsRetainedPresentationStateAcrossSessions() throws {
    let controller = MockTerminalController()
    let host = TerminalHost(
      inputFileDescriptor: 0,
      outputFileDescriptor: 1,
      fallbackSize: .init(width: 80, height: 24),
      controller: controller,
      capabilityProfile: .previewUnicode
    )
    let surface = RasterSurface(
      size: .init(width: 8, height: 1),
      lines: ["session"]
    )

    try host.enableRawMode()
    _ = try host.present(surface)
    try host.disableRawMode()

    try host.enableRawMode()
    let metrics = try host.present(surface)
    try host.disableRawMode()

    #expect(metrics.strategy == .fullRepaint)
    #expect(metrics.usedFullRepaint)
  }

  @Test("state-aware builder exposes scroll indicators and text input cursor")
  @MainActor
  func builderReflectsScrollableListAndTextInput() throws {
    let root = interactiveDemoScene(
      state: .init(value: 12),
      focusedIdentity: InteractiveDemoIdentity.inputField
    )
    let resolved = root.resolve(
      in: .init(
        identity: InteractiveDemoIdentity.root,
        environmentValues: .init()
      )
    )

    let listNode = try #require(
      resolved.descendant(with: InteractiveDemoIdentity.presetList)
    )
    let menuNode = try #require(
      resolved.descendant(with: InteractiveDemoIdentity.presetMenu)
    )
    let inputNode = try #require(
      resolved.descendant(with: InteractiveDemoIdentity.inputField)
    )
    let selectionModeNode = try #require(
      resolved.descendant(with: InteractiveDemoIdentity.selectionModePicker)
    )

    #expect(listNode.drawPayload != .none)
    #expect(menuNode.semanticMetadata.accessibilityRole == .picker)
    #expect(inputNode.semanticMetadata.accessibilityRole == .textField)
    #expect(selectionModeNode.semanticMetadata.accessibilityRole == .picker)
    #expect(inputNode.descendant(withText: "12_") != nil)
    #expect(resolved.descendant(withText: "Live Metrics") != nil)
    #expect(resolved.descendant(withText: "Preset Sync") != nil)
    #expect(resolved.descendant(withText: "Run Compare") != nil)
    #expect(resolved.descendant(withText: "Preset Trend") != nil)
    #expect(resolved.descendant(withText: "Run Stats") != nil)
    #expect(resolved.descendant(withText: "Preset Flow") != nil)
    #expect(resolved.descendant(withText: "Selection Modes") != nil)
    #expect(resolved.descendant(withText: "Wide: \u{754C}\u{1F642}e\u{301} cells align") != nil)
    #expect(resolved.descendant(withText: "Scroll: viewport clips overflow") != nil)
    #expect(
      resolved.descendant(withText: "Tab | Enter | arrows | q | unicode | mono | plain | increased")
        != nil)

    let artifacts = DefaultRenderer().render(
      interactiveDemoScene(
        state: .init(value: 12),
        focusedIdentity: InteractiveDemoIdentity.inputField
      ),
      context: .init(
        identity: InteractiveDemoIdentity.root
      )
    )
    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")
    #expect(
      artifacts.semanticSnapshot.focusRegions.map(\.identity).contains(
        InteractiveDemoIdentity.presetMenu))
    #expect(
      artifacts.semanticSnapshot.focusRegions.map(\.identity).contains(
        InteractiveDemoIdentity.inputField))
    #expect(
      artifacts.semanticSnapshot.focusRegions.map(\.identity).contains(
        InteractiveDemoIdentity.selectionModePicker))
    #expect(surface.contains("▐"))
    #expect(surface.contains("12_"))
  }

  @Test("interactive demo traversal follows the authored control surfaces")
  @MainActor
  func interactiveDemoTraversalMatchesControlSurfaceOrder() throws {
    let artifacts = DefaultRenderer().render(
      interactiveDemoScene(
        state: .init(value: 12),
        focusedIdentity: nil
      ),
      context: .init(identity: InteractiveDemoIdentity.root)
    )

    let expectedOrder: [Identity] = [
      InteractiveDemoIdentity.incrementButton,
      InteractiveDemoIdentity.decrementButton,
      InteractiveDemoIdentity.resetButton,
      InteractiveDemoIdentity.accentToggle,
      InteractiveDemoIdentity.presetMenu,
      listRowIdentity(for: InteractiveDemoIdentity.presetList, rowIndex: 6),
      listRowIdentity(for: InteractiveDemoIdentity.presetList, rowIndex: 7),
      InteractiveDemoIdentity.inputField,
      InteractiveDemoIdentity.selectionModePicker,
      InteractiveDemoIdentity.textLabDisclosure,
      InteractiveDemoIdentity.textLabScrollPreview,
      verticalScrollIndicatorIdentity(for: InteractiveDemoIdentity.textLabScrollPreview),
    ]
    // Tab enters the preset list at its selected row (preset 12, row 7),
    // not at its first visible row (STUI-1290).
    let traversalOrder: [Identity] = [
      InteractiveDemoIdentity.incrementButton,
      InteractiveDemoIdentity.decrementButton,
      InteractiveDemoIdentity.resetButton,
      InteractiveDemoIdentity.accentToggle,
      InteractiveDemoIdentity.presetMenu,
      listRowIdentity(for: InteractiveDemoIdentity.presetList, rowIndex: 7),
      InteractiveDemoIdentity.inputField,
      InteractiveDemoIdentity.selectionModePicker,
      InteractiveDemoIdentity.textLabDisclosure,
      InteractiveDemoIdentity.textLabScrollPreview,
      verticalScrollIndicatorIdentity(for: InteractiveDemoIdentity.textLabScrollPreview),
    ]

    #expect(artifacts.semanticSnapshot.focusRegions.map(\.identity) == expectedOrder)

    let tracker = FocusTracker(
      invalidationIdentities: [InteractiveDemoIdentity.root]
    )
    _ = tracker.updateRegions(artifacts.semanticSnapshot.focusRegions)
    #expect(tracker.currentFocusIdentity == traversalOrder[0])

    for identity in traversalOrder.dropFirst() {
      tracker.focusNext()
      #expect(tracker.currentFocusIdentity == identity)
    }

    tracker.focusNext()
    #expect(tracker.currentFocusIdentity == traversalOrder[0])
  }

  @Test("interactive demo disables reset at zero and re-enables it off zero")
  @MainActor
  func interactiveDemoReflectsDisabledResetState() throws {
    let disabledArtifacts = DefaultRenderer().render(
      interactiveDemoScene(
        state: .init(value: 0),
        focusedIdentity: nil
      ),
      context: .init(identity: InteractiveDemoIdentity.root)
    )
    let enabledArtifacts = DefaultRenderer().render(
      interactiveDemoScene(
        state: .init(value: 1),
        focusedIdentity: nil
      ),
      context: .init(identity: InteractiveDemoIdentity.root)
    )

    let disabledReset = try #require(
      disabledArtifacts.resolvedTree.descendant(with: InteractiveDemoIdentity.resetButton)
    )
    let enabledReset = try #require(
      enabledArtifacts.resolvedTree.descendant(with: InteractiveDemoIdentity.resetButton)
    )

    #expect(disabledReset.kind == .view(.button))
    #expect(disabledReset.environmentSnapshot.style.isEnabled == false)
    #expect(enabledReset.environmentSnapshot.style.isEnabled == true)
    #expect(
      disabledArtifacts.semanticSnapshot.focusRegions.map(\.identity) == [
        InteractiveDemoIdentity.incrementButton,
        InteractiveDemoIdentity.decrementButton,
        InteractiveDemoIdentity.accentToggle,
        InteractiveDemoIdentity.presetMenu,
        listRowIdentity(for: InteractiveDemoIdentity.presetList, rowIndex: 2),
        listRowIdentity(for: InteractiveDemoIdentity.presetList, rowIndex: 3),
        listRowIdentity(for: InteractiveDemoIdentity.presetList, rowIndex: 4),
        InteractiveDemoIdentity.inputField,
        InteractiveDemoIdentity.selectionModePicker,
        InteractiveDemoIdentity.textLabDisclosure,
        InteractiveDemoIdentity.textLabScrollPreview,
        verticalScrollIndicatorIdentity(for: InteractiveDemoIdentity.textLabScrollPreview),
      ])
    #expect(
      disabledArtifacts.semanticSnapshot.interactionRegions.contains {
        $0.identity == InteractiveDemoIdentity.incrementButton
      })
    #expect(
      disabledArtifacts.semanticSnapshot.interactionRegions.contains {
        $0.identity == InteractiveDemoIdentity.decrementButton
      })
    #expect(
      !disabledArtifacts.semanticSnapshot.interactionRegions.contains {
        $0.identity == InteractiveDemoIdentity.resetButton
      })
    #expect(
      enabledArtifacts.semanticSnapshot.interactionRegions.contains {
        $0.identity == InteractiveDemoIdentity.resetButton
      })
  }

  @Test("interactive demo scene exercises truncation, clipping, wide glyphs, and styled text")
  @MainActor
  func interactiveDemoSceneExercisesModernTextFeatures() {
    let artifacts = DefaultRenderer().render(
      modernTextFeatureFixture(displayedInput: "12"),
      context: .init(identity: testIdentity("InteractiveDemo", "text-features"))
    )
    let surface = artifacts.rasterSurface.lines.joined(separator: "\n")
    // Opacity is baked into the foreground color at rasterize time, so
    // the style run no longer carries the raw `.cyan` + `opacity == 0.8`
    // values.  Match on the decorations and emphasis (which flow through
    // untouched) and verify the foreground has been perturbed from pure
    // cyan by the opacity blend.
    let hasStyledAccentRun = artifacts.rasterSurface.styleRuns.contains { run in
      guard let fg = run.style.foregroundColor else { return false }
      return fg != Color.cyan
        && run.style.emphasis == .bold
        && run.style.underlineStyle == .init(pattern: .dash, color: .yellow)
        && run.style.strikethroughStyle == .init(pattern: .dot, color: .red)
        && run.style.opacity == 1.0
    }

    #expect(surface.contains("Clip: [12]"))
    #expect(surface.contains("…"))
    #expect(
      artifacts.resolvedTree.descendant(withText: "Wide: \u{754C}\u{1F642}e\u{301} cells align")
        != nil)
    #expect(surface.contains("Scroll: viewport clips overflow"))
    #expect(!surface.contains("Scroll: semantic content bounds persist"))
    #expect(surface.contains("Style run: accent emphasis"))
    #expect(hasStyledAccentRun)
  }

  @MainActor
  @Test("headless run loop updates the selection-mode picker directly from focus")
  func headlessRunLoopChangesSelectionMode() async throws {
    let terminal = RecordingTerminalHost()
    let result = try await makeRuntimeHarness(
      terminal: terminal,
      events: [
        KeyPress(.tab), KeyPress(.tab), KeyPress(.tab), KeyPress(.tab), KeyPress(.tab),
        KeyPress(.tab), KeyPress(.arrowDown), KeyPress(.escape), KeyPress(.tab),
        KeyPress(.character("c"), modifiers: .ctrl),
      ]
    )

    #expect(result.exitReason == .userExit(KeyPress(.character("c"), modifiers: .ctrl)))
    #expect(result.finalState.selectionMode == .accent)
    #expect(
      terminal.frames.contains(where: {
        $0.contains("(*) Inspect") && $0.contains("( ) Accent")
      }))
    let lastFrame = try #require(terminal.frames.last)
    #expect(lastFrame.contains("( ) Inspect"))
    #expect(lastFrame.contains("(*) Accent"))
    #expect(lastFrame.contains("Mode accent"))
  }

  @MainActor
  @Test("headless run loop scrolls the preset viewport and applies the selected preset")
  func headlessRunLoopScrollsPresetViewport() async throws {
    let terminal = RecordingTerminalHost()
    let result = try await makeRuntimeHarness(
      terminal: terminal,
      // Tab enters the list at its selected row (preset 0, STUI-1290), so one
      // Down reaches preset 2.
      events: [
        KeyPress(.tab), KeyPress(.tab), KeyPress(.tab), KeyPress(.tab),
        KeyPress(.arrowDown), KeyPress(.return),
        KeyPress(.character("c"), modifiers: .ctrl),
      ]
    )

    #expect(result.exitReason == .userExit(KeyPress(.character("c"), modifiers: .ctrl)))
    #expect(result.finalState == InteractiveDemoState(value: 2))
    let firstFrame = try #require(terminal.frames.first)
    #expect(firstFrame.contains("▤ Presets"))
    // The chrome border rows are layout-bearing: the box's corner glyph is
    // followed by its horizontal run (never by row text — rows can no longer
    // slide under the border), and the overflow indicators sit inside the box
    // on their own display lines.
    #expect(firstFrame.contains("│╭─"))
    #expect(!firstFrame.contains("│╭  "))
    #expect(firstFrame.contains("││↑"))
    #expect(firstFrame.contains("││↓"))
    // The list reserves a 2-cell selection gutter unconditionally so that
    // toggling focus does not shift row content sideways.
    #expect(firstFrame.contains("││  -3"))
    #expect(
      terminal.frames.contains(where: {
        $0.contains("││↑")
          && $0.contains("││▌ 2")
      }))
    let lastFrame = try #require(terminal.frames.last)
    #expect(lastFrame.contains("││▌ 2 *"))
  }

  @MainActor
  @Test("headless run loop edits the text field and applies a typed value")
  func headlessRunLoopEditsTextField() async throws {
    let terminal = RecordingTerminalHost()
    let result = try await makeRuntimeHarness(
      terminal: terminal,
      events: [
        KeyPress(.tab), KeyPress(.tab), KeyPress(.tab), KeyPress(.tab), KeyPress(.tab),
        KeyPress(.backspace),
        KeyPress(.character("-")), KeyPress(.character("1")), KeyPress(.character("2")),
        KeyPress(.return),
        KeyPress(.character("c"), modifiers: .ctrl),
      ]
    )

    #expect(result.exitReason == .userExit(KeyPress(.character("c"), modifiers: .ctrl)))
    #expect(result.finalState.value == -12)
    #expect(result.finalState.inputBuffer == "-12")
    let firstMetrics = try #require(terminal.presentationMetrics.first)
    let firstSurfaceSize = try #require(terminal.presentedSurfaceSizes.first)
    #expect(terminal.frames.contains(where: { $0.contains("-12_") }))
    let lastFrame = try #require(terminal.frames.last)
    #expect(lastFrame.contains("-12_"))
    #expect(firstMetrics.usedFullRepaint)
    #expect(firstMetrics.cellsChanged == firstSurfaceSize.width * firstSurfaceSize.height)
  }

  @MainActor
  @Test("headless run loop toggles accent preview through the local binding action path")
  func headlessRunLoopTogglesAccentPreview() async throws {
    let terminal = RecordingTerminalHost()
    let result = try await makeRuntimeHarness(
      terminal: terminal,
      events: [
        KeyPress(.tab), KeyPress(.tab), KeyPress(.return),
        KeyPress(.character("c"), modifiers: .ctrl),
      ]
    )

    #expect(result.exitReason == .userExit(KeyPress(.character("c"), modifiers: .ctrl)))
    #expect(result.finalState.accentPreviewEnabled)
    #expect(terminal.frames.contains(where: { $0.contains("Accent Preview") }))
  }

  @MainActor
  @Test("run loop passes scheduled invalidations into resolve context")
  func runLoopPassesScheduledInvalidationsIntoResolveContext() async throws {
    let terminal = RecordingTerminalHost()
    let recorder = RunLoopInvalidationRecorder()
    let rootIdentity = testIdentity("RunLoopProbe")
    let childIdentity = rootIdentity.child(.init(rawValue: "ProbeRoot[0]"))
    let stateContainer = StateContainer(
      initialState: 0,
      invalidationIdentities: [childIdentity]
    )

    let runLoop = RunLoop(
      rootIdentity: rootIdentity,
      presentationSurface: terminal,
      inputReader: ScriptedInputReader(events: [
        KeyPress(.return), KeyPress(.character("c"), modifiers: .ctrl),
      ]),
      signalReader: EmptySignalReader(),
      scheduler: FrameScheduler(),
      stateContainer: stateContainer,
      focusTracker: FocusTracker(invalidationIdentities: [rootIdentity]),
      keyHandler: { keyPress, _, stateContainer in
        guard keyPress == KeyPress(.return) else {
          return .ignored
        }
        _ = stateContainer.mutate { $0 += 1 }
        return .handled
      },
      viewBuilder: { state, _ in
        RunLoopInvalidationProbeRoot(
          state: state,
          recorder: recorder
        )
      }
    )

    let result = try await runLoop.run()

    #expect(result.exitReason == .userExit(KeyPress(.character("c"), modifiers: .ctrl)))
    #expect(result.finalState == 1)

    let initialRoot = try #require(
      recorder.records.first { $0.state == 0 && $0.identity == rootIdentity }
    )
    let initialChild = try #require(
      recorder.records.first { $0.state == 0 && $0.identity == childIdentity }
    )
    let updatedRoot = try #require(
      recorder.records.first { $0.state == 1 && $0.identity == rootIdentity }
    )
    let updatedChild = try #require(
      recorder.records.first { $0.state == 1 && $0.identity == childIdentity }
    )

    #expect(initialRoot.invalidatedIdentities == [rootIdentity])
    #expect(initialRoot.isSelfInvalidated)
    #expect(initialRoot.subtreeAffected)

    #expect(initialChild.invalidatedIdentities == [rootIdentity])
    #expect(!initialChild.isSelfInvalidated)
    #expect(initialChild.subtreeAffected)

    // External state drift is folded into the scheduled invalidation signal,
    // so the root identity joins the child invalidation requested by the action.
    #expect(updatedRoot.invalidatedIdentities == [rootIdentity, childIdentity])
    #expect(updatedRoot.isSelfInvalidated)
    #expect(updatedRoot.subtreeAffected)

    #expect(updatedChild.invalidatedIdentities == [rootIdentity, childIdentity])
    #expect(updatedChild.isSelfInvalidated)
    #expect(updatedChild.subtreeAffected)
  }

  @MainActor
  @Test("post-action follow-up is skipped when the dispatched action already invalidated")
  func postActionFollowUpSkippedWhenActionAlreadyInvalidated() throws {
    let recorder = RunLoopInvalidationRecorder()
    let rootIdentity = testIdentity("PostActionProbe")
    let ownerIdentity = rootIdentity.child(.init(rawValue: "Owner[0]"))
    let actionIdentity = ownerIdentity.child(.init(rawValue: "Button[0]"))
    let readerIdentity = ownerIdentity.child(.init(rawValue: "Reader[0]"))

    let runLoop = RunLoop(
      rootIdentity: rootIdentity,
      presentationSurface: RecordingTerminalHost(),
      inputReader: ScriptedInputReader(events: [] as [KeyPress]),
      signalReader: EmptySignalReader(),
      scheduler: FrameScheduler(),
      stateContainer: StateContainer(initialState: 0, invalidationIdentities: [rootIdentity]),
      focusTracker: FocusTracker(invalidationIdentities: [rootIdentity]),
      keyHandler: { _, _, _ in .ignored },
      viewBuilder: { state, _ in
        RunLoopInvalidationProbeRoot(state: state, recorder: recorder)
      }
    )
    // Render once so the content root node exists: the backstop resolves the
    // registered owner against the live graph (an owner with no live
    // ancestor falls back to the content root), and an unrendered graph
    // would misclassify the owner as unresolvable. Render BEFORE the
    // synthetic registration below — the commit republishes the action
    // registry and would wipe it.
    var renderedFrames = 0
    runLoop.scheduler.requestInvalidation(of: [rootIdentity])
    try runLoop.renderPendingFramesSync(renderedFrames: &renderedFrames)
    #expect(renderedFrames > 0)
    #expect(runLoop.renderer.hasLiveInvalidationTarget(for: ownerIdentity))

    runLoop.localActionRegistry.register(
      identity: actionIdentity,
      handler: { true },
      followUpInvalidationIdentity: ownerIdentity
    )

    // An action whose dispatch already requested an invalidation (its `@State`
    // write) skips the redundant owner-scope follow-up, sparing the owner's
    // disjoint descendants.
    let beforeInvalidating = runLoop.schedulerInvalidationRequestGeneration()
    runLoop.scheduler.requestInvalidation(of: [readerIdentity])
    runLoop.recordFollowUpInvalidation(
      for: actionIdentity,
      schedulerInvalidationGenerationBeforeDispatch: beforeInvalidating
    )
    #expect(!runLoop.postActionInvalidationIdentities.contains(ownerIdentity))

    // The set-equality accident (flip plan 2026-08-12-004 Stage 2): a dispatch
    // that re-requests an identity ALREADY pending leaves the pending SET
    // unchanged, but it did invalidate — the generation compare must skip the
    // follow-up where the set compare misfired it.
    runLoop.postActionInvalidationIdentities.removeAll()
    let beforeRepeat = runLoop.schedulerInvalidationRequestGeneration()
    runLoop.scheduler.requestInvalidation(of: [readerIdentity])
    runLoop.recordFollowUpInvalidation(
      for: actionIdentity,
      schedulerInvalidationGenerationBeforeDispatch: beforeRepeat
    )
    #expect(!runLoop.postActionInvalidationIdentities.contains(ownerIdentity))

    // Backstop: an action that requested nothing keeps the owner follow-up.
    runLoop.postActionInvalidationIdentities.removeAll()
    let beforeQuiet = runLoop.schedulerInvalidationRequestGeneration()
    runLoop.recordFollowUpInvalidation(
      for: actionIdentity,
      schedulerInvalidationGenerationBeforeDispatch: beforeQuiet
    )
    #expect(runLoop.postActionInvalidationIdentities.contains(ownerIdentity))
  }

  @MainActor
  @Test("standalone Link opens its destination on keyboard activation")
  func standaloneLinkOpensDestinationOnKeyboardActivation() async throws {
    let terminal = RecordingTerminalHost(
      surfaceSizeProvider: { .init(width: 20, height: 1) }
    )
    let recorder = LinkOpenRecorder()

    let result = try await runTerminalInputHarness(
      terminal: terminal,
      events: [
        .key(.return),
        .key(KeyPress(.character("c"), modifiers: .ctrl)),
      ],
      rootIdentity: testIdentity("StandaloneLinkRuntime"),
      terminalSize: .init(width: 20, height: 1),
      configureEnvironmentValues: { environmentValues in
        environmentValues.openLinkAction = OpenLinkAction { destination in
          recorder.record(destination)
          return true
        }
      },
      viewBuilder: {
        Link("Docs", destination: "https://example.com")
          .id(testIdentity("StandaloneLinkRuntime", "Link"))
      }
    )

    #expect(result.exitReason == .userExit(KeyPress(.character("c"), modifiers: .ctrl)))
    #expect(recorder.destinations == ["https://example.com"])
  }

  @MainActor
  @Test("inline links inside a Text view focus separately and open in order")
  func inlineLinksFocusSeparatelyAndOpenInOrder() async throws {
    let terminal = RecordingTerminalHost(
      surfaceSizeProvider: { .init(width: 24, height: 1) }
    )
    let recorder = LinkOpenRecorder()

    let result = try await runTerminalInputHarness(
      terminal: terminal,
      events: [
        .key(.return),
        .key(.tab),
        .key(.return),
        .key(KeyPress(.character("c"), modifiers: .ctrl)),
      ],
      rootIdentity: testIdentity("InlineLinkRuntime"),
      terminalSize: .init(width: 24, height: 1),
      configureEnvironmentValues: { environmentValues in
        environmentValues.openLinkAction = OpenLinkAction { destination in
          recorder.record(destination)
          return true
        }
      },
      viewBuilder: {
        Text(
          "\(Link("One", destination: "https://one.example")) \(Link("Two", destination: "https://two.example"))"
        )
      }
    )

    #expect(result.exitReason == .userExit(KeyPress(.character("c"), modifiers: .ctrl)))
    #expect(
      recorder.destinations == [
        "https://one.example",
        "https://two.example",
      ]
    )
  }

  @MainActor
  @Test("mouse activation opens links through the runtime action path")
  func mouseActivationOpensLinksThroughRuntimeActionPath() async throws {
    let rootIdentity = testIdentity("MouseLinkRuntime")
    let linkIdentity = testIdentity("MouseLinkRuntime", "Link")
    let terminalSize = CellSize(width: 20, height: 1)
    let view = Link("Docs", destination: "https://example.com")
      .id(linkIdentity)
    let rect = try #require(
      renderedInteractionRect(
        for: primaryRouteID(for: linkIdentity),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let terminal = RecordingTerminalHost(
      surfaceSizeProvider: { terminalSize }
    )
    let recorder = LinkOpenRecorder()
    let result = try await runTerminalInputHarness(
      terminal: terminal,
      events: [
        .mouse(.init(kind: .down(.primary), location: centerPoint(of: rect))),
        .mouse(.init(kind: .up(.primary), location: centerPoint(of: rect))),
        .key(KeyPress(.character("c"), modifiers: .ctrl)),
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      configureEnvironmentValues: { environmentValues in
        environmentValues.openLinkAction = OpenLinkAction { destination in
          recorder.record(destination)
          return true
        }
      },
      viewBuilder: {
        view
      }
    )

    #expect(result.exitReason == .userExit(KeyPress(.character("c"), modifiers: .ctrl)))
    #expect(recorder.destinations == ["https://example.com"])
  }

  @Test("reused interactive subtrees keep local handlers across selective dirty frames")
  func reusedInteractiveSubtreesReplayLocalHandlers() {
    let renderer = DefaultRenderer(
      layoutEngine: .init(cache: MeasurementCache())
    )
    let actionRegistry = LocalActionRegistry()
    let keyRegistry = LocalKeyHandlerRegistry()
    let recorder = ReusedHandlerRecorder()

    _ = renderer.render(
      ReusedHandlerRoot(recorder: recorder, dirtyLabel: "Dirty 0"),
      context: .init(
        identity: testIdentity("Root"),
        localActionRegistry: actionRegistry,
        localKeyHandlerRegistry: keyRegistry,
        applyEnvironmentValues: true
      )
    )

    #expect(actionRegistry.dispatch(identity: testIdentity("Root", "Harness[0]")))
    #expect(
      keyRegistry.dispatch(
        identity: testIdentity("Root", "Harness[0]"), keyPress: KeyPress(.return)))
    #expect(recorder.actionCount == 1)
    #expect(recorder.keyEvents == [.return])

    _ = renderer.render(
      ReusedHandlerRoot(recorder: recorder, dirtyLabel: "Dirty 1"),
      context: .init(
        identity: testIdentity("Root"),
        invalidatedIdentities: [testIdentity("Root", "Harness[1]")],
        localActionRegistry: actionRegistry,
        localKeyHandlerRegistry: keyRegistry,
        applyEnvironmentValues: true
      )
    )

    #expect(actionRegistry.dispatch(identity: testIdentity("Root", "Harness[0]")))
    #expect(
      keyRegistry.dispatch(identity: testIdentity("Root", "Harness[0]"), keyPress: KeyPress(.space))
    )
    #expect(recorder.actionCount == 2)
    #expect(recorder.keyEvents == [.return, .space])
  }

  @MainActor
  @Test(
    "scripted lifecycle input cancellation releases its entry wait without emitting input",
    arguments: [false, true]
  )
  func scriptedLifecycleInputCancellationReleasesEntryWait(cancelBeforeStart: Bool) async {
    let recorder = RuntimeLifecycleRecorder()
    let entryWaitRegistered = AsyncEvent()
    let waitResult = LockedBox<Bool?>(nil)
    let delivered = LockedBox<[Int]>([])
    let finishCalls = LockedBox(0)
    let script = runFrameGatedScript(
      [TimedRuntimeEvent(value: 1)],
      frameSignal: MainActorConditionSignal(),
      frameCount: { 1 },
      beforeEvents: {
        let observed = await recorder.waitForEvent(
          "taskStart:never",
          onWaiting: { entryWaitRegistered.fire() }
        )
        waitResult.withLock { $0 = observed }
      },
      yield: { value in delivered.withLock { $0.append(value) } },
      finish: { finishCalls.withLock { $0 += 1 } }
    )

    if !cancelBeforeStart {
      await entryWaitRegistered.wait()
    }
    script.cancel()
    await script.value

    #expect(waitResult.value == false)
    #expect(delivered.value.isEmpty)
    #expect(finishCalls.value == 1)
  }

  @MainActor
  @Test("run loop applies lifecycle callbacks only after a frame is committed")
  func runLoopAppliesLifecycleCallbacksOnlyAfterCommit() async throws {
    let recorder = RuntimeLifecycleRecorder()
    let terminal = RecordingTerminalHost(
      presentObserver: {
        recorder.recordAppearCountAtPresent()
      }
    )

    let result = try await makeLifecycleRuntimeHarness(
      terminal: terminal,
      recorder: recorder,
      focusable: true,
      events: [
        .init(value: KeyPress(.character("c"), modifiers: .ctrl))
      ]
    )

    #expect(result.exitReason == .userExit(KeyPress(.character("c"), modifiers: .ctrl)))
    #expect(terminal.frames.count == 1)
    #expect(recorder.appearCountsAtPresent == [0])
    #expect(recorder.events(matchingPrefix: "appear:").count == 1)
  }

  @MainActor
  @Test(
    "run loop consumes lifecycle deltas and previous disappear handlers across committed frames")
  func runLoopConsumesLifecycleDeltasAcrossCommittedFrames() async throws {
    let recorder = RuntimeLifecycleRecorder()
    let terminal = RecordingTerminalHost()

    let result = try await makeLifecycleRuntimeHarness(
      terminal: terminal,
      recorder: recorder,
      events: [
        .init(value: KeyPress(.character("t"))),
        .init(value: KeyPress(.character("c"), modifiers: .ctrl)),
      ]
    )

    #expect(result.exitReason == .userExit(KeyPress(.character("c"), modifiers: .ctrl)))
    #expect(result.finalState.showChild == false)
    #expect(await recorder.waitForEvent("taskStart:\(lifecycleProbeIdentity)"))
    #expect(await recorder.waitForEvent("disappear:\(lifecycleProbeIdentity)"))
    #expect(await recorder.waitForEvent("taskCancel:\(lifecycleProbeIdentity)"))
    #expect(
      recorder.events(matchingPrefix: "appear:") == [
        "appear:\(lifecycleProbeIdentity)"
      ])
  }

  @MainActor
  @Test("run loop cancels lifecycle tasks on quit key")
  func runLoopCancelsLifecycleTasksOnQuitKey() async throws {
    let recorder = RuntimeLifecycleRecorder()

    let result = try await makeLifecycleRuntimeHarness(
      terminal: RecordingTerminalHost(),
      recorder: recorder,
      events: [
        .init(value: KeyPress(.character("c"), modifiers: .ctrl))
      ]
    )

    #expect(result.exitReason == .userExit(KeyPress(.character("c"), modifiers: .ctrl)))
    #expect(await recorder.waitForEvent("taskCancel:\(lifecycleProbeIdentity)"))
  }

  @MainActor
  @Test("run loop cancels lifecycle tasks on ctrl-c")
  func runLoopCancelsLifecycleTasksOnCtrlC() async throws {
    let recorder = RuntimeLifecycleRecorder()

    let result = try await makeLifecycleRuntimeHarness(
      terminal: RecordingTerminalHost(),
      recorder: recorder,
      events: [
        .init(value: KeyPress(.character("c"), modifiers: .ctrl))
      ]
    )

    #expect(result.exitReason == .userExit(KeyPress(.character("c"), modifiers: .ctrl)))
    #expect(await recorder.waitForEvent("taskCancel:\(lifecycleProbeIdentity)"))
  }

  @MainActor
  @Test("run loop cancels lifecycle tasks when input ends")
  func runLoopCancelsLifecycleTasksWhenInputEnds() async throws {
    let recorder = RuntimeLifecycleRecorder()

    let result = try await makeLifecycleRuntimeHarness(
      terminal: RecordingTerminalHost(),
      recorder: recorder,
      events: [] as [TimedRuntimeEvent<KeyPress>]
    )

    #expect(result.exitReason == .inputEnded)
    #expect(await recorder.waitForEvent("taskCancel:\(lifecycleProbeIdentity)"))
  }

  @MainActor
  @Test("run loop cancels lifecycle tasks on signal exit")
  func runLoopCancelsLifecycleTasksOnSignalExit() async throws {
    let recorder = RuntimeLifecycleRecorder()

    let result = try await makeLifecycleRuntimeHarness(
      terminal: RecordingTerminalHost(),
      recorder: recorder,
      events: [] as [TimedRuntimeEvent<KeyPress>],
      signals: [
        .init(value: "SIGTERM")
      ]
    )

    #expect(result.exitReason == .signal("SIGTERM"))
    #expect(await recorder.waitForEvent("taskCancel:\(lifecycleProbeIdentity)"))
  }

  @MainActor
  @Test("app runtime rerenders on SIGWINCH without exiting")
  func appRuntimeRerendersOnSIGWINCHWithoutExiting() async throws {
    let initialSize = CellSize(width: 24, height: 6)
    let resizedSize = CellSize(width: 32, height: 8)
    var currentSize = initialSize
    var appliedResize = false
    var presentationCount = 0
    let quitGate = AsyncEventGate()

    let terminal = RecordingTerminalHost(
      surfaceSizeProvider: { currentSize },
      presentObserver: {
        presentationCount += 1
        if !appliedResize {
          appliedResize = true
          currentSize = resizedSize
        } else if presentationCount >= 2 {
          Task {
            await quitGate.open()
          }
        }
      }
    )

    let result = try await runTestSceneSession(
      scene: WindowGroup("Resize Window") {
        Text("Resize")
      },
      sessionName: "InteractiveRuntimeTests.ResizeWindow",
      presentationSurface: terminal,
      inputReader: GateInputReader(
        gate: quitGate, event: KeyPress(.character("c"), modifiers: .ctrl)),
      signalReader: TimedSignalReader(
        signals: [
          .init(value: "SIGWINCH")
        ],
        frameSignal: terminal.frameSignal,
        frameCount: { terminal.frames.count }
      )
    )

    #expect(result.exitReason == .userExit(KeyPress(.character("c"), modifiers: .ctrl)))
    #expect(result.renderedFrames == 2)
    #expect(terminal.presentedSurfaceSizes == [initialSize, resizedSize])
  }

  @MainActor
  @Test("literal tab overflow updates on SIGWINCH without requiring additional input")
  func literalTabOverflowUpdatesOnSIGWINCHWithoutAdditionalInput() async throws {
    let initialSize = CellSize(width: 40, height: 8)
    let resizedSize = CellSize(width: 24, height: 8)
    var currentSize = initialSize
    var appliedResize = false
    var presentationCount = 0
    let quitGate = AsyncEventGate()

    let terminal = RecordingTerminalHost(
      surfaceSizeProvider: { currentSize },
      presentObserver: {
        presentationCount += 1
        if !appliedResize {
          appliedResize = true
          currentSize = resizedSize
        } else if presentationCount >= 2 {
          Task {
            await quitGate.open()
          }
        }
      }
    )

    let result = try await runTestSceneSession(
      scene: WindowGroup("Literal Tab Resize") {
        SigwinchLiteralTabOverflowFixture()
      },
      sessionName: "InteractiveRuntimeTests.LiteralTabResize",
      presentationSurface: terminal,
      inputReader: GateInputReader(
        gate: quitGate, event: KeyPress(.character("c"), modifiers: .ctrl)),
      signalReader: TimedSignalReader(
        signals: [
          .init(value: "SIGWINCH")
        ],
        frameSignal: terminal.frameSignal,
        frameCount: { terminal.frames.count }
      )
    )

    let firstFrame = try #require(terminal.frames.first)
    let secondFrame = try #require(terminal.frames.last)

    #expect(result.exitReason == .userExit(KeyPress(.character("c"), modifiers: .ctrl)))
    #expect(result.renderedFrames == 2)
    #expect(terminal.presentedSurfaceSizes == [initialSize, resizedSize])
    #expect(firstFrame.contains("▾") == false)
    #expect(secondFrame.contains("▾"))
    #expect(secondFrame.contains("…") == false)
  }

  @MainActor
  @Test("toast auto-dismiss rerenders without additional input")
  func toastAutoDismissRerendersWithoutAdditionalInput() async throws {
    let terminalSize = CellSize(width: 32, height: 8)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("ToastRuntimeRoot")
    let stateContainer = StateContainer(
      initialState: 0,
      invalidationIdentities: [rootIdentity]
    )
    let quitGate = AsyncEventGate()
    let progressProbe = RunLoopProgressProbe()
    let runLoop = RunLoop(
      rootIdentity: rootIdentity,
      presentationSurface: terminal,
      inputReader: GateInputReader(
        gate: quitGate, event: KeyPress(.character("c"), modifiers: .ctrl)),
      signalReader: EmptySignalReader(),
      scheduler: FrameScheduler(),
      stateContainer: stateContainer,
      focusTracker: FocusTracker(
        invalidationIdentities: [rootIdentity]
      ),
      proposal: .init(width: terminalSize.width, height: terminalSize.height),
      viewBuilder: { _, _ in
        ToastAutoDismissHarnessView(terminalSize: terminalSize)
      }
    )
    runLoop.progressProbe = progressProbe
    let runTask = Task {
      try await runLoop.run()
    }

    var nextProgressSequence: UInt64 = 0
    var committedDismissalFrame: RunLoopProgressEvent?
    while committedDismissalFrame == nil {
      let minimumSequence = nextProgressSequence
      // `frameCommitted` is itself the awaitable signal — it suspends until a
      // committed frame matches the predicate, so no timeout wrapper is needed.
      let event = await progressProbe.frameCommitted { event in
        event.sequence >= minimumSequence
      }
      nextProgressSequence = event.sequence &+ 1
      if terminal.frames.count >= 2,
        !(terminal.frames.last ?? "").contains("Action performed")
      {
        committedDismissalFrame = event
      }
    }
    let dismissalFrame = try #require(committedDismissalFrame)
    await quitGate.open()
    let result = try await runTask.value

    let firstFrame = try #require(terminal.frames.first)
    let lastFrame = try #require(terminal.frames.last)

    #expect(result.exitReason == .userExit(KeyPress(.character("c"), modifiers: .ctrl)))
    #expect(dismissalFrame.kind == .frameCommitted)
    #expect(result.renderedFrames >= 2)
    #expect(firstFrame.contains("Action performed"))
    #expect(!lastFrame.contains("Action performed"))
  }

  @MainActor
  @Test("the progress probe tells the end of a drain pass from an idle run loop")
  func progressProbeTellsDrainPassEndFromIdle() async throws {
    let terminalSize = CellSize(width: 32, height: 8)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("IdleProbeRuntimeRoot")
    let quitGate = AsyncEventGate()
    let scheduler = FrameScheduler()
    let progressProbe = RunLoopProgressProbe()
    let runLoop = RunLoop(
      rootIdentity: rootIdentity,
      presentationSurface: terminal,
      inputReader: GateInputReader(
        gate: quitGate, event: KeyPress(.character("c"), modifiers: .ctrl)),
      signalReader: EmptySignalReader(),
      scheduler: scheduler,
      stateContainer: StateContainer(initialState: 0, invalidationIdentities: [rootIdentity]),
      focusTracker: FocusTracker(invalidationIdentities: [rootIdentity]),
      proposal: .init(width: terminalSize.width, height: terminalSize.height),
      viewBuilder: { _, _ in Text("Idle") }
    )
    runLoop.progressProbe = progressProbe
    let runTask = Task {
      try await runLoop.run()
    }

    // Start-up presents one frame and leaves nothing armed: a drain pass
    // ended, and then the run loop is idle.
    try await waitUntil("the first idle event") {
      progressProbe.events.contains { $0.kind == .runLoopIdle }
    }
    let firstIdle = try #require(progressProbe.events.first { $0.kind == .runLoopIdle })
    let startUp = progressProbe.events.filter { $0.sequence < firstIdle.sequence }
    #expect(startUp.contains { $0.kind == .frameCommitted })
    #expect(startUp.contains { $0.kind == .drainPassEnded })
    var now = MonotonicInstant.now()
    #expect(scheduler.nextWakeInstant(after: now) == nil)
    #expect(!scheduler.hasPendingFrame(at: now))

    // A frame is due now, and a deadline is armed far ahead. The pass that
    // renders the frame ends, but the run loop is not idle: it has a wake
    // armed.
    let idleEvents = progressProbe.events.filter { $0.kind == .runLoopIdle }.count
    scheduler.requestDeadline(MonotonicInstant.now().advanced(by: .seconds(600)))
    scheduler.requestInvalidation(of: [rootIdentity])
    try await waitUntil("the pass that renders the invalidation") {
      progressProbe.events.contains {
        $0.kind == .drainPassEnded && $0.sequence > firstIdle.sequence
      }
    }
    now = MonotonicInstant.now()
    #expect(scheduler.nextWakeInstant(after: now) != nil)
    #expect(!scheduler.hasPendingFrame(at: now))
    #expect(progressProbe.events.filter { $0.kind == .runLoopIdle }.count == idleEvents)

    await quitGate.open()
    let result = try await valueWithTimeout { try await runTask.value }
    #expect(result.exitReason == .userExit(KeyPress(.character("c"), modifiers: .ctrl)))
    #expect(progressProbe.events.filter { $0.kind == .runLoopIdle }.count == idleEvents)
  }

  @MainActor
  @Test("imperative presentation handle mutations invalidate and render on the next frame")
  func imperativePresentationHandleMutationRerendersOnNextFrame() async throws {
    let terminalSize = CellSize(width: 40, height: 10)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("ImperativePresentationRuntimeRoot")
    let stateContainer = StateContainer(
      initialState: 0,
      invalidationIdentities: [rootIdentity]
    )
    let runLoop = RunLoop(
      rootIdentity: rootIdentity,
      presentationSurface: terminal,
      inputReader: GateInputReader(
        gate: AsyncEventGate(), event: KeyPress(.character("c"), modifiers: .ctrl)),
      signalReader: TimedSignalReader(
        signals: [
          .init(value: "SIGTERM")
        ],
        frameSignal: terminal.frameSignal,
        frameCount: { terminal.frames.count }
      ),
      scheduler: FrameScheduler(),
      stateContainer: stateContainer,
      focusTracker: FocusTracker(
        invalidationIdentities: [rootIdentity]
      ),
      proposal: .init(width: terminalSize.width, height: terminalSize.height),
      viewBuilder: { _, _ in
        ImperativeAlertPresentationHarnessView(terminalSize: terminalSize)
      }
    )
    let result = try await runLoop.run()

    let firstFrame = try #require(terminal.frames.first)
    let lastFrame = try #require(terminal.frames.last)

    #expect(result.exitReason == .signal("SIGTERM"))
    #expect(result.renderedFrames == 2)
    #expect(!firstFrame.contains("Imperative alert"))
    #expect(lastFrame.contains("Imperative alert"))
  }

  @MainActor
  @Test("mouse input updates built-in controls through click drag and wheel paths")
  func mouseInputUpdatesBuiltInControls() async throws {
    let box = MouseControlBox()
    let terminalSize = CellSize(width: 72, height: 48)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("MouseFixture")
    let view = mouseControlFixture(box: box)

    let buttonRect = try #require(
      renderedInteractionRect(
        for: primaryRouteID(for: testIdentity("MouseFixture", "Button")),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )
    let stepperRootRect = try #require(
      renderedInteractionRect(
        for: primaryRouteID(for: testIdentity("MouseFixture", "Stepper")),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )
    let stepperIncrementRect = try #require(
      renderedInteractionRect(
        for: primaryRouteID(
          for: stepperIncrementIdentity(for: testIdentity("MouseFixture", "Stepper"))
        ),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )
    let sliderTrackRect = try #require(
      renderedInteractionRect(
        for: primaryRouteID(
          for: sliderTrackIdentity(for: testIdentity("MouseFixture", "Slider"))
        ),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )
    let pickerRootRect = try #require(
      renderedInteractionRect(
        for: primaryRouteID(for: testIdentity("MouseFixture", "Picker")),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )
    let pickerOptionRect = try #require(
      renderedInteractionRect(
        for: primaryRouteID(
          for: pickerOptionIdentity(for: testIdentity("MouseFixture", "Picker"), index: 2)
        ),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )
    let listRootRect = try #require(
      renderedInteractionRect(
        for: primaryRouteID(for: testIdentity("MouseFixture", "List")),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )
    let listRowRect = try #require(
      renderedInteractionRect(
        for: primaryRouteID(
          for: listRowIdentity(for: testIdentity("MouseFixture", "List"), rowIndex: 2)
        ),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )
    let tableRootRect = try #require(
      renderedInteractionRect(
        for: primaryRouteID(for: testIdentity("MouseFixture", "Table")),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )
    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: testIdentity("MouseFixture", "Scroll"),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )
    let fieldRect = try #require(
      renderedInteractionRect(
        for: primaryRouteID(for: testIdentity("MouseFixture", "Field")),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    _ = try await runTerminalInputHarness(
      terminal: terminal,
      events: [
        .mouse(.init(kind: .down(.primary), location: centerPoint(of: buttonRect))),
        .mouse(.init(kind: .up(.primary), location: centerPoint(of: buttonRect))),
        .mouse(
          .init(kind: .scrolled(deltaX: 0, deltaY: -1), location: centerPoint(of: stepperRootRect))),
        .mouse(.init(kind: .down(.primary), location: centerPoint(of: stepperIncrementRect))),
        .mouse(.init(kind: .up(.primary), location: centerPoint(of: stepperIncrementRect))),
        .mouse(.init(kind: .down(.primary), location: leadingPoint(of: sliderTrackRect))),
        .mouse(.init(kind: .dragged(.primary), location: trailingPoint(of: sliderTrackRect))),
        .mouse(.init(kind: .up(.primary), location: trailingPoint(of: sliderTrackRect))),
        .mouse(
          .init(kind: .scrolled(deltaX: 0, deltaY: -1), location: centerPoint(of: pickerRootRect))),
        .mouse(.init(kind: .down(.primary), location: centerPoint(of: pickerOptionRect))),
        .mouse(.init(kind: .up(.primary), location: centerPoint(of: pickerOptionRect))),
        .mouse(
          .init(kind: .scrolled(deltaX: 0, deltaY: 1), location: centerPoint(of: listRootRect))),
        .mouse(.init(kind: .down(.primary), location: centerPoint(of: listRowRect))),
        .mouse(.init(kind: .up(.primary), location: centerPoint(of: listRowRect))),
        .mouse(
          .init(kind: .scrolled(deltaX: 0, deltaY: 1), location: centerPoint(of: tableRootRect))),
        .mouse(.init(kind: .scrolled(deltaX: 0, deltaY: 1), location: centerPoint(of: scrollRect))),
        .mouse(.init(kind: .down(.primary), location: centerPoint(of: fieldRect))),
        .mouse(.init(kind: .up(.primary), location: centerPoint(of: fieldRect))),
        .key(.character("A")),
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )

    #expect(box.buttonTaps == 1)
    #expect(box.stepperValue == 3)
    #expect(box.sliderValue == 10)
    #expect(box.pickerSelection == 3)
    #expect(box.listSelection == 2 || box.listSelection == 3)
    // The table leg is wheel-only, and since scroll-currency S1 the wheel over
    // a collection moves its window and leaves the selection alone. The list
    // leg above still lands on a row because it clicks one after wheeling.
    #expect(box.tableSelection == 1)
    #expect(box.scrollPosition.y == 1)
    #expect(box.text == "A")
  }

  @MainActor
  @Test("mouse click on a ScrollView indicator jumps scrolling to that location")
  func mouseClickOnScrollIndicatorJumpsToLocation() async throws {
    let box = MouseControlBox()
    let terminalSize = CellSize(width: 16, height: 8)
    let rootIdentity = testIdentity("ScrollIndicatorClickFixture")
    let view =
      ScrollView(
        .vertical,
        position: .init(
          get: { box.scrollPosition },
          set: { box.scrollPosition = $0 }
        )
      ) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<10) { index in
            Text("Row \(index)")
          }
        }
      }
      .id(testIdentity("ScrollIndicatorClickFixture", "Scroll"))
      .frame(width: 10, height: 5, alignment: .topLeading)

    let indicatorRect = try #require(
      renderedInteractionRect(
        for: primaryRouteID(
          for: verticalScrollIndicatorIdentity(
            for: testIdentity("ScrollIndicatorClickFixture", "Scroll")
          )
        ),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    _ = try await runTerminalInputHarness(
      terminal: RecordingTerminalHost(surfaceSizeProvider: { terminalSize }),
      events: [
        .mouse(.init(kind: .down(.primary), location: bottomPoint(of: indicatorRect))),
        .mouse(.init(kind: .up(.primary), location: bottomPoint(of: indicatorRect))),
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )

    #expect(box.scrollPosition.y == 5)
  }

  @MainActor
  @Test("mouse drag on a ScrollView indicator tracks the dragged scroll position")
  func mouseDragOnScrollIndicatorTracksDraggedPosition() async throws {
    let box = MouseControlBox()
    let terminalSize = CellSize(width: 16, height: 8)
    let rootIdentity = testIdentity("ScrollIndicatorDragFixture")
    let view =
      ScrollView(
        .vertical,
        position: .init(
          get: { box.scrollPosition },
          set: { box.scrollPosition = $0 }
        )
      ) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<10) { index in
            Text("Row \(index)")
          }
        }
      }
      .id(testIdentity("ScrollIndicatorDragFixture", "Scroll"))
      .frame(width: 10, height: 5, alignment: .topLeading)

    let indicatorRect = try #require(
      renderedInteractionRect(
        for: primaryRouteID(
          for: verticalScrollIndicatorIdentity(
            for: testIdentity("ScrollIndicatorDragFixture", "Scroll")
          )
        ),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    _ = try await runTerminalInputHarness(
      terminal: RecordingTerminalHost(surfaceSizeProvider: { terminalSize }),
      events: [
        .mouse(.init(kind: .down(.primary), location: topPoint(of: indicatorRect))),
        .mouse(.init(kind: .dragged(.primary), location: centerPoint(of: indicatorRect))),
        .mouse(.init(kind: .up(.primary), location: centerPoint(of: indicatorRect))),
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )

    #expect(box.scrollPosition.y == 3)
  }

  @MainActor
  @Test("focusing an offscreen ScrollView descendant scrolls to the minimum visible offset")
  func focusingOffscreenScrollViewDescendantScrollsToMinimumVisibleOffset() throws {
    final class ScrollBox {
      var position = ScrollCellOffset.zero
    }

    let terminalSize = CellSize(width: 20, height: 8)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("FocusDrivenScrollFixture")
    let scrollIdentity = testIdentity("FocusDrivenScrollFixture", "Scroll")
    let scheduler = FrameScheduler()
    let focusTracker = FocusTracker(invalidationIdentities: [rootIdentity])
    let box = ScrollBox()

    func rowIdentity(_ index: Int) -> Identity {
      testIdentity("FocusDrivenScrollFixture", "Scroll", "Row\(index)")
    }

    let view =
      ScrollView(
        .vertical,
        position: Binding(
          get: { box.position },
          set: { box.position = $0 }
        )
      ) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<8) { index in
            Button("Row \(index)") {}
              .id(rowIdentity(index))
          }
        }
      }.scrollIndicators(.hidden)
      .id(scrollIdentity)
      .frame(width: 10, height: 3, alignment: .topLeading)

    var environmentValues = EnvironmentValues()
    environmentValues.terminalAppearance = terminal.appearance
    environmentValues.terminalSize = terminalSize

    let runLoop = RunLoop(
      rootIdentity: rootIdentity,
      presentationSurface: terminal,
      terminalInputReader: ScriptedTerminalInputReader(events: []),
      signalReader: EmptySignalReader(),
      scheduler: scheduler,
      stateContainer: StateContainer(
        initialState: 0,
        invalidationIdentities: [rootIdentity]
      ),
      focusTracker: focusTracker,
      environmentValues: environmentValues,
      proposal: .init(width: terminalSize.width, height: terminalSize.height),
      viewBuilder: { _, _ in
        view
      }
    )

    scheduler.requestInvalidation(of: [rootIdentity])
    var renderedFrames = 0
    try runLoop.renderPendingFramesSync(renderedFrames: &renderedFrames)
    #expect(box.position == .zero)
    #expect((terminal.frames.last ?? "").contains("Row 0"))
    #expect(!(terminal.frames.last ?? "").contains("Row 5"))

    #expect(focusTracker.setFocus(to: rowIdentity(5)))
    scheduler.requestInvalidation(of: [rootIdentity])
    try runLoop.renderPendingFramesSync(renderedFrames: &renderedFrames)

    #expect(box.position == .init(x: 0, y: 3))
    #expect(!(terminal.frames.last ?? "").contains("Row 0"))
    #expect((terminal.frames.last ?? "").contains("Row 5"))
  }

  @MainActor
  @Test("ScrollView without an explicit position binding manages keyboard scrolling internally")
  func scrollViewWithoutExplicitPositionHandlesKeyboardScrolling() async throws {
    let terminalSize = CellSize(width: 20, height: 8)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("ImplicitKeyboardScrollFixture")
    let view =
      VStack(alignment: .leading, spacing: 1) {
        Button("Focus") {}
          .id(testIdentity("ImplicitKeyboardScrollFixture", "Button"))

        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<6) { index in
              Text("Key \(index)")
            }
          }
        }
        .id(testIdentity("ImplicitKeyboardScrollFixture", "Scroll"))
        .frame(width: 10, height: 3, alignment: .topLeading)
      }
      .frame(width: terminalSize.width, height: terminalSize.height, alignment: .topLeading)

    let result = try await runTerminalInputHarness(
      terminal: terminal,
      events: [
        .key(.tab),
        .key(.arrowDown),
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )

    #expect(result.exitReason == .inputEnded)
    let firstFrame = try #require(terminal.frames.first)
    let lastFrame = try #require(terminal.frames.last)
    #expect(firstFrame.contains("Key 0"))
    #expect(!lastFrame.contains("Key 0"))
    #expect(lastFrame.contains("Key 1"))
    #expect(lastFrame.contains("Key 3"))
  }

  @MainActor
  @Test("ScrollView without an explicit position binding manages pointer scrolling internally")
  func scrollViewWithoutExplicitPositionHandlesPointerScrolling() async throws {
    let terminalSize = CellSize(width: 20, height: 8)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("ImplicitPointerScrollFixture")
    let view =
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<10) { index in
            Text("Mouse \(index)")
          }
        }
      }
      .id(testIdentity("ImplicitPointerScrollFixture", "Scroll"))
      .frame(width: 10, height: 5, alignment: .topLeading)

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: testIdentity("ImplicitPointerScrollFixture", "Scroll"),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )
    let indicatorRect = try #require(
      renderedInteractionRect(
        for: primaryRouteID(
          for: verticalScrollIndicatorIdentity(
            for: testIdentity("ImplicitPointerScrollFixture", "Scroll")
          )
        ),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let result = try await runTerminalInputHarness(
      terminal: terminal,
      events: [
        .mouse(.init(kind: .scrolled(deltaX: 0, deltaY: 1), location: centerPoint(of: scrollRect))),
        .mouse(.init(kind: .down(.primary), location: bottomPoint(of: indicatorRect))),
        .mouse(.init(kind: .up(.primary), location: bottomPoint(of: indicatorRect))),
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )

    #expect(result.exitReason == .inputEnded)
    let firstFrame = try #require(terminal.frames.first)
    let lastFrame = try #require(terminal.frames.last)
    #expect(firstFrame.contains("Mouse 0"))
    #expect(!lastFrame.contains("Mouse 0"))
    #expect(lastFrame.contains("Mouse 5"))
    #expect(lastFrame.contains("Mouse 9"))
  }

  @MainActor
  @Test("ScrollView body drag pans the content so it follows the pointer")
  func scrollViewBodyDragPansContent() async throws {
    let terminalSize = CellSize(width: 20, height: 8)
    let terminal = RecordingTerminalHost(
      surfaceSizeProvider: { terminalSize },
      pointerInputCapabilities: panningPointerCapabilities
    )
    let rootIdentity = testIdentity("BodyPanFixture")
    let view =
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<10) { index in
            Text("Pan \(index)")
          }
        }
      }
      .id(testIdentity("BodyPanFixture", "Scroll"))
      .frame(width: 10, height: 5, alignment: .topLeading)

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: testIdentity("BodyPanFixture", "Scroll"),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    // Press on the scroll body, then drag the finger upward (bottom → top).
    // Direct manipulation: dragging up pushes content up, revealing later rows.
    let result = try await runTerminalInputHarness(
      terminal: terminal,
      events: [
        .mouse(.init(kind: .down(.primary), location: bottomPoint(of: scrollRect))),
        .mouse(.init(kind: .dragged(.primary), location: topPoint(of: scrollRect))),
        .mouse(.init(kind: .up(.primary), location: topPoint(of: scrollRect))),
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )

    #expect(result.exitReason == .inputEnded)
    let firstFrame = try #require(terminal.frames.first)
    let lastFrame = try #require(terminal.frames.last)
    #expect(firstFrame.contains("Pan 0"))
    // A 4-cell upward drag scrolls the viewport down by 4 rows, so the top rows
    // scroll out of view and later rows appear.
    #expect(!lastFrame.contains("Pan 0"))
    #expect(lastFrame.contains("Pan 4"))
  }

  @MainActor
  @Test(
    "Every reduced-motion source releases a pan without a fling",
    arguments: ["launch", "host", "view", "stable"])
  func scrollViewFlickSuppressedUnderReducedMotion(policy: String) throws {
    final class Box { var position = ScrollCellOffset.zero }
    let terminalSize = CellSize(width: 20, height: 12)
    let rootIdentity = testIdentity("FlingReducedFixture")
    let scrollID = testIdentity("FlingReducedFixture", "Scroll")
    let box = Box()
    @MainActor func makeView() -> some View {
      ScrollView(
        .vertical,
        position: Binding(get: { box.position }, set: { box.position = $0 })
      ) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<200) { index in
            Text("Row \(index)")
          }
        }
      }
      .transformEnvironment(\.accessibilityReduceMotion) { value in
        if policy == "view" { value = true }
      }
      .id(scrollID)
      .frame(width: 12, height: 6, alignment: .topLeading)
    }

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: scrollID,
        in: makeView(),
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let t0 = MonotonicInstant.now()
    let clock = VirtualFrameClock(t0)
    let terminal = RecordingTerminalHost(
      surfaceSizeProvider: { terminalSize }, pointerInputCapabilities: panningPointerCapabilities)
    terminal.accessibilityPreferences.reduceMotion = policy == "host"
    let runLoop = try mountedMomentumRunLoop(
      terminalSize: terminalSize,
      rootIdentity: rootIdentity,
      motion: policy == "launch" ? .reduced : .normal,
      stableOutput: policy == "stable",
      clock: clock,
      terminal: terminal,
      viewBuilder: makeView
    )

    var frames = 0
    let bottom = bottomPoint(of: scrollRect)
    let top = topPoint(of: scrollRect)
    _ = runLoop.handle(
      .input(.mouse(.init(kind: .down(.primary), location: bottom, timestamp: t0))))
    try runLoop.renderPendingFramesSync(renderedFrames: &frames)
    let tDrag = t0.advanced(by: .milliseconds(16))
    _ = runLoop.handle(
      .input(.mouse(.init(kind: .dragged(.primary), location: top, timestamp: tDrag))))
    try runLoop.renderPendingFramesSync(renderedFrames: &frames)
    let tUp = t0.advanced(by: .milliseconds(24))
    _ = runLoop.handle(.input(.mouse(.init(kind: .up(.primary), location: top, timestamp: tUp))))
    try runLoop.renderPendingFramesSync(renderedFrames: &frames)

    let offsetAtRelease = box.position.y
    #expect(offsetAtRelease > 0)  // the drag still pans under reduced motion
    #expect(!runLoop.scrollMomentum.hasActiveMomentum)  // but no fling is armed

    // Stepping the clock changes nothing — there is no momentum to decay.
    clock.now = tUp
    for _ in 0..<20 {
      clock.now = clock.now.advanced(by: .milliseconds(33))
      try runLoop.renderPendingFramesSync(renderedFrames: &frames)
    }
    #expect(box.position.y == offsetAtRelease)
  }

  @Test(
    "Live host and subtree motion changes stop an active fling without replay",
    arguments: [false, true])
  func liveReducedMotionStopsMomentum(subtree: Bool) throws {
    final class Box {
      var position = ScrollCellOffset.zero
      var reduced = false
    }
    let box = Box()
    let size = CellSize(width: 20, height: 12)
    let root = testIdentity("LiveMotion")
    let clock = VirtualFrameClock(.now())
    let terminal = RecordingTerminalHost(
      surfaceSizeProvider: { size }, pointerInputCapabilities: panningPointerCapabilities)
    terminal.accessibilityPreferences.reduceMotion = false
    let runLoop = try mountedMomentumRunLoop(
      terminalSize: size, rootIdentity: root, clock: clock, terminal: terminal
    ) {
      ScrollView(.vertical, position: Binding(get: { box.position }, set: { box.position = $0 })) {
        VStack(spacing: 0) { ForEach(0..<200) { Text("Row \($0)") } }
      }
      .transformEnvironment(\.accessibilityReduceMotion) { value in
        if subtree { value = box.reduced }
      }
      .frame(width: 12, height: 6)
    }
    let route = try #require(runLoop.routingSemanticSnapshot.scrollRoutes.first)
    #expect(
      runLoop.scrollMomentum.begin(
        identity: route.identity, offsetVelocity: .init(dx: 0, dy: 60),
        canScrollX: false, canScrollY: true, now: clock.now))
    runLoop.scheduler.requestDeadline(clock.now.advanced(by: .milliseconds(33)))
    var frames = 0
    clock.now = clock.now.advanced(by: .milliseconds(33))
    try runLoop.renderPendingFramesSync(renderedFrames: &frames)
    #expect(box.position.y > 0)
    #expect(runLoop.scrollMomentum.hasActiveMomentum)
    let stoppedPosition = box.position
    if subtree { box.reduced = true } else { terminal.accessibilityPreferences.reduceMotion = true }
    runLoop.scheduler.requestInvalidation(of: [root])
    try runLoop.renderPendingFramesSync(renderedFrames: &frames)
    #expect(!runLoop.scrollMomentum.hasActiveMomentum)
    #expect(box.position == stoppedPosition)
    box.reduced = false
    terminal.accessibilityPreferences.reduceMotion = false
    runLoop.scheduler.requestInvalidation(of: [root])
    clock.now = clock.now.advanced(by: .seconds(1))
    try runLoop.renderPendingFramesSync(renderedFrames: &frames)
    #expect(box.position == stoppedPosition)
    #expect(!runLoop.scrollMomentum.hasActiveMomentum)
  }

  @MainActor
  @Test("A fresh press during a fling stops it where it is (touch-to-stop)")
  func scrollViewFlickStoppedByPress() throws {
    final class Box { var position = ScrollCellOffset.zero }
    let terminalSize = CellSize(width: 20, height: 12)
    let rootIdentity = testIdentity("FlingStopFixture")
    let scrollID = testIdentity("FlingStopFixture", "Scroll")
    let box = Box()
    @MainActor func makeView() -> some View {
      ScrollView(
        .vertical,
        position: Binding(get: { box.position }, set: { box.position = $0 })
      ) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<200) { index in
            Text("Row \(index)")
          }
        }
      }
      .id(scrollID)
      .frame(width: 12, height: 6, alignment: .topLeading)
    }

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: scrollID,
        in: makeView(),
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let t0 = MonotonicInstant.now()
    let clock = VirtualFrameClock(t0)
    let runLoop = try mountedMomentumRunLoop(
      terminalSize: terminalSize,
      rootIdentity: rootIdentity,
      clock: clock,
      viewBuilder: makeView
    )

    var frames = 0
    let bottom = bottomPoint(of: scrollRect)
    let top = topPoint(of: scrollRect)
    let center = centerPoint(of: scrollRect)
    _ = runLoop.handle(
      .input(.mouse(.init(kind: .down(.primary), location: bottom, timestamp: t0))))
    try runLoop.renderPendingFramesSync(renderedFrames: &frames)
    let tDrag = t0.advanced(by: .milliseconds(16))
    _ = runLoop.handle(
      .input(.mouse(.init(kind: .dragged(.primary), location: top, timestamp: tDrag))))
    try runLoop.renderPendingFramesSync(renderedFrames: &frames)
    let tUp = t0.advanced(by: .milliseconds(24))
    _ = runLoop.handle(.input(.mouse(.init(kind: .up(.primary), location: top, timestamp: tUp))))
    try runLoop.renderPendingFramesSync(renderedFrames: &frames)
    #expect(runLoop.scrollMomentum.hasActiveMomentum)

    // Let it glide for a few frames.
    clock.now = tUp
    for _ in 0..<3 {
      clock.now = clock.now.advanced(by: .milliseconds(33))
      try runLoop.renderPendingFramesSync(renderedFrames: &frames)
    }
    #expect(runLoop.scrollMomentum.hasActiveMomentum)
    let offsetWhenPressed = box.position.y

    // A fresh press inside the scroll view stops the fling immediately.
    let tPress = clock.now.advanced(by: .milliseconds(16))
    _ = runLoop.handle(
      .input(.mouse(.init(kind: .down(.primary), location: center, timestamp: tPress))))
    try runLoop.renderPendingFramesSync(renderedFrames: &frames)
    #expect(!runLoop.scrollMomentum.hasActiveMomentum)

    // No further drift after the stop.
    for _ in 0..<10 {
      clock.now = clock.now.advanced(by: .milliseconds(33))
      try runLoop.renderPendingFramesSync(renderedFrames: &frames)
    }
    #expect(box.position.y == offsetWhenPressed)
  }

  @MainActor
  @Test("ScrollView body tap without movement does not scroll")
  func scrollViewBodyTapWithoutMovementDoesNotScroll() async throws {
    let terminalSize = CellSize(width: 20, height: 8)
    let terminal = RecordingTerminalHost(
      surfaceSizeProvider: { terminalSize },
      pointerInputCapabilities: panningPointerCapabilities
    )
    let rootIdentity = testIdentity("BodyPanTapFixture")
    let view =
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<10) { index in
            Text("Tap \(index)")
          }
        }
      }
      .id(testIdentity("BodyPanTapFixture", "Scroll"))
      .frame(width: 10, height: 5, alignment: .topLeading)

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: testIdentity("BodyPanTapFixture", "Scroll"),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    // A press and release at the same location must not move the content.
    let result = try await runTerminalInputHarness(
      terminal: terminal,
      events: [
        .mouse(.init(kind: .down(.primary), location: centerPoint(of: scrollRect))),
        .mouse(.init(kind: .up(.primary), location: centerPoint(of: scrollRect))),
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )

    #expect(result.exitReason == .inputEnded)
    let lastFrame = try #require(terminal.frames.last)
    #expect(lastFrame.contains("Tap 0"))
    #expect(!lastFrame.contains("Tap 5"))
  }

  @MainActor
  @Test("Drag past threshold on a control inside a ScrollView pans instead of activating it")
  func dragThresholdTransfersControlGestureToScroll() async throws {
    final class Box {
      var taps = 0
      var position = ScrollCellOffset.zero
    }

    let terminalSize = CellSize(width: 20, height: 8)
    let rootIdentity = testIdentity("TakeoverFixture")
    let buttonIdentity = testIdentity("TakeoverFixture", "Button")
    let box = Box()
    @MainActor func makeView() -> some View {
      ScrollView(
        .vertical,
        position: Binding(get: { box.position }, set: { box.position = $0 })
      ) {
        VStack(alignment: .leading, spacing: 0) {
          // Header rows push the button below the viewport top so an upward
          // drag has both threshold room and downward scroll headroom.
          Text("Header A")
          Text("Header B")
          Button("Tap") { box.taps += 1 }
            .id(buttonIdentity)
          ForEach(0..<15) { index in
            Text("Row \(index)")
          }
        }
      }
      .id(testIdentity("TakeoverFixture", "Scroll"))
      .frame(width: 10, height: 5, alignment: .topLeading)
    }

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: testIdentity("TakeoverFixture", "Scroll"),
        in: makeView(),
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )
    let buttonRect = try #require(
      renderedInteractionRect(
        for: primaryRouteID(for: buttonIdentity),
        in: makeView(),
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )
    let column = Double(buttonRect.origin.x + buttonRect.size.width / 2)
    let press = Point(x: column, y: Double(buttonRect.origin.y + buttonRect.size.height / 2))
    let top = Point(x: column, y: Double(scrollRect.origin.y))

    // Press on the button, then drag up past the threshold: the scroll view
    // takes over and pans the content down. The button must not fire. (The run
    // loop coalesces the drag burst, so this single stroke must both cross the
    // threshold and carry the pan.)
    let dragResult = try await runTerminalInputHarness(
      terminal: RecordingTerminalHost(
        surfaceSizeProvider: { terminalSize },
        pointerInputCapabilities: panningPointerCapabilities
      ),
      events: [
        .mouse(.init(kind: .down(.primary), location: press)),
        .mouse(.init(kind: .dragged(.primary), location: top)),
        .mouse(.init(kind: .up(.primary), location: top)),
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { makeView() }
    )
    #expect(dragResult.exitReason == .inputEnded)
    #expect(box.taps == 0)
    #expect(box.position.y > 0)
  }

  @MainActor
  @Test("Tap within threshold on a control inside a ScrollView still activates it")
  func tapWithinThresholdActivatesControlInScroll() async throws {
    final class Box {
      var taps = 0
      var position = ScrollCellOffset.zero
    }

    let terminalSize = CellSize(width: 20, height: 8)
    let rootIdentity = testIdentity("TapInScrollFixture")
    let buttonIdentity = testIdentity("TapInScrollFixture", "Button")
    let box = Box()
    @MainActor func makeView() -> some View {
      ScrollView(
        .vertical,
        position: Binding(get: { box.position }, set: { box.position = $0 })
      ) {
        VStack(alignment: .leading, spacing: 0) {
          Button("Tap") { box.taps += 1 }
            .id(buttonIdentity)
          ForEach(0..<15) { index in
            Text("Row \(index)")
          }
        }
      }
      .id(testIdentity("TapInScrollFixture", "Scroll"))
      .frame(width: 10, height: 5, alignment: .topLeading)
    }

    let buttonRect = try #require(
      renderedInteractionRect(
        for: primaryRouteID(for: buttonIdentity),
        in: makeView(),
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )
    let press = Point(
      CellPoint(
        x: buttonRect.origin.x + buttonRect.size.width / 2,
        y: buttonRect.origin.y + buttonRect.size.height / 2
      )
    )

    // A press and release on the button with no movement activates it.
    let tapResult = try await runTerminalInputHarness(
      terminal: RecordingTerminalHost(
        surfaceSizeProvider: { terminalSize },
        pointerInputCapabilities: panningPointerCapabilities
      ),
      events: [
        .mouse(.init(kind: .down(.primary), location: press)),
        .mouse(.init(kind: .up(.primary), location: press)),
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { makeView() }
    )
    #expect(tapResult.exitReason == .inputEnded)
    #expect(box.taps == 1)
    #expect(box.position.y == 0)
  }

  @MainActor
  @Test("ScrollView body pan tracks sub-cell drags with half-cell rounding")
  func scrollViewBodyPanTracksSubCellDrag() async throws {
    final class Box {
      var position = ScrollCellOffset.zero
    }

    let terminalSize = CellSize(width: 20, height: 8)
    let rootIdentity = testIdentity("SubCellPanFixture")
    let box = Box()
    let view =
      ScrollView(
        .vertical,
        position: Binding(get: { box.position }, set: { box.position = $0 })
      ) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<10) { index in
            Text("Sub \(index)")
          }
        }
      }
      .id(testIdentity("SubCellPanFixture", "Scroll"))
      .frame(width: 10, height: 5, alignment: .topLeading)

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: testIdentity("SubCellPanFixture", "Scroll"),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    func subCell(x: Double, y: Double) -> PointerLocation {
      .subCell(
        location: Point(x: x, y: y),
        source: .nativePixels,
        metrics: .init(width: 10, height: 20, source: .reported)
      )
    }
    let baseX = Double(scrollRect.origin.x + scrollRect.size.width / 2)
    let startY = Double(scrollRect.origin.y + scrollRect.size.height - 1)

    // Drag the finger up by only 0.4 cells: the fractional delta rounds to 0,
    // so the content does not scroll yet (the old cell-floor logic would have
    // jumped a full row at the cell boundary).
    let smallDrag = try await runTerminalInputHarness(
      terminal: RecordingTerminalHost(
        surfaceSizeProvider: { terminalSize },
        pointerInputCapabilities: panningPointerCapabilities
      ),
      events: [
        .mouse(.init(kind: .down(.primary), location: subCell(x: baseX, y: startY))),
        .mouse(.init(kind: .dragged(.primary), location: subCell(x: baseX, y: startY - 0.4))),
        .mouse(.init(kind: .up(.primary), location: subCell(x: baseX, y: startY - 0.4))),
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )
    #expect(smallDrag.exitReason == .inputEnded)
    #expect(box.position.y == 0)

    // Drag up by 0.6 cells from the top: rounds to 1, scrolling one row.
    box.position = .zero
    let bigDrag = try await runTerminalInputHarness(
      terminal: RecordingTerminalHost(
        surfaceSizeProvider: { terminalSize },
        pointerInputCapabilities: panningPointerCapabilities
      ),
      events: [
        .mouse(.init(kind: .down(.primary), location: subCell(x: baseX, y: startY))),
        .mouse(.init(kind: .dragged(.primary), location: subCell(x: baseX, y: startY - 0.6))),
        .mouse(.init(kind: .up(.primary), location: subCell(x: baseX, y: startY - 0.6))),
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )
    #expect(bigDrag.exitReason == .inputEnded)
    #expect(box.position.y == 1)
  }

  @MainActor
  @Test("ScrollView without an explicit position binding manages pointer scrolling with LazyVStack")
  func scrollViewWithoutExplicitPositionHandlesPointerScrollingWithLazyVStack() async throws {
    let terminalSize = CellSize(width: 20, height: 8)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("ImplicitPointerLazyScrollFixture")
    let view =
      ScrollView(.vertical) {
        LazyVStack(alignment: .leading, spacing: 0) {
          ForEach(0..<10) { index in
            Text("Mouse \(index)")
          }
        }
      }
      .id(testIdentity("ImplicitPointerLazyScrollFixture", "Scroll"))
      .frame(width: 10, height: 5, alignment: .topLeading)

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: testIdentity("ImplicitPointerLazyScrollFixture", "Scroll"),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )
    let indicatorRect = try #require(
      renderedInteractionRect(
        for: primaryRouteID(
          for: verticalScrollIndicatorIdentity(
            for: testIdentity("ImplicitPointerLazyScrollFixture", "Scroll")
          )
        ),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let result = try await runTerminalInputHarness(
      terminal: terminal,
      events: [
        .mouse(.init(kind: .scrolled(deltaX: 0, deltaY: 1), location: centerPoint(of: scrollRect))),
        .mouse(.init(kind: .down(.primary), location: bottomPoint(of: indicatorRect))),
        .mouse(.init(kind: .up(.primary), location: bottomPoint(of: indicatorRect))),
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )

    #expect(result.exitReason == .inputEnded)
    let firstFrame = try #require(terminal.frames.first)
    let lastFrame = try #require(terminal.frames.last)
    #expect(firstFrame.contains("Mouse 0"))
    #expect(!lastFrame.contains("Mouse 0"))
    #expect(lastFrame.contains("Mouse 5"))
    #expect(lastFrame.contains("Mouse 9"))
  }

  @MainActor
  @Test("ScrollView internal pointer scrolling preserves outer stateful content scope")
  func scrollViewInternalPointerScrollingPreservesOuterStatefulContentScope() async throws {
    let terminalSize = CellSize(width: 20, height: 8)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("ImplicitPointerStatefulScrollFixture")
    let view = StatefulImplicitPointerScrollFixture()

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: testIdentity("ImplicitPointerStatefulScrollFixture", "Scroll"),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let result = try await runTerminalInputHarness(
      terminal: terminal,
      events: [
        .mouse(.init(kind: .scrolled(deltaX: 0, deltaY: 1), location: bottomPoint(of: scrollRect)))
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )

    #expect(result.exitReason == .inputEnded)
    #expect(terminal.frames.count >= 2)
    let firstFrame = try #require(terminal.frames.first)
    let lastFrame = try #require(terminal.frames.last)
    #expect(firstFrame != lastFrame)
  }

  @MainActor
  @Test("gallery-like ScrollView content survives pointer scrolling")
  func galleryLikeScrollViewContentSurvivesPointerScrolling() async throws {
    let terminalSize = CellSize(width: 80, height: 24)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("GalleryLikeScrollFixture")
    let view = GalleryLikeScrollFixture()

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: testIdentity("GalleryLikeScrollFixture", "Scroll"),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let result = try await runTerminalInputHarness(
      terminal: terminal,
      events: [
        .mouse(.init(kind: .scrolled(deltaX: 0, deltaY: 1), location: bottomPoint(of: scrollRect))),
        .mouse(.init(kind: .scrolled(deltaX: 0, deltaY: 1), location: bottomPoint(of: scrollRect))),
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )

    #expect(result.exitReason == .inputEnded)
    #expect(terminal.frames.count >= 2)
  }

  @MainActor
  @Test("root-alias ScrollView content survives pointer scrolling")
  func rootAliasScrollViewContentSurvivesPointerScrolling() async throws {
    let terminalSize = CellSize(width: 80, height: 24)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("RootAliasGalleryLikeScrollFixture")
    let view = RootAliasGalleryLikeScrollFixture()

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: rootIdentity,
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let result = try await runTerminalInputHarness(
      terminal: terminal,
      events: [
        .mouse(.init(kind: .scrolled(deltaX: 0, deltaY: 1), location: bottomPoint(of: scrollRect))),
        .mouse(.init(kind: .scrolled(deltaX: 0, deltaY: 1), location: bottomPoint(of: scrollRect))),
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )

    #expect(result.exitReason == .inputEnded)
    #expect(terminal.frames.count >= 2)
  }

  @MainActor
  @Test("layout-hosted ScrollView content survives pointer scrolling")
  func layoutHostedScrollViewContentSurvivesPointerScrolling() async throws {
    let terminalSize = CellSize(width: 80, height: 24)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("LayoutHostedGalleryLikeScrollFixture")
    let view = LayoutHostedGalleryLikeScrollFixture()

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: testIdentity("LayoutHostedGalleryLikeScrollFixture", "Layout[0]"),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let result = try await runTerminalInputHarness(
      terminal: terminal,
      events: [
        .mouse(.init(kind: .scrolled(deltaX: 0, deltaY: 1), location: bottomPoint(of: scrollRect))),
        .mouse(.init(kind: .scrolled(deltaX: 0, deltaY: 1), location: bottomPoint(of: scrollRect))),
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )

    #expect(result.exitReason == .inputEnded)
    #expect(terminal.frames.count >= 2)
  }

  /// End-to-end regression: send pointer scroll events through the
  /// real run loop and verify that the external position binding
  /// actually advanced.  Existing scroll tests only assert that
  /// `frames.count >= 2`, which can pass even when the rendered
  /// surface never reflects the scroll (the "have to click before it
  /// updates" symptom that recurs in the gallery).
  @MainActor
  @Test("pointer scroll advances external position binding through full run loop")
  func pointerScrollAdvancesExternalBindingThroughFullRunLoop() async throws {
    let terminalSize = CellSize(width: 30, height: 8)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("PointerScrollExternalBinding")
    let scrollIdentity = testIdentity("PointerScrollExternalBinding", "Scroll")
    let positionBox = LockedBox(ScrollCellOffset.zero)

    let view = TallExternalBindingScrollFixture(
      scrollIdentity: scrollIdentity,
      positionBox: positionBox
    )

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: scrollIdentity,
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let result = try await runTerminalInputHarness(
      terminal: terminal,
      events: [
        .mouse(
          .init(
            kind: .scrolled(deltaX: 0, deltaY: 1),
            location: centerPoint(of: scrollRect)
          )),
        .mouse(
          .init(
            kind: .scrolled(deltaX: 0, deltaY: 1),
            location: centerPoint(of: scrollRect)
          )),
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )

    #expect(result.exitReason == .inputEnded)
    #expect(
      positionBox.value.y >= 1,
      "external scroll position should have advanced through the run loop"
    )
  }

  /// Mirrors the gallery animations tab: a ScrollView wrapping a
  /// view that contains a continuously-cycling `PhaseAnimator`.  The
  /// animation pump and the pointer-scroll pump must both make
  /// progress simultaneously — historically the animation pump's
  /// continuous deadline-wakes have masked scroll invalidations,
  /// so a scroll arrived at the runtime but never reached a render.
  @MainActor
  @Test("pointer scroll advances binding while a PhaseAnimator is cycling")
  func pointerScrollAdvancesWhilePhaseAnimatorCycling() async throws {
    let terminalSize = CellSize(width: 40, height: 12)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("PointerScrollWithAnimation")
    let scrollIdentity = testIdentity("PointerScrollWithAnimation", "Scroll")
    let positionBox = LockedBox(ScrollCellOffset.zero)

    let view = AnimatingTallScrollFixture(
      scrollIdentity: scrollIdentity,
      positionBox: positionBox
    )

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: scrollIdentity,
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let result = try await runTerminalInputHarness(
      terminal: terminal,
      events: [
        .mouse(
          .init(
            kind: .scrolled(deltaX: 0, deltaY: 1),
            location: centerPoint(of: scrollRect)
          )),
        .mouse(
          .init(
            kind: .scrolled(deltaX: 0, deltaY: 1),
            location: centerPoint(of: scrollRect)
          )),
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )

    #expect(result.exitReason == .inputEnded)
    #expect(
      positionBox.value.y >= 1,
      "scroll should still advance while a PhaseAnimator is cycling"
    )
  }

  /// Mirrors the gallery animations tab exactly: a ScrollView with
  /// `.frame(maxWidth: .infinity, maxHeight: .infinity)` (instead of
  /// a fixed `.frame(width:height:)`) wrapping content with
  /// `.padding(1)` and a continuously cycling PhaseAnimator.  This
  /// is the exact body shape that started failing when the user
  /// wrapped the animations tab in a ScrollView.
  @MainActor
  @Test("gallery-shaped ScrollView (.frame maxWidth/.maxHeight) advances on pointer scroll")
  func galleryShapedScrollViewAdvancesOnPointerScroll() async throws {
    let terminalSize = CellSize(width: 60, height: 20)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("GalleryShapedScroll")
    let scrollIdentity = testIdentity("GalleryShapedScroll", "Scroll")
    let positionBox = LockedBox(ScrollCellOffset.zero)

    let view = GalleryShapedAnimatingScrollFixture(
      scrollIdentity: scrollIdentity,
      positionBox: positionBox
    )

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: scrollIdentity,
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let result = try await runTerminalInputHarness(
      terminal: terminal,
      events: [
        .mouse(
          .init(
            kind: .scrolled(deltaX: 0, deltaY: 1),
            location: centerPoint(of: scrollRect)
          )),
        .mouse(
          .init(
            kind: .scrolled(deltaX: 0, deltaY: 1),
            location: centerPoint(of: scrollRect)
          )),
        .mouse(
          .init(
            kind: .scrolled(deltaX: 0, deltaY: 1),
            location: centerPoint(of: scrollRect)
          )),
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )

    #expect(result.exitReason == .inputEnded)
    #expect(
      positionBox.value.y >= 1,
      "gallery-shaped ScrollView should advance on pointer scroll"
    )
  }

  /// Verifies that pointer scrolling produces an observably
  /// different rendered surface — not just an updated binding.
  /// Without this assertion, a regression where the binding writes
  /// land but the renderer never picks them up (the click-to-flush
  /// bug) would pass binding-only checks.
  @MainActor
  @Test("pointer scroll causes a follow-up render that reflects the new offset")
  func pointerScrollProducesObservableFollowUpFrame() async throws {
    let terminalSize = CellSize(width: 30, height: 8)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("PointerScrollVisibleFrame")
    let scrollIdentity = testIdentity("PointerScrollVisibleFrame", "Scroll")
    let positionBox = LockedBox(ScrollCellOffset.zero)

    let view = TallExternalBindingScrollFixture(
      scrollIdentity: scrollIdentity,
      positionBox: positionBox
    )

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: scrollIdentity,
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let result = try await runTerminalInputHarness(
      terminal: terminal,
      events: [
        .mouse(
          .init(
            kind: .scrolled(deltaX: 0, deltaY: 3),
            location: centerPoint(of: scrollRect)
          ))
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )

    #expect(result.exitReason == .inputEnded)
    #expect(positionBox.value.y >= 1)
    #expect(
      terminal.frames.count >= 2,
      "scroll event should drive at least one follow-up frame"
    )
    let firstFrame = try #require(terminal.frames.first)
    let lastFrame = try #require(terminal.frames.last)
    #expect(
      firstFrame != lastFrame,
      "the rendered surface should differ between pre- and post-scroll frames"
    )
  }

  /// Regression for scroll views hosted inside a selected `TabView`
  /// pane. The scroll state can advance while the selected pane keeps
  /// presenting its stale pre-scroll snapshot, which looks like the
  /// scroll view is frozen until some unrelated interaction forces a
  /// broader refresh.
  @MainActor
  @Test("pointer scroll updates the visible surface for a TabView-hosted scroll pane")
  func pointerScrollUpdatesVisibleSurfaceForTabHostedScrollPane() async throws {
    let terminalSize = CellSize(width: 36, height: 10)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("TabHostedScrollVisibleFrame")
    let scrollIdentity = testIdentity("TabHostedScrollVisibleFrame", "Scroll")
    let positionBox = LockedBox(ScrollCellOffset.zero)

    let view = TabHostedTallExternalBindingScrollFixture(
      scrollIdentity: scrollIdentity,
      positionBox: positionBox
    )

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: scrollIdentity,
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let result = try await runTerminalInputHarness(
      terminal: terminal,
      events: [
        .mouse(
          .init(
            kind: .scrolled(deltaX: 0, deltaY: 3),
            location: centerPoint(of: scrollRect)
          ))
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )

    #expect(result.exitReason == .inputEnded)
    #expect(positionBox.value.y >= 1)
    #expect(
      terminal.frames.count >= 2,
      "scroll event should drive at least one follow-up frame"
    )
    let firstFrame = try #require(terminal.frames.first)
    let lastFrame = try #require(terminal.frames.last)
    #expect(
      firstFrame != lastFrame,
      "the selected tab pane should repaint immediately after scroll"
    )
  }

  /// Part 0 probe: the divergent-identity orphaning bug is masked one-shot by
  /// the focus-flip env-mismatch on the FIRST scroll (frame 0 commits
  /// focus-nil snapshots; default focus assignment makes every cone snapshot
  /// recompute on the next pass). A SECOND scroll after the post-focus
  /// snapshots settle rides the pure reuse path, so it exercises the
  /// invalidation gates without the mask.
  @MainActor
  @Test(
    "a second pointer scroll after settling still updates a WindowGroup-hosted scroll pane"
  )
  func secondPointerScrollAfterSettleUpdatesWindowGroupHostedScrollPane() async throws {
    var descriptors: [Int32] = [0, 0]
    #expect(openTestPipe(&descriptors, nonblockingRead: true) == 0)

    let readDescriptor = descriptors[0]
    let writeDescriptor = descriptors[1]
    var didCloseReadDescriptor = false
    var didCloseWriteDescriptor = false
    defer {
      if !didCloseReadDescriptor {
        closeTestDescriptor(readDescriptor)
      }
      if !didCloseWriteDescriptor {
        closeTestDescriptor(writeDescriptor)
      }
    }

    let terminalSize = CellSize(width: 36, height: 10)
    let terminal = DamageRecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let scrollIdentity = testIdentity("SceneHostedSecondScroll", "Scroll")
    let positionBox = LockedBox(ScrollCellOffset.zero)
    let scene = WindowGroup("Scene Hosted Second Scroll") {
      TabHostedTallExternalBindingScrollFixture(
        scrollIdentity: scrollIdentity,
        positionBox: positionBox
      )
    }
    let rootIdentity = Identity(components: ["App", "Scene-Hosted-Second-Scroll"])

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: scrollIdentity,
        in: WindowHostView(
          content: ScopedBuilder {
            TabHostedTallExternalBindingScrollFixture(
              scrollIdentity: scrollIdentity,
              positionBox: positionBox
            )
          }
        ),
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let inputReader = InputReader(fileDescriptor: readDescriptor)
    let runTask = Task {
      try await runTestSceneSession(
        scene: scene,
        sessionName: "InteractiveRuntimeTests.SceneHostedSecondScroll",
        presentationSurface: terminal,
        inputReader: inputReader,
        signalReader: EmptySignalReader()
      )
    }

    await terminal.frameSignal.wait { !terminal.visibleFrames.isEmpty }

    let scrollBytes = sgrScrollDown(at: centerPoint(of: scrollRect))
    try writeAllBytes(scrollBytes, to: writeDescriptor)

    // Frame-gate: the first scroll must be VISIBLE before the second is sent,
    // so the post-focus snapshots are committed and the one-shot focus-flip
    // rescue is consumed. Visibility = "Row 0" has left the viewport.
    await terminal.frameSignal.wait { positionBox.value.y >= 1 }
    await terminal.frameSignal.wait {
      !(terminal.visibleFrames.last ?? "Row 0").contains("Row 0")
    }
    let positionAfterFirstScroll = positionBox.value
    let frameAfterFirstScroll = terminal.visibleFrames.last ?? ""

    try writeAllBytes(scrollBytes, to: writeDescriptor)

    closeTestDescriptor(writeDescriptor)
    didCloseWriteDescriptor = true

    let result = try await runTask.value

    closeTestDescriptor(readDescriptor)
    didCloseReadDescriptor = true

    let finalFrame = terminal.visibleFrames.last ?? ""

    #expect(result.exitReason == RunLoopExitReason.inputEnded)
    #expect(
      positionBox.value.y > positionAfterFirstScroll.y,
      "the second scroll's binding write should land regardless of repaint"
    )
    #expect(
      finalFrame != frameAfterFirstScroll,
      "the second scroll must repaint the pane — a frozen surface here is the divergent-identity orphaning bug"
    )
  }

  /// Style-seam re-land probe: registrations inside node-backed style bodies
  /// (`TabBody` hosts this fixture's scroll pane) must resolve live
  /// graph-backed owners. The 8ace32a5 regression minted seed-backed
  /// locations there, so input-driven writes vanished silently — no dirt, no
  /// invalidation, stale retained reuse; scene-session waits then suspended
  /// forever. This probe turns that hang class into a loud failure.
  @MainActor
  @Test("pointer scroll on a tab-hosted scroll pane stays graph-backed")
  func pointerScrollOnTabHostedScrollPaneStaysGraphBacked() async throws {
    let terminalSize = CellSize(width: 36, height: 10)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("TabHostedScrollGraphBacked")
    let scrollIdentity = testIdentity("TabHostedScrollGraphBacked", "Scroll")
    let positionBox = LockedBox(ScrollCellOffset.zero)

    let view = TabHostedTallExternalBindingScrollFixture(
      scrollIdentity: scrollIdentity,
      positionBox: positionBox
    )

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: scrollIdentity,
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let result = try await runTerminalInputHarness(
      terminal: terminal,
      events: [
        .mouse(
          .init(
            kind: .scrolled(deltaX: 0, deltaY: 3),
            location: centerPoint(of: scrollRect)
          ))
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )

    #expect(result.exitReason == .inputEnded)
    #expect(
      positionBox.value.y >= 1,
      "the scroll write must land on the graph-backed slot"
    )
  }

  @MainActor
  @Test("pointer scroll updates the visible surface for a WindowGroup-hosted scroll pane")
  func pointerScrollUpdatesVisibleSurfaceForWindowGroupHostedScrollPane() async throws {
    let terminalSize = CellSize(width: 36, height: 10)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let scrollIdentity = testIdentity("SceneHostedScrollVisibleFrame", "Scroll")
    let positionBox = LockedBox(ScrollCellOffset.zero)
    let scene = WindowGroup("Scene Hosted Scroll") {
      TabHostedTallExternalBindingScrollFixture(
        scrollIdentity: scrollIdentity,
        positionBox: positionBox
      )
    }
    let rootIdentity = Identity(components: ["App", "Scene Hosted Scroll"])

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: scrollIdentity,
        in: WindowHostView(
          content: ScopedBuilder {
            TabHostedTallExternalBindingScrollFixture(
              scrollIdentity: scrollIdentity,
              positionBox: positionBox
            )
          }
        ),
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let result = try await runTestSceneSession(
      scene: scene,
      sessionName: "InteractiveRuntimeTests.SceneHostedScrollVisibleFrame",
      presentationSurface: terminal,
      inputReader: SceneScriptedTerminalInputReader(
        events: [
          .mouse(
            .init(
              kind: .scrolled(deltaX: 0, deltaY: 3),
              location: centerPoint(of: scrollRect)
            ))
        ]
      ),
      signalReader: EmptySignalReader()
    )

    #expect(result.exitReason == RunLoopExitReason.inputEnded)
    #expect(positionBox.value.y >= 1)
    #expect(terminal.frames.count >= 2)
    let firstFrame = try #require(terminal.frames.first)
    let lastFrame = try #require(terminal.frames.last)
    #expect(
      firstFrame != lastFrame,
      "WindowGroup-hosted scroll panes should repaint immediately after scroll"
    )
  }

  /// Gallery-parity regression: the real gallery doesn't pass an
  /// explicit position binding to its ScrollView, so scroll state
  /// lives in the ScrollView's own `@State private var internalPosition`.
  /// The TabView above it owns its selection via a `@State` binding —
  /// which triggers the code path that captures the ScrollView's
  /// subtree into a `ResolvedContentView` and causes the ScrollView's
  /// own ViewNode to be orphaned from the snapshot walk whenever
  /// selective dirty evaluation runs only its evaluator.
  ///
  /// Before the fix, scroll-induced state changes on the ScrollView
  /// never reached the rendered surface until some unrelated re-resolve
  /// of the TabView body forced a full snapshot rebuild (e.g. a mouse
  /// click anywhere in the console).
  ///
  /// This test uses scripted terminal input for determinism and
  /// asserts the rendered surface advances after a single scroll
  /// event, without any follow-up interaction.
  @MainActor
  @Test(
    "scroll on TabView-hosted internal-@State ScrollView updates the rendered surface without a follow-up click"
  )
  func scrollOnTabViewHostedInternalStateScrollViewUpdatesRenderedSurface() async throws {
    let terminalSize = CellSize(width: 60, height: 20)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("InternalStateTabScrollFixture")

    let scrollRect = try #require(
      renderedFirstScrollViewportRect(
        in: TabHostedInternalStateGalleryFixture(),
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let result = try await runTerminalInputHarness(
      terminal: terminal,
      events: [
        .mouse(
          .init(
            kind: .scrolled(deltaX: 0, deltaY: 6),
            location: centerPoint(of: scrollRect)
          ))
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { TabHostedInternalStateGalleryFixture() }
    )

    #expect(result.exitReason == .inputEnded)
    #expect(terminal.frames.count >= 2)
    let firstFrame = try #require(terminal.frames.first)
    let lastFrame = try #require(terminal.frames.last)
    #expect(
      firstFrame.contains("Gallery row 0"),
      "initial render should show the first row of scroll content"
    )
    #expect(
      firstFrame != lastFrame,
      "the rendered surface should differ after scrolling — a last frame that still matches the first means scroll state changes never reached the snapshot (the click-to-flush regression)"
    )
    #expect(
      !lastFrame.contains("Gallery row 0"),
      "scrolling 3 rows down should push the top-of-scroll row above the viewport"
    )
  }

  /// Island-staleness must feed reuse denial only, never the snapshot
  /// rebuild: a regression here makes every animation tick rebuild the
  /// committed tree from live children, which cannot span capture seams —
  /// the pane truncates out of the frame (visible erasure) and its semantic
  /// scroll routes flicker away, silently dropping scroll input.
  @MainActor
  @Test(
    "animation frames keep a TabView-hosted pane's surface stable"
  )
  func animationFramesKeepTabHostedPaneSurfaceStable() async throws {
    var descriptors: [Int32] = [0, 0]
    #expect(openTestPipe(&descriptors, nonblockingRead: true) == 0)

    let readDescriptor = descriptors[0]
    let writeDescriptor = descriptors[1]
    var didCloseReadDescriptor = false
    var didCloseWriteDescriptor = false
    defer {
      if !didCloseReadDescriptor {
        closeTestDescriptor(readDescriptor)
      }
      if !didCloseWriteDescriptor {
        closeTestDescriptor(writeDescriptor)
      }
    }

    let terminalSize = CellSize(width: 60, height: 20)
    let terminal = DamageRecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let scene = WindowGroup("Animated Pane Stability") {
      TabHostedInternalStateGalleryFixture()
    }

    let inputReader = InputReader(fileDescriptor: readDescriptor)
    let runTask = Task {
      try await runTestSceneSession(
        scene: scene,
        sessionName: "InteractiveRuntimeTests.AnimatedPaneStability",
        presentationSurface: terminal,
        inputReader: inputReader,
        signalReader: EmptySignalReader()
      )
    }

    await terminal.frameSignal.wait {
      (terminal.visibleFrames.last ?? "").contains("Gallery row 0")
    }
    let baselineFrameCount = terminal.visibleFrames.count

    // Frame-gate on the PhaseAnimator's own cadence: six further presents
    // are all animation-driven (no input is sent).
    await terminal.frameSignal.wait {
      terminal.visibleFrames.count >= baselineFrameCount + 6
    }

    closeTestDescriptor(writeDescriptor)
    didCloseWriteDescriptor = true

    let result = try await runTask.value

    closeTestDescriptor(readDescriptor)
    didCloseReadDescriptor = true

    #expect(result.exitReason == RunLoopExitReason.inputEnded)
    let animationFrames = terminal.visibleFrames.dropFirst(baselineFrameCount - 1)
    #expect(animationFrames.count >= 6)
    for (offset, frame) in animationFrames.enumerated() {
      #expect(
        frame.contains("Gallery row 0"),
        "animation frame +\(offset) erased the TabView-hosted pane — island staleness leaked into the snapshot rebuild"
      )
    }
  }

  @Test(
    "real InputReader scroll bursts update the visible gallery pane before any follow-up click"
  )
  func realInputReaderScrollBurstsUpdateVisibleGalleryPaneBeforeFollowUpClick() async throws {
    var descriptors: [Int32] = [0, 0]
    #expect(openTestPipe(&descriptors, nonblockingRead: true) == 0)

    let readDescriptor = descriptors[0]
    let writeDescriptor = descriptors[1]
    var didCloseReadDescriptor = false
    var didCloseWriteDescriptor = false
    defer {
      if !didCloseReadDescriptor {
        closeTestDescriptor(readDescriptor)
      }
      if !didCloseWriteDescriptor {
        closeTestDescriptor(writeDescriptor)
      }
    }

    let terminalSize = CellSize(width: 60, height: 20)
    let terminal = DamageRecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let scrollIdentity = testIdentity("RealInputReaderGalleryScroll", "Scroll")
    let positionBox = LockedBox(ScrollCellOffset.zero)
    let scene = WindowGroup("Real Input Gallery Scroll") {
      TabHostedGalleryShapedAnimatingScrollFixture(
        scrollIdentity: scrollIdentity,
        positionBox: positionBox
      )
    }
    let rootIdentity = testIdentity("App", "Real Input Gallery Scroll")

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: scrollIdentity,
        in: WindowHostView(
          content: ScopedBuilder {
            TabHostedGalleryShapedAnimatingScrollFixture(
              scrollIdentity: scrollIdentity,
              positionBox: positionBox
            )
          }
        ),
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let inputReader = InputReader(fileDescriptor: readDescriptor)
    let runTask = Task {
      try await runTestSceneSession(
        scene: scene,
        sessionName: "InteractiveRuntimeTests.RealInputReaderGalleryScroll",
        presentationSurface: terminal,
        inputReader: inputReader,
        signalReader: EmptySignalReader()
      )
    }

    await terminal.frameSignal.wait { !terminal.visibleFrames.isEmpty }

    let scrollBytes = sgrScrollDown(at: centerPoint(of: scrollRect))
    for _ in 0..<12 {
      try writeAllBytes(scrollBytes, to: writeDescriptor)
    }

    await terminal.frameSignal.wait {
      positionBox.value.y >= 10
        && (terminal.visibleFrames.last ?? "").contains("Gallery row 5")
    }

    let frameAfterScrollBurst = terminal.visibleFrames.last ?? ""
    let positionAfterScrollBurst = positionBox.value

    try writeAllBytes(sgrPrimaryClick(at: .init(x: 1, y: 1)), to: writeDescriptor)

    closeTestDescriptor(writeDescriptor)
    didCloseWriteDescriptor = true

    let result = try await runTask.value

    closeTestDescriptor(readDescriptor)
    didCloseReadDescriptor = true

    // The session has drained every byte, including the click, so the final
    // recorded frame reflects the post-click state deterministically.
    let frameAfterClick = terminal.visibleFrames.last ?? ""

    #expect(result.exitReason == RunLoopExitReason.inputEnded)
    #expect(positionAfterScrollBurst.y >= 10)
    #expect(
      frameAfterScrollBurst.contains("Gallery row 5"),
      "the scroll burst should visibly advance the pane before any later click"
    )
    #expect(
      frameAfterClick.contains("Gallery row 5"),
      "the follow-up click should not be required to reveal the earlier scroll"
    )
  }

  @Test(
    "injected terminal input scroll bursts update the visible gallery pane before any follow-up click"
  )
  func injectedTerminalInputScrollBurstsUpdateVisibleGalleryPaneBeforeFollowUpClick() async throws {
    let terminalSize = CellSize(width: 60, height: 20)
    let terminal = DamageRecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let scrollIdentity = testIdentity("InjectedInputGalleryScroll", "Scroll")
    let positionBox = LockedBox(ScrollCellOffset.zero)
    let scene = WindowGroup("Injected Input Gallery Scroll") {
      TabHostedGalleryShapedAnimatingScrollFixture(
        scrollIdentity: scrollIdentity,
        positionBox: positionBox
      )
    }
    let rootIdentity = testIdentity("App", "Injected Input Gallery Scroll")

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: scrollIdentity,
        in: WindowHostView(
          content: ScopedBuilder {
            TabHostedGalleryShapedAnimatingScrollFixture(
              scrollIdentity: scrollIdentity,
              positionBox: positionBox
            )
          }
        ),
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let inputReader = InjectedSceneTerminalInputReader()
    let runTask = Task {
      try await runTestSceneSession(
        scene: scene,
        sessionName: "InteractiveRuntimeTests.InjectedInputGalleryScroll",
        presentationSurface: terminal,
        inputReader: inputReader,
        signalReader: EmptySignalReader()
      )
    }

    await terminal.frameSignal.wait { !terminal.visibleFrames.isEmpty }

    let scrollBytes = sgrScrollDown(at: centerPoint(of: scrollRect))
    for _ in 0..<12 {
      inputReader.send(scrollBytes)
    }

    await terminal.frameSignal.wait {
      positionBox.value.y >= 10
        && (terminal.visibleFrames.last ?? "").contains("Gallery row 5")
    }

    let frameAfterScrollBurst = terminal.visibleFrames.last ?? ""
    let positionAfterScrollBurst = positionBox.value

    inputReader.send(sgrPrimaryClick(at: .init(x: 1, y: 1)))

    inputReader.finish()
    let result = try await runTask.value

    // The session has drained every byte, including the click, so the final
    // recorded frame reflects the post-click state deterministically.
    let frameAfterClick = terminal.visibleFrames.last ?? ""

    #expect(result.exitReason == RunLoopExitReason.inputEnded)
    #expect(positionAfterScrollBurst.y >= 10)
    #expect(
      frameAfterScrollBurst.contains("Gallery row 5"),
      "the injected-input scroll burst should visibly advance the pane before any later click"
    )
    #expect(
      frameAfterClick.contains("Gallery row 5"),
      "the follow-up click should not be required to reveal the earlier scroll"
    )
  }

  @MainActor
  @Test(
    "handled pointer scrolling invalidates the scroll route even for external position bindings")
  func handledPointerScrollingInvalidatesScrollRouteForExternalBindings() throws {
    let terminalSize = CellSize(width: 20, height: 8)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("ExternalPointerScrollInvalidation")
    let scrollIdentity = testIdentity("ExternalPointerScrollInvalidation", "Scroll")
    let scheduler = FrameScheduler()
    let box = LockedBox(ScrollCellOffset.zero)

    let view =
      ScrollView(
        .vertical,
        position: Binding(
          get: { box.value },
          set: { box.value = $0 }
        )
      ) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<10) { index in
            Text("Mouse \(index)")
          }
        }
      }
      .id(scrollIdentity)
      .frame(width: 10, height: 5, alignment: .topLeading)

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: scrollIdentity,
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    var environmentValues = EnvironmentValues()
    environmentValues.terminalAppearance = terminal.appearance
    environmentValues.terminalSize = terminalSize

    let runLoop = RunLoop(
      rootIdentity: rootIdentity,
      presentationSurface: terminal,
      terminalInputReader: ScriptedTerminalInputReader(events: []),
      signalReader: EmptySignalReader(),
      scheduler: scheduler,
      stateContainer: StateContainer(
        initialState: 0,
        invalidationIdentities: [rootIdentity]
      ),
      focusTracker: FocusTracker(
        invalidationIdentities: [rootIdentity]
      ),
      environmentValues: environmentValues,
      proposal: .init(width: terminalSize.width, height: terminalSize.height),
      viewBuilder: { _, _ in
        view
      }
    )

    scheduler.requestInvalidation(of: [rootIdentity])
    var renderedFrames = 0
    try runLoop.renderPendingFramesSync(renderedFrames: &renderedFrames)
    runLoop.renderer.enableSelectiveEvaluation()

    #expect(
      runLoop.handle(
        .input(
          .mouse(
            .init(kind: .scrolled(deltaX: 0, deltaY: 1), location: centerPoint(of: scrollRect))
          ))) == nil)
    #expect(box.value == .init(x: 0, y: 1))

    let scheduledFrame = try #require(
      scheduler.consumeReadyFrame(at: .now())
    )
    #expect(scheduledFrame.causes.contains(.invalidation))
    // The wheel dispatch invalidates the route identity alone — no ancestor
    // spine (scroll-latency R1.2 dropped the root; R1.6 dropped the climb
    // entirely). Ancestors re-derive through has-invalidated-descendant
    // denial, and root membership would force a fresh re-raster for a
    // root-adjacent scroll view.
    #expect(scheduledFrame.invalidatedIdentities == [scrollIdentity])
  }

  @MainActor
  @Test("handled pointer scrolling updates ScrollView internal state before follow-up input")
  func handledPointerScrollingUpdatesInternalScrollStateBeforeFollowUpInput() throws {
    let terminalSize = CellSize(width: 20, height: 8)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("InternalPointerScrollInvalidation")
    let scrollIdentity = testIdentity("InternalPointerScrollInvalidation", "Scroll")
    let scheduler = FrameScheduler()
    let view =
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<10) { index in
            Text("Mouse \(index)")
          }
        }
      }
      .id(scrollIdentity)
      .frame(width: 10, height: 5, alignment: .topLeading)

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: scrollIdentity,
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    var environmentValues = EnvironmentValues()
    environmentValues.terminalAppearance = terminal.appearance
    environmentValues.terminalSize = terminalSize

    let runLoop = RunLoop(
      rootIdentity: rootIdentity,
      presentationSurface: terminal,
      terminalInputReader: ScriptedTerminalInputReader(events: []),
      signalReader: EmptySignalReader(),
      scheduler: scheduler,
      stateContainer: StateContainer(
        initialState: 0,
        invalidationIdentities: [rootIdentity]
      ),
      focusTracker: FocusTracker(
        invalidationIdentities: [rootIdentity]
      ),
      environmentValues: environmentValues,
      proposal: .init(width: terminalSize.width, height: terminalSize.height),
      viewBuilder: { _, _ in
        view
      }
    )

    scheduler.requestInvalidation(of: [rootIdentity])
    var renderedFrames = 0
    try runLoop.renderPendingFramesSync(renderedFrames: &renderedFrames)
    runLoop.renderer.enableSelectiveEvaluation()

    #expect(
      runLoop.handle(
        .input(
          .mouse(
            .init(kind: .scrolled(deltaX: 0, deltaY: 1), location: centerPoint(of: scrollRect))
          ))) == nil)
    try runLoop.renderPendingFramesSync(renderedFrames: &renderedFrames)

    let rendered = terminal.frames.last ?? ""
    #expect(rendered.contains("Mouse 1"))
    #expect(!rendered.contains("Mouse 0"))
  }

  @MainActor
  @Test("ScrollViewReader proxy actions rerender through the composed RunLoop")
  func scrollViewReaderProxyActionsRerenderThroughComposedRunLoop() throws {
    final class ScrollBox {
      var position = ScrollCellOffset.zero
    }

    let box = ScrollBox()
    let terminalSize = CellSize(width: 20, height: 6)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("ReaderRuntimeRoot")
    let buttonIdentity = testIdentity("ReaderRuntimeJump")
    let targetIdentity = testIdentity("ReaderRuntimeTarget")
    let scheduler = FrameScheduler()
    let view = ScrollViewReader { proxy in
      VStack(alignment: .leading, spacing: 0) {
        Button("Jump") {
          proxy.scrollTo(targetIdentity)
        }
        .id(buttonIdentity)

        ScrollView(
          .vertical,
          position: Binding(
            get: { box.position },
            set: { box.position = $0 }
          )
        ) {
          VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<10) { index in
              if index == 8 {
                Text("Row \(index)")
                  .id(targetIdentity)
              } else {
                Text("Row \(index)")
              }
            }
          }
        }.scrollIndicators(.hidden)
          .frame(width: 5, height: 3, alignment: .topLeading)
      }
    }

    var environmentValues = EnvironmentValues()
    environmentValues.terminalAppearance = terminal.appearance
    environmentValues.terminalSize = terminalSize

    let runLoop = RunLoop(
      rootIdentity: rootIdentity,
      presentationSurface: terminal,
      terminalInputReader: ScriptedTerminalInputReader(events: []),
      signalReader: EmptySignalReader(),
      scheduler: scheduler,
      stateContainer: StateContainer(
        initialState: 0,
        invalidationIdentities: [rootIdentity]
      ),
      focusTracker: FocusTracker(
        invalidationIdentities: [rootIdentity]
      ),
      environmentValues: environmentValues,
      proposal: .init(width: terminalSize.width, height: terminalSize.height),
      viewBuilder: { _, _ in
        view
      }
    )

    scheduler.requestInvalidation(of: [rootIdentity])
    var renderedFrames = 0
    try runLoop.renderPendingFramesSync(renderedFrames: &renderedFrames)
    runLoop.renderer.enableSelectiveEvaluation()
    #expect(terminal.frames.last?.contains("Row 0") == true)

    #expect(runLoop.localActionRegistry.dispatch(identity: buttonIdentity))
    try runLoop.renderPendingFramesSync(renderedFrames: &renderedFrames)

    let rendered = terminal.frames.last ?? ""
    #expect(box.position == .init(x: 0, y: 6))
    #expect(rendered.contains("Row 8"))
    #expect(!rendered.contains("Row 0"))
  }

  /// Regression: entering a tab via a tab-strip *click* re-resolves the tab's
  /// content through a stored evaluation context whose frame-draft registries
  /// are long dead. `ScrollViewReader`'s bridge bound that context's scroll
  /// registry instance, so every proxy command consulted a registry that never
  /// receives committed scroll geometry — commands returned `false` and the
  /// pane never moved (gallery Scroll Control tab). Proxy commands must reach
  /// the live registry regardless of which frame's context resolved the reader.
  /// Scene-hosted on purpose: the extra hosting layers keep the strip write's
  /// re-resolve below the root, on the stored-context selective path.
  @MainActor
  @Test(
    "ScrollViewReader proxy commands survive strip-click tab entry"
  )
  func scrollViewReaderProxyCommandsSurviveStripClickTabEntry() async throws {
    var descriptors: [Int32] = [0, 0]
    #expect(openTestPipe(&descriptors, nonblockingRead: true) == 0)

    let readDescriptor = descriptors[0]
    let writeDescriptor = descriptors[1]
    var didCloseReadDescriptor = false
    var didCloseWriteDescriptor = false
    defer {
      if !didCloseReadDescriptor {
        closeTestDescriptor(readDescriptor)
      }
      if !didCloseWriteDescriptor {
        closeTestDescriptor(writeDescriptor)
      }
    }

    let terminalSize = CellSize(width: 40, height: 14)
    let terminal = DamageRecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let buttonIdentity = testIdentity("ReaderStripEntryJump")
    let positionBox = LockedBox(ScrollCellOffset.zero)
    let scene = WindowGroup("Reader Strip Entry") {
      TabStripEntryScrollReaderFixture(
        buttonIdentity: buttonIdentity,
        positionBox: positionBox
      )
    }
    let rootIdentity = Identity(components: ["App", "Reader-Strip-Entry"])

    func hostView(
      initialTab: TabStripEntryScrollReaderFixture.StripEntryTab
    ) -> some View {
      WindowHostView(
        content: ScopedBuilder {
          TabStripEntryScrollReaderFixture(
            initialTab: initialTab,
            buttonIdentity: buttonIdentity,
            positionBox: positionBox
          )
        }
      )
    }

    let readerStripRect = try #require(
      renderedInteractionRect(
        matchingLastComponent: "TabItem[1]",
        in: hostView(initialTab: .info),
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )
    let infoStripRect = try #require(
      renderedInteractionRect(
        matchingLastComponent: "TabItem[0]",
        in: hostView(initialTab: .info),
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )
    let jumpRect = try #require(
      renderedInteractionRect(
        matchingLastComponent: buttonIdentity.lastComponent?.rawValue ?? "",
        in: hostView(initialTab: .reader),
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let inputReader = InputReader(fileDescriptor: readDescriptor)
    let runTask = Task {
      try await runTestSceneSession(
        scene: scene,
        sessionName: "InteractiveRuntimeTests.ReaderStripEntry",
        presentationSurface: terminal,
        inputReader: inputReader,
        signalReader: EmptySignalReader()
      )
    }

    await terminal.frameSignal.wait {
      (terminal.visibleFrames.last ?? "").contains("Info body")
    }

    // Enter the reader tab by clicking its strip item — the pointer path,
    // not a selection-binding write, is what re-resolves the tab content
    // through a stored evaluation context. Leave and re-enter so the second
    // entry rides the settled selective path.
    try writeAllBytes(
      sgrPrimaryClick(at: centerPoint(of: readerStripRect)), to: writeDescriptor)
    await terminal.frameSignal.wait {
      (terminal.visibleFrames.last ?? "").contains("Row 0")
    }

    try writeAllBytes(
      sgrPrimaryClick(at: centerPoint(of: infoStripRect)), to: writeDescriptor)
    await terminal.frameSignal.wait {
      (terminal.visibleFrames.last ?? "").contains("Info body")
    }

    try writeAllBytes(
      sgrPrimaryClick(at: centerPoint(of: readerStripRect)), to: writeDescriptor)
    await terminal.frameSignal.wait {
      (terminal.visibleFrames.last ?? "").contains("Row 0")
    }

    try writeAllBytes(
      sgrPrimaryClick(at: centerPoint(of: jumpRect)), to: writeDescriptor)
    // The button records its own outcome, so this wait terminates whether or
    // not the proxy command found live scroll geometry; the asserts below
    // then distinguish the two.
    await terminal.frameSignal.wait {
      let frame = terminal.visibleFrames.last ?? ""
      return frame.contains("moved") || frame.contains("no-move")
    }
    await terminal.frameSignal.wait {
      !(terminal.visibleFrames.last ?? "Row 0").contains("Row 0")
        || (terminal.visibleFrames.last ?? "").contains("no-move")
    }

    closeTestDescriptor(writeDescriptor)
    didCloseWriteDescriptor = true

    let result = try await runTask.value

    closeTestDescriptor(readDescriptor)
    didCloseReadDescriptor = true

    let finalFrame = terminal.visibleFrames.last ?? ""
    #expect(result.exitReason == RunLoopExitReason.inputEnded)
    #expect(positionBox.value == .init(x: 0, y: 2))
    #expect(finalFrame.contains("moved"))
    #expect(finalFrame.contains("Row 2"))
    #expect(!finalFrame.contains("Row 0"))
  }

  /// Regression: the animation resolved-tree skip treated an empty
  /// `evaluatedNodeIDsThisFrame` set as proof that the whole resolved tree was
  /// reused. Gallery's Scroll Control tab can perform synthetic resolved-node
  /// work below its lazy `TabBody` without freshly evaluating a graph node, so
  /// reverse focus traversal from the scroll indicator reached animation
  /// injection with a changed `TabBody.viewNodeID` despite that empty set.
  /// The debug premise assertion then trapped before the frame could commit.
  ///
  /// Disabled on Linux: the serialized runtime lane freezes at this test's
  /// completion in ~20% of container runs — every thread idle, the frozen
  /// task mid-cancellation inside swift-testing with its status-record lock
  /// held. That is the `libswift_Concurrency` cancellation/enqueue race of
  /// KNOWN-TEST-FLAKES.md entry 14, not a defect in this test or the code it
  /// covers; the test stays live on macOS. Re-enable when the toolchain
  /// clears entry 14 (repro rig: org root `tools/entry14-lost-wakeup-repro`).
  @MainActor
  @Test(
    "reverse focus from a tab-hosted scroll view does not take the animation reuse skip",
    .disabled(
      if: runningOnLinux,
      "KNOWN-TEST-FLAKES entry 14: completion freezes the serialized Linux lane"
    )
  )
  func reverseFocusFromTabHostedScrollViewDoesNotTakeAnimationReuseSkip() async throws {
    let terminalSize = CellSize(width: 80, height: 24)
    let terminal = DamageRecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let inputReader = InjectedSceneTerminalInputReader()
    let scene = WindowGroup("Animation Skip Scroll Focus") {
      AnimationSkipScrollFocusFixture()
    }
    let runTask = Task {
      try await runTestSceneSession(
        scene: scene,
        sessionName: "InteractiveRuntimeTests.AnimationSkipScrollFocus",
        presentationSurface: terminal,
        inputReader: inputReader,
        signalReader: EmptySignalReader()
      )
    }

    await terminal.frameSignal.wait {
      (terminal.visibleFrames.last ?? "").contains("Scroll Control")
    }

    // Authored sections visit every button. Reach Up 2, then the scroll
    // indicator, before reversing from it to preserve the original journey.
    let inputBatches: [[UInt8]] = [
      [0x09],  // Top
      [0x09],  // Build
      [0x09],  // Errors
      [0x09],  // Bottom
      [0x09],  // Up 2
      [0x0D],
      [0x09],  // Down 2
      [0x09],  // Offset 6
      [0x09],  // Scroll indicator
      [0x0D],
      [0x1B, 0x5B, 0x5A],
    ]
    for bytes in inputBatches {
      let expectedFrameCount = terminal.visibleFrames.count + 1
      inputReader.send(bytes)
      await terminal.frameSignal.wait {
        terminal.visibleFrames.count >= expectedFrameCount
      }
    }

    inputReader.finish()
    let result = try await runTask.value

    #expect(result.exitReason == .inputEnded)
    #expect((terminal.visibleFrames.last ?? "").contains("up two rows (no change)"))
  }

  /// Gallery Navigation & Collections regression (2026-07-10): entering the
  /// tab via a tab-strip *click* and then pushing the `navigationDestination`
  /// stranded the entire root page while the destination stayed presented.
  /// The push frame's structural child diff tore down the departed root-page
  /// node unconditionally while sparing its visited descendants, and erased
  /// the hosted-detached ledger anchor `NavigationStack` had just recorded —
  /// decapitating the subtree beyond every teardown path (and beyond
  /// `recordDetachedHostedSubtree`'s stored-node guard, so the anchor could
  /// never re-form) until the pop re-committed it. Scene-hosted through the
  /// LIVE session run on purpose: neither the root-hosted RunLoop harness nor
  /// a `WindowHostView`-wrapped RunLoop harness reproduces the strand — only
  /// the live scene session's input-driven frame path does.
  ///
  /// The census assertion samples the soundness probe's last-detail register
  /// for THIS session's identity marker instead of diffing the process-global
  /// counters: parallel suites' violations name their own identities, so a
  /// marker match is attributable to this session alone, and a counter diff
  /// would false-red on unrelated suites' deliberate oracle violations.
  @MainActor
  @Test(
    "navigation push after strip-click tab entry leaves no teardown-coherence strand"
  )
  func navigationPushAfterStripClickTabEntryLeavesNoStrand() async throws {
    var descriptors: [Int32] = [0, 0]
    #expect(openTestPipe(&descriptors, nonblockingRead: true) == 0)

    let readDescriptor = descriptors[0]
    let writeDescriptor = descriptors[1]
    var didCloseReadDescriptor = false
    var didCloseWriteDescriptor = false
    defer {
      if !didCloseReadDescriptor {
        closeTestDescriptor(readDescriptor)
      }
      if !didCloseWriteDescriptor {
        closeTestDescriptor(writeDescriptor)
      }
    }

    let terminalSize = CellSize(width: 76, height: 40)
    let terminal = DamageRecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let scene = WindowGroup("Nav Push Strand") {
      NavigationPushStrandFixture()
    }

    let inputReader = InputReader(fileDescriptor: readDescriptor)
    let runTask = Task {
      try await runTestSceneSession(
        scene: scene,
        sessionName: "InteractiveRuntimeTests.NavPushStrand",
        presentationSurface: terminal,
        inputReader: inputReader,
        signalReader: EmptySignalReader()
      )
    }

    await terminal.frameSignal.wait {
      (terminal.visibleFrames.last ?? "").contains("plain-pane")
    }

    // Enter the collections tab by clicking its strip item — the pointer
    // path re-resolves the tab content through stored evaluation contexts
    // (selective replay), the gallery entry shape.
    let stripPoint = try #require(
      textCenter(of: "NavLab", in: terminal.visibleFrames.last ?? ""),
      "strip item not found in frame:\n\(terminal.visibleFrames.last ?? "")"
    )
    try writeAllBytes(sgrPrimaryClick(at: stripPoint), to: writeDescriptor)
    await terminal.frameSignal.wait {
      (terminal.visibleFrames.last ?? "").contains("Lazy row 0")
    }

    // Push the navigation destination directly after entry, with no
    // intervening interactions — the gallery reproduction sequence.
    let pushPoint = try #require(
      textCenter(of: "Open selected detail", in: terminal.visibleFrames.last ?? ""),
      "push button not found in frame:\n\(terminal.visibleFrames.last ?? "")"
    )
    try writeAllBytes(sgrPrimaryClick(at: pushPoint), to: writeDescriptor)
    await terminal.frameSignal.wait {
      (terminal.visibleFrames.last ?? "").contains("detail-pane")
    }

    // The strand (when present) re-records a leak naming this session's
    // identity in the census detail on every presented frame. Render several
    // presented idle frames — a Tab keypress reliably schedules a focus
    // frame — sampling the last-detail register after each; the fix keeps a
    // marker match from ever appearing.
    var strandDetail: String?
    for _ in 0..<4 {
      let framesBeforePresentedIdle = terminal.visibleFrames.count
      try writeAllBytes([0x09], to: writeDescriptor)
      await terminal.frameSignal.wait {
        terminal.visibleFrames.count > framesBeforePresentedIdle
      }
      if let detail =
        SoundnessProbeConfiguration.lastViolationDetailByKind[.teardownCoherenceLeak],
        detail.contains("Nav-Push-Strand")
      {
        strandDetail = detail
        break
      }
    }
    #expect(
      strandDetail == nil,
      """
      presenting the navigation destination stranded stored node(s): \
      \(strandDetail ?? "")
      """
    )

    closeTestDescriptor(writeDescriptor)
    didCloseWriteDescriptor = true

    let result = try await runTask.value

    closeTestDescriptor(readDescriptor)
    didCloseReadDescriptor = true

    #expect(result.exitReason == RunLoopExitReason.inputEnded)
  }

  @MainActor
  @Test("handled pointer scrolling repaints ScrollView wrapping a List before follow-up input")
  func handledPointerScrollingRepaintsScrollViewWrappingListBeforeFollowUpInput() throws {
    let terminalSize = CellSize(width: 40, height: 10)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("InternalListScrollInvalidation")
    let scrollIdentity = testIdentity("InternalListScrollInvalidation", "Scroll")
    let scheduler = FrameScheduler()
    let view = ScrollWrappedListFixture(scrollIdentity: scrollIdentity)

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: scrollIdentity,
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    var environmentValues = EnvironmentValues()
    environmentValues.terminalAppearance = terminal.appearance
    environmentValues.terminalSize = terminalSize

    let runLoop = RunLoop(
      rootIdentity: rootIdentity,
      presentationSurface: terminal,
      terminalInputReader: ScriptedTerminalInputReader(events: []),
      signalReader: EmptySignalReader(),
      scheduler: scheduler,
      stateContainer: StateContainer(
        initialState: 0,
        invalidationIdentities: [rootIdentity]
      ),
      focusTracker: FocusTracker(
        invalidationIdentities: [rootIdentity]
      ),
      environmentValues: environmentValues,
      proposal: .init(width: terminalSize.width, height: terminalSize.height),
      viewBuilder: { _, _ in
        view
      }
    )

    scheduler.requestInvalidation(of: [rootIdentity])
    var renderedFrames = 0
    try runLoop.renderPendingFramesSync(renderedFrames: &renderedFrames)
    runLoop.renderer.enableSelectiveEvaluation()

    let before = terminal.frames.last ?? ""
    #expect(before.contains("List row 0"))

    #expect(
      runLoop.handle(
        .input(
          .mouse(
            .init(kind: .scrolled(deltaX: 0, deltaY: 8), location: centerPoint(of: scrollRect))
          ))) == nil)
    try runLoop.renderPendingFramesSync(renderedFrames: &renderedFrames)

    let rendered = terminal.frames.last ?? ""
    #expect(rendered.contains("List row 1"))
    #expect(!rendered.contains("List row 0"))
  }

  @MainActor
  @Test("handled pointer scrolling repaints LayoutPicker-shaped structural ScrollView")
  func handledPointerScrollingRepaintsLayoutPickerShapedStructuralScrollView() async throws {
    let terminalSize = CellSize(width: 56, height: 14)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("LayoutPickerShapedScrollInvalidation")
    let view = LayoutsRootShapedScrollFixture()
    let scrollRect = try #require(
      renderedFirstScrollViewportRect(
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    _ = try await runTerminalInputHarness(
      terminal: terminal,
      events: Array(
        repeating: .mouse(
          .init(kind: .scrolled(deltaX: 0, deltaY: 1), location: centerPoint(of: scrollRect))
        ),
        count: 8
      ),
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )

    let rendered = terminal.frames.last ?? ""
    #expect(rendered.contains("Category 1"))
    #expect(!rendered.contains("Demo row 0-0"))
  }

  @MainActor
  @Test("clamped pointer scrolling does not schedule a frame when nothing changes")
  func clampedPointerScrollingDoesNotScheduleFrameWhenNothingChanges() throws {
    let terminalSize = CellSize(width: 20, height: 8)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("ClampedPointerScroll")
    let scrollIdentity = testIdentity("ClampedPointerScroll", "Scroll")
    let scheduler = FrameScheduler()
    let box = LockedBox(ScrollCellOffset.zero)

    let view =
      ScrollView(
        .vertical,
        position: Binding(
          get: { box.value },
          set: { box.value = $0 }
        )
      ) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<10) { index in
            Text("Mouse \(index)")
          }
        }
      }
      .id(scrollIdentity)
      .frame(width: 10, height: 5, alignment: .topLeading)

    var environmentValues = EnvironmentValues()
    environmentValues.terminalAppearance = terminal.appearance
    environmentValues.terminalSize = terminalSize

    let previewArtifacts = DefaultRenderer().render(
      view,
      context: .init(
        identity: rootIdentity,
        environmentValues: environmentValues
      ),
      proposal: .init(width: terminalSize.width, height: terminalSize.height)
    )
    let scrollRoute = try #require(
      previewArtifacts.semanticSnapshot.scrollRoutes.first { route in
        route.identity == scrollIdentity
      }
    )
    let focusIdentity = try #require(
      previewArtifacts.semanticSnapshot.focusRegions.first?.identity
    )
    let maxY = max(
      0,
      scrollRoute.contentBounds.size.height - scrollRoute.viewportRect.size.height
    )
    box.value = .init(x: 0, y: maxY)

    let runLoop = RunLoop(
      rootIdentity: rootIdentity,
      presentationSurface: terminal,
      terminalInputReader: ScriptedTerminalInputReader(events: []),
      signalReader: EmptySignalReader(),
      scheduler: scheduler,
      stateContainer: StateContainer(
        initialState: 0,
        invalidationIdentities: [rootIdentity]
      ),
      focusTracker: FocusTracker(
        invalidationIdentities: [rootIdentity]
      ),
      environmentValues: environmentValues,
      proposal: .init(width: terminalSize.width, height: terminalSize.height),
      viewBuilder: { _, _ in
        view
      }
    )

    scheduler.requestInvalidation(of: [rootIdentity])
    var renderedFrames = 0
    try runLoop.renderPendingFramesSync(renderedFrames: &renderedFrames)
    _ = runLoop.focusTracker.setFocus(to: focusIdentity)
    scheduler.reset()

    #expect(
      runLoop.handle(
        .input(
          .mouse(
            .init(
              kind: .scrolled(deltaX: 0, deltaY: 1),
              location: centerPoint(of: scrollRoute.viewportRect))
          ))) == nil)
    #expect(box.value == .init(x: 0, y: maxY))
    #expect(scheduler.consumeReadyFrame(at: .now()) == nil)
  }

  @MainActor
  @Test("button drag-out cancel prevents activation")
  func mouseDragOutCancelsButtonActivation() async throws {
    let box = MouseControlBox()
    let terminalSize = CellSize(width: 24, height: 8)
    let rootIdentity = testIdentity("CancelFixture")
    let view = Button("Tap") {
      box.buttonTaps += 1
    }
    .id(testIdentity("CancelFixture", "Button"))

    let buttonRect = try #require(
      renderedInteractionRect(
        for: primaryRouteID(for: testIdentity("CancelFixture", "Button")),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    _ = try await runTerminalInputHarness(
      terminal: RecordingTerminalHost(surfaceSizeProvider: { terminalSize }),
      events: [
        .mouse(.init(kind: .down(.primary), location: centerPoint(of: buttonRect))),
        .mouse(
          .init(
            kind: .dragged(.primary),
            location: Point(
              CellPoint(
                x: buttonRect.origin.x + buttonRect.size.width + 4,
                y: buttonRect.origin.y
              ))
          )
        ),
        .mouse(
          .init(
            kind: .up(.primary),
            location: Point(
              CellPoint(
                x: buttonRect.origin.x + buttonRect.size.width + 4,
                y: buttonRect.origin.y
              ))
          )
        ),
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )

    #expect(box.buttonTaps == 0)
  }

  @MainActor
  @Test("passive hover motion does not trigger an extra frame")
  func passiveHoverDoesNotTriggerExtraFrame() async throws {
    let box = MouseControlBox()
    let terminalSize = CellSize(width: 24, height: 8)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("HoverFixture")
    let view = Button("Tap") {
      box.buttonTaps += 1
    }
    .id(testIdentity("HoverFixture", "Button"))

    let buttonRect = try #require(
      renderedInteractionRect(
        for: primaryRouteID(for: testIdentity("HoverFixture", "Button")),
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let result = try await runTerminalInputHarness(
      terminal: terminal,
      events: [
        .mouse(.init(kind: .moved, location: centerPoint(of: buttonRect)))
      ],
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )

    #expect(result.renderedFrames == 1)
    #expect(box.buttonTaps == 0)
  }

  @MainActor
  @Test("run loop collapses queued scroll bursts into a small number of rendered updates")
  func runLoopBatchesQueuedScrollBursts() async throws {
    final class ScrollPositionBox: Sendable {
      private let storage = LockedBox(ScrollCellOffset.zero)

      var position: ScrollCellOffset {
        get { storage.value }
        set { storage.value = newValue }
      }
    }

    let box = ScrollPositionBox()
    let terminalSize = CellSize(width: 24, height: 10)
    let terminal = RecordingTerminalHost(
      surfaceSizeProvider: { terminalSize },
      presentObserver: {
        testSleep(microseconds: 5_000)
      }
    )
    let rootIdentity = testIdentity("BurstScrollFixture")
    let scrollIdentity = testIdentity("BurstScrollFixture", "Scroll")
    let view =
      ScrollView(
        .vertical,
        position: Binding(
          get: { box.position },
          set: { box.position = $0 }
        )
      ) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<30) { index in
            Text("Burst \(index)")
          }
        }
      }
      .id(scrollIdentity)
      .frame(width: 12, height: 4, alignment: .topLeading)

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: scrollIdentity,
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let events = (0..<20).map { _ in
      InputEvent.mouse(
        .init(
          kind: .scrolled(deltaX: 0, deltaY: 1),
          location: centerPoint(of: scrollRect)
        )
      )
    }

    let result = try await runTerminalInputHarness(
      terminal: terminal,
      events: events,
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )

    #expect(result.exitReason == .inputEnded)
    #expect(result.renderedFrames <= 6)
    #expect(box.position.y == 20)
  }

  @MainActor
  @Test("run loop collapses queued scroll bursts through LazyVStack content")
  func runLoopBatchesQueuedScrollBurstsWithLazyStacks() async throws {
    final class ScrollPositionBox: Sendable {
      private let storage = LockedBox(ScrollCellOffset.zero)

      var position: ScrollCellOffset {
        get { storage.value }
        set { storage.value = newValue }
      }
    }

    let box = ScrollPositionBox()
    let terminalSize = CellSize(width: 24, height: 10)
    let terminal = RecordingTerminalHost(
      surfaceSizeProvider: { terminalSize },
      presentObserver: {
        testSleep(microseconds: 5_000)
      }
    )
    let rootIdentity = testIdentity("BurstLazyScrollFixture")
    let scrollIdentity = testIdentity("BurstLazyScrollFixture", "Scroll")
    let view =
      ScrollView(
        .vertical,
        position: Binding(
          get: { box.position },
          set: { box.position = $0 }
        )
      ) {
        LazyVStack(alignment: .leading, spacing: 0) {
          ForEach(0..<30) { index in
            Text("Burst \(index)")
          }
        }
      }
      .id(scrollIdentity)
      .frame(width: 12, height: 4, alignment: .topLeading)

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: scrollIdentity,
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let events = (0..<20).map { _ in
      InputEvent.mouse(
        .init(
          kind: .scrolled(deltaX: 0, deltaY: 1),
          location: centerPoint(of: scrollRect)
        )
      )
    }

    let result = try await runTerminalInputHarness(
      terminal: terminal,
      events: events,
      rootIdentity: rootIdentity,
      terminalSize: terminalSize,
      viewBuilder: { view }
    )

    #expect(result.exitReason == .inputEnded)
    #expect(result.renderedFrames <= 6)
    #expect(box.position.y == 20)
  }

  @MainActor
  @Test("run loop emits viewport lifecycle transitions for full-lazy ForEach rows")
  func runLoopEmitsViewportLifecycleTransitionsForFullLazyRows() async throws {
    let recorder = RuntimeLifecycleRecorder()
    let terminalSize = CellSize(width: 24, height: 8)
    let terminal = RecordingTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("LazyForEachLifecycleRuntime")
    let scrollIdentity = testIdentity("LazyForEachLifecycleRuntime", "Scroll")
    let view =
      ScrollView(.vertical) {
        LazyVStack(alignment: .leading, spacing: 0) {
          ForEach(0..<4) { index in
            ScrollLifecycleRuntimeProbe(
              label: "row-\(index)",
              text: "Row \(index)",
              recorder: recorder
            )
          }
        }
      }.scrollIndicators(.hidden)
      .id(scrollIdentity)
      .frame(width: 12, height: 2, alignment: .topLeading)

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: scrollIdentity,
        in: view,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let inputReader = InjectedTerminalInputReader()
    let runTask = Task {
      try await runTerminalInputHarness(
        terminal: terminal,
        rootIdentity: rootIdentity,
        terminalSize: terminalSize,
        inputReader: inputReader,
        viewBuilder: { view }
      )
    }
    defer {
      inputReader.finish()
      runTask.cancel()
    }

    // A committed frame schedules its tasks but does not guarantee that they
    // have entered user code. Prove entry before scrolling removes row 0.
    #expect(await recorder.waitForEvent("taskStart:row-0"))
    #expect(await recorder.waitForEvent("taskStart:row-1"))
    inputReader.send(
      .mouse(.init(kind: .scrolled(deltaX: 0, deltaY: 1), location: centerPoint(of: scrollRect)))
    )

    // Keep the input stream open until the viewport transition starts row 2
    // and cancels row 0. EOF is allowed to cancel a task before it ever enters;
    // cancellation after EOF would not prove viewport-driven cancellation.
    #expect(await recorder.waitForEvent("taskStart:row-2"))
    #expect(await recorder.waitForEvent("taskCancel:row-0"))
    inputReader.finish()
    let result = try await runTask.value

    #expect(result.exitReason == .inputEnded)
    #expect(recorder.orderedEvents.contains("appear:row-0"))
    #expect(recorder.orderedEvents.contains("appear:row-1"))
    #expect(recorder.orderedEvents.contains("appear:row-2"))
    #expect(recorder.orderedEvents.contains("disappear:row-0"))
    #expect(recorder.orderedEvents.contains("taskStart:row-2"))
    #expect(recorder.orderedEvents.contains("taskCancel:row-0"))
    #expect(!recorder.events(matchingPrefix: "appear:").contains("appear:row-3"))
  }
}

private final class RecordingInvalidator: Invalidating {
  private(set) var requests: [Set<Identity>] = []

  func requestInvalidation(of identities: Set<Identity>) {
    requests.append(identities)
  }
}

private final class MockTerminalController: TerminalControlling {
  private let enterRawModeCallsStorage = LockedBox<Int>(0)
  private let restoreCallsStorage = LockedBox<Int>(0)
  private let writesStorage = LockedBox<[String]>([])

  var enterRawModeCalls: Int {
    enterRawModeCallsStorage.value
  }

  var restoreCalls: Int {
    restoreCallsStorage.value
  }

  private(set) var writes: [String] {
    get { writesStorage.value }
    set { writesStorage.value = newValue }
  }

  func isATTY(_: Int32) -> Bool {
    true
  }

  func enterRawMode(input _: Int32, output _: Int32) throws -> TerminalModeSnapshot {
    enterRawModeCallsStorage.withLock { $0 += 1 }
    return TerminalModeSnapshot()
  }

  func restore(_: TerminalModeSnapshot, input _: Int32, output _: Int32) throws {
    restoreCallsStorage.withLock { $0 += 1 }
  }

  func windowSize(of _: Int32) throws -> CellSize {
    .init(width: 80, height: 24)
  }

  func write(_ output: String, to _: Int32) throws {
    writesStorage.withLock { $0.append(output) }
  }

  func read(
    from _: Int32,
    maxBytes _: Int,
    timeoutMilliseconds _: Int
  ) throws -> [UInt8] {
    []
  }
}

private final class RecordingTerminalHost: PresentationSurface, HostGeometryPresentationSurface {
  var accessibilityPreferences = AccessibilityPreferences()

  func captureHostLayoutConfiguration() -> HostLayoutConfiguration {
    .init(
      size: surfaceSize, appearance: appearance, theme: theme,
      graphics: graphicsCapabilities, pointer: pointerInputCapabilities,
      accessibilityPreferences: accessibilityPreferences)
  }

  var surfaceSize: CellSize {
    surfaceSizeProvider()
  }
  let capabilityProfile: TerminalCapabilityProfile
  let appearance: TerminalAppearance
  /// Defaults to the terminal paradigm (`.cellOnly`, so no drag-to-pan).
  /// Direct-manipulation tests pass a touch-style declaration explicitly —
  /// panning is a host opt-in, and the run loop reads it from here rather
  /// than from the harness's seed environment.
  let pointerInputCapabilities: PointerInputCapabilities
  private(set) var frames: [String] = []
  private(set) var presentationMetrics: [TerminalPresentationMetrics] = []
  private(set) var presentedSurfaceSizes: [CellSize] = []
  private var lastPresentedSurface: RasterSurface?
  private let surfaceSizeProvider: () -> CellSize
  private let presentObserver: (() -> Void)?

  /// Notified after every appended frame, so a frame-gated input/signal
  /// reader can deliver its next scripted event the instant a frame commits.
  let frameSignal = MainActorConditionSignal()

  init(
    surfaceSizeProvider: @escaping () -> CellSize = { InteractiveDemoLayout.frameSize },
    capabilityProfile: TerminalCapabilityProfile = .previewUnicode,
    appearance: TerminalAppearance = .fallback,
    pointerInputCapabilities: PointerInputCapabilities = .cellOnly,
    presentObserver: (() -> Void)? = nil
  ) {
    self.surfaceSizeProvider = surfaceSizeProvider
    self.capabilityProfile = capabilityProfile
    self.appearance = appearance
    self.pointerInputCapabilities = pointerInputCapabilities
    self.presentObserver = presentObserver
  }

  func enableRawMode() throws {}
  func disableRawMode() throws {}
  func clearScreen() throws {}
  func moveCursor(to _: CellPoint) throws {}

  @discardableResult
  func present(_ surface: RasterSurface) throws -> TerminalPresentationMetrics {
    presentObserver?()
    let renderer = TerminalSurfaceRenderer(
      capabilityProfile: capabilityProfile
    )
    let rendered = renderer.render(surface)
    let plan = TerminalPresentationPlanner(
      capabilityProfile: capabilityProfile
    ).plan(
      previousSurface: lastPresentedSurface,
      currentSurface: surface
    )
    let bytesWritten: Int =
      switch plan.strategy {
      case .fullRepaint:
        TerminalPresentationMetrics.fullRepaint(
          for: surface,
          capabilityProfile: capabilityProfile
        ).bytesWritten
      case .incremental:
        plan.rowBatches.reduce(0) { partial, rowBatch in
          partial
            + cursorSequence(row: rowBatch.row, column: rowBatch.anchorColumn).utf8.count
            + rowBatch.renderedBatch.utf8.count
        }
      }
    let metrics = TerminalPresentationMetrics(
      bytesWritten: bytesWritten,
      linesTouched: plan.linesTouched,
      cellsChanged: plan.cellsChanged,
      strategy: plan.strategy == .fullRepaint ? .fullRepaint : .incremental
    )
    presentationMetrics.append(metrics)
    presentedSurfaceSizes.append(surface.size)
    frames.append(rendered.replacingOccurrences(of: "\r\n", with: "\n"))
    lastPresentedSurface = surface
    notifyFrameObservers()
    return metrics
  }

  func write(_ output: String) throws {
    frames.append(output.replacingOccurrences(of: "\r\n", with: "\n"))
    notifyFrameObservers()
  }

  /// The run loop only ever presents on the MainActor; `assumeIsolated`
  /// bridges these nonisolated protocol witnesses to the MainActor-isolated
  /// signal.
  private func notifyFrameObservers() {
    let frameSignal = self.frameSignal
    MainActor.assumeIsolated {
      frameSignal.notify()
    }
  }

  private func cursorSequence(row: Int, column: Int) -> String {
    "\u{001B}[\(max(1, row + 1));\(max(1, column + 1))H"
  }
}

private final class DamageRecordingTerminalHost: PresentationSurface,
  DamageAwarePresentationSurface,
  Sendable
{
  var surfaceSize: CellSize {
    surfaceSizeProvider()
  }
  let capabilityProfile: TerminalCapabilityProfile
  let appearance: TerminalAppearance
  var visibleFrames: [String] {
    state.value.visibleFrames
  }
  var presentationMetrics: [TerminalPresentationMetrics] {
    state.value.presentationMetrics
  }
  private let state = LockedBox(DamageRecordingTerminalHostState())
  private let surfaceSizeProvider: @Sendable () -> CellSize

  /// Fires after every `present`, so tests can `await` a frame condition
  /// directly instead of polling `visibleFrames` under a timeout.
  let frameSignal = ConditionSignal()

  init(
    surfaceSizeProvider: @escaping @Sendable () -> CellSize = { InteractiveDemoLayout.frameSize },
    capabilityProfile: TerminalCapabilityProfile = .previewUnicode,
    appearance: TerminalAppearance = .fallback
  ) {
    self.surfaceSizeProvider = surfaceSizeProvider
    self.capabilityProfile = capabilityProfile
    self.appearance = appearance
  }

  func enableRawMode() throws {}
  func disableRawMode() throws {}
  func clearScreen() throws {}
  func moveCursor(to _: CellPoint) throws {}

  @discardableResult
  func present(_ surface: RasterSurface) throws -> TerminalPresentationMetrics {
    try present(surface, damage: nil)
  }

  @discardableResult
  func present(
    _ surface: RasterSurface,
    damage: PresentationDamage?
  ) throws -> TerminalPresentationMetrics {
    let presentedMetrics = state.withLock { state in
      let renderer = TerminalSurfaceRenderer(
        capabilityProfile: capabilityProfile
      )
      let plan = TerminalPresentationPlanner(
        capabilityProfile: capabilityProfile
      ).plan(
        previousSurface: state.lastSubmittedSurface,
        currentSurface: surface,
        damage: damage
      )

      switch plan.strategy {
      case .fullRepaint:
        state.visibleSurface = surface
      case .incremental:
        if var visibleSurface = state.visibleSurface {
          let previousSurface = state.lastSubmittedSurface ?? visibleSurface
          let rowCount = max(
            max(previousSurface.cells.count, surface.cells.count),
            max(previousSurface.size.height, surface.size.height)
          )
          let rowsToDiff =
            if let damage {
              damage.dirtyRows
                .filter { $0 >= 0 && $0 < rowCount }
                .sorted()
            } else {
              Array(0..<rowCount)
            }

          let requiredWidth = max(
            visibleSurface.size.width,
            surface.size.width,
            previousSurface.size.width
          )
          let requiredHeight = max(
            visibleSurface.size.height,
            surface.size.height,
            previousSurface.size.height
          )
          if visibleSurface.cells.count < requiredHeight {
            visibleSurface.cells.append(
              contentsOf: Array(
                repeating: Array(repeating: RasterCell.empty, count: requiredWidth),
                count: requiredHeight - visibleSurface.cells.count
              )
            )
          }
          for row in visibleSurface.cells.indices
          where visibleSurface.cells[row].count < requiredWidth {
            visibleSurface.cells[row].append(
              contentsOf: Array(
                repeating: RasterCell.empty,
                count: requiredWidth - visibleSurface.cells[row].count
              )
            )
          }
          visibleSurface.size = .init(width: requiredWidth, height: requiredHeight)

          for row in rowsToDiff {
            let previousRow = row < previousSurface.cells.count ? previousSurface.cells[row] : []
            let currentRow = row < surface.cells.count ? surface.cells[row] : []
            let width = max(
              previousSurface.size.width,
              surface.size.width,
              previousRow.count,
              currentRow.count
            )
            let spans = renderer.diffSpans(
              previousRow: previousRow,
              currentRow: currentRow,
              width: width
            )

            for span in spans {
              for column in span {
                let cell =
                  if column < currentRow.count {
                    currentRow[column]
                  } else {
                    RasterCell.empty
                  }
                visibleSurface.cells[row][column] = cell
              }
            }
          }

          state.visibleSurface = visibleSurface
        } else {
          state.visibleSurface = surface
        }
      }

      let renderedVisibleSurface = renderer.render(state.visibleSurface ?? surface)
      state.visibleFrames.append(
        renderedVisibleSurface.replacingOccurrences(of: "\r\n", with: "\n")
      )
      state.lastSubmittedSurface = surface

      let metrics = TerminalPresentationMetrics(
        bytesWritten: 0,
        linesTouched: plan.linesTouched,
        cellsChanged: plan.cellsChanged,
        strategy: plan.strategy == .fullRepaint ? .fullRepaint : .incremental
      )
      state.presentationMetrics.append(metrics)
      return metrics
    }
    frameSignal.notify()
    return presentedMetrics
  }

  func write(_: String) throws {}
}

private struct DamageRecordingTerminalHostState: Sendable {
  var visibleFrames: [String] = []
  var presentationMetrics: [TerminalPresentationMetrics] = []
  var lastSubmittedSurface: RasterSurface?
  var visibleSurface: RasterSurface?
}

private func writeAllBytes(
  _ bytes: [UInt8],
  to fileDescriptor: Int32
) throws {
  var totalBytesWritten = 0

  try bytes.withUnsafeBytes { rawBuffer in
    guard let baseAddress = rawBuffer.baseAddress else {
      return
    }

    while totalBytesWritten < bytes.count {
      let nextAddress = unsafe baseAddress.advanced(by: totalBytesWritten)
      let bytesRemaining = bytes.count - totalBytesWritten
      // The Windows CRT write takes a UInt32 count and returns Int32.
      #if os(Windows)
        let bytesWritten = Int(unsafe _write(fileDescriptor, nextAddress, UInt32(bytesRemaining)))
      #else
        let bytesWritten = unsafe write(fileDescriptor, nextAddress, bytesRemaining)
      #endif
      guard bytesWritten >= 0 else {
        throw TerminalHostError.failedToWrite(errno: errno)
      }
      totalBytesWritten += bytesWritten
    }
  }
}

private func sgrScrollDown(
  at point: Point
) -> [UInt8] {
  let cell = point.containingCell
  return Array("\u{001B}[<65;\(cell.x + 1);\(cell.y + 1)M".utf8)
}

private func sgrPrimaryClick(
  at point: Point
) -> [UInt8] {
  let cell = point.containingCell
  return Array(
    "\u{001B}[<0;\(cell.x + 1);\(cell.y + 1)M\u{001B}[<0;\(cell.x + 1);\(cell.y + 1)m"
      .utf8
  )
}

private struct RunLoopInvalidationRecord: Equatable {
  let state: Int
  let identity: Identity
  let invalidatedIdentities: Set<Identity>
  let isSelfInvalidated: Bool
  let subtreeAffected: Bool
}

private final class RunLoopInvalidationRecorder: Sendable {
  private let recordsStorage = LockedBox<[RunLoopInvalidationRecord]>([])

  private(set) var records: [RunLoopInvalidationRecord] {
    get { recordsStorage.value }
    set { recordsStorage.value = newValue }
  }

  func record(_ record: RunLoopInvalidationRecord) {
    recordsStorage.withLock { $0.append(record) }
  }
}

@MainActor
private func interactiveProbeTextNode(
  _ content: String,
  in context: ResolveContext
) -> ResolvedNode {
  context.recordResolvedComputation()
  return ResolvedNode(
    identity: context.identity,
    kind: .view(.text),
    environmentSnapshot: context.environment,
    transactionSnapshot: context.transaction,
    drawPayload: .text(content)
  )
}

private struct RunLoopInvalidationProbeLeaf: PrimitiveView, IterativeResolvableView {
  let state: Int
  let recorder: RunLoopInvalidationRecorder

  package func resolveElements(in context: ResolveContext) -> [ResolvedNode] {
    recorder.record(
      RunLoopInvalidationRecord(
        state: state,
        identity: context.identity,
        invalidatedIdentities: context.invalidatedIdentities,
        isSelfInvalidated: context.isInvalidated(context.identity),
        subtreeAffected: context.invalidationAffectsSubtree()
      )
    )
    return [interactiveProbeTextNode("State \(state)", in: context)]
  }
}

private struct RunLoopInvalidationProbeRoot: PrimitiveView, IterativeResolvableView {
  let state: Int
  let recorder: RunLoopInvalidationRecorder

  package func makeResolveWork(in context: ResolveContext) -> ResolveWork<[ResolvedNode]> {
    context.recordResolvedComputation()
    recorder.record(
      RunLoopInvalidationRecord(
        state: state,
        identity: context.identity,
        invalidatedIdentities: context.invalidatedIdentities,
        isSelfInvalidated: context.isInvalidated(context.identity),
        subtreeAffected: context.invalidationAffectsSubtree()
      )
    )

    return resolveViewWork(
      RunLoopInvalidationProbeLeaf(
        state: state,
        recorder: recorder
      ),
      in: context.indexedChild(kind: .named("ProbeRoot"), index: 0)
    ).map { child in
      return [
        ResolvedNode(
          identity: context.identity,
          kind: .view(.init("ProbeRoot")),
          children: [child],
          environmentSnapshot: context.environment,
          transactionSnapshot: context.transaction
        )
      ]

    }
  }
}

private final class ReusedHandlerRecorder: Sendable {
  private struct State: Sendable {
    var actionCount = 0
    var keyEvents: [KeyEvent] = []
  }

  private let state = LockedBox(State())

  private(set) var actionCount: Int {
    get { state.value.actionCount }
    set { state.withLock { $0.actionCount = newValue } }
  }

  private(set) var keyEvents: [KeyEvent] {
    get { state.value.keyEvents }
    set { state.withLock { $0.keyEvents = newValue } }
  }

  func recordAction() {
    state.withLock { $0.actionCount += 1 }
  }

  func recordKey(_ event: KeyEvent) {
    state.withLock { $0.keyEvents.append(event) }
  }
}

private struct ReusedHandlerProbe: PrimitiveView, IterativeResolvableView {
  let recorder: ReusedHandlerRecorder

  package func resolveElements(in context: ResolveContext) -> [ResolvedNode] {
    context.localActionRegistry?.register(identity: context.identity) {
      recorder.recordAction()
      return true
    }
    context.localKeyHandlerRegistry?.register(
      identity: context.identity,
      keyPressHandler: { keyPress in
        recorder.recordKey(keyPress.key)
        return true
      }
    )
    return [interactiveProbeTextNode("Interactive", in: context)]
  }
}

private struct ReusedHandlerRoot: PrimitiveView, IterativeResolvableView {
  let recorder: ReusedHandlerRecorder
  let dirtyLabel: String

  package func makeResolveWork(in context: ResolveContext) -> ResolveWork<[ResolvedNode]> {
    context.recordResolvedComputation()
    return resolveViewWork(
      ReusedHandlerProbe(recorder: recorder),
      in: context.indexedChild(kind: .named("Harness"), index: 0)
    ).map { interactiveChild in
      let dirtyChild = interactiveProbeTextNode(
        dirtyLabel,
        in: context.indexedChild(kind: .named("Harness"), index: 1)
      )
      return [
        ResolvedNode(
          identity: context.identity,
          kind: .view(.init("Harness")),
          children: [interactiveChild, dirtyChild],
          environmentSnapshot: context.environment,
          transactionSnapshot: context.transaction
        )
      ]

    }
  }
}

private final class LinkOpenRecorder: Sendable {
  private let destinationsStorage = LockedBox<[LinkDestination]>([])

  var destinations: [LinkDestination] {
    destinationsStorage.value
  }

  func record(_ destination: LinkDestination) {
    destinationsStorage.withLock { $0.append(destination) }
  }
}

private final class ScriptedInputReader: InputReading {
  private let scriptedEvents: [KeyPress]

  init(events: [KeyPress]) {
    scriptedEvents = events
  }

  convenience init(events: [KeyEvent]) {
    self.init(events: events.map { KeyPress($0) })
  }

  func events() -> AsyncStream<KeyPress> {
    AsyncStream { continuation in
      for event in scriptedEvents {
        continuation.yield(event)
      }
      continuation.finish()
    }
  }
}

private final class ScriptedTerminalInputReader: TerminalInputReading {
  private let scriptedEvents: [InputEvent]

  init(events: [InputEvent]) {
    scriptedEvents = events
  }

  func inputEvents() -> AsyncStream<InputEvent> {
    AsyncStream { continuation in
      for event in scriptedEvents {
        continuation.yield(event)
      }
      continuation.finish()
    }
  }
}

private final class SceneScriptedTerminalInputReader: InputReading, TerminalInputReading {
  private let scriptedEvents: [InputEvent]

  init(events: [InputEvent]) {
    scriptedEvents = events
  }

  func events() -> AsyncStream<KeyPress> {
    AsyncStream { continuation in
      continuation.finish()
    }
  }

  func inputEvents() -> AsyncStream<InputEvent> {
    AsyncStream { continuation in
      for event in scriptedEvents {
        continuation.yield(event)
      }
      continuation.finish()
    }
  }
}

private final class InjectedSceneTerminalInputReader: InputReading, TerminalInputReading {
  private let inputReader = InjectedTerminalInputReader()

  func send(
    _ bytes: [UInt8]
  ) {
    inputReader.send(bytes)
  }

  func finish() {
    inputReader.finish()
  }

  func events() -> AsyncStream<KeyPress> {
    AsyncStream { continuation in
      continuation.finish()
    }
  }

  func inputEvents() -> AsyncStream<InputEvent> {
    inputReader.inputEvents()
  }
}

private final class EmptySignalReader: SignalReading {
  func events() -> AsyncStream<String> {
    AsyncStream { continuation in
      continuation.finish()
    }
  }
}

/// A scripted runtime event delivered one host-frame commit after the
/// previous one — a deterministic, frame-gated stand-in for the wall-clock
/// delays the lifecycle tests used to space input/signals.
private struct TimedRuntimeEvent<Value: Sendable>: Sendable {
  let value: Value
}

private actor AsyncEventGate {
  private var isOpen = false
  private var waiters: [CheckedContinuation<Void, Never>] = []

  func wait() async {
    if isOpen {
      return
    }

    await withCheckedContinuation { continuation in
      if isOpen {
        continuation.resume()
        return
      }
      waiters.append(continuation)
    }
  }

  func open() {
    guard !isOpen else {
      return
    }
    isOpen = true
    let continuations = waiters
    waiters.removeAll(keepingCapacity: false)

    for continuation in continuations {
      continuation.resume()
    }
  }
}

private final class GateInputReader: InputReading {
  private let gate: AsyncEventGate
  private let event: KeyPress

  init(
    gate: AsyncEventGate,
    event: KeyPress
  ) {
    self.gate = gate
    self.event = event
  }

  convenience init(
    gate: AsyncEventGate,
    event: KeyEvent
  ) {
    self.init(gate: gate, event: KeyPress(event))
  }

  func events() -> AsyncStream<KeyPress> {
    AsyncStream { continuation in
      let gate = gate
      let event = event
      let task = Task {
        await gate.wait()
        continuation.yield(event)
        continuation.finish()
      }

      continuation.onTermination = { _ in
        task.cancel()
      }
    }
  }
}

/// Drives a scripted sequence so each event lands one host-frame commit after
/// the previous one — re-checked on the host's `frameSignal`, never a clock.
private func runFrameGatedScript<Value: Sendable>(
  _ events: [TimedRuntimeEvent<Value>],
  frameSignal: MainActorConditionSignal,
  frameCount: @escaping @MainActor () -> Int,
  beforeEvents: (@Sendable () async -> Void)? = nil,
  yield: @escaping @Sendable (Value) -> Void,
  finish: @escaping @Sendable () -> Void
) -> Task<Void, Never> {
  Task { @MainActor in
    defer { finish() }
    await beforeEvents?()
    guard !Task.isCancelled else { return }
    for (index, event) in events.enumerated() {
      // Event `i` is delivered once the host has committed at least `i + 1`
      // frames. An *absolute* target (rather than "one more than last time")
      // is unaffected by how many frames already landed before this reader's
      // task was first scheduled, so it can never gate on a frame the run
      // loop will not produce.
      let target = index + 1
      await frameSignal.wait(until: { frameCount() >= target })
      guard !Task.isCancelled else { return }
      yield(event.value)
    }
  }
}

private final class TimedInputReader: InputReading {
  private let scriptedEvents: [TimedRuntimeEvent<KeyPress>]
  private let frameSignal: MainActorConditionSignal
  private let frameCount: @MainActor () -> Int
  private let finishAfterEvents: Bool
  private let beforeEvents: (@Sendable () async -> Void)?

  init(
    events: [TimedRuntimeEvent<KeyPress>],
    frameSignal: MainActorConditionSignal,
    frameCount: @escaping @MainActor () -> Int,
    finishAfterEvents: Bool = true,
    beforeEvents: (@Sendable () async -> Void)? = nil
  ) {
    scriptedEvents = events
    self.frameSignal = frameSignal
    self.frameCount = frameCount
    self.finishAfterEvents = finishAfterEvents
    self.beforeEvents = beforeEvents
  }

  convenience init(
    events: [TimedRuntimeEvent<KeyEvent>],
    frameSignal: MainActorConditionSignal,
    frameCount: @escaping @MainActor () -> Int,
    finishAfterEvents: Bool = true
  ) {
    self.init(
      events: events.map { .init(value: KeyPress($0.value)) },
      frameSignal: frameSignal,
      frameCount: frameCount,
      finishAfterEvents: finishAfterEvents
    )
  }

  func events() -> AsyncStream<KeyPress> {
    let finishAfterEvents = finishAfterEvents
    return AsyncStream { continuation in
      let task = runFrameGatedScript(
        scriptedEvents,
        frameSignal: frameSignal,
        frameCount: frameCount,
        beforeEvents: beforeEvents,
        yield: { continuation.yield($0) },
        finish: {
          if finishAfterEvents {
            continuation.finish()
          }
        }
      )
      continuation.onTermination = { _ in
        task.cancel()
      }
    }
  }
}

private final class TimedSignalReader: SignalReading {
  private let scriptedSignals: [TimedRuntimeEvent<String>]
  private let frameSignal: MainActorConditionSignal
  private let frameCount: @MainActor () -> Int
  private let beforeEvents: (@Sendable () async -> Void)?

  init(
    signals: [TimedRuntimeEvent<String>],
    frameSignal: MainActorConditionSignal,
    frameCount: @escaping @MainActor () -> Int,
    beforeEvents: (@Sendable () async -> Void)? = nil
  ) {
    scriptedSignals = signals
    self.frameSignal = frameSignal
    self.frameCount = frameCount
    self.beforeEvents = beforeEvents
  }

  func events() -> AsyncStream<String> {
    AsyncStream { continuation in
      let task = runFrameGatedScript(
        scriptedSignals,
        frameSignal: frameSignal,
        frameCount: frameCount,
        beforeEvents: beforeEvents,
        yield: { continuation.yield($0) },
        finish: { continuation.finish() }
      )
      continuation.onTermination = { _ in
        task.cancel()
      }
    }
  }
}

private struct LifecycleRuntimeState: Equatable, Sendable {
  var showChild = true
}

private final class RuntimeLifecycleRecorder: Sendable {
  private struct State: Sendable {
    var appearCountsAtPresent: [Int] = []
    var orderedEvents: [String] = []
  }

  private let state = LockedBox(State())

  /// Notified after every recorded event, so `waitForEvent` resumes the
  /// instant its event lands instead of polling under a timeout.
  private let eventSignal = ConditionSignal()

  private(set) var appearCountsAtPresent: [Int] {
    get { state.value.appearCountsAtPresent }
    set { state.withLock { $0.appearCountsAtPresent = newValue } }
  }

  private(set) var orderedEvents: [String] {
    get { state.value.orderedEvents }
    set { state.withLock { $0.orderedEvents = newValue } }
  }

  func record(_ event: String) {
    state.withLock { $0.orderedEvents.append(event) }
    eventSignal.notify()
  }

  func recordAppearCountAtPresent() {
    state.withLock { state in
      let appearCount = state.orderedEvents.filter { $0.hasPrefix("appear:") }.count
      state.appearCountsAtPresent.append(appearCount)
    }
  }

  func events(matchingPrefix prefix: String) -> [String] {
    state.withLock { $0.orderedEvents.filter { $0.hasPrefix(prefix) } }
  }

  /// Waits for a recorded event without polling, returning `false` if cancelled.
  /// `onWaiting` acknowledges a false predicate under the signal's registration
  /// lock. ConditionSignal owns cancellation and exactly-once removal.
  func waitForEvent(
    _ event: String,
    onWaiting: (@Sendable () -> Void)? = nil
  ) async -> Bool {
    do {
      try await eventSignal.wait(
        until: {
          let observed = self.contains(event)
          if !observed { onWaiting?() }
          return observed
        },
        for: "InteractiveRuntime lifecycle event '\(event)'",
        within: ProgressBudget(stages: 1),
        on: ManualStageClock()
      )
      return true
    } catch is CancellationError {
      return false
    } catch {
      Issue.record("\(error); observed events: \(orderedEvents)")
      return false
    }
  }

  func runUntilCancelled(
    identity: Identity
  ) async {
    record("taskStart:\(identity)")
    await parkUntilCancelled()
    record("taskCancel:\(identity)")
  }

  func runUntilCancelled(
    label: String
  ) async {
    record("taskStart:\(label)")
    await parkUntilCancelled()
    record("taskCancel:\(label)")
  }

  /// Suspends until the surrounding task is cancelled. `AsyncEvent.wait()` is
  /// cancellation-aware, so a never-fired event parks the task with no poll
  /// loop and resumes the instant cancellation arrives.
  private func parkUntilCancelled() async {
    await AsyncEvent().wait()
  }

  private func contains(_ event: String) -> Bool {
    state.withLock { $0.orderedEvents.contains(event) }
  }
}

private struct LifecycleRuntimeProbe: PrimitiveView, IterativeResolvableView {
  let recorder: RuntimeLifecycleRecorder
  let focusable: Bool

  package func resolveElements(in context: ResolveContext) -> [ResolvedNode] {
    let descriptor = TaskDescriptor(
      id: "\(context.identity)/task",
      priority: .medium
    )

    let appearHandlerID =
      context.localLifecycleRegistry?.registerAppear(
        identity: context.identity,
        ordinal: 0
      ) {
        recorder.record("appear:\(context.identity)")
      } ?? ""
    let disappearHandlerID =
      context.localLifecycleRegistry?.registerDisappear(
        identity: context.identity,
        ordinal: 0
      ) {
        recorder.record("disappear:\(context.identity)")
      } ?? ""
    context.localTaskRegistry?.register(
      identity: context.identity,
      registration: TaskRegistration(
        descriptor: descriptor,
        operation: {
          await recorder.runUntilCancelled(identity: context.identity)
        }
      )
    )

    var node = interactiveProbeTextNode("Lifecycle probe", in: context)
    node.lifecycleMetadata = .init(
      appearIDs: [appearHandlerID],
      disappearIDs: [disappearHandlerID],
      tasks: [descriptor]
    )
    if focusable {
      node.semanticMetadata = node.semanticMetadata.merging(
        .init(isFocusable: true)
      )
    }
    return [node]
  }
}

private struct ScrollLifecycleRuntimeProbe: PrimitiveView, IterativeResolvableView {
  let label: String
  let text: String
  let recorder: RuntimeLifecycleRecorder

  package func resolveElements(in context: ResolveContext) -> [ResolvedNode] {
    let descriptor = TaskDescriptor(
      id: "\(context.identity)/task",
      priority: .medium
    )

    let appearHandlerID =
      context.localLifecycleRegistry?.registerAppear(
        identity: context.identity,
        ordinal: 0
      ) {
        recorder.record("appear:\(label)")
      } ?? ""
    let disappearHandlerID =
      context.localLifecycleRegistry?.registerDisappear(
        identity: context.identity,
        ordinal: 0
      ) {
        recorder.record("disappear:\(label)")
      } ?? ""
    context.localTaskRegistry?.register(
      identity: context.identity,
      registration: TaskRegistration(
        descriptor: descriptor,
        operation: {
          await recorder.runUntilCancelled(label: label)
        }
      )
    )

    var node = interactiveProbeTextNode(text, in: context)
    node.lifecycleMetadata = .init(
      appearIDs: [appearHandlerID],
      disappearIDs: [disappearHandlerID],
      tasks: [descriptor]
    )
    return [node]
  }
}

private struct LifecycleRuntimeRoot: PrimitiveView, IterativeResolvableView {
  let state: LifecycleRuntimeState
  let recorder: RuntimeLifecycleRecorder
  let focusable: Bool

  package func makeResolveWork(in context: ResolveContext) -> ResolveWork<[ResolvedNode]> {
    context.recordResolvedComputation()
    let childrenWork: ResolveWork<[ResolvedNode]> =
      state.showChild
      ? resolveViewWork(
        LifecycleRuntimeProbe(recorder: recorder, focusable: focusable),
        in: context.indexedChild(kind: .named("RuntimeRoot"), index: 0)
      ).map { [$0] }
      : .value([])
    return childrenWork.map { children in
      return [
        ResolvedNode(
          identity: context.identity,
          kind: .view(.init("RuntimeRoot")),
          children: children,
          environmentSnapshot: context.environment,
          transactionSnapshot: context.transaction
        )
      ]

    }
  }
}

@MainActor
private func modernTextFeatureFixture(
  displayedInput: String
) -> AnyView {
  AnyView(
    VStack(alignment: .leading, spacing: 0) {
      Text("Wide: \u{754C}\u{1F642}e\u{301} cells align")
        .frame(width: 32, height: 1, alignment: .leading)
      Text("Clip: [\(displayedInput)] orbit preview stays inside the viewport")
        .lineLimit(1)
        .truncationMode(.tail)
        .frame(width: 24, height: 1, alignment: .leading)
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 0) {
          Text("Scroll: viewport clips overflow")
          Text("Scroll: semantic content bounds persist")
          Text("Scroll: runtime offset comes next")
        }
      }
      .frame(width: 32, height: 1, alignment: .leading)
      Text("Style run: accent emphasis")
        .bold()
        .underline(pattern: .dash, color: .yellow)
        .strikethrough(pattern: .dot, color: .red)
        .foregroundStyle(.tint)
        .drawMetadata(.init(opacity: 0.8))
        .lineLimit(1)
        .background {
          Rectangle().fill(.windowBackground)
        }
        .frame(width: 32, height: 1, alignment: .leading)
    }
    .frame(width: 32, height: 4, alignment: .topLeading)
    .foregroundStyle(.foreground)
    .tint(Color.cyan)
  )
}

@MainActor
private func makeRuntimeHarness(
  terminal: RecordingTerminalHost,
  events: [KeyPress]
) async throws -> RunLoopResult<InteractiveDemoState> {
  let inputReader = ScriptedInputReader(events: events)
  let signalReader = EmptySignalReader()
  let scheduler = FrameScheduler()
  let stateContainer = StateContainer(
    initialState: InteractiveDemoState(),
    invalidationIdentities: [InteractiveDemoIdentity.root]
  )
  let focusTracker = FocusTracker(
    invalidationIdentities: [InteractiveDemoIdentity.root]
  )
  var environmentValues = EnvironmentValues()
  environmentValues.interactiveDemoTerminalCapability = terminal.capabilityProfile
  environmentValues.terminalAppearance = terminal.appearance

  let runLoop = RunLoop(
    rootIdentity: InteractiveDemoIdentity.root,
    presentationSurface: terminal,
    inputReader: inputReader,
    signalReader: signalReader,
    scheduler: scheduler,
    stateContainer: stateContainer,
    focusTracker: focusTracker,
    keyHandler: handleFocusedInteractiveDemoInput(
      keyPress:focusedIdentity:stateContainer:
    ),
    environmentValues: environmentValues,
    viewBuilder: { state, focusedIdentity in
      interactiveDemoScene(
        state: state,
        focusedIdentity: focusedIdentity,
        bindings: interactiveDemoBindings(stateContainer: stateContainer)
      )
    }
  )

  return try await runLoop.run()
}

@MainActor
private func makeRuntimeHarness(
  terminal: RecordingTerminalHost,
  events: [KeyEvent]
) async throws -> RunLoopResult<InteractiveDemoState> {
  try await makeRuntimeHarness(
    terminal: terminal,
    events: events.map { KeyPress($0) }
  )
}

@MainActor
private func makeLifecycleRuntimeHarness(
  terminal: RecordingTerminalHost,
  recorder: RuntimeLifecycleRecorder,
  focusable: Bool = false,
  events: [TimedRuntimeEvent<KeyPress>],
  signals: [TimedRuntimeEvent<String>] = []
) async throws -> RunLoopResult<LifecycleRuntimeState> {
  // These fixtures assert cancellation of an entered operation. A frame alone
  // is not an entry barrier, and even an empty script must wait before EOF.
  let taskStartEvent = "taskStart:\(testIdentity("LifecycleRuntimeRoot", "RuntimeRoot[0]"))"
  let waitForTaskEntry: @Sendable () async -> Void = {
    _ = await recorder.waitForEvent(taskStartEvent)
  }
  let runLoop = RunLoop(
    rootIdentity: testIdentity("LifecycleRuntimeRoot"),
    presentationSurface: terminal,
    inputReader: TimedInputReader(
      events: events,
      frameSignal: terminal.frameSignal,
      frameCount: { terminal.frames.count },
      finishAfterEvents: signals.isEmpty,
      beforeEvents: waitForTaskEntry
    ),
    signalReader: TimedSignalReader(
      signals: signals,
      frameSignal: terminal.frameSignal,
      frameCount: { terminal.frames.count },
      beforeEvents: waitForTaskEntry
    ),
    scheduler: FrameScheduler(),
    stateContainer: StateContainer(
      initialState: LifecycleRuntimeState(),
      invalidationIdentities: [testIdentity("LifecycleRuntimeRoot")]
    ),
    focusTracker: FocusTracker(
      invalidationIdentities: [testIdentity("LifecycleRuntimeRoot")]
    ),
    keyHandler: { keyPress, _, stateContainer in
      guard keyPress == KeyPress(.character("t")) else {
        return .ignored
      }
      _ = stateContainer.mutate { state in
        state.showChild.toggle()
      }
      return .handled
    },
    viewBuilder: { state, _ in
      LifecycleRuntimeRoot(
        state: state,
        recorder: recorder,
        focusable: focusable
      )
    }
  )

  return try await runLoop.run()
}

@MainActor
private func makeLifecycleRuntimeHarness(
  terminal: RecordingTerminalHost,
  recorder: RuntimeLifecycleRecorder,
  focusable: Bool = false,
  events: [TimedRuntimeEvent<KeyEvent>],
  signals: [TimedRuntimeEvent<String>] = []
) async throws -> RunLoopResult<LifecycleRuntimeState> {
  try await makeLifecycleRuntimeHarness(
    terminal: terminal,
    recorder: recorder,
    focusable: focusable,
    events: events.map { event in
      .init(value: KeyPress(event.value))
    },
    signals: signals
  )
}

private func focusRegion(
  _ identity: Identity,
  x: Int = 0,
  y: Int = 0,
  width: Int = 5,
  height: Int = 1,
  scopePath: [Identity] = [],
  sectionIdentity: Identity? = nil
) -> FocusRegion {
  FocusRegion(
    identity: identity,
    rect: .init(
      origin: .init(x: x, y: y),
      size: .init(width: width, height: height)
    ),
    scopePath: scopePath,
    sectionIdentity: sectionIdentity
  )
}

@MainActor
private func scopeSectionFixture() -> some View {
  VStack(alignment: .leading, spacing: 0) {
    VStack(alignment: .leading, spacing: 0) {
      Button("Leading") {}
        .id(testIdentity("Root", "Scope", "Leading"))
      VStack(alignment: .leading, spacing: 0) {
        Button("First") {}
          .id(testIdentity("Root", "Scope", "Section", "First"))
        Button("Second") {}
          .id(testIdentity("Root", "Scope", "Section", "Second"))
      }
      .id(testIdentity("Root", "Scope", "Section"))
      .focusSection()
    }
    .id(testIdentity("Root", "Scope"))
    .focusScope()
  }
}

private struct ToastAutoDismissHarnessView: View {
  let terminalSize: CellSize

  @State private var isToastPresented = true

  var body: some View {
    Text("Workspace")
      .frame(
        width: terminalSize.width,
        height: terminalSize.height,
        alignment: .topLeading
      )
      .toast(
        "Action performed",
        isPresented: $isToastPresented,
        style: .success,
        duration: 0.01
      )
  }
}

private struct ImperativeAlertPresentationHarnessView: View {
  let terminalSize: CellSize

  var body: some View {
    EnvironmentReader(\.alertPresentationCoordinator) { coordinator in
      Text("Workspace")
        .frame(
          width: terminalSize.width,
          height: terminalSize.height,
          alignment: .topLeading
        )
        .onAppear {
          coordinator.present(
            PromptPresentationItem(
              id: "imperative-alert",
              title: "Imperative alert",
              surface: alertPromptPresentationSpec().prepareSurface(
                .init(identity: testIdentity("ImperativePresentation"))),
              actionPayloads: portalDeclaredBuilderChildren(from: Button("Dismiss") {}),
              messagePayloads: portalDeclaredBuilderChildren(
                from: Text("Presented after lifecycle commit.")),
              contentPayloads: [],
              dismiss: {}
            )
          )
        }
    }
  }
}

/// A touch-style host declaration for direct-manipulation tests: identical to
/// `.cellOnly` except that it opts into drag-to-pan, the way Android, iOS, and
/// coarse-pointer browsers do. Terminal hosts deliberately do not, so a pan
/// test that forgot to pass this would exercise the desktop paradigm instead.
private let panningPointerCapabilities = PointerInputCapabilities(
  supportsScrollPanning: true
)

/// Builds and mounts a `RunLoop` for momentum tests, wiring its frame-readiness
/// clock to `clock` so deadline-driven decay frames can be stepped determinist-
/// ically. Returns the live run loop; the caller injects pointer events via
/// `handle(.input(.mouse(…)))` (stamping `timestamp` for deterministic velocity)
/// and drives frames with the synchronous `renderPendingFramesSync`.
@MainActor
private func mountedMomentumRunLoop<V: View>(
  terminalSize: CellSize,
  rootIdentity: Identity,
  motion: RuntimeConfiguration.MotionMode = .normal,
  stableOutput: Bool = false,
  pointerInputCapabilities: PointerInputCapabilities = panningPointerCapabilities,
  clock: VirtualFrameClock,
  terminal: RecordingTerminalHost? = nil,
  viewBuilder: @escaping () -> V
) throws -> SwiftTUIRuntime.RunLoop<Int, V> {
  var environmentValues = EnvironmentValues()
  environmentValues.terminalSize = terminalSize

  let runLoop = RunLoop(
    rootIdentity: rootIdentity,
    presentationSurface: terminal
      ?? RecordingTerminalHost(
        surfaceSizeProvider: { terminalSize },
        pointerInputCapabilities: pointerInputCapabilities
      ),
    terminalInputReader: ScriptedTerminalInputReader(events: []),
    signalReader: EmptySignalReader(),
    scheduler: FrameScheduler(),
    stateContainer: StateContainer(
      initialState: 0,
      invalidationIdentities: [rootIdentity]
    ),
    focusTracker: FocusTracker(
      invalidationIdentities: [rootIdentity]
    ),
    environmentValues: environmentValues,
    runtimeConfiguration: RuntimeConfiguration(motion: motion, stableOutput: stableOutput),
    proposal: .init(width: terminalSize.width, height: terminalSize.height),
    viewBuilder: ScopedMapper { _ in
      viewBuilder()
    }
  )
  runLoop.frameClock = { [clock] in clock.now }

  // Mount the tree synchronously (mirrors RunLoop.run()'s pre-loop bootstrap).
  runLoop.scheduler.requestInvalidation(of: [rootIdentity])
  var frames = 0
  try runLoop.renderPendingFramesSync(renderedFrames: &frames)
  runLoop.renderer.enableSelectiveEvaluation()
  return runLoop
}

@MainActor
private func runTerminalInputHarness<V: View>(
  terminal: RecordingTerminalHost,
  events: [InputEvent] = [],
  rootIdentity: Identity,
  terminalSize: CellSize,
  configureEnvironmentValues: ((inout EnvironmentValues) -> Void)? = nil,
  inputReader: (any TerminalInputReading)? = nil,
  viewBuilder: @escaping () -> V
) async throws -> RunLoopResult<Int> {
  var environmentValues = EnvironmentValues()
  environmentValues.terminalAppearance = terminal.appearance
  environmentValues.terminalSize = terminalSize
  configureEnvironmentValues?(&environmentValues)

  let runLoop = RunLoop(
    rootIdentity: rootIdentity,
    presentationSurface: terminal,
    terminalInputReader: inputReader ?? ScriptedTerminalInputReader(events: events),
    signalReader: EmptySignalReader(),
    scheduler: FrameScheduler(),
    stateContainer: StateContainer(
      initialState: 0,
      invalidationIdentities: [rootIdentity]
    ),
    focusTracker: FocusTracker(
      invalidationIdentities: [rootIdentity]
    ),
    environmentValues: environmentValues,
    proposal: .init(width: terminalSize.width, height: terminalSize.height),
    viewBuilder: { _, _ in
      viewBuilder()
    }
  )

  return try await runLoop.run()
}

@MainActor
private func renderedInteractionRect<V: View>(
  for routeID: RouteID,
  in view: V,
  rootIdentity: Identity,
  terminalSize: CellSize,
  focusedIdentity: Identity? = nil
) -> CellRect? {
  var environmentValues = EnvironmentValues()
  environmentValues.terminalSize = terminalSize
  environmentValues.focusedIdentity = focusedIdentity

  let artifacts = DefaultRenderer().render(
    view,
    context: .init(
      identity: rootIdentity,
      environmentValues: environmentValues
    ),
    proposal: .init(width: terminalSize.width, height: terminalSize.height)
  )

  // Pairing (not exact) match: tests address regions by identity + kind, while
  // every snapshot region carries the minting node's `ownerNodeID`.
  return artifacts.semanticSnapshot.interactionRegions.first { region in
    region.routeID.pairsIgnoringOwner(with: routeID)
  }?.rect
}

@MainActor
private func renderedInteractionRect<V: View>(
  matchingLastComponent lastComponent: String,
  in view: V,
  rootIdentity: Identity,
  terminalSize: CellSize
) -> CellRect? {
  var environmentValues = EnvironmentValues()
  environmentValues.terminalSize = terminalSize

  let artifacts = DefaultRenderer().render(
    view,
    context: .init(
      identity: rootIdentity,
      environmentValues: environmentValues
    ),
    proposal: .init(width: terminalSize.width, height: terminalSize.height)
  )

  return artifacts.semanticSnapshot.interactionRegions.first { region in
    region.identity.lastComponent?.rawValue == lastComponent
  }?.rect
}

@MainActor
private func renderedFirstScrollViewportRect<V: View>(
  in view: V,
  rootIdentity: Identity,
  terminalSize: CellSize
) -> CellRect? {
  var environmentValues = EnvironmentValues()
  environmentValues.terminalSize = terminalSize

  let artifacts = DefaultRenderer().render(
    view,
    context: .init(
      identity: rootIdentity,
      environmentValues: environmentValues
    ),
    proposal: .init(width: terminalSize.width, height: terminalSize.height)
  )

  return artifacts.semanticSnapshot.scrollRoutes.first?.viewportRect
}

@MainActor
private func renderedScrollViewportRect<V: View>(
  for identity: Identity,
  in view: V,
  rootIdentity: Identity,
  terminalSize: CellSize
) -> CellRect? {
  var environmentValues = EnvironmentValues()
  environmentValues.terminalSize = terminalSize

  let artifacts = DefaultRenderer().render(
    view,
    context: .init(
      identity: rootIdentity,
      environmentValues: environmentValues
    ),
    proposal: .init(width: terminalSize.width, height: terminalSize.height)
  )

  return artifacts.semanticSnapshot.scrollRoutes.first { route in
    route.identity == identity
  }?.viewportRect
}

private func centerPoint(
  of rect: CellRect
) -> Point {
  Point(
    CellPoint(
      x: rect.origin.x + max(0, rect.size.width / 2),
      y: rect.origin.y + max(0, rect.size.height / 2)
    ))
}

private func leadingPoint(
  of rect: CellRect
) -> Point {
  Point(
    CellPoint(
      x: rect.origin.x,
      y: rect.origin.y + max(0, rect.size.height / 2)
    ))
}

private func trailingPoint(
  of rect: CellRect
) -> Point {
  Point(
    CellPoint(
      x: rect.origin.x + max(0, rect.size.width - 1),
      y: rect.origin.y + max(0, rect.size.height / 2)
    ))
}

private func topPoint(
  of rect: CellRect
) -> Point {
  Point(
    CellPoint(
      x: rect.origin.x + max(0, rect.size.width / 2),
      y: rect.origin.y
    ))
}

private func bottomPoint(
  of rect: CellRect
) -> Point {
  Point(
    CellPoint(
      x: rect.origin.x + max(0, rect.size.width / 2),
      y: rect.origin.y + max(0, rect.size.height - 1)
    ))
}

@MainActor
private final class MouseControlBox {
  var buttonTaps = 0
  var stepperValue = 1
  var sliderValue = 0
  var pickerSelection = 1
  var listSelection = 1
  var tableSelection = 1
  var scrollPosition = ScrollCellOffset.zero
  var text = ""
}

private struct ScrollWrappedListFixture: View {
  let scrollIdentity: Identity
  @State private var selection: Int?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text("Header")
      ScrollView {
        List(selection: $selection) {
          ForEach(0..<12) { index in
            Text("List row \(index)")
              .tag(index)
          }
        }
      }
      .id(scrollIdentity)
      .listStyle(.insetGrouped)
      Text("Footer")
    }
  }
}

private struct LayoutPickerShapedScrollFixture: View {
  @State private var selection: String?

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 0) {
        Text("SwiftTUI - Layouts")
        Text("64 layouts across 8 categories")
      }
      .padding(.horizontal, 1)
      Divider()
      ScrollView {
        List(selection: $selection, onActivate: { _ in }) {
          ForEach(0..<6) { section in
            Section("Category \(section)") {
              ForEach(0..<6) { row in
                VStack(alignment: .leading, spacing: 0) {
                  Text("Demo row \(section)-\(row)")
                  Text("Detail \(section)-\(row)")
                }
                .tag("\(section)-\(row)")
              }
            }
          }
        }
      }
      .listStyle(.insetGrouped)
      Divider()
      Text("up/down move - return open - ctrl-d quit")
        .padding(.horizontal, 1)
    }
    .panel(id: "layout-picker-shaped")
  }
}

private struct LayoutsRootShapedScrollFixture: View {
  @State private var selectedID: String?

  var body: some View {
    if let selectedID {
      Text("Selected \(selectedID)")
    } else {
      LayoutPickerShapedScrollFixture()
    }
  }
}

private struct StatefulImplicitPointerScrollFixture: View {
  @State private var fontNumber = 2

  var body: some View {
    ScrollView(.vertical) {
      EnvironmentReader(\.terminalAppearance) { _ in
        VStack(alignment: .leading, spacing: 0) {
          Stepper("Font", value: $fontNumber, in: 0...5)
          Text("Font \(fontNumber)")

          ForEach(0..<12) { index in
            Text("Row \(index)")
          }
        }
      }
    }
    .id(testIdentity("ImplicitPointerStatefulScrollFixture", "Scroll"))
    .frame(width: 12, height: 5, alignment: .topLeading)
  }
}

private struct TallExternalBindingScrollFixture: View {
  let scrollIdentity: Identity
  let positionBox: LockedBox<ScrollCellOffset>

  var body: some View {
    ScrollView(
      .vertical,
      position: Binding(
        get: { positionBox.value },
        set: { positionBox.value = $0 }
      )
    ) {
      VStack(alignment: .leading, spacing: 0) {
        ForEach(0..<30) { index in
          Text("Row \(index)")
        }
      }
    }
    .id(scrollIdentity)
    .frame(width: 20, height: 6, alignment: .topLeading)
  }
}

private struct AnimatingTallScrollFixture: View {
  let scrollIdentity: Identity
  let positionBox: LockedBox<ScrollCellOffset>

  var body: some View {
    ScrollView(
      .vertical,
      position: Binding(
        get: { positionBox.value },
        set: { positionBox.value = $0 }
      )
    ) {
      VStack(alignment: .leading, spacing: 0) {
        PhaseAnimator([RegressionPhase.a, .b, .c]) { phase in
          Text("Phase \(phase.label)")
        } animation: { _ in
          .linear(duration: .milliseconds(100))
        }
        ForEach(0..<25) { index in
          Text("Row \(index)")
        }
      }
    }
    .id(scrollIdentity)
    .frame(width: 24, height: 8, alignment: .topLeading)
  }
}

/// Mirrors the actual gallery animations tab body shape: a
/// `ScrollView` whose outer `.frame(maxWidth: .infinity, maxHeight:
/// .infinity)` modifier expands the viewport to fill the proposed
/// terminal area.  The other regression fixtures pin a tight
/// `.frame(width:height:)` which produces a different layout
/// proposal flow — this fixture exercises the gallery's exact
/// proposal-flow shape.
private struct GalleryShapedAnimatingScrollFixture: View {
  let scrollIdentity: Identity
  let positionBox: LockedBox<ScrollCellOffset>

  var body: some View {
    ScrollView(
      .vertical,
      position: Binding(
        get: { positionBox.value },
        set: { positionBox.value = $0 }
      )
    ) {
      VStack(alignment: .leading, spacing: 1) {
        PhaseAnimator([RegressionPhase.a, .b, .c]) { phase in
          Text("Phase \(phase.label)")
        } animation: { _ in
          .linear(duration: .milliseconds(100))
        }
        ForEach(0..<40) { index in
          Text("Gallery row \(index)")
        }
      }
      .padding(1)
    }
    .id(scrollIdentity)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

private struct TabHostedTallExternalBindingScrollFixture: View {
  enum TallExternalBindingTab: Hashable {
    case controls
    case logs
  }

  let scrollIdentity: Identity
  let positionBox: LockedBox<ScrollCellOffset>

  var body: some View {
    TabView(selection: .constant(TallExternalBindingTab.logs)) {
      Tab("Controls", value: TallExternalBindingTab.controls) {
        Text("Controls")
      }

      Tab("Logs", value: TallExternalBindingTab.logs) {
        TallExternalBindingScrollFixture(
          scrollIdentity: scrollIdentity,
          positionBox: positionBox
        )
      }
    }
  }
}

private struct TabStripEntryScrollReaderFixture: View {
  enum StripEntryTab: Hashable {
    case info
    case reader
  }

  var initialTab: StripEntryTab = .info
  let buttonIdentity: Identity
  let positionBox: LockedBox<ScrollCellOffset>

  var body: some View {
    // The tab host is a non-root child on purpose: the strip click's
    // selection write must dirty a NON-root node so the re-resolve rides
    // selective evaluation's stored-context replay (the gallery shape)
    // instead of a fresh root descent.
    VStack(alignment: .leading, spacing: 0) {
      Text("Fixture chrome")

      TabStripEntryTabHost(
        initialTab: initialTab,
        buttonIdentity: buttonIdentity,
        positionBox: positionBox
      )
    }
  }
}

private struct AnimationSkipScrollFocusFixture: View {
  private enum Selection: Hashable {
    case logo
    case counter
    case life
    case todo
    case forms
    case textInput
    case scrollControl
    case calculator
    case borders
    case presentation
    case navigation
    case images
    case animations
    case fileDrop
    case pointer
    case focus
    case tasks
  }

  @State private var selection = Selection.scrollControl
  @State private var showPalette = false

  var body: some View {
    TabView(selection: $selection) {
      Tab("Logo Breaker", value: Selection.logo) { Text("Logo") }
      Tab("Counter", value: Selection.counter) { Text("Counter") }
      Tab("Life", value: Selection.life) { Text("Life") }
      Tab("Todo", value: Selection.todo) { Text("Todo") }
      Tab("Forms & Containers", value: Selection.forms) { Text("Forms") }
      Tab("Text Input", value: Selection.textInput) { Text("Text Input") }
      Tab("Scroll Control", value: Selection.scrollControl) {
        AnimationSkipScrollFocusContent()
      }
      Tab("Calculator", value: Selection.calculator) { Text("Calculator") }
      Tab("Borders & Shapes", value: Selection.borders) { Text("Borders") }
      Tab("Presentation Lab", value: Selection.presentation) { Text("Presentation") }
      Tab("Navigation & Collections", value: Selection.navigation) { Text("Navigation") }
      Tab("Images", value: Selection.images) { Text("Images") }
      Tab("Animations", value: Selection.animations) { Text("Animations") }
      Tab("File Drop", value: Selection.fileDrop) { Text("File Drop") }
      Tab("Pointer Lab", value: Selection.pointer) { Text("Pointer") }
      Tab("Focus Context", value: Selection.focus) { Text("Focus") }
      Tab("Task Progress", value: Selection.tasks) { Text("Tasks") }
    }
    .tabViewStyle(.literalTabs)
    .toolbarItem(
      .init(
        title: "Palette",
        action: { showPalette = true }
      )
    )
    .panel(id: "animation-skip-scroll-focus")
    .keyCommand(
      "Palette",
      key: .character("k"),
      modifiers: .ctrl,
      action: { showPalette = true }
    )
    .paletteCommand(name: "Logo Breaker") { selection = .logo }
    .paletteCommand(name: "Counter") { selection = .counter }
    .paletteCommand(name: "Life") { selection = .life }
    .paletteCommand(name: "Todo") { selection = .todo }
    .paletteCommand(name: "Forms & Containers") { selection = .forms }
    .paletteCommand(name: "Text Input") { selection = .textInput }
    .paletteCommand(name: "Scroll Control") { selection = .scrollControl }
    .paletteCommand(name: "Calculator") { selection = .calculator }
    .paletteCommand(name: "Borders & Shapes") { selection = .borders }
    .paletteCommand(name: "Presentation Lab") { selection = .presentation }
    .paletteCommand(name: "Navigation & Collections") { selection = .navigation }
    .paletteCommand(name: "Images") { selection = .images }
    .paletteCommand(name: "Animations") { selection = .animations }
    .paletteCommand(name: "File Drop") { selection = .fileDrop }
    .paletteCommand(name: "Pointer Lab") { selection = .pointer }
    .paletteCommand(name: "Focus Context") { selection = .focus }
    .paletteCommand(name: "Task Progress") { selection = .tasks }
    .toolbar().toolbarStyle(.defaultBottom)
    .paletteSheet("Command palette", isPresented: $showPalette)
  }
}

private struct AnimationSkipScrollFocusContent: View {
  @State private var position = ScrollCellOffset.zero
  @State private var lastCommand = "ready"

  var body: some View {
    ScrollViewReader { proxy in
      VStack(alignment: .leading, spacing: 1) {
        Text("Scroll Control")
        HStack(spacing: 1) {
          Button("Top") {
            record("top edge", changed: proxy.scrollTo(edge: .top))
          }
          Button("Build") {
            record(
              "build anchored top",
              changed: proxy.scrollTo(rowIdentity(3), anchor: .top)
            )
          }
          Button("Errors") {
            record(
              "errors centered",
              changed: proxy.scrollTo(rowIdentity(7), anchor: .center)
            )
          }
          Button("Bottom") {
            record("bottom edge", changed: proxy.scrollTo(edge: .bottom))
          }
        }
        .focusSection()
        HStack(spacing: 1) {
          Button("Up 2") {
            record("up two rows", changed: proxy.scrollBy(y: -2))
          }
          Button("Down 2") {
            record("down two rows", changed: proxy.scrollBy(y: 2))
          }
          Button("Offset 6") {
            record("absolute offset six", changed: proxy.scrollTo(y: 6))
          }
        }
        .focusSection()
        ScrollView(
          .vertical,
          position: $position
        ) {
          VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<12) { index in
              Text("Row \(index)")
                .id(rowIdentity(index))
            }
          }
        }
        .frame(width: 72, height: 8, alignment: .topLeading)
        .border(style: .rounded)
        Text(lastCommand)
      }
      .padding(1)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
  }

  private func rowIdentity(_ index: Int) -> Identity {
    Identity(components: ["animation-skip-scroll-row-\(index)"])
  }

  private func record(
    _ label: String,
    changed: Bool
  ) {
    lastCommand = changed ? label : "\(label) (no change)"
  }
}

private struct TabStripEntryTabHost: View {
  typealias StripEntryTab = TabStripEntryScrollReaderFixture.StripEntryTab

  let buttonIdentity: Identity
  let positionBox: LockedBox<ScrollCellOffset>
  @State private var selection: StripEntryTab
  @State private var lastCommand = "ready"

  init(
    initialTab: StripEntryTab,
    buttonIdentity: Identity,
    positionBox: LockedBox<ScrollCellOffset>
  ) {
    self.buttonIdentity = buttonIdentity
    self.positionBox = positionBox
    _selection = State(initialValue: initialTab)
  }

  var body: some View {
    TabView(selection: $selection) {
      Tab("Info", value: StripEntryTab.info) {
        Text("Info body")
      }

      Tab("Reader", value: StripEntryTab.reader) {
        ScrollViewReader { proxy in
          VStack(alignment: .leading, spacing: 0) {
            Button("Jump") {
              lastCommand = proxy.scrollBy(y: 2) ? "moved" : "no-move"
            }
            .id(buttonIdentity)

            ScrollView(
              .vertical,
              position: Binding(
                get: { positionBox.value },
                set: { positionBox.value = $0 }
              )
            ) {
              VStack(alignment: .leading, spacing: 0) {
                ForEach(0..<10) { index in
                  Text("Row \(index)")
                }
              }
            }.scrollIndicators(.hidden)
              .frame(width: 8, height: 3, alignment: .topLeading)

            Text(lastCommand)
          }
        }
      }
    }
  }
}

private struct NavigationPushStrandFixture: View {
  var body: some View {
    // The tab host is a non-root child on purpose: the strip click's
    // selection write must dirty a NON-root node so tab entry rides
    // selective evaluation's stored-context replay (the gallery shape).
    VStack(alignment: .leading, spacing: 0) {
      Text("Fixture chrome")

      NavigationPushStrandTabHost()
    }
  }
}

private struct NavigationPushStrandTabHost: View {
  @State private var selection = 0

  var body: some View {
    TabView(selection: $selection) {
      Tab("PlainTab", value: 0) {
        Text("plain-pane")
      }

      Tab("NavLab", value: 1) {
        NavigationPushStrandPane()
      }
    }
  }
}

private struct NavigationPushStrandPane: View {
  @State private var selectedDoc = "overview"
  @State private var selectedTableRow = "queued"
  @State private var showingDetail = false

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 1) {
          Text("Navigation lab")
          Divider()
          HStack(alignment: .top, spacing: 2) {
            GroupBox("List selection") {
              List(selection: $selectedDoc) {
                Text("Overview").tag("overview")
                Text("Build lanes").tag("build-lanes")
              }
              .frame(width: 20, height: 4)
            }
            GroupBox("OutlineGroup") {
              OutlineGroup(Self.outlineNodes, children: \.children) { node in
                Text(node.title)
              }
              .frame(width: 24, height: 5, alignment: .topLeading)
            }
          }
          GroupBox("Lazy stacks") {
            VStack(alignment: .leading, spacing: 1) {
              LazyHStack(spacing: 1) {
                ForEach(0..<6, id: \.self) { index in
                  Text("H\(index)")
                }
              }
              LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(0..<3, id: \.self) { index in
                  Text("Lazy row \(index)")
                }
              }
            }
          }
          GroupBox("Table selection") {
            Table(
              selection: $selectedTableRow,
              columns: [
                TableColumn("State", width: 10),
                TableColumn("Count", width: 5, alignment: .trailing),
              ]
            ) {
              TableRow {
                Text("Queued")
                Text("3")
              }
              .tag("queued")
              TableRow {
                Text("Done")
                Text("8")
              }
              .tag("done")
            }
            .frame(height: 5)
          }
          Button("Open selected detail") {
            showingDetail = true
          }
          Spacer(minLength: 0)
        }
        .padding(1)
        .navigationDestination(isPresented: $showingDetail) {
          VStack(alignment: .leading, spacing: 1) {
            Text("detail-pane")
            Button("Done") {
              showingDetail = false
            }
          }
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }

  private static let outlineNodes: [NavigationPushStrandOutlineNode] = [
    .init(
      title: "Examples",
      children: [
        .init(title: "Terminal"),
        .init(title: "Web"),
      ]
    ),
    .init(title: "Coverage", children: [.init(title: "Build lanes")]),
  ]
}

private struct NavigationPushStrandOutlineNode: Identifiable, Sendable {
  let id: String
  let title: String
  let children: [NavigationPushStrandOutlineNode]?

  init(title: String, children: [NavigationPushStrandOutlineNode]? = nil) {
    id = title
    self.title = title
    self.children = children
  }
}

/// Center of `target`'s first occurrence in `frame`, in surface cell
/// coordinates — locates click targets by rendered text so fixtures need no
/// explicit `.id` identities (which would perturb the identity shapes under
/// test).
private func textCenter(of target: String, in frame: String) -> Point? {
  for (row, line) in frame.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
    let text = String(line)
    guard let range = text.range(of: target) else { continue }
    let column = text.distance(from: text.startIndex, to: range.lowerBound)
    return Point(CellPoint(x: column + target.count / 2, y: row))
  }
  return nil
}

private struct TabHostedGalleryShapedAnimatingScrollFixture: View {
  enum GalleryAnimatingTab: Hashable {
    case controls
    case animations
  }

  let scrollIdentity: Identity
  let positionBox: LockedBox<ScrollCellOffset>

  var body: some View {
    TabView(selection: .constant(GalleryAnimatingTab.animations)) {
      Tab("Controls", value: GalleryAnimatingTab.controls) {
        Text("Controls")
      }

      Tab("Animations", value: GalleryAnimatingTab.animations) {
        GalleryShapedAnimatingScrollFixture(
          scrollIdentity: scrollIdentity,
          positionBox: positionBox
        )
      }
    }
  }
}

private struct SigwinchLiteralTabOverflowFixture: View {
  var body: some View {
    TabView(selection: .constant("one")) {
      Tab("One", value: "one") {
        Text("One content")
      }

      Tab("Two", value: "two") {
        Text("Two content")
      }

      Tab("Three", value: "three") {
        Text("Three content")
      }

      Tab("Four", value: "four") {
        Text("Four content")
      }
    }
    .tabViewStyle(.literalTabs)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

private enum RegressionPhase: Equatable, Sendable {
  case a
  case b
  case c

  var label: String {
    switch self {
    case .a: "A"
    case .b: "B"
    case .c: "C"
    }
  }
}

/// Mirrors the gallery animations tab's **state ownership** shape: the
/// ScrollView receives no explicit `position` binding, so scroll state
/// lives in the ScrollView's own `@State private var internalPosition`.
/// The surrounding view also holds its own `@State` field to mimic the
/// gallery's multiple-@State view shape.
///
/// The earlier gallery regression fixtures passed an *external*
/// `LockedBox<ScrollCellOffset>` through a `Binding`, which bypasses the
/// internal state-slot dirtying path.  This fixture exercises the
/// internal-state path the gallery actually uses.
private struct InternalStateGalleryShapedFixture: View {
  @State private var unrelatedCounter: Int = 0

  var body: some View {
    ScrollView(.vertical) {
      VStack(alignment: .leading, spacing: 1) {
        PhaseAnimator([RegressionPhase.a, .b, .c]) { phase in
          Text("Phase \(phase.label)")
        } animation: { _ in
          .linear(duration: .milliseconds(100))
        }
        ForEach(0..<40) { index in
          Text("Gallery row \(index)")
        }
        // A hidden tap target so the outer @State field is reachable
        // from input tests; the visible behaviour is identical whether
        // it is present or not.  Keeping it ensures the state slot is
        // actually authored.
        Text("counter \(unrelatedCounter)")
      }
      .padding(1)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
  }
}

private struct TabHostedInternalStateGalleryFixture: View {
  enum InternalStateGalleryTab: Hashable {
    case controls
    case animations
  }

  // Mirrors the real gallery: the selection is @State-owned (not a
  // constant).  Even without navigating away first, a @State-backed
  // TabView selection exercises a different code path from
  // `.constant(...)` — the selection binding writes go through the
  // parent view's state container, which re-resolves the entire TabView
  // subtree on each write.
  @State private var selection: InternalStateGalleryTab = .animations

  var body: some View {
    TabView(selection: $selection) {
      Tab("Controls", value: InternalStateGalleryTab.controls) {
        Text("Controls")
      }

      Tab("Animations", value: InternalStateGalleryTab.animations) {
        InternalStateGalleryShapedFixture()
      }
    }
  }
}

private struct GalleryLikeScrollFixture: View {
  @State private var fontNumber = 2
  @State private var font: EmbeddedFigletFont = .small
  @State private var taskRuns = 0

  private var fontCount: Int {
    EmbeddedFigletFont.allCases.count
  }

  var body: some View {
    ScrollView(.vertical) {
      EnvironmentReader(\.terminalAppearance) { appearance in
        VStack(alignment: .leading, spacing: 1) {
          VStack(alignment: .leading, spacing: 0) {
            HStack {
              Stepper("", value: $fontNumber)
              Text(font.rawValue)
              Text("Task \(taskRuns)")
            }
            .task(id: fontNumber) {
              taskRuns += 1
              if fontNumber >= 0 && fontNumber < fontCount {
                font = EmbeddedFigletFont.allCases[fontNumber]
              } else {
                fontNumber = 0
              }
            }

            if fontNumber >= 0 && fontNumber < fontCount {
              TextFigure("Gallery", font: font)
                .foregroundStyle(Color.black)
                .padding(1)
                .background(Color.red)
                .padding(1)
            }
          }

          GroupBox("Terminal palette (host)") {
            VStack(alignment: .leading, spacing: 0) {
              ForEach(0..<16) { index in
                let hasColor = appearance.palette[index] != nil
                Text("Color \(index) \(hasColor ? "set" : "missing")")
              }
            }
          }

          GroupBox("Named colors") {
            VStack(alignment: .leading, spacing: 0) {
              ForEach(0..<9) { index in
                Text("Named \(index)")
              }
            }
          }

          GroupBox("Semantic roles") {
            VStack(alignment: .leading, spacing: 0) {
              ForEach(0..<6) { index in
                Text("Role \(index)")
              }
            }
          }
        }
      }
    }
    .id(testIdentity("GalleryLikeScrollFixture", "Scroll"))
    .frame(width: 30, height: 10, alignment: .topLeading)
  }
}

private struct RootAliasGalleryLikeScrollFixture: View {
  @State private var fontNumber = 2
  @State private var font: EmbeddedFigletFont = .small

  private var fontCount: Int {
    EmbeddedFigletFont.allCases.count
  }

  var body: some View {
    ScrollView(.vertical) {
      EnvironmentReader(\.terminalAppearance) { appearance in
        VStack(alignment: .leading, spacing: 1) {
          VStack(alignment: .leading, spacing: 0) {
            HStack {
              Stepper("", value: $fontNumber)
              Text(font.rawValue)
            }
            .task(id: fontNumber) {
              if fontNumber >= 0 && fontNumber < fontCount {
                font = EmbeddedFigletFont.allCases[fontNumber]
              } else {
                fontNumber = 0
              }
            }

            if fontNumber >= 0 && fontNumber < fontCount {
              TextFigure("Gallery", font: font)
                .foregroundStyle(Color.black)
                .padding(1)
                .background(Color.red)
                .padding(1)
            }
          }

          GroupBox("Terminal palette (host)") {
            VStack(alignment: .leading, spacing: 0) {
              ForEach(0..<16) { index in
                let hasColor = appearance.palette[index] != nil
                Text("Color \(index) \(hasColor ? "set" : "missing")")
              }
            }
          }

          GroupBox("Named colors") {
            VStack(alignment: .leading, spacing: 0) {
              ForEach(0..<9) { index in
                Text("Named \(index)")
              }
            }
          }

          GroupBox("Semantic roles") {
            VStack(alignment: .leading, spacing: 0) {
              ForEach(0..<6) { index in
                Text("Role \(index)")
              }
            }
          }
        }
      }
    }
  }
}

private struct LayoutHostedGalleryLikeScrollFixture: View {
  var body: some View {
    WindowHostLayout {
      LayoutHostedGalleryLikeScrollContent()
    }
  }
}

private struct LayoutHostedGalleryLikeScrollContent: View {
  @State private var fontNumber = 2
  @State private var font: EmbeddedFigletFont = .small

  private var fontCount: Int {
    EmbeddedFigletFont.allCases.count
  }

  var body: some View {
    ScrollView(.vertical) {
      EnvironmentReader(\.terminalAppearance) { appearance in
        VStack(alignment: .leading, spacing: 1) {
          VStack(alignment: .leading, spacing: 0) {
            HStack {
              Stepper("", value: $fontNumber)
              Text(font.rawValue)
            }
            .task(id: fontNumber) {
              if fontNumber >= 0 && fontNumber < fontCount {
                font = EmbeddedFigletFont.allCases[fontNumber]
              } else {
                fontNumber = 0
              }
            }

            if fontNumber >= 0 && fontNumber < fontCount {
              TextFigure("Gallery", font: font)
                .foregroundStyle(Color.black)
                .padding(1)
                .background(Color.red)
                .padding(1)
            }
          }

          GroupBox("Terminal palette (host)") {
            VStack(alignment: .leading, spacing: 0) {
              ForEach(0..<16) { index in
                let hasColor = appearance.palette[index] != nil
                Text("Color \(index) \(hasColor ? "set" : "missing")")
              }
            }
          }

          GroupBox("Named colors") {
            VStack(alignment: .leading, spacing: 0) {
              ForEach(0..<9) { index in
                Text("Named \(index)")
              }
            }
          }

          GroupBox("Semantic roles") {
            VStack(alignment: .leading, spacing: 0) {
              ForEach(0..<6) { index in
                Text("Role \(index)")
              }
            }
          }
        }
      }
    }
  }
}

@MainActor
private func mouseControlFixture(
  box: MouseControlBox
) -> some View {
  VStack(alignment: .leading, spacing: 1) {
    Button("Tap") {
      box.buttonTaps += 1
    }
    .id(testIdentity("MouseFixture", "Button"))

    Stepper(
      "Stepper",
      value: .init(
        get: { box.stepperValue },
        set: { box.stepperValue = $0 }
      ),
      in: 0...5
    )
    .id(testIdentity("MouseFixture", "Stepper"))

    Slider(
      "Slider",
      value: .init(
        get: { box.sliderValue },
        set: { box.sliderValue = $0 }
      ),
      in: 0...10
    )
    .id(testIdentity("MouseFixture", "Slider"))

    Picker(
      "Picker",
      selection: .init(
        get: { box.pickerSelection },
        set: { box.pickerSelection = $0 }
      )
    ) {
      Text("One").tag(1)
      Text("Two").tag(2)
      Text("Three").tag(3)
    }
    .pickerStyle(.segmented)
    .id(testIdentity("MouseFixture", "Picker"))

    List(
      selection: .init(
        get: { box.listSelection },
        set: { box.listSelection = $0 }
      )
    ) {
      Text("One").tag(1)
      Text("Two").tag(2)
      Text("Three").tag(3)
    }
    .listStyle(.plain)
    .id(testIdentity("MouseFixture", "List"))
    .frame(width: 18, height: 5, alignment: .topLeading)

    Table(
      selection: .init(
        get: { box.tableSelection },
        set: { box.tableSelection = $0 }
      ),
      columns: [.init("Name")]
    ) {
      TableRow {
        Text("One")
      }
      .tag(1)
      TableRow {
        Text("Two")
      }
      .tag(2)
    }
    .tableHeaders(.hidden)
    .id(testIdentity("MouseFixture", "Table"))
    .frame(width: 18, height: 5, alignment: .topLeading)

    ScrollView(
      .vertical,
      position: .init(
        get: { box.scrollPosition },
        set: { box.scrollPosition = $0 }
      )
    ) {
      VStack(alignment: .leading, spacing: 0) {
        ForEach(0..<6) { index in
          Text("Row \(index)")
        }
      }
    }
    .id(testIdentity("MouseFixture", "Scroll"))
    .frame(width: 10, height: 3, alignment: .topLeading)

    TextField(
      "Name",
      text: .init(
        get: { box.text },
        set: { box.text = $0 }
      )
    )
    .id(testIdentity("MouseFixture", "Field"))
  }
  .frame(width: 72, height: 48, alignment: .topLeading)
}

extension ResolvedNode {
  fileprivate func descendant(with identity: Identity) -> ResolvedNode? {
    if self.identity == identity {
      return self
    }

    for child in children {
      if let match = child.descendant(with: identity) {
        return match
      }
    }

    return nil
  }

  fileprivate func descendant(withText text: String) -> ResolvedNode? {
    if drawPayload == .text(text) {
      return self
    }

    for child in children {
      if let match = child.descendant(withText: text) {
        return match
      }
    }

    return nil
  }
}

extension InteractiveRuntimeTests {
  @Test(
    "Wheel notch consumed by a child onScrollWheel handler cancels an enclosing fling (touch-to-stop parity)"
  )
  func wheelConsumedByChildHandlerCancelsEnclosingFling() throws {
    final class Box { var position = ScrollCellOffset.zero }
    final class WheelCounter {
      private(set) var count = 0
      func tick() { count += 1 }
    }
    let box = Box()
    let wheels = WheelCounter()
    let terminalSize = CellSize(width: 20, height: 12)
    let rootIdentity = testIdentity("WheelFlingFixture")
    let scrollID = testIdentity("WheelFlingFixture", "Scroll")
    @MainActor func makeView() -> some View {
      ScrollView(
        .vertical,
        position: Binding(get: { box.position }, set: { box.position = $0 })
      ) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<200) { _ in
            Text("Wheel row")
              .onScrollWheel { _ in
                wheels.tick()
                return .handled
              }
          }
        }
      }
      .id(scrollID)
      .frame(width: 12, height: 6, alignment: .topLeading)
    }

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: scrollID, in: makeView(),
        rootIdentity: rootIdentity, terminalSize: terminalSize))

    let t0 = MonotonicInstant.now()
    let clock = VirtualFrameClock(t0)
    let runLoop = try mountedMomentumRunLoop(
      terminalSize: terminalSize, rootIdentity: rootIdentity,
      clock: clock, viewBuilder: makeView)

    var frames = 0
    let top = topPoint(of: scrollRect)

    let bindingSourceID = runLoop.localScrollPositionRegistry.bindingSourceID(for: scrollID)
    let started = runLoop.scrollMomentum.begin(
      identity: scrollID, offsetVelocity: Vector(dx: 0, dy: 30),
      canScrollX: false, canScrollY: true, now: t0, bindingSourceID: bindingSourceID)
    #expect(started)
    #expect(runLoop.scrollMomentum.hasActiveMomentum)

    _ = runLoop.handle(
      .input(.mouse(.init(kind: .scrolled(deltaX: 0, deltaY: 1), location: top, timestamp: t0))))
    try runLoop.renderPendingFramesSync(renderedFrames: &frames)
    #expect(wheels.count == 1)
    #expect(!runLoop.scrollMomentum.hasActiveMomentum)

    let restarted = runLoop.scrollMomentum.begin(
      identity: scrollID, offsetVelocity: Vector(dx: 0, dy: 30),
      canScrollX: false, canScrollY: true, now: t0, bindingSourceID: bindingSourceID)
    #expect(restarted)
    #expect(runLoop.scrollMomentum.hasActiveMomentum)
    _ = runLoop.handle(
      .input(.mouse(.init(kind: .down(.primary), location: top, timestamp: t0))))
    try runLoop.renderPendingFramesSync(renderedFrames: &frames)
    #expect(!runLoop.scrollMomentum.hasActiveMomentum)
  }

  @Test("A diagonal wheel notch over a single-axis scroll view scrolls it and cancels its fling")
  func diagonalWheelOverSingleAxisScrollCancelsFling() throws {
    final class Box { var position = ScrollCellOffset.zero }
    let box = Box()
    let terminalSize = CellSize(width: 20, height: 12)
    let rootIdentity = testIdentity("DiagonalWheelFixture")
    let scrollID = testIdentity("DiagonalWheelFixture", "Scroll")
    @MainActor func makeView() -> some View {
      ScrollView(
        .vertical,
        position: Binding(get: { box.position }, set: { box.position = $0 })
      ) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<200) { _ in
            Text("Wheel row")
          }
        }
      }
      .id(scrollID)
      .frame(width: 12, height: 6, alignment: .topLeading)
    }

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: scrollID, in: makeView(),
        rootIdentity: rootIdentity, terminalSize: terminalSize))

    let t0 = MonotonicInstant.now()
    let clock = VirtualFrameClock(t0)
    let runLoop = try mountedMomentumRunLoop(
      terminalSize: terminalSize, rootIdentity: rootIdentity,
      clock: clock, viewBuilder: makeView)

    var frames = 0
    let top = topPoint(of: scrollRect)
    let bindingSourceID = runLoop.localScrollPositionRegistry.bindingSourceID(for: scrollID)
    let started = runLoop.scrollMomentum.begin(
      identity: scrollID, offsetVelocity: Vector(dx: 0, dy: 30),
      canScrollX: false, canScrollY: true, now: t0, bindingSourceID: bindingSourceID)
    #expect(started)
    #expect(runLoop.scrollMomentum.hasActiveMomentum)

    // Host wheel events can carry both axes at once (one DOM wheel event is
    // one `mouse:scrolled` command). The vertical-only scroll view consumes
    // the vertical component, so the notch is an explicit reposition.
    _ = runLoop.handle(
      .input(.mouse(.init(kind: .scrolled(deltaX: 1, deltaY: 1), location: top, timestamp: t0))))
    try runLoop.renderPendingFramesSync(renderedFrames: &frames)
    #expect(box.position == ScrollCellOffset(x: 0, y: 1))
    #expect(!runLoop.scrollMomentum.hasActiveMomentum)
  }

  @Test("A diagonal wheel notch chains past a clamped single-axis scroll view")
  func diagonalWheelChainsPastClampedSingleAxisScroll() throws {
    final class Box {
      var outer = ScrollCellOffset.zero
      var inner = ScrollCellOffset(x: 0, y: 5)
    }
    let box = Box()
    let terminalSize = CellSize(width: 30, height: 12)
    let rootIdentity = testIdentity("DiagonalChainFixture")
    // Explicit identities make the two routes identity siblings, so only the
    // spatial chain can reach the enclosing horizontal scroll view.
    let outerID = testIdentity("DiagonalChainFixture", "Outer")
    let innerID = testIdentity("DiagonalChainFixture", "Inner")
    @MainActor func makeView() -> some View {
      ScrollView(.horizontal, position: Binding(get: { box.outer }, set: { box.outer = $0 })) {
        HStack(alignment: .top, spacing: 0) {
          ScrollView(.vertical, position: Binding(get: { box.inner }, set: { box.inner = $0 })) {
            VStack(alignment: .leading, spacing: 0) {
              ForEach(0..<8) { row in
                Text("Inner \(row)")
              }
            }
          }
          .scrollIndicators(.hidden)
          .id(innerID)
          .frame(width: 8, height: 3, alignment: .topLeading)
          Text(String(repeating: "-", count: 40))
        }
      }
      .scrollIndicators(.hidden)
      .id(outerID)
      .frame(width: 20, height: 4, alignment: .topLeading)
    }

    let innerRect = try #require(
      renderedScrollViewportRect(
        for: innerID, in: makeView(),
        rootIdentity: rootIdentity, terminalSize: terminalSize))
    let clock = VirtualFrameClock(MonotonicInstant.now())
    let runLoop = try mountedMomentumRunLoop(
      terminalSize: terminalSize, rootIdentity: rootIdentity,
      clock: clock, viewBuilder: makeView)

    // The inner view sits at its bottom edge and refuses the notch; the
    // horizontal component chains out to the enclosing scroll view.
    var frames = 0
    _ = runLoop.handle(
      .input(
        .mouse(.init(kind: .scrolled(deltaX: 1, deltaY: 1), location: topPoint(of: innerRect)))))
    try runLoop.renderPendingFramesSync(renderedFrames: &frames)
    #expect(box.inner == ScrollCellOffset(x: 0, y: 5))
    #expect(box.outer == ScrollCellOffset(x: 1, y: 0))
  }
}

// The two momentum journeys drive a fling to rest one 33 ms tick at a time
// with no iteration count to read from stressIterations(full:hotPath:). They
// sit at the 20 s hard bound on the amd64 runner class (13.3-20.7 s across
// the 0.19.x gate runs), so they run isolated in the core lane, which has no
// per-test duration bound (Scripts/data/runtime-shards.txt).
@MainActor
@Suite
struct ScrollMomentumJourneyTests {
  @MainActor
  @Test("A ScrollView body flick keeps gliding (momentum) after release, then settles")
  func scrollViewBodyFlickHasMomentum() throws {
    final class Box { var position = ScrollCellOffset.zero }
    let terminalSize = CellSize(width: 20, height: 12)
    let rootIdentity = testIdentity("FlingFixture")
    let scrollID = testIdentity("FlingFixture", "Scroll")
    let box = Box()
    @MainActor func makeView() -> some View {
      ScrollView(
        .vertical,
        position: Binding(get: { box.position }, set: { box.position = $0 })
      ) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<200) { index in
            Text("Row \(index)")
          }
        }
      }
      .id(scrollID)
      .frame(width: 12, height: 6, alignment: .topLeading)
    }

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: scrollID,
        in: makeView(),
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let t0 = MonotonicInstant.now()
    let clock = VirtualFrameClock(t0)
    let runLoop = try mountedMomentumRunLoop(
      terminalSize: terminalSize,
      rootIdentity: rootIdentity,
      clock: clock,
      viewBuilder: makeView
    )

    var frames = 0
    let bottom = bottomPoint(of: scrollRect)
    let top = topPoint(of: scrollRect)
    // A fast upward flick: press at the bottom, drag to the top within ~24 ms,
    // release. The drag itself pans; the release seeds the fling.
    _ = runLoop.handle(
      .input(.mouse(.init(kind: .down(.primary), location: bottom, timestamp: t0))))
    try runLoop.renderPendingFramesSync(renderedFrames: &frames)
    let tDrag = t0.advanced(by: .milliseconds(16))
    _ = runLoop.handle(
      .input(.mouse(.init(kind: .dragged(.primary), location: top, timestamp: tDrag))))
    try runLoop.renderPendingFramesSync(renderedFrames: &frames)
    let tUp = t0.advanced(by: .milliseconds(24))
    clock.now = tUp
    // Time advances within a drain pass in production. An invalidation echo
    // must not create a second, slightly later momentum deadline chain.
    runLoop.frameClock = { [clock] in
      let now = clock.now
      clock.now = now.advanced(by: .microseconds(1))
      return now
    }
    _ = runLoop.handle(.input(.mouse(.init(kind: .up(.primary), location: top, timestamp: tUp))))
    try runLoop.renderPendingFramesSync(renderedFrames: &frames)

    let offsetAtRelease = box.position.y
    #expect(offsetAtRelease > 0)  // the drag itself panned the content down
    #expect(runLoop.scrollMomentum.hasActiveMomentum)  // and a fling was armed

    // Drive the decay deterministically by stepping the frame-readiness clock at
    // the 33 ms tick cadence — no sleeps, no async loop.
    var nextTick = tUp.advanced(by: .milliseconds(33))
    var step = 0
    while runLoop.scrollMomentum.hasActiveMomentum, step < 600 {
      #expect(runLoop.scheduler.nextWakeInstant(after: clock.now) == nextTick)
      clock.now = nextTick
      try runLoop.renderPendingFramesSync(renderedFrames: &frames)
      nextTick = nextTick.advanced(by: .milliseconds(33))
      step += 1
    }

    let settled = box.position.y
    #expect(settled > offsetAtRelease)  // momentum carried it well past the release
    #expect(!runLoop.scrollMomentum.hasActiveMomentum)  // then it settled
    #expect(settled < 195)  // never overshot the content extent (maxScrollY = 194)

    // A settled fling does not drift further.
    clock.now = clock.now.advanced(by: .milliseconds(33))
    try runLoop.renderPendingFramesSync(renderedFrames: &frames)
    #expect(box.position.y == settled)
  }

  @Test("Momentum ticks repaint untracked Binding(get:set:) positions (R4-D)")
  func momentumTicksRepaintUntrackedBindingPositions() throws {
    // The registry `scrollBy` on a momentum tick writes through the authored
    // binding. A plain `Binding(get:set:)` position writes no state slot and
    // schedules nothing, and momentum ticks have no dispatch invalidation
    // (the wheel path's only scheduler for such bindings, kept by R1.6) —
    // so without the tick's own invalidation backstop the physics advance
    // while the presented pixels freeze at the release frame.
    final class Box { var position = ScrollCellOffset.zero }
    let terminalSize = CellSize(width: 20, height: 12)
    let rootIdentity = testIdentity("FlingRepaintFixture")
    let scrollID = testIdentity("FlingRepaintFixture", "Scroll")
    let box = Box()
    @MainActor func makeView() -> some View {
      ScrollView(
        .vertical,
        position: Binding(get: { box.position }, set: { box.position = $0 })
      ) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<200) { index in
            Text("Row \(index)")
          }
        }
      }
      .id(scrollID)
      .frame(width: 12, height: 6, alignment: .topLeading)
    }

    let scrollRect = try #require(
      renderedScrollViewportRect(
        for: scrollID,
        in: makeView(),
        rootIdentity: rootIdentity,
        terminalSize: terminalSize
      )
    )

    let t0 = MonotonicInstant.now()
    let clock = VirtualFrameClock(t0)
    let terminal = RecordingTerminalHost(
      surfaceSizeProvider: { terminalSize },
      pointerInputCapabilities: panningPointerCapabilities
    )
    let runLoop = try mountedMomentumRunLoop(
      terminalSize: terminalSize,
      rootIdentity: rootIdentity,
      clock: clock,
      terminal: terminal,
      viewBuilder: makeView
    )

    var frames = 0
    let bottom = bottomPoint(of: scrollRect)
    let top = topPoint(of: scrollRect)
    _ = runLoop.handle(
      .input(.mouse(.init(kind: .down(.primary), location: bottom, timestamp: t0))))
    try runLoop.renderPendingFramesSync(renderedFrames: &frames)
    let tDrag = t0.advanced(by: .milliseconds(16))
    _ = runLoop.handle(
      .input(.mouse(.init(kind: .dragged(.primary), location: top, timestamp: tDrag))))
    try runLoop.renderPendingFramesSync(renderedFrames: &frames)
    let tUp = t0.advanced(by: .milliseconds(24))
    _ = runLoop.handle(.input(.mouse(.init(kind: .up(.primary), location: top, timestamp: tUp))))
    try runLoop.renderPendingFramesSync(renderedFrames: &frames)

    let offsetAtRelease = box.position.y
    #expect(runLoop.scrollMomentum.hasActiveMomentum)

    clock.now = tUp
    var step = 0
    while runLoop.scrollMomentum.hasActiveMomentum, step < 600 {
      clock.now = clock.now.advanced(by: .milliseconds(33))
      try runLoop.renderPendingFramesSync(renderedFrames: &frames)
      step += 1
    }

    let settled = box.position.y
    try #require(
      settled > offsetAtRelease + 6,
      "the glide must carry well past the release for the pixel oracle to discriminate"
    )

    // The pixels must follow the physics: rows are one cell tall, so the
    // settled offset IS the top visible row index.
    let lastFrame = terminal.frames.last ?? ""
    #expect(
      lastFrame.contains("Row \(settled)"),
      """
      the presented surface froze at the release offset (\(offsetAtRelease)) while the \
      physics settled at \(settled):
      \(lastFrame)
      """
    )
  }
}
