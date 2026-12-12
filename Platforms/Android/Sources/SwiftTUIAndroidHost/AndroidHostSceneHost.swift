@_spi(Host) public import SwiftTUIRuntime
import Synchronization

#if os(Android)
  import Android
  @_spi(MainActorUtilities) import _Concurrency
#endif

private struct AndroidHostSceneHostState: Sendable {
  var latestFrame: SemanticFrame?
  var encodingStyle: AndroidHostStyle?
  // Encode-at-copy scratch: the bytes of the last frame a consumer actually
  // copied, keyed by its delivery revision across scene runs. Frames the host never polls are
  // never encoded, and a future delta baseline tracks consumed frames by
  // construction (convergence proposal 2026-07-22-002, Stage C0).
  var encodedFrameBytes: [UInt8]?
  var frameDeliveryRevision: UInt64 = 0
  var encodedUpToRevision: UInt64?
  var encodedFrameCount = 0
  // Delivery-coupled ratchet (plan 2026-07-28-006, S3a): the scratch above is
  // encoded against a *candidate* encoding state that becomes committed only
  // when the copy leg actually writes bytes out. A size query, an abandoned
  // handshake, or an undersized copy therefore never advances the wire's
  // cross-frame state, so the bytes a consumer receives always name a
  // baseline the encoder still believes in.
  var candidateEncodingState: HostWireEncodingState?
  var candidateRuntimeIssue: RuntimeIssue?
  // The accumulated damage the candidate encode consumed. Held aside rather
  // than dropped so an abandoned handshake can fold it back into the live
  // accumulator; dropped for good only at commit.
  var candidateDamage: HostDamage?
  var hasCandidateDamage = false
  var latestEncodingErrorDescription: String?
  // Converged host wire emission (convergence proposal 2026-07-22-002;
  // the legacy keyed-JSON wire retired in Stage C4): the encoding state
  // carries the transmit-once image set and, once the declaration enabled
  // delta, the persistent style table and baseline.
  var wireCapabilities = HostWireCapabilities()
  var webEncodingState = HostWireCapabilities().negotiatedEncodingState()
  // Damage accumulated across committed-but-unconsumed frames: the poll
  // model skips frames, so a consumed frame's own damage (relative to the
  // previous COMMIT) under-covers the diff against the previous CONSUMED
  // frame. `nil` while valid means full repaint. Reset per consumed encode.
  var pendingDamage: HostDamage?
  var hasPendingDamage = false
  var focusIndicator: FocusIndicator = .none
  var surfaceSize: CellSize
  var cellPixelSize: PixelSize?
  var lastErrorDescription: String?
  // Latest clipboard-write requested by the running app (an `onClipboardWrite`
  // from the runtime). Drained exactly once when the client copies it across
  // the ABI, so a system clipboard write happens per copy rather than per poll.
  // An empty string is a pending write too: the app asked to clear the
  // clipboard, which is distinct from `nil`, "nothing pending".
  var pendingClipboardText: String?
  // Whether the client has called the ABI 1.1 take operation, the only one
  // that can report an empty pending write. The 1.0 size/copy convention
  // returns 0 for both "nothing pending" and "empty text", so a client that
  // never takes would be told an empty write succeeded and then never deliver
  // it. Empty writes are admitted only once this is set (STUI-732).
  var clientTakesClipboardText = false
  // Destinations the runtime's default open-link action asked the host to
  // open, in request order. Links are events, not state: each one is delivered
  // exactly once across the ABI, so none is replaced by a later request.
  var pendingLinkDestinations: [String] = []
  // Set by the client's first link poll. A client that never polls (a host
  // AAR that predates the operation) keeps the earlier behavior: the default
  // action reports `false` and retains nothing.
  var hasLinkConsumer = false
}

private final class AndroidHostSceneHostStateBox: Sendable {
  private let state: Mutex<AndroidHostSceneHostState>

  init(
    _ state: AndroidHostSceneHostState
  ) {
    self.state = Mutex(state)
  }

  var latestFrame: SemanticFrame? {
    state.withLock(\.latestFrame)
  }

  var latestFrameBytes: [UInt8]? {
    state.withLock(\.encodedFrameBytes)
  }

