import Testing

@testable import SwiftTUICore
@testable import SwiftTUIGraph
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

private enum RowThemeKey: EnvironmentKey {
  static let defaultValue = "base"
}

extension EnvironmentValues {
  fileprivate var rowTheme: String {
    get { self[RowThemeKey.self] }
    set { self[RowThemeKey.self] = newValue }
  }
}

private struct ThemeReader: View {
  @Environment(\.rowTheme) private var theme
  let name: String
  var body: some View { Text("\(name):\(theme)") }
}

private struct SameDebug: Hashable, Sendable, CustomDebugStringConvertible {
  let raw: Int
  var debugDescription: String { "same" }
  func hash(into hasher: inout Hasher) { hasher.combine(0) }
}

private final class ModelID: Hashable, Sendable {
  let raw: Int
  init(_ raw: Int) { self.raw = raw }
  static func == (lhs: ModelID, rhs: ModelID) -> Bool { lhs.raw == rhs.raw }
  func hash(into hasher: inout Hasher) { hasher.combine(raw) }
}

/// Honest equality: the row's value is its name.
private struct ThemedRow: View, Equatable {
  let name: String
  var body: some View { VStack { ThemeReader(name: name) } }
}

@MainActor
@Suite("ForEach row IDs with the same spelling")
struct ForEachIdentityCollisionTests {
  private func frame<V: View>(_ view: V, _ renderer: DefaultRenderer, first: Bool) -> [String] {
    let root = testIdentity("CollidingRows")
    return renderer.render(
      view, context: .init(identity: root, invalidatedIdentities: first ? [] : [root])
    ).rasterSurface.lines
  }

  @Test func eachRowReadsTheNewEnvironment() {
    struct Host<ID: Hashable & Sendable>: View {
      let theme: String
      let ids: [ID]
      let name: @MainActor (ID) -> String
      var body: some View {
        VStack {
          ForEach(ids, id: \.self) { id in ThemedRow(name: name(id)) }
        }.environment(\.rowTheme, theme)
      }
    }
    func run<ID: Hashable & Sendable>(
      _ ids: [ID], _ name: @escaping @MainActor (ID) -> String
    ) {
      let renderer = DefaultRenderer(layoutEngine: .init(cache: MeasurementCache()))
      for (index, theme) in ["one", "one", "two", "two", "three"].enumerated() {
        let values = index == 4 ? Array(ids.reversed()) : ids
        let lines = frame(Host(theme: theme, ids: values, name: name), renderer, first: index == 0)
        #expect(lines == values.map { "\(name($0)):\(theme)" })
      }
    }
    run([SameDebug(raw: 1), SameDebug(raw: 2)]) { "row\($0.raw)" }
    run([ModelID(1), ModelID(2)]) { "row\($0.raw)" }
    run([1, 2]) { "row\($0)" }
  }

  @Test func retainedNamesCannotCollideWhenDescriptionsConverge() {
    let one = SameDebug(raw: 1)
    let two = SameDebug(raw: 2)
    let three = SameDebug(raw: 3)
    // Two different groups had a second element. After the descriptions
    // change, those elements can belong to the same group.
    var names = ForEachPathNames(ids: [one, two, three], previous: [one: 1, two: 1])
    let components = [one, two, three].map { names.component(for: $0, occurrence: 0) }
    #expect(Set(components).count == 3)
    var reordered = ForEachPathNames(ids: [two, one, three], previous: names.aliases)
    let after = [two, one, three].map { reordered.component(for: $0, occurrence: 0) }
    #expect(Set(after) == Set(components))
    #expect(after.first == components.dropFirst().first)
  }

  @Test func pathDisambiguationDoesNotTurnDistinctValuesIntoDuplicates() {
    let one = SameDebug(raw: 1)
    let two = SameDebug(raw: 2)
    let root = testIdentity("CollidingRows")
    let artifacts = adoptedForEachIdentityArtifacts(ids: [one, two, one, two], identityRoot: root)
    #expect(artifacts.entityIdentities.map(\.occurrence) == [0, 0, 1, 1])
    #expect(Set(artifacts.elementIdentities).count == 4)
    #expect(Set(artifacts.elementIdentities.map(\.strippingEntityOccurrences)).count == 2)
    #expect(artifacts.elementIdentities.first == root.explicitID(one))
  }
}
