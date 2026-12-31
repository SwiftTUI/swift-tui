import SwiftTUI

// Regression fixture for `EntryPointLaunchTests`: an app that parses arguments
// and shows main-actor views.
//
// `SwiftTUICommand` implies `SendableMetatype`, so an `App` conformance that is
// isolated to the main actor does not satisfy `App where Self: SwiftTUICommand`.
// `main()` must still be unambiguous and must still launch the app.
@main
struct EntryPointFixtureMainActorCommand: @MainActor App, SwiftTUICommand {
  @OptionGroup var swiftTUIOptions: SwiftTUIOptions
  @Option var label = "none"

  @MainActor var body: some Scene {
    WindowGroup {
      LabelView(model: LabelModel(label: label))
    }
  }
}

@MainActor
final class LabelModel {
  var label: String

  init(label: String) { self.label = label }
}

@MainActor
struct LabelView: @MainActor View {
  let model: LabelModel

  var body: some View { Text("COMMANDISOLATIONOK label=\(model.label)") }
}
