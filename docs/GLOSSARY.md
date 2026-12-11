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
- **Rail** — A rail is one of the two ledgers of dirty work in
  `ViewGraph.DirtyState`: `invalidatedNodeIDs` and `graphLocalDirtyNodeIDs`.
  The graph reconciles the rails before it plans a selective frame.
- **Frontier** — The frontier is the set of the highest stitchable evaluator
  targets that cover all queued graph-local dirty work. `DirtyEvaluationPlan`
  holds it as `frontierNodeIDs` and `frontierIdentities`. The word names these
  lifted targets only. The rails are not the frontier, and the highest dirty
  nodes before the lift are not the frontier.

### State slot keys and binding IDs

Three keys name a state slot or the node that owns it. Two IDs name the storage
behind a `Binding`. Each of the five has its own scope.

| Name | What it names | What it holds |
| --- | --- | --- |
| `StateSlotIdentifier` | One slot within the node that owns it. | An ordinal and a `StateSlotPath`. The ordinal of an authored `@State` comes from its source line and column. The path is not empty when a composed dynamic property holds the wrapper. |
| `GraphStateSlotKey` | One slot in the whole graph. | The `NodeOwnerLifetimeID` of the owner and the `StateSlotIdentifier`. |
| `StateOwnerHandle` | One owner node of one graph. It names no slot. | The `StateGraphScopeID` of the graph and the `NodeOwnerLifetimeID` of the owner. |
| `Binding.bindingSourceID` | The storage behind a binding, on the owner that mounts it now. | For `@State`: the `StateOwnerHandle` and the `StateSlotIdentifier`. |
| `Binding.bindingDeclarationID` | The authored declaration behind a binding, without the lifetime of its owner. | For `@State`: the `StateGraphScopeID`, the declaring file and the `StateSlotIdentifier`. |

- The dependency set of a node and its state read certificates use
  `GraphStateSlotKey`.
- An authored callback keeps a `StateOwnerHandle` to find its owner again.
  `ViewNode.stateOwnerHandle` returns `nil` for a node that its graph has
  retired. `SwiftTUIViews` also names this type `StateStorageOwner`, through a
  typealias.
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

- **Default-focus ordinal tracker** — `DefaultFocusOrdinalTracker` numbers the
  default-focus modifiers of one view body in the order in which the body
  claims them. `AuthoringContext` carries it as `defaultFocusOrdinalTracker`.
  Default focus is its only user. A `@State` slot does not use it: that slot
  takes its ordinal from its source location.
- **resolveView** — This deep module owns the authoring seam. A two-argument call
  contains frame-input refresh, reuse layers, entity routing, and lifetime
  scope.
- **ForEachIteration** — This model owns five coupled parts of collection
  iteration. They are entity scope, occurrence, explicit identity, authoring
  scope, and route attachment. These parts previously changed independently.
