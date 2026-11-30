# SwiftTUI

**SwiftUI semantics, drawn in terminal cells.**

![Swift 6.4](https://img.shields.io/badge/Swift-6.4-F05138?logo=swift&logoColor=white)
![Status](https://img.shields.io/badge/status-beta-DAA520)
![License](https://img.shields.io/badge/license-MIT-3DA639)

SwiftTUI is a Swift framework for building terminal user interfaces on macOS,
Linux, and Windows. You write `View` types with `@State`, stacks, controls,
focus, gestures, and animation — the declarative model SwiftUI has proven — 
and the framework owns layout, input, drawing, and the terminal itself.

> [!important]
> **Public beta.** Supported public and ratified SPI contracts remain compatible throughout 0.x from 0.21.0. Breaking changes require 1.0.0.
> All changes are documented in the [CHANGELOG](https://github.com/SwiftTUI/swift-tui/blob/main/CHANGELOG.md).  
> Use `.upToNextMajor` for supported dependencies; see the [compatibility policy](docs/COMPATIBILITY.md).

[<img width="586" height="473" alt="counter-demo" src="https://github.com/user-attachments/assets/189867e4-9938-4735-88a0-81ef9b53ae40" />](https://swifttui.sh/webexample/)
<dl>
  <dt>
    Try it first
  </dt>
  <dd>
This is a real SwiftTUI app, compiled to WebAssembly and <a href="https://swifttui.sh/webexample/">running live</a>.<br />
The <a href="https://swifttui.sh">guided introduction</a> and <a href="https://swifttui.sh/docs/documentation/">API reference</a> are at <a href="https://swifttui.sh">SwiftTUI.sh</a>
</dd>
</dl>

## The counter

This is the app behind the live demo, without the demo's ripple animation
([full source](https://github.com/SwiftTUI/swift-tui-counter-demo/tree/main/counter)):


```swift
import SwiftTUI

struct CounterView: View {
  @State private var count = 0

  var body: some View {
    VStack(spacing: 1) {
      TextFigure("\(count)", font: .future)
        .frame(minWidth: 14, alignment: .center)
      Button("Increment") { count += 1 }
        .buttonStyle(.bordered)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

@main
struct CounterApp: App {
  var body: some Scene {
    WindowGroup("Counter") { CounterView() }
  }
}
```

Render a deterministic snapshot of a view at a chosen size. This is the
counter at 40 columns
(`RenderOnce.print(CounterView(), width: 40)`, color off):

```text
                  ┏━┓
                  ┃┃┃
                  ┗━┛

              ╭─────────╮
              │Increment│
              ╰─────────╯
```

Space activates the focused button and the figure redraws — only the cells
that changed. Ctrl-C quits and restores your shell.

### Run it

Any Swift 6.4+ toolchain builds and runs SwiftTUI apps from the command line on
macOS 15+, Linux, and Windows 10 1809+ ([swiftly](https://www.swift.org/swiftly/),
a current Xcode, or the [swift.org installer](https://www.swift.org/install/windows/)).
Add the package, depend on its `SwiftTUI` product, and `swift run`:

```swift
// Package.swift
.package(url: "https://github.com/SwiftTUI/swift-tui.git", .upToNextMajor(from: "0.26.0")),
// in your executable target:
.product(name: "SwiftTUI", package: "swift-tui"),
```

Or clone [the demo's repo](https://github.com/SwiftTUI/swift-tui-counter-demo) and run its terminal target:  
```sh
git clone https://github.com/SwiftTUI/swift-tui-counter-demo
cd swift-tui-counter-demo
swift run --package-path counter counter
```

## Why SwiftTUI
SwiftTUI applies SwiftUI's declarative programming model and APIs to the terminal.
You declare views; the framework handles reactivity, layout, and the terminal details on macOS, Linux, and Windows.

The framework is `Foundation` free and ships hosts to display 'terminal apps' on web and in macOS, iOS, and Android apps.
These hosts display and run the app natively — not through an emulated TTY. No `xterm.js`, no `libghostty`, etc.

## Project index

| What | Where |
| --- | --- |
| **Primary repo**: build a terminal app | [`SwiftTUI/swift-tui`](https://github.com/SwiftTUI/swift-tui) |
| **Run the web demo, read the intro** | <https://swifttui.sh> |
| **Quick-start**: the Counter App demo | [`SwiftTUI/swift-tui-counter-demo`](https://github.com/SwiftTUI/swift-tui-counter-demo) |
| **Read the documentation** | <https://swifttui.sh/docs/documentation/> |
| &nbsp; | &nbsp; |
| **Add feedback and ambient effects** | [`SwiftTUI/swift-tui-effects`](https://github.com/SwiftTUI/swift-tui-effects) |
| **Animate views as they appear and disappear** | [`SwiftTUI/swift-tui-transitions`](https://github.com/SwiftTUI/swift-tui-transitions) |
| **Add charts & dashboards** | [`SwiftTUI/swift-tui-charts`](https://github.com/SwiftTUI/swift-tui-charts) |
| **Embed terminal programs** | [`SwiftTUI/swift-tui-terminal-view`](https://github.com/SwiftTUI/swift-tui-terminal-view) |
| &nbsp; | &nbsp; |
| **Embed in a website** | [`SwiftTUI/swift-tui-web`](https://github.com/SwiftTUI/swift-tui-web) |
| **Embed in SwiftUI** (macOS · iOS) | [`SwiftTUI/swift-tui-swiftui`](https://github.com/SwiftTUI/swift-tui-swiftui) |
| **Embed in Android** | [`SwiftTUI/swift-tui-android`](https://github.com/SwiftTUI/swift-tui-android) |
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
