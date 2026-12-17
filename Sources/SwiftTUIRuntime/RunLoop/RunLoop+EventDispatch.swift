import SwiftTUICore
import SwiftTUIViews

extension RunLoop {
  package enum RuntimeSignalDisposition {
    case continueFrame
    case exit(RunLoopExitReason)
  }

  /// Dispatches one event, attributing its arrival to the next committed frame
  /// when the dispatch asked the scheduler for work.
  ///
  /// This is the one entry for an event. The event pump stamps
  /// ``RuntimeEvent/arrival`` on every event it queues; an event that did not
  /// pass through the pump has none.
  ///
  /// Attribution semantics (WP-1): a frame answers every *scheduler-affecting*
  /// input processed since the previous frame acquisition. The probe brackets
  /// the whole dispatch with the scheduler's coalesced request tally — an
  /// input that raised it asked for an input frame, an invalidation, or a
  /// deadline arm, and the next committed frame is that input's answer. An
  /// input that asked for nothing (pointer motion over blank surface with no
  /// hover subscriber and no active routing) commits no frame of its own and
  /// is excluded, so it cannot smear a later deadline frame's latency.
  ///
  /// This is envelope semantics, not exact provenance: it says the frame
  /// answered these inputs, not that any particular redraw was caused by any
  /// particular one. That is what a latency distribution needs, and it matches
  /// how the scheduler already coalesces causes.
  ///
  /// An input with no arrival, or under a scheduler that keeps no request
  /// tally, cannot be attributed. It still owes a present when it left
  /// a frame pending.
  @discardableResult
  package func handle(_ event: RuntimeEvent) -> RunLoopExitReason? {
    switch event.payload {
    case .input, .editing: break
    case .inputEnded, .signal: return dispatch(event)
    }
    guard let arrival = event.arrival, let tally = schedulerIntentTally else {
      let exitReason = dispatch(event)
      if exitReason == nil && scheduler.hasPendingFrame(at: .now()) {
        pendingUnattributedInput = true
      }
      return exitReason
    }
    let requestsBeforeDispatch = tally.coalescedIntentRequestCount
    let exitReason = dispatch(event)
    if tally.coalescedIntentRequestCount != requestsBeforeDispatch {
      pendingAnsweredInputs.fold(arrival)
    }
    return exitReason
  }

  /// A skipped frame leaves its input outstanding. Read this before
  /// dispatching the next event: an exit key may schedule work of its own.
  var hasUnpresentedInput: Bool {
    pendingAnsweredInputs != nil || pendingUnattributedInput
  }

  func shouldFlushOnExit(
    _ reason: RunLoopExitReason, owedPresent: Bool, hadReadyFrame: Bool
  ) -> Bool {
    if owedPresent { return true }
    if case .signal = reason { return hadReadyFrame }
    return false
  }

  /// Routes one event to its handler. An input whose connection has retired
  /// is dropped here, immediately before dispatch. An input that names its
  /// origin is dispatched with that origin bound for the handlers it reaches.
  private func dispatch(_ event: RuntimeEvent) -> RunLoopExitReason? {
    reconcileHostGeometry(host.hostLayoutConfiguration().geometry)
    switch event.payload {
    case .inputEnded:
      return .inputEnded
    case .signal(let name):
      scheduler.requestSignal(name)
      switch signalDisposition(for: name) {
      case .continueFrame:
        return nil
      case .exit(let reason):
        return reason
      }
    case .editing(let record):
      guard event.isCurrent, let lease = event.lease else { return nil }
      return InputDispatchContext.$origin.withValue(.browser) {
        let client = TextEditingClient(
          id: ObjectIdentifier(lease), isBrowser: true, clipboard: lease.editingClipboard,
          convention: browserConvention(for: lease))
        return TextEditingClient.$current.withValue(client) {
          dispatchBrowserEditing(record, lease: lease)
        }
      }
    case .input(let inputEvent):
      guard event.isCurrent else { return nil }
      guard let origin = event.origin else { return dispatchInput(inputEvent) }
      return InputDispatchContext.$origin.withValue(origin) {
        let client = TextEditingClient(
          id: event.lease.map(ObjectIdentifier.init), isBrowser: origin == .browser,
          clipboard: event.lease?.editingClipboard
            ?? (origin == .browser
              ? TextEditingClipboard() : liveKeyHandlerRegistry.editingClipboard),
          convention: origin == .browser ? browserConvention(for: event.lease) : nil)
        return TextEditingClient.$current.withValue(client) {
          dispatchInput(inputEvent)
        }
      }
    }
  }

