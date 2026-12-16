@_spi(Testing) import SwiftTUICore

protocol AnyTabViewStyleBox: AnyStyleBox {
  var confinesFocusToRoutes: Bool { get }

  @MainActor
  func resolveStyle(
    for configuration: TabViewStyleConfiguration
  ) -> ResolvedTabViewStyle

  @MainActor
  func resolveBody(
    configuration: TabViewStyleBodyConfiguration,
    in context: ResolveContext
  ) -> ResolveWork<ResolvedNode>
}

extension ConcreteStyleBox: AnyTabViewStyleBox where S: TabViewStyle {
  var confinesFocusToRoutes: Bool { style is any RoutedTabFocusStyle }

  @MainActor
  func resolveStyle(
    for configuration: TabViewStyleConfiguration
  ) -> ResolvedTabViewStyle {
    style.resolveStyle(for: configuration)
  }

  @MainActor
  func resolveBody(
    configuration: TabViewStyleBodyConfiguration,
    in context: ResolveContext
  ) -> ResolveWork<ResolvedNode> {
    // TabBody is the seam the `8ace32a5` regression wedged on, and so the
    // reason `resolveStyleBody` rebases rather than mints a fresh scope.
    resolveBody(
      configuration: configuration, styleLabel: style.snapshotLabel, in: context,
      makeBody: { style, configuration in style.makeBody(configuration: configuration) })
  }
}

/// These stateless styles draw every strip-focus change inside the item
/// and overflow routes. A custom style may use the same routes for input
/// and still draw a separate focus indicator anywhere in its body.
private protocol RoutedTabFocusStyle: TabViewStyle {}

extension AutomaticTabViewStyle: RoutedTabFocusStyle {}
extension UnderlineTabViewStyle: RoutedTabFocusStyle {}
extension LiteralTabsTabViewStyle: RoutedTabFocusStyle {}
extension PowerlineTabViewStyle: RoutedTabFocusStyle {}

// Reuse depends on the style's value, independently of where it draws focus.
extension AutomaticTabViewStyle: ReuseTransparentStyle {}
extension UnderlineTabViewStyle: ReuseTransparentStyle {}
extension LiteralTabsTabViewStyle: ReuseTransparentStyle {}
extension PowerlineTabViewStyle: ReuseTransparentStyle {}

package func tabItemIdentity(
  for controlIdentity: Identity,
  index: Int
) -> Identity {
  controlIdentity.child(.indexed("TabItem", index: index))
}

package func tabOverflowTriggerIdentity(
  for controlIdentity: Identity
) -> Identity {
  controlIdentity.child(.named("TabOverflowTrigger"))
}

package func tabOverflowItemIdentity(
  for controlIdentity: Identity,
  index: Int
) -> Identity {
  controlIdentity.child(.indexed("TabOverflowItem", index: index))
}
