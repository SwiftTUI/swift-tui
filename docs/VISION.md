# Vision

## What SwiftTUI is

SwiftTUI is a UI framework for the terminal that an iOS or macOS engineer can
pick up without relearning UI. You write `View` values with a declarative,
body-only, state-driven API. SwiftTUI resolves them through a typed rendering
pipeline. It presents the result as terminal text, a browser canvas, or a raster
surface inside a host application.

## The guiding principle: SwiftUI faithfulness

SwiftTUI mirrors SwiftUI's *shape*, not just its names. The goal is that
knowledge transfers: layout negotiation, modifier ordering, state identity,
focus, and animation behave the way a SwiftUI developer expects.

Concretely, faithfulness means:

- **Recursive layout negotiation.** A parent proposes a size, a child reports
  what it wants, the parent places it. Modifier order changes the result.
- **Graph-scoped state.** `@State`, `@Binding`, `@Environment`, `@FocusState`,
  and the repo-owned `@Bindable` keep their SwiftUI semantics. Unkeyed state is
  tied to structural position in the resolved graph. Explicit `.id(...)` and
  `ForEach` data identities can preserve a runtime owner across structural
  moves.
- **A body-only `View` protocol.** Authoring views never see the rendering
  pipeline. Lowering to primitives is internal.
- **Declarative composition.** `@ViewBuilder`, `ViewModifier`, presentation
  modifiers, and scenes compose the same way they do in SwiftUI.

Faithfulness is a *constraint*, not a veneer. When a literal desktop behavior
can degrade the terminal experience, SwiftTUI uses a terminal-native default.
The API shape stays SwiftUI-shaped. Thus, a developer only has to learn the
terminal reinterpretation.

## Deliberate terminal-native deviations

A SwiftUI-faithful surface still has to be a *good terminal framework*. SwiftTUI
makes a small number of intentional departures:

- **Tree-forward collections.** `List`, `OutlineGroup`, and `Table` lean toward
  structural, keyboard-first navigation rather than touch-scrolling ergonomics.
- **A continuous coordinate space over a cell grid.** Geometry, gestures, and
  drawing work in continuous cell coordinates (`Point`), distinct from the
  integer cell grid (`CellPoint`) the terminal actually addresses.
- **Terminal-program embedding as authored content.** A real child terminal
  program can be embedded in the view tree through `TerminalView`.
- **Restrained chrome.** Defaults favor low-noise output appropriate to a
  terminal rather than maximal decoration.

## Principled deviations

SwiftTUI omits `NavigationLink`, `NavigationSplitView` and `View.tabItem(_:)`,
and these omissions are principles, not gaps. Navigation state must stay
derivable from app data, and the app must be able to change it through that
data. Tab chrome stays structured value metadata rather than an arbitrary label
view tree.

The environment's `dismiss` action is not one of these omissions. A presentation
takes a Boolean or an optional binding that can be reset, and a navigation stack
takes a path. The action resets that binding, or removes the last value of the
path, so the state stays in the app's data.

## In scope today

- The SwiftUI-shaped authoring surface: containers, controls, layout, state,
  focus, gestures, animation, navigation, and presentation surfaces.
- A typed seven-phase render pipeline. Its layout and raster stages can run off
  the session, and a session can run off the main actor.
- The shipped host presentations and packaging boundaries recorded in the
  [platform notes](HOSTS-AND-PLATFORMS.md).
- A semantic accessibility substrate that feeds each consumer.
- Animated-image playback in the default `SwiftTUI` convenience product, with
  charts and terminal-program embedding as peer products.

## Out of scope today

- Pixel-precise, media-heavy layout. SwiftTUI targets the cell grid, with
  Braille and half-block subpixel tricks, not arbitrary pixel composition.
- A general retained navigation controller. Navigation is binding-driven.

## Where this leads

SwiftTUI is in public beta, and the next step is `1.0.0`.
[COMPATIBILITY.md](COMPATIBILITY.md) says which interfaces stay compatible until
then. The project does not document speculative roadmaps here.
