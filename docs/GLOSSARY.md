# Framework Glossary

This glossary defines shared framework terms for architecture reviews and
design work. Each term describes current code. Add a term when a design
discussion needs it. Improve a definition when it is not clear. Example-app
vocabulary (sextant, gifeditor, git-viz) lives with those apps in
`SwiftTUI/swift-tui-examples`.

## The view graph

- **Node lookup** — `ViewGraph.node(at:)` returns the node for an identity, or
  `nil`. It never creates a node.
- **Find or create** — `ViewGraph.findOrCreateNode(for:entityIdentity:)` returns
  the node for an identity and creates the node when the graph has none. An
  entity identity can route the call to the node that already serves the
  entity. The order of the guards in this function is part of its contract.
- **Door** — This word means the reuse door only. See "Reuse door" below. The
  find-or-create function is not a door.
- **Snapshot** — A snapshot is an immutable `Sendable` copy of state. A type or
  a function has "snapshot" in its name only when it is such a copy or returns
  one. Examples are `TransactionSnapshot`, `SemanticSnapshot` and the
  `snapshot()` function of a runtime registry. A function that does work is not
  a snapshot. A checkpoint is not a snapshot: the graph can restore a
  checkpoint, and a snapshot can only be read.
- **Resolved tree** — `ViewGraph.resolvedTree()` returns the `ResolvedNode` tree
  of the root. The render engine consumes this tree. The function serves a
  fresh committed subtree as it is and rebuilds a stale ancestor from its
  children.
- **runFrame(applying:)** — This `ViewGraph` function runs a whole frame that
  takes a given resolved tree as its result. Tests and snapshot hosting use it.
  Production resolve does not.
- **Live children** — `ViewNode.liveChildren` holds the child nodes that the
  most recent `apply(resolved:children:)` gave to the node.
  `ViewNode.committed.children` holds the child values of the committed
  `ResolvedNode`. The two lists can differ in count: a `Group` splice, a
  pass-through body and a capture host each give a value more or fewer
  children than its node has. Code that pairs the two lists by position must
  compare the counts first.
- **Visited node IDs** — `ViewGraph.visitedNodeIDs` holds the stored nodes that
  a finalized frame visited. Each finalized frame adds its frame order, and
  only subtree removal takes a node out. The registration fingerprint, the
  restore of runtime registrations and the pruning of registries read this
  set. The set records visitation and not liveness. A lifetime anchor decides
  liveness (see "Lifetime anchor").
- **Evaluation of a node** — Two pairs of functions bracket the evaluation of a
  view body, and each pair has its own job. `ViewGraph.beginEvaluation` finds
  or creates the node for an identity, adds the node to the frame order, and
  enters the node's evaluation. `ViewGraph.finishEvaluation` applies the
  resolved result to the graph. `ViewNode.pushEvaluationDepth` enters one level
  of evaluation on the node. `ViewNode.sealDependencies` leaves the level. At
  the outermost level it replaces the node's dependencies with the reads of
  this evaluation.
- **Lifecycle commit entry** — `LifecycleCommitEntry` is one lifecycle operation
  that a frame emits for one identity: an appear, a disappear, a change, or a
  task start, cancel or transfer. The graph plans the entries of a frame, and
  `CommitEffects` carries them to the run loop. The type has one name. The
  graph members that hold entries keep the word "events" in their names, such
  as `latestLifecycleEvents`.
- **Surface composition role** — `SurfaceCompositionRole` says how a node takes
  part in the composition of the final surface. `ResolvedNode.structuralEdgeRole`
  holds a value of this type. The type has one name.
- **Dirty ledger** — `DirtyLedger` is the one record of the nodes that a frame
  must evaluate again: the scheduled nodes. `ViewGraph.DirtyState` holds it.
  `record(_:)` is the only method that adds a node, and it marks the node dirty
  in the same step. `ViewGraph.scheduleEvaluation(of:)` records the nodes at a
  set of identities. An ID with no live node is not recorded. The planner covers
  every node in the ledger. On a frame that must evaluate from the root, the
  presentation portal root is in the ledger too, and it covers the other nodes.
- **Frontier** — The frontier is the set of the highest stitchable evaluator
  targets that cover all scheduled nodes. `DirtyEvaluationPlan`
  holds it as `frontierNodeIDs` and `frontierIdentities`. The word names these
  lifted targets only. The dirty ledger is not the frontier, and the highest
  scheduled nodes before the lift are not the frontier.

### State slot keys and binding IDs

Three keys name a state slot or the node that owns it. Two IDs name the storage
behind a `Binding`. Each of the five has its own scope.

| Name | What it names | What it holds |
| --- | --- | --- |
| `StateSlotIdentifier` | One slot within the node that owns it. | An ordinal and a `StateSlotPath`. The ordinal of an authored `@State` comes from its source line and column. The path is not empty when a composed dynamic property holds the wrapper. |
| `GraphStateSlotKey` | One slot in the whole graph. | The `ViewNodeID` of the owner and the `StateSlotIdentifier`. |
| `StateOwnerHandle` | One owner node of one graph. It names no slot. | The `StateGraphScopeID` of the graph and the `ViewNodeID` of the owner. |
| `Binding.bindingSourceID` | The storage behind a binding, on the owner that mounts it now. | For `@State`: the `StateOwnerHandle` and the `StateSlotIdentifier`. |
| `Binding.bindingDeclarationID` | The authored declaration behind a binding, without the lifetime of its owner. | For `@State`: the `StateGraphScopeID`, the declaring file and the `StateSlotIdentifier`. |

