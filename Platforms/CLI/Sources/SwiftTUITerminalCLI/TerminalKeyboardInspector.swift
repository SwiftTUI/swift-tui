import SwiftTUIRuntime

/// A synthetic focus target with the app launcher's normal reader, signal
/// handling and mode restoration. The state holds only the last redacted
/// description. There is no text control, document, history or paste target.
struct TerminalKeyboardInspector: View {
  @State private var status = "Press a key"

  nonisolated static let exitKeys = ExitKeyBindings([
    KeyPress(.escape), KeyPress(.character("c"), modifiers: .ctrl),
  ])

  static var scene: some Scene {
    WindowGroup("Keyboard Inspector") {
      TerminalKeyboardInspector()
    }.exitOnKeys(exitKeys.keys)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 1) {
      Text("Keyboard inspector")
      Text(status)
      Text("Text and paste contents are hidden.")
      Text("Esc or Ctrl+C exits.")
    }
    .focusable()
    .onKeyPress { press in
      if Self.exitKeys.contains(press) {
        return .ignored
      }
      status = Self.summary(press)
      return .handled
    }
  }

  nonisolated static func localConfiguration(
    _ input: RuntimeConfiguration
  ) -> RuntimeConfiguration {
    guard input.inspectKeyboard else { return input }
    var result = input
    result.output = .tui
    result.web = nil
    result.companion = .off
    result.terminalReader = false
    result.debug = false
    return result
  }

  /// Use an allowlist. KeyPress, its alternate layout keys, and any
  /// associated text must never be interpolated into the description.
  nonisolated static func summary(_ press: KeyPress) -> String {
    let name: String =
      switch press.key {
      case .character, .space: "Character"
      case .return: "Return"
      case .tab: "Tab"
      case .arrowLeft: "Left"
      case .arrowRight: "Right"
      case .arrowUp: "Up"
      case .arrowDown: "Down"
      case .backspace: "Backspace"
      case .escape: "Esc"
      case .home: "Home"
      case .end: "End"
      case .insert: "Insert"
      case .delete: "Delete"
      case .pageUp: "Page Up"
      case .pageDown: "Page Down"
      case .functionKey(let number): "F\(number)"
      }
    let transport: String =
      switch press.metadata.transport {
      case .classic: "Classic"
      case .xterm: "xterm"
      case .kitty: "Kitty"
      case .windows: "Windows"
      case .browser: "Browser"
      case .unknown: "Unknown"
      }
    let names: [(EventModifiers, String)] = [
      (.ctrl, "Ctrl"), (.alt, "Alt"), (.shift, "Shift"),
      (.command, "Command/Super"), (.hyper, "Hyper"), (.meta, "Meta"),
    ]
    var parts = names.compactMap { press.modifiers.contains($0.0) ? $0.1 : nil }
    parts.append(name)
    var fields = [transport, parts.joined(separator: "+")]
    if press.isRepeat { fields.append("Repeat") }
    if press.capsLock { fields.append("Caps Lock") }
    if press.numLock { fields.append("Num Lock") }
    return fields.joined(separator: " | ")
  }
}
