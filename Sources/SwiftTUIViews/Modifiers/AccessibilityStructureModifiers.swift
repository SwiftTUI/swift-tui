public import SwiftTUICore

extension View {
  /// Groups related semantic content without changing its visual layout.
  public func accessibilityElement(children: AccessibilityChildBehavior = .ignore) -> some View {
    modifier(AccessibilityStructureModifier(children: children, priority: nil))
  }

  /// Orders peers within the same accessibility container, highest priority first.
  public func accessibilitySortPriority(_ priority: Double) -> some View {
    modifier(AccessibilityStructureModifier(children: nil, priority: priority))
  }

  /// Replaces this view's accessibility output with unpainted authored views.
  /// Bind representation controls to the same application state as the visual control.
  public func accessibilityRepresentation<Representation: View>(
    @ViewBuilder representation: () -> Representation
  ) -> some View {
    modifier(
      AccessibilityRepresentationModifier(
        representation: representation(), scope: makeCapturedSubviewScope(),
        replacesElement: true))
  }

  /// Replaces semantic descendants while retaining this view's own name and role.
  public func accessibilityChildren<Children: View>(
    @ViewBuilder children: () -> Children
  ) -> some View {
    modifier(
      AccessibilityRepresentationModifier(
        representation: children(), scope: makeCapturedSubviewScope(),
        replacesElement: false))
  }
}

private struct AccessibilityStructureModifier: IterativePrimitiveViewModifier {
  let children: AccessibilityChildBehavior?
  let priority: Double?

  func makeResolveWork<Base: View>(
    content: ModifierContentInputs<Base>, in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    content.resolveWork(in: context).map { completed in
      var node = completed
      var structure = node.semanticMetadata.accessibilityStructure ?? .init()
      if let children { structure.children = children }
      if let priority, !priority.isNaN { structure.sortPriority = priority }
      node.semanticMetadata.accessibilityStructure = structure
      return [node]
    }
  }
}

private struct AccessibilityRepresentationModifier<Representation: View>:
  IterativePrimitiveViewModifier
{
  let representation: Representation
  let scope: CapturedSubviewScope
  let replacesElement: Bool

  func makeResolveWork<Base: View>(
    content: ModifierContentInputs<Base>, in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    content.resolveWork(in: context.child(component: .named("visual"))).flatMap { completed in
      let virtualContext = context.child(component: .named("accessibility"))
      return withAuthoringContext(scope.authoringContext) {
        resolveViewWork(representation, in: virtualContext)
      }.map { representationNode in
        let replacesElement = self.replacesElement
        let node = ResolvedNode(
          identity: context.identity, kind: .view(.accessibilityRepresentation),
          children: [completed, representationNode], environmentSnapshot: context.environment,
          transactionSnapshot: context.transaction,
          layoutBehavior: .decoration(primaryIndex: 0, alignment: .topLeading))
        return [
          node.decoratingChildren { children in
            guard children.count == 2 else { return }
            children[1] = markingVirtualAccessibility(children[1])
            if replacesElement {
              children[0].semanticMetadata.accessibilityHidden = true
            } else {
              var structure = children[0].semanticMetadata.accessibilityStructure ?? .init()
              structure.children = .ignore
              structure.keepsVirtualChildren = true
              children[0].semanticMetadata.accessibilityStructure = structure
              children[0].semanticMetadata.accessibilityVisualContent = nil
              children[0].semanticMetadata.accessibilityRole =
                children[0].semanticMetadata.accessibilityRole ?? .group
              children[1].semanticMetadata.isAccessibilityContent = true
              let parent = children[0].identity
              children[1].semanticMetadata.accessibilityStructure?.parent = parent
            }
          }
        ]
      }
    }
  }
}

/// Mark every resolved node so retained children preserve the presentation boundary.
package func markingVirtualAccessibility(_ root: ResolvedNode, labelOnly: Bool = false)
  -> ResolvedNode
{
  var steps: [(ResolvedNode, Bool)] = [(root, false)]
  var completed: [ResolvedNode] = []
  while let (source, assembling) = steps.popLast() {
    if !assembling {
      steps.append((source, true))
      for child in source.children.reversed() { steps.append((child, false)) }
    } else {
      var node = source
      var structure = node.semanticMetadata.accessibilityStructure ?? .init()
      structure.isVirtual = true
      node.semanticMetadata.accessibilityStructure = structure
      if labelOnly {
        node.semanticMetadata.accessibilityControl = nil
        node.semanticMetadata.accessibilityRole = nil
        node.semanticMetadata.isFocusable = false
        node.semanticMetadata.isAccessibilityContent = false
      }
      let count = source.children.count
      if count > 0 {
        node.setChildrenPreservingDerivedState(Array(completed.suffix(count)))
        completed.removeLast(count)
      }
      completed.append(node)
    }
  }
  return completed.removeLast()
}

extension View {
  /// Adds this semantic element to a named navigation group. Browser hosts
  /// expose groups through native controls alongside their role-based reading
  /// navigation. This does not create a keyboard focus stop in the application.
  public func accessibilityNavigationCategory(_ name: String) -> some View {
    modifier(AccessibilityNavigationCategoryModifier(name: name))
  }
}

private struct AccessibilityNavigationCategoryModifier: IterativePrimitiveViewModifier {
  let name: String
  func makeResolveWork<Base: View>(
    content: ModifierContentInputs<Base>, in context: ResolveContext
  ) -> ResolveWork<[ResolvedNode]> {
    content.resolveWork(in: context).map { completed in
      guard name.contains(where: { !$0.isWhitespace }) else { return [completed] }
      var node = completed
      var structure = node.semanticMetadata.accessibilityStructure ?? .init()
      if !structure.navigationCategories.contains(name) {
        structure.navigationCategories.append(name)
      }
      node.semanticMetadata.accessibilityStructure = structure
      installAccessibilityFocusActions(on: &node)
      return [node]
    }
  }
}