  var encodedFrameCount: Int {
    state.withLock(\.encodedFrameCount)
  }

  var latestEncodingErrorDescription: String? {
    state.withLock(\.latestEncodingErrorDescription)
  }

  var focusIndicator: FocusIndicator {
    state.withLock(\.focusIndicator)
  }

  var surfaceSize: CellSize {
    state.withLock(\.surfaceSize)
  }

  var cellPixelSize: PixelSize? {
    state.withLock(\.cellPixelSize)
  }

  var lastErrorDescription: String? {
    state.withLock(\.lastErrorDescription)
  }

  func updateFrame(
    _ frame: SemanticFrame,
    style: AndroidHostStyle
  ) {
    state.withLock { state in
      state.frameDeliveryRevision &+= 1
      state.latestFrame = frame
      state.encodingStyle = style
      // Encoding is deferred to the copy path (encode-at-copy): the poll
      // model deliberately skips intermediate frames, so encoding here
      // would pay full serialization for frames no consumer ever sees.
      // Damage accumulates so a later consumed frame's diff covers every
      // skipped commit; any frame without damage means full repaint.
      if state.hasPendingDamage {
        state.pendingDamage = Self.unionDamage(state.pendingDamage, frame.rasterDamage)
      } else {
        state.pendingDamage = frame.rasterDamage
        state.hasPendingDamage = true
      }
    }
  }

  func beginSceneRun() {
    state.withLock { state in
      state.webEncodingState = state.wireCapabilities.negotiatedEncodingState()
      state.latestFrame = nil
      state.encodingStyle = nil
      state.encodedFrameBytes = nil
      state.encodedUpToRevision = nil
      state.candidateEncodingState = nil
      state.candidateRuntimeIssue = nil
      state.candidateDamage = nil
      state.hasCandidateDamage = false
      state.pendingDamage = nil
      state.hasPendingDamage = false
      state.latestEncodingErrorDescription = nil
      state.lastErrorDescription = nil
      // A request the previous run never delivered must not open in this one.
      state.pendingLinkDestinations.removeAll()
    }
  }

  func declareWireCapabilities(
    _ capabilities: HostWireCapabilities
  ) {
    state.withLock { state in
      state.wireCapabilities = capabilities
      // The declaration negotiates the record shape: delta acceptance flips
      // steady frames to delta records. Undeclared hosts keep receiving full
      // host wire frames.
      //
      // Ingress lifecycle: accepted only before scene start (see
      // `declareCapabilities(json:)`), so this re-anchor always lands before
      // any frame has been emitted.
      state.webEncodingState = capabilities.negotiatedEncodingState()
      Self.invalidateEncodeScratch(&state)
    }
  }

  /// Re-anchors the encoding state on a caller-chosen epoch.
  ///
  /// Test-only seam, and deliberately not part of the host's public or
  /// `package` surface: the byte-frozen host-wire conformance fixtures name an
  /// exact `epoch`, which a process-global epoch counter cannot reproduce. It
  /// still routes through the declaration's negotiated door, because that door
  /// — not a transport — owns what an epoch is.
  func pinWireEncodingEpoch(
    _ epochID: HostWireEpochID
  ) {
    state.withLock { state in
      state.webEncodingState = state.wireCapabilities.negotiatedEncodingState(
        epochID: epochID)
      Self.invalidateEncodeScratch(&state)
    }
  }

  func requestResync(
    _ request: HostWireResyncRequest
  ) {
    state.withLock { state in
      state.webEncodingState.requestResync(request)
      // The latest frame may already have encode-at-copy scratch, encoded
      // against a candidate that predates the repair. Dropping the whole
      // scratch forces the next size/copy handshake to re-encode that same
      // frame from the repaired committed state.
      Self.invalidateEncodeScratch(&state)
    }
  }

  private static func unionDamage(
    _ accumulated: HostDamage?,
    _ next: HostDamage?
  ) -> HostDamage? {
    guard let accumulated, let next else {
      // Either side demanding a full repaint keeps the union at full.
      return nil
    }
    return HostDamage(
      textRows: accumulated.textRows + next.textRows,
      requiresFullTextRepaint: accumulated.requiresFullTextRepaint
        || next.requiresFullTextRepaint,
      requiresFullGraphicsReplay: accumulated.requiresFullGraphicsReplay
        || next.requiresFullGraphicsReplay
    )
  }

