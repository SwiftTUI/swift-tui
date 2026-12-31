// swift-tools-version: 6.4
// The swift-tools-version declares the minimum version of Swift required to build this package.

import Foundation
import PackageDescription

let explicitPlatforms = ProcessInfo.processInfo.environment["DISABLE_EXPLICIT_PLATFORMS"] != "1"

// Warnings-as-errors is opt-in (`SWIFTTUI_WARNINGS_AS_ERRORS=1`), not
// unconditional, and the reason is that `.treatAllWarnings(as: .error)` leaks
// into other people's builds.
//
// SE-0480 specifies that warning-control settings are stripped for targets a
// package consumes as a dependency. Two holes make that unsafe to lean on:
//
//   * The stripping does not cover `path:` dependencies, which SwiftPM treats
//     as local rather than remote. Verified on Swift 6.3.1: a consumer with a
//     `path:` dependency inherits `-warnings-as-errors` and fails on the
//     dependency's warnings. `path:` is exactly how this repo's coordination
//     overlay consumes swift-tui, and how Xcode's "Add Local Package…" does.
//     Unconditionally, every swift-tui warning would become a hard build
//     failure in those builds, for code the consumer cannot edit.
//   * Even for tagged dependencies the stripping has shipped broken: the
//     substituted `-suppress-warnings` collided with `-warnings-as-errors` as
//     `error: conflicting options '-warnings-as-errors' and
//     '-suppress-warnings'` (swiftlang/swift-package-manager#9517, reported
//     against Swift 6.3.0 and fixed only in March 2026 snapshots). Consumers
//     on a slightly older toolchain than ours would not build at all.
//
// Gating on an environment variable keeps the policy where it belongs: on for
// the repo gate (Scripts/test_all.sh) and CI, off for every consumer and for a
// plain `swift build`. New warnings fail the gate; nobody downstream inherits
// the policy, and a future toolchain's new diagnostics cannot break consumers.
let warningsAsErrors = ProcessInfo.processInfo.environment["SWIFTTUI_WARNINGS_AS_ERRORS"] == "1"

let warningSwiftSettings: [PackageDescription.SwiftSetting] =
  warningsAsErrors ? [.treatAllWarnings(as: .error)] : []

let warningCSettings: [PackageDescription.CSetting] =
  warningsAsErrors ? [.treatAllWarnings(as: .error)] : []

let packagePlatforms: [SupportedPlatform]? = {
  if !explicitPlatforms {
    return nil
  }

  return [
    .macOS(.v15),
    .iOS(.v18),
  ]
}()

let packageDependencies: [Package.Dependency] = [
  .package(
    url: "https://github.com/swiftlang/swift-docc-plugin.git",
    from: "1.5.0"
  ),
  .package(url: "https://github.com/SwiftTUI/swift-tui-core.git", exact: "1.0.0-alpha.11"),
  .package(
    url: "https://github.com/apple/swift-argument-parser.git",
    // Re-exported by SwiftTUIArguments. The OptionsApp fixture builds at this floor.
    from: "1.7.0"
  ),
]

func swiftSettings(_ settings: PackageDescription.SwiftSetting...) -> [PackageDescription
  .SwiftSetting]
{
  [
    .swiftLanguageMode(.v6),
    .strictMemorySafety(),
    .defaultIsolation(.none),
    .enableUpcomingFeature("ExistentialAny"),
    .enableUpcomingFeature("ImmutableWeakCaptures"),
    .enableUpcomingFeature("InternalImportsByDefault"),
    .enableUpcomingFeature("MemberImportVisibility"),
    .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
  ] + warningSwiftSettings + settings
}

let packageProducts: [Product] = [
  .executable(name: "swifttui-dev", targets: ["SwiftTUIDev"]),
  .library(name: "SwiftTUI", targets: ["SwiftTUI"]),
  .library(name: "SwiftTUIArguments", targets: ["SwiftTUIArguments"]),
  .library(name: "SwiftTUICLI", targets: ["SwiftTUICLI"]),
  .library(name: "SwiftTUIWebHostCLI", targets: ["SwiftTUIWebHostCLI"]),
]

