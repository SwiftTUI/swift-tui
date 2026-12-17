import SwiftTUICore

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#endif

/// Resolve a desktop provider only for a direct interactive terminal on
/// this machine. An SSH client must never access the server pasteboard.
enum LocalClipboard: Equatable {
  case command(String, [String])
  case windows

  enum Action {
    case read(primary: Bool)
    case write
  }

  static func isLocal(_ environment: [String: String]) -> Bool {
    for key in ["SSH_CLIENT", "SSH_CONNECTION", "SSH_TTY", "REMOTEHOST", "MOSH_IP"] {
      if environment[key] != nil || FeatureFlags.environmentValue(named: key) != nil {
        return false
      }
    }
    return true
  }

  static func adapter(for action: Action, in environment: [String: String]) -> Self? {
    guard isLocal(environment) else { return nil }
    #if os(macOS)
      switch action {
      case .read(let primary): return primary ? nil : .command("/usr/bin/pbpaste", [])
      case .write: return .command("/usr/bin/pbcopy", [])
      }
    #elseif os(Windows)
      if case .read(primary: true) = action { return nil }
      return .windows
    #elseif os(Linux)
      return linuxAdapter(for: action, in: environment) { path in
        path.withCString { unsafe access($0, X_OK) == 0 }
      }
    #else
      return nil
    #endif
  }

  static func linuxAdapter(
    for action: Action, in environment: [String: String], executable: (String) -> Bool
  ) -> Self? {
    func locate(_ name: String) -> String? {
      ["/usr/bin/", "/bin/", "/usr/local/bin/"].map { $0 + name }.first(where: executable)
    }
    let reading: Bool
    let primary: Bool
    switch action {
    case .read(let selection):
      reading = true
      primary = selection
    case .write:
      reading = false
      primary = false
    }
    if environment["WAYLAND_DISPLAY"]?.isEmpty == false,
      let command = locate(reading ? "wl-paste" : "wl-copy")
    {
      let arguments =
        reading ? ["--no-newline", "--type", "text"] : ["--type", "text/plain;charset=utf-8"]
      return .command(command, arguments + (primary ? ["--primary"] : []))
    }
    guard environment["DISPLAY"]?.isEmpty == false else { return nil }
    if let command = locate("xclip") {
      return .command(
        command,
        [
          "-selection", primary ? "primary" : "clipboard", "-target", "UTF8_STRING",
          reading ? "-out" : "-in",
        ])
    }
    if let command = locate("xsel") {
      return .command(
        command, [primary ? "--primary" : "--clipboard", reading ? "--output" : "--input"])
    }
    return nil
  }

  func read() throws(ClipboardFailure) -> String? {
    #if os(macOS) || os(Linux)
      if case .command(let program, let args) = self {
        return try readCommandOutput(program, arguments: args)
      }
    #elseif os(Windows)
      if case .windows = self { return try WindowsClipboard.read() }
    #endif
    throw ClipboardFailure(.noClipboard)
  }

  func write(_ text: String) throws(ClipboardFailure) {
    #if os(macOS) || os(Linux)
      if case .command(let program, let args) = self {
        try runClipboardCommand(program, arguments: args, input: text)
        return
      }
    #elseif os(Windows)
      if case .windows = self { return try WindowsClipboard.write(text) }
    #endif
    throw ClipboardFailure(.noClipboard)
  }
}

#if os(Windows)
  import WinSDK

  /// Native Win32 Unicode clipboard. The clipboard takes ownership of a
  /// movable global allocation only after SetClipboardData succeeds.
  private enum WindowsClipboard {
    static func read() throws(ClipboardFailure) -> String? {
      guard unsafe OpenClipboard(GetConsoleWindow()) else { throw ClipboardFailure(.refused) }
      defer { _ = CloseClipboard() }
      let format = UINT(CF_UNICODETEXT)
      guard IsClipboardFormatAvailable(format) else { return nil }
      guard let handle = unsafe GetClipboardData(format) else { throw ClipboardFailure(.transport) }
      let bytes = Int(clamping: unsafe GlobalSize(handle))
      let capacity = bytes / MemoryLayout<UInt16>.stride
      guard capacity > 0, let raw = unsafe GlobalLock(handle) else {
        throw ClipboardFailure(.transport)
      }
      defer { _ = unsafe GlobalUnlock(handle) }
      let units = unsafe UnsafeBufferPointer(
        start: raw.assumingMemoryBound(to: UInt16.self),
        count: min(capacity, TerminalClipboardTransfer.maximumBytes + 1))
      guard let length = unsafe units.firstIndex(of: 0) else {
        throw ClipboardFailure(
          capacity > TerminalClipboardTransfer.maximumBytes
            ? .overWireBudget : .transport)
      }
      guard let text = unsafe String(validating: units.prefix(length), as: UTF16.self) else {
        throw ClipboardFailure(.transport)
      }
      guard text.utf8.count <= TerminalClipboardTransfer.maximumBytes else {
        throw ClipboardFailure(.overWireBudget)
      }
      return text
    }

    static func write(_ text: String) throws(ClipboardFailure) {
      guard text.utf8.count <= TerminalClipboardTransfer.maximumBytes else {
        throw ClipboardFailure(.overWireBudget)
      }
      guard !text.utf16.contains(0) else { throw ClipboardFailure(.transport) }
      let units = Array(text.utf16) + [0]
      guard
        let handle = unsafe GlobalAlloc(
          UINT(GMEM_MOVEABLE), SIZE_T(units.count * MemoryLayout<UInt16>.stride))
      else { throw ClipboardFailure(.transport) }
      var transferred = false
      defer { if !transferred { _ = unsafe GlobalFree(handle) } }
      guard let target = unsafe GlobalLock(handle) else { throw ClipboardFailure(.transport) }
      units.withUnsafeBytes { bytes in
        if let source = bytes.baseAddress {
          unsafe target.copyMemory(from: source, byteCount: bytes.count)
        }
      }
      _ = unsafe GlobalUnlock(handle)
      guard let owner = unsafe GetConsoleWindow(), unsafe OpenClipboard(owner) else {
        throw ClipboardFailure(.refused)
      }
      defer { _ = CloseClipboard() }
      guard EmptyClipboard(), unsafe SetClipboardData(UINT(CF_UNICODETEXT), handle) != nil else {
        throw ClipboardFailure(.transport)
      }
      transferred = true
    }
  }
#endif