  /// Serves the latest frame's encoded bytes, encoding at most once per
  /// consumed frame: the two-phase ABI copy (size query, then copy) and
  /// repeated polls of an unchanged frame all reuse the scratch.
  ///
  /// Encode and delivery are two distinct legs here, which is what makes this
  /// transport — alone among the three — able to ratchet encoder state for
  /// bytes that never left the process. The split is therefore explicit:
  ///
  /// - **Encode leg.** A size query (`outBuffer == nil`) re-encodes whenever
  ///   the scratch does not already hold the latest frame, against a
  ///   *candidate* copy of the encoding state.
  /// - **Delivery leg.** A copy serves the scratch the preceding size query
  ///   measured — it never re-encodes a newer frame, because reporting one
  ///   frame's size and delivering another is the straddle this stage closes —
  ///   and promotes candidate → committed only once bytes are written out.
  func copyEncodedFrameBytes(
    to outBuffer: UnsafeMutablePointer<UInt8>?,
    capacity: Int
  ) -> Int {
    state.withLock { state in
      guard let frame = state.latestFrame else {
        return 0
      }
      let isDeliveryLeg = unsafe outBuffer != nil
      let scratchHoldsLatestFrame =
        state.encodedFrameBytes != nil && state.encodedUpToRevision == state.frameDeliveryRevision
      if !scratchHoldsLatestFrame, state.encodedFrameBytes == nil || !isDeliveryLeg {
        let style = state.encodingStyle ?? .default
        // The candidate carries every axis of cross-frame state: the
        // transmit-once image set, the accumulated style epoch, and the delta
        // baseline. Committed state is untouched until delivery succeeds.
        var candidate = state.webEncodingState
        // Converged host wire emission (the only Android wire since the
        // Stage C4 retirement): the accumulated damage makes the record's
        // diff consumption-relative, which is what keeps delta records
        // sound under the skipping poll (Stage C3). An earlier abandoned
        // candidate's damage folds back in here so no committed frame's
        // damage is lost by a handshake that never delivered.
        let consumedDamage = Self.unionAccumulatedDamage(&state)
        let model = HostWireFrameModel(
          surface: frame.raster,
          sequence: frame.sequence,
          semanticSnapshot: frame.semantics,
          focusedIdentity: frame.focusedIdentity,
          damage: consumedDamage.hasDamage ? consumedDamage.damage : frame.rasterDamage,
          preferredLayoutSize: frame.preferredLayoutSize,
          terminalStyle: style.renderStyle
        )
        let output = HostWireFrameEncoder.encodeReportingFailure(
          model,
          fallbackBackground: style.renderStyle.appearance.backgroundColor,
          state: &candidate
        )
        state.candidateRuntimeIssue = output.runtimeIssue
        state.encodedFrameBytes = Array(output.record.utf8)
        state.encodedUpToRevision = state.frameDeliveryRevision
        state.encodedFrameCount += 1
        state.latestEncodingErrorDescription = output.failureDescription
        state.candidateEncodingState = candidate
        state.candidateDamage = consumedDamage.damage
        state.hasCandidateDamage = consumedDamage.hasDamage
        // Frames arriving during this handshake accumulate from empty, so a
        // commit drops exactly the damage the delivered record covered.
        state.pendingDamage = nil
        state.hasPendingDamage = false
      }
      guard let bytes = state.encodedFrameBytes else {
        return 0
      }
      guard let outBuffer = unsafe outBuffer, capacity >= bytes.count else {
        // A size query, or a copy whose buffer cannot hold the record: no
        // bytes left the process, so no state ratchets. The client retries
        // with the reported size.
        return bytes.count
      }
      unsafe outBuffer.update(from: bytes, count: bytes.count)
      if let candidate = state.candidateEncodingState {
        state.webEncodingState = candidate
        state.candidateEncodingState = nil
        if let issue = state.candidateRuntimeIssue {
          AndroidIssueLog.write(issue)
          state.candidateRuntimeIssue = nil
        }
        state.candidateDamage = nil
        state.hasCandidateDamage = false
      }
      return bytes.count
    }
  }

