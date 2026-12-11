import Testing

@testable import SwiftTUICore
@testable import SwiftTUIGraph
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

// The environment model: an environment change is found at the reuse door.
// Nothing pushes it to the readers of the changed key.
//
// A body writes a new value with `.environment`, so that body is evaluated
// again. Each subtree below it then comes to a reuse door with the new
// environment. The door compares that environment with the one the subtree
// was committed under. A subtree that reads the changed key is denied and
// evaluates again. A subtree that does not read it is served.
//
// The fixture keys are declared in this test module on purpose. A key declared
// outside the framework is read only with reader attribution, so the door can
// tolerate a change of it over a subtree that does not read it.

private enum DoorThemeKey: EnvironmentKey {
  static let defaultValue = "base"
}

private enum DoorAccentKey: EnvironmentKey {
  static let defaultValue = "plain"
}

extension EnvironmentValues {
  fileprivate var doorTheme: String {
    get { self[DoorThemeKey.self] }
    set { self[DoorThemeKey.self] = newValue }
  }

  fileprivate var doorAccent: String {
    get { self[DoorAccentKey.self] }
    set { self[DoorAccentKey.self] = newValue }
  }
}

/// Counts body evaluations by name.
///
/// Deliberately a plain class, not `@Observable`: reading it records no
/// dependency, so it cannot make a body evaluate again.
@MainActor
private final class BodyCounts {
  private(set) var counts: [String: Int] = [:]

  func note(_ name: String) {
    counts[name, default: 0] += 1
  }

  subscript(name: String) -> Int {
    counts[name, default: 0]
  }
}

private struct ThemeReader: View {
  @Environment(\.doorTheme) private var theme
  let name: String
  let counts: BodyCounts

  var body: some View {
    let _ = counts.note(name)
    Text("\(name):\(theme)")
  }
}

private struct AccentReader: View {
  @Environment(\.doorAccent) private var accent
  let name: String
  let counts: BodyCounts

  var body: some View {
    let _ = counts.note(name)
    Text("\(name):\(accent)")
  }
}

private struct Plain: View {
  let name: String
  let counts: BodyCounts

  var body: some View {
    let _ = counts.note(name)
    Text(name)
  }
}

/// Two of these are not equal, but both have one debug description. `ForEach`
/// counts duplicates by value and spells an identity with the debug
/// description, so two rows get two nodes and one identity.
private struct SameSpelling: Hashable, Sendable, CustomDebugStringConvertible {
  let raw: Int
  var debugDescription: String { "same" }
}

/// An `Equatable` memo boundary whose value never changes across the frames
/// under test. The value compare always passes, so the environment verdict is
/// the only thing that can deny the door.
private struct Boundary<Content: View>: View, Equatable {
  let content: Content

  // The memo comparator runs off the authoring actor, so the conformance must
  // be `nonisolated`.
  nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
    true
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      content
    }
  }
}

@MainActor
@Suite("An environment change is found at the reuse door")
struct EnvironmentChangeReuseDoorTests {
  private let rootIdentity = testIdentity("Root")

  private func makeRenderer() -> DefaultRenderer {
    DefaultRenderer(layoutEngine: .init(cache: MeasurementCache()))
  }

  /// Renders `view` as the next frame. Only the root is invalidated: no test
  /// here names a reader, and nothing else may make one evaluate.
  private func frame<Root: View>(
    _ view: Root, in renderer: DefaultRenderer, first: Bool = false
  ) -> [String] {
    renderer.render(
      view,
      context: .init(
        identity: rootIdentity, invalidatedIdentities: first ? [] : [rootIdentity])
    ).rasterSurface.lines
  }

  private func rows(_ lines: [String], containing text: String) -> Int {
    lines.filter { $0.contains(text) }.count
  }

  /// The identity of each node that the graph indexes as a reader of `key`,
  /// without the root. A test that uses this writes the key on the root's node.
  /// A write through a key path reads the old value first, so the graph
  /// indexes that node as a reader too, and it is not the reader under test.
  private func readerIdentities<Key: EnvironmentKey>(
    of key: Key.Type, in renderer: DefaultRenderer
  ) -> [Identity] {
    let graph = renderer.viewGraph
    return (graph.environmentDependents[ObjectIdentifier(key)] ?? [])
      .compactMap { graph.identityByNodeID[$0]?.rawValue }
      .filter { $0 != rootIdentity }
  }

  @Test("only the reader of the changed key evaluates again")
  func onlyTheReaderOfTheChangedKeyEvaluates() {
    struct Root: View {
      let theme: String
      let counts: BodyCounts
      var body: some View {
        VStack(alignment: .leading, spacing: 0) {
          Boundary(content: ThemeReader(name: "reader", counts: counts))
          Boundary(content: Plain(name: "unrelated", counts: counts))
        }
        .environment(\.doorTheme, theme)
      }
    }
    let counts = BodyCounts()
    let renderer = makeRenderer()

    let first = frame(Root(theme: "one", counts: counts), in: renderer, first: true)
    #expect(rows(first, containing: "reader:one") == 1)
    #expect(counts["reader"] == 1)
    #expect(counts["unrelated"] == 1)

    let second = frame(Root(theme: "two", counts: counts), in: renderer)
    #expect(rows(second, containing: "reader:two") == 1)
    #expect(counts["reader"] == 2)
    #expect(counts["unrelated"] == 1)
  }

