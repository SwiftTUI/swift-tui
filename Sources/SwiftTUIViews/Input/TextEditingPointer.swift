import SwiftTUICore

@MainActor
final class EditorPointerState {
  enum Mode {
    case characters
    case unit(TextEditingUnit)
    case moveSelection
    case touch
    case pan
  }

  struct Press {
    let pointerID: Int
    let client: TextEditingClient?
    let revision: UInt64
    let origin: PointerLocation
    let original: TextSelection
    var last: PointerLocation
    var mode: Mode
    var moved = false
  }

  var press: Press?
  private var lastDown: (CellPoint, MonotonicInstant, Int, ObjectIdentifier?)?
  private var count = 0
  var timer: FrameDeadlineHandle?
  private(set) var deadline: MonotonicInstant?

  func schedule(_ instant: MonotonicInstant?) {
    deadline = instant
    if let instant { timer?.request(instant) } else { timer?.cancel() }
  }

  func clicks(_ event: LocalPointerEvent) -> Int {
    let client = TextEditingClient.current?.id
    let id = event.sample.pointerID
    let point = event.location.cell
    if event.sample.clickCount > 0 {
      count = min(3, event.sample.clickCount)
    } else if let lastDown, lastDown.0 == point, lastDown.2 == id, lastDown.3 == client,
      lastDown.1 <= event.timestamp
        && event.timestamp <= lastDown.1.advanced(by: .milliseconds(400))
    {
      count = count % 3 + 1
    } else {
      count = 1
    }
    lastDown = (point, event.timestamp, id, client)
    return count
  }

  func cancel() {
    press = nil
    schedule(nil)
  }
}

extension TextInputController {
  func registerPointer(using intake: HandlerDescriptorIntake, in context: ResolveContext) {
    // Adoption may remount this editor under a new owner node. Pair by the
    // authored site so only the current controller receives selection gestures.
    intake.registerPointerHandler(
      route: runtimePrimaryRoute(for: context.identity), structuralKey: context.identity
    ) { [self] event in
      handlePointer(event)
    }
  }

  func position(at location: PointerLocation) -> TextInputPosition? {
    guard let viewport, !viewport.clippedViewportRect.isEmpty else { return nil }
    let geometry: TextInputLayoutMap
    if isSecure {
      geometry = session.cache.layout(
        for: session.cache.maskedSource(count: value.source.count),
        width: nil, options: .init(wrapping: .none), revision: session.displayRevision)
    } else {
      guard let map = layout() else { return nil }
      geometry = map
    }
    if location.precision.isSubCell {
      return geometry.nearestPosition(
        toLocation: viewport.contentLocation(forScreenLocation: location.location))
    }
    return geometry.nearestPosition(to: viewport.contentPoint(forScreenPoint: location.cell))
  }

