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
- **Baseline and effective placed tree** — Layout places the sampled tree. The
  result is the baseline placed tree (`baselinePlaced`). It is kept for layout
  reuse and for animation capture. The raster stage puts the frame's transient
  animation overlays on a copy of it. That copy is the effective placed tree
  (`effectivePlaced`). Semantics, draw, raster and commit read it.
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
- **Artifact text printer** — `ArtifactTextPrinter` prints frame artifacts
  (the resolved, measured, placed and draw trees, the semantic snapshot, the
  raster surface) as readable text for fixtures and diagnostics. It renders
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
  columns `tail_job_state` and `tail_cancel_reason` print the ending; a
  stale-baseline skip prints `cancelled_before_start` with the reason
  `stale_baseline`.
- **Completed-frame policy** — `CompletedFramePolicy` says what the renderer
  does with a frame whose tail completed while a newer render intent was
  already waiting. `orderedCommitOnly` commits it. `dropCompletedVisualOnly`
  drops it when it is visual-only, for at most two frames in a row. Every
  caller states the policy: there is no default.

### Frame counters

Six counters number different things about a frame. Each one except the frame
sequence has a type of its own, so the compiler refuses to compare one of them
with another or to assign one to another. The frame sequence is a public
`UInt64` member.

| Counter | Type | Who advances it | What one value names |
| --- | --- | --- | --- |
| Render generation | `RenderGeneration` (public) | The renderer, for each render pass | One pass of the renderer. One frame intent can take more than one pass. |
| Scheduler intent ordinal | `RenderIntentOrdinal` | The run loop, for each frame that it acquires from the scheduler | One acquired frame intent. The `desired_generation` diagnostics column prints it. |
| Commit sequence | `FrameCommitSequence.Reading` | The frame head transaction, for each commit to live state | A point between two commits. A frame head keeps the reading of its baseline. A different reading later means that a sibling frame committed. |
| Frame sequence | `UInt64`, the public `SemanticHostFrame.sequence` | The producer of host frames, for each frame that it presents | One frame that a host receives. |
| Wire epoch and generation | `HostWireEpochID` and `HostWireGeneration` | The encoding state: a new epoch for each negotiated state, a new generation for each encoded record | One record on a host wire. The record keys are `epoch`, `gen` and `baselineGen`. |
| Geometry revision | `HostGeometryRevision` | The host, with each geometry request | The geometry that a frame was laid out for. The record key is `geometryRevision`. |

The graph's frame ID is a different number again; see **Frame ID**.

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
- **Presentation kind** — `PresentationKind` names what a presentation is:
  `alert`, `confirmationDialog`, `menu`, `sheet`, `fullScreenCover`,
  `popover`, `popoverTip` or `toast`. A `PresentationToken` has the kind that
  was declared. Six coordinators host the eight kinds, and
  `PresentationKind.coordinatorKind` gives the kind of the coordinator: the
  sheet coordinator also hosts a full-screen cover, and the popover
  coordinator also hosts a popover tip. `overlayEntryKindName` is the fixed
  name of that coordinator's overlay entries, such as `SheetPresentation`.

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

- **resolveNode / resolveElements** — The authoring seam has two entries. Each
  name says what the entry returns. `resolveNode` (work form
  `resolveNodeWork`) resolves a view to one `ResolvedNode` at the identity of
  its context. This deep module does the graph bookkeeping for that node. A
  two-argument call contains frame-input refresh, reuse layers, entity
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
- **ForEachIteration** — This model owns five coupled parts of collection
  iteration. They are entity scope, occurrence, explicit identity, authoring
  scope, and route attachment. These parts previously changed independently.

## Controls

- **makeControlFocusRow** — This package function builds the standard
  interactive row: the focus rail, then the content, with an optional
  highlight behind them. Lists, menus, pickers, and tab strips call it.
  `ControlStyleRow` is a different thing. It is a view that composes a row
  from public style values for the bodies of the built-in control styles.

## Support types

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
