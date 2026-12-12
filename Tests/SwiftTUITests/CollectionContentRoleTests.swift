import Testing

@testable import SwiftTUICore
@testable import SwiftTUIViews

/// What the type of a view says about it as the content of a collection: a
/// row, or a structure that can hold a source of rows.
@MainActor
struct CollectionContentRoleTests {
  private let rows = ForEach(0..<3) { Text("\($0)") }
  private let source = CollectionContentRole(
    isStructure: true, hasRowSource: true, mayBeSection: false)
  private let structure = CollectionContentRole(
    isStructure: true, hasRowSource: false, mayBeSection: false)

  private func role<V: View>(of _: V) -> CollectionContentRole {
    collectionContentRole(of: V.self)
  }

  @ViewBuilder private func conditional(_ condition: Bool) -> some View {
    if condition { rows } else { Text("no") }
  }

  @Test("a container is a row, whatever it holds")
  func containersAreRows() {
    #expect(role(of: Text("a")) == .row)
    #expect(role(of: HStack { rows }) == .row)
    #expect(role(of: List { rows }) == .row)
    #expect(role(of: RowView()) == .row)
  }

  @Test("the views that arrange others are structure")
  func arrangingViewsAreStructure() {
    #expect(role(of: rows) == source)
    #expect(role(of: Group { rows }) == source)
    #expect(role(of: conditional(false)) == source)
    #expect(role(of: RowsView()) == source)
    #expect(role(of: TupleView((Text("a"), rows))) == source)
    #expect(role(of: TupleView((Text("a"), Text("b")))) == structure)
    #expect(role(of: EmptyView()) == structure)
    #expect(
      role(
        of: OutlineGroup([1], id: \.self, children: \.noChildren) { Text("\($0)") }
      ).hasRowSource
    )
  }

  @Test("a section, and a view that hides its type, can be a section")
  func sectionsAreNamed() {
    #expect(role(of: Section("s") { rows }).mayBeSection)
    #expect(!role(of: Section("s") { rows }).hasRowSource)
    #expect(role(of: ForEach(0..<2) { _ in Section("s") { Text("a") } }).mayBeSection)
    // A hidden type is the case under test.
    #expect(role(of: AnyView(rows)).mayBeSection)
    #expect(!role(of: TupleView((rows, AnyView(rows)))).realizesRowsOnDemand)
  }

  @Test("a modifier that leaves its content in place keeps the content's role")
  func passingModifiersKeepTheRole() {
    #expect(role(of: rows.foregroundStyle(Color.red)) == source)
    #expect(role(of: rows.padding()) == source)
    #expect(role(of: rows.disabled(true)) == source)
    #expect(role(of: rows.environment(\.isEnabled, false)) == source)
    #expect(role(of: rows.onAppear {}) == source)
    #expect(role(of: rows.onDisappear {}) == source)
    #expect(role(of: rows.task {}) == source)
    #expect(role(of: rows.animation(.default, value: 1)) == source)
    #expect(role(of: rows.modifier(AppearingRows())) == source)
  }

  @Test("a modifier that makes one view of its content ends the structure")
  func wrappingModifiersEndTheStructure() {
    #expect(role(of: rows.modifier(StackingRows())) == .row)
    // In the body of a modifier, the content is one view.
    #expect(!role(of: rows.modifier(PaddingRows())).hasRowSource)
    #expect(!role(of: rows.id("rows")).hasRowSource)
    #expect(!role(of: rows.transition(.opacity)).hasRowSource)
    #expect(role(of: HStack { rows }.padding()) == .row)
  }

  // The body of a modifier has one type for each content.
  @Test("the role of a modifier's content does not depend on the order of the questions")
  func modifierRolesDoNotLeak() {
    #expect(role(of: Text("a").modifier(AppearingRows())) == .row)
    #expect(role(of: rows.modifier(AppearingRows())) == source)
    #expect(role(of: AnyView(Text("a")).modifier(AppearingRows())).mayBeSection)
    #expect(collectionContentRole(of: AppearingRows.Body.self) == source)
    #expect(role(of: AnyView(Text("b")).modifier(AppearingRows())).mayBeSection)
    #expect(role(of: Text("a").modifier(AppearingRows())) == .row)
  }

  @Test("a view whose body holds its own type ends the walk")
  func recursiveViewEnds() {
    #expect(role(of: CountdownRows(depth: 2)).isStructure)
  }
}

private struct RowView: View {
  var body: some View { HStack { Text("a") } }
}

private struct RowsView: View {
  var body: some View {
    Text("head")
    ForEach(0..<3) { Text("\($0)") }
  }
}

private struct CountdownRows: View {
  let depth: Int
  var body: some View {
    Text("\(depth)")
    // A view cannot name its own type in its opaque body without erasure.
    if depth > 0 { AnyView(CountdownRows(depth: depth - 1)) }
  }
}

private struct PaddingRows: ViewModifier {
  func body(content: Content) -> some View { content.padding(.leading, 1) }
}

private struct AppearingRows: ViewModifier {
  func body(content: Content) -> some View { content.onAppear {} }
}

private struct StackingRows: ViewModifier {
  func body(content: Content) -> some View { VStack { content } }
}

extension Int {
  fileprivate var noChildren: [Int]? { nil }
}
