// Must not compile: `SwiftTUIWASI` declares no entry point.

import SwiftTUIWASI

@main
struct WASIAtMain: App {
  var body: some Scene {
    WindowGroup { Text("WASIAtMain") }
  }
}