- `ViewNodeID` is the one ID of a node. A graph issues each ID once, also when
  a checkpoint restore discards the node that had it. So a callback, a cache or
  a registry can keep the ID after the frame that created the node: the lookup
  finds that node or no node, and never a later one. Two graphs issue the same
  values, so a holder that can meet more than one graph keeps the
  `StateGraphScopeID` too.
- The dependency set of a node and its state read certificates use
  `GraphStateSlotKey`.
- An authored callback keeps a `StateOwnerHandle` to find its owner again.
  `ViewNode.stateOwnerHandle` returns `nil` for a node that its graph has
  retired.
- The framework can mount one declaration on a new owner: tab dormancy restores
  an owner as a new node. Then `bindingSourceID` changes and
  `bindingDeclarationID` does not. A navigation destination keys its storage by
  `bindingDeclarationID`, and uses `bindingSourceID` when the first is `nil`.
- Both IDs are `nil` when the producer of a binding supplies none.

## Reconciliation & reuse

- **Committed snapshot** — A `ViewNode` keeps its most recent committed
  `ResolvedNode`. Reuse returns this node instead of evaluating the view body
  again.
- **CommittedFreshness** — This per-node module owns the freshness stamps. The
  stamps are `isCommittedSnapshotFresh`, `hasStaleIslandDescendant`, and
  `hasForeignParentedChild`. The named transitions are `commitApplied`,
  `snapshotRefreshed`, `markDescendantChanged(crossingIslandSeam:)` and
  `markChildReseated`. Only `commitApplied` clears all three stamps. A refresh
  makes the snapshot fresh and keeps the other two as they are. The module also
  provides the `canServeValueBlind` and `canServeMemo` queries. A
  foreign-parented child prevents value-blind reuse but does not prevent memo
  reuse. Value equality gives memo reuse a separate proof of freshness. Code,
  not a comment, defines this difference between the queries.
- **Retained reuse** — The value-blind kind of subtree reuse. It returns the
  committed snapshot when the freshness stamps, environment, and transaction
  permit reuse. It does not examine the view value. `ReuseDecision.retained`
  names a serve by it.
- **Memo reuse** — The value-verified kind of subtree reuse. The reuse door
  consults it only after retained reuse declines. It serves a node below an
  invalidated ancestor when the presented view value compares equal to the
  stored one under the type's comparison plan, the subtree's recorded reads
  still hold, and no invalidation lies inside the subtree.
  `ReuseDecision.memoized` names a serve by it. The **memo gate** is the
  function that decides it, `ViewGraph.memoizedReusableSnapshot`.
- **Memo comparison** — `MemoValueComparator.compareForReuse` is the
  comparison that the memo gate makes. It dispatches on the comparison plan of
  the type. `compareForReuseEquatableTier` is its `Equatable` tier, and its
  path for a value with no cached plan. `diagnosticReflectiveCompare` is the
  reflective comparison. Only the memo shadow oracle and tests call it.
- **Memo reuse predicate** — `ViewNode.canMemoReuse(transaction:)` is the
  node-level check of the memo gate. It leaves the environment out, because
  the gate settles the environment last, by a classified verdict. The memo
  shadow oracle calls
  `canMemoReuseWithEqualEnvironment(environment:transaction:)`, which also
  requires the whole committed environment snapshot to be equal.
- **Signature cache** — The third reuse mechanism, apart from retained reuse
  and memo reuse and outside the reuse door. A caller that the invalidation
  tracker cannot see stores a resolved subtree in `ViewGraph.signatureCache`
  under a namespace, an owner, and a signature that the caller computes. Only
  the toolbar strip uses it. `signatureCachedResolvedNode` serves an entry
  while the signature, the environment, and the transaction still match. Its
  denial reasons are the `cache-*` tokens of the reuse-denial trace.
- **Layout reuse** — The layout engine's reuse of the previous frame's
  measured and placed products. It is a mechanism of the layout pass, apart
  from the three resolve mechanisms above. A `LayoutReuseSession` carries the
  previous products into the pass, and `reusedMeasurement` and
  `reusedPlacement` serve from it. Measurement reuse and placement reuse are
  its two halves. `ResolvedNode.supportsLayoutReuse` says whether a subtree
  qualifies. Retained reuse reads the separate flag `supportsRetainedReuse`.
  The two flags hold the same conditions today.
- **Reuse door** — `ViewGraph.reuseResolvedSubtree(inputs:viewValue:)` is the
  single interface for reuse. It owns the retained-before-memo order,
  suppression logic, and graph acceptance path. It returns `.retained`,
  `.memoized`, or `nil`. Callers keep only the context tallies.
- **ReuseDecisionInputs** — This Graph value contains all data that crosses into
  the reuse door. This data includes identity, invalidation, environment,
  transaction, suppression, subtree churn, and profile flags. The value is
  necessary because the module graph prevents `SwiftTUIGraph` from accessing
  `ResolveContext`.
- **Suppression** — The run loop denies reuse for identities affected by focus
  or press state. The subset invariant is suppresses-value-verified ⊆
  suppresses-retained.
- **Unattributed environment key** — A framework environment key that carries
  the `UnattributedEnvironmentKey` marker. Some read of its value is not
  recorded against the node that reads. Thus, a change of the value denies
  reuse.
- **Reader-attributed environment key** — A key whose every read is recorded
  against the node that reads. A change of its value denies reuse only for
  the subtrees that recorded a read of it. A framework key qualifies with the
  `ReaderAttributedEnvironmentKey` marker. A key from outside the framework
  qualifies without a marker, because its only reads are public and recorded.
  A framework key carries exactly one of the two markers.
