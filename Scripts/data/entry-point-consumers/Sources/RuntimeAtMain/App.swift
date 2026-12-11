// Must not compile: `SwiftTUIRuntime` declares `App` and no entry point.

import SwiftTUIRuntime

@main
struct RuntimeAtMain: App {
  var body: some Scene {
    WindowGroup { Text("RuntimeAtMain") }
  }
}
