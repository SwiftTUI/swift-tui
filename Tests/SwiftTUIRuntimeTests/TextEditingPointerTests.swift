@_spi(Testing) import SwiftTUITestSupport
import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

@MainActor
@Suite("Placed text input hit testing and drag transactions", .serialized)
struct TextEditingPointerTests {
  private func send<V: View>(
    _ kind: MouseEvent.Kind, x: Int, y: Int = 0, in harness: StressRuntimeHarness<V>,
    modifiers: EventModifiers = [], clicks: Int = 1, touch: Bool = false, id: Int = 17
  ) throws {
    var mouse = MouseEvent(
      kind: kind, location: .cellFallback(.init(x: x, y: y)), modifiers: modifiers)
    mouse.clickCount = clicks
    mouse.isTouch = touch
    mouse.pointerID = id
    harness.runLoop.handleMouseEvent(mouse)
    _ = try harness.render()
  }

  @Test("click and Shift extension use the same offsets as assistive selection")
  func click() throws {
    let probe = EditingRuntimeProbe("a😀bcdef")
    let harness = try probe.harness()
    defer { harness.shutdown() }
    try send(.down(.primary), x: 4, in: harness)
    try send(.up(.primary), x: 4, in: harness)
    #expect(probe.selection?.range == 3..<3)
    try send(.down(.primary), x: 0, in: harness, modifiers: .shift)
    try send(.up(.primary), x: 0, in: harness)
    #expect(probe.selection?.anchor == 3)
    #expect(probe.selection?.head == 0)
    let node = try #require(
      harness.runLoop.presentedSemanticSnapshot.accessibilityNodes.first {
        $0.identity == probe.identity
      })
    #expect(node.textInput?.selection == 0..<4)
    #expect(node.textInput?.insertionOffset == 0)
    #expect(node.textInput?.selectionRects.first?.size.width == 4)
    #expect(probe.writes == 0)
  }

  @Test("double and triple drags preserve their unit and direction")
  func multiClick() throws {
    let probe = EditingRuntimeProbe("one two\nthree four")
    let harness = try probe.harness()
    defer { harness.shutdown() }
    try send(.down(.primary), x: 5, in: harness, clicks: 2)
    #expect(probe.selection?.range == 4..<7)
    try send(.dragged(.primary), x: 1, in: harness)
    try send(.up(.primary), x: 1, in: harness)
    #expect(probe.selection?.anchor == 7)
    #expect(probe.selection?.head == 0)
    try send(.down(.primary), x: 4, in: harness, clicks: 3)
    #expect(probe.selection?.range == 0..<8)
    try send(.dragged(.primary), x: 0, y: 1, in: harness)
    try send(.up(.primary), x: 0, y: 1, in: harness)
    #expect(probe.selection?.range == 0..<18)
    #expect(probe.writes == 0)
  }

  @Test("a drag inside a selection moves or copies only on release", arguments: [false, true])
  func dragSelection(copy: Bool) throws {
    let probe = EditingRuntimeProbe("abcdef", selection: .init(anchor: 3, head: 1))
    let harness = try probe.harness()
    defer { harness.shutdown() }
    try send(.down(.primary), x: 2, in: harness)
    try send(.dragged(.primary), x: 6, in: harness)
    #expect(probe.writes == 0)
    try send(.up(.primary), x: 6, in: harness, modifiers: copy ? .ctrl : [])
    #expect(probe.text == (copy ? "abcdefbc" : "adefbc"))
    #expect(probe.writes == 1)
    _ = try harness.pressKey(.init(.character("z"), modifiers: .ctrl))
    #expect(probe.text == "abcdef")
    #expect(probe.selection == .init(anchor: 3, head: 1))
    try send(.down(.primary), x: 1, in: harness)
    try send(.dragged(.primary), x: 6, in: harness)
    try send(.cancelled, x: 6, in: harness)
    try send(.up(.primary), x: 6, in: harness)
    #expect(probe.text == "abcdef")
  }

  @Test("context actions preserve an existing word, and a plain text drop only copies")
  func contextAndDrop() throws {
    let probe = EditingRuntimeProbe("one two", selection: .init(anchor: 3, head: 0))
    let harness = try probe.harness()
    defer { harness.shutdown() }
    try send(.down(.secondary), x: 1, in: harness)
    let editor = try probe.editor(harness)
    #expect(editor.panelActive)
    #expect(probe.selection == .init(anchor: 3, head: 0))
    _ = try harness.pressKey(.init(.escape))
    try send(.down(.secondary), x: 5, in: harness)
    #expect(probe.selection?.range == 4..<7)
    _ = try harness.pressKey(.init(.escape))
    let target = try probe.editor(harness)
    let accepted = target.apply(
      .init(
        revision: 0, range: 0..<0, replacement: "X",
        anchor: 0, head: 0, phase: .paste, dropLocation: .init(x: 1, y: 0)))
    #expect(accepted)
    #expect(probe.text == "oXne two")
    #expect(target.perform(.undo) == .changed)
    #expect(probe.selection?.range == 4..<7)
  }

  @Test("autoscroll uses an injected tick and cancels without committing a drag")
  func autoscroll() throws {
    let probe = EditingRuntimeProbe(
      String(repeating: "abc\n", count: 20),
      selection: .init(anchor: 0, head: 0))
    let harness = try probe.harness(size: .init(width: 16, height: 4))
    defer { harness.shutdown() }
    let editor = try probe.editor(harness)
    try send(.down(.primary), x: 0, in: harness)
    try send(.dragged(.primary), x: 1, y: 6, in: harness)
    let deadline = try #require(editor.session.pointer.deadline)
    harness.runLoop.drainGestureDeadlines(at: deadline)
    _ = try harness.render()
    let after = try probe.editor(harness)
    #expect((after.viewport?.visibleContent.origin.y ?? 0) > 0)
    try send(.cancelled, x: 1, y: 6, in: harness)
    #expect(editor.session.pointer.press == nil)
    #expect(editor.session.pointer.deadline == nil)
    #expect(probe.writes == 0)
  }

  @Test("long press opens contextual commands and an ordinary touch release places one caret")
  func touch() throws {
    let probe = EditingRuntimeProbe("one two")
    let harness = try probe.harness()
    defer { harness.shutdown() }
    let editor = try probe.editor(harness)
    try send(.down(.primary), x: 5, in: harness, touch: true)
    let deadline = try #require(editor.session.pointer.deadline)
    harness.runLoop.drainGestureDeadlines(at: deadline)
    #expect(probe.selection?.range == 4..<7)
    #expect(editor.panelActive)
    try send(.up(.primary), x: 5, in: harness, touch: true)
    _ = try harness.pressKey(.init(.escape))
    try send(.down(.primary), x: 2, in: harness, touch: true)
    try send(.up(.primary), x: 2, in: harness, touch: true)
    #expect(probe.selection?.range == 2..<2)
  }
}
