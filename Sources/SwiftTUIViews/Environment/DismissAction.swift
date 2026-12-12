import SwiftTUICore

/// Dismisses the presentation that shows a view.
///
/// Read the action from the environment in a view that a presentation shows,
/// and call it as a function:
///
/// ```swift
/// struct SettingsSheet: View {
///   @Environment(\.dismiss) private var dismiss
///
///   var body: some View {
///     Button("Done") { dismiss() }
///   }
/// }
/// ```
///
/// The action changes the data that presents the view, and nothing else:
///
/// - In a sheet, a full-screen cover, a popover or a toast, it sets the
///   `isPresented` binding to `false`, or the `item` binding to `nil`.
/// - In a destination of a ``NavigationStack``, it removes the last value of
///   the path, or it resets the binding that presents the destination.
/// - In an alert, a confirmation dialog or a menu, and in the root of a
///   navigation stack, it is the action of the presentation around them. So a
///   button in an alert can dismiss the sheet that shows the alert.
/// - Where nothing presents the view, it does nothing.
///   ``EnvironmentValues/isPresented`` is `false` there.
///
/// The action belongs to the view that declares the property. A view that
/// presents a sheet and calls its own `dismiss` from the sheet's content
/// dismisses the presentation that shows the presenter, not the sheet. To
/// dismiss the sheet, read the action in a view inside the sheet's content, or
/// change the binding.
///
/// SwiftTUI makes each action; an app cannot make one.
public struct DismissAction: Sendable {
  /// The presentation that the action dismisses, or `nil` when nothing
  /// presents the view.
  private let presentation: AnyID?
  private let handler: @MainActor @Sendable () -> Void

  /// - Parameter presentation: The identity of the presentation. Two actions
  ///   with the same identity are equal for reuse: each reads the binding when
  ///   it runs, so an earlier copy does the same.
  package init<ID: Hashable & Sendable>(
    presentation: ID,
    handler: @escaping @MainActor @Sendable () -> Void
  ) {
    self.presentation = AnyID(presentation)
    self.handler = handler
  }

  private init() {
    presentation = nil
    handler = {}
  }

  fileprivate static let nothingPresented = Self()

  fileprivate var hasPresentation: Bool { presentation != nil }

  /// Dismisses the presentation, or does nothing when there is none.
  @MainActor
  public func callAsFunction() {
    handler()
  }
}

extension DismissAction: TypedReuseEqualityProviding {
  package func isEqualForReuse(to other: any Sendable) -> Bool {
    guard let other = other as? Self else { return false }
    return presentation == other.presentation
  }
}

private enum DismissActionKey: EnvironmentKey, UnattributedEnvironmentKey {
  static let defaultValue = DismissAction.nothingPresented
}

extension EnvironmentValues {
  /// Dismisses the presentation that shows the view that reads this value.
  ///
  /// See ``DismissAction`` for what the action changes in each presentation.
  public var dismiss: DismissAction {
    dismissAction
  }

  /// Whether a presentation shows the view that reads this value.
  ///
  /// The value is `true` where ``EnvironmentValues/dismiss`` has something to
  /// dismiss.
  public var isPresented: Bool {
    dismissAction.hasPresentation
  }

  /// The stored value of ``dismiss``. A presentation sets it for its content.
  ///
  /// The public property has no setter in any module, so its key path is the
  /// same kind of key path here and in an app. ``describesPresentation(_:)``
  /// compares it.
  package var dismissAction: DismissAction {
    get { self[DismissActionKey.self] }
    set { self[DismissActionKey.self] = newValue }
  }

  /// Whether `keyPath` reads a value that describes the place of the view that
  /// declares an ``Environment`` property.
  package static func describesPresentation(_ keyPath: AnyKeyPath) -> Bool {
    keyPath == \EnvironmentValues.dismiss || keyPath == \EnvironmentValues.isPresented
  }
}
