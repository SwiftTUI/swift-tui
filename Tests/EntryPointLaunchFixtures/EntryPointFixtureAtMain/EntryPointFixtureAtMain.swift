import Foundation
import SwiftTUI
import Synchronization

/// How many times the launch constructed the app.
private let initializations = Mutex(0)

// Regression fixture for `EntryPointLaunchTests`: an app that declares no
// arguments.
//
// `@main` binds `App`'s asynchronous entry point, so running this binary starts
// the runtime and renders a frame containing the `ENTRYPOINTOK` marker. The
// launch test asserts the marker appears and that no synchronous-launch
// diagnostic (or swift-argument-parser availability message) is printed. The
// marker carries the number of times `init()` ran.
@main
struct EntryPointFixtureAtMain: App {
  init() {
    initializations.withLock { $0 += 1 }
  }

  var body: some Scene {
    WindowGroup {
      Text("ENTRYPOINTOK inits=\(initializations.withLock { $0 })")
        .onAppear {
          if ProcessInfo.processInfo.environment["SWIFTTUI_FIXTURE_TRAP"] == "1" {
            preconditionFailure("fixture trap")
          }
        }
    }
    WindowGroup("Secondary", id: "signal-test") {
      Text("ATTACHREADY")
    }
  }
}
