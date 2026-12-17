import SwiftTUITestSupport
import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

@MainActor
@Suite
struct PointerHoverTests {
  @Test("hover effects preserve existing styling and restore it on exit")
  func hoverEffectPaint() throws {
    let terminal = HoverTerminalHost(surfaceSizeProvider: { CellSize(width: 20, height: 5) })
    let phases = HoverPhaseBox()
    let runLoop = makeHoverRunLoop(terminal: terminal) {
      Text("hover").italic().hoverEffect().onPointerHover { phases.append($0) }
    }
    try renderInitial(runLoop)
    let initial = try #require(terminal.surface)
    var frames = 0
    for x in [1, 2, 10] {
      _ = runLoop.handle(.input(.mouse(.init(kind: .moved, location: Point(x: Double(x), y: 0)))))
      try runLoop.renderPendingFramesSync(acquiredFrames: &frames)
      let surface = try #require(terminal.surface)
      #expect(surface.lines == initial.lines)
      let cell = try #require(surface.cells.first?.first)
      if x == 10 {
        #expect(surface.cells == initial.cells)
      } else {
        #expect(cell.style?.emphasis == [.italic, .reverse])
      }
    }
    #expect(
      phases.values == [.entered(Point(x: 1.5, y: 0.5)), .moved(Point(x: 2.5, y: 0.5)), .exited])
  }

  @Test("a shared hover effect only paints the hovered button and preserves activation")
  func sharedButtonEffect() throws {
    let taps = CounterBox()
    let effect = HoverEffect(emphasis: [.bold, .italic])
    let terminal = HoverTerminalHost(surfaceSizeProvider: { CellSize(width: 20, height: 5) })
    let runLoop = makeHoverRunLoop(terminal: terminal) {
      VStack(spacing: 0) {
        Button("First") { taps.increment() }.hoverEffect(effect)
        Button("Second") { taps.increment() }.hoverEffect(effect)
      }
    }
    try renderInitial(runLoop)
    let original = try #require(terminal.surface)
    func point(_ character: Character) throws -> Point {
      let row = try #require(
        original.cells.firstIndex { line in
          line.contains { $0.character == character }
        })
      let column = try #require(original.cells[row].firstIndex { $0.character == character })
      return Point(x: Double(column), y: Double(row))
    }
    let first = try point("F")
    let second = try point("S")
    var frames = 0
    func send(_ kind: MouseEvent.Kind, at point: Point) throws {
      _ = runLoop.handle(.input(.mouse(.init(kind: kind, location: point))))
      try runLoop.renderPendingFramesSync(acquiredFrames: &frames)
    }
    func isEmphasized(_ point: Point) throws -> Bool {
      let surface = try #require(terminal.surface)
      try #require(surface.lines == original.lines)
      let cell = surface.cells[Int(point.y)][Int(point.x)]
      return cell.style?.emphasis.contains([.bold, .italic]) == true
    }
    try send(.moved, at: first)
    #expect(try isEmphasized(first))
    #expect(try !isEmphasized(second))
    try send(.moved, at: second)
    #expect(try !isEmphasized(first))
    #expect(try isEmphasized(second))
    #expect(taps.value == 0)
    try send(.down(.primary), at: second)
    try send(.up(.primary), at: second)
    #expect(taps.value == 1)
  }

  @Test("disabling an effect during hover clears it even if a callback keeps the route alive")
  func toggleHoverEffect() throws {
    let toggles = CounterBox()
    let terminal = HoverTerminalHost(surfaceSizeProvider: { CellSize(width: 20, height: 5) })
    let runLoop = makeHoverRunLoop(terminal: terminal) {
      Text("toggle").hoverEffect(.lift, isEnabled: toggles.value.isMultiple(of: 2))
        .onPointerHover { _ in }
    }
    try renderInitial(runLoop)
    let original = try #require(terminal.surface)
    var frames = 0
    func move(to x: Double) throws {
      _ = runLoop.handle(.input(.mouse(.init(kind: .moved, location: Point(x: x, y: 0)))))
      try runLoop.renderPendingFramesSync(acquiredFrames: &frames)
    }
    try move(to: 1)
    #expect(terminal.surface?.cells != original.cells)
    toggles.increment()
    try renderInitial(runLoop)
    #expect(terminal.surface?.cells == original.cells)
    try move(to: 10)
    toggles.increment()
    try renderInitial(runLoop)
    #expect(terminal.surface?.cells == original.cells)
  }

  @Test("a disabled hover effect requests no tracking")
  func disabledHoverEffect() throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("DisabledHover"), size: .init(width: 12, height: 2)
    ) {
      Text("quiet").hoverEffect(.lift, isEnabled: false)
    }
    defer { harness.shutdown() }
    #expect(harness.pointerHoverHandlerCount == 0)
    let original = harness.frame
    try harness.movePointer(to: Point(x: 1, y: 0))
    #expect(harness.frame == original)
  }

  @Test("onPointerHover receives entered moved and exited phases")
  func hoverReceivesEnteredMovedExited() throws {
    let phases = HoverPhaseBox()
    let runLoop = makeHoverRunLoop {
      Text("hover")
        .onPointerHover { phase in
          phases.append(phase)
        }
    }

    try renderInitial(runLoop)

    _ = runLoop.handle(
      .input(
        .mouse(
          .init(
            kind: .moved,
            location: .subCell(
              location: Point(x: 1.2, y: 0.4),
              source: .terminalPixels,
              metrics: CellPixelMetrics(width: 8, height: 16, source: .reported)
            )
          )
        )
      )
    )
    _ = runLoop.handle(
      .input(
        .mouse(
          .init(
            kind: .moved,
            location: .subCell(
              location: Point(x: 2.4, y: 0.4),
              source: .webPixels,
              metrics: CellPixelMetrics(width: 8, height: 16, source: .reported)
            )
          )
        )
      )
    )
    _ = runLoop.handle(.input(.mouse(.init(kind: .moved, location: Point(x: 10, y: 4)))))

    #expect(
      phases.values == [
        .entered(Point(x: 1.2, y: 0.4)),
        .moved(Point(x: 2.4, y: 0.4)),
        .exited,
      ]
    )
  }

  @Test("hover registration toggles terminal all-motion mode")
  func hoverRegistrationTogglesTerminalAllMotionMode() throws {
    let terminal = HoverTerminalHost(surfaceSizeProvider: { CellSize(width: 20, height: 5) })
    let runLoop = makeHoverRunLoop(terminal: terminal) {
      Text("hover")
        .onPointerHover { _ in }
    }

    try renderInitial(runLoop)
    #expect(terminal.pointerHoverEnabledChanges == [true])
  }

  @Test("hover does not steal click gesture dispatch")
  func hoverDoesNotStealClickGestureDispatch() throws {
    let tapCount = CounterBox()
    let hoverPhases = HoverPhaseBox()
    let runLoop = makeHoverRunLoop {
      Text("tap")
        .onPointerHover { phase in
          hoverPhases.append(phase)
        }
        .onTapGesture {
          tapCount.increment()
        }
    }

    try renderInitial(runLoop)

    _ = runLoop.handle(.input(.mouse(.init(kind: .moved, location: Point(x: 0, y: 0)))))
    _ = runLoop.handle(.input(.mouse(.init(kind: .down(.primary), location: Point(x: 0, y: 0)))))
    _ = runLoop.handle(.input(.mouse(.init(kind: .up(.primary), location: Point(x: 0, y: 0)))))

    #expect(!hoverPhases.values.isEmpty)
    #expect(tapCount.value == 1)
  }
}

