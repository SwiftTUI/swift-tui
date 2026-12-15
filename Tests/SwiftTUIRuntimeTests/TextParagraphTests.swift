import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

@MainActor
struct TextParagraphTests {
  @Test func authoredParagraphsAffectReadingSemanticsWithoutAddingRows() throws {
    let result = DefaultRenderer().render(
      VStack(alignment: .leading, spacing: 0) {
        Text("First paragraph").paragraph().accessibilityHidden(true)
        Text("Second paragraph").paragraph()
        Text("Ordinary\ntext")
      },
      context: .init(identity: testIdentity("Paragraphs")),
      proposal: .unspecified
    )
    #expect(
      result.rasterSurface.lines == ["First paragraph", "Second paragraph", "Ordinary", "text"])
    let nodes = result.semanticSnapshot.accessibilityNodes
    #expect(!nodes.contains { $0.label == "First paragraph" })
    let paragraph = try #require(nodes.first { $0.label == "Second paragraph" })
    #expect(paragraph.properties?.textKind == .paragraph)
    #expect(paragraph.rect.origin.y == 1)
    let ordinary = try #require(nodes.first { $0.label == "Ordinary\ntext" })
    #expect(ordinary.properties?.textKind == .plain)
    #expect(ordinary.rect.origin.y == 2)
  }
}
