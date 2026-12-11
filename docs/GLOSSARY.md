# Framework Glossary

This glossary defines shared framework terms for architecture reviews and
design work. Each term describes current code. Add a term when a design
discussion needs it. Improve a definition when it is not clear. Example-app
vocabulary (sextant, gifeditor, git-viz) lives with those apps in
`SwiftTUI/swift-tui-examples`.

## Reconciliation & reuse

- **Committed snapshot** — A `ViewNode` keeps its most recent committed
  `ResolvedNode`. Reuse returns this node instead of evaluating the view body
  again.
- **CommittedFreshness** — This per-node module owns the freshness stamps. The
  stamps are `isCommittedSnapshotFresh`, `hasStaleIslandDescendant`, and
  `hasForeignParentedChild`. The named transitions are `commitApplied`,
  `markDescendantChanged(crossingIslandSeam:)`, `markChildReseated`, and
  `reclaimChildren`. The module also provides the `canServeValueBlind` and
  `canServeMemo` queries. A
  foreign-parented child prevents value-blind reuse but does not prevent memo
  reuse. Value equality gives memo reuse a separate proof of freshness. Code,
  not a comment, defines this difference between the queries.
- **Layer A / retained reuse** — This layer performs value-blind subtree reuse.
  It returns the committed snapshot when the freshness stamps, environment, and
  transaction permit reuse. It does not examine the view value.
- **Memo gate (Layer B)** — This layer provides value-verified reuse for
  `.equatable()` boundaries. It returns the snapshot only when the view values
  are equal. The graph consults this layer after Layer A denies reuse.
- **Reuse door** — `ViewGraph.reuseResolvedSubtree(inputs:viewValue:)` is the
  single interface for reuse. It owns the A→B order, suppression logic, and
  graph acceptance path. It returns `.retained`, `.memoized`, or `nil`. Callers
  keep only the context tallies.
- **ReuseDecisionInputs** — This Graph value contains all data that crosses into
  the reuse door. This data includes identity, invalidation, environment,
  transaction, suppression, subtree churn, and profile flags. The value is
  necessary because the module graph prevents `SwiftTUIGraph` from accessing
  `ResolveContext`.
- **Suppression** — The run loop denies reuse for identities affected by focus
  or press state. The subset invariant is suppresses-value-verified ⊆
  suppresses-retained.
- **Island seam** — This seam is an `evaluationHost` boundary in the node tree.
  The upward staleness walk changes signals at this boundary. Below the seam,
  the walk clears freshness. Above the seam, it sets
  `hasStaleIslandDescendant`. Clearing freshness above the seam can truncate
  snapshot rebuilds.
- **Foreign-parented child** — A node still lists this child, but another parent
  owns the live child. Upward walks cannot reach the original node through this
  child. Thus, the committed snapshot of the original node can become stale.

## The frame

- **Render stages** — `RuntimeRenderPipeline` runs the stages of
  `RuntimeRenderStageName` in order: `head`, `animationInjection`, `layout`,
  `raster`, `commit`. The `layout` stage measures and places the tree. The
  late-preference reconciliation loop runs inside it and can repeat the layout.
  The `raster` stage makes the semantics, draw and raster products from the
  placed tree. Together, `layout` and `raster` are the frame tail: the work that
  `FrameTailRenderer` does.
- **Commit effects** — `CommitEffects` is the product of the commit phase: the
  lifecycle entries and handler installations that the run loop must apply for
  the committed frame, with the frame's transaction and semantic snapshot.
  `CommitEffectsBuilder` builds it. It is not a diff, and it does not reach a
  host.

## Run loop, input and focus

- **Runtime event** — `RuntimeEvent` is the one envelope of an event on its
  way to the run loop. Its payload is an input (`InputEvent`, the public
  payload type), the end of input, or a signal. The other fields are optional,
  and each stage fills in what it knows: a reader that keeps provenance sets
  `origin`, `lease` and `admission`, and the event pump sets `arrival` when it
  queues the event. `RunLoop.handle(_:)` is the one entry that dispatches an
  event.
- **Drain pass and run-loop idle** — A drain pass is one call of a frame driver.
  The progress probe records `drain_pass_ended` at the end of every pass,
  including a pass that stops at its acquisition limit, for pending input or at
  its work budget, with a frame still ready. It records `run_loop_idle` when a
  session is about to wait with nothing to do: no event is queued, no
  termination request is pending, no frame is ready and no wake is armed.
  `RunLoopProgressProbe.idle()` waits for `run_loop_idle`.
- **Acquired frames** — `acquiredFrames` counts the frames that a session
  acquired and finished. An elided frame is in the count, although it presents
  nothing. A skipped acquisition is not. Frame diagnostics use the count as the
  frame number, and `RunLoopResult.renderedFrames` reports it to the caller of
  `run()`.
- **Frame drivers** — A frame driver runs one drain pass: it acquires the
  frames that are ready, up to the limit of its drain policy, and applies and
  presents each. There are two. `renderPendingFramesAsync` is the one a
  session runs, and it can suspend in a frame's tail. `renderPendingFramesSync`
  runs the pass on the caller's turn, for Android's synchronous render mode,
  direct event-pump re-entry and test helpers. `presentFrames` is the entry
  that picks one of the two by render mode.