@MainActor
@Suite
struct ScrollWheelTests {
  @Test("a wheel handler on a non-overflowing ScrollView remains reachable")
  func nonOverflowingScrollViewWheelHandler() throws {
    let events = ScrollWheelEventBox()
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("NonOverflowingWheel"), size: .init(width: 20, height: 5)
    ) {
      ScrollView {
        Text("Short content").onTapGesture {}
      }.onScrollWheel { event in
        events.append(event)
        return .handled
      }
    }
    defer { harness.shutdown() }
    let point = try #require(harness.point(forText: "Short content"))
    _ = try harness.scrollPointer(at: point, deltaY: 1)
    #expect(events.values == [ScrollWheelEvent(deltaX: 0, deltaY: 1)])
  }

  @Test(
    "collection row wheel handlers can consume or pass through to List and Table",
    arguments: [false, true], [false, true])
  func collectionRowInterception(table: Bool, handled: Bool) throws {
    let events = ScrollWheelEventBox()
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("CollectionWheelInterception"),
      size: .init(width: 24, height: 8)
    ) {
      if table {
        Table(0..<10, id: \.self, columns: [TableColumn("Name", width: 16)]) { row in
          Text("Row \(row)").onScrollWheel { event in
            events.append(event)
            return handled ? .handled : .ignored
          }
        }.tableHeaders(.hidden)
      } else {
        List {
          ForEach(0..<10) { row in
            Text("Row \(row)").onScrollWheel { event in
              events.append(event)
              return handled ? .handled : .ignored
            }
          }
        }.listStyle(.plain)
      }
    }
    defer { harness.shutdown() }
    let initialFrame = harness.frame
    let point = try #require(
      harness.point(forText: "Row 0"), "Rendered collection: \(initialFrame)")
    let frame = try harness.scrollPointer(at: point, deltaY: 1)
    #expect(events.values == [ScrollWheelEvent(deltaX: 0, deltaY: 1)])
    if handled {
      #expect(frame == initialFrame)
    } else {
      #expect(frame != initialFrame)
      #expect(!frame.contains("Row 0"))
    }
  }

  @Test(
    "ignored content handlers run once before nested scroll boundary chaining",
    arguments: [false, true])
  func ignoredContentChainsAcrossSiblingScrollIdentities(atEdge: Bool) throws {
    let events = ScrollWheelEventBox()
    let inner = WheelPositionBox(y: atEdge ? 5 : 0)
    let outer = WheelPositionBox(y: 0)
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("NestedWheelInterception"), size: .init(width: 30, height: 8)
    ) {
      ScrollView(.vertical, position: outer.binding) {
        VStack(alignment: .leading, spacing: 0) {
          Text("Header")
          ScrollView(.vertical, position: inner.binding) {
            VStack(alignment: .leading, spacing: 0) {
              ForEach(0..<8) { row in
                Text("Inner \(row)")
                  .onScrollWheel { event in
                    events.append(event)
                    return .ignored
                  }
              }
            }
            .onScrollWheel { event in
              events.append(ScrollWheelEvent(deltaX: event.deltaX, deltaY: 100))
              return .ignored
            }
          }.scrollIndicators(.hidden)
            .id(testIdentity("NestedWheelInterception", "Inner"))
            .frame(width: 20, height: 3, alignment: .topLeading)
          ForEach(0..<8) { row in Text("Tail \(row)") }
        }
      }.scrollIndicators(.hidden)
        .id(testIdentity("NestedWheelInterception", "Outer"))
        .frame(width: 24, height: 6, alignment: .topLeading)
    }
    defer { harness.shutdown() }
    let point = try #require(harness.point(forText: atEdge ? "Inner 6" : "Inner 1"))
    let frame = try harness.scrollPointer(at: point, deltaY: 1)

    #expect(
      events.values == [
        ScrollWheelEvent(deltaX: 0, deltaY: 1),
        ScrollWheelEvent(deltaX: 0, deltaY: 100),
      ])
    #expect(inner.value.y == (atEdge ? 5 : 1))
    #expect(outer.value.y == (atEdge ? 1 : 0))
    #expect(frame.contains("Header") == !atEdge)
    #expect(frame.contains(atEdge ? "Inner 5" : "Inner 3"))
  }

  @Test(
    "content wheel handlers precede ScrollView, including at its edge",
    arguments: [false, true], [false, true])
  func contentWheelPrecedesScrollView(handled: Bool, atEdge: Bool) throws {
    let events = ScrollWheelEventBox()
    let position = WheelPositionBox(y: atEdge ? 5 : 0)
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("WheelInterception"), size: .init(width: 20, height: 5)
    ) {
      ScrollView(.vertical, position: position.binding) {
        VStack(alignment: .leading, spacing: 0) {
          ForEach(0..<8) { row in
            Text("Row \(row)")
              .onScrollWheel { event in
                events.append(event)
                return handled ? .handled : .ignored
              }
          }
        }
      }.scrollIndicators(.hidden)
        .id(testIdentity("WheelInterception", "Scroll"))
        .frame(width: 16, height: 3, alignment: .topLeading)
    }
    defer { harness.shutdown() }
    let initialFrame = harness.frame
    let focus = harness.runLoop.focusTracker.currentFocusIdentity
    let point = try #require(harness.point(forText: atEdge ? "Row 6" : "Row 1"))
    let frame = try harness.scrollPointer(at: point, deltaY: 1)

    #expect(events.values == [ScrollWheelEvent(deltaX: 0, deltaY: 1)])
    #expect(position.value.y == (atEdge ? 5 : handled ? 0 : 1))
    #expect(harness.runLoop.focusTracker.currentFocusIdentity == focus)
    if handled || atEdge {
      #expect(frame == initialFrame)
    } else {
      #expect(!frame.contains("Row 0"))
      #expect(frame.contains("Row 3"))
    }
  }

  @Test("onScrollWheel receives deltas and ignores other pointer events")
  func wheelReceivesOnlyScrollEvents() throws {
    let events = ScrollWheelEventBox()
    let runLoop = makeHoverRunLoop {
      Text("wheel")
        .onScrollWheel { event in
          events.append(event)
          return .handled
        }
    }

    try renderInitial(runLoop)

    _ = runLoop.handle(.input(.mouse(.init(kind: .moved, location: Point(x: 1, y: 0)))))
    _ = runLoop.handle(
      .input(
        .mouse(
          .init(
            kind: .scrolled(deltaX: -2, deltaY: 3),
            location: Point(x: 1, y: 0)
          )
        )
      )
    )

    #expect(events.values == [ScrollWheelEvent(deltaX: -2, deltaY: 3)])
  }

  @Test("ignored wheel events bubble to an enclosing handler")
  func ignoredWheelBubbles() throws {
    let events = ScrollWheelEventBox()
    let runLoop = makeHoverRunLoop {
      VStack {
        Text("child")
          .onScrollWheel { event in
            events.append(ScrollWheelEvent(deltaX: event.deltaX, deltaY: 100))
            return .ignored
          }
      }
      .onScrollWheel { event in
        events.append(event)
        return .handled
      }
    }

    try renderInitial(runLoop)
    _ = runLoop.handle(
      .input(
        .mouse(
          .init(
            kind: .scrolled(deltaX: 1, deltaY: 2),
            location: Point(x: 1, y: 0)
          )
        )
      )
    )

    #expect(
      events.values == [
        ScrollWheelEvent(deltaX: 1, deltaY: 100),
        ScrollWheelEvent(deltaX: 1, deltaY: 2),
      ]
    )
  }
}

