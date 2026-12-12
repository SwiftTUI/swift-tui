import SwiftTUITestSupport
import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@_spi(StyleFixtures) @testable import SwiftTUIViews

@MainActor
struct ValueControlStyleTests {
  @Test(
    "browser stepper halves have independent 24 CSS pixel hit targets",
    arguments: [false, true],
    [
      CellPixelMetrics(width: 9, height: 19, source: .reported),
      CellPixelMetrics(width: 12, height: 24, source: .reported),
      CellPixelMetrics(width: 24, height: 48, source: .reported),
    ])
  func browserStepperTargets(compact: Bool, metrics: CellPixelMetrics) throws {
    let identity = testIdentity("WebStepper")
    var environment = EnvironmentValues()
    environment.pointerInputCapabilities = .init(
      precision: .subCell(source: .webPixels, metrics: metrics))
    let frame = DefaultRenderer().render(
      Stepper("Count", value: .constant(1), in: 0...2)
        .stepperStyle(compact ? .compact : .automatic),
      context: .init(identity: identity, environmentValues: environment),
      proposal: .init(width: 40, height: 8))
    let decrement = try #require(
      frame.semanticSnapshot.interactionRegions.first {
        $0.identity == stepperDecrementIdentity(for: identity)
      })
    let increment = try #require(
      frame.semanticSnapshot.interactionRegions.first {
        $0.identity == stepperIncrementIdentity(for: identity)
      })
    for target in [decrement, increment] {
      #expect(target.rect.size.width * metrics.width >= 24)
      #expect(target.rect.size.height * metrics.height >= 24)
    }
    #expect(decrement.rect.origin.x + decrement.rect.size.width <= increment.rect.origin.x)
  }

  @Test(
    "STUI-1212: browser stepper arrows share the row of their label and value",
    arguments: [false, true])
  func browserStepperArrowsShareLabelRow(compact: Bool) {
    // 8x16 CSS-pixel cells grow each arrow route to a 3x2 frame. Its glyph
    // and the one-row label and value centre the same way: on the frame's
    // top row, with the odd row below them.
    var environment = EnvironmentValues()
    environment.pointerInputCapabilities = .init(
      precision: .subCell(
        source: .webPixels, metrics: CellPixelMetrics(width: 8, height: 16, source: .reported)))
    let lines = DefaultRenderer().render(
      Stepper("Count", value: .constant(1), in: 0...2)
        .stepperStyle(compact ? .compact : .automatic),
      context: .init(identity: testIdentity("WebStepperRow"), environmentValues: environment),
      proposal: .init(width: 40, height: 8)
    ).rasterSurface.lines
    let row = { (token: String) in lines.firstIndex { $0.contains(token) } }
    let label = row("Count")
    #expect(label != nil)
    #expect(row(compact ? "\u{2212}" : "\u{25C0}") == label)
    #expect(row("1") == label)
    #expect(row(compact ? "+" : "\u{25B6}") == label)
  }

  @Test("slider no-op press, held drag, and release do not call a custom setter")
  func sliderNoOpPointerDoesNotWrite() throws {
    final class Box {
      var value = 0
      var writes = 0
    }
    let box = Box()
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("NoOpSlider"), size: .init(width: 48, height: 10)
    ) {
      Slider(
        "Level",
        value: Binding(
          get: { box.value },
          set: {
            box.value = $0
            box.writes += 1
          }),
        in: 0...10)
    }
    defer { harness.shutdown() }
    let point = try #require(harness.point(forText: "●"))
    _ = try harness.sendMouse(.down(.primary), at: point)
    for _ in 0..<3 { _ = try harness.sendMouse(.dragged(.primary), at: point) }
    _ = try harness.sendMouse(.up(.primary), at: point)
    #expect(box.value == 0)
    #expect(box.writes == 0)
  }

  @Test(
    "slider tracks preserve drag capture, typed stepping, and wheel handling",
    arguments: [0, 1, 2, 3])
  func sliderInput(_ index: Int) throws {
    let value = ValueStyleBox(0)
    let styles: [AnySliderStyle] = [
      .automatic, .linear, .init(ConsumerAutomaticSliderStyle()), .init(ConsumerSliderStyle()),
    ]
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("Root"), size: .init(width: 48, height: 10)
    ) {
      Slider("Level", value: value.binding, in: 0...10).sliderStyle(styles[index])
    }
    defer { harness.shutdown() }
    let start = try #require(harness.point(forText: index == 3 ? "========" : "●"))
    _ = try harness.drag(from: start, to: .init(x: 44, y: start.y + 2))
    #expect(value.value == 10)
    _ = try harness.pressKey(KeyPress(.arrowLeft))
    #expect(value.value == 9)
    let point = try #require(harness.point(forText: "Level"))
    _ = try harness.scrollPointer(at: point, deltaY: 1)
    #expect(value.value == 8)
    // The track route handles the wheel too, not only the root route.
    let track = try #require(harness.point(forText: index == 3 ? "========" : "━"))
    _ = try harness.scrollPointer(at: track, deltaY: 1)
    #expect(value.value == 7)
  }

  @Test("the track route keeps a drag captured after the pointer leaves its bounds")
  func sliderTrackCapture() throws {
    let value = ValueStyleBox(0)
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("Root"), size: .init(width: 48, height: 10)
    ) {
      Slider("Level", value: value.binding, in: 0...10).sliderStyle(ConsumerSliderStyle())
    }
    defer { harness.shutdown() }
    let start = try #require(harness.point(forText: "========"))
    _ = try harness.sendMouse(.down(.primary), at: start)
    let pressed = value.value
    // Without capture the runtime drops a drag that leaves the armed route's
    // bounds and only the release would write, so the value is read before
    // the release: the drag itself must have moved it.
    _ = try harness.sendMouse(.dragged(.primary), at: .init(x: 44, y: start.y + 2))
    #expect(value.value == 10)
    #expect(value.value != pressed)
    _ = try harness.sendMouse(.up(.primary), at: .init(x: 44, y: start.y + 2))
    #expect(value.value == 10)
  }

  @Test("action route content receives the half's disabled state at a numeric bound")
  func boundActionContentIsDisabled() {
    let frame = render(
      Stepper("Count", value: .constant(0), in: 0...2).stepperStyle(EnabledStateStepperStyle()))
    let text = frame.rasterSurface.lines.joined()
    #expect(text.contains("less:off"))
    #expect(text.contains("more:on"))
    let disabled = render(
      Slider("Level", value: .constant(5), in: 0...10).sliderStyle(EnabledStateSliderStyle())
        .disabled(true))
    #expect(disabled.rasterSurface.lines.joined().contains("track:off"))
  }

  @Test("custom slider routes retain Double snapping and formatted values")
  func doubleSlider() throws {
    let value = ValueStyleBox(0.0)
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("Root"), size: .init(width: 48, height: 10)
    ) {
      Slider("Level", value: value.binding, in: 0.0...1.0, step: 0.25)
        .sliderStyle(ConsumerSliderStyle())
    }
    defer { harness.shutdown() }
    let start = try #require(harness.point(forText: "========"))
    _ = try harness.drag(from: start, to: .init(x: 44, y: start.y + 2))
    #expect(value.value == 1)
    _ = try harness.pressKey(KeyPress(.arrowLeft))
    #expect(value.value == 0.75)
    #expect(harness.frame.contains("0.75"))
  }

  @Test(
    "stepper routes write once and keep bound presses from activating the root",
    arguments: [0, 1, 2, 3])
  func stepperInput(_ index: Int) throws {
    let value = ValueStyleBox(0)
    let styles: [AnyStepperStyle] = [
      .automatic, .compact, .init(ConsumerAutomaticStepperStyle()), .init(ConsumerStepperStyle()),
    ]
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("Root"), size: .init(width: 48, height: 10)
    ) {
      Stepper("Count", value: value.binding, in: 0...2).stepperStyle(styles[index])
    }
    defer { harness.shutdown() }
    _ = try harness.clickText(index == 3 ? "Less" : index == 1 ? "−" : "◁")
    #expect(value.value == 0 && value.writes == 0)
    _ = try harness.clickText(index == 3 ? "More" : index == 1 ? "+" : "▶")
    #expect(value.value == 1 && value.writes == 1)
    _ = try harness.clickText(index == 3 ? "Less" : index == 1 ? "−" : "◀")
    #expect(value.value == 0 && value.writes == 2)
    _ = try harness.pressKey(KeyPress(.arrowRight))
    #expect(value.value == 1 && value.writes == 3)
    _ = try harness.pressKey(KeyPress(.space))
    #expect(value.value == 2 && value.writes == 4)
    _ = try harness.clickText(index == 3 ? "More" : index == 1 ? "+" : "▷")
    #expect(value.value == 2 && value.writes == 4)
  }

  @Test("custom stepper routes retain Double stepping")
  func doubleStepper() throws {
    let value = ValueStyleBox(0.5)
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("Root"), size: .init(width: 40, height: 8)
    ) {
      Stepper("Count", value: value.binding, in: 0.0...1.0, step: 0.25)
        .stepperStyle(ConsumerStepperStyle())
    }
    defer { harness.shutdown() }
    _ = try harness.clickText("More")
    #expect(value.value == 0.75 && value.writes == 1)
    #expect(harness.frame.contains("0.75"))
    _ = try harness.clickText("Less")
    #expect(value.value == 0.5 && value.writes == 2)
  }

  @Test("omitting optional routes preserves keyboard value adjustment")
  func omittedRoutes() throws {
    let slider = ValueStyleBox(0)
    let stepper = ValueStyleBox(0)
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("Root"), size: .init(width: 48, height: 12)
    ) {
      VStack {
        Slider("Level", value: slider.binding, in: 0...10)
          .sliderStyle(ConsumerSliderStyle(omitsRoutes: true))
        Stepper("Count", value: stepper.binding, in: 0...10)
          .stepperStyle(ConsumerStepperStyle(omitsRoutes: true))
      }
    }
    defer { harness.shutdown() }
    _ = try harness.focusText("Level")
    _ = try harness.pressKey(KeyPress(.arrowRight))
    #expect(slider.value == 1)
    _ = try harness.focusText("Count")
    _ = try harness.pressKey(KeyPress(.arrowRight))
    #expect(stepper.value == 1)
    #expect(
      !harness.runLoop.routingSemanticSnapshot.interactionRegions.contains {
        $0.identity.description.contains("SliderTrack")
          || $0.identity.description.contains("StepperDecrement")
          || $0.identity.description.contains("StepperIncrement")
      })
  }

  @Test("disabled custom routes cannot mutate either numeric binding")
  func disabledControls() throws {
    let slider = ValueStyleBox(0)
    let stepper = ValueStyleBox(0)
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("Root"), size: .init(width: 48, height: 12)
    ) {
      VStack {
        Slider("Level", value: slider.binding, in: 0...10).sliderStyle(ConsumerSliderStyle())
        Stepper("Count", value: stepper.binding, in: 0...10).stepperStyle(ConsumerStepperStyle())
      }.disabled(true)
    }
    defer { harness.shutdown() }
    _ = try harness.clickText("========")
    _ = try harness.clickText("More")
    _ = try harness.pressKey(KeyPress(.arrowRight))
    #expect(slider.writes == 0 && stepper.writes == 0)
  }

  @Test("duplicate value-control routes report and keep the first installation")
  func duplicateRoutes() {
    let frame = render(
      VStack {
        Slider("Level", value: .constant(5), in: 0...10)
          .sliderStyle(ConsumerSliderStyle(duplicates: true))
        Stepper("Count", value: .constant(5), in: 0...10)
          .stepperStyle(ConsumerStepperStyle(duplicates: true))
      })
    let issues = frame.diagnostics.runtime.issues.filter { $0.typedCode == .Style.duplicateRoute }
    #expect(issues.count == 3)
    for issue in issues {
      #expect(
        frame.semanticSnapshot.interactionRegions.filter { $0.identity == issue.identity }.count
          == 1)
    }
    // Each issue names its family, its role, and the offending style.
    let sliderIssues = issues.filter { $0.reason?.rawValue == "SliderStyle" }
    let stepperIssues = issues.filter { $0.reason?.rawValue == "StepperStyle" }
    #expect(sliderIssues.count == 1 && stepperIssues.count == 2)
    #expect(sliderIssues.allSatisfy { $0.message.contains("track route") })
    #expect(stepperIssues.contains { $0.message.contains("decrement route") })
    #expect(stepperIssues.contains { $0.message.contains("increment route") })
    #expect(issues.allSatisfy { $0.message.contains("ConsumerS") })
  }

  @Test(
    "public default value-control styles reproduce the complete raster", arguments: [false, true],
    [false, true])
  func publicDefaultParity(_ enabled: Bool, _ focused: Bool) {
    let identity = testIdentity("Root")
    var environment = EnvironmentValues()
    environment.isEnabled = enabled
    if focused { environment.focusedIdentity = identity }
    let context = ResolveContext(
      identity: identity, environmentValues: environment, applyEnvironmentValues: true)
    let slider = Slider("Level", value: .constant(5), in: 0...10)
    let stepper = Stepper("Count", value: .constant(0), in: 0...10)
    same(slider, slider.sliderStyle(ConsumerAutomaticSliderStyle()), context: context)
    same(slider, slider.sliderStyle(.linear), context: context)
    same(stepper, stepper.stepperStyle(ConsumerAutomaticStepperStyle()), context: context)
  }

  private func same<A: View, B: View>(_ a: A, _ b: B, context: ResolveContext) {
    let actual = DefaultRenderer().render(
      a, context: context, proposal: .init(width: 40, height: 8)
    ).rasterSurface
    let expected = DefaultRenderer().render(
      b, context: context, proposal: .init(width: 40, height: 8)
    ).rasterSurface
    let matches = actual == expected
    #expect(matches, "actual: \(actual.lines) expected: \(expected.lines)")
  }

  private func render<V: View>(_ view: V) -> RenderResult {
    DefaultRenderer().render(
      view, context: .init(identity: testIdentity("Root")), proposal: .init(width: 48, height: 14))
  }
}

/// Renders the enabled state its route content is resolved under.
struct EnabledStateText: View {
  let name: String
  @Environment(\.isEnabled) private var isEnabled
  var body: some View { Text("\(name):\(isEnabled ? "on" : "off")") }
}

struct EnabledStateStepperStyle: StepperStyle {
  func makeBody(configuration: StepperStyleConfiguration) -> some View {
    HStack(spacing: 1) {
      configuration.decrement { EnabledStateText(name: "less") }
      configuration.valueLabel
      configuration.increment { EnabledStateText(name: "more") }
    }
  }
}

struct EnabledStateSliderStyle: SliderStyle {
  func makeBody(configuration: SliderStyleConfiguration) -> some View {
    configuration.track { EnabledStateText(name: "track") }
  }
}

@MainActor
private final class ValueStyleBox<Value: Sendable> {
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
