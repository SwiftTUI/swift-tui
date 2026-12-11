import Foundation
import Testing

/// Source gate for the content edge of primitive modifiers.
///
/// `ModifiedContent` can update its content's dynamic properties before the
/// modifier resolves only when the modifier states the context the content
/// will see: `ContextEditingPrimitiveViewModifier.dynamicPropertyContentPreparation`.
/// A primitive modifier that resolves its content at its own node under a
/// changed context, and states nothing, is still correct, and it denies its
/// outer reuse door whenever the content has a dynamic-property surface. No
/// behaviour test sees that cost. This suite reads the sources instead: every
/// content edge that leaves the given context must be a stated one, a
/// structural one, or a listed denial with its reason.
///
/// The scan knows the one shape every primitive modifier in the module uses:
/// `content.resolve…Work(in: <context>)`, in a declaration that starts in
/// column one. A modifier that reaches its content another way, or that is
/// nested in another type, is outside this gate.
@Suite("Context-editing modifier totality")
struct ContextEditingModifierTotalityTests {
  /// Primitive modifiers that hand their content a context other than the
  /// given one or a child of it, and state no content context. Each denies
  /// its outer reuse door over a content with a dynamic-property surface. An
  /// entry records why the modifier states nothing today.
  private static let statedDenials: [String: String] = [
    "IDModifier":
      "routes its content to the entity's own context; the content resolves under that owner",
    "ExactIdentityModifier":
      "routes its content to the entity's own context; the content resolves under that owner",
    "ValueAnimationModifier":
      "the context comes from a value gate that reads and stores state on the evaluating node",
    "ValueTransactionModifier":
      "the context comes from a value gate that reads and stores state on the evaluating node",
    "TransactionModifier":
      "the context comes from running the authored transaction closure",
    "PreparedCellEffectModifier":
      "advances the cell preparation ordinal beside a state-slot write; not decided",
    "GestureAttachmentModifier":
      "appends a gesture suppression scope; whether it can state the context is not decided",
    "SubmitScopeModifier":
      "clears the submit action; whether it can state the context is not decided",
    "PerElementViewModifier":
      "carries an element-modifier passage for the declared-children edge; not decided",
  ]

  private struct ContentEdge {
    var file: String
    var typeName: String
    var argument: String
  }

  @Test("every content edge that leaves the given context is stated, structural or listed")
  func contentEdgesAreClassified() throws {
    let declarations = try Self.topLevelDeclarations()
    // The primitive protocol and every protocol that refines it, directly or
    // through another refinement.
    var primitiveProtocols: Set<String> = ["PrimitiveViewModifier"]
    var grew = true
    while grew {
      grew = false
      for declaration in declarations
      where declaration.isProtocol && !primitiveProtocols.contains(declaration.name)
        && !declaration.headerIdentifiers.isDisjoint(with: primitiveProtocols)
      {
        primitiveProtocols.insert(declaration.name)
        grew = true
      }
    }
    #expect(primitiveProtocols.contains("ContextEditingPrimitiveViewModifier"))
    #expect(primitiveProtocols.contains("PerElementViewModifier"))

    let contextEditing = Set(
      declarations.filter {
        !$0.isProtocol && $0.headerIdentifiers.contains("ContextEditingPrimitiveViewModifier")
      }.map(\.name))
    // A type that conforms, and each primitive protocol, whose extensions hold
    // content edges that every conformer shares.
    let primitive = Set(
      declarations.filter { !$0.headerIdentifiers.isDisjoint(with: primitiveProtocols) }
        .map(\.name))
    #expect(primitive.count >= 60, "the scan found implausibly few primitive modifiers")
    #expect(contextEditing.count >= 3)

    var edited: [ContentEdge] = []
    var edgeCount = 0
    for declaration in declarations where primitive.contains(declaration.name) {
      for argument in Self.contentEdgeArguments(in: declaration.body) {
        edgeCount += 1
        // The given context, unchanged: nothing to state.
        if argument == "context" { continue }
        // A child context moves the structural path. The nested resolve owns
        // that content; no same-node context exists to state.
        if argument.contains(".child(component:") { continue }
        edited.append(
          ContentEdge(file: declaration.file, typeName: declaration.name, argument: argument))
      }
    }
    #expect(edgeCount >= 60, "the scan found implausibly few content edges")

    for edge in edited where !contextEditing.contains(edge.typeName) {
      #expect(
        Self.statedDenials[edge.typeName] != nil,
        """
        \(edge.typeName) (\(edge.file)) resolves its content in `\(edge.argument)` and states \
        no content context, so it denies its outer reuse door over content with dynamic \
        properties. Conform it to ContextEditingPrimitiveViewModifier, or list it in \
        statedDenials with the reason it cannot state the context before it resolves.
        """
      )
    }