@MainActor
private final class HoverPhaseBox {
  private(set) var values: [HoverPhase] = []

  func append(_ phase: HoverPhase) {
    values.append(phase)
  }
}

@MainActor
private final class ScrollWheelEventBox {
  private(set) var values: [ScrollWheelEvent] = []

  func append(_ event: ScrollWheelEvent) {
    values.append(event)
  }
}

@MainActor
private final class WheelPositionBox {
  var value: ScrollCellOffset

  init(y: Int) { value = .init(x: 0, y: y) }

  var binding: Binding<ScrollCellOffset> {
    Binding(get: { self.value }, set: { self.value = $0 })
  }
}

@MainActor
private final class CounterBox {
  private(set) var value = 0

  func increment() {
    value += 1
  }
}

@MainActor
private func makeHoverRunLoop<V: View>(
  terminal: HoverTerminalHost? = nil,
  @ViewBuilder content: @escaping () -> V
) -> RunLoop<Int, V> {
  let terminalSize = CellSize(width: 20, height: 5)
  let terminal = terminal ?? HoverTerminalHost(surfaceSizeProvider: { terminalSize })
  let rootIdentity = testIdentity("PointerHoverRoot")
  var environmentValues = EnvironmentValues()
  environmentValues.terminalAppearance = terminal.appearance
  environmentValues.terminalSize = terminalSize
  let focusTracker = FocusTracker(invalidationIdentities: [rootIdentity])
  let runLoop = RunLoop(
    rootIdentity: rootIdentity,
    host: terminal,
    terminalInputReader: HoverInputReader(),
    signalReader: HoverSignalReader(),
    scheduler: FrameScheduler(),
    sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [rootIdentity]),
    focusTracker: focusTracker,
    environmentValues: environmentValues,
    proposal: .init(width: terminalSize.width, height: terminalSize.height),
    viewBuilder: { _, _ in content() }
  )
  focusTracker.invalidator = runLoop.scheduler
  return runLoop
}

