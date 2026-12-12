import Testing

@_spi(Testing) @testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// Layout compares the rows of a collection that realizes them on demand by
/// their IDs only, so a view above the collection that changes must not let
/// layout serve the old rows.
@MainActor
@Suite(.serialized)
struct IndexedContentReuseTests {
  enum Shape: CaseIterable, Sendable {
    case list
    case sections
    case table
    case lazyStack
  }

  // An exact identity leaves the path of the views around the collection. Only
  // the structure of the tree tells that the collection is inside them.
  @Test(
    "new content of a row reaches a collection with an exact identity", arguments: Shape.allCases)
  func rowContentReachesACollectionWithAnExactIdentity(shape: Shape) throws {
    let harness = try SetDLiveHarness(
      "ExactIdentity\(shape)", size: CellSize(width: 30, height: 14)
    ) {
      Relabelled(shape: shape)
    }
    defer { harness.shutdown() }
    #expect(harness.frame.contains("r000 current"), "\(harness.frame)")
    for current in 1...2 {
      try harness.clickText("next")
      #expect(harness.frame.contains("r00\(current) current"), "\(harness.frame)")
      #expect(!harness.frame.contains("r00\(current - 1) current"), "\(harness.frame)")
    }
  }
}

private struct Relabelled: View {
  let shape: IndexedContentReuseTests.Shape
  @State private var current = 0

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Button("next") { current += 1 }
      VStack(alignment: .leading, spacing: 0) {
        collection.id(testIdentity("Elsewhere", "\(shape)"))
      }
      .frame(width: 28, height: 10, alignment: .topLeading)
    }
  }

  @ViewBuilder
  private var collection: some View {
    switch shape {
    case .list:
      List { ForEach(0..<3, id: \.self) { Text(label($0)) } }
    case .sections:
      List {
        Section("head") { ForEach(0..<3, id: \.self) { Text(label($0)) } }
      }
    case .table:
      Table(0..<3, id: \.self, columns: [TableColumn("Name", width: 16)]) { Text(label($0)) }
    case .lazyStack:
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0) {
          ForEach(0..<3, id: \.self) { Text(label($0)) }
        }
      }
    }
  }

  private func label(_ row: Int) -> String {
    setDPadded(row, "r") + (row == current ? " current" : "")
  }
}
