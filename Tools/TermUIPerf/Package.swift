// swift-tools-version: 6.4

import PackageDescription

let package = Package(
  name: "termui-perf",
  platforms: [
    .macOS(.v15),
    .iOS(.v18),
  ],
  products: [
    .executable(
      name: "termui-perf",
      targets: ["TermUIPerf"]
    )
  ],
  dependencies: [
    .package(url: "https://github.com/SwiftTUI/swift-tui-core.git", exact: "1.0.0-alpha.12"),
    .package(name: "swift-tui", path: "../.."),
  ],
  targets: [
    .executableTarget(
      name: "TermUIPerf",
      dependencies: [
        .product(name: "SwiftTUI", package: "swift-tui"),
        .product(name: "SwiftTUIProfiling", package: "swift-tui-core"),
        .product(name: "SwiftTUIRuntime", package: "swift-tui-core"),
      ]
    ),
    .testTarget(
      name: "TermUIPerfTests",
      dependencies: [
        "TermUIPerf",
        .product(name: "SwiftTUI", package: "swift-tui"),
        .product(name: "SwiftTUIRuntime", package: "swift-tui-core"),
      ]
    ),
  ]
)