  @Test("two changed keys under two subtrees reach each reader and no reader outside them")
  func changesUnderDisjointSubtreesReachEachReader() {
    struct Root: View {
      let theme: String
      let accent: String
      let counts: BodyCounts
      var body: some View {
        VStack(alignment: .leading, spacing: 0) {
          VStack(alignment: .leading, spacing: 0) {
            Boundary(content: ThemeReader(name: "a", counts: counts))
          }
          .environment(\.doorTheme, theme)
          VStack(alignment: .leading, spacing: 0) {
            Boundary(content: AccentReader(name: "b", counts: counts))
          }
          .environment(\.doorAccent, accent)
          Boundary(content: ThemeReader(name: "c", counts: counts))
        }
      }
    }
    let counts = BodyCounts()
    let renderer = makeRenderer()

    let first = frame(
      Root(theme: "one", accent: "one", counts: counts), in: renderer, first: true)
    #expect(rows(first, containing: "a:one") == 1)
    #expect(rows(first, containing: "b:one") == 1)
    #expect(rows(first, containing: "c:base") == 1)

    let second = frame(Root(theme: "two", accent: "two", counts: counts), in: renderer)
    #expect(rows(second, containing: "a:two") == 1)
    #expect(rows(second, containing: "b:two") == 1)
    #expect(rows(second, containing: "c:base") == 1)
    #expect(counts["a"] == 2)
    #expect(counts["b"] == 2)
    #expect(counts["c"] == 1)
  }

  @Test("readers that share one identity all get the changed value")
  func readersThatShareOneIdentityAllGetTheChange() {
    struct Root: View {
      let theme: String
      let counts: BodyCounts
      var body: some View {
        VStack(alignment: .leading, spacing: 0) {
          Boundary(
            content: ForEach([SameSpelling(raw: 1), SameSpelling(raw: 2)], id: \.self) { row in
              ThemeReader(name: "row\(row.raw)", counts: counts)
            })
        }
        .environment(\.doorTheme, theme)
      }
    }
    let counts = BodyCounts()
    let renderer = makeRenderer()

    let first = frame(Root(theme: "one", counts: counts), in: renderer, first: true)
    #expect(rows(first, containing: "row1:one") == 1)
    #expect(rows(first, containing: "row2:one") == 1)
    // The premise: two live reader nodes, one identity.
    let readers = readerIdentities(of: DoorThemeKey.self, in: renderer)
    #expect(readers.count == 2)
    #expect(Set(readers).count == 1)

    // Nothing changed, so the door serves both rows.
    _ = frame(Root(theme: "one", counts: counts), in: renderer)
    #expect(counts["row1"] == 1)
    #expect(counts["row2"] == 1)

    let third = frame(Root(theme: "two", counts: counts), in: renderer)
    #expect(rows(third, containing: "row1:two") == 1)
    #expect(rows(third, containing: "row2:two") == 1)
    #expect(counts["row1"] == 2)
    #expect(counts["row2"] == 2)
  }

  @Test("a reader outside the subtree of the write is served")
  func readerOutsideTheWriteIsServed() {
    struct Root: View {
      let theme: String
      let counts: BodyCounts
      var body: some View {
        VStack(alignment: .leading, spacing: 0) {
          VStack(alignment: .leading, spacing: 0) {
            Boundary(content: ThemeReader(name: "inside", counts: counts))
          }
          .environment(\.doorTheme, theme)
          Boundary(content: ThemeReader(name: "outside", counts: counts))
        }
      }
    }
    let counts = BodyCounts()
    let renderer = makeRenderer()

    _ = frame(Root(theme: "one", counts: counts), in: renderer, first: true)
    let second = frame(Root(theme: "two", counts: counts), in: renderer)

    #expect(rows(second, containing: "inside:two") == 1)
    #expect(rows(second, containing: "outside:base") == 1)
    #expect(counts["inside"] == 2)
    #expect(counts["outside"] == 1)
  }

  @Test("a reader that left the tree is not evaluated by a later change")
  func departedReaderIsNotEvaluated() {
    struct Root: View {
      let theme: String
      let showsReader: Bool
      let counts: BodyCounts
      var body: some View {
        VStack(alignment: .leading, spacing: 0) {
          if showsReader {
            ThemeReader(name: "departed", counts: counts)
          }
          Plain(name: "stays", counts: counts)
        }
        .environment(\.doorTheme, theme)
      }
    }
    let counts = BodyCounts()
    let renderer = makeRenderer()

    let first = frame(
      Root(theme: "one", showsReader: true, counts: counts), in: renderer, first: true)
    #expect(rows(first, containing: "departed:one") == 1)
    let departed = Set(readerIdentities(of: DoorThemeKey.self, in: renderer))
    #expect(departed.count == 1)

    _ = frame(Root(theme: "one", showsReader: false, counts: counts), in: renderer)
    #expect(departed.isDisjoint(with: readerIdentities(of: DoorThemeKey.self, in: renderer)))

    let third = frame(Root(theme: "two", showsReader: false, counts: counts), in: renderer)
    #expect(rows(third, containing: "departed") == 0)
    #expect(counts["departed"] == 1)
  }
}