  /// Folds an abandoned candidate's damage back into the live accumulator and
  /// returns the union the next encode must cover.
  private static func unionAccumulatedDamage(
    _ state: inout AndroidHostSceneHostState
  ) -> (damage: HostDamage?, hasDamage: Bool) {
    guard state.hasCandidateDamage else {
      return (state.pendingDamage, state.hasPendingDamage)
    }
    guard state.hasPendingDamage else {
      return (state.candidateDamage, true)
    }
    return (unionDamage(state.candidateDamage, state.pendingDamage), true)
  }

  /// Drops the encode-at-copy scratch and any uncommitted candidate, folding
  /// the candidate's damage back so the next encode still covers it.
  private static func invalidateEncodeScratch(
    _ state: inout AndroidHostSceneHostState
  ) {
    let restored = unionAccumulatedDamage(&state)
    state.pendingDamage = restored.damage
    state.hasPendingDamage = restored.hasDamage
    state.candidateDamage = nil
    state.hasCandidateDamage = false
    state.candidateEncodingState = nil
    state.candidateRuntimeIssue = nil
    state.encodedFrameBytes = nil
    state.encodedUpToRevision = nil
  }

  func updateFocusIndicator(
    _ indicator: FocusIndicator
  ) {
    state.withLock { state in
      state.focusIndicator = indicator
    }
  }

  func updateLastErrorDescription(
    _ description: String
  ) {
    state.withLock { state in
      state.lastErrorDescription = description
    }
  }

  func updateResize(
    surfaceSize: CellSize,
    cellPixelSize: PixelSize
  ) {
    state.withLock { state in
      state.surfaceSize = surfaceSize
      state.cellPixelSize = cellPixelSize
    }
  }

  /// Records the app's latest clipboard write, replacing any write the client
  /// has not drained yet. The result is admission: `true` only for a write the
  /// client can deliver.
  ///
  /// An empty write clears the clipboard. It is admitted, and replaces pending
  /// text, only for a client that takes clipboard text (see
  /// `takePendingClipboardBytes`). For a client limited to the 1.0 size/copy
  /// convention it is refused and leaves pending text untouched, because that
  /// convention cannot tell a 0-byte payload from "nothing pending".
  func recordClipboardWrite(
    _ text: String
  ) -> Bool {
    guard text.utf8.count <= HostWireBudget.recordBytes else { return false }
    return state.withLock { state in
      guard !text.isEmpty || state.clientTakesClipboardText else { return false }
      state.pendingClipboardText = text
      return true
    }
  }

  /// Copies the pending clipboard text as UTF-8 into `outBuffer`, draining it on
  /// a successful copy. Mirrors `copyLatestFrameBytes`: a `nil` buffer or an
  /// undersized `capacity` is a size query that reports the byte count without
  /// draining, so the two-call (size-then-copy) ABI handshake delivers a copy
  /// exactly once.
  ///
  /// This is the ABI 1.0 convention: 0 means "nothing pending". An empty
  /// pending write, which exists only for a client that also takes, is neither
  /// reported nor drained here, so this call can never drop one silently.
  func copyPendingClipboardBytes(
    to outBuffer: UnsafeMutablePointer<UInt8>?,
    capacity: Int
  ) -> Int {
    state.withLock { state in
      guard state.pendingClipboardText?.isEmpty == false else { return 0 }
      return unsafe Self.drainClipboard(&state, to: outBuffer, capacity: capacity) ?? 0
    }
  }

  /// The ABI 1.1 convention: `nil` when no write is pending, otherwise the
  /// pending text's UTF-8 byte count, which is 0 for an empty write. A non-`nil`
  /// buffer with enough capacity copies the text and drains it; an empty text
  /// needs no capacity. Any call marks the client as one that can observe an
  /// empty write, which is what lets `recordClipboardWrite` admit one.
  func takePendingClipboardBytes(
    to outBuffer: UnsafeMutablePointer<UInt8>?,
    capacity: Int
  ) -> Int? {
    state.withLock { state in
      state.clientTakesClipboardText = true
      return unsafe Self.drainClipboard(&state, to: outBuffer, capacity: capacity)
    }
  }

