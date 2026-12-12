# Native Swift source profile 1

Identifier: `swifttui.swift-host/1`. The supported language mode is Swift 6 with
the repository's pinned Swift 6.4 toolchain. Use the published SwiftPM products;
`SwiftTUICore`, `SwiftTUIGraph` and `SwiftTUIPrimitives` are implementation
modules, not supported direct product imports. Their values re-exported through
a supported product can appear in supported signatures.

`../swift/inventory.jsonl` classifies every emitted public/SPI declaration and
records its complete declaration, generic constraints, referenced types,
conformances and default-implementation relationships. Actor annotations are
part of the declaration. Entries reachable through supported signatures retain
an explicit disposition even when their defining module is internal. A
signature-only disposition permits that value in the documented operation; it
does not promise its module's engine APIs or make a private module import public.
The inventory is generated from compiler symbol graphs and the framework's
single public API classification policy. A change under the same printed method
name still changes the ratchet. Platform-conditional APIs require their native
platform qualification in addition to the complete macOS census.

| Import | Supported purpose |
| --- | --- |
| `SwiftTUIViews` | Author views, styles and modifiers using ordinary public declarations classified canonical. |
| `SwiftTUIRuntime` | Scenes, application configuration, committed raster/semantic values and public host roles. |
| `@_spi(Host) import SwiftTUIRuntime` | The native-host operations below: embed a scene and show its frames. |
| `@_spi(Launch) import SwiftTUIRuntime` | The launcher operations below: select an app's scenes, run a scene session, and record its frames. |
| `@_spi(Launch) import SwiftTUIProfiling` | The file sinks for frame and output samples, and the memory occupancy snapshot. |
| `@_spi(Testing) import SwiftTUITestSupport` | Synchronous snapshot facade, run-loop test harness and documented test synchronization/assistive-output helpers. |
| `@_spi(Testing) import SwiftTUIRuntime` | Hosted-frame test waiters, explicit retained-history initialization, test frame clocks, the run-loop progress probe and the terminal emission simulation. |
| `@_spi(StyleFixtures) import SwiftTUIViews` | Inert style configurations and captured slots for style tests. |

## Native host values and ownership

`AccessibilityNode.hostElementIdentity` distinguishes the occurrences of a
repeated element on the host. `runtimeFocusIdentity` is the runtime keyboard-focus comparison
identity, which can be a row's selection control rather than its reported
identity. `Identity.hasEntityOccurrence` is the typed occurrence query.
Hosts compare these values; they do not parse rendered identity paths. Neither
value substitutes for an opaque action target, request correlation ID or focus
generation. A removed target cannot be made live by retaining an old node.

`ImageContentRepository.content(for:)` returns the encoded bytes of an image
source, their format and a content ID. An unchanged source reuses the bytes and
the ID while the repository holds it. After eviction, the same source gets a new
ID.

`ImageBlendCompositor.encodedPNGPayload` returns owned value bytes, pixel size and
an opaque content ID. A host may retain the payload after another lookup or
compositor destruction. Mutating its Array value cannot mutate the compositor's
cache. The same rendered content reuses its ID within the selected framework;
changed blend inputs may change it. Do not parse the ID or assume a particular
hash algorithm or persistent stability across framework releases.

`SemanticFrameHost` accepts committed values directly, with
the standard capabilities supplied by its default witness. Metrics-provider
default witnesses remain available to an external conformer. A host owns its
presentation and callbacks; it need not serialize and decode a frame in process.
The explicit `NativeRasterHostFrameDelivery.assumedMainActor` option requires
the producer to call from the main actor and checks that promise in optimized
builds. The ordinary initializer schedules callbacks on the main actor.

## Launcher operations

A launcher collects an app's windows with `collectWindowSceneSelections`. It runs
one window with `SelectedWindowScene.run`, or calls `SceneSession.run` directly.
Both run on the main actor and return when the session ends.
`SceneSessionResources` holds what the launcher gives to the session: the host,
the input and signal readers, the scheduler, the environment values, the runtime
configuration and the sinks.

A `FrameDiagnosticSink` gets one `RuntimeFrameSample` for each committed,
cancelled or dropped frame, on the main actor. A `TerminalOutputWriteSink` gets
one sample for each submission of terminal output. Its calls come from the main
actor and from the output writer's queue. The two samples of a frame have the
same frame ordinal.

## Test behavior

`ViewTestRenderer` renders on the main actor. `ViewTestContext` supplies identity,
environment and explicit invalidations without a graph, renderer-stage or phase
tree API. The returned `RenderResult` contains owned committed values and
diagnostics, with no retained private phase tree. `reset()` discards renderer
state without invalidating earlier results. This is synchronous rendering;
application tasks, event loops and user actions require the real runtime. Node
counts and diagnostic labels are observational instrumentation, not fixed layout
or complexity promises.

`RunLoopTestHarness` builds a view on the real run loop, with a recording
surface and a virtual frame clock that starts at `MonotonicInstant.zero` and
moves only when the test moves it. `init(size:content:)` uses normal motion.
`init(size:motion:content:)` selects a motion mode explicitly. Neither reads
the process environment for motion policy. `advance(by:)` renders every frame deadline
inside the interval at its own instant, one exactly at its end included, and
leaves the clock at the end of the interval. `advanceToNextWake()` renders the
next armed frame, or returns `false` when none is armed. `press`, `send`,
`paste` and `resize` deliver one event through the run loop's input dispatch
at the current instant and render the frame it causes; a mouse event takes
that instant as its timestamp. `render()` presents a frame for a change made
outside the run loop. `shutdown()` cancels the scene's tasks and may be
repeated; releasing the harness has the same effect. The harness presents
frames, the virtual instant and the next armed frame, and no engine object. It
drives the synchronous frame path: the asynchronous render modes, task work,
exit handling and views that read the wall clock are outside it.

Style fixture configurations have no live control routing identity. Their route
wrappers preserve content but install no pointer/action route; activation and
dismissal helpers are inert. Calling a style's `makeBody` directly does not run
dynamic-property preparation. Test dynamic properties by applying the style to
a real control through its modifier.

Hosted-frame waiters match retained or future committed frames. They are test
synchronization, not a production subscription API: arrange a matching frame
and a bounded test lifetime; cancellation does not synthesize a frame or resume
an unmatched waiter. Production hosts use callbacks and bounded default history.
Graph dumps and phase-tree assertions remain internal tooling.

The shipping native SwiftUI host and external test packages preserve their
exact tagged dependency's adapter until that tag contains this profile. A
coordination-owned candidate selection enables the new profile without changing
the public manifests or requiring coordination tooling for a fresh clone.
