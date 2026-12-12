import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// How many views a type declares to the container it is written in. A
/// collection realizes its rows on demand when the content of each element
/// declares a fixed number of views.
@MainActor
@Suite
struct DeclaredViewCountTests {
  private func count<V: View>(@ViewBuilder of content: () -> V) -> DeclaredViewCount {
    declaredViewCount(of: V.self)
  }

  @Test("a leaf, a control and a container are one view")
  func oneView() {
    #expect(count { Text("a") } == .fixed(1))
    #expect(count { Button("a") {} } == .fixed(1))
    #expect(count { Toggle("a", isOn: .constant(true)) } == .fixed(1))
    #expect(count { Label("a") { Text("*") } } == .fixed(1))
    #expect(count { Divider() } == .fixed(1))
    #expect(
      count {
        VStack {
          Text("a")
          Text("b")
        }
      } == .fixed(1))
    #expect(count { VStack { if Bool.random() { Text("a") } } } == .fixed(1))
    #expect(count { List(0..<3, id: \.self) { Text("\($0)") } } == .fixed(1))
    #expect(count { TableRow { Text("a") } } == .fixed(1))
  }

  @Test("a custom view declares what its body declares")
  func customViews() {
    #expect(count { RealizationCounterRow(index: 0) } == .fixed(1))
    #expect(count { TwoViews() } == .fixed(2))
    #expect(count { VaryingViews(shows: true) } == .varies)
  }

  @Test("structure adds up its children")
  func structure() {
    #expect(count {} == .fixed(0))
    #expect(
      count {
        Text("a")
        Text("b")
        TwoViews()
      } == .fixed(4))
    #expect(
      count {
        Group {
          Text("a")
          Text("b")
        }
      } == .fixed(2))
  }

  @Test("a condition declares a fixed number only when both branches agree")
  func conditions() {
    #expect(count { if Bool.random() { Text("a") } } == .varies)
    #expect(count { if Bool.random() { Text("a") } else { Divider() } } == .fixed(1))
    #expect(
      count {
        if Bool.random() {
          Text("a")
        } else {
          TwoViews()
        }
      } == .varies)
  }

  @Test("a modifier keeps the count of one view")
  func modifiers() {
    #expect(count { Text("a").padding() } == .fixed(1))
    #expect(count { Text("a").foregroundStyle(.red).tag(1).onAppear {} } == .fixed(1))
    #expect(count { Text("a").id(1) } == .fixed(1))
    #expect(count { Text("a").modifier(Boxed()) } == .fixed(1))
    #expect(count { Text("a").modifier(Doubled()) } == .fixed(2))
    #expect(count { TwoViews().padding() } == .fixed(2))
    #expect(count { TwoViews().foregroundStyle(.red).disabled(true) } == .fixed(2))
    #expect(count { TwoViews().onAppear {}.id(1) } == .varies)
    #expect(count { Text("a").animation(.default) { $0.opacity(0.5) } } == .fixed(1))
  }

  // The collection trusts the type, so the resolve has to agree with it.
  @Test("content resolves to as many views as its type declares")
  func resolveAgreesWithTheType() {
    func check<V: View>(@ViewBuilder _ content: @escaping () -> V) {
      let source = ForEach(0..<1) { _ in content() }
        .indexedChildSource(in: .init(identity: testIdentity("DeclaredViewCount")))
      let resolved = source?.childElements(at: 0).count
      #expect(
        declaredViewCount(of: V.self) == resolved.map(DeclaredViewCount.fixed), "\(V.self)")
    }
    check { Text("a") }
    check { EmptyView() }
    check { TwoViews() }
    check {
      TwoViews()
      Group {
        Text("c")
        TwoViews()
      }
    }
    check { if true { Text("a") } else { Divider() } }
    check { TwoViews().padding() }
    check { TwoViews().frame(width: 4) }
    check { TwoViews().foregroundStyle(.red).disabled(true) }
    check { TwoViews().onAppear {} }
    check { TwoViews().task {} }
    check { TwoViews().animation(.default, value: 1) }
    check { TwoViews().equatable() }
    check { Text("a").modifier(Boxed()) }
    check { Text("a").modifier(Doubled()) }
  }

  @Test("the number of views in an AnyView, a ForEach or a Section is not in its type")
  func varyingTypes() {
    #expect(count { AnyView(Text("a")) } == .varies)
    #expect(count { ForEach(0..<3) { Text("\($0)") } } == .varies)
    #expect(count { Section("a") { Text("b") } } == .varies)
  }
}

private struct TwoViews: View, Equatable {
  var body: some View {
    Text("a")
    Text("b")
  }
}

private struct VaryingViews: View {
  let shows: Bool
  var body: some View {
    Text("a")
    if shows { Text("b") }
  }
}

private struct Boxed: ViewModifier {
  func body(content: Content) -> some View {
    HStack { content }
  }
}

private struct Doubled: ViewModifier {
  func body(content: Content) -> some View {
    content
    Text("after")
  }
}
