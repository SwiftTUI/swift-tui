/// Severity for a runtime issue emitted while resolving or presenting a frame.
public enum RuntimeIssueSeverity: String, Sendable, Hashable {
  case warning
  case error
}

/// A host-facing runtime issue.
///
/// Runtime issues are narrower than frame diagnostics.
/// They describe actionable errors in authored or runtime state that a host must show.
/// Frame diagnostics can include performance counters that are not errors.
/// Each runtime issue for a frame is also part of the diagnostics for that frame.
///
/// A session reports an issue once for each combination of its code, its
/// reason and its view. The first occurrence keeps its message and its detail,
/// and each later one only adds to a count.
public struct RuntimeIssue: Sendable, Hashable, CustomStringConvertible {
  /// Whose fault an issue is: the party that has to change for the issue to
  /// stop.
  public enum Origin: String, Sendable, Hashable, CaseIterable {
    /// The application: its views, its state or its own calls.
    case app
    /// The terminal the application draws on, or a person's input through it.
    case terminal
    /// The program that embeds the application, or the other end of its wire:
    /// a browser page, a SwiftUI window, an Android activity.
    case host
    /// The operating system, or the environment that the process was started
    /// in.
    case system
    /// SwiftTUI itself.
    case framework
  }

  /// Why an issue with one code arose, as one word of a closed set.
  ///
  /// A session counts the repeats of an issue by its code, its reason and its
  /// view. Text that a terminal, a browser or a user supplied therefore
  /// belongs in ``RuntimeIssue/detail``: in a reason it would make a new issue
  /// for every byte.
  public struct Reason: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    /// The reason that one case of a framework enum states.
    package init(_ reason: some RuntimeIssueReason) { self.init(rawValue: reason.rawValue) }

    public var description: String { rawValue }
  }

  public var severity: RuntimeIssueSeverity
  public var typedCode: Code

  /// The wire spelling of this issue's code, including host-defined codes.
  public var code: String {
    get { typedCode.wireValue }
    set { typedCode = Code(wireValue: newValue) }
  }
  public var origin: Origin
  public var message: String
  public var reason: Reason?
  /// What was wrong with this occurrence: an `errno`, or the offending bytes.
  /// Control characters are escaped, and the text is at most
  /// ``maximumDetailBytes`` bytes of UTF-8.
  public private(set) var detail: String?
  /// The identity of the view that the issue is about.
  public var identity: Identity?
  /// The qualified name of the view or modifier type whose `body` made the
  /// value that the issue is about, or of the style type that the issue is
  /// about. `nil` when no type of the application is known to be involved.
  public var viewType: String?

  /// The length at which an issue's ``detail`` is cut, in bytes of UTF-8.
  public static let maximumDetailBytes = 256

  public init(
    severity: RuntimeIssueSeverity,
    code: String,
    origin: Origin,
    message: String,
    reason: Reason? = nil,
    detail: String? = nil,
    identity: Identity? = nil,
    viewType: String? = nil
  ) {
    self.init(
      severity: severity, code: Code(wireValue: code), origin: origin, message: message,
      reason: reason, detail: detail, identity: identity, viewType: viewType)
  }

  public init(
    severity: RuntimeIssueSeverity,
    code: Code,
    origin: Origin,
    message: String,
    reason: Reason? = nil,
    detail: String? = nil,
    identity: Identity? = nil,
    viewType: String? = nil
  ) {
    self.severity = severity
    self.typedCode = code
    self.origin = origin
    self.message = message
    self.reason = reason
    self.detail = detail.map(Self.boundedDetail)
    self.identity = identity
    self.viewType = viewType
  }

  public var description: String {
    var parts = ["SwiftTUI runtime \(severity.rawValue)", "[\(code)]", "from \(origin.rawValue)"]
    if let identity {
      parts.append("at \(identity.path.isEmpty ? "$root" : identity.path)")
    }
    if let viewType {
      parts.append("in \(viewType)")
    }
    if let reason {
      parts.append("(\(reason))")
    }
    parts.append(message)
    if let detail {
      parts.append("[\(detail)]")
    }
    return parts.joined(separator: " ")
  }
}

/// A closed set of reasons for one issue code.
///
/// Each boundary that turns bad input into an issue declares an enum of this
/// kind, and returns a case of it in place of `nil`. The compiler then makes
/// each caller handle the reason, and the number of distinct issues that the
/// boundary can raise is the number of its cases.
package protocol RuntimeIssueReason: RawRepresentable, Hashable, Sendable
where RawValue == String {}

/// The variable whose value has no meaning is the reason that it raises an
/// issue, so two variables make two issues.
extension SwiftTUIEnvironmentVariable: RuntimeIssueReason {}

extension RuntimeIssue {
  /// What makes two issues the same one to a session.
  package struct Key: Hashable, Sendable {
    package var code: Code
    package var reason: Reason?
    package var identity: Identity?
    package var viewType: String?
  }

  package var key: Key {
    Key(code: typedCode, reason: reason, identity: identity, viewType: viewType)
  }

  /// `bytes` as the text of a ``detail``: printable ASCII as it is, and every
  /// other byte as `\xNN`.
  package static func detail(ofBytes bytes: some Sequence<UInt8>) -> String {
    var text = ""
    for byte in bytes {
      // One byte becomes at most four characters, so a longer text is cut
      // anyway. Stop before a hostile input is copied whole.
      guard text.utf8.count <= maximumDetailBytes else { break }
      switch byte {
      case 0x5C: text += "\\\\"
      case 0x20...0x7E: text.unicodeScalars.append(Unicode.Scalar(byte))
      default:
        let hex = String(byte, radix: 16)
        text += "\\x" + (hex.utf8.count < 2 ? "0" : "") + hex
      }
    }
    return text
  }

  private static func boundedDetail(_ text: String) -> String {
    let mark = "..."
    var result = ""
    var length = 0
    // The length that still leaves room for the mark.
    var cut = 0
    for scalar in text.unicodeScalars {
      let part = escaped(scalar)
      guard length + part.utf8.count <= maximumDetailBytes else {
        return String(decoding: result.utf8.prefix(cut), as: UTF8.self) + mark
      }
      result += part
      length += part.utf8.count
      if length <= maximumDetailBytes - mark.utf8.count { cut = length }
    }
    return result
  }

  /// `text` on one physical line: each control character and each line
  /// separator becomes an escape sequence that a terminal does not act on.
  package static func singleLine(_ text: String) -> String {
    text.unicodeScalars.reduce(into: "") { $0 += escaped($1) }
  }

  private static func escaped(_ scalar: Unicode.Scalar) -> String {
    switch scalar.value {
    case 0x0A: return "\\n"
    case 0x0D: return "\\r"
    case 0x09: return "\\t"
    case 0...0x1F, 0x7F...0x9F, 0x2028, 0x2029, 0x202A...0x202E, 0x2066...0x2069:
      return "\\u{" + String(scalar.value, radix: 16) + "}"
    default: return String(scalar)
    }
  }
}
