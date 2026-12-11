import ArgumentParser
import SwiftTUIRuntime
import Testing

@testable import SwiftTUIArguments

/// An app that declares arguments and does not conform to `SwiftTUICommand`
/// compiles. These tests cover what the debug launch says about it.
/// `Scripts/check_entry_point_consumers.sh` launches such an app.
@MainActor
struct UnparsedArgumentsCheckTests {
  @Test("every argument wrapper is reported by its property name")
  func reportsEachDeclaredArgument() {
    #expect(
      declaredCommandLineArgumentNames(in: ForgottenCommandApp())
        == ["swiftTUIOptions", "widgets", "verbose", "name"])
  }

  @Test("an app without arguments reports none")
  func reportsNothingForPlainApp() {
    #expect(declaredCommandLineArgumentNames(in: UnparsedArgumentsPlainApp()).isEmpty)
  }

  @Test("the message names the app, its arguments and the conformance to add")
  func messageNamesTheFix() {
    let message = unparsedArgumentsDiagnosticMessage(
      appTypeName: "MyApp", argumentNames: ["widgets", "name"])
    #expect(message.contains("`MyApp` declares command-line arguments"))
    #expect(message.contains("`widgets`, `name`"))
    #expect(message.contains("struct MyApp: App, SwiftTUICommand {"))
  }
}

private struct ForgottenCommandApp: App {
  @OptionGroup var swiftTUIOptions: SwiftTUIOptions
  @Option var widgets: Int = 5
  @Flag var verbose = false
  @Argument var name: String = "n"
  var other = 1

  var body: some Scene {
    WindowGroup {
      EmptyView()
    }
  }
}

private struct UnparsedArgumentsPlainApp: App {
  var widgets = 5

  var body: some Scene {
    WindowGroup {
      EmptyView()
    }
  }
}
