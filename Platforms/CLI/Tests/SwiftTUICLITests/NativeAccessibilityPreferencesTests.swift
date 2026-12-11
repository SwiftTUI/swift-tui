#if os(macOS) && canImport(AppKit)
  import AppKit
  import Testing
  @testable import SwiftTUITerminalCLI
  @testable import SwiftTUICore
  @_spi(Runners) @testable import SwiftTUIRuntime
  @testable import SwiftTUIViews

  @MainActor
  @Suite struct NativeAccessibilityPreferencesTests {
    @Test(.timeLimit(.minutes(1))) func nativeNotificationWakesTheRuntimeScheduler() async throws {
      let scheduler = FrameScheduler()
      let terminal = host()
      let resources = SceneSessionResources(
        presentationSurface: terminal, terminalInputReader: PreferenceEmptyInput(),
        scheduler: scheduler)
      let selection = collectWindowSceneSelections(
        from: WindowGroup("Preferences", id: "preferences") { Text("Idle") })[0]
      let scene = try TerminalSceneSupervisor(
        selection: selection, isPrimary: true, resources: resources)
      let workspace = NSWorkspace.shared
      #expect(
        terminal.hostLayoutConfiguration().accessibilityPreferences.reduceMotion
          == workspace.accessibilityDisplayShouldReduceMotion)
      terminal.accessibilityPreferences = .init()
      let (wakes, continuation) = AsyncStream<Void>.makeStream()
      scheduler.setWakeHandler { continuation.yield(()) }
      NSWorkspace.shared.notificationCenter.post(
        name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
      var iterator = wakes.makeAsyncIterator()
      _ = await iterator.next()
      #expect(
        terminal.hostLayoutConfiguration().accessibilityPreferences.reduceMotion
          == workspace.accessibilityDisplayShouldReduceMotion)
      withExtendedLifetime(scene) {}
    }

    private func host(environment: [String: String] = [:], tty: Bool = true) -> TerminalHost {
      TerminalHost(
        inputFileDescriptor: 0, outputFileDescriptor: 1,
        fallbackSize: .init(width: 80, height: 24),
        controller: PreferenceTestController(tty: tty), usesNativeAccessibilityPreferences: true,
        environment: environment)
    }

    @Test func remoteAndRedirectedSessionsDoNotInheritDesktopPreferences() {
      for terminal in [host(tty: false)]
        + ["SSH_CONNECTION", "SSH_CLIENT", "REMOTEHOST"].map({
          host(environment: [$0: "remote"])
        })
      {
        let resources = SceneSessionResources(
          presentationSurface: terminal, terminalInputReader: PreferenceEmptyInput())
        #expect(NativeAccessibilityPreferenceObserver(resources: resources) == nil)
        #expect(terminal.hostLayoutConfiguration().accessibilityPreferences == .init())
      }
    }
  }

  private final class PreferenceEmptyInput: TerminalInputReading {
    func inputEvents() -> AsyncStream<InputEvent> { AsyncStream { $0.finish() } }
  }

  private final class PreferenceTestController: TerminalControlling {
    let tty: Bool
    init(tty: Bool) { self.tty = tty }
    func isATTY(_: Int32) -> Bool { tty }
    func enterRawMode(input: Int32, output: Int32) throws -> TerminalModeSnapshot { .init() }
    func restore(_: TerminalModeSnapshot, input: Int32, output: Int32) throws {}
    func windowSize(of: Int32) throws -> CellSize { .init(width: 80, height: 24) }
    func cellPixelSize(of: Int32) throws -> PixelSize? { nil }
    func write(_: String, to: Int32) throws {}
    func read(from: Int32, maxBytes: Int, timeoutMilliseconds: Int) throws -> [UInt8] { [] }
  }
#endif