let package = Package(
  name: "swift-tui",
  platforms: packagePlatforms,
  products: packageProducts,
  dependencies: packageDependencies,
  targets: [
    .executableTarget(
      name: "SwiftTUIDev",
      dependencies: [.product(name: "SwiftTUIRuntime", package: "swift-tui-core")],
      path: "Tools/SwiftTUIDev",
      swiftSettings: swiftSettings()
    ),
    .target(
      name: "SwiftTUI",
      dependencies: [
        .product(name: "SwiftTUIAnimatedImage", package: "swift-tui-core"),
        "SwiftTUIArguments",
        .product(name: "SwiftTUIRuntime", package: "swift-tui-core"),
        "SwiftTUITerminalCLI",
        // Native app launch includes the bundled loopback browser companion.
        .target(
          name: "SwiftTUIWebHostCLI",
          condition: .when(platforms: [.macOS, .macCatalyst, .iOS, .linux, .windows])
        ),
      ],
      path: "Sources/SwiftTUI",
      swiftSettings: swiftSettings()
    ),
    .target(
      name: "SwiftTUIArguments",
      dependencies: [
        .product(name: "SwiftTUIRuntime", package: "swift-tui-core"),
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
      ],
      path: "Platforms/Arguments/Sources/SwiftTUIArguments",
      swiftSettings: swiftSettings()
    ),
    .target(
      name: "CEntryPointImageLocator",
      path: "Tests/CEntryPointImageLocator",
      cSettings: warningCSettings,
      linkerSettings: [
        .linkedLibrary("dl", .when(platforms: [.linux]))
      ]
    ),
    .target(
      name: "SwiftTUITerminalCLI",
      dependencies: [
        .product(name: "SwiftTUIRuntime", package: "swift-tui-core"),
        "SwiftTUIArguments",
        .product(name: "SwiftTUITerminalHost", package: "swift-tui-core"),
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
      ],
      path: "Platforms/CLI/Sources/SwiftTUITerminalCLI",
      swiftSettings: swiftSettings()
    ),
    .target(
      name: "SwiftTUICLI",
      dependencies: [
        "SwiftTUITerminalCLI",
        .product(name: "SwiftTUITerminalHost", package: "swift-tui-core"),
      ],
      path: "Platforms/CLI/Sources/SwiftTUICLI",
      swiftSettings: swiftSettings()
    ),
    .target(
      name: "SwiftTUIWebHostCLI",
      dependencies: [
        .product(name: "SwiftTUIRuntime", package: "swift-tui-core"),
        // Stage 2.4 of the Windows plan: the web-host runner needs only the
        // portable launch half, not the PTY-bound attach subsystem.
        "SwiftTUITerminalCLI",
        "SwiftTUIArguments",
        .product(name: "SwiftTUIWebHost", package: "swift-tui-core"),
      ],
      path: "Platforms/WebHost/Sources/SwiftTUIWebHostCLI",
      swiftSettings: swiftSettings()
    ),
    .executableTarget(
      name: "EntryPointFixtureAtMain",
      dependencies: ["SwiftTUI"],
      path: "Tests/EntryPointLaunchFixtures/EntryPointFixtureAtMain",
      swiftSettings: swiftSettings()
    ),
    .executableTarget(
      name: "EntryPointFixtureBare",
      dependencies: ["SwiftTUI"],
      path: "Tests/EntryPointLaunchFixtures/EntryPointFixtureBare",
      swiftSettings: swiftSettings()
    ),
    .executableTarget(
      name: "EntryPointFixtureVerbDispatch",
      dependencies: ["SwiftTUI"],
      path: "Tests/EntryPointLaunchFixtures/EntryPointFixtureVerbDispatch",
      swiftSettings: swiftSettings()
    ),
    .executableTarget(
      name: "EntryPointFixtureReports",
      dependencies: ["SwiftTUI"],
      path: "Tests/EntryPointLaunchFixtures/EntryPointFixtureReports",
      swiftSettings: swiftSettings()
    ),
    // Both isolation fixtures keep the settings of the app they stand for, so
    // they do not take `swiftSettings()`.
    .executableTarget(
      name: "EntryPointFixtureMainActorIsolation",
      dependencies: ["SwiftTUI"],
      path: "Tests/EntryPointLaunchFixtures/EntryPointFixtureMainActorIsolation",
      swiftSettings: [.swiftLanguageMode(.v6)] + warningSwiftSettings
    ),
    .executableTarget(
      name: "EntryPointFixtureMainActorDefault",
      dependencies: ["SwiftTUI"],
      path: "Tests/EntryPointLaunchFixtures/EntryPointFixtureMainActorDefault",
      swiftSettings: [
        .swiftLanguageMode(.v6),
        .defaultIsolation(MainActor.self),
        .enableUpcomingFeature("ApproachableConcurrency"),
      ] + warningSwiftSettings
    ),
    .executableTarget(
      name: "EntryPointFixtureMainActorCommand",
      dependencies: ["SwiftTUI"],
      path: "Tests/EntryPointLaunchFixtures/EntryPointFixtureMainActorCommand",
      swiftSettings: [.swiftLanguageMode(.v6)] + warningSwiftSettings
    ),
    .executableTarget(
      name: "EntryPointFixtureRunner",
      dependencies: ["SwiftTUICLI"],
      path: "Tests/EntryPointLaunchFixtures/EntryPointFixtureRunner",
      swiftSettings: swiftSettings()
    ),
    .testTarget(
      name: "SwiftTUIArgumentsTests",
      dependencies: [
        "SwiftTUI",
        "SwiftTUIArguments",
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
      ],
      path: "Platforms/Arguments/Tests/SwiftTUIArgumentsTests",
      // Compiled under the consumer default: `swift package init` (Swift 6.4)
      // enables ApproachableConcurrency, whose InferIsolatedConformances member
      // once broke every `@MainActor` App's ParsableArguments conformance
      // (swift-tui#6). Every command fixture in this target exercises that
      // configuration; ApproachableConcurrencyConformanceTests guards the
      // setting with `#error` so it cannot be dropped silently.
      swiftSettings: swiftSettings(.enableUpcomingFeature("ApproachableConcurrency"))
    ),
    .testTarget(
      name: "SwiftTUICLITests",
      dependencies: [
        "SwiftTUI",
        "SwiftTUIArguments",
        "SwiftTUICLI",
        "SwiftTUITerminalCLI",
        .product(name: "SwiftTUITerminalHost", package: "swift-tui-core"),
        .product(name: "SwiftTUITestSupport", package: "swift-tui-core"),
        .product(name: "SwiftTUIRuntime", package: "swift-tui-core"),
      ],
      path: "Platforms/CLI/Tests/SwiftTUICLITests",
      swiftSettings: swiftSettings()
    ),
    .testTarget(
      name: "EntryPointLaunchTests",
      dependencies: [
        .product(name: "SwiftTUITestSupport", package: "swift-tui-core"),
        "SwiftTUIArguments",
        .product(name: "SwiftTUIRuntime", package: "swift-tui-core"),
        .product(
          name: "SwiftTUIPTYPrimitives", package: "swift-tui-core",
          condition: .when(platforms: [.macOS, .macCatalyst, .iOS, .linux])
        ),
        "CEntryPointImageLocator",
        // The EntryPointFixture* executables are deliberately NOT
        // dependencies. Depending on an executable target links its `main`
        // into the package test runner, and under `-c release` a fixture's
        // entry point wins the binary's `_main` — every
        // `swift test -c release` then launches the fixture CLI instead of
        // the test runner (found by the release soundness lane, F05). The
        // suite locates the fixture binaries on disk; the gate builds them
        // explicitly first (Scripts/test_all.sh, "Build entry-point launch
        // fixtures").
      ],
      path: "Tests/EntryPointLaunchTests",
      swiftSettings: swiftSettings()
    ),
    .testTarget(
      name: "SwiftTUIWebHostIntegrationTests",
      dependencies: [
        "SwiftTUI",
        .product(name: "SwiftTUIRuntime", package: "swift-tui-core"),
        "SwiftTUICLI",
        .product(name: "SwiftTUIWebHost", package: "swift-tui-core"),
        "SwiftTUIWebHostCLI",
      ],
      path: "Platforms/WebHost/Tests/SwiftTUIWebHostTests",
      swiftSettings: swiftSettings()
    ),
    .testTarget(
      name: "SwiftTUIImportTests",
      dependencies: [
        "SwiftTUI", .product(name: "SwiftTUIRuntime", package: "swift-tui-core"),
        .product(name: "ArgumentParser", package: "swift-argument-parser"),
      ],
      path: "Tests/SwiftTUIRuntimeTests",
      swiftSettings: swiftSettings()
    ),
  ]
)