@MainActor
private func renderInitial<State, V: View>(_ runLoop: RunLoop<State, V>) throws {
  runLoop.scheduler.requestInvalidation(of: [runLoop.rootIdentity])
  var acquiredFrames = 0
  try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)
  runLoop.renderer.enableSelectiveEvaluation()
}

private final class HoverTerminalHost: TerminalHost {
  var surfaceSize: CellSize { surfaceSizeProvider() }
  let capabilityProfile: TerminalCapabilityProfile = .previewUnicode
  let appearance: TerminalAppearance = .fallback
  var graphicsCapabilities: TerminalGraphicsCapabilities { .init() }
  var theme: Theme? { nil }
  private(set) var surface: RasterSurface?
  private(set) var pointerHoverEnabledChanges: [Bool] = []
  private let surfaceSizeProvider: () -> CellSize

  init(surfaceSizeProvider: @escaping () -> CellSize) {
    self.surfaceSizeProvider = surfaceSizeProvider
  }

  func enterSession() throws {}
  func exitSession() throws {}
  func writeInvalidatingBaseline(_: String) throws {}
  func clearScreen() throws {}
  func moveCursor(to _: CellPoint) throws {}

  func setPointerHoverEnabled(_ enabled: Bool) throws {
    pointerHoverEnabledChanges.append(enabled)
  }

