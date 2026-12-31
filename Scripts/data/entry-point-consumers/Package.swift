// swift-tools-version: 6.4

import PackageDescription

// Apps a third party could have written, one per way to launch a SwiftTUI app.
//
// `Scripts/check_entry_point_consumers.sh` copies this package out of the tree
// and builds each target against the checkout. It says which targets compile,
// which do not, and what each of the others proves. `swift build` on the whole
// package therefore fails.
//
// The framework is this checkout, three directories up. The script copies the
// package to a directory at the same depth, so the same literal path reaches
// the checkout from the copy.

// Most packages do not enable `MemberImportVisibility`. Without it a file can
// see members of modules that other files import, so the script builds every
// app with the feature off and on.
let consumerSwiftSettings: [SwiftSetting] =
  [.swiftLanguageMode(.v6)]
  + (Context.environment["ENTRY_POINT_MEMBER_IMPORT_VISIBILITY"] == "1"
    ? [.enableUpcomingFeature("MemberImportVisibility")] : [])

func app(_ name: String, products: String..., targets: String...) -> Target {
  .executableTarget(
    name: name,
    dependencies: targets.map { .target(name: $0) }
      + products.map {
        .product(
          name: $0,
          package: ["SwiftTUIRuntime", "SwiftTUIWASI", "SwiftTUIWebHost"].contains($0)
            ? "swift-tui-core" : "swift-tui")
      },
    swiftSettings: consumerSwiftSettings
  )
}

let package = Package(
  name: "EntryPointConsumers",
  platforms: [.macOS(.v15)],
  dependencies: [
    .package(url: "https://github.com/SwiftTUI/swift-tui-core.git", exact: "1.0.0-alpha.12"),
    .package(name: "swift-tui", path: "../../.."),
    // A consuming app can already depend on the oldest supported parser.
    .package(url: "https://github.com/apple/swift-argument-parser.git", exact: "1.7.0"),
  ],
  targets: [
    .target(
      name: "SharedScenes",
      dependencies: [.product(name: "SwiftTUIRuntime", package: "swift-tui-core")],
      swiftSettings: consumerSwiftSettings
    ),
    app("PlainApp", products: "SwiftTUI"),
    app("PromptApp", products: "SwiftTUI"),
    .executableTarget(
      name: "OptionsApp",
      dependencies: [
        .product(name: "SwiftTUI", package: "swift-tui"),
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
      ],
      swiftSettings: consumerSwiftSettings
    ),
    app(
      "PlainAppBesideHostProducts",
      products: "SwiftTUI", "SwiftTUIArguments", "SwiftTUICLI", "SwiftTUIRuntime", "SwiftTUIWASI",
      "SwiftTUIWebHost", "SwiftTUIWebHostCLI"),
    app(
      "OptionsAppBesideHostProducts",
      products: "SwiftTUI", "SwiftTUIArguments", "SwiftTUICLI", "SwiftTUIRuntime", "SwiftTUIWASI",
      "SwiftTUIWebHost", "SwiftTUIWebHostCLI"),
    app("AppFromLibrary", products: "SwiftTUI", targets: "SharedScenes"),
    app("SynchronousCall", products: "SwiftTUI"),
    app("ImportInAnotherFile", products: "SwiftTUI", "SwiftTUIRuntime"),
    app("RuntimeAtMain", products: "SwiftTUIRuntime"),
    app("ForgottenCommand", products: "SwiftTUI"),
    app("TerminalApp", products: "SwiftTUICLI"),
    app("TerminalOptionsApp", products: "SwiftTUICLI", "SwiftTUIArguments"),
    app("TerminalAtMain", products: "SwiftTUICLI"),
    app("TerminalOptionsWithoutRun", products: "SwiftTUICLI", "SwiftTUIArguments"),
    app("WebHostApp", products: "SwiftTUIWebHostCLI"),
    app("WebHostAtMain", products: "SwiftTUIWebHostCLI"),
    app("WASIApp", products: "SwiftTUIWASI"),
    app("WASIAtMain", products: "SwiftTUIWASI"),
  ]
)