- **Routing and presented semantic snapshots** — The run loop keeps two
  `SemanticSnapshot` values. `routingSemanticSnapshot` is what input routes
  against: the snapshot of the frame being applied, or a focus-convergence
  candidate that awaits a rerender. `presentedSemanticSnapshot` is the snapshot
  of the last frame that a host was given. Only the presented snapshot
  resolves an accessibility action token.

- **Focus region and accessibility action region** — A `FocusRegion` is a
  keyboard stop: focus traversal visits it. An `AccessibilityActionRegion` is a
  place where an assistive action can land without keyboard focus, such as a
  virtual control, a hosted collection item or a disabled control. It is never
  a keyboard stop. Both carry the owner and the modal scope that an action
  request is checked against.
- **Route key and route ID** — A `RouteKey` is the logical address of a route:
  the control's identity and the route's kind. A `RouteID` adds the view node
  that minted the route, and its equality includes that node. When a control's
  chrome is minted again, the `RouteID` changes and the `key` does not. Handler
  tables use the `RouteID`. Code that asks whether two routes address the same
  control compares keys.
- **Draft and live registries** — Each family of runtime registrations
  (actions, key handlers, gestures, scroll positions and so on) has a live
  registry that the run loop owns, such as `RunLoop.liveActionRegistry`. Input
  dispatch reads the live registries. A frame resolves into draft registries,
  which the commit publishes into the live ones or discards with the frame. A
  resolve context gives the draft as `draftActionRegistry`, and registration
  writes go there. Three families also have a `live…` accessor on the context
  (scroll position, focus binding and gesture), for a callback that is made in
  one frame and runs in a later one.
- **Clearing the gesture registries** — A full restore of the runtime
  registrations clears each registry, and a gesture can be in progress at that
  moment. `removeInactiveRecognizers()` on the recognizer registry keeps every
  active recognizer. `clearBindings()` on the gesture-state registry drops the
  bindings and leaves each `@GestureState` value as it is. Only
  `resetAll(for:)` and the removal of the subtree return a value to its seed.

## Lifetimes & teardown

- **Lifetime anchor** — `LifetimeAnchorIndex` records why a stored node can stay
  live. An anchor can be a parent, committed value, hosted detached node,
  navigation surface, or entity home.
- **Teardown barrier** — `settleTeardownBarrier` is the single fixed-point
  interface for all deferred teardown work. Teardown debt never grants
  liveness.
- **Census / soundness oracle** — These interface-level checks cover
  reachability, stamp coherence, and stranded freshness listings.
  `SoundnessProbeConfiguration` exposes these checks. Stress tests use their
  assertions. The canonical inventory is [SOUNDNESS-ORACLES.md](SOUNDNESS-ORACLES.md).

## Cross-host wire

- **Capability declaration** — A connected host declares the features that it
  can accept beyond the deployed defaults. WASI environment keys can carry the
  declaration. The WebSocket `caps:` control record and the Android
  `declareCapabilities` call can also carry it. A missing declaration is
  meaningful. The host receives the default bytes without changes.
- **Wire key vs capability** — A client sends JSON keys, but the encoder reads
  capabilities. The keys are the vocabulary of the client. A capability is the
  negotiated feature bit. `HostWireSchema.capabilityMappings` maps keys to
  capabilities. The parser skips unknown keys. Thus, releases can add or retire
  keys without a lockstep client release.
- **Named feature bits, not a version ceiling** — A capability names the record
  shape that it permits, such as `acceptsDeltaFrames`. It does not declare a
  maximum version. A version ceiling assumes that the wire changes in one
  linear sequence. It also duplicates the decoder skew guard. This guard
  rejects records that are newer than the decoder. The retired
  `maxWebSurfaceVersion` field represented only one feature bit. Two fields for
  one bit permitted contradictory declarations.
- **Negotiated encoding state** —
  `HostWireCapabilities.negotiatedEncodingState()` converts one declaration to
  its encoder state. Each transport uses it for the default and for resets
  after declarations. A transport-specific state can emit a record shape that
  the declaration did not request.
- **Connection epoch** — A new encoding state resets the delta baseline and the
  transmitted-image set. Thus, each declaration starts an epoch. Negotiation
  returns a new state instead of changing an existing state.
- **Ingress lifecycle** — Each transport has a separate declaration window. A
  WebSocket accepts declarations at any time, and each declaration starts an
  epoch. Android accepts declarations only before the scene starts. Its poll
  model cannot change the record shape during a session. WASI accepts a
  declaration only during construction. A reload creates a new in-process
  transport. The derivation is shared, but the declaration window is not.
- **Format adapter** — `WebSurfaceFrameEncoder` is the only adapter for the
  shared wire model. It replaced the Android keyed-JSON wire. The adapter owns
  the RS-framed byte format. It reads each emitted value from the model.

## Authoring seam

- **resolveView** — This deep module owns the authoring seam. A two-argument call
  contains frame-input refresh, reuse layers, entity routing, and lifetime
  scope.
- **ForEachIteration** — This model owns five coupled parts of collection
  iteration. They are entity scope, occurrence, explicit identity, authoring
  scope, and route attachment. These parts previously changed independently.