  @discardableResult
  func present(_ surface: RasterSurface) throws -> HostOutputMetrics {
    self.surface = surface
    return HostOutputMetrics()
  }
}

private final class HoverInputReader: TerminalInputReading {
  func inputEvents() -> AsyncStream<InputEvent> {
    AsyncStream { $0.finish() }
  }
}

private final class HoverSignalReader: SignalReading {
  func events() -> AsyncStream<String> {
    AsyncStream { $0.finish() }
  }
}

extension ScrollWheelTests {
  @Test("non-overflowing scroll ancestors receive refused wheel events", arguments: [false, true])
  func nonOverflowingAncestorWheelHandlerWithClampedInner(atEdge: Bool) throws {
    let events = ScrollWheelEventBox()
    let inner = WheelPositionBox(y: atEdge ? 5 : 0)
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("NonOverflowingAncestorWheel"), size: .init(width: 30, height: 8)
    ) {
      ScrollView(.vertical) {  // The fixed inner viewport fits without outer overflow.
        ScrollView(.vertical, position: inner.binding) {
          VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<8) { row in Text("Inner \(row)") }
          }
        }
        .scrollIndicators(.hidden)
        .frame(width: 20, height: 3, alignment: .topLeading)
      }
      .onScrollWheel { event in
        events.append(event)
        return .handled
      }
      .scrollIndicators(.hidden)
      .frame(width: 24, height: 6, alignment: .topLeading)
    }
    defer { harness.shutdown() }
    let initialFrame = harness.frame
    let point = try #require(harness.point(forText: atEdge ? "Inner 6" : "Inner 1"))
    let frame = try harness.scrollPointer(at: point, deltaY: 1)
    #expect(events.values == (atEdge ? [ScrollWheelEvent(deltaX: 0, deltaY: 1)] : []))
    #expect(inner.value.y == (atEdge ? 5 : 1))
    #expect((frame == initialFrame) == atEdge)
  }

  @Test(
    "refused wheel notches bubble past a non-overflowing ScrollView to an overflowing ancestor",
    arguments: [false, true], [false, true])
  func refusedWheelBubblesPastNonOverflowingScrollView(atEdge: Bool, crossAxis: Bool) throws {
    let inner = WheelPositionBox(y: atEdge ? 5 : 0)
    let middle = WheelPositionBox(y: 0)
    let outer = WheelPositionBox(y: 0)
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("NonOverflowingMiddleWheel"), size: .init(width: 30, height: 10)
    ) {
      ScrollView(.vertical, position: outer.binding) {
        VStack(alignment: .leading, spacing: 0) {
          // The fixed inner viewport fits the middle vertically (overflowing
          // it horizontally in the cross-axis case), and the middle keeps its
          // default scroll-body wheel handler.
          ScrollView(crossAxis ? [.horizontal, .vertical] : .vertical, position: middle.binding) {
            ScrollView(.vertical, position: inner.binding) {
              VStack(alignment: .leading, spacing: 0) {
                ForEach(0..<8) { row in Text("Inner \(row)") }
              }
            }
            .scrollIndicators(.hidden)
            .frame(width: crossAxis ? 30 : 20, height: 3, alignment: .topLeading)
          }
          .scrollIndicators(.hidden)
          .frame(width: 24, height: 3, alignment: .topLeading)
          ForEach(0..<8) { row in Text("Below \(row)") }
        }
      }
      .scrollIndicators(.hidden)
      .frame(width: 28, height: 5, alignment: .topLeading)
    }
    defer { harness.shutdown() }
    let point = try #require(harness.point(forText: atEdge ? "Inner 6" : "Inner 1"))
    let frame = try harness.scrollPointer(at: point, deltaY: 1)
    #expect(inner.value.y == (atEdge ? 5 : 1))
    #expect(middle.value.y == 0)
    #expect(outer.value.y == (atEdge ? 1 : 0))
    #expect(frame.contains("Below 2") == atEdge)
  }
}

