import SwiftTUITestSupport
import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@_spi(StyleFixtures) @testable import SwiftTUIViews

@MainActor
struct BoundControlStyleTests {
  @Test("style binding projections retain the source token and stored transaction")
  func projectedBindingMetadata() {
    let value = BoundStyleValue(false)
    var transaction = Transaction()
    transaction.disablesAnimations = true
    let binding = value.binding.transaction(transaction).withBindingSource("original")
    let capture = BoundStyleCapture()
    _ = render(Toggle("Switch", isOn: binding).toggleStyle(CapturingToggleStyle(capture: capture)))
    _ = render(
      DisclosureGroup("Details", isExpanded: binding) { Text("Child") }
        .disclosureGroupStyle(CapturingDisclosureStyle(capture: capture)))
    #expect(capture.toggle?.$isOn.transaction.disablesAnimations == true)
    #expect(capture.disclosure?.$isExpanded.transaction.disablesAnimations == true)
    #expect(capture.toggle?.$isOn.bindingSourceID == binding.bindingSourceID)
    #expect(capture.disclosure?.$isExpanded.bindingSourceID == binding.bindingSourceID)
  }

  @Test(
    "toggle styles keep primitive-owned pointer and keyboard activation", arguments: [0, 1, 2, 3])
  func toggleActivation(_ index: Int) throws {
    let value = BoundStyleValue(false)
    let styles: [AnyToggleStyle] = [.automatic, .checkbox, .button, .init(ConsumerToggleStyle())]
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("Root"), size: .init(width: 28, height: 5)
    ) {
      Toggle("Switch", isOn: value.binding).toggleStyle(styles[index])
    }
    defer { harness.shutdown() }
    _ = try harness.clickText("Switch")
    #expect(value.value && value.writes == 1)
    _ = try harness.pressKey(KeyPress(.space))
    #expect(!value.value && value.writes == 2)
  }

  @Test(
    "disclosure styles keep expansion and children under primitive ownership", arguments: [0, 1, 2])
  func disclosureActivation(_ index: Int) throws {
    let value = BoundStyleValue(false)
    let styles: [AnyDisclosureGroupStyle] = [
      .automatic, .compact, .init(ConsumerDisclosureGroupStyle()),
    ]
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("Root"), size: .init(width: 28, height: 7)
    ) {
      DisclosureGroup("Details", isExpanded: value.binding) { Text("Secret child") }
        .disclosureGroupStyle(styles[index])
    }
    defer { harness.shutdown() }
    let opened = try harness.clickText("Details")
    #expect(opened.contains("Secret child"))
    #expect(value.value && value.writes == 1)
    let closed = try harness.pressKey(KeyPress(.space))
    #expect(!closed.contains("Secret child"))
    #expect(!value.value && value.writes == 2)
  }

  @Test(
    "custom styles receive write-through bindings guarded by enablement", arguments: [false, true])
  func bindingOwnership(_ enabled: Bool) {
    let value = BoundStyleValue(false)
    let capture = BoundStyleCapture()
    _ = render(
      Toggle("Switch", isOn: value.binding)
        .toggleStyle(CapturingToggleStyle(capture: capture)).disabled(!enabled))
    capture.toggle?.isOn = true
    #expect(value.value == enabled)
    #expect(value.writes == (enabled ? 1 : 0))
    _ = render(
      DisclosureGroup("Details", isExpanded: value.binding) { Text("Secret child") }
        .disclosureGroupStyle(CapturingDisclosureStyle(capture: capture)).disabled(!enabled))
    capture.disclosure?.isExpanded = false
    #expect(value.value == false)
    #expect(value.writes == (enabled ? 2 : 0))
  }

  @Test("a custom disclosure cannot display collapsed authored content")
  func collapsedSlotIsProtected() {
    let frame = render(
      DisclosureGroup("Details", isExpanded: .constant(false)) { Text("Secret child") }
        .disclosureGroupStyle(UnconditionalDisclosureContentStyle()))
    #expect(!frame.rasterSurface.lines.joined().contains("Secret child"))
  }

  @Test("default and public consumer styles have equal raster output", arguments: [false, true])
  func consumerParity(_ enabled: Bool) {
    for isOn in [false, true] {
      let control = Toggle("Switch", isOn: .constant(isOn)).disabled(!enabled)
      same(control, control.toggleStyle(ConsumerToggleStyle()))
      let group = DisclosureGroup("Details", isExpanded: .constant(isOn)) { Text("Child") }
        .disabled(!enabled)
      same(group, group.disclosureGroupStyle(ConsumerDisclosureGroupStyle()))
    }
    let editor = TextEditor(text: .constant("First\nSecond")).disabled(!enabled)
    same(editor, editor.textEditorStyle(ConsumerTextEditorStyle()))
    same(editor, editor.textEditorStyle(.roundedBorder))
    let progress = ProgressView(value: 0.5, barWidth: 8)
    same(progress, progress.progressViewStyle(ConsumerProgressViewStyle()))
    let indeterminate = ProgressView("Working", barWidth: 8)
    same(indeterminate, indeterminate.progressViewStyle(ConsumerProgressViewStyle()))
  }

  @Test("text editor navigation follows its styled viewport", arguments: [0, 1, 2, 3])
  func editorWrap(_ index: Int) throws {
    let value = BoundStyleValue("ABCDEFGHIJKL")
    let styles: [AnyTextEditorStyle] = [
      .automatic, .plain, .roundedBorder, .init(PaddedConsumerEditorStyle()),
    ]
    let widths = [7, 5, 7, 9]
    let editorID = testIdentity("Editor")
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("Root"), size: .init(width: 12, height: 7)
    ) {
      TextEditor(text: value.binding).textEditorStyle(styles[index]).id(editorID)
        .frame(width: widths[index], height: 5, alignment: .topLeading)
    }
    defer { harness.shutdown() }
    _ = try harness.focus(editorID)
    _ = try harness.pressKey(KeyPress(.arrowUp))
    _ = try harness.pressKey(KeyPress(.character("!")))
    #expect(value.value == "ABCDEFGHI!JKL")
    #expect(value.writes == 1)
  }

  @Test("circular progress inherits spinner style and suppresses tasks under reduced motion")
  func circularSpinnerPolicy() {
    let tasks = TaskRegistry()
    var environment = EnvironmentValues()
    environment.accessibilityPreferences.reduceMotion = false
    let context = ResolveContext(
      identity: testIdentity("Root"), environmentValues: environment,
      draftTaskRegistry: tasks, applyEnvironmentValues: true)
    let normal = DefaultRenderer().render(
      ProgressView("Working").progressViewStyle(.circular).spinnerStyle(.lineCompass),
      context: context, proposal: .init(width: 24, height: 8))
    #expect(normal.rasterSurface.lines.joined().contains("Working"))
    // The composed Spinner reads the nearest spinner style: the compass
    // treatment's first frame, not the automatic spinner's.
    #expect(normal.rasterSurface.lines.joined().contains("│"))
    #expect(!tasks.snapshot().isEmpty)
    let reducedTasks = TaskRegistry()
    environment.accessibilityPreferences.reduceMotion = true
    let reduced = DefaultRenderer().render(
      ProgressView("Working").progressViewStyle(.circular),
      context: .init(
        identity: testIdentity("Root"), environmentValues: environment,
        draftTaskRegistry: reducedTasks, applyEnvironmentValues: true),
      proposal: .init(width: 24, height: 8))
    #expect(reduced.rasterSurface.lines.joined().contains("Working"))
    #expect(reducedTasks.snapshot().isEmpty)
  }

  @Test("a rounded-border editor stays content-sized under a finite proposal")
  func editorMeasuredHeight() {
    let lone = render(TextEditor(text: .constant("A")))
    #expect(lone.measuredTree.measuredSize.height == 3)
    let row = render(
      HStack(alignment: .center) {
        TextEditor(text: .constant("A"))
        Text("B")
      })
    #expect(row.rasterSurface.lines[1].contains("B"))
    let plain = render(TextEditor(text: .constant("A")).textEditorStyle(.plain))
    #expect(plain.measuredTree.measuredSize.height == 1)
    let overflow = render(TextEditor(text: .constant(String(repeating: "A\n", count: 20))))
    #expect(overflow.measuredTree.measuredSize.height == 8)
    #expect(overflow.semanticSnapshot.scrollRoutes.first?.viewportRect.size.height == 6)
  }

  @Test(
    "caret movement follows the width the editor content is placed at",
    arguments: [EditorWrapCase.reservedTrack, .styledInsets])
  func editorWrapFollowsPlacedWidth(_ wrapCase: EditorWrapCase) throws {
    let text = String(repeating: "ABCDEFGHIJ", count: 6)
    let value = BoundStyleValue(text)
    let editorID = testIdentity("Editor")
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("Root"), size: .init(width: 20, height: 8)
    ) {
      TextEditor(text: value.binding).id(editorID)
        .scrollViewStyle(
          wrapCase == .styledInsets
            ? AnyScrollViewStyle(ConsumerScrollViewStyle(insets: .init(horizontal: 2, vertical: 0)))
            : .automatic
        )
        .frame(width: 14, height: 5, alignment: .topLeading)
    }
    defer { harness.shutdown() }
    _ = try harness.focus(editorID)
    _ = try harness.pressKey(KeyPress(.arrowUp))
    _ = try harness.pressKey(KeyPress(.character("!")))
    #expect(value.writes == 1)
    let inserted = try #require(value.value.firstIndex(of: "!"))
    let actual = TextOffset(value.value.distance(from: value.value.startIndex, to: inserted))
    // The editor's inner width is 12 (the frame minus its border). The scroll
    // body proposes the content one cell narrower for the reserved track, or
    // four narrower for the styled insets. The framework's own map predicts
    // where an upward move from the end lands at each width; the runtime
    // must agree with the content width, and the two widths must disagree,
    // or the test would pass with a map wrapped at the ScrollView's width.
    let scrollWidth = 12
    let contentWidth = wrapCase == .reservedTrack ? 11 : 8
    func predicted(width: Int) -> TextOffset {
      TextInputDisplay(
        value: .init(text: text, selection: .caret(at: TextOffset(text.count))),
        traits: .multiline, prompt: nil, isFocused: true, cursorFollowsFocus: false, width: width
      )
      .layoutMap
      .verticalOffset(from: TextOffset(text.count), delta: -1, preferredVisualColumn: nil).offset
    }
    #expect(predicted(width: contentWidth) != predicted(width: scrollWidth))
    #expect(actual == predicted(width: contentWidth))
  }

  @Test("toggle and disclosure rails honor focusEffectDisabled through the primitive")
  func focusEffectDisabledRails() {
    let identity = testIdentity("Root")
    var environment = EnvironmentValues()
    environment.focusedIdentity = identity
    let context = ResolveContext(
      identity: identity, environmentValues: environment, applyEnvironmentValues: true)
    func text<V: View>(_ view: V) -> String {
      DefaultRenderer().render(view, context: context, proposal: .init(width: 28, height: 6))
        .rasterSurface.lines.joined()
    }
    let toggle = Toggle("Switch", isOn: .constant(true))
    #expect(text(toggle).contains("▌"))
    #expect(!text(toggle.focusEffectDisabled()).contains("▌"))
    let group = DisclosureGroup("Details", isExpanded: .constant(false)) { Text("Child") }
    #expect(text(group).contains("▌"))
    #expect(!text(group.focusEffectDisabled()).contains("▌"))
  }

  private func same<A: View, B: View>(_ actual: A, _ expected: B) {
    let a = render(actual).rasterSurface
    let b = render(expected).rasterSurface
    let matches = a == b
    #expect(matches, "actual: \(a.lines) expected: \(b.lines)")
  }

  private func render<V: View>(_ view: V) -> RenderResult {
    DefaultRenderer().render(
      view, context: .init(identity: testIdentity("Root")),
      proposal: .init(width: 28, height: 8))
  }
}

enum EditorWrapCase { case reservedTrack, styledInsets }

@MainActor
private final class BoundStyleValue<Value: Sendable> {
  var value: Value
  var writes = 0
  init(_ value: Value) { self.value = value }
  var binding: Binding<Value> {
    Binding(
      get: { self.value },
      set: {
        self.value = $0
        self.writes += 1
      })
  }
}

@MainActor
private final class BoundStyleCapture {
  var toggle: ToggleStyleConfiguration?
  var disclosure: DisclosureGroupStyleConfiguration?
}

private struct CapturingToggleStyle: ToggleStyle {
  let capture: BoundStyleCapture
  func makeBody(configuration: ToggleStyleConfiguration) -> some View {
    capture.toggle = configuration
    return configuration.label
  }
}

private struct CapturingDisclosureStyle: DisclosureGroupStyle {
  let capture: BoundStyleCapture
  func makeBody(configuration: DisclosureGroupStyleConfiguration) -> some View {
    capture.disclosure = configuration
    return configuration.label
  }
}

private struct UnconditionalDisclosureContentStyle: DisclosureGroupStyle {
  func makeBody(configuration: DisclosureGroupStyleConfiguration) -> some View {
    VStack {
      configuration.label
      configuration.content
    }
  }
}
