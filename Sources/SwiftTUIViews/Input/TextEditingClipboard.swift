import SwiftTUICore

extension TextInputController {
  func clipboardAction(_ command: TextEditingCommand) -> TextEditingResult {
    let operation: EditorClipboardRequest.Operation
    switch command {
    case .copy, .copyWithinApp: operation = .copy
    case .cut, .cutWithinApp: operation = .cut
    default: operation = .read
    }
    let local = command == .copyWithinApp || command == .cutWithinApp || command == .pasteWithinApp
    guard operation == .read || (!isSecure && !value.selection.isCollapsed) else {
      return .unavailable
    }
    guard session.clipboard == nil else {
      status("Clipboard request in progress")
      return .pending
    }
    let client = TextEditingClient.current
    let slice = operation == .read ? nil : value.source.substring(value.selection.range.offsets)
    let maximum = !local && client?.isBrowser == true ? 1_048_576 : 8 * 1_048_576
    guard (slice?.utf8.count ?? 0) <= maximum else {
      status("Selection exceeds the clipboard limit")
      return .unavailable
    }
    session.clipboardSequence &+= 1
    let request = EditorClipboardRequest(
      id: session.clipboardSequence, operation: operation, text: slice, clientID: client?.id)
    session.clipboard = .init(
      request: request, local: local, selection: value.selection, revision: revision,
      focusGeneration: session.focusGeneration, deadline: now().advanced(by: .seconds(10)))

    let outcome: EditorClipboardOutcome
    if local {
      if let slice {
        outcome = appClipboard?.write(slice) == true ? .confirmed : .failed
      } else {
        outcome = appClipboard?.read().map(EditorClipboardOutcome.text) ?? .failed
      }
    } else if client?.isBrowser == true {
      guard request.clientID != nil else {
        session.cancelClipboard()
        status("Browser clipboard is unavailable")
        return .unavailable
      }
      // A scheduler wake works with host-driven clocks, including a
      // single-threaded WASI worker that cannot sleep between input pumps.
      if let deadline = session.clipboard?.deadline {
        session.clipboardTimeout?.request(deadline)
      }
      invalidate()
      return .pending
    } else if let slice {
      outcome = writeClipboard.editorOutcome(slice)
    } else {
      outcome = readClipboard.editorOutcome()
    }
    let accepted = completeClipboard(id: request.id, outcome: outcome)
    if !accepted { return .unavailable }
    switch outcome {
    case .denied, .failed, .timeout: return .unavailable
    default: break
    }
    return operation == .copy || outcome == .sent ? .consumed : .changed
  }

  /// A write can re-enter application code or arrive after another client
  /// changed focus. Check the complete request again before removing text.
  func completeClipboard(id: UInt64, outcome: EditorClipboardOutcome) -> Bool {
    dispatch {
      guard enabled, let pending = session.clipboard, pending.request.id == id,
        pending.request.clientID == TextEditingClient.current?.id,
        TextEditingClient.current?.clipboard.isCurrent != false
      else { return false }
      session.cancelClipboard()
      guard !synchronize(), pending.revision == revision, pending.selection == value.selection,
        pending.focusGeneration == session.focusGeneration, session.marked == nil,
        session.documentToken === token,
        (keys?.permitsEditorAction?(identity) != false
          && (keys?.currentFocus == nil || keys?.currentFocus?() == identity))
          || keys?.permitsVirtualEditorClipboard?(identity, documentID) == true
      else { return false }
      // The acknowledgement can win the race with the deadline callback
      // even after the lease has expired on the run loop's clock.
      guard
        pending.local || TextEditingClient.current?.isBrowser != true || now() < pending.deadline
      else {
        status("Clipboard request timed out")
        return false
      }
      switch (pending.request.operation, outcome) {
      case (.read, .text(let content)):
        guard isEditable else { return false }
        guard !content.isEmpty else {
          status("Clipboard is empty")
          return false
        }
        guard content.utf8.count <= 8 * 1024 * 1024 else {
          rejectPaste()
          return false
        }
        let before = value.selection
        let previousRevision = revision
        guard paste(content), revision != previousRevision || before != value.selection else {
          return false
        }
        if !session.document.historyWasBroken {
          status(pending.local ? "Pasted within app" : "Pasted")
        }
      case (.cut, .confirmed):
        guard isEditable, !isSecure, let slice = pending.request.text,
          slice.hasSameEditingBytes(as: value.source.substring(value.selection.range.offsets))
        else { return false }
        applyMutation(
          reducer.replace(
            value, range: value.selection.range.offsets, with: "", traits: traits))
        if !session.document.historyWasBroken {
          status(pending.local ? "Cut within app" : "Cut")
        }
      case (.copy, .confirmed):
        status(pending.local ? "Copied within app" : "Copied")
      case (.cut, .sent):
        status("Copy sent without confirmation. Use Cut Within App to remove the selection.")
      case (.copy, .sent):
        status("Copy sent without confirmation")
      case (_, .denied): status("Clipboard access denied")
      case (_, .timeout): status("Clipboard request timed out")
      case (_, .failed): status("Clipboard unavailable")
      default: return false
      }
      return true
    }
  }
}
