@_spi(Testing) import SwiftTUITestSupport
import Testing

@_spi(Testing) @testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

private struct InsetGeometryEditorStyle: TextEditorStyle, Equatable {
  func makeBody(configuration: TextEditorStyleConfiguration) -> some View {
    configuration.editorContent.padding(.init(horizontal: 2, vertical: 1))
  }
}

@MainActor
@Suite
struct TextEditorGeometryTests {
  @Test("Protected projections speak once through the named input without a secure value")
  func accessibleProjection() throws {
    let renderer = DefaultRenderer()
    let snapshot = renderer.render(
      VStack {
        TextEditor(text: .constant("private-note")).accessibilityLabel("Memo")
        TextField("Name", text: .constant("field-token")).accessibilityLabel("Name")
        SecureField("Password", text: .constant("red-flag")).accessibilityLabel("Password")
      },
      context: .init(identity: testIdentity("ProtectedContents")),
      proposal: .init(width: 45, height: 12))
    let nodes = snapshot.semanticSnapshot.accessibilityNodes
    let editor = try #require(nodes.first { $0.role == .textEditor })
    let field = try #require(nodes.first { $0.role == .textField })
    let secure = try #require(nodes.first { $0.role == .secureField })
    #expect(editor.label == "Memo")
    #expect(editor.control?.value == .text("private-note"))
    #expect(field.label == "Name")
    #expect(field.control?.value == .text("field-token"))
    #expect(secure.label == "Password")
    #expect(secure.control?.value == nil)
    #expect(secure.textInput == nil)
    for label in nodes.compactMap(\.label) {
      #expect(!label.contains("private-note"))
      #expect(!label.contains("field-token"))
      #expect(!label.contains("red-flag"))
      #expect(!label.contains("••••"))
    }
  }

  @Test("The committed viewport excludes custom padding and a reserved scroll track")
  func actualViewport() throws {
    let owner = testIdentity("ViewportEditor")
    let text = (0..<12).map { "row\($0)" }.joined(separator: "\n")
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("InsetGeometry"), size: .init(width: 14, height: 6)
    ) {
      TextEditor(text: .constant(text)).id(owner)
        .textEditorStyle(InsetGeometryEditorStyle())
        .frame(width: 14, height: 6, alignment: .topLeading)
    }
    defer { harness.shutdown() }
    try harness.focus(owner)
    let frame = harness.runLoop.presentedSemanticSnapshot
    let viewport = try #require(frame.textInputViewports[owner])
    #expect(
      viewport.viewportRect == .init(origin: .init(x: 2, y: 1), size: .init(width: 9, height: 4)))
    #expect(viewport.clippedViewportRect == viewport.viewportRect)
    #expect(viewport.contentBounds.size == .init(width: 9, height: 12))
    #expect(viewport.visibleContent.origin == .init(x: 0, y: 8))
    let route = try #require(frame.scrollRoutes.first { $0.identity == viewport.scrollIdentity })
    #expect(route.viewportRect == viewport.viewportRect)
    let node = try #require(frame.accessibilityNodes.first { $0.identity == owner })
    #expect(node.textInput?.insertionOffset == text.utf16.count)
    #expect(node.textInput?.caretBounds?.origin == .init(x: 7, y: 4))
    #expect(node.textInput?.visibleRange == 40..<text.utf16.count)
  }

  @Test("Wheel browsing preserves the head through redraws and movement restores it")
  func wheelAndReveal() throws {
    let owner = testIdentity("WheelEditor")
    let text = (0..<12).map { "row\($0)" }.joined(separator: "\n")
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("WheelGeometry"), size: .init(width: 12, height: 4)
    ) {
      TextEditor(text: .constant(text)).id(owner).textEditorStyle(.plain)
    }
    defer { harness.shutdown() }
    try harness.focus(owner)
    func viewport() throws -> TextInputViewport {
      try #require(harness.runLoop.presentedSemanticSnapshot.textInputViewports[owner])
    }
    func metadata() throws -> AccessibilityTextInput {
      let nodes = harness.runLoop.presentedSemanticSnapshot.accessibilityNodes
      return try #require(nodes.first { $0.identity == owner }?.textInput)
    }
    let first = try viewport()
    try #require(first.visibleContent.origin.y == 8)
    try harness.scrollPointer(at: .init(x: 2, y: 2), deltaY: -3)
    let browsed = try viewport()
    #expect(browsed.visibleContent.origin.y == 5)
    let hidden = try metadata()
    #expect(hidden.insertionOffset == text.utf16.count)
    #expect(hidden.caretBounds == nil)
    for _ in 0..<3 {
      try harness.renderAfterExternalMutation()
      let current = try viewport()
      #expect(current == browsed)
    }
    try harness.pressKey(.init(.arrowLeft))
    let revealed = try viewport()
    #expect(revealed == first)
    let moved = try metadata()
    #expect(moved.insertionOffset == text.utf16.count - 1)
    #expect(moved.caretBounds?.origin == .init(x: 4, y: 3))
  }

  @Test("One-cell and unplaced editors preserve the whole source grapheme")
  func oneCell() throws {
    let owner = testIdentity("NarrowEditor")
    var width = 1
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("NarrowGeometry"), size: .init(width: 6, height: 2)
    ) {
      TextEditor(text: .constant("👩‍🚀")).id(owner).textEditorStyle(.plain)
        .frame(width: width, height: 1, alignment: .topLeading)
    }
    defer { harness.shutdown() }
    try harness.focus(owner)
    #expect(harness.frame.contains("…"))
    width = 0
    try harness.renderAfterExternalMutation()
    #expect(!harness.frame.contains("…"))
    width = 4
    try harness.renderAfterExternalMutation()
    let node = try #require(
      harness.runLoop.presentedSemanticSnapshot.accessibilityNodes.first {
        $0.identity == owner
      })
    #expect(node.textInput?.insertionOffset == "👩‍🚀".utf16.count)
    #expect(harness.frame.contains("👩‍🚀"))
  }
}

