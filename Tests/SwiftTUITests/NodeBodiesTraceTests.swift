import Testing

@testable import SwiftTUICore
@testable import SwiftTUIGraph
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

#if DEBUG
  /// A view with a body adds no node: its body runs on the node that resolves
  /// it. `NodeBodiesTrace` is the debug output that says which body types a
  /// node evaluates.
  @MainActor
  @Suite("Node labels name the body types evaluated on a node")
  struct NodeBodiesTraceTests {
    /// Collects the lines of one renderer's frames.
    @MainActor
    private final class Lines {
      var all: [String] = []
    }

    private struct Leaf: View {
      var body: some View { Text("leaf") }
    }

    /// Its body is one view with a body, so both bodies run on one node.
    private struct Wrapper: View {
      var body: some View { Leaf() }
    }

    private struct Root: View {
      var body: some View {
        VStack(alignment: .leading, spacing: 0) {
          Wrapper()
          Text("sibling")
        }
      }
    }

    /// Takes the place of `Root` at the same identity. The static type of a
    /// view fixes the bodies that its node evaluates, so the list of one node
    /// changes only when another view type is resolved on it.
    private struct ReplacementRoot: View {
      var body: some View { Text("replaced") }
    }

    private let rootIdentity = testIdentity("NodeBodies")

    private func render<Content: View>(
      _ root: Content, in renderer: DefaultRenderer, lines: Lines, first: Bool = false
    ) {
      NodeBodiesTrace.$sink.withValue({ lines.all.append($0) }) {
        _ = renderer.render(
          root,
          context: .init(
            identity: rootIdentity, invalidatedIdentities: first ? [] : [rootIdentity]))
      }
    }

    /// The names in the `bodies=[…]` field of a line, without the module and
    /// the enclosing types.
    private func bodies(of line: String) -> [String] {
      guard let start = line.firstRange(of: "bodies=["),
        let end = line[start.upperBound...].firstIndex(of: "]")
      else { return [] }
      return line[start.upperBound..<end].split(separator: ",").map { name in
        String(name.split(separator: ".").last ?? name)
      }
    }

    /// The value of a ` name=value` field of a line that holds no space.
    private func field(_ name: String, of line: String) -> String? {
      guard let start = line.firstRange(of: " \(name)=") else { return nil }
      return String(line[start.upperBound...].prefix { $0 != " " && $0 != "\n" })
    }

    @Test("one node lists every body evaluated on it, in order")
    func oneNodeListsEveryBody() throws {
      let lines = Lines()
      let renderer = DefaultRenderer(layoutEngine: .init(cache: MeasurementCache()))
      render(Root(), in: renderer, lines: lines, first: true)

      #expect(lines.all.allSatisfy { $0.hasPrefix("[NODE-BODIES] ") && $0.hasSuffix("\n") })
      let labels = lines.all.map(bodies(of:))
      // `Wrapper` and `Leaf` have no node of their own. Their bodies run on
      // the node of the stack's first slot, and that one node names both.
      #expect(labels.contains(["Wrapper", "Leaf"]))
      #expect(!labels.contains(["Leaf"]))
      #expect(labels.contains(["Root"]))

      let wrapperLine = try #require(lines.all.first { bodies(of: $0) == ["Wrapper", "Leaf"] })
      let wrapperPath = try #require(field("path", of: wrapperLine))
      #expect(wrapperPath.hasPrefix("NodeBodies/"))
      // The identity path of the node names neither view. The label does.
      #expect(!wrapperPath.contains("Wrapper"))
      #expect(!wrapperPath.contains("Leaf"))
    }

    @Test("a node is listed again only when its body types change")
    func listedAgainOnlyOnChange() throws {
      let lines = Lines()
      let renderer = DefaultRenderer(layoutEngine: .init(cache: MeasurementCache()))
      render(Root(), in: renderer, lines: lines, first: true)
      let afterFirst = lines.all.count
      let rootLine = try #require(lines.all.first { bodies(of: $0) == ["Root"] })

      render(Root(), in: renderer, lines: lines)
      #expect(lines.all.count == afterFirst, "the same bodies on the same nodes add no line")

      render(ReplacementRoot(), in: renderer, lines: lines)
      let news = Array(lines.all.dropFirst(afterFirst))
      #expect(news.map(bodies(of:)) == [["ReplacementRoot"]])
      let replacementLine = try #require(news.first)
      #expect(field("owner", of: replacementLine) == field("owner", of: rootLine))
      #expect(field("path", of: replacementLine) == "NodeBodies")
    }

    /// The tests that install a process-wide debug directory are isolated to
    /// the main actor and never suspend, as this one is, so none of them can
    /// arm the trace during the unarmed frame.
    @Test("a frame without a sink or a debug bundle is not remembered as listed")
    func unarmedFrameIsNotRemembered() {
      let lines = Lines()
      let renderer = DefaultRenderer(layoutEngine: .init(cache: MeasurementCache()))
      _ = renderer.render(Root(), context: .init(identity: rootIdentity))

      // Had the unarmed frame remembered its labels, this frame would see the
      // same labels and list nothing.
      render(Root(), in: renderer, lines: lines)
      #expect(lines.all.map(bodies(of:)).contains(["Root"]))
    }
  }
#endif