  private func browserConvention(for lease: InputConnectionLease?) -> TextEditingConvention {
    guard let connection = (host as? any BrowserEditingHost)?.browserEditingConnection,
      connection.lease === lease
    else { return .unknownBrowser }
    return connection.convention
  }

  private func dispatchInput(_ inputEvent: InputEvent) -> RunLoopExitReason? {
    switch inputEvent {
    case .key(let keyPress):
      scheduler.requestInput()
      return handleKeyPress(keyPress)
    case .mouse(let mouseEvent):
      if pointerInputOrigin != currentInputOrigin {
        cancelPointerInteraction()
        pointerInputOrigin = currentInputOrigin
      }
      guard acceptsHostPointer(mouseEvent) else { return nil }
      let schedulesInput = shouldScheduleFrame(for: mouseEvent)
      let bypassPacing =
        !schedulesInput
        && (scheduler as? any CommittedFrameCostRecording)?.mergePressurePacingEnabled == true
      let invalidationBefore = bypassPacing ? schedulerInvalidationRequestGeneration() : nil
      if schedulesInput {
        scheduler.requestInput()
      }
      handleMouseEvent(mouseEvent)
      // Wheel dispatch normally schedules only its precise invalidations.
      // Preserve that no-op/edge behavior, but mark a changed wheel frame
      // as input when pacing is enabled so it cannot enter an invalidation gap.
      if let invalidationBefore,
        schedulerInvalidationRequestGeneration() != invalidationBefore
      {
        scheduler.requestInput()
      }
      return nil
    case .accessibility(let request):
      // A request can outlive the reader's connection check in the input queue.
      // Drop it before dispatch AND acknowledgement; request IDs restart per page.
      if let session = request.hostSession, session != observedHostGeometry?.session {
        return nil
      }
      let result = handleAccessibilityAction(request)
      if let requestID = request.requestID {
        let response = AccessibilityActionResponse(
          requestID: requestID, actionTarget: request.actionTarget, result: result)
        let consumedByReader =
          InputDispatchContext.origin != .browser
          && (host as? any TerminalReaderResponseReceiving)?.receiveReaderResponse(
            response) == true
        if !consumedByReader {
          latestAccessibilityActionResponse = response
        }
        // Even a rejected/no-op request needs an authoritative acknowledgement.
        scheduler.requestInput()
      } else if result != .accepted {
        scheduler.requestInput()
      }
      return nil
    case .paste(let pasteEvent):
      scheduler.requestInput()
      handlePaste(pasteEvent)
      return nil
    case .drop(let paths, let context):
      scheduler.requestInput()
      _ = handleDrop(paths: paths, context: context)
      return nil
    }
  }

