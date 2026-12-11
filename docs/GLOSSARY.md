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

- **resolveView** — This deep module owns the authoring seam. A two-argument call
  contains frame-input refresh, reuse layers, entity routing, and lifetime
  scope.
- **ForEachIteration** — This model owns five coupled parts of collection
  iteration. They are entity scope, occurrence, explicit identity, authoring
  scope, and route attachment. These parts previously changed independently.