extension ScrollWheelTests {
  @Test("a wheel callback cannot replace a button's primary pointer handler")
  func wheelOnButtonPreservesActivation() throws {
    let events = ScrollWheelEventBox()
    let h = try StressRuntimeHarness(
      rootIdentity: testIdentity("ButtonWheelCallback"), size: .init(width: 20, height: 4)
    ) {
      Button("Activate") { events.append(.init(deltaX: 99, deltaY: 99)) }
        .onScrollWheel { event in
          events.append(event)
          return .ignored
        }
    }
    defer { h.shutdown() }
    _ = try h.clickText("Activate")
    #expect(events.values == [.init(deltaX: 99, deltaY: 99)])
  }

  @Test(
    "stacked wheel callbacks preserve order, fallback and primary control handlers across frames")
  func stackedCallbacksPreserveBodyHandler() throws {
    let events = ScrollWheelEventBox()
    let position = WheelPositionBox(y: 0)
    let h = try StressRuntimeHarness(
      rootIdentity: testIdentity("StackedWheelCallbacks"), size: .init(width: 24, height: 8)
    ) {
      ScrollView(.vertical, position: position.binding) {
        VStack(alignment: .leading, spacing: 0) {
          Button("Reset") { position.value.y = 0 }
          ForEach(0..<12) { row in Text("Row \(row)") }
        }
      }
      .onScrollWheel { event in
        events.append(.init(deltaX: 1, deltaY: event.deltaY))
        return .ignored
      }
      .onScrollWheel { event in
        events.append(.init(deltaX: 2, deltaY: event.deltaY))
        return event.deltaY == 2 ? .handled : .ignored
      }
      .scrollIndicators(.hidden).frame(width: 20, height: 4)
    }
    defer { h.shutdown() }
    for notch in 1...3 {
      _ = try h.scrollPointer(at: .init(x: 2, y: 1), deltaY: 1)
      #expect(position.value.y == notch)
      #expect(events.values.count == notch * 2)
      #expect(
        Array(events.values.suffix(2)) == [
          .init(deltaX: 2, deltaY: 1), .init(deltaX: 1, deltaY: 1),
        ])
    }
    _ = try h.scrollPointer(at: .init(x: 2, y: 1), deltaY: 2)
    #expect(position.value.y == 3)
    #expect(events.values.count == 7)
    #expect(events.values.last == .init(deltaX: 2, deltaY: 2))
    position.value.y = 0
    _ = try h.renderAfterExternalMutation()
    _ = try h.clickText("Reset")
    #expect(events.values.count == 7)
  }
}
