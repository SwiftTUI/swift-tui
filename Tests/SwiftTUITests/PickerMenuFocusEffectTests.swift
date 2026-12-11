import SwiftTUIRuntime
import SwiftTUITestSupport
import Testing

@_spi(StyleFixtures) @testable import SwiftTUIViews

// The `.menu` picker built-in drew its focus rail and highlight from the raw
// `isFocused` flag, so `focusEffectDisabled()` still produced the rail. Every
// other picker built-in combined `isFocused` with `showsFocusEffect`; the
// configuration now exposes that conjunction as `focusActive` and the menu
// built-in reads it.
@MainActor
@Suite
struct PickerMenuFocusEffectTests {
  @Test("batched trigger clicks toggle an initially unfocused menu twice")
  func batchedTriggerClicks() throws {
    let h = try StressRuntimeHarness(
      rootIdentity: testIdentity("PickerDoubleClick"), size: .init(width: 40, height: 10)
    ) {
      VStack {
        Button("First focus") {}
        MenuPickerSelectionFixture()
      }
    }
    defer { h.shutdown() }
    #expect(h.frame.contains("▾"))
    let region = try #require(
      h.runLoop.presentedSemanticSnapshot.interactionRegions.first {
        $0.identity.path.contains("PickerTrigger")
      })
    let point = Point(x: Double(region.rect.origin.x), y: Double(region.rect.origin.y))
    for _ in 0..<2 {
      _ = h.runLoop.handle(.input(.mouse(.init(kind: .down(.primary), location: point))))
      _ = h.runLoop.handle(.input(.mouse(.init(kind: .up(.primary), location: point))))
    }
    var frames = 0
    try h.runLoop.renderPendingFramesSync(renderedFrames: &frames)
    #expect(h.frame.contains("▾"))
  }

  @Test("batched keys observe menu expansion writes", arguments: [false, true])
  func batchedExpansion(initiallyCollapsed: Bool) throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("BatchedPicker"), size: .init(width: 40, height: 10)
    ) { MenuPickerSelectionFixture() }
    defer { harness.shutdown() }
    if initiallyCollapsed { try harness.pressKey(KeyPress(.escape)) }
    let keys: [KeyPress] =
      initiallyCollapsed
      ? [KeyPress(.arrowDown), KeyPress(.arrowDown)] : [KeyPress(.escape), KeyPress(.arrowDown)]
    for key in keys { _ = harness.runLoop.handleKeyPress(key) }
    var frames = 0
    try harness.runLoop.renderPendingFramesSync(renderedFrames: &frames)
    #expect(harness.frame.contains("▴"))
    #expect(harness.frame.contains(initiallyCollapsed ? "selected 1" : "selected 0"))
  }

  @Test("accessibility selection closes a menu picker only when the selection changes")
  func accessibilitySelectionClosesMenu() throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("AccessibleMenuPickerSelection"),
      size: .init(width: 40, height: 10)
    ) { MenuPickerSelectionFixture() }
    defer { harness.shutdown() }
    // The first presented frame already reflects initial focus. Menu pickers
    // expand on focus, so establish a collapsed baseline before the click.
    #expect(harness.frame.contains("▴"))
    _ = try harness.pressKey(KeyPress(.escape))
    #expect(try harness.clickText("Alpha").contains("▴"))

    func select(_ label: String) throws {
      let picker = try #require(
        harness.runLoop.presentedSemanticSnapshot.accessibilityNodes.first {
          $0.control?.selection != nil
        })
      let option = try #require(picker.control?.selection?.options.first { $0.label == label })
      #expect(
        harness.runLoop.handleAccessibilityAction(
          .init(target: try #require(picker.actionTarget), action: .setValue(.text(option.id))))
          == .accepted)
      var frames = 0
      try harness.runLoop.renderPendingFramesSync(renderedFrames: &frames)
    }
    try select("Alpha")
    #expect(harness.frame.contains("selected 0"))
    #expect(harness.frame.contains("▴"))
    #expect(harness.frame.contains("Beta"))
    try select("Beta")
    #expect(harness.frame.contains("selected 1"))
    #expect(harness.frame.contains("▾"))
    #expect(!harness.frame.contains("Alpha"))
  }

  @Test("pointer selection closes a menu picker after the selection changes")
  func pointerSelectionClosesMenu() throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("MenuPickerSelection"), size: .init(width: 40, height: 10)
    ) {
      MenuPickerSelectionFixture()
    }
    defer { harness.shutdown() }

    #expect(harness.frame.contains("▴"))
    _ = try harness.pressKey(KeyPress(.escape))
    var frame = try harness.clickText("Alpha")
    #expect(frame.contains("▴"))
    #expect(frame.contains("Beta"))
    frame = try harness.clickText("Beta")
    #expect(frame.contains("selected 1"))
    #expect(frame.contains("▾"))
    #expect(!frame.contains("▴"))
    #expect(!frame.contains("Alpha"))
    frame = try harness.clickText("Beta")
    #expect(frame.contains("▴"))
    frame = try harness.clickText("Beta", chooseLast: true)
    #expect(frame.contains("selected 1"))
    #expect(frame.contains("▴"))
    frame = try harness.clickText("Alpha")
    #expect(frame.contains("selected 0"))
    #expect(!frame.contains("Beta"))
    #expect(frame.contains("▾"))
  }

  @Test("a focused menu picker under focusEffectDisabled expands without a focus rail")
  func focusedMenuPickerHonorsTheFocusEffect() throws {
    let (effectSurface, _) = Self.render(focusEffectDisabled: false)
    let (plainSurface, plainConfigurationFocusActive) = Self.render(focusEffectDisabled: true)

    // Focus is real in both renders: the menu expands and lists its options.
    #expect(plainSurface.contains("Two"))
    #expect(plainConfigurationFocusActive == false)

    // The trigger row is the one carrying the expansion caret. Its rail is the
    // focus treatment, so it appears only while the focus effect is enabled.
    let effectTrigger = try #require(Self.triggerRow(in: effectSurface))
    let plainTrigger = try #require(Self.triggerRow(in: plainSurface))
    #expect(effectTrigger.contains(Self.rail))
    #expect(!plainTrigger.contains(Self.rail))

    // The rail beside the selected option is a selection marker, not a focus
    // treatment: it survives `focusEffectDisabled()` in both renders, which is
    // why this test reads the trigger row rather than the whole surface.
    #expect(Self.optionRows(in: effectSurface).contains { $0.contains(Self.rail) })
    #expect(Self.optionRows(in: plainSurface).contains { $0.contains(Self.rail) })
  }

  @Test("focusActive is the conjunction of isFocused and showsFocusEffect")
  func focusActiveCombinesFocusAndEffect() {
    var configuration = Self.fixtureConfiguration(isFocused: true, showsFocusEffect: true)
    #expect(configuration.focusActive)
    configuration.showsFocusEffect = false
    #expect(!configuration.focusActive)
    configuration.showsFocusEffect = true
    configuration.isFocused = false
    #expect(!configuration.focusActive)
  }

  // MARK: - Helpers

  /// The glyph both the focus rail and the selection marker draw.
  private static let rail = "▌"

  /// The collapsed or expanded trigger row: the one carrying the caret.
  private static func triggerRow(in surface: String) -> String? {
    surface.split(separator: "\n", omittingEmptySubsequences: false)
      .map(String.init)
      .first { $0.contains("▴") || $0.contains("▾") }
  }

  /// The expanded option rows, which sit below the trigger row.
  private static func optionRows(in surface: String) -> [String] {
    let lines = surface.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    guard let triggerIndex = lines.firstIndex(where: { $0.contains("▴") || $0.contains("▾") })
    else { return [] }
    return Array(lines[lines.index(after: triggerIndex)...])
  }

  /// Renders a focused `.menu` picker and reports the surface text plus the
  /// `focusActive` the style saw, captured through a recording style.
  private static func render(focusEffectDisabled: Bool) -> (String, Bool?) {
    final class SelectionBox {
      var value = 1
    }
    @MainActor final class RecordingBox {
      var focusActive: Bool?
    }
    struct RecordingMenuPickerStyle: PickerStyle {
      let recording: RecordingBox
      var wantsTriggerPointerRoute: Bool { MenuPickerStyle().wantsTriggerPointerRoute }
      func selectionDelta(for event: KeyEvent) -> Int? {
        MenuPickerStyle().selectionDelta(for: event)
      }
      func makeBody(configuration: PickerStyleConfiguration) -> some View {
        recording.focusActive = configuration.focusActive
        return MenuPickerStyle().makeBody(configuration: configuration)
      }
    }

    let box = SelectionBox()
    let recording = RecordingBox()
    let identity = Identity(components: [.named("MenuPicker")])
    var environmentValues = EnvironmentValues()
    environmentValues.focusedIdentity = identity
    let renderer = DefaultRenderer()
    defer { withExtendedLifetime(renderer) {} }
    let artifacts = renderer.render(
      Picker(
        "Mode",
        selection: Binding(
          get: { box.value },
          set: { box.value = $0 }
        )
      ) {
        Text("One").tag(1)
        Text("Two").tag(2)
        Text("Three").tag(3)
      }
      .id(identity)
      .pickerStyle(RecordingMenuPickerStyle(recording: recording))
      .focusEffectDisabled(focusEffectDisabled),
      context: .init(
        identity: Identity(components: [.named("MenuPickerFocusEffect")]),
        environmentValues: environmentValues,
        localKeyHandlerRegistry: LocalKeyHandlerRegistry(),
        applyEnvironmentValues: true
      )
    )
    return (artifacts.rasterSurface.lines.joined(separator: "\n"), recording.focusActive)
  }

  private static func fixtureConfiguration(
    isFocused: Bool,
    showsFocusEffect: Bool
  ) -> PickerStyleConfiguration {
    PickerStyleConfiguration(
      label: .init { Text("Mode") },
      options: [.init(label: "One"), .init(label: "Two")],
      selectedIndex: 0,
      isFocused: isFocused,
      isActiveNavigation: isFocused,
      showsFocusEffect: showsFocusEffect,
      isEnabled: true,
      styleEnvironment: StyleEnvironmentSnapshot(),
      viewportLineCount: nil,
      lineWidth: nil
    )
  }
}

@MainActor
private struct MenuPickerSelectionFixture: View {
  @State private var selection = 0

  var body: some View {
    VStack {
      Text("selected \(selection)")
      Picker("Mode", selection: $selection) {
        Text("Alpha").tag(0)
        Text("Beta").tag(1)
      }.pickerStyle(.menu)
    }
  }
}
