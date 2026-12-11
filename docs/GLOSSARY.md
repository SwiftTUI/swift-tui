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