- **EnvironmentValues and EnvironmentSnapshot** — Two forms of one environment.
  `EnvironmentValues` is the authoring form: views read it and modifiers write
  it. A read while a body runs records a dependency on the key.
  `EnvironmentSnapshot` is the form that reuse compares and that drawing reads
  its style from. `EnvironmentValues.applying(to:)` copies the values into a
  snapshot, and each `ResolvedNode` keeps the snapshot that it was resolved
  under. Four values stay out of the snapshot: the focused identity, the
  pressed identity, `isFocused` and the focused values. So a focus move does
  not change a snapshot. The run loop finds the readers of those values by
  their recorded dependencies.
- **Context-editing modifier** — A primitive modifier that resolves its
  content at its own node, under a context that it derives from the given
  one, and that states this context through
  `ContextEditingPrimitiveViewModifier.dynamicPropertyContentPreparation`.
  `ModifiedContent` then updates the dynamic properties of the content under
  the stated context, so the modifier keeps its outer reuse door. The
  requirement has no default. A primitive modifier that edits the context and
  does not conform denies its outer reuse door when its content has a
  dynamic-property surface. `ContextEditingModifierTotalityTests` lists each
  such modifier with the reason.
- **Island seam** — This seam is an `evaluationHost` boundary in the node tree.
  The upward staleness walk changes signals at this boundary. Below the seam,
  the walk clears freshness. Above the seam, it sets
  `hasStaleIslandDescendant`. Clearing freshness above the seam can truncate
  snapshot rebuilds.
- **Foreign-parented child** — A node still lists this child, but another parent
  owns the live child. Upward walks cannot reach the original node through this
  child. Thus, the committed snapshot of the original node can become stale.
- **Resolved identity** — A view node has two names. `ViewNode.identity` is the
  `Identity` that the node was minted at. `ViewNode.resolvedIdentity` is the
  identity of the node's committed `ResolvedNode`, as a `ResolvedIdentity`. The
  two differ after an explicit `.id(_:)` re-root, a one-child flattening, a
  custom resolvable view's rewrite or an entity route's move. The index
  `identityByNodeID` answers with the resolved name. `ResolvedIdentity` is a
  distinct type so that a comparison of the two kinds of name does not
  compile; code that needs the resolved name as a plain `Identity` reads
  `rawValue`.
- **Equality relations of a payload** — `DrawPayload` and `LayoutBehavior` each
  have three relations with the same names. `==` is full equality.
  `isEquivalentForMeasurement(to:)` is true when the two values cannot measure
  differently, and the measurement cache uses it.
  `isEquivalentForPlacement(to:)` is true when a retained placed node can stand
  for the new one, and the retained placement cache uses it. For `DrawPayload`
  the placement relation is `==`. `ResolvedNode` has the two equivalences under
  the same names and calls these.

## The frame

- **Render stages** — `RuntimeRenderPipeline` runs the stages of
  `RuntimeRenderStageName` in order: `animationInjection`, `layout`, `raster`,
  `commit`. The frame head is not a stage: the renderer computes it first and
  gives it to the pipeline. The `layout` stage measures and places the tree. The
  late-preference reconciliation loop runs inside it and can repeat the layout.
  The `raster` stage makes the semantics, draw and raster products from the
  placed tree. Together, `layout` and `raster` are the frame tail: the work that
  `FrameTailRenderer` does.
- **Commit effects** — `CommitEffects` is the product of the commit phase: the
  lifecycle entries and handler installations that the run loop must apply for
  the committed frame, with the frame's transaction and semantic snapshot.
  `CommitEffectsBuilder` builds it. It is not a diff, and it does not reach a
  host.
- **Commit and present** — Two steps of a frame, in this order. *Commit* is the
  last stage of the renderer. It finalizes the graph and plans the lifecycle
  entries, publishes the runtime registrations to the live registries, builds
  the commit effects, and stores the products that the next frame reuses. It
  writes nothing to a host. *Present* is a step of the run loop:
  `RunLoop.presentCommittedFrame` gives the committed frame to the host. Only
  then does the run loop run the lifecycle handlers, fire the animation
  completions that it held back, and update the focus indicator. A frame can be
  committed and not presented. An elided frame is one example. The pass that
  finds a focus change is another: the run loop renders again and presents the
  second pass only.
- **Root evaluation reason** — A `RootEvaluationReason` says why a frame must
  evaluate the view graph from its root instead of from its dirty nodes. A
  reason reaches a frame on one of two carriers. A `ScheduledFrame` carries the
  reason of that one frame request in `rootEvaluationReason`, and the run loop
  copies it to the root `ResolveContext`. `FrameResolveState` collects, in
  `requestedRootEvaluationReasons`, the reasons that callers give to
  `DefaultRenderer.forceRootEvaluation(reason:)`, and the next prepared frame
  takes them. Frame diagnostics name the carrier: `context_force_root` for the
  first, and `frame_state_force_root` with the requested reasons for the
  second.
- **Canonical and sampled resolved tree** — The frame head resolves the
  canonical tree (`canonicalResolved`). The animation-injection stage applies
  the frame's animation samples to a copy of it. That copy is the sampled tree
  (`sampledResolved`). Measure, place and draw read the sampled tree. Work
  that writes back to the view graph reads the canonical tree.
  `SampledTreeProjection` keeps the samples of the tick. When late-preference
  reconciliation makes a new canonical tree, the same samples are written into
  it, so no curve is evaluated twice. Rows that only layout realizes are not in
  the resolved tree. `processRealizedSamples` samples them after layout.
- **Baseline and effective placed tree** — Layout places the sampled tree. The
  result is the baseline placed tree (`baselinePlaced`). It is kept for layout
  reuse and for animation capture. The raster stage puts the frame's transient
  animation overlays on a copy of it. That copy is the effective placed tree
  (`effectivePlaced`). Semantics, draw, raster and commit read it.