    let denying = Set(edited.map(\.typeName)).subtracting(contextEditing)
    for name in Self.statedDenials.keys {
      #expect(
        denying.contains(name),
        "statedDenials lists \(name), which no longer hands its content an unstated edited context"
      )
    }
  }

  @Test("the scan sees an edited context and passes the given one")
  func scanClassifiesContentEdges() {
    let body = """
        return content.resolveElementsWork(in: context)
        return content.resolveWork(
          in: context.child(component: .named("base"))
        ).map { $0 }
        return content.resolveElementsWork(in: context.settingEnvironment(\\.key, to: f(x)))
      """
    #expect(
      Self.contentEdgeArguments(in: body) == [
        "context",
        #"context.child(component: .named("base"))"#,
        #"context.settingEnvironment(\.key, to: f(x))"#,
      ])
  }

  private struct Declaration {
    var file: String
    var name: String
    var isProtocol: Bool
    var header: String
    var body: String

    /// Every identifier in the header: the declared name, and each name in
    /// the inheritance clause and the `where` clause.
    var headerIdentifiers: Set<String> {
      Set(
        header.split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "_") })
          .map(String.init))
    }
  }

  /// Every top-level type, protocol or extension declaration under
  /// `Sources/SwiftTUIViews`: its name, its header up to the opening brace,
  /// and its body up to the closing brace in column one.
  private static func topLevelDeclarations() throws -> [Declaration] {
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let sources = root.appendingPathComponent("Sources/SwiftTUIViews")
    let enumerator = try #require(
      FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
    let opening = try NSRegularExpression(
      pattern: #"^(?:[@\w().]+\s+)*(struct|class|enum|extension|protocol)\s+(\w+)"#)
    var declarations: [Declaration] = []
    for case let file as URL in enumerator where file.pathExtension == "swift" {
      let lines = try String(contentsOf: file, encoding: .utf8)
        .split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
      var index = 0
      while index < lines.count {
        let line = lines[index]
        guard
          let match = opening.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
          let kindRange = Range(match.range(at: 1), in: line),
          let nameRange = Range(match.range(at: 2), in: line)
        else {
          index += 1
          continue
        }
        var header = line
        while !header.contains("{"), index + 1 < lines.count {
          index += 1
          header += " " + lines[index]
        }
        var body: [String] = []
        if !header.hasSuffix("}") {
          index += 1
          while index < lines.count, lines[index] != "}" {
            body.append(lines[index])
            index += 1
          }
        }
        declarations.append(
          Declaration(
            file: file.lastPathComponent,
            name: String(line[nameRange]),
            isProtocol: line[kindRange] == "protocol",
            header: header,
            body: body.joined(separator: "\n")))
        index += 1
      }
    }
    return declarations
  }

  /// The `in:` argument of every `content.resolve…Work(in:)` call in `body`,
  /// with runs of whitespace collapsed.
  private static func contentEdgeArguments(in body: String) -> [String] {
    var arguments: [String] = []
    var remainder = Substring(body)
    while let call = remainder.range(
      of: #"\bcontent\s*\.\s*resolve\w*Work\(\s*in:\s*"#, options: .regularExpression)
    {
      var depth = 1
      var end = call.upperBound
      while end < remainder.endIndex {
        let character = remainder[end]
        if character == "(" { depth += 1 }
        if character == ")" {
          depth -= 1
          if depth == 0 { break }
        }
        end = remainder.index(after: end)
      }
      arguments.append(
        remainder[call.upperBound..<end]
          .split(whereSeparator: \.isWhitespace).joined(separator: " "))
      remainder = remainder[end...]
    }
    return arguments
  }
}
