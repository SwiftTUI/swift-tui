import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

@MainActor
struct IndexedDuplicateEntityTests {
  @Test(arguments: [false, true])
  func duplicatesOutsideViewport(duplicate: Bool) {
    let ids = (0..<200).map(String.init) + [duplicate ? "0" : "200"]
    func check(_ view: some View) {
      let snapshot = DefaultRenderer().render(view, proposal: .init(width: 20, height: 3))
      let issues = snapshot.diagnostics.runtime.issues.filter {
        $0.typedCode == .Identity.duplicateEntity
      }
      #expect(issues.count == (duplicate ? 1 : 0))
    }

    check(List(ids, id: \.self) { Text($0) })
    check(Table(ids, id: \.self, columns: [TableColumn("Row")]) { Text($0) })
    check(ScrollView { LazyVStack { ForEach(ids, id: \.self) { Text($0) } } })
    check(ScrollView(.horizontal) { LazyHStack { ForEach(ids, id: \.self) { Text($0) } } })
  }
}
