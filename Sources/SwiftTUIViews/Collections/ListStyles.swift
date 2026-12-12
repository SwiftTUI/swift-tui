public import SwiftTUICore

/// Resolves the chrome, insets, and separators a list renders with.
///
/// A list style is a value style: it implements
/// ``ListStyle/resolveStyle(for:)`` and returns a `ResolvedListStyle`
/// describing the container chrome, the scope that chrome is painted at, the
/// content insets, and whether row and section separators are drawn. It never
/// builds a body, so the list primitive keeps row virtualization, selection,
/// focus, keyboard navigation, scroll currency, and accessibility semantics
/// whatever the style resolves. Table treatments are a separate family; see
/// ``TableStyle``.
///
/// Apply a style with `listStyle(_:)`. The value is stored in the
/// environment for the subtree, so the nearest modifier above a list wins. The
/// built-ins are ``AnyListStyle/automatic``, ``AnyListStyle/plain``, and
/// ``AnyListStyle/insetGrouped``; `.automatic` is a fixed alias of
/// `.insetGrouped`.
///
/// A conforming type must be a value type and `Sendable`, because the
/// environment carries it across resolves. The resolved style is validated.
/// A negative or too large inset, or a container with an invalid inset, stroke
/// width or corner radius, reports `style.invalidResolution`, and the whole
/// result of ``AnyListStyle/automatic`` renders instead.
///
/// ```swift
/// struct BareListStyle: ListStyle, Equatable {
///   var snapshotLabel: String { "BareListStyle" }
///
///   func resolveStyle(
///     for configuration: ListStyleConfiguration
///   ) -> ResolvedListStyle {
///     .init(showsRowSeparators: false, showsSectionSeparators: false)
///   }
/// }
/// ```
public protocol ListStyle: Sendable {
  /// The label reported in snapshots and diagnostics.
  ///
  /// Diagnostic text, not identity: do not branch on it. ``AnyListStyle`` stamps
  /// this label onto the resolved style's `snapshotLabel`, replacing the
  /// variant label the resolved style carried, so a list snapshot reports the
  /// style rather than the constant it returned.
  var snapshotLabel: String { get }

  /// Resolves the style that a list renders with for the given render state.
  ///
  /// Called on the main actor once per list resolve. A valid value is used as
  /// returned, and no field is clamped. An invalid value is replaced as a whole.
  ///
  /// - Parameter configuration: The list's selectability, enablement, focus, and
  ///   style environment for this resolve.
  /// - Returns: The container chrome, insets, and separator visibility for the
  ///   list.
  @MainActor
  func resolveStyle(
    for configuration: ListStyleConfiguration
  ) -> ResolvedListStyle
}

extension ListStyle {
  /// The reflected type name, supplied when a conforming type declares no label.
  public var snapshotLabel: String {
    String(reflecting: Self.self)
  }
}

/// The render state a list style may consult.
///
/// Every member is read-only render state: there is no authored view slot and no
/// binding here, because a list style resolves a value rather than building a
/// body. List chrome is focus- and enabled-sensitive; built-in styles currently
/// return the same resolved style for every state, and the state is supplied so
/// custom styles can do better without a second resolution path.
public struct ListStyleConfiguration: Sendable {
  /// Whether the list was declared with a selection binding, so rows can take
  /// selection. It does not say that anything is selected.
  public var isSelectable: Bool

  /// Whether the list is enabled, from the nearest `disabled(_:)` value.
  public var isEnabled: Bool

  /// Whether focus currently rests on the list itself.
  public var isFocused: Bool

  /// Whether the focus effect is enabled for this subtree. A style that paints
  /// focus chrome should do so only when this is `true` and ``isFocused`` is
  /// `true`.
  public var showsFocusEffect: Bool

  /// The theme, appearance, inherited paints, and cell metrics captured from the
  /// environment, for deriving colors instead of hardcoding them.
  public var styleEnvironment: StyleEnvironmentSnapshot

  /// The framework's construction path, exposed to test targets through
  /// `@_spi(StyleFixtures)` so a style resolves against a fixture without a
  /// live render.
  @_spi(StyleFixtures)
  public init(
    isSelectable: Bool,
    isEnabled: Bool,
    isFocused: Bool,
    showsFocusEffect: Bool,
    styleEnvironment: StyleEnvironmentSnapshot
  ) {
    self.isSelectable = isSelectable
    self.isEnabled = isEnabled
    self.isFocused = isFocused
    self.showsFocusEffect = showsFocusEffect
    self.styleEnvironment = styleEnvironment
  }
}

private protocol AnyListStyleBox: AnyStyleBox {
  var snapshotLabel: String { get }

  @MainActor
  func resolveStyle(for configuration: ListStyleConfiguration) -> ResolvedListStyle
}

extension ConcreteStyleBox: AnyListStyleBox where S: ListStyle {

  var snapshotLabel: String {
    style.snapshotLabel
  }

  @MainActor
  func resolveStyle(for configuration: ListStyleConfiguration) -> ResolvedListStyle {
    var resolvedStyle = style.resolveStyle(for: configuration)
    resolvedStyle.snapshotLabel = style.snapshotLabel
    return resolvedStyle
  }

}