  /// Authored handlers intercept from the enclosing host toward the focus.
  /// Built-in controls then handle declined keys from the focus outward. Returns
  /// `true` when the event was consumed. The dispatch backstop is requested
  /// only in that case: an unhandled key gets none (see the caller).
  private func dispatchFocusedKeyPress(
    _ keyPress: KeyPress,
    from focusedIdentity: Identity,
    virtual: FocusRegion? = nil,
    allowsControlHandling: Bool = true
  ) -> Bool {
    let invalidationGenerationBeforeDispatch = schedulerInvalidationRequestGeneration()
    let path = renderer.viewGraph.keyEventHostingPath(
      from: focusedIdentity,
      ownerNodeID: virtual?.ownerNodeID ?? pendingKeyFocus?.ownerNodeID
        ?? focusTracker.currentFocusOwnerNodeID,
      ownerIdentity: virtual?.ownerIdentity ?? pendingKeyFocus?.ownerIdentity
        ?? focusTracker.currentFocusOwnerIdentity,
      stoppingAt: virtual?.modalFocusScopePath?.last
        ?? routingSemanticSnapshot.focusRegions.first(where: {
          $0.identity == focusedIdentity
        })?.modalFocusScopePath?.last
    )
    for phase in [KeyHandlerRegistry.KeyPressPhase.interception, .control]
    where phase == .interception || allowsControlHandling {
      let identities = phase == .interception ? Array(path.reversed()) : path
      for identity in identities {
        if liveKeyHandlerRegistry.dispatch(
          identity: identity, keyPress: keyPress, phase: phase, focusedIdentity: focusedIdentity,
          requestFocus: { requestKeyFocus($0) }
        ) {
          requestDispatchBackstopInvalidation(
            schedulerInvalidationGenerationBeforeDispatch: invalidationGenerationBeforeDispatch
          )
          return true
        }
      }
    }
    return false
  }