  private static func drainClipboard(
    _ state: inout AndroidHostSceneHostState,
    to outBuffer: UnsafeMutablePointer<UInt8>?,
    capacity: Int
  ) -> Int? {
    guard let text = state.pendingClipboardText else {
      return nil
    }
    let bytes = Array(text.utf8)
    guard let outBuffer = unsafe outBuffer, capacity >= bytes.count else {
      return bytes.count
    }
    unsafe outBuffer.update(from: bytes, count: bytes.count)
    state.pendingClipboardText = nil
    return bytes.count
  }

  /// More undelivered requests than taps, key presses and authored calls
  /// produce between two client polls. The next request is refused.
  private static let pendingLinkLimit = 16
  /// The Kotlin URI policy treats a longer destination as malformed; refusing
  /// it here keeps it off the ABI.
  private static let linkDestinationByteLimit = 8192

  /// Queues a destination for the client. `false` means nothing will open:
  /// no client polls link requests, the destination is empty or over the
  /// byte limit, or the queue is full.
  func recordOpenLink(
    _ destination: String
  ) -> Bool {
    guard !destination.isEmpty, destination.utf8.count <= Self.linkDestinationByteLimit else {
      return false
    }
    return state.withLock { state in
      guard state.hasLinkConsumer, state.pendingLinkDestinations.count < Self.pendingLinkLimit
      else {
        return false
      }
      state.pendingLinkDestinations.append(destination)
      return true
    }
  }

  /// Copies the oldest pending link destination as UTF-8 into `outBuffer`,
  /// removing it on a successful copy. A `nil` buffer or an undersized
  /// `capacity` is a size query that removes nothing, so the two-call ABI
  /// handshake delivers each request exactly once. Every call, a size query
  /// included, registers the client as a link consumer.
  func copyPendingLinkBytes(
    to outBuffer: UnsafeMutablePointer<UInt8>?,
    capacity: Int
  ) -> Int {
    state.withLock { state in
      state.hasLinkConsumer = true
      guard let destination = state.pendingLinkDestinations.first else {
        return 0
      }
      let bytes = Array(destination.utf8)
      guard let outBuffer = unsafe outBuffer, capacity >= bytes.count else {
        return bytes.count
      }
      unsafe outBuffer.update(from: bytes, count: bytes.count)
      state.pendingLinkDestinations.removeFirst()
      return bytes.count
    }
  }
}

public final class AndroidHostSceneHost {
  public let manifest: SceneManifest
  public let descriptor: SceneDescriptor
  public let rasterHost: NativeRasterHost
  @MainActor public let session: HostedSceneSession

  private let state: AndroidHostSceneHostStateBox

  @MainActor private var runTask: Task<Void, Never>?
  @MainActor private var hasStartedScene = false
  @MainActor private var acceptsInput = true
  /// The Kotlin host's declared wire capabilities from ``declareCapabilities``.
  /// An absent declaration keeps the defaults and today's bytes.
  /// Every Android host receives converged host wire frames.
  /// The declaration's one bit selects full or delta records.
  @MainActor package private(set) var wireCapabilities = HostWireCapabilities()

