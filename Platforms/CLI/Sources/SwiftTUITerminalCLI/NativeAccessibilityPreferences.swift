#if os(macOS)
  import AppKit
  @_spi(Runners) import SwiftTUIRuntime

  /// Mirrors the desktop's preferences into a local terminal for the lifetime of its scene.
  @MainActor
  final class NativeAccessibilityPreferenceObserver {
    private let center: NotificationCenter
    private let terminal: POSIXTerminalHost
    private let scheduler: any FrameScheduling
    private var token: (any NSObjectProtocol)?

    init?(resources: SceneSessionResources) {
      guard let terminal = Self.localTerminal(resources.presentationSurface) else { return nil }
      center = NSWorkspace.shared.notificationCenter
      terminal.accessibilityPreferences = Self.preferences()
      self.terminal = terminal
      scheduler = resources.scheduler
      token = center.addObserver(
        forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
        object: nil, queue: .main
      ) { [weak self] _ in
        Task { @MainActor [weak self] in
          guard let self else { return }
          self.terminal.accessibilityPreferences = Self.preferences()
          self.scheduler.requestExternalWake(reason: "accessibilityPreferences")
        }
      }
    }

    isolated deinit {
      if let token { center.removeObserver(token) }
    }

    private static func localTerminal(_ surface: any PresentationSurfaceMetricsProvider)
      -> POSIXTerminalHost?
    {
      if let shared = surface as? SharedSceneSurface { return localTerminal(shared.terminal) }
      if let reader = surface as? TerminalReaderSurface { return localTerminal(reader.terminal) }
      guard let host = surface as? POSIXTerminalHost, host.acceptsDesktopPreferences else {
        return nil
      }
      return host
    }

    private static func preferences() -> AccessibilityPreferences {
      let workspace = NSWorkspace.shared
      return .init(
        reduceMotion: workspace.accessibilityDisplayShouldReduceMotion,
        contrast: workspace.accessibilityDisplayShouldIncreaseContrast ? .increased : .standard,
        differentiateWithoutColor: workspace.accessibilityDisplayShouldDifferentiateWithoutColor,
        reduceTransparency: workspace.accessibilityDisplayShouldReduceTransparency)
    }
  }
#endif