  package func handleKeyPress(
    _ keyPress: KeyPress, virtual: FocusRegion? = nil
  ) -> RunLoopExitReason? {
    // Every key press invalidates the pending traversal record; the focus
    // traversal branches below re-record it. The record must only ever
    // describe the *latest* input, so a landing region that vanishes later
    // for unrelated reasons (a navigation push, a tab switch) keeps the
    // tracker's ordinary re-seat behavior. The click-restore record is the
    // pointer twin and is superseded by keyboard input the same way.
    pendingFocusTraversal = nil
    pendingClickFocusRestore = nil
    // Scope-based keyCommand dispatch for modifier-bearing keys (plus
    // bare function keys, which never produce text and so are safe to
    // dispatch unmodified — this runs before edit-focus absorption, so
    // F-key commands fire even while a text input is focused).
    // Walks the current focus chain shallowest-first; a matching
    // keyCommand consumes the event (or blocks dispatch if disabled)
    // before the configured exit bindings run — so a consumer that
    // registers a `keyCommand` for an exit key (e.g. Ctrl+C) takes
    // precedence over the framework-level exit for the duration that
    // scope is on the focus chain.
    if !keyPress.modifiers.isEmpty
      || KeyBinding.allowsModifierlessCommands(for: keyPress.key)
    {
      let binding = KeyBinding(key: keyPress.key, modifiers: keyPress.modifiers)
      let invalidationGenerationBeforeDispatch = schedulerInvalidationRequestGeneration()
      let path = commandDispatchScopePath(virtual: virtual)
      if liveCommandRegistry.dispatch(key: binding, along: path)
        || keyPress.alternateShortcut.map({ alternate in
          liveCommandRegistry.dispatch(
            key: .init(key: alternate.key, modifiers: alternate.modifiers), along: path)
        }) == true
      {
        requestDispatchBackstopInvalidation(
          schedulerInvalidationGenerationBeforeDispatch: invalidationGenerationBeforeDispatch
        )
        return nil
      }
    }

    let focusedIdentity =
      virtual?.identity ?? pendingKeyFocus?.identity ?? focusTracker.currentFocusIdentity
    if let focusedIdentity,
      keyPress.modifiers.isEmpty || keyPress == KeyPress(.tab, modifiers: .shift)
    {
      switch keyPress.key {
      case .arrowUp, .arrowDown, .arrowLeft, .arrowRight, .pageUp, .pageDown, .home, .end, .tab:
        // Keyboard navigation owns the focused scroll domain from this point,
        // even when its first step leaves the already-visible window unchanged.
        cancelScrollMomentum(containing: focusedIdentity)
      default: break
      }
    }
    let focusedActivationIdentity = focusedIdentity.flatMap {
      activationIdentity(for: $0)
    }
    let focusedInteractions =
      virtual?.focusInteractions ?? focusedIdentity.flatMap { identity in
        routingSemanticSnapshot.focusRegions.first(where: { $0.identity == identity })
      }?.focusInteractions ?? .automatic

    // Exit bindings under text-edit focus. For a modified exit binding, the
    // focused editor (and the handlers stacked above it) may claim it as an
    // edit first: `Ctrl+C` — the default exit key — copies a non-empty
    // selection and the session continues, while with nothing to copy the
    // editor declines and the same key exits. A bare character configured as
    // an exit key still exits before the editor can insert it. Non-edit focus
    // continues through consumer handlers below, which lets an app-owned modal
    // editor such as a search overlay conditionally claim a bare character
    // binding.
    if focusedInteractions == .edit, exitKeyBindings.contains(keyPress) {
      if !keyPress.modifiers.isEmpty, let focusedIdentity,
        dispatchFocusedKeyPress(keyPress, from: focusedIdentity, virtual: virtual)
      {
        return nil
      }
      return configuredUserExit(keyPress)
    }

    // Intercept from the enclosing hosting scope toward the focused target,
    // crossing `.id` and captured-content seams through graph ownership.
    // Only after authored handlers decline do built-in control handlers run.
    //
    // The handler's own `@State` writes already invalidate the precise
    // readers (reader attribution), so the coarse root sweep is redundant
    // whenever the dispatch invalidated anything — and a full-tree re-resolve
    // on every key is expensive (e.g. re-running a presenting view's whole
    // body for each character typed into a focused TextField). An UNHANDLED
    // key gets no backstop either (mirroring the control-action path, which
    // records follow-ups only for handled dispatches): the handler declined
    // the event, and every fall-through branch below carries its own
    // backstop — a declined ESC previously root-swept here before the
    // framework dismiss branch even ran, riding the close transition's
    // replayed sets as `root_invalidated`.
    if let focusedIdentity,
      dispatchFocusedKeyPress(keyPress, from: focusedIdentity, virtual: virtual)
    {
      return nil
    }

    // Configured exit bindings are the fallback after focused view handlers.
    // A non-edit focused handler can therefore claim a normally terminating
    // character while an app-owned mode is active, then return `.ignored` for
    // the same key outside that mode and let the scene binding terminate the
    // session. Keep this before the low-level StateKeyHandler so the existing
    // run-loop contract remains intact: configured exits cannot be swallowed
    // by a handler returning `.handled`. The runtime never hardcodes an exit
    // key outside these checks; consumers that pass ``ExitKeyBindings.none``
    // opt out of framework-provided exits entirely.
    if exitKeyBindings.contains(keyPress) {
      return configuredUserExit(keyPress)
    }

    if let keyHandler {
      switch keyHandler(keyPress, focusedIdentity, sceneStateStore) {
      case .ignored:
        break
      case .handled:
        return nil
      case .exit(let reason):
        return reason
      }
    }

    // Bare Escape falls through to the framework after focused handlers
    // and the scene's key handler have each had the chance to consume it.
    if keyPress == KeyPress(.escape), let dismiss = escapeFallbackAction(virtual: virtual) {
      let invalidationGenerationBeforeDispatch = schedulerInvalidationRequestGeneration()
      dismiss()
      requestDispatchBackstopInvalidation(
        schedulerInvalidationGenerationBeforeDispatch: invalidationGenerationBeforeDispatch
      )
      return nil
    }

    if focusedInteractions == .edit {
      switch keyPress {
      case KeyPress(.tab, modifiers: .shift):
        performFocusTraversal(step: -1) { focusTracker.focusPrevious() }
        return nil
      case KeyPress(.tab, modifiers: []):
        performFocusTraversal(step: 1) { focusTracker.focusNext() }
        return nil
      case let keyPress where keyPress.modifiers.isEmpty:
        switch keyPress.key {
        case .arrowLeft, .arrowRight, .arrowUp, .arrowDown,
          .character, .escape, .backspace, .home, .end,
          .insert, .delete, .pageUp, .pageDown, .functionKey:
          return nil
        case .return, .space:
          if focusedActivationIdentity == nil {
            return nil
          }
        case .tab:
          return nil
        }
      default:
        return nil
      }
    }

    // Activation-only controls use Tab for traversal. After their own handlers
    // decline an arrow, keep focus in place, as native SwiftUI does for buttons.
    // Authored move commands and composite-control navigation already ran above.
    if focusedInteractions == .activate, keyPress.modifiers.isEmpty {
      switch keyPress.key {
      case .arrowLeft, .arrowRight, .arrowUp, .arrowDown:
        return nil
      default:
        break
      }
    }

    switch keyPress {
    case KeyPress(.tab, modifiers: .shift):
      performFocusTraversal(step: -1) { focusTracker.focusPrevious() }
      return nil
    case KeyPress(.tab, modifiers: []):
      performFocusTraversal(step: 1) { focusTracker.focusNext() }
      return nil
    case KeyPress(.arrowRight, modifiers: []):
      performFocusTraversal(step: 1) {
        focusTracker.moveFocus(.right, excluding: focusedHostingAncestors())
      }
      return nil
    case KeyPress(.arrowDown, modifiers: []):
      performFocusTraversal(step: 1) {
        focusTracker.moveFocus(.down, excluding: focusedHostingAncestors())
      }
      return nil
    case KeyPress(.arrowLeft, modifiers: []):
      performFocusTraversal(step: -1) {
        focusTracker.moveFocus(.left, excluding: focusedHostingAncestors())
      }
      return nil
    case KeyPress(.arrowUp, modifiers: []):
      performFocusTraversal(step: -1) {
        focusTracker.moveFocus(.up, excluding: focusedHostingAncestors())
      }
      return nil
    case KeyPress(.return, modifiers: []), KeyPress(.space, modifiers: []):
      // A key runs the action and presses nothing: `pressedIdentity` names the
      // control that a pointer holds.
      if let actionIdentity = focusedActivationIdentity {
        let invalidationGenerationBeforeDispatch = schedulerInvalidationRequestGeneration()
        let handled = liveActionRegistry.dispatch(identity: actionIdentity)
        if handled {
          // The follow-up invalidation of an untracked effect is flushed when
          // a frame commits, so ask for that frame here, as an accessibility
          // activation does.
          scheduler.requestInput()
          recordFollowUpInvalidation(
            for: actionIdentity,
            schedulerInvalidationGenerationBeforeDispatch: invalidationGenerationBeforeDispatch
          )
        }
      }
      return nil
    default:
      return nil
    }
  }

