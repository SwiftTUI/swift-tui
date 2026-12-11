// A WASI app calls the WASI runner.

import SwiftTUIWASI

@main
struct WASIApp: App {
  var body: some Scene {
    WindowGroup { Text("WASIApp") }
  }

  static func main() async throws {
    try await WASIRunner.run(Self.self)
  }
}
