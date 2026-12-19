# Build a smaller macOS command-line app

Compare two Release builds of the same app, keep matching debug symbols, and test the files you intend to ship.

Start with the launcher you already use. Size optimization works with either entry point. Keep the same dependencies, architecture, deployment target and features when comparing compiler settings. Use Swift 6.4.3 on macOS 26 or 27 for the current alpha.

## Choose an entry point

| Your app needs | Product and import | Entry point |
| --- | --- | --- |
| Standard options, browser launch or a web companion | `SwiftTUI` | Put `@main` on your `App`. The launcher supplies `main()`. |
| Terminal sessions and runner verbs, with no web host | `SwiftTUICLI` | Supply `main()` and call `TerminalRunner.run(Self.self)`. |

For a terminal-only app, replace the executable target's launcher dependency with
`.product(name: "SwiftTUICLI", package: "swift-tui")`. Keep the package requirement unchanged.

```swift
import SwiftTUICLI

@main
struct MyApp: App {
  static func main() async { await TerminalRunner.run(Self.self) }

  var body: some Scene {
    WindowGroup { Text("Ready") }
  }
}
```

This overload reads runner verbs and environment settings. It leaves options such as
`--no-color` to your app. If you parse your own options, pass a
`RuntimeConfiguration` to the throwing `run(_:configuration:)` overload.
Requesting web mode there without a web host fails. Argument Parser remains a
dependency. To restore the standard launcher, switch the product and import back
to `SwiftTUI` and remove the explicit `main()`. Check that another dependency
hasn't brought the web host back into a terminal-only build.

## Compare Swift Package Manager builds

Run this in Bash in your app package. Replace `MyApp` with the executable product name.
Commit or retain `Package.resolved` so both builds use the same revisions.

```bash
set -euo pipefail
product=MyApp
work=$(mktemp -d)
build() {
  local profile=$1
  shift
  local args=(-c release --product "$product" --scratch-path "$work/$profile" "$@")
  swift build "${args[@]}" -v >"$work/$profile.log" 2>&1 || return 1
  swift build "${args[@]}" --show-bin-path
}
speed=$(build speed)
size=$(build size -Xswiftc -Osize)
printf 'Build logs and products are in %s\n' "$work"
```

Check the Swift compiler commands in both logs for your app, `SwiftTUIViews` and
`SwiftTUIRuntime`. The last optimization argument should change from `-O` to
`-Osize`. Check for `-whole-module-optimization` or `-wmo` and for
`-dead_strip` on the final link. The command-line override can affect every Swift
dependency in this build. Leave Debug, tests and the package manifest unchanged.

## Stage each macOS executable

Keep the build products intact. For a standalone executable, strip a separate
copy and sign it last. Full stripping can break callbacks looked up by name,
even if the link preserved them. Skip full stripping when the export surface
is unknown or the app needs those callbacks. These commands use an ad hoc signature for local testing.
Use your normal distribution identity and release process before delivery.

```bash
stage() {
  local bin=$1 dest=$2
  local raw="$bin/$product" symbols="$bin/$product.dSYM"
  test -d "$symbols" || dsymutil "$raw" -o "$symbols"
  mkdir "$dest"
  for bundle in "$bin"/*.bundle; do
    if test -d "$bundle"; then ditto "$bundle" "$dest/$(basename "$bundle")"; fi
  done
  strip -o "$dest/$product" "$raw"
  codesign --force --sign - "$dest/$product"
  codesign --verify --strict "$dest/$product"
  dwarfdump --uuid "$symbols" "$dest/$product"
  wc -c "$dest/$product"
}
stage "$speed" "$work/speed-package"
stage "$size" "$work/size-package"
```

Match the UUID and architecture for **each** slice. Keep the matching dSYM
privately. Verify it has compile units and test a known failure in a disposable
build. Use the image load address and program counter from the same crash report
with `atos -arch arm64 -o "$size/$product.dSYM/Contents/Resources/DWARF/$product" -l "$loadAddress" "$pc"`.
Substitute the crashed architecture. Confirm the function, source file and line.

Run both packaged copies from outside the build tree. Check startup, editing
latency, keyboard and mouse input, quitting and terminal restoration. For the
full launcher, also open the web companion and check its resources. Count the
executable, required bundles and any private runtimes once each. Compare the
compressed downloads separately. Keep debug symbols outside that total.

To return to speed optimization in a fresh directory, run
`swift build -c release --product "$product" --scratch-path "$(mktemp -d)"`
and repeat packaging and verification.

## Configure Xcode Release

For a macOS tool target, assign a configuration file only to its Release
configuration. These settings scope the change to that target.

```text
SWIFT_OPTIMIZATION_LEVEL = -Osize
SWIFT_COMPILATION_MODE = wholemodule
DEAD_CODE_STRIPPING = YES
DEBUG_INFORMATION_FORMAT = dwarf-with-dsym
STRIP_INSTALLED_PRODUCT = YES
STRIP_STYLE = all
```

To include Swift package dependencies, use a scheme-wide override for a
separate Release archive. Replace the project and scheme names.

```bash
xcodebuild -project MyApp.xcodeproj -scheme MyApp -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$work/derived" \
  -archivePath "$work/MyApp.xcarchive" SWIFT_OPTIMIZATION_LEVEL=-Osize \
  SWIFT_COMPILATION_MODE=wholemodule archive
```

The override also reaches unrelated Swift targets in that scheme. Check the
build log, the installed executable under the archive's `Products` directory
and the dSYMs. A normal Build can retain symbols even when Archive strips the
installed copy. Ensure the tool has an install path and `SKIP_INSTALL = NO`.
Stage any required package bundles alongside the installed tool.
Xcode can leave the browser bundle outside the archive. Look for it under
`Build/Intermediates.noindex/ArchiveIntermediates/<scheme>/BuildProductsPath/Release`
in the same Derived Data directory. Copy the bundle with `ditto` and verify
the packaged launcher with `--web --no-open`.

## Troubleshoot a surprising result

| Symptom | Check |
| --- | --- |
| Little change after enabling size optimization | Inspect the final compiler flag for Views and Runtime. An app-only setting can leave dependencies at speed optimization. |
| Old binary or inconsistent results | Use fresh scratch or Derived Data directories. Pass the same arguments to `--show-bin-path` and compare locks. |
| Unexpected dependencies | Check `swift package show-dependencies`, the final link and `otool -L`. Look for an umbrella import in another target. |
| Browser assets missing | Copy the complete resource bundle and test the packaged app away from the build directory. |
| Large raw executable | Check the matching dSYM first. Compare stripped copies made with the same policy. |
| Slower interactions | Repeat the same workload on a quiet machine and keep the speed build if it performs better. |

## Other platforms

The stripping and signing commands above apply only to standalone macOS
executables. Libraries, plug-in hosts and hot reload can require exported
symbols. Linux installations may supply or bundle Swift and Foundation shared
libraries. On Windows, account for the required DLLs and retain matching debug
files. For browser delivery, measure the compressed WebAssembly, JavaScript,
manifest and assets with the browser build tools.
