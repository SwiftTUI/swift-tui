# SwiftTUI

**SwiftUI semantics, drawn in terminal cells.**

![Swift 6.4](https://img.shields.io/badge/Swift-6.4-F05138?logo=swift&logoColor=white)
![Status](https://img.shields.io/badge/status-alpha-DAA520)
![License](https://img.shields.io/badge/license-MIT-3DA639)

SwiftTUI applies SwiftUI's declarative programming model and APIs to the terminal.
You declare views; the framework handles reactivity, layout, and the terminal details on macOS, Linux, and Windows.

The framework's layers and its WebAssembly runner do not use `Foundation`. SwiftTUI apps can run in a browser with Canvas and an accessible semantic tree.

> [!important]
> **Breaking changes are in progress for 1.0.0.** New apps and apps upgrading
> to an alpha should use an exact version pin. The launcher resolves core automatically.
> Existing 0.27.0 apps can keep their current requirement.
> See the [alpha migration guide](docs/MIGRATION-1.0-alpha.md) for product ownership and supported versions.

[<img width="558" height="437" alt="Three clicks on Increment take the counter from 0 to 3, each sending a ripple across the terminal." src="docs/assets/counter-ripple.gif" />](https://swifttui.sh/webexample/)
<dl>
  <dt>
    Try it first
  </dt>
  <dd>
This is a real SwiftTUI app, compiled to WebAssembly and <a href="https://swifttui.sh/webexample/">running live</a>.<br />
The <a href="https://swifttui.sh">guided introduction</a> and <a href="https://swifttui.sh/docs/documentation/">API reference</a> are at <a href="https://swifttui.sh">SwiftTUI.sh</a>
</dd>
</dl>

**macOS compatibility for this alpha**

Use Swift 6.4.3 on macOS 26 or 27. Launcher `1.0.0-alpha.12` resolves
SwiftTUI Core `1.0.0-alpha.13` automatically. When upgrading, update
any direct core and companion package pins together and rebuild the app
and its tests. See the [migration guide](docs/MIGRATION-1.0-alpha.md).

**Optional authoring macros**

The default build skips SwiftSyntax and uses the `State` property wrapper.
To enable `@Entry`, `@Animatable`, `@AnimatableIgnored` and deferred private
`@State` defaults, add `traits: ["Macros"]` to your launcher dependency.
Keep `import SwiftTUI`. See the [manifest example](docs/MIGRATION-1.0-alpha.md#moving-from-launcher-alpha11).

## Interactive terminal prompts

Use an inline window for a short interaction at the shell cursor. In a
SwiftPM executable that depends on the `SwiftTUI` product, put this in
`PromptApp.swift`. Run it in an interactive macOS or Linux terminal.
Press Return to increment the counter and Escape to exit.

```swift
import SwiftTUI

@main
struct PromptApp: App {
  var body: some Scene {
    WindowGroup(id: "prompt") { CounterPrompt() }
      .terminalPlacement(.inline(rows: 3))
      .exitOnKey(.escape)
  }
}

struct CounterPrompt: View {
  @State private var count = 0

  var body: some View {
    Button("Count \(count)") { count += 1 }
  }
}
```

Choose one placement for the primary window per launch.

| Window modifier | Where the app draws |
| --- | --- |
| Omit it or use `.terminalPlacement(.fullScreen)` | The entire alternate screen. This is the default. |
| `.terminalPlacement(.bottom(rows: 6))` | The last six rows of the normal screen. |
| `.terminalPlacement(.inline(rows: 3))` | Three rows starting at the shell's insertion point. |

On an empty 80×24 terminal that reports its cursor, the inline prompt uses
rows 1–3. After a partial line it starts on the next line. Near the bottom
it scrolls to fit. On exit the shell gets the first reserved row back.
If the position is uncertain or the terminal resizes, the host takes fresh
rows at the bottom to protect shell text. A short terminal limits the row
count. Both prompt modes wait for 200 ms of quiet before repainting
during a resize. Earlier frames can stay visible or in scrollback, so
avoid secrets.

Try [inline-confirm](https://github.com/SwiftTUI/swift-tui-examples/tree/1.0.0-alpha.12/inline-confirm)
or the bottom-aligned [history picker](https://github.com/SwiftTUI/swift-tui-examples/tree/1.0.0-alpha.12/history-search).
The [terminal placement guide](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.13/docs/HOSTS-AND-PLATFORMS.md#terminal-placement)
covers exclusive output, shell integration, reader mode and browser companions.

## The counter

The terminal and browser demos share the same [counter view](https://github.com/SwiftTUI/swift-tui-counter-demo/tree/1.0.0-alpha.12/counter).

```swift
import SwiftTUI
import SwiftTUIEffects

struct CounterView: View {
  @State private var count = 0

  var body: some View {
    VStack(spacing: 1) {
      TextFigure("\(count)", font: .future)
      Button("Increment") {
        count += 1
      }
    }
    .padding(.horizontal, 6)
    .padding(.vertical, 3)
    .background(.background)
    .border(.tint, style: .heavy)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background(TileStyle(.checkerShade, foreground: .black.lightened(by: 0.3), background: .black))
    .feedbackEffect(.ripple, trigger: count)
  }
}
```

The terminal entry point imports `SwiftTUI`, which includes the `SwiftTUICLI` runner. The browser host runs the same view with `SwiftTUIWASI`.

```swift
import SwiftTUI

@main
struct CounterApp: App {
  var body: some Scene {
    WindowGroup("Counter") { CounterView() }
  }
}
```

`RenderOnce.print(CounterView(), width: 40)` renders the idle counter at 40 columns. With color off, it prints this frame.

```text
░▒░▒░▒░▒┏━━━━━━━━━━━━━━━━━━━━━┓▒░▒░▒░▒░▒
▒░▒░▒░▒░┃                     ┃░▒░▒░▒░▒░
░▒░▒░▒░▒┃                     ┃▒░▒░▒░▒░▒
▒░▒░▒░▒░┃         ┏━┓         ┃░▒░▒░▒░▒░
░▒░▒░▒░▒┃         ┃┃┃         ┃▒░▒░▒░▒░▒
▒░▒░▒░▒░┃         ┗━┛         ┃░▒░▒░▒░▒░
░▒░▒░▒░▒┃                     ┃▒░▒░▒░▒░▒
▒░▒░▒░▒░┃      Increment      ┃░▒░▒░▒░▒░
░▒░▒░▒░▒┃                     ┃▒░▒░▒░▒░▒
▒░▒░▒░▒░┃                     ┃░▒░▒░▒░▒░
░▒░▒░▒░▒┗━━━━━━━━━━━━━━━━━━━━━┛▒░▒░▒░▒░▒
```

Click Increment or press Space with the button focused. Each increment updates the figure and sends a ripple across the background. Ctrl-C quits and restores your shell.

### Run it

Use Swift 6.4.3 to build and run this alpha from the command line on
macOS 26 or 27, Linux, and Windows 10 1809+ ([swiftly](https://www.swift.org/swiftly/),
a current Xcode, or the [swift.org installer](https://www.swift.org/install/windows/)).
For the terminal counter, add both packages and their products, then run `swift run`:

```swift
// Package.swift
.package(url: "https://github.com/SwiftTUI/swift-tui.git", exact: "1.0.0-alpha.12"),
.package(url: "https://github.com/SwiftTUI/swift-tui-effects.git", exact: "1.0.0-alpha.12"),
// in your executable target:
.product(name: "SwiftTUI", package: "swift-tui"),
.product(name: "SwiftTUIEffects", package: "swift-tui-effects"),
```

Or clone [the demo's repo](https://github.com/SwiftTUI/swift-tui-counter-demo) and run its terminal target:  
```sh
git clone https://github.com/SwiftTUI/swift-tui-counter-demo
cd swift-tui-counter-demo
swift run --package-path counter counter
```

### Ship a smaller macOS tool

Compare `swift build -c release --product MyApp` with a separate Release build
using `-Xswiftc -Osize`. Keep `SwiftTUI` for the standard entry point and web
companion. A terminal-only app can use `SwiftTUICLI` and call
`TerminalRunner.run(Self.self)` from its own `main()`.
[Build a smaller macOS command-line app](Sources/SwiftTUI/SwiftTUI.docc/SmallerReleaseBuilds.md)
covers SwiftPM and Xcode, preserving symbols, signing a staged copy and
restoring the speed build.

### Check the Linux runtime

Both `SwiftTUI` and `SwiftTUICLI` use FoundationEssentials on Linux. The
default launcher embeds its browser assets, so a Linux package can omit
the duplicate SwiftPM browser bundle. Keep any custom asset directory.

If you ship Swift libraries with your app, check the final executable with
`ldd` on a trusted build. A plain counter and a counter using JSON from
`FoundationEssentials` both ran without full Foundation or ICU on arm64
and amd64 with Swift 6.4.3. An app or dependency importing `Foundation`
can bring those libraries back. Charts requires internationalization and
ICU for formatting. With a shared system runtime, count only the files
that your package installs.

### When something looks wrong

SwiftTUI reports a mistake to a log and not to the terminal that your app draws
on. `tail -F /tmp/swifttui/<binary>/latest.log` shows it.
[Where reports go](docs/DIAGNOSTICS.md) lists the destination of each host.

## Project index

| What | Where |
| --- | --- |
| **Primary repo**: build a terminal app | [`SwiftTUI/swift-tui`](https://github.com/SwiftTUI/swift-tui) |
| **Use the view and runtime libraries** | [`SwiftTUI/swift-tui-core`](https://github.com/SwiftTUI/swift-tui-core) |
| **Run the web demo, read the intro** | <https://swifttui.sh> |
| **Quick-start**: the Counter App demo | [`SwiftTUI/swift-tui-counter-demo`](https://github.com/SwiftTUI/swift-tui-counter-demo) |
| **Edit a document or build a composer** | [Text editing and keyboard shortcuts](docs/TEXT-EDITING.md) |
| **Read the documentation** | <https://swifttui.sh/docs/documentation/> |
| &nbsp; | &nbsp; |
| **Add feedback and ambient effects** | [`SwiftTUI/swift-tui-effects`](https://github.com/SwiftTUI/swift-tui-effects) |
| **Animate views as they appear and disappear** | [`SwiftTUI/swift-tui-transitions`](https://github.com/SwiftTUI/swift-tui-transitions) |
| **Add charts & dashboards** | [`SwiftTUI/swift-tui-charts`](https://github.com/SwiftTUI/swift-tui-charts) |
| **Embed terminal programs** | [`SwiftTUI/swift-tui-terminal-view`](https://github.com/SwiftTUI/swift-tui-terminal-view) |
| &nbsp; | &nbsp; |
| **Embed in a website** | [`SwiftTUI/swift-tui-web`](https://github.com/SwiftTUI/swift-tui-web) |
| **Examples**: demo apps across all host platforms | [`SwiftTUI/swift-tui-examples`](https://github.com/SwiftTUI/swift-tui-examples) |

## Why SwiftTUI

- **State in, screen out.** Views are a pure function of your app's state:
  change a value and the runtime recomputes layout and rewrites exactly the
  cells that changed.
- **Useful components, focus based navigation, open styles.** Buttons, text fields, pickers, sliders,
  scroll views, and charts, with a focus engine, tab traversal, keyboard
  chords. You compose behavior instead of hand-routing key events to widgets.
  Every one of the 28 control and presentation families is an open style
  protocol, so one modifier restyles a control, a subtree, or the whole app.
- **Drawing and motion.** Compose arcs, shape clips, compatible path morphs,
  layered images, and finite GIF playback. Animate state, numeric text, and
  matched geometry on the terminal grid, with reduced-motion support.
- **Scrolling workspaces.** Combine lazy sections and multiple data sources,
  nest scroll panes, and retain authored state across tab switches. Lists and
  tables provide selection, tall rows, and embedded controls.
- **The terminal, negotiated for you.** Truecolor, Kitty and Sixel images,
  OSC 8 hyperlinks, and mouse reporting are probed per session and degrade
  gracefully; one binary is correct in kitty, a bare SSH session, or CI. You
  write views, not escape codes.
- **Developer ergonomics** Your app compiles into a single fast executable with checked
  concurrency. Layout and state are type-checked at build time, and tests render frames
  as integer-cell rasters without a TTY.
- **Batteries included, accessible by default.** Default builds provide accessibility
  flags `--reduce-motion`, `--cursor-follows-focus`, and even `--web` for a browser view.
  Terminal conveniences like `--no-color`, and `--ascii` are similarly bundled.

## Contributing

[Open an issue](https://github.com/SwiftTUI/swift-tui/issues/new/choose) for
SwiftUI-style APIs you find missing or anything that gets in your way.

Small, well-scoped issues and pull requests are easiest to review. The repo
uses the pinned Swift 6.4.3 toolchain through `swiftly`: `swiftly run swift
test` for the unit tests. Read [CONTRIBUTING.md](CONTRIBUTING.md)  

Development happens on GitHub and [Discord](https://discord.gg/8j35kYDFxn).
Come ask questions, show what you are building, give feedback, or talk through a contribution.

## License

SwiftTUI is licensed under the MIT License (`MIT`). Vendored
third-party code under `Vendor/` keeps its own license and provenance notices.
See [LICENSE](LICENSE).

## Version compatibility

See the [compatibility policy](docs/COMPATIBILITY.md) for supported major lines,
independent dependency adoption, and experimental interfaces.