/// Type-erased storage for a list style, the value the environment carries.
///
/// Resolving through the eraser overwrites the resolved style's `snapshotLabel`
/// with the wrapped style's label, so a variant label such as
/// `"ResolvedListStyle.plain"` survives only when
/// ``ListStyle/resolveStyle(for:)`` is called directly.
public struct AnyListStyle: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
  private let box: any AnyListStyleBox

  /// Wraps a concrete list style for storage in the environment.
  ///
  /// - Parameter style: The style to erase. It is kept boxed, so reuse
  ///   comparisons still see the concrete value.
  public init<S: ListStyle>(
    _ style: S
  ) {
    box = ConcreteStyleBox(style: style)
  }

  /// The default list style, a fixed alias of ``insetGrouped``: rounded chrome
  /// around each section, one cell of content inset, and no separators.
  public static var automatic: Self {
    Self(AutomaticListStyle())
  }

  /// A list with no container chrome and no insets, where rows are divided by
  /// horizontal row and section separators.
  public static var plain: Self {
    Self(PlainListStyle())
  }

  /// A list where each section sits inside rounded box-drawing chrome with one
  /// cell of content inset on every edge, and no separators are drawn.
  public static var insetGrouped: Self {
    Self(InsetGroupedListStyle())
  }

  /// The wrapped style's ``ListStyle/snapshotLabel``.
  public var description: String {
    box.snapshotLabel
  }

  /// The wrapped style's ``ListStyle/snapshotLabel``, the same text as
  /// ``description``.
  public var debugDescription: String {
    box.snapshotLabel
  }

  @MainActor
  package func resolveStyle(for configuration: ListStyleConfiguration) -> ResolvedListStyle {
    let resolved = box.resolveStyle(for: configuration)
    return StyleMisuse.validatedResolvedStyle(
      resolved, problems: resolved.validationProblems, family: "ListStyle",
      styleLabel: description, identity: ViewNodeContext.current?.identity,
      report: { RuntimeIssueMailbox.record($0) },
      fallback: { Self.automatic.box.resolveStyle(for: configuration) }
    )
  }
}

extension AnyListStyle: TypedReuseEqualityProviding {
  package func isEqualForReuse(to other: any Sendable) -> Bool {
    guard let other = other as? Self else {
      return false
    }
    return box.isEqualForReuse(to: other.box)
  }
}

/// The default list style: a fixed alias of ``InsetGroupedListStyle``.
///
/// It resolves the same rounded per-section chrome, one-cell content insets, and
/// suppressed separators, and it does not consult the configuration to do so.
public struct AutomaticListStyle: ListStyle, Sendable {
  /// Creates the style.
  public init() {}

  /// The label reported in snapshots and diagnostics, `"ListStyle.automatic"`.
  public var snapshotLabel: String {
    "ListStyle.automatic"
  }

  /// Returns the inset-grouped resolved style for every render state.
  ///
  /// - Parameter configuration: The list's render state, which this style
  ///   ignores.
  /// - Returns: `ResolvedListStyle.insetGrouped`.
  @MainActor
  public func resolveStyle(
    for configuration: ListStyleConfiguration
  ) -> ResolvedListStyle {
    .insetGrouped
  }
}

/// A separator-driven list style with no outer chrome.
///
/// It paints no container, applies no content insets, and draws both row and
/// section separators, so rows read as a flat divided run of lines.
public struct PlainListStyle: ListStyle, Sendable {
  /// Creates the style.
  public init() {}

  /// The label reported in snapshots and diagnostics, `"ListStyle.plain"`.
  public var snapshotLabel: String {
    "ListStyle.plain"
  }

  /// Returns the separator-driven resolved style for every render state.
  ///
  /// - Parameter configuration: The list's render state, which this style
  ///   ignores.
  /// - Returns: `ResolvedListStyle.plain`.
  @MainActor
  public func resolveStyle(
    for configuration: ListStyleConfiguration
  ) -> ResolvedListStyle {
    .plain
  }
}

/// A grouped list style with rounded section chrome.
///
/// Each section is boxed in rounded box-drawing glyphs, content is inset one cell
/// on every edge, and neither row nor section separators are drawn, since the
/// chrome already divides the sections.
public struct InsetGroupedListStyle: ListStyle, Sendable {
  /// Creates the style.
  public init() {}

  /// The label reported in snapshots and diagnostics,
  /// `"ListStyle.insetGrouped"`.
  public var snapshotLabel: String {
    "ListStyle.insetGrouped"
  }

  /// Returns the rounded per-section resolved style for every render state.
  ///
  /// - Parameter configuration: The list's render state, which this style
  ///   ignores.
  /// - Returns: `ResolvedListStyle.insetGrouped`.
  @MainActor
  public func resolveStyle(
    for configuration: ListStyleConfiguration
  ) -> ResolvedListStyle {
    .insetGrouped
  }
}

extension AutomaticListStyle: ReuseTransparentStyle {}
extension PlainListStyle: ReuseTransparentStyle {}
extension InsetGroupedListStyle: ReuseTransparentStyle {}