// MARK: - Public selection and wrapping options

@MainActor
private final class GeometryEditorValue {
  var text = "abcdef"
  var selection: TextEditorSelection? = .caret(at: 0)
  var textBinding: Binding<String> {
    Binding(get: { self.text }, set: { self.text = $0 })
  }
  var selectionBinding: Binding<TextEditorSelection?> {
    Binding(get: { self.selection }, set: { self.selection = $0 })
  }
}

extension TextEditorGeometryTests {
  @Test("An ancestor clip limits the visible projection without changing the wrap width")
  func clippedStyle() throws {
    let owner = testIdentity("ClippedEditor")
    let value = GeometryEditorValue()
    value.text = "0123456789"
    value.selection = .init(anchor: 0, head: 8)
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("ClippedGeometry"), size: .init(width: 8, height: 4)
    ) {
      TextEditor(text: value.textBinding, selection: value.selectionBinding).id(owner)
        .textEditorStyle(InsetGeometryEditorStyle())
        .frame(width: 14, height: 6, alignment: .topLeading)
        .frame(width: 8, height: 4, alignment: .topLeading).clipped()
    }
    defer { harness.shutdown() }
    try harness.focus(owner)
    let frame = harness.runLoop.presentedSemanticSnapshot
    let viewport = try #require(frame.textInputViewports[owner])
    #expect(viewport.viewportRect.size == .init(width: 10, height: 1))
    #expect(viewport.clippedViewportRect.size == .init(width: 6, height: 1))
    #expect(viewport.contentBounds.size.height == 1)
    let node = try #require(frame.accessibilityNodes.first { $0.identity == owner })
    let input = try #require(node.textInput)
    #expect(input.selection == 0..<8)
    #expect(input.visibleRange == 0..<6)
    #expect(input.caretBounds == nil)
    #expect(
      input.selectionRects == [
        .init(origin: .init(x: 2, y: 1), size: .init(width: 6, height: 1))
      ])
    #expect(harness.frame.contains("012345"))
    #expect(!harness.frame.contains("6789"))
  }

  @Test("Shift-End selects every original cell and resizing preserves the source range")
  func directedSelectionOnResize() throws {
    let value = GeometryEditorValue()
    let harness = try RunLoopTestHarness(size: .init(width: 4, height: 3)) {
      TextEditor(text: value.textBinding, selection: value.selectionBinding)
        .textEditingKeymap(.desktop)
        .textEditorOptions(.init(wrapping: .grapheme))
        .textEditorStyle(.plain)
    }
    defer { harness.shutdown() }
    try harness.press(.init(.end, modifiers: .shift))
    #expect(value.selection?.range == 0..<4)
    #expect(value.selection?.headAffinity == .upstream)
    let first = try #require(harness.frame.cells.first)
    #expect(
      first.filter { $0.style?.emphasis.contains(.reverse) == true }.map(\.character)
        == Array("abcd"))
    try harness.resize(to: .init(width: 3, height: 3))
    #expect(value.selection?.range == 0..<4)
    let selected = harness.frame.cells.flatMap { $0 }.filter {
      $0.style?.emphasis.contains(.reverse) == true
    }
    #expect(selected.map(\.character) == Array("abcd"))
    try harness.press(.init(.character("!")))
    #expect(value.text == "!ef")
    #expect(value.selection?.range == 1..<1)
  }

  @Test(
    "Both sides of a soft boundary insert at the same logical index",
    arguments: [TextEditorAffinity.upstream, .downstream])
  func insertAtSharedOffset(_ affinity: TextEditorAffinity) throws {
    let value = GeometryEditorValue()
    value.selection = .caret(at: 4, affinity: affinity)
    let harness = try RunLoopTestHarness(size: .init(width: 4, height: 3)) {
      TextEditor(text: value.textBinding, selection: value.selectionBinding)
        .textEditorOptions(.init(showsWrapMarkers: false)).textEditorStyle(.plain)
    }
    defer { harness.shutdown() }
    try harness.press(.init(.character("!")))
    #expect(value.text == "abcd!ef")
    #expect(value.selection?.range == 5..<5)
  }

  @Test("Unwrapped scrolling and pointer placement use the same horizontal offset")
  func horizontalPointer() throws {
    let owner = testIdentity("HorizontalEditor")
    let value = GeometryEditorValue()
    value.text = "0123456789ABCDE"
    value.selection = .caret(at: value.text.count)
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("HorizontalGeometry"), size: .init(width: 7, height: 3)
    ) {
      TextEditor(text: value.textBinding, selection: value.selectionBinding).id(owner)
        .textEditorOptions(.init(wrapping: .none)).textEditorStyle(.plain)
    }
    defer { harness.shutdown() }
    try harness.focus(owner)
    let frame = harness.runLoop.presentedSemanticSnapshot
    let viewport = try #require(frame.textInputViewports[owner])
    try #require(viewport.visibleContent.origin.x > 0)
    #expect(viewport.contentBounds.size.height == 1)
    #expect(viewport.visibleContent.maxX == value.text.count + 1)
    let point = Point(
      x: Double(viewport.viewportRect.origin.x + 1), y: Double(viewport.viewportRect.origin.y))
    try harness.click(point)
    #expect(value.selection?.head == viewport.visibleContent.origin.x + 1)
  }
}