- **Paint layer** — A `RasterPaintLayer` is one thing that the raster stage
  painted, in paint order: a run of cells or an image, with its bounds and its
  effects. `RasterSurface.paintLayers` keeps the list. A host that shows images
  beside the cells uses it to find what covers an image, and the damage
  computation uses it to find what an erased layer uncovers.
- **Frame ID** — `ViewGraph.beginFrame()` gives each frame head a frame ID.
  Node stamps, the reuse cache and the `onChange` baselines compare against
  it. The current ID is part of the checkpointed graph state: a restore puts
  it back to the frame that the state belongs to. The allocator is outside the
  checkpoint, so the ID of a discarded frame is not issued again.
- **Head mode** — `FrameHeadMode` selects what the frame head captures.
  `oneShot` takes no checkpoints: the frame runs synchronously to its commit.
  `checkpointed` takes the graph and resolve checkpoints. The head can then
  stay suspended while the tail runs, and it can be discarded when the frame
  does not commit. Both asynchronous strategies use `checkpointed`: the one
  that can cancel a queued tail and the one that cannot.
- **Render result** — `RenderResult` is the public value that
  `DefaultRenderer.render` returns: the raster surface, the semantic snapshot,
  the host damage and the diagnostics. `FrameArtifacts` is the
  package-only value that holds all seven phase products of the same frame.
- **Artifact text printer** — `ArtifactTextPrinter` prints frame artifacts
  (the resolved, measured, placed and draw trees, the semantic snapshot, the
  raster surface) as readable text for tests and diagnostics. It renders
  nothing. The renderer is `DefaultRenderer`.
- **Frame ending** — `FrameEnding` names the five ways a frame ends.
  `committed`: the frame ran through its commit stage. `elided`: the
  off-screen elision gate fired, the reduced commit ran, and nothing was
  presented. `cancelledBeforeStart`: a newer render intent cancelled the tail
  job while it was queued. `droppedCompleted`: the tail completed, and the
  completed-frame policy dropped the frame. `skippedStaleBaseline`: the tail
  completed, but a sibling frame had committed after the head was prepared, so
  the head was discarded without a restore. `FrameTailJobState` is a different
  thing: it is the state of one tail job's cancellation token. The diagnostics
  columns `tail_job_state` and `tail_cancel_reason` record the ending. Completed work
  discarded after another frame committed prints `skipped_stale_baseline` with
  reason `stale_baseline`. Only `cancelled_before_start` counts as a cancellation.
  In older traces the reason `stale_baseline` distinguishes a skip from a
  pre-start cancellation. TermUIPerf accepts both formats.
- **Completed-frame policy** — `CompletedFramePolicy` says what the renderer
  does with a frame whose tail completed while a newer render intent was
  already waiting. `orderedCommitOnly` commits it. `dropCompletedVisualOnly`
  drops it when it is visual-only, for at most two frames in a row. Every
  caller states the policy: there is no default.

### Frame counters

Six counters number different things about a frame. Each one has a type of its
own, so the compiler refuses to compare one of them with another or to assign
one to another.

| Counter | Type | Who advances it | What one value names |
| --- | --- | --- | --- |
| Render generation | `RenderGeneration` (public) | The renderer, for each render pass | One pass of the renderer. One frame intent can take more than one pass. |
| Scheduler intent ordinal | `RenderIntentOrdinal` | The run loop, for each frame that it acquires from the scheduler | One acquired frame intent. The `desired_generation` diagnostics column prints it. |
| Commit sequence | `FrameCommitSequence.Reading` | The frame head transaction, for each commit to live state | A point between two commits. A frame head keeps the reading of its baseline. A different reading later means that a sibling frame committed. |
| Frame sequence | `SemanticFrameSequence` (public), the member `SemanticFrame.sequence` | The producer of host frames, for each frame that it presents | One frame that a host receives. |
| Wire epoch and generation | `HostWireEpochID` and `HostWireGeneration` | The encoding state: a new epoch for each negotiated state, a new generation for each encoded record | One record on a host wire. The record keys are `epoch`, `gen` and `baselineGen`. |
| Geometry revision | `HostGeometryRevision` | The host, with each geometry request | The geometry that a frame was laid out for. The record key is `geometryRevision`. |

The graph's frame ID is a different number again; see **Frame ID**.

### Transaction types

Three types hold the animation intent of a change. Their fields are nearly the
same. They differ in when they exist and in what they describe.

| Type | When it exists | What it describes |
| --- | --- | --- |
| `Transaction` (public) | While the author's code runs: the scope of a write, or the transform of `transaction(_:)`. A `Binding` can store one. | The intent that the author states. It also holds the completions that the author adds. |
| `AnimationInvalidationSegment` | From the write until the frame that answers it. | One write and the identities that it invalidated. The scheduler keeps the segments in order. A newer segment takes its identities out of the older ones. A write with no animation intent makes no segment. |
| `TransactionSnapshot` (public) | From resolve on, as a value of each `ResolvedNode`. | The intent for one node in one frame. Reuse compares it, and the animation controller reads it. |

`FrameAnimationTransactionPlan` turns segments into snapshots. For an identity
it takes the segment with the deepest identity that contains it, or the frame's
base transaction when there is none.

### Clocks and ordinals

- **Frame clock and stage clock** — `RunLoop.frameClock` gives the time that a
  frame is about. The frame's deadlines and animation samples use it, and a
  test can replace it. `StageClock` gives no time. It is in
  `SwiftTUITestSupport` and counts stages, where one stage is one completed
  turn of the run loop, so a test can limit its wait by progress and not by
  seconds.
