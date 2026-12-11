/// What a host can show about focus after a committed frame: the element that
/// has focus, and what that element does with input.
///
/// A host uses it outside the cells. A touch host, for example, opens its
/// software keyboard when ``prefersTextInput`` is true. The focus style that a
/// control draws in its own cells is not part of it.
public struct FocusIndicator: Equatable, Sendable {
  public enum Semantics: CaseIterable, Equatable, Sendable {
    case none
    case automatic
    case activate
    case edit
  }

  public var focusedIdentity: Identity?
  public var semantics: Semantics

  public init(
    focusedIdentity: Identity?,
    semantics: Semantics
  ) {
    self.focusedIdentity = focusedIdentity
    self.semantics = semantics
  }

  public static let none = Self(
    focusedIdentity: nil,
    semantics: .none
  )

  public var hasFocusedRegion: Bool {
    focusedIdentity != nil
  }

  public var prefersTextInput: Bool {
    semantics == .edit
  }
}

extension SemanticSnapshot {
  /// Returns the host-facing focus indicator represented by the committed
  /// semantic snapshot for the currently focused identity.
  public func focusIndicator(
    for focusedIdentity: Identity?
  ) -> FocusIndicator {
    guard let focusedIdentity else {
      return .none
    }
    guard let region = focusRegions.first(where: { $0.identity == focusedIdentity }) else {
      return .none
    }

    return FocusIndicator(
      focusedIdentity: focusedIdentity,
      semantics: .init(region.focusInteractions)
    )
  }
}

extension FocusIndicator.Semantics {
  fileprivate init(_ interactions: FocusInteractions) {
    switch interactions {
    case .automatic:
      self = .automatic
    case .activate:
      self = .activate
    case .edit:
      self = .edit
    }
  }
}
