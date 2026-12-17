/// Editing conventions travel with each event. Shared scenes may receive
/// keystrokes from a terminal and several different browsers in one frame.
package enum TextEditingConvention: String, Sendable {
  case terminal
  case desktop
  case apple
  case unknownBrowser
}

package enum KeyEventTransport: Sendable {
  case unknown
  case classic
  case xterm
  case kitty
  case windows
  case browser
}

/// Observations about a particular event, excluded from shortcut identity.
/// Committed text is supplied only when the producer knows the composition
/// result. The absence of text never licenses stripping a modifier.
package struct KeyEventMetadata: Sendable {
  package var convention: TextEditingConvention
  package var shiftedKey: Key?
  package var baseKey: Key?
  package var isRepeat: Bool
  package var capsLock: Bool
  package var numLock: Bool
  package var committedText: String?
  package var transport: KeyEventTransport

  package init(
    convention: TextEditingConvention = .terminal,
    shiftedKey: Key? = nil,
    baseKey: Key? = nil,
    isRepeat: Bool = false,
    capsLock: Bool = false,
    numLock: Bool = false,
    committedText: String? = nil,
    transport: KeyEventTransport = .unknown
  ) {
    self.convention = convention
    self.shiftedKey = shiftedKey
    self.baseKey = baseKey
    self.isRepeat = isRepeat
    self.capsLock = capsLock
    self.numLock = numLock
    self.committedText = committedText
    self.transport = transport
  }
}

/// A replacement range addresses the pre-edit UTF-16 value. The endpoints
/// address the result. Selection-only edits never change the document.
package struct HostTextEdit: Equatable, Sendable {
  package enum Phase: Equatable, Sendable {
    case commit, marked, cancel, selection, paste, insert
  }

  package var revision: UInt64
  package var range: Range<Int>
  package var replacement: String
  package var anchor: Int
  package var head: Int
  package var phase: Phase
  /// External plain-text drop in presented scene cells. Secure fields reject it.
  package var dropLocation: CellPoint?

  package init(
    revision: UInt64, range: Range<Int>, replacement: String, anchor: Int, head: Int, phase: Phase,
    dropLocation: CellPoint? = nil
  ) {
    self.revision = revision
    self.range = range
    self.replacement = replacement
    self.anchor = anchor
    self.head = head
    self.phase = phase
    self.dropLocation = dropLocation
  }
}

package enum HostEditingCommand: String, Sendable {
  case undo, redo, menu, copy, cut, paste, selectAll, submit, insertNewline
}

package struct EditorClipboardRequest: Sendable, Equatable {
  package enum Operation: String, Sendable {
    case read, copy, cut
  }

  package var id: UInt64
  package var operation: Operation
  package var text: String?
  package var clientID: ObjectIdentifier?

  package init(id: UInt64, operation: Operation, text: String?, clientID: ObjectIdentifier?) {
    self.id = id
    self.operation = operation
    self.text = text
    self.clientID = clientID
  }
}

package enum EditorClipboardOutcome: Sendable, Equatable {
  case confirmed, sent, denied, failed, timeout
  case text(String)
}

/// A pair of offsets alone cannot distinguish the two sides of a soft wrap
/// or bidi boundary. This in-process metadata never enters a host payload.
package struct TextEditorAffinities: Equatable, Sendable {
  package var anchorUpstream: Bool
  package var headUpstream: Bool

  package init(anchorUpstream: Bool = false, headUpstream: Bool = false) {
    self.anchorUpstream = anchorUpstream
    self.headUpstream = headUpstream
  }
}

/// A reader can outlive a frame, a binding replacement and an IME session.
/// Protected controls always supply neutral affinities and no source offsets.
package struct TextEditorDraftVersion: Equatable, Sendable {
  package let document: StateValueIdentity
  private let revision: UInt64

  package let affinities: TextEditorAffinities

  package init(document: StateValueIdentity, revision: UInt64, affinities: TextEditorAffinities) {
    self.document = document
    self.revision = revision
    self.affinities = affinities
  }

  package static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.document === rhs.document && lhs.revision == rhs.revision
      && lhs.affinities == rhs.affinities
  }
}

/// An input panel can redirect text while the focus and source stay the same.
/// Keep the destination in the presentation generation to reject late input.
package enum TextEditingPanelInput: Equatable, Sendable {
  case prompt, assistance, review
}

/// Storing this capability on the key registration gives it exactly the same
/// lifetime, ownership, replay, and invalidation as the focused control.
@MainActor
package protocol TextEditingEndpoint: AnyObject {
  var documentID: ObjectIdentifier { get }
  var draftVersion: TextEditorDraftVersion { get }
  func acceptsDraft(_ version: TextEditorDraftVersion) -> Bool
  var revision: UInt64 { get }
  var isSecure: Bool { get }
  var isEditable: Bool { get }
  var panelInput: TextEditingPanelInput? { get }
  /// Changes only when an intentional rewrite of browser typing survives
  /// publication. A subsequent source or selection change expires it.
  var typingTransformation: StateValueIdentity? { get }
  var clipboardRequest: EditorClipboardRequest? { get }
  func capturedKeys(convention: TextEditingConvention) -> [KeyPress]
  func apply(_ edit: HostTextEdit) -> Bool
  func performHostCommand(_ command: HostEditingCommand) -> Bool
  func completeClipboard(id: UInt64, outcome: EditorClipboardOutcome) -> Bool
  func performReadOnlyAction(_ name: String) -> Bool
  func handleEditingDeadline(at instant: MonotonicInstant)
  /// Discard only work initiated by a disconnected transport.
  func retire(clientID: ObjectIdentifier)
  func rejectPaste()
  /// Register the focused document with enclosing readers only after its
  /// frame commits. Speculative resolutions must not retarget a toolbar.
  func commitEditorFocus() -> Set<Identity>
}

extension TextEditingEndpoint {
  package var panelActive: Bool { panelInput != nil }
}