  @MainActor
  public convenience init<A: App>(
    app: A,
    sceneID: WindowIdentifier? = nil,
    style: AndroidHostStyle = .default
  ) throws {
    let manifest = SceneManifest(for: app)
    guard !manifest.scenes.isEmpty, let selectedSceneID = sceneID ?? manifest.defaultSceneID else {
      throw AppLaunchError.noScenes
    }
    try validateWindowSceneIdentifiers(manifest.scenes)
    guard let descriptor = manifest.scenes.first(where: { $0.id == selectedSceneID }) else {
      throw HostedSceneSessionError.sceneNotFound(selectedSceneID)
    }

    let state = AndroidHostSceneHostStateBox(
      AndroidHostSceneHostState(
        surfaceSize: HostWireBudget.initialSize(style.initialSurfaceSize),
        cellPixelSize: nil
      )
    )
    let rasterHost = NativeRasterHost(
      surfaceSize: HostWireBudget.initialSize(style.initialSurfaceSize),
      appearance: style.renderStyle.appearance,
      theme: style.renderStyle.theme,
      frameDelivery: .assumedMainActor,
      onFrame: { frame in
        state.updateFrame(frame, style: style)
      },
      onClipboardWrite: { text in
        state.recordClipboardWrite(text)
      }
    )
    rasterHost.updateSurfaceCapabilities(
      cellPixelSize: nil,
      pointerInputCapabilities: Self.pointerInputCapabilities(metrics: nil)
    )
    // The runtime decides what a link activation is — a custom
    // `OpenLinkAction` and a disabled link never arrive here — and the Kotlin
    // host owns the Android dispatch. See `copyPendingOpenLink`.
    rasterHost.setLinkOpener { destination in
      state.recordOpenLink(destination.rawValue)
    }
    let session = try HostedSceneSession(
      for: app,
      sceneID: selectedSceneID,
      host: rasterHost,
      renderMode: .sync,
      runtimeIssueSink: .logcat,
      onFocusIndicatorChange: { indicator in
        state.updateFocusIndicator(indicator)
      }
    )

    self.init(
      manifest: manifest,
      descriptor: descriptor,
      rasterHost: rasterHost,
      session: session,
      state: state
    )
  }

  @MainActor
  private init(
    manifest: SceneManifest,
    descriptor: SceneDescriptor,
    rasterHost: NativeRasterHost,
    session: HostedSceneSession,
    state: AndroidHostSceneHostStateBox
  ) {
    self.manifest = manifest
    self.descriptor = descriptor
    self.rasterHost = rasterHost
    self.session = session
    self.state = state
  }

  public var latestFrame: SemanticFrame? {
    state.latestFrame
  }

  /// The bytes of the last frame a consumer copied across the ABI. `nil`
  /// until the host first consumes a frame. Encoding happens at copy time
  /// (encode-at-copy), so frames the poll skips are never serialized.
  public var latestFrameBytes: [UInt8]? {
    state.latestFrameBytes
  }

  /// How many frame records have been encoded for consumption — the
  /// encode-at-copy test seam: committed-but-never-copied frames must not
  /// advance it, while a requested same-sequence resync re-encode must.
  package var consumedFrameEncodeCount: Int {
    state.encodedFrameCount
  }

  /// Test-only deterministic epoch pin for the host-wire conformance oracle;
  /// see `AndroidHostSceneHostStateBox.pinWireEncodingEpoch(_:)`.
  func pinWireEncodingEpoch(
    _ epochID: HostWireEpochID
  ) {
    state.pinWireEncodingEpoch(epochID)
  }

  public var latestEncodingErrorDescription: String? {
    state.latestEncodingErrorDescription
  }

  public var focusIndicator: FocusIndicator {
    state.focusIndicator
  }

  public var surfaceSize: CellSize {
    state.surfaceSize
  }

  public var cellPixelSize: PixelSize? {
    state.cellPixelSize
  }

  public var lastErrorDescription: String? {
    state.lastErrorDescription
  }

  /// Declares the host's wire capabilities from a `caps`-shaped JSON object
  /// (see `HostWireSchema.capabilityMappings` for the key set). Accepted
  /// only before the scene starts: capability-gated emission must never
  /// change shape mid-session. Returns whether the declaration was accepted.
  /// A rejected or malformed declaration keeps the defaults,
  /// which reproduce today's wire bytes exactly.
  @MainActor
  @discardableResult
  public func declareCapabilities(
    json: String
  ) -> Bool {
    guard !hasStartedScene else { return false }
    guard let capabilities = HostWireCapabilities.fromDeclarationJSON(json) else {
      report(.malformedCapabilities, detail: RuntimeIssue.detail(ofBytes: Array(json.utf8)))
      return false
    }
    wireCapabilities = capabilities
    state.declareWireCapabilities(capabilities)
    return true
  }

