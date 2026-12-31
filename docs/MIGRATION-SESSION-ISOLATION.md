# Migrating to caller-chosen session isolation

SwiftTUI no longer requires the main actor. The caller chooses the isolation a
session runs on, so one process can run several terminal sessions on different
actors or executors at the same time, for example one for each SSH connection.

## What changes

| Before | After |
|---|---|
| `View`, `Scene` and `App` are `@MainActor` protocols | They are nonisolated. A view can still be `@MainActor`. |
| The engine and state types are bound to the main actor | They are confined to the isolation of their session, and are not `Sendable`. |
| `App.main()` is the only way to run an app | There are three ways, listed below. |

`App.main()` stays `@MainActor`, and so do the runners of the CLI, WebHost and
WASI products. The app, its scenes and its views still run on the main actor.

## Entry points

1. `App.main()` runs the app on the main actor.
2. `App.run(on:configuration:)` runs an app that conforms to `SendableMetatype`
   on a `SerialExecutor` you supply. A `@MainActor` view anywhere in its tree is
   a compile error.
3. `TerminalSession { scene }` with `run(on:)` embeds a session in a server or a
   test, on whichever actor calls it.

## Apps and views

A plain `struct MyApp: App` needs no change, with or without a default
isolation in its module. If its module has no default isolation and its views
are marked `@MainActor View`, mark the app the same way:
`struct MyApp: @MainActor App` with a `@MainActor var body`.

Choose one of these for a view that reads or writes `@MainActor` state:

- Set `.defaultIsolation(MainActor.self)` for the target. Conformances to `View`
  are then inferred main-actor isolated.
- Enable the `InferIsolatedConformances` upcoming feature.
- Write the conformance as `@MainActor struct V: @MainActor View`.

Without one of these, the compiler reports `main actor-isolated property ... can
not be mutated from a nonisolated context`.

`Animatable`, `Shape` and `Transition` refine `Sendable`, so their conformances
cannot be isolated. Leave `Animatable` unmarked beside a marked `View`:
`@MainActor struct Gauge: @MainActor View, Animatable`, with a `nonisolated var
animatableData`. A `Shape` or a `Transition` is nonisolated, and so is every
modifier that a transition applies.

### View libraries

Keep a library of views nonisolated, so that its views work in every session.
Remove `@MainActor` from its helper functions and its view closures instead of
setting `.defaultIsolation(MainActor.self)`, which binds its views to the main
actor. A view that conforms to `Animatable` is `Sendable`, so a closure that it
stores is `@Sendable`. Capture the values that the closure needs, not `self`:
`{ [value, total] sample in ... }`.

In a target that does set main-actor default isolation, mark model types and
custom `EnvironmentValues` keys and properties `nonisolated`. Otherwise
`@Environment(\.customValue)` reports that its key path is not `Sendable`.

### Types named `TerminalSession`

Core now exports `TerminalSession`. If a module also imports another type with
that name, such as the terminal view package, write the module name before it.

### Apps that conform to `SwiftTUICommand`

`SwiftTUICommand` refines the protocols of swift-argument-parser, which require
`SendableMetatype`. The compiler therefore never infers a main-actor `App`
conformance for such a type, not even with `.defaultIsolation(MainActor.self)`.
If its `body` uses main-actor views, write the isolation:

```swift
@main
struct MyApp: @MainActor App, SwiftTUICommand {
  @OptionGroup var swiftTUIOptions: SwiftTUIOptions

  @MainActor var body: some Scene { WindowGroup { RootView() } }
}
```

## Closures

Closures passed to `Button`, `onKeyPress`, `onChange`, `task`, `sheet`,
gestures and key commands are plain closures. They inherit the isolation of the
surrounding `body` instead of being `@MainActor @Sendable`. Most call sites
compile unchanged. Edit these:

- Remove `@MainActor in` from a `task` closure of a nonisolated view. The body
  of the task already runs on the session.
  If the task calls a `@MainActor` method of the view, mark the view as above.
