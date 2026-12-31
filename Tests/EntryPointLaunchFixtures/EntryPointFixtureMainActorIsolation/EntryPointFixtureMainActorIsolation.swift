import SwiftTUI

// Regression fixture for `EntryPointLaunchTests`: `App` is nonisolated, so an
// `@main` app gets its main-actor isolation from the explicitly `@MainActor`
// entry point alone, not from the protocol.
//
// This target is built WITHOUT a default isolation setting and WITHOUT
// `NonisolatedNonsendingByDefault` (see Package.swift), like a plain
// `swift package init` app. Each check traps (release builds included) when
// the app is constructed, its scene evaluated, or a view body evaluated off
// the main actor. The launch test asserts the marker renders.
@main
struct EntryPointFixtureMainActorIsolation: App {
  init() {
    MainActor.preconditionIsolated("App.main() must construct the app on the main actor")
  }

  var body: some Scene {
    MainActor.preconditionIsolated("scene evaluation must run on the main actor")
    return WindowGroup {
      IsolationProbe()
    }
  }
}

struct IsolationProbe: View {
  var body: some View {
    MainActor.preconditionIsolated("a main-actor app's view bodies must run on the main actor")
    return Text("ISOLATIONOK")
  }
}
