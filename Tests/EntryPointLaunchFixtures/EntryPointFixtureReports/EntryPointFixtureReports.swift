import SwiftTUI

// Regression fixture for `EntryPointLaunchTests`: an app whose own code raises
// a runtime issue on the first frame. Two rows of its `ForEach` share an id.
// The launch test reads where the report goes, with standard error redirected
// and not. The runtime's exit key ends the app.
@main
struct EntryPointFixtureReports: App {
  var body: some Scene {
    WindowGroup {
      VStack {
        Text("ENTRYPOINTOK")
        ForEach(["same", "same"], id: \.self) { Text($0) }
      }
    }
  }
}