  /// Requests delivery-state repair from a `resync`-shaped JSON object.
  ///
  /// Unlike capability declaration, resync is valid throughout the session:
  /// it changes neither record shape nor connection epoch.
  @discardableResult
  public func requestResync(
    json: String
  ) -> Bool {
    guard let request = HostWireResyncRequest.fromRequestJSON(json) else {
      report(.malformedResync, detail: RuntimeIssue.detail(ofBytes: Array(json.utf8)))
      return false
    }
    state.requestResync(request)
    return true
  }

  private func report(_ reason: HostRecordDropReason, detail: String) {
    RuntimeIssueMailbox.record(reason.issue(detail: detail))
  }

  @MainActor
  public func start() {
    guard runTask == nil else {
      return
    }
    if hasStartedScene { state.beginSceneRun() }
    hasStartedScene = true
    acceptsInput = true

    #if os(Android)
      runTask = Task.immediate { @MainActor [weak self] in
        guard let self else {
          return
        }
        defer {
          runTask = nil
          acceptsInput = false
        }
        do {
          _ = try await session.start()
        } catch {
          // recovery-ok: the Android client reads it, and it ends the scene.
          state.updateLastErrorDescription(String(describing: error))
        }
      }
    #else
      runTask = Task { @MainActor [weak self] in
        guard let self else {
          return
        }
        defer {
          runTask = nil
          acceptsInput = false
        }
        do {
          _ = try await session.start()
        } catch {
          // recovery-ok: the Android client reads it, and it ends the scene.
          state.updateLastErrorDescription(String(describing: error))
        }
      }
    #endif
  }

  @MainActor
  public func stop() {
    acceptsInput = false
    session.stop()
  }

  /// Drives the Swift main-actor executor for one host frame, resuming any
  /// `@MainActor` continuations that became ready since the last tick (the run
  /// loop's own `await`, autonomous `.task` bodies, animation deadline wakes).
  /// The Android host has no OS run loop to drain the main-actor queue, so the
  /// render poll loop calls this each frame. See the internal
  /// `AndroidMainExecutorPump`.
  /// Returns a diagnostic status code (mirrored into the JNI bridge log).
  @MainActor
  @discardableResult
  public func tick() -> Int32 {
    #if os(Android)
      return AndroidMainExecutorPump.drainReadyJobs()
    #else
      return 0
    #endif
  }

  @MainActor
  public func resize(
    columns: Int,
    rows: Int,
    cellPixelWidth: Double,
    cellPixelHeight: Double
  ) {
    guard HostWireBudget.admits(.init(width: max(1, columns), height: max(1, rows))),
      cellPixelWidth.isFinite, cellPixelHeight.isFinite,
      cellPixelWidth >= 0, cellPixelWidth <= Double(HostWireBudget.gridDimension),
      cellPixelHeight >= 0, cellPixelHeight <= Double(HostWireBudget.gridDimension)
    else {
      return report(
        .rejectedSize,
        detail: "\(columns) by \(rows), cells of \(cellPixelWidth) by \(cellPixelHeight)")
    }
    let size = CellSize(
      width: max(1, columns),
      height: max(1, rows)
    )
    let cellPixelSize = PixelSize(
      width: max(1, Int(cellPixelWidth.rounded())),
      height: max(1, Int(cellPixelHeight.rounded()))
    )
    let metrics = CellPixelMetrics(
      width: cellPixelSize.width,
      height: cellPixelSize.height,
      source: .reported
    )

    state.updateResize(surfaceSize: size, cellPixelSize: cellPixelSize)
    rasterHost.updateSurfaceSize(size)
    rasterHost.updateSurfaceCapabilities(
      cellPixelSize: cellPixelSize,
      pointerInputCapabilities: Self.pointerInputCapabilities(metrics: metrics)
    )
    session.requestSurfaceRefresh()
  }

  /// The Android host's pointer declaration.
  ///
  /// `supportsScrollPanning` is on because touch *is* Android's scrolling
  /// paradigm: content follows the finger, and a drag that starts on a control
  /// becomes a scroll once it travels far enough. Published at construction as
  /// well as on resize so the first frame already pans — the surface would
  /// otherwise start at `.cellOnly` (desktop paradigm) until the first layout.
  private static func pointerInputCapabilities(
    metrics: CellPixelMetrics?
  ) -> PointerInputCapabilities {
    PointerInputCapabilities(
      precision: metrics.map { .subCell(source: .nativePixels, metrics: $0) } ?? .cell,
      supportsHover: true,
      supportsPreciseScroll: true,
      supportsScrollPanning: true
    )
  }