  /// Routes a bracketed-paste burst either to a registered drop
  /// destination (when the payload parses into one or more
  /// path-shaped tokens and some scope on the focus chain claims it),
  /// a focused text-input paste handler, or the character-key pipeline.
  ///
  /// Leafmost-first bubbling is handled inside
  /// ``DropDestinationRegistry.dispatch(paths:along:)``; this method
  /// hands the registry the shallowest-first focus scope path and
  /// only honors consumption when the registry reports `true`.
  package func handlePaste(_ pasteEvent: PasteEvent) {
    if pasteEvent.rejected {
      guard let identity = focusTracker.currentFocusIdentity,
        let editor = liveKeyHandlerRegistry.textEditor(identity: identity)
      else { return }
      let before = schedulerInvalidationRequestGeneration()
      editor.rejectPaste()
      requestDispatchBackstopInvalidation(schedulerInvalidationGenerationBeforeDispatch: before)
      return
    }
    let paths = parseDroppedPaths(pasteEvent.content)
    if !paths.isEmpty {
      let consumed = dispatchNonSpatialDrop(
        paths: paths,
        context: .init()
      )
      if consumed { return }
    }
    if let focusedIdentity = focusTracker.currentFocusIdentity {
      let invalidationGenerationBeforeDispatch = schedulerInvalidationRequestGeneration()
      if liveKeyHandlerRegistry.dispatchPaste(
        identity: focusedIdentity,
        content: pasteEvent.content
      ) {
        requestDispatchBackstopInvalidation(
          schedulerInvalidationGenerationBeforeDispatch: invalidationGenerationBeforeDispatch
        )
        return
      }
    }
    // Fall through: re-emit the paste content as a sequence of
    // character key events so text-input views (TextEditor,
    // SecureField, REPL-style consumers) continue to see pasted
    // text. This preserves pre-bracketed-paste behavior for the
    // non-drop case.
    //
    // Gated on a focused consumer that can treat the keys as TEXT — an
    // editing region or a key handler on the focus bubble path. Without
    // the gate, pasted bytes became control events on whatever was
    // focused: a multi-line paste with a destructive button focused
    // fired it once per newline (F164). `.return`/`.tab` are never
    // synthesized from pasted content even for eligible consumers —
    // activation and traversal must not be forgeable from a paste;
    // faithful multi-line insertion is the paste-HANDLER path above.
    guard focusedRegionAcceptsSynthesizedPasteText() else { return }
    // Iterate grapheme clusters, not scalars: multi-scalar characters
    // (ZWJ emoji, combining sequences) must arrive as one key event.
    for character in pasteEvent.content {
      // Skip control characters (including \n and \t — see the gate
      // comment above). Test scalars, not cluster length: a CR+LF pair
      // coalesces into one Character ("\r\n") of two control scalars.
      if character.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
        continue
      }
      let key: Key =
        switch character {
        case " ": .space
        default: .character(character)
        }
      // Synthesized text can reach authored handlers and focused editors,
      // but must never fall through to control activation or scene commands.
      // In particular, an ignored Space on a List ancestor is still paste.
      if let focusedIdentity = focusTracker.currentFocusIdentity {
        let isEditing =
          focusTracker.focusRegions.first {
            $0.identity == focusedIdentity
          }?.focusInteractions == .edit
        _ = dispatchFocusedKeyPress(
          KeyPress(key, modifiers: []), from: focusedIdentity, allowsControlHandling: isEditing
        )
      }
    }
  }

  /// An enclosing focusable container is not a directional sibling of its
  /// own focused child, even when its larger rect has a closer center.
  private func focusedHostingAncestors() -> Set<Identity> {
    guard let identity = focusTracker.currentFocusIdentity else { return [] }
    return Set(
      renderer.viewGraph.keyEventHostingPath(
        from: identity, ownerNodeID: focusTracker.currentFocusOwnerNodeID,
        ownerIdentity: focusTracker.currentFocusOwnerIdentity))
  }

  /// Whether the current focus can consume synthesized paste characters as
  /// text: the focused region declares editing interactions, or an identity
  /// on its key-event bubble path has a key handler (REPL-style consumers).
  private func focusedRegionAcceptsSynthesizedPasteText() -> Bool {
    guard let focusedIdentity = focusTracker.currentFocusIdentity else {
      return false
    }
    for identity in renderer.viewGraph.keyEventHostingPath(
      from: focusedIdentity, ownerNodeID: focusTracker.currentFocusOwnerNodeID,
      ownerIdentity: focusTracker.currentFocusOwnerIdentity,
      stoppingAt: routingSemanticSnapshot.focusRegions.first(where: {
        $0.identity == focusedIdentity
      })?.modalFocusScopePath?.last
    )
    where liveKeyHandlerRegistry.hasHandler(identity: identity, phase: .interception) {
      return true
    }
    let region = focusTracker.focusRegions.first { region in
      region.identity == focusedIdentity
    }
    return region?.focusInteractions == .edit
  }

  package func signalDisposition(for name: RuntimeSignal) -> RuntimeSignalDisposition {
    #if DEBUG && (os(macOS) || os(Linux))
      if name == .user1, hotReloadLoader != nil {
        hotReloadLoadRequested = true
        scheduler.requestInput()
        return .continueFrame
      }
    #endif
    switch name {
    case .windowChange:
      return .continueFrame
    default:
      return .exit(.signal(name))
    }
  }

  @discardableResult
  package func handleDrop(
    paths: [DroppedPath],
    context: DropContext
  ) -> Bool {
    if let scopePath = spatialDropScopePath(for: context) {
      return liveDropDestinationRegistry.dispatch(
        paths: paths,
        context: context,
        along: scopePath
      )
    }
    return dispatchNonSpatialDrop(paths: paths, context: context)
  }

  /// Dispatches a location-free drop along the focused scope chain first,
  /// then — when the focus chain declines or nothing is focused — along the
  /// active/visible command-host chain. A drop is an attention-directed
  /// event with no spatial anchor in a terminal, so a visible bare-`Panel`
  /// destination with no focusable content must still be reachable; this is
  /// the drop-side twin of key commands' activation by visible context
  /// (`commandDispatchScopePath`).
  private func dispatchNonSpatialDrop(
    paths: [DroppedPath],
    context: DropContext
  ) -> Bool {
    let focusPath = currentFocusScopePath()
    if liveDropDestinationRegistry.dispatch(
      paths: paths,
      context: context,
      along: focusPath
    ) {
      return true
    }
    let activePath = routingSemanticSnapshot.activeCommandScopePath
    guard activePath != focusPath else { return false }
    return liveDropDestinationRegistry.dispatch(
      paths: paths,
      context: context,
      along: activePath
    )
  }

  package func spatialDropScopePath(
    for context: DropContext
  ) -> [Identity]? {
    let point: Point?
    if let pointer = context.pointer {
      point = pointer.location
    } else {
      point = context.location
    }
    guard let point else {
      return nil
    }

    return routingSemanticSnapshot.focusRegions
      .filter { region in region.rect.contains(point) }
      .max { lhs, rhs in lhs.scopePath.count < rhs.scopePath.count }?
      .scopePath
  }

  /// Browser capture and key dispatch consult the same committed dismissal
  /// order. An eligible presentation takes precedence over the focused stack.
  func escapeFallbackAction(virtual: FocusRegion? = nil) -> (@MainActor @Sendable () -> Void)? {
    renderer.topmostEscapeDismissAction()
      ?? renderer.topmostNavigationDestinationPopAction(
        along: virtual?.scopePath ?? currentFocusScopePath())
  }

  /// Returns the scope path for the currently focused region, or an
  /// empty array when nothing is focused. The path is ordered
  /// shallowest-first and includes the focused node's own identity
  /// when that node is itself a scope boundary — so a focused Panel
  /// sees its own commands as claimable.
  package func currentFocusScopePath() -> [Identity] {
    guard let focusedIdentity = focusTracker.currentFocusIdentity else {
      return []
    }
    return routingSemanticSnapshot.focusRegions
      .first(where: { $0.identity == focusedIdentity })?
      .scopePath ?? []
  }

  /// Scope path along which a key command dispatches.
  ///
  /// Prefers the focused region's chain — when focus exists, the focused leaf's
  /// `scopePath` already extends through every ancestor command host (each
  /// `Panel` is a scope boundary), so it is the complete, correct walk. When
  /// nothing is focused, falls back to the **active/visible context**
  /// (`activeCommandScopePath`): the deepest visible hosting region's scope
  /// chain. This lets a command-host region (e.g. a bare `Panel` with no
  /// focusable child) fire its commands without being a focus target —
  /// activation by visible context, not by focusing the host.
  package func commandDispatchScopePath(virtual: FocusRegion? = nil) -> [Identity] {
    let focusPath = virtual?.scopePath ?? currentFocusScopePath()
    if !focusPath.isEmpty {
      return focusPath
    }
    return routingSemanticSnapshot.activeCommandScopePath
  }
}
