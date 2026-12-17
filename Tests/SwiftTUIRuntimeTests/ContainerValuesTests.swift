@_spi(Testing) import SwiftTUITestSupport
import SwiftTUIViews
import Testing

@_spi(Testing) @testable import SwiftTUICore
@testable import SwiftTUIRuntime

@MainActor
@Suite("Typed container values", .serialized, FailOnSoundnessViolationGrowth())
struct ContainerValuesTests {
  @Test func keysDistinguishDefaultsExplicitNilAndCopies() {
    var values = ContainerValues()
    #expect(values[OptionalColumnKey.self] == 17)
    values[OptionalColumnKey.self] = nil
    values.testColumn.leading = 4
    var copy = values
    copy.testColumn.leading = 3
    #expect(values[OptionalColumnKey.self] == nil)
    #expect(values[ColumnKey.self].leading == 4)
    #expect(copy.testColumn.leading == 3)
    #expect(values[OtherColumnKey.self].leading == 0)
  }

  @Test func innermostWriteWinsAndNestedFieldsComposeThroughModifiers() async {
    // SwiftUI's Group(subviews:) reports the closest write on the child
    // even when padding separates the two writes to the same field.
    let result = await DefaultRenderer().renderAsync(
      ColumnLayout {
        Text("A")
          .containerValue(\.testColumn.leading, 2)
          .padding(0)
          .containerValue(\.testColumn, TestContainerColumn(leading: 9, gap: 3))
        Text("B")
          .containerValue(\.testColumn.leading, 4)
          .containerValue(\.testColumn.leading, 8)
        Text("C").containerValue(\.testColumn.leading, 1)
          .overlay { Text("X").containerValue(\.testColumn.leading, 9) }
        Text("D")
      },
      context: .init(identity: testIdentity("ContainerValues")),
      proposal: .init(width: 20, height: 4))
    #expect(result.diagnostics.work.customLayoutFallbackCount == 0)
    #expect(result.measuredTree.measuredSize.width == 6)
    #expect(result.placedTree.children.map(\.bounds.origin.x) == [5, 4, 1, 0])
  }

  @Test func groupsDistributeAndRealContainersStopValuesEvenWithOneChild() {
    let result = DefaultRenderer().render(
      ColumnLayout {
        Group {
          Text("A").containerValue(\.testColumn.leading, 1)
          Text("B")
        }.containerValue(\.testColumn.leading, 2)
        ForEach(3..<5) { index in
          Text("C").containerValue(\.testColumn.leading, index)
        }
        VStack { Text("D").containerValue(\.testColumn.leading, 7) }
        ColumnLayout { Text("E").containerValue(\.testColumn.leading, 8) }
          .containerValue(\.testColumn.leading, 5)
        Text("F")
      })
    #expect(result.placedTree.children.map(\.bounds.origin.x) == [1, 2, 3, 4, 0, 5, 0])
  }

  @Test func aChildCanChangeItsValueBehindARetainedWrapper() throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("ContainerValuesChange"), size: .init(width: 40, height: 5)
    ) {
      ColumnLayout {
        IndentingButton().padding(0)
      }
    }
    defer { harness.shutdown() }
    let start = try #require(harness.point(forText: "Indent"))
    try harness.clickText("Indent")
    let moved = try #require(harness.point(forText: "Indent"))
    #expect(moved.x - start.x == 6)
    try harness.clickText("Indent")
    #expect(harness.point(forText: "Indent") == start)
  }
}

struct TestContainerColumn: Sendable {
  var leading = 0
  var gap = 0
  var offset: Int { leading + gap }
}

private enum ColumnKey: ContainerValueKey { static let defaultValue = TestContainerColumn() }
private enum OtherColumnKey: ContainerValueKey { static let defaultValue = TestContainerColumn() }
private enum OptionalColumnKey: ContainerValueKey { static let defaultValue: Int? = 17 }

extension ContainerValues {
  var testColumn: TestContainerColumn {
    get { self[ColumnKey.self] }
    set { self[ColumnKey.self] = newValue }
  }
}

private struct IndentingButton: View {
  @State private var indented = false

  var body: some View {
    Button("Indent") { indented.toggle() }
      .containerValue(\.testColumn.leading, indented ? 6 : 0)
  }
}

private struct ColumnLayout: Layout {
  var measurementReuseSignature: String? { "column-size" }
  var placementReuseSignature: String? { "column-placement" }

  func sizeThatFits(
    proposal _: ProposedViewSize, subviews: LayoutSubviews, cache _: inout Void
  ) -> LayoutSize {
    let width =
      subviews.map { child in
        child.containerValues.testColumn.offset + child.sizeThatFits(.unspecified).width
      }.max() ?? 0
    return .init(width: width, height: subviews.count)
  }

  func placeSubviews(
    in bounds: LayoutRect, proposal _: ProposedViewSize, subviews: LayoutSubviews,
    cache _: inout Void
  ) {
    for (row, child) in subviews.enumerated() {
      child.place(
        at: .init(
          x: bounds.origin.x + child.containerValues.testColumn.offset, y: bounds.origin.y + row),
        proposal: .unspecified)
    }
  }
}
