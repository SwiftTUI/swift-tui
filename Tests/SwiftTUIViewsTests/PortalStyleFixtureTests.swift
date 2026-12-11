@_spi(StyleFixtures) import SwiftTUIViews
import Testing

@MainActor
struct PortalStyleFixtureTests {
  @Test("automatic portal styles preserve arbitrary modifier baselines")
  func automaticBaselines() {
    let prompt = ResolvedPromptSurfaceStyle(
      backdropOpacity: 0.4, headerTone: .accent, minimumWidth: 18, maximumWidth: 42,
      scrollMinimumHeight: 1, scrollIdealHeight: 3, scrollMaximumHeight: 7,
      contentInsets: .init(horizontal: 3, vertical: 2), backgroundStyle: AnyShapeStyle(.red),
      borderStroke: .single, borderStyle: AnyShapeStyle(.green))
    let promptConfiguration = PromptStyleConfiguration(
      hasMessage: true, hasActions: false, defaultResolvedStyle: prompt,
      terminalSize: .init(width: 100, height: 30), controlProminence: .standard,
      styleEnvironment: .init())
    #expect(AutomaticPromptStyle().resolveStyle(for: promptConfiguration) == prompt)
    #expect(promptConfiguration.hasMessage)
    #expect(!promptConfiguration.hasActions)

    let cover = ResolvedFullScreenSurfaceStyle(
      contentInsets: .init(horizontal: 4, vertical: 3), backgroundStyle: AnyShapeStyle(.red))
    let coverConfiguration = FullScreenCoverStyleConfiguration(
      defaultResolvedStyle: cover, terminalSize: .init(width: 100, height: 30),
      controlProminence: .standard, styleEnvironment: .init())
    #expect(AutomaticFullScreenCoverStyle().resolveStyle(for: coverConfiguration) == cover)

    let popover = ResolvedAnchoredSurfaceStyle(
      contentInsets: .init(horizontal: 3, vertical: 2), minimumWidth: 10, maximumWidth: 40,
      maximumHeight: 7, backgroundStyle: AnyShapeStyle(.red), borderStroke: .single,
      borderStyle: AnyShapeStyle(.green))
    let popoverConfiguration = PopoverStyleConfiguration(
      defaultResolvedStyle: popover, terminalSize: .init(width: 100, height: 30),
      controlProminence: .standard, styleEnvironment: .init())
    #expect(AutomaticPopoverStyle().resolveStyle(for: popoverConfiguration) == popover)

    _ = Text("fixture").promptStyle(.automatic)
      .fullScreenCoverStyle(.automatic).popoverStyle(.automatic)
    _ = Text("fixture").promptStyle(AnyPromptStyle.automatic)
      .fullScreenCoverStyle(AnyFullScreenCoverStyle.automatic).popoverStyle(
        AnyPopoverStyle.automatic)
  }
}
