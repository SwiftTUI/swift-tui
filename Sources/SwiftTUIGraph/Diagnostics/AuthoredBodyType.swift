/// A view or modifier type of the application, as the author of the values
/// that its `body` makes.
///
/// A runtime issue names this type beside the identity of the view it is
/// about. One identity can carry several bodies, and an identity path names
/// positions, not declarations. The framework's own composed views are not
/// authors: an issue inside one of them came from the application's body
/// around it.
package struct AuthoredBodyType: Hashable, Sendable {
  private let id: ObjectIdentifier

  /// The answer for each type whose body was evaluated. Every body evaluation
  /// asks, so after the first one the answer is one dictionary lookup.
  @MainActor private static var authors: [ObjectIdentifier: AuthoredBodyType?] = [:]
  @MainActor private static var names: [AuthoredBodyType: String] = [:]

  /// The author of the body of `type`, or `nil` when the framework declares it.
  ///
  /// - Parameter declared: The type to name for `type`, asked for once. A view
  ///   that a modifier's body makes is declared by the modifier.
  @MainActor
  package static func author(
    ofBodyOf type: Any.Type, declaredBy declared: () -> Any.Type
  ) -> AuthoredBodyType? {
    let key = ObjectIdentifier(type)
    if let known = authors[key] {
      return known
    }
    let declared = declared()
    let name = BodyChangeRecord.name(of: declared)
    let author =
      isFrameworkDeclaration(name) ? nil : AuthoredBodyType(id: ObjectIdentifier(declared))
    if let author { names[author] = name }
    authors[key] = author
    return author
  }

  /// The qualified name of the type.
  @MainActor
  package var name: String { Self.names[self] ?? "" }

  /// The modules of this package that declare views.
  private static let frameworkModules: Set<String> = [
    "SwiftTUIPrimitives", "SwiftTUIGraph", "SwiftTUICore", "SwiftTUIViews", "SwiftTUIRuntime",
    "SwiftTUIAnimatedImage",
  ]

  /// Whether the declaration with this qualified name is the framework's. A
  /// type that an application nests in a framework type is spelled
  /// `(extension in App):SwiftTUIViews.Text.Badge`, and is the application's.
  static func isFrameworkDeclaration(_ name: String) -> Bool {
    let module: Substring
    if name.hasPrefix("(extension in ") {
      module = name.dropFirst("(extension in ".count).prefix { $0 != ")" }
    } else {
      module = name.prefix { $0 != "." }
    }
    return frameworkModules.contains(String(module))
  }
}

extension ViewNode {
  /// The name of the type whose body made the value that this node resolves:
  /// the innermost application body evaluated on this node, or else on the
  /// nearest node around it.
  package var authoredBodyTypeName: String? {
    var node: ViewNode? = self
    // Two links can lead up from a node, so bound the walk instead of proving
    // that a frame under construction has no cycle.
    var remaining = 4_096
    while let current = node, remaining > 0 {
      if let author = current.authoredBodyType { return author.name }
      node = current.evaluationHost ?? current.parent
      remaining -= 1
    }
    return nil
  }
}

extension ViewGraph {
  /// `issue` with the name of the view type that raised it, when the issue is
  /// the application's and does not carry one.
  package func namingAuthor(of issue: RuntimeIssue) -> RuntimeIssue {
    guard issue.origin == .app, issue.viewType == nil else { return issue }
    let node = issue.identity.flatMap { node(at: $0) } ?? ViewNodeContext.current
    guard let name = node?.authoredBodyTypeName else { return issue }
    var issue = issue
    issue.viewType = name
    return issue
  }
}