- Mark a helper in a `View` extension, or a type that conforms to
  `KeyCommands`, `@MainActor` if it uses main-actor state.
- Declare the value of a custom `FocusedValueKey` as `() -> Void` instead of
  `@MainActor @Sendable () -> Void`.
- Mark a sink passed to `RuntimeIssueSink` for the isolation it needs. Its
  closures are `@Sendable` and name no actor.

`task` bodies are child tasks of the session's run. The end of a run cancels
them and waits for them. A hosted scene session still stops without waiting; its
host waits with `stopAndWaitForViewTasks()`.

## Values that are no longer `Sendable`

`FocusedValues`, `Transaction`, `KeyCommand`, `KeyCommandSet`, the style
protocols with their `Any*Style` erasures, and the style configurations can hold
closures and state of one session, so they are not `Sendable`.
`FocusedValueKey.Value` no longer has to be `Sendable`.

`ClipboardWriteAction`, `OpenLinkAction` and `ToolbarItemConfig` stay `Sendable`.
So does `DismissAction`. They hold their action by a handle into the session that
built them. A view can keep one and call it later from any work on the actor
that runs the session. Elsewhere the call does nothing, and the clipboard and
link actions return `false`. The call takes the caller's isolation as a defaulted
parameter, so `dismiss()` compiles unchanged. A reference to the method itself,
such as `action: dismiss.callAsFunction`, becomes `action: { dismiss() }`.

The methods of `TextEditorActions` follow the same rule. Its `commands` is a
property and cannot take the caller's isolation, so it is empty outside a view
and the actions of a view.

A custom style belongs to the session, or the thread, that wraps it in its
`Any*Style`. Reading it elsewhere traps. Build the views that use one inside the
`TerminalSession` closure, not before it. In tests, do not build
`AnyTabViewStyle(MyStyle())` in the `arguments:` of a parameterized test.
Built-in styles are not affected.

## Running a session yourself

```swift
actor ConnectionHandler {
  func serve(transport: some TerminalTransport) async throws {
    let session = TerminalSession {
      WindowGroup { RootView() }
    }
    switch try await session.run(on: transport) {
    case .dismissed:
      break  // Call run(on:) again to continue with the same state.
    case .terminated:
      break  // The session is over.
    }
  }
}
```

A `TerminalSession` belongs to the isolation of the code that creates it. It
cannot leave that isolation. Create it where it runs, and do not pass
`isolation:` yourself. To stop a session, cancel the task that calls `run(on:)`.

`StreamTransport` connects a session to bytes that you carry:

```swift
let (transport, input) = StreamTransport.makeStream(
  initialSize: CellSize(width: 80, height: 24),
  capabilities: .previewASCII,
  write: { bytes in try await channel.write(bytes) }
)
```

Send events with `await input.send(...)` from any isolation, and call
`input.finish()` at the end of the input. `StandardIOTransport` drives the
terminal of the process.

`@Environment(\.dismissSession)` ends the current run with `.dismissed` and keeps
the state of the session. One terminal can use it to switch between sessions.

### Frame tails

`SessionConfiguration.frameTail` says where the layout and drawing of a frame run:

| Policy | Meaning |
|---|---|
| `.inline` | On the session. This is the default on WASI. |
| `.adaptive(inlineBelow:)` | Small frames on the session, larger ones on the shared pool. |
| `.pool(executor)` | On the `TaskExecutor` you supply. The default is `FrameTailPolicy.sharedPool`. |

## Running an app off the main actor

```swift
@main
struct Server: App, SendableMetatype {
  var body: some Scene { WindowGroup { RootView() } }

  static func main() async throws {
    _ = try await Self.run(on: DedicatedThreadExecutor())
  }
}
```

`DedicatedThreadExecutor` owns one thread. It is available on POSIX platforms.
You do not need it to keep a session's state together: `task` bodies and code
after an `await` find their own session on every executor.

## Type erasers

A type eraser of your own, like `AnyView`, takes
`isolation: isolated (any Actor)? = #isolation`. Without that parameter it hides
a main-actor view from the check that keeps such views out of other sessions.
