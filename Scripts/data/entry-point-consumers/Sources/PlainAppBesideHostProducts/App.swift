// Importing the host products beside `SwiftTUI` adds no second entry point.

import SwiftTUI
import SwiftTUIArguments
import SwiftTUICLI
import SwiftTUIRuntime
import SwiftTUIWASI
import SwiftTUIWebHost
import SwiftTUIWebHostCLI

@main
struct PlainAppBesideHostProducts: App {
  var body: some Scene {
    WindowGroup { Text("PlainAppBesideHostProducts") }
  }
}
