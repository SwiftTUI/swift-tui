import ArgumentParser

// The debug check for an app that declares command-line arguments and does not
// conform to `SwiftTUICommand`.
//
// The compiler accepts such an app: swift-argument-parser's property wrappers
// need no conformance around them. Nothing then reads the command line into the
// properties, and the first read of one traps inside swift-argument-parser with
// a message that names neither the property nor the cause. The launch reports
// the mistake before the app's body can reach that read.

/// The property wrappers that only a parsed command can read.
private protocol CommandLineArgument {}
extension Argument: CommandLineArgument {}
extension Flag: CommandLineArgument {}
extension Option: CommandLineArgument {}
extension OptionGroup: CommandLineArgument {}

/// The names of the command-line arguments that `app` stores, in declaration
/// order.
package func declaredCommandLineArgumentNames(in app: Any) -> [String] {
  Mirror(reflecting: app).children.compactMap { child in
    guard child.value is any CommandLineArgument, let label = child.label else {
      return nil
    }
    // A property wrapper's storage carries the property's name behind one
    // underscore.
    return label.hasPrefix("_") ? String(label.dropFirst()) : label
  }
}

/// The text that a launch prints for an app that declares command-line
/// arguments and does not conform to `SwiftTUICommand`.
package func unparsedArgumentsDiagnosticMessage(
  appTypeName name: String,
  argumentNames: [String]
) -> String {
  """
  SwiftTUI: `\(name)` declares command-line arguments, but nothing parses them: \
  \(argumentNames.map { "`\($0)`" }.joined(separator: ", ")).

  An app that conforms to `App` alone has no arguments of its own. Reading one \
  of these properties stops the app. Conform to `SwiftTUICommand` as well:

      @main
      struct \(name): App, SwiftTUICommand {
        @OptionGroup var swiftTUIOptions: SwiftTUIOptions
        var body: some Scene { /* ... */ }
      }

  """
}

/// Stops the launch of an app that stores command-line arguments that nothing
/// parsed, with a message on standard error.
package func failIfArgumentsWereNotParsed(in app: Any) {
  let names = declaredCommandLineArgumentNames(in: app)
  guard !names.isEmpty else {
    return
  }
  failLaunch(
    withMessage: unparsedArgumentsDiagnosticMessage(
      appTypeName: String(describing: type(of: app)),
      argumentNames: names
    )
  )
}