- **Animatable site ordinal and value-gate ordinal** — Two positions. Each one
  counts from the outside in and starts again at each identity boundary.
  `AnimatableValueSite.ordinal` is the position of a view or a modifier that
  conforms to `Animatable`, among those that share an identity;
  `ResolveContext.animatableSiteOrdinalCursor` gives the next one.
  `ResolveContext.valueAnimationOrdinalCursor` is the position of the next
  modifier that compares a value, such as `animation(_:value:)`. The two never
  name the same thing: the first keys an animation, and the second keys the
  last value that a modifier saw.

## Run loop, input and focus

- **Runtime event** — `RuntimeEvent` is the one envelope of an event on its
  way to the run loop. Its payload is an input (`InputEvent`, the public
  payload type), the end of input, or a signal. The other fields are optional,
  and each stage fills in what it knows: a reader that keeps provenance sets
  `origin`, `lease` and `admission`, and the event pump sets `arrival` when it
  queues the event. `RunLoop.handle(_:)` is the one entry that dispatches an
  event.
- **Key and key press** — A `Key` is a key of the keyboard. A `KeyPress` is a
  `Key` with the modifiers that were held, and it is what handlers receive. A
  `KeyBinding` is the pair that a key command claims. Two results answer a key
  press: a view's `onKeyPress` handler returns a `KeyPressResult`, and the
  app's `StateKeyHandler` returns an `AppKeyHandlerResult`, which can also end
  the run loop.
- **Control-C** — A key press, and not a signal. A terminal in raw mode sends
  the key to the app and raises no `SIGINT`. The run loop compares the key press
  with the `ExitKeyBindings` of the scene, whose default is Control-C, and ends
  with `RunLoopExitReason.userExit(_:)`. A key command or a handler of the
  focused view can take the key first, and a text control with a selection takes
  it as a copy. A `SIGINT` that another process sends is a signal. It ends the
  run loop with `RunLoopExitReason.signal(_:)`.
- **Render mode, drain policy, output mode** — Three settings with no relation
  to each other. `RuntimeRenderMode` says how the run loop waits for one frame:
  `sync`, `async`, and two forms of `async` that do not cancel or do not drop a
  frame.
  `FrameDrainPolicy` says when one drain pass stops. The run loop picks it from
  the moment: the first present, normal work, a cooperative exit or a signal.
  `RuntimeConfiguration.output` says what the host gets for a committed frame:
  the surface (`tui`) or JSON text (`json`).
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
  frame number, and `RunLoopResult.acquiredFrames` reports it to the caller of
  `run()`.
- **Scene state store** — `SceneStateStore` holds the one state value that a
  scene's run loop passes to its content builder and its key handler. A change
  to the value invalidates the root. It does not hold the `@State` values of
  the views: the view graph does.
- **Launcher and runners** — `SwiftTUILauncher` starts an app and chooses where
  it runs. A runner is one of the places: `TerminalRunner` runs an app on a
  terminal and `WebHostRunner` serves it to a browser. The launcher knows the
  web host only after `SwiftTUILauncher.installWebHost()`. `App.main()` in
  `SwiftTUI` makes both calls.
- **The three CLI modules** — `SwiftTUITerminalCLI` has the code that starts an
  app on a terminal, and it builds on every platform with a terminal.
  `SwiftTUICLIAttach` has the code by which one process shows the scene of
  another. It needs a PTY and POSIX sockets, so Windows and WASI do not have
  it. `SwiftTUICLI` has no code of its own: it is a product that re-exports
  the other two.
- **Scene session and terminal scene supervisor** — `SceneSession` builds the
  run loop of one scene and runs it once. `TerminalSceneSupervisor` is around
  it in a command-line app, one for each scene: it makes the scene's terminal
  host, and for a scene on a PTY it runs a session for each client that
  attaches. `HostedSceneSession` is the session that a native host owns,
  starts and stops.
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
- **Focus indicator** — `FocusIndicator` says what a host can show about focus
  after a committed frame: the identity of the focused element, and whether the
  element activates or edits. A touch host opens its software keyboard from it.
  The run loop derives it from the focus regions. A *focus-indicator-inert*
  child slot of a control gets no value that depends on the control's focus, so
  a focus move reuses the slot's subtree. A *value-verified* slot gets such a
  value, and the subtree is reused when the value is equal.
- **Accessibility text route** — `AccessibilityTextRoute` is the route by which
  the text of a node reaches assistive technology. Either the text is read as
  content, or an ancestor's label already names it, or a control speaks for it.
  The naming pass of accessibility extraction decides it for each node.
- **Selection pattern** — `AccessibilitySelectionPattern` is the way in which
  assistive technology offers the choices of a picker: `menu`, `list`,
  `radioGroup` or `segmented`. A picker style names it. It does not say how the
  picker is drawn.
- **Text input display** — `TextInputDisplay` is what a text control shows for a
  value: the text with its prompt or its mask, the runs, the caret and the
  selection. `TextInputValue` is the value itself.
- **Route ID and owned route** — A `RouteID` is the key of a route: the
  control's identity and the route's kind. An `OwnedRoute` is a route ID with
  the view node that minted the route, and its equality includes that node. When
  a control's chrome is minted again, the owned route changes and its `id` does
  not. Handler tables use the owned route. Code that asks whether two routes
  address the same control compares route IDs. `InteractionRegion.routeID` is
  the public part of the region's `route`.
