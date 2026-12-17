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
    if let mode = ProcessInfo.processInfo.environment["SWIFTTUI_FIXTURE_EDITOR"] {
      EditingJourneyFixture(classic: mode == "classic", composer: mode == "literal")
    } else {
      Text("ENTRYPOINTOK\(flag) motion=\(reducesMotion ? "reduced" : "full")").foregroundStyle(.red)
    }
  }
}

/// Publishes the source and the two directed endpoints independently of
/// the text editor's drawing so a PTY can check both rendering and edits.
private struct EditingJourneyFixture: View {
  let classic: Bool
  let composer: Bool
  @State private var submits = 0
  @State private var document = "abcdef"
  @State private var selection: TextEditorSelection? = .init(anchor: 2, head: 2)
  @State private var next = ""

  var body: some View {
    let map: TextEditingKeymap = classic ? .classic : .terminal
    let visible = document.replacingOccurrences(of: "\n", with: "|")
    let anchor = selection?.anchor ?? -1
    let head = selection?.head ?? -1
    let side = selection?.headAffinity == .upstream ? "up" : "down"
    VStack(alignment: .leading, spacing: 0) {
      TextEditor(text: $document, selection: $selection)
        .textEditingKeymap(composer ? map.binding(.return, to: .submit) : map)
        .onSubmit { submits += 1 }
        .textEditorOptions(.init(showsWrapMarkers: false))
        .textEditorStyle(.plain)
        .frame(width: 4, height: 3)
      TextField("", text: $next).textFieldStyle(.plain)
      Text("DOC[\(visible)] RANGE[\(anchor),\(head),\(side)] NEXT[\(next)] SEND[\(submits)]")
    }
  }
}