  @MainActor
  public func sendInput(
    _ bytes: [UInt8]
  ) {
    guard acceptsInput else { return }
    session.sendInput(bytes)
  }

  /// Queues one complete RS/newline-framed semantic action record. The return
  /// value reports ingress admission; the next frame carries runtime acceptance.
  /// A stopped run refuses new actions until start opens the next run.
  @MainActor
  package func sendAccessibilityAction(_ bytes: [UInt8]) -> Bool {
    send(bytes, parsedBy: AccessibilityActionWire.parseCommand)
  }

  /// Queues one complete RS/newline-framed input-method edit record: the whole
  /// text of the focused editor after the edit, its directed UTF-16 selection
  /// and its composing range (see `TextInputEditWire`). The return value
  /// reports ingress admission; the next frame's action response carries the
  /// runtime's acceptance. A stopped run refuses new edits.
  @MainActor
  package func sendTextInput(_ bytes: [UInt8]) -> Bool {
    send(bytes, parsedBy: TextInputEditWire.parseCommand)
  }

  @MainActor
  private func send(
    _ bytes: [UInt8],
    parsedBy parse: (String) throws(HostRecordDropReason) -> AccessibilityActionRequest
  ) -> Bool {
    guard acceptsInput else { return false }
    do throws(HostRecordDropReason) {
      guard bytes.first == 0x1E, bytes.last == 0x0A else { throw .interruptedRecord }
      guard let command = String(validating: bytes.dropFirst().dropLast(), as: UTF8.self) else {
        throw .invalidUTF8
      }
      session.send(.accessibility(try parse(command)))
      return true
    } catch {
      // recovery-reported: input.unreadableHostRecord
      RuntimeIssueMailbox.record(
        error.issue(detail: HostRecordDropReason.detail(ofRecord: bytes.dropFirst())))
      return false
    }
  }

  public func copyLatestFrameBytes(
    to outBuffer: UnsafeMutablePointer<UInt8>?,
    capacity: Int
  ) -> Int {
    unsafe state.copyEncodedFrameBytes(to: outBuffer, capacity: capacity)
  }

  /// Drains the latest app-requested clipboard text as UTF-8 bytes. The client
  /// polls this across the ABI and forwards the bytes to the system clipboard.
  ///
  /// A result of 0 means nothing is pending. This call neither reports nor
  /// drains an empty write; a client that delivers empty text polls
  /// ``takePendingClipboardText(to:capacity:)`` instead.
  public func copyPendingClipboardText(
    to outBuffer: UnsafeMutablePointer<UInt8>?,
    capacity: Int
  ) -> Int {
    unsafe state.copyPendingClipboardBytes(to: outBuffer, capacity: capacity)
  }

  /// Drains the latest app-requested clipboard text as UTF-8 bytes, telling an
  /// empty write from no write.
  ///
  /// Returns `nil` when nothing is pending. Otherwise returns the text's UTF-8
  /// byte count, which is 0 when the app asked to clear the clipboard. A `nil`
  /// or undersized buffer is a size query; a large-enough buffer copies the
  /// text and drains it. The first call tells the host that this client
  /// delivers empty text: until then an empty write is refused rather than
  /// admitted and never delivered.
  public func takePendingClipboardText(
    to outBuffer: UnsafeMutablePointer<UInt8>?,
    capacity: Int
  ) -> Int? {
    unsafe state.takePendingClipboardBytes(to: outBuffer, capacity: capacity)
  }

  /// Drains the oldest link destination the runtime's default open-link action
  /// requested, as UTF-8 bytes. The client polls this across the ABI and
  /// dispatches each destination once under its own URI policy.
  package func copyPendingOpenLink(
    to outBuffer: UnsafeMutablePointer<UInt8>?,
    capacity: Int
  ) -> Int {
    unsafe state.copyPendingLinkBytes(to: outBuffer, capacity: capacity)
  }
}

extension AndroidHostSceneHost: Sendable {}