  private func handlePointer(_ event: LocalPointerEvent) -> PointerDispatchOutcome {
    let pointer = session.pointer
    if case .cancelled = event.kind {
      guard pointer.press == nil || pointer.press?.client?.id == TextEditingClient.current?.id
      else { return .ignored }
      pointer.cancel()
      if let panel = session.panel, panel.client?.id == TextEditingClient.current?.id {
        dismissPanel()
      }
      return .claimed
    }
    guard enabled, session.marked == nil, !session.isPublishing else { return .ignored }
    switch event.kind {
    case .down(let button):
      session.noteClient()
      if let press = pointer.press, press.pointerID != event.sample.pointerID { return .claimed }
      pointer.cancel()
      guard !synchronize(), let position = position(at: event.location) else { return .ignored }
      if session.panel != nil {
        guard session.panel?.client?.id == TextEditingClient.current?.id else { return .claimed }
        // The compact panel occupies just the displayed command row.
        if button == .primary, let rect = viewport?.clippedViewportRect {
          let panel = panelPresentation
          let row =
            panel.alignment == .topLeading
            ? rect.origin.y + (panel.compact || panel.choice == nil ? 0 : 1) : rect.maxY - 1
          if event.location.cell.y == row {
            let column = event.location.cell.x - rect.origin.x
            if panel.showsArrows && (0..<4).contains(column) {
              stepPanel(column < 2 ? -1 : 1)
            } else {
              acceptPanel()
            }
            return .claimed
          }
        }
        dismissPanel()
      }
      switch button {
      case .secondary:
        guard !isSecure else { return .ignored }
        contextualMenu(at: position)
      case .middle:
        guard isEditable, !isSecure, TextEditingClient.current?.isBrowser != true else {
          return .ignored
        }
        let expected = revision
        guard let content = readClipboard.primary(), !content.isEmpty,
          content.utf8.count <= 8 * 1024 * 1024, !synchronize(), expected == revision
        else { return .ignored }
        let normalized = normalizedPaste(content)
        guard !normalized.isEmpty else { return .ignored }
        let offset = position.offset.rawValue
        applyMutation(
          reducer.replace(value, range: offset..<offset, with: normalized, traits: traits))
      case .primary:
        beginSelection(event, at: position)
      }
      return .claimed
    case .dragged(.primary), .up(.primary):
      guard let press = pointer.press, press.pointerID == event.sample.pointerID,
        press.client?.id == TextEditingClient.current?.id, !synchronize(),
        press.revision == revision, let position = position(at: event.location)
      else { return .ignored }
      if case .up = event.kind {
        pointer.cancel()
        switch press.mode {
        case .moveSelection:
          if !press.moved && event.location.cell == press.origin.cell {
            place(.caret(at: position))
          } else if isEditable && !isSecure {
            let copy = event.sample.modifiers.contains(session.convention == .apple ? .alt : .ctrl)
            applyMutation(
              reducer.dropSelection(
                value, at: position.offset.rawValue, copy: copy, traits: traits))
          }
        case .touch:
          place(.caret(at: position))
        case .pan: break
        default:
          if event.location.cell != press.origin.cell || press.moved {
            extendSelection(press, at: position)
          }
        }
      } else {
        drag(event.location, at: position, press: press, time: event.timestamp)
      }
      return .claimed
    default: return .ignored
    }
  }

  private func unitSelection(
    _ unit: TextEditingUnit, at position: TextInputPosition
  ) -> TextSelection {
    var target = value
    target.selection = .caret(at: position)
    return reducer.selection(of: unit, in: target, layout: nil)
  }

  private func contextualMenu(at position: TextInputPosition) {
    if !value.selection.range.offsets.contains(position.offset.rawValue) {
      let word = value.source.word(at: position.offset.rawValue, tokenizer: tokenizer)
      if word != nil {
        place(unitSelection(.word, at: position))
      } else {
        place(.caret(at: position))
      }
    }
    _ = perform(.editMenu)
  }

  private func beginSelection(_ event: LocalPointerEvent, at position: TextInputPosition) {
    let pointer = session.pointer
    let clicks = pointer.clicks(event)
    let offset = position.offset.rawValue
    let selection = value.selection
    let mode: EditorPointerState.Mode
    if event.sample.modifiers.contains(.shift) {
      mode = .characters
      place(.init(anchor: selection.anchorPosition, head: position))
    } else if clicks >= 2 && !isSecure {
      let unit: TextEditingUnit = clicks >= 3 ? .line : .word
      mode = .unit(unit)
      place(unitSelection(unit, at: position))
    } else if event.sample.isTouch {
      if !selection.isCollapsed && position.offset == selection.anchor {
        mode = .characters
        place(.init(anchor: selection.headPosition, head: selection.anchorPosition))
      } else if !selection.isCollapsed && position.offset == selection.head {
        mode = .characters
      } else {
        mode = .touch
      }
    } else if isEditable && !isSecure && selection.range.offsets.contains(offset) {
      mode = .moveSelection
    } else {
      mode = .characters
      place(.caret(at: position))
    }
    pointer.press = .init(
      pointerID: event.sample.pointerID, client: TextEditingClient.current, revision: revision,
      origin: event.location, original: value.selection, last: event.location, mode: mode)
    if case .touch = mode, !isSecure {
      pointer.schedule(event.timestamp.advanced(by: .milliseconds(500)))
    }
  }