- **Draft and live registries** — Each family of runtime registrations
  (actions, key handlers, gestures, scroll positions and so on) has a live
  registry that the run loop owns, such as `RunLoop.liveActionRegistry`. Input
  dispatch reads the live registries, and in three cases the graph too (see
  [How an input reaches a handler](ARCHITECTURE.md#how-an-input-reaches-a-handler)).
  A frame resolves into draft registries,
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
- **Oracle frame sampler** — `OracleFrameSampler` decides whether the
  soundness oracles run on a frame. The decision comes from the frame counter
  of the graph and a rate, so a run replays exactly. `SoundnessProbeConfiguration`
  and `MemoSkipTrace` each hold one sampler, with its own switch and rate.
- **Frame sampling** — `ViewGraph.frameSampling` holds the two decisions for
  the current frame of one graph: `soundnessOracles` and `memoShadowOracle`.
  `ViewGraph.beginFrame` sets it for each frame. An oracle call site reads it
  from the graph whose frame it is in, so one graph cannot change the decision
  of another. Work on a graph that has not begun a frame is sampled only when
  the rate is every frame.

## Lifecycle & tasks

- **Retained lifecycle handlers** — `LifecycleCoordinator.retainedLifecycleHandlers`
  holds the appear, disappear and change handlers that committed frames
  registered. The store is cumulative. It is not the handlers of the previous
  frame: an entry stays until the disappear of its subtree dispatches or its
  identity leaves the graph, and a newer registration replaces it.
  `retainedTaskRegistrations` is the same store for tasks.
- **Task descriptor** — `TaskDescriptor` names a task that a view owns. Its
  `id` is the key of the task among the tasks of its owner. Two descriptors are
  equal when owner, `id` and priority are equal: the lifecycle diff then keeps
  the running task. `displayLabel` is text for a message and takes no part.
- **Shutdown** — `cancelTasksForShutdown()` cancels every running task and
  refuses later task starts. The retained handlers stay, so the last frames of
  a quitting app still dispatch their handlers. `shutdown()` does the same and
  then clears the retained handlers and task registrations.
- **Lifecycle carry-forward** — The run loop keeps the lifecycle entries of a
  committed pass that it has not applied yet, and applies them with a later
  frame. A focus-sync re-render and an acquisition that presents nothing both
  produce such entries. `RunLoop.deferredLifecycleCarryForward` holds them
  between acquisitions, and `LifecycleCarryForward.append` keeps task
  transfers in order. This is the only "carry-forward" of lifecycle work.
- **Viewport row transfer** — A lazy container records the lifecycle state of
  each visible row under a key: the row's node, or its identity when no node
  is indexed. When a visible row's identity was recorded under another key,
  `ViewGraphLifecyclePlanner` moves the record to the new key. The row does
  not disappear and appear again; its unchanged tasks move to the new node as
  `taskTransfer` events. This happens in the graph and is not the run loop's
  carry-forward.
- **Animation registration carry** — `AnimationRegistrationCarry` keeps the
  completion and animation registrations that an async task made on the live
  `AnimationController` while a frame was in flight. The frame's publish
  restores the controller from the draft, and the carry applies those
  registrations again. It is animation-only.
- **Tree-slot animation, body-data animation** — Two of the kinds of
  `AnimationKind`, and the scopes of `AnimationKey.Scope` with the same names.
  A `.treeSlot` animation interpolates one `AnimatableSlot` of a node, and
  each sample is written to that slot of the resolved tree. A `.bodyData`
  animation interpolates the `animatableData` of a view or a view modifier
  that conforms to `Animatable`: the frame head samples it, and the owner's
  body runs again with the sample. It writes to no tree. Prose that says
  "property animation" means the first, and "value animation" the second.
- **Hostless content state** — `HostlessContentState` holds the persistent
  state slots of captured content while no host shows that content, for
  example a label that a style omits. The declaring container owns it. Its
  records hold live slots, and it keeps no graph node, evaluator, dependency or
  runtime registration. A `DormantStateArchive` is a different thing: detached
  copies of the persistent slots of a dormant lazy payload, such as an
  unselected tab.
- **Dormant row states** — `DormantRowStates` holds the state slots of the rows
  that a lazy container, a `List` or a `Table` realized before and that are out
  of its window now. The container's node owns it. Each row is one hostless
  content state. It is not the viewport row transfer, which moves lifecycle
  records between rows that are visible.
- **Background identity, trigger identity** — A presentation modifier resolves
  two siblings: the background, which is the view that the modifier is
  attached to, and a zero-size trigger leaf that reads the activation state.
  `PresentationCoordinatorDeclaration.backgroundIdentity` is the identity of
  the background. The portal uses it as the source identity of the
  declaration's entries (`PortalEntryID.sourceIdentity`). The trigger identity
  is the identity of the trigger leaf. A dismiss invalidates the trigger
  identity, so only the leaf resolves again. A toast has no trigger leaf: its
  dismiss invalidates its background. An imperative presentation has a source
  identity and no background.
- **Presentation** — A sheet, an alert, a dialog, a popover, a menu or a toast,
  together with the portal that shows it. The noun has no other meaning. The
  value that a style returns is its resolved style, and the resolved tree with
  its animation samples is the sampled tree. The verb is an ordinary word: the
  run loop presents a frame to the host.
- **Presentation kind** — `PresentationKind` names what a presentation is:
  `alert`, `confirmationDialog`, `menu`, `sheet`, `fullScreenCover`,
  `popover`, `popoverTip` or `toast`. A `PresentationToken` has the kind that
  was declared. Six coordinators host the eight kinds, and
  `PresentationKind.coordinatorKind` gives the kind of the coordinator: the
  sheet coordinator also hosts a full-screen cover, and the popover
  coordinator also hosts a popover tip. `overlayEntryKindName` is the fixed
  name of that coordinator's overlay entries, such as `SheetPresentation`.

## Hosts and their output

- **Host, surface, presentation** — A *host* receives the frames of a scene
  and shows them: a terminal, a browser page or a native view. A *surface* is
  a rectangle of cells with its own content, such as `RasterSurface`, the
  panel of a sheet, or a `ForeignSurface`. A *presentation* is an alert, a
  sheet, a menu or another element of `PresentationKind`. The verb is not
  related to the noun: the run loop *presents* a frame to the host, and a
  *present* is one such call.
- **Host roles** — Each `…Host` protocol is one role. Every host is a
  `HostMetricsProvider`: it states its size, its theme, its cell pixel size
  and its pointer. `RasterHost` takes raster surfaces,
  `SemanticFrameHost` takes a `SemanticFrame`, and `TerminalCommandHost`
  takes terminal commands. `TerminalHost` joins the roles of a terminal. Only
  this role states a capability profile, the terminal's own colours and the
  graphics protocols. A web or a native host gives its colours in its
  `HostLayoutConfiguration`. `POSIXTerminalHost` is the terminal host on
  macOS and Linux, and `NativeRasterHost` is the frame sink of a native view.
  `SceneHostKind` says which kind of host owns a scene session.
- **Terminal output** — What a terminal host writes for a frame.
  `TerminalOutputPlan` is the plan of the bytes, `TerminalOutputWriter` writes
  them off the main thread, and `HostOutputMetrics` says what was written.
  The *output baseline* is the surface that the terminal is known to show.
  `writeInvalidatingBaseline(_:)` writes other bytes and forgets the baseline,
  so the next frame is written in full.
- **Reuse hint, artifact damage, host damage** — Three sets of rows, each
  with its own type. `RasterReuseHint` names the rows that the rasterizer must
  paint again. The frame tail makes it before the raster stage from two draw
  trees, so it can name a row that does not change. `ArtifactDamage` names the
  cells that the raster stage changed since the renderer's previous frame.
  Diagnostics and the drop policy read it. `HostDamage` names the cells that
  changed since the frame that the host was last given, which is not always
  the renderer's previous frame. Only `HostDamage` is public.
- **Terminal session** — The time between `enterSession()` and
  `exitSession()`, when the host owns the terminal: raw mode, the alternate
  screen, mouse reports, bracketed paste and the keyboard protocol.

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
  rejects records of any version but the decoder's own. The retired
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
  WebSocket accepts one declaration for each connection, and only before the
  first surface record of that connection. The accepted declaration starts an
  epoch, so a client that connects again starts a new one. Android accepts
  declarations only before the scene starts. Its poll
  model cannot change the record shape during a session. WASI accepts a
  declaration only during construction. A reload creates a new in-process
  transport. The derivation is shared, but the declaration window is not.
- **Format adapter** — `HostWireFrameEncoder` is the only adapter for the
  shared wire model. It replaced the Android keyed-JSON wire. The adapter owns
  the RS-framed byte format. It reads each emitted value from the model.

## Authoring seam

- **resolveNode / resolveElements** — The authoring seam has two entries. Each
  name says what the entry returns. `resolveNode` (work form
  `resolveNodeWork`) resolves a view to one `ResolvedNode` at the identity of
  its context. This deep module does the graph bookkeeping for that node. A
  two-argument call contains frame-input refresh, the reuse door, entity
  routing, and lifetime scope. `resolveElements` (work form
  `resolveElementsWork`) resolves a view to a list of elements. It does no
  graph bookkeeping. The elements belong to the node that is in evaluation,
  so a view that is resolved this way adds no node of its own. `resolveNode`
  gets the elements of its view from `resolveElementsWork`.
- **lowerOrEvaluateBody** — This private function is the one place that
  evaluates a `View.body`. `resolveElementsWork` calls it. For a
  `ResolvableView` it runs the lowering of the type. For any other view it
  evaluates `body` and resolves the result.
- **Node bodies label** — The list of the body types that one node evaluates,
  in the order of their first evaluation. A view with a body adds no node, so
  the identity path of a node names none of them. In a `DEBUG` build,
  `NodeBodiesTrace` writes the label of a node to `node-bodies.log` in the
  debug bundle when the label is first known and when it changes.
- **StateOwnerScope** — This task-local value says on whose behalf code runs.
  It names the view that is authoring, its structural position, the focused
  values in scope, and the live `ViewNode` that owns its state. `@State`
  storage, bindings, and imperative callbacks use it to find their owner.
  `ResolveContext` is a different value. It says where in the tree a resolve
  is.
- **ModifierResolveInputs** — This package value is what a modifier resolves.
  It holds the base view and the scope that the view was captured under. A
  primitive modifier takes one. `ViewModifierContent`, the `content` argument
  of `body(content:)`, wraps one. `ModifiedContent` stores a view and its
  modifier. `PlaceholderContentView` is the stand-in that a closure-taking
  modifier gives to its closure.
- **ResolveWorkMetricsRecorder** — This thread-safe object counts the nodes
  that a resolve pass computes and the nodes that it reuses. Its snapshot is a
  `ResolveWorkMetrics` value, which frame diagnostics read. It has no relation
  to `ResolveWork`, the continuation that a resolve step returns.
- **Default-focus ordinal tracker** — `DefaultFocusOrdinalTracker` numbers the
  default-focus modifiers of one view body in the order in which the body
  claims them. `StateOwnerScope` carries it as `defaultFocusOrdinalTracker`.
  Default focus is its only user. A `@State` slot does not use it: that slot
  takes its ordinal from its source location.
- **ForEachIteration** — This model owns five coupled parts of collection
  iteration. They are entity scope, occurrence, explicit identity, authoring
  scope, and route attachment. These parts previously changed independently.

## Controls

- **makeControlFocusRow** — This package function builds the standard
  interactive row: the focus rail, then the content, with an optional
  highlight behind them. Lists, menus, pickers, and tab strips call it.
  `ControlStyleRow` is a different thing. It is a view that composes a row
  from public style values for the bodies of the built-in control styles.
- **Focus flags of a style configuration** — `isFocused` says that the control
  has keyboard focus. `showsFocusEffect` says that a style may show it.
  `focusEffectDisabled()` makes that flag false, and the control still has focus
  and still takes keys. A style draws its focus treatment only when both are
  true. The configurations of the button, text field, text editor, picker,
  toggle, slider, stepper, menu, link, disclosure group, list, table and tab
  view have both flags. That of the scroll view has `showsFocusEffect` only.
  These flags are for drawing. What a host
  shows about focus is the focus indicator.
- **Value style, body style, resolved style** — A style protocol has one or
  both of two requirements. A value style implements `resolveStyle(for:)`. It
  returns a `Resolved…Style`, such as `ResolvedListStyle`, and the primitive
  draws that value. A body style implements `makeBody(configuration:)` and
  builds a view. `TabViewStyle` is both. The resolved style is plain data: it
  holds no view and no binding. The framework validates it. An invalid one
  reports `style.invalidResolution`, and the fallback of the family is used for
  that resolve.

## Support types

- **Accessibility palette and RGB color profile** — `AccessibilityPalette` is the
  user's choice of a palette, such as one for reduced red sensitivity. The
  option `--accessibility-palette`, `SWIFTTUI_ACCESSIBILITY_PALETTE` and the key
  `accessibilityPalette` of a host's render style carry it. `RGBColorProfile`
  belongs to one color: it says what the numbers of its channels mean.
- **Runtime issue** — `RuntimeIssue` is the framework's report of a mistake or
  a failure that it survived. Its `origin` says who caused it. Its `code` and
  its `reason` say what happened. A session reports an issue once for each code,
  reason and view, and `RuntimeIssueTally` counts the rest.
- **Run log** — `RunLog` is the log of one run of the process, and the default
  destination of every report. [Where reports go](DIAGNOSTICS.md) lists the
  destination of each host.
- **Issue mailbox** — `RuntimeIssueMailbox` takes a runtime issue from any
  thread, outside the frame that reports it. Each frame drains it twice: in its
  head, and after it has drawn, so that an issue of the rasterizer belongs to the
  frame that shows it.
- **PlatformLock** — This package class is a lock around one state value. It
  wraps the standard library `Mutex`, so the same code builds on Apple
  platforms, Linux, Android, Windows, and WASI. It is not a type from Apple's
  `os` module.

## Layout

- **childMeasurements / child pre-measure** — `MeasuredNode.childMeasurements`
  holds the measurements of a container's children. For a built-in container
  they are the inputs to its own size, and placement reads them back. For a
  custom layout they are a pre-measure. Before the engine asks the layout for
  the container's size, it measures every child once at the container's own
  proposal (`CustomLayoutHandle.preMeasureChildren`). The container's size then
  comes from the layout's `sizeThatFits`, which can measure the children at
  other proposals. Those probes are not in `childMeasurements`. Placement
  measures each child again at the proposal that the layout gives it.

### Scroll names

Six names describe where a scroll container is, and two factories make the rows
that a lazy container scrolls over.

| Name | What it names | What it holds |
| --- | --- | --- |
| `ScrollCellOffset` | The public position of a `ScrollView`. An author binds it with `ScrollView(position:)`. | A column and a row in cells. The author can write any value; the scroll layout clamps it to the content. |
| `RegisteredScrollOffset` | The same position inside `ScrollPositionRegistry`, where the run loop reads it and writes it. `SwiftTUIGraph` cannot name the public type, which is in `SwiftTUIViews`. | A column and a row in cells. |
| `CollectionScrollAnchor` | The position that a `List` or a `Table` was asked for. | A row index, a line inside a row, or one of the two edges. It stays correct when a row above it changes its height. |
| `CollectionScrollPosition` | The position that a frame measured for a `List` or a `Table`. | An offset in cells, and whether the window is at the start or at the end. The frame publishes it on `ScrollRoute`. |
| `MeasureViewportHint` | The viewport during measurement, before any rectangle is placed. | The axes, the viewport size and the requested offset, which is not clamped because the content has no size yet. |
| `ScrollViewportContext` | The viewport during placement. | The axes, the placed viewport rectangle and the content offset. The lazy stack helpers name it `LazyStackViewportContext`. |
| `collectedRowSource` | The factory for the rows of a `List` or a `Table`. It takes the resolved content: each `ForEach` and each outline in it stands for its rows and realizes none. | A `CollectedRowSource`, which joins the sources and the static rows of the content into one sequence of indices. |
| `makeCompositionalIndexedChildSource` | The factory for the children of a lazy stack. It takes any content. | A `CompositionalIndexedChildSource`, which joins the sources and the single views of the content into one sequence of indices. |

## Goldens and fixtures

The word "fixture" alone does not say which file is meant, so the documents use
one of these terms.

| Term | What it is | Where it is |
| --- | --- | --- |
| Rendered-text golden | The text that a view renders, in one file for each view and terminal profile. A test fails when the output differs. `Scripts/record_rendered_text_fixtures.sh` writes the files. | `Tests/SwiftTUIRuntimeTests/Fixtures/` |
| Wire fixture | Records of the host wire and the results that a decoder must give. The web and the Android repository hold the same bytes. | `Fixtures/Transport/` |
| Contract fixture | Cases for a host that follows the published host contract kit. The kit's own runner uses them, and it needs no Swift. | `Contracts/1/fixtures/` |
| Launch fixture | A small executable that `EntryPointLaunchTests` starts as a process of its own, to test what `@main` does. | `Tests/EntryPointLaunchFixtures/` |

Two more names have the word in them and mean something else. A *public semantic
fixture* is a view that runs under SwiftTUI and under SwiftUI; see
[PUBLIC-SEMANTIC-FIXTURES.md](PUBLIC-SEMANTIC-FIXTURES.md). The `StyleFixtures`
SPI makes the configuration values that the tests of a style need.
