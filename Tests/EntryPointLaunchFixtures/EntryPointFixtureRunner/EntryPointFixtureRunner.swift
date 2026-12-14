import Foundation
import SwiftTUICLI

// Regression fixture for `EntryPointLaunchTests`: an app on the terminal
// product alone, whose `main` calls that product's runner. Its frame shows one
// setting that the environment selects. `SWIFTTUI_FIXTURE_COLLIDING_SCENES=1`
// gives two scenes one identifier, which the launch refuses.
@main
struct EntryPointFixtureRunner: App {
  var body: some Scene {
    WindowGroup("First", id: "first") { Marker() }
    WindowGroup("Second", id: Self.secondSceneID) { Text("SECOND") }
  }

  private static var secondSceneID: WindowIdentifier {
    let collides = ProcessInfo.processInfo.environment["SWIFTTUI_FIXTURE_COLLIDING_SCENES"] == "1"
    return collides ? "first" : "second"
  }

  static func main() async {
    await TerminalRunner.run(Self.self)
  }
}

private struct Marker: View {
  @Environment(\.accessibilityReduceMotion) private var reducesMotion

  var body: some View {
    let flag = CommandLine.arguments.dropFirst().contains("--no-color") ? " app-read-flag" : ""
    Text("ENTRYPOINTOK\(flag) motion=\(reducesMotion ? "reduced" : "full")").foregroundStyle(.red)
  }
}