  private func isLive(_ press: EditorPointerState.Press) -> Bool {
    enabled && focused && session.marked == nil && session.panel == nil
      && revision == press.revision && press.client?.id == TextEditingClient.current?.id
      && press.client?.clipboard.isCurrent != false
      && TextEditingClient.current?.clipboard.isCurrent != false
      && keys?.textEditor(identity: identity)?.documentID == documentID
  }

  private func drag(
    _ location: PointerLocation, at position: TextInputPosition, press: EditorPointerState.Press,
    time: MonotonicInstant
  ) {
    var next = press
    let distance = max(
      abs(location.location.x - press.origin.location.x),
      abs(location.location.y - press.origin.location.y))
    if distance >= 0.75 { next.moved = true }
    next.last = location
    switch press.mode {
    case .touch, .pan:
      guard next.moved else { return }
      session.pointer.schedule(nil)
      next.mode = .pan
      _ = scroll?.scrollBy(
        x: SaturatingConversion.subtracting(press.last.cell.x, location.cell.x),
        y: SaturatingConversion.subtracting(press.last.cell.y, location.cell.y),
        scopeIdentity: viewport?.scrollIdentity ?? identity)
      session.pointer.press = next
      invalidate()
      return
    case .moveSelection: break
    default: extendSelection(press, at: position)
    }
    session.pointer.press = next
    if let rect = viewport?.clippedViewportRect, !rect.contains(location.cell) {
      if session.pointer.deadline == nil {
        session.pointer.schedule(time.advanced(by: .milliseconds(50)))
      }
    } else {
      session.pointer.schedule(nil)
    }
  }

  private func extendSelection(_ press: EditorPointerState.Press, at position: TextInputPosition) {
    let selection: TextSelection
    if case .unit(let unit) = press.mode {
      let end = unitSelection(unit, at: position)
      if end.anchor < press.original.anchor {
        selection = .init(anchor: press.original.headPosition, head: end.anchorPosition)
      } else {
        selection = .init(anchor: press.original.anchorPosition, head: end.headPosition)
      }
    } else {
      selection = .init(anchor: press.original.anchorPosition, head: position)
    }
    if value.selection != selection { place(selection) }
  }

  /// Frame deadlines use the same monotonic time source as the incoming
  /// pointer stream. Re-resolve against committed geometry on every tick.
  func handleEditingDeadline(at instant: MonotonicInstant) {
    if let deadline = session.statusDeadline, instant >= deadline {
      session.status = nil
      invalidate()
    }
    if let request = session.clipboard, instant >= request.deadline {
      session.cancelClipboard()
      status("Clipboard request timed out")
    }
    let pointer = session.pointer
    guard let deadline = pointer.deadline, instant >= deadline,
      let press = pointer.press
    else { return }
    pointer.schedule(nil)
    TextEditingClient.$current.withValue(press.client) {
      guard isLive(press) else {
        pointer.cancel()
        return
      }
      dispatch {
        guard !synchronize() else { return }
        if case .touch = press.mode {
          guard let hit = position(at: press.last) else { return }
          contextualMenu(at: hit)
        } else if autoscroll(press) {
          pointer.schedule(instant.advanced(by: .milliseconds(50)))
        }
      }
    }
  }

  private func autoscroll(_ press: EditorPointerState.Press) -> Bool {
    guard !synchronize(), let viewport else { return false }
    let rect = viewport.clippedViewportRect
    let cell = press.last.cell
    guard !rect.contains(cell), !rect.isEmpty else { return false }
    func speed(_ value: Int, _ lower: Int, _ upper: Int) -> Int {
      max(-12, min(12, SaturatingConversion.subtracting(value, min(upper - 1, max(lower, value)))))
    }
    let moved =
      scroll?.scrollBy(
        x: speed(cell.x, rect.origin.x, rect.maxX), y: speed(cell.y, rect.origin.y, rect.maxY),
        scopeIdentity: viewport.scrollIdentity ?? identity) == true
    if case .moveSelection = press.mode {
      // Keep the source intact until release.
    } else if let position = position(at: press.last) {
      extendSelection(press, at: position)
    }
    if moved { invalidate() }
    return moved
  }
}
