import SwiftTUICore

/// Why ``TerminalInputParser`` dropped bytes that the terminal sent.
///
/// A complete sequence that has no event by design is not a drop: a key that
/// the framework does not support, or a reply that came after its query timed
/// out. The parser takes those off its buffer and says nothing.
package enum TerminalInputDropReason: String, DropReason, CaseIterable {
  /// The bytes are not UTF-8.
  case invalidUTF8
  /// A control sequence holds a byte that cannot be there.
  case malformedSequence
  /// A control sequence has the right form, and a parameter of it is missing,
  /// is not a number or is out of the range that the protocol gives it.
  case malformedParameter
  /// A number in a control sequence does not fit in an integer.
  case numberOutOfRange
  /// A control sequence began, and its end did not arrive in time.
  case unterminatedSequence
  /// A bracketed paste began, and its end did not arrive in time. What did
  /// arrive is delivered as the paste.
  case unterminatedPaste
  /// The parser ignored the entire paste through its matching end marker.
  case oversizedPaste

  package func issue(detail: String?) -> RuntimeIssue {
    RuntimeIssue(
      severity: .warning, code: .Input.unreadableTerminalInput, origin: .terminal,
      message: message, reason: .init(self), detail: detail)
  }

  private var message: String {
    switch self {
    case .invalidUTF8:
      "The terminal sent bytes that are not UTF-8. SwiftTUI dropped them."
    case .malformedSequence, .malformedParameter, .numberOutOfRange:
      "The terminal sent a control sequence that has no meaning. SwiftTUI dropped it."
    case .unterminatedSequence:
      "The terminal sent a control sequence without its end. SwiftTUI dropped it."
    case .oversizedPaste:
      "Paste exceeded 8 MiB. SwiftTUI discarded it without changing the document."
    case .unterminatedPaste:
      "The terminal sent a paste without its end. SwiftTUI delivered the part that arrived."
    }
  }
}
