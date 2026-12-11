import SwiftTUICore

extension View {
  package func resolveElements(in context: ResolveContext) -> [ResolvedNode] {
    // Module-qualified: inside a `View`, this member hides the free function
    // of the same base name.
    SwiftTUIViews.resolveElements(self, in: context)
  }

  package func resolve(in context: ResolveContext) -> ResolvedNode {
    resolveNode(self, in: context)
  }
}
