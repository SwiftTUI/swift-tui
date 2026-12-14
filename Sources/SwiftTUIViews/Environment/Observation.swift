import Observation
import SwiftTUICore
import Synchronization

/// A ForEach producer runs even when its row is reused. Its new reads
/// replace only the producer's registration. The row's previous reads
/// must stay live until the body runs again. Both invalidate the row.
package struct ObservationRegistration: Hashable, Sendable {
  package enum Source: Sendable { case view, forEachProducer }
  var identity: Identity
  var source: Source
}

private struct PendingObservationChange: Sendable {
  var registration: ObservationRegistration
  var pass: UInt64
  var transaction: AnimationInvalidationSegment?

  init(registration: ObservationRegistration, pass: UInt64) {
    self.registration = registration
    self.pass = pass
    let segment = AnimationInvalidationSegment(
      identities: [registration.identity],
      animationRequest: AnimationContextStorage.currentRequest,
      animationBatchID: AnimationContextStorage.currentBatchID,
      isContinuous: AnimationContextStorage.currentIsContinuous,
      customValues: AnimationContextStorage.currentCustomValues,
      tracksVelocity: AnimationContextStorage.currentTracksVelocity)
    transaction = segment.isExplicit ? segment : nil
  }

  /// Only a published write submitted in the completion scope claims its batch.
  /// A draft fire has no published reader until its frame commits.
  func submitTransaction(
    to invalidator: (any Invalidating)?, completion: AnimationCompletionScope? = nil
  ) -> Bool {
    guard let transaction, let invalidator = invalidator as? any AnimationAwareInvalidating
    else { return false }
    completion?.didSubmitInvalidation = true
    invalidator.requestInvalidation(
      of: transaction.identities, animation: transaction.animationRequest,
      batchID: transaction.animationBatchID, isContinuous: transaction.isContinuous,
      customValues: transaction.customValues, tracksVelocity: transaction.tracksVelocity)
    return true
  }
}

private struct WeakSendableInvalidator: Sendable {
  weak var value: (any ThreadSafeInvalidating)?
}

private final class ObservationReadCurrency: Sendable {
  private let current = Mutex(true)
  var isCurrent: Bool { current.withLock { $0 } }
  func invalidate() { current.withLock { $0 = false } }
}

/// All callback-visible registration state shares one lock. A fire racing
/// publication either joins the draft's held changes or the published queue;
/// it cannot append to a draft after its promotion has already drained.
private struct ObservationMailbox {
  struct Draft {
    var records: [ObservationRegistration: ObservationPassRecord] = [:]
    var heldChanges: [ObservationRegistration: PendingObservationChange] = [:]
  }

  var published: [ObservationRegistration: ObservationPassRecord] = [:]
  var drafts: [UInt64: Draft] = [:]
  var pendingChanges: [ObservationRegistration: PendingObservationChange] = [:]

  mutating func enqueue(_ change: PendingObservationChange) -> Bool {
    let registration = change.registration
    let pass = change.pass
    if published[registration]?.pass == pass {
      pendingChanges[registration] = change
      return true
    }
    if drafts[pass]?.records[registration]?.pass == pass {
      drafts[pass]?.heldChanges[registration] = change
    }
    // Unknown tokens belong to superseded, discarded, or pruned registrations.
    return false
  }
}

@MainActor
package final class ObservationBridge: Equatable {
  private var currentPass: UInt64 = 0
  // Pass identities are lifetime currency, not checkpoint state. Never rewind
  // when a speculative frame is discarded or a checkpoint is restored.
  private var nextPass: UInt64 = 0
  private nonisolated let mailbox = Mutex(ObservationMailbox())
  private weak var invalidator: (any Invalidating)?
  private weak var viewGraph: ViewGraph?
  private weak var activeDraft: ObservationBridgeDraft?
  private nonisolated let wakeInvalidator = Mutex<WeakSendableInvalidator>(.init())

  package init() {}

  nonisolated package static func == (lhs: ObservationBridge, rhs: ObservationBridge) -> Bool {
    lhs === rhs
  }

  package func attachInvalidator(_ invalidator: (any Invalidating)?) {
    self.invalidator = invalidator
    wakeInvalidator.withLock { $0.value = invalidator as? any ThreadSafeInvalidating }
  }

  package func attachViewGraph(_ viewGraph: ViewGraph?) {
    self.viewGraph = viewGraph
  }

  private func issuePass() -> UInt64 {
    precondition(nextPass < .max, "Observation pass identity exhausted")
    nextPass += 1
    return nextPass
  }

  package func beginTrackingPass() {
    currentPass = issuePass()
  }

  package func makeDraft(attaching viewGraph: ViewGraph?) -> ObservationBridgeDraft {
    drainPendingChanges()
    precondition(activeDraft == nil)
    let pass = issuePass()
    mailbox.withLock { $0.drafts[pass] = .init() }
    let draft = ObservationBridgeDraft(bridge: self, viewGraph: viewGraph, pass: pass)
    activeDraft = draft
    return draft
  }

  package func track<T>(
    identity: Identity, source: ObservationRegistration.Source = .view, _ apply: () -> T
  ) -> T {
    let registration = ObservationRegistration(identity: identity, source: source)
    let draft = activeDraft
    let pass = draft?.pass ?? currentPass
    let record = ObservationPassRecord(
      viewNodeID: ViewNodeContext.current?.viewNodeID,
      pass: pass
    )
    let currency = ObservationReadCurrency()
    let certificate = MemoObservationCertificate { [weak self] in
      guard currency.isCurrent, let self else { return false }
      if let owner = record.viewNodeID, self.viewGraph?.nodeForViewNodeID(owner) == nil {
        return false
      }
      return self.mailbox.withLock { mailbox in
        mailbox.published[registration] == record
          || mailbox.drafts[pass]?.records[registration] == record
      }
    }
    #if DEBUG
      certificate.observedChangeWhileRegistered = { [weak self] in
        guard !currency.isCurrent, let self else { return false }
        if let owner = record.viewNodeID, self.viewGraph?.nodeForViewNodeID(owner) == nil {
          return false
        }
        return self.mailbox.withLock { mailbox in
          mailbox.published[registration] == record
            || mailbox.drafts[pass]?.records[registration] == record
        }
      }
    #endif
    if draft != nil {
      mailbox.withLock { mailbox in
        precondition(mailbox.drafts[pass] != nil)
        mailbox.drafts[pass]?.records[registration] = record
      }
    } else {
      mailbox.withLock { $0.published[registration] = record }
    }

    // Collapsed custom bodies can record several dependency sets at the same
    // identity. Every read in this pass remains live until a newer pass replaces
    // it; per-call replacement would silently drop enclosing bodies' reads.
    ViewNodeContext.current?.recordObservationCertificate(certificate)
    return MemoObservationCertificateScope.$current.withValue(certificate) {
      withObservationTracking {
        apply()
      } onChange: { [weak self] in
        currency.invalidate()
        self?.enqueueChange(registration: registration, pass: pass)
      }
    }
  }

  // Observation invokes this on the mutating executor. Only the synchronized
  // mailbox and a thread-safe invalidator are touched until the main-actor drain.
  private nonisolated func enqueueChange(
    registration: ObservationRegistration,
    pass: UInt64
  ) {
    let change = PendingObservationChange(registration: registration, pass: pass)
    guard mailbox.withLock({ $0.enqueue(change) }) else { return }
    let invalidator = wakeInvalidator.withLock { $0.value }
    if !change.submitTransaction(
      to: invalidator, completion: AnimationContextStorage.currentCompletionScope)
    {
      invalidator?.requestInvalidation(of: [registration.identity])
    }
  }

  /// Marks the graph at frame head, discarding fires already absorbed by a
  /// newer evaluation and coalescing all remaining fires for each identity.
  package func drainPendingChanges() {
    let identities = mailbox.withLock { mailbox -> [Identity] in
      let identities = mailbox.pendingChanges.values.compactMap { change in
        mailbox.published[change.registration]?.pass == change.pass
          ? change.registration.identity : nil
      }
      mailbox.pendingChanges.removeAll(keepingCapacity: true)
      return identities
    }
    for identity in Set(identities) {
      viewGraph?.scheduleEvaluationForObservationChange(observedBy: identity)
    }
  }

  package func prune(keeping identities: Set<Identity>) {
    prune(keepingIdentities: identities, liveNodeIDs: nil)
  }

  package func prune(keeping liveNodeIDs: Set<ViewNodeID>) {
    prune(keepingIdentities: nil, liveNodeIDs: liveNodeIDs)
  }

  private func prune(keepingIdentities identities: Set<Identity>?, liveNodeIDs: Set<ViewNodeID>?) {
    mailbox.withLock { mailbox in
      var stale: [ObservationRegistration] = []
      for (registration, record) in mailbox.published {
        let isLive: Bool
        if let liveNodeIDs {
          // A ForEach calls its producer before the row exists, with the
          // parent as the current node. At frame end the row itself owns
          // the registration, even if the parent survives its removal.
          let owner =
            registration.source == .forEachProducer
            ? viewGraph?.node(at: registration.identity)?.viewNodeID : record.viewNodeID
          isLive = owner.map { liveNodeIDs.contains($0) } ?? false
        } else {
          isLive = identities?.contains(registration.identity) ?? false
        }
        if !isLive { stale.append(registration) }
      }
      for registration in stale {
        mailbox.published.removeValue(forKey: registration)
        mailbox.pendingChanges.removeValue(forKey: registration)
      }
    }
  }

  fileprivate func finishRecording(_ draft: ObservationBridgeDraft) {
    if activeDraft === draft { activeDraft = nil }
  }

  fileprivate func resumeRecording(_ draft: ObservationBridgeDraft) {
    precondition(activeDraft == nil || activeDraft === draft)
    activeDraft = draft
  }

  fileprivate func publish(_ draft: ObservationBridgeDraft) {
    finishRecording(draft)
    currentPass = draft.pass
    viewGraph = draft.viewGraph
    let promoted = mailbox.withLock { mailbox -> [PendingObservationChange] in
      guard let pendingDraft = mailbox.drafts.removeValue(forKey: draft.pass) else {
        preconditionFailure("Cannot publish a retired observation draft")
      }
      for (registration, record) in pendingDraft.records {
        mailbox.published[registration] = record
      }
      var promoted: [PendingObservationChange] = []
      for (registration, change) in pendingDraft.heldChanges
      where mailbox.published[registration]?.pass == change.pass {
        mailbox.pendingChanges[registration] = change
        promoted.append(change)
      }
      return promoted
    }
    let plain = Set(
      promoted.compactMap {
        $0.submitTransaction(to: invalidator) ? nil : $0.registration.identity
      })
    if !plain.isEmpty { invalidator?.requestInvalidation(of: plain) }
  }

  fileprivate nonisolated func discardDraftWindowChanges(forPass pass: UInt64) {
    _ = mailbox.withLock { $0.drafts.removeValue(forKey: pass) }
  }
}

@MainActor
package final class ObservationBridgeDraft {
  private let bridge: ObservationBridge
  fileprivate weak var viewGraph: ViewGraph?
  fileprivate let pass: UInt64
  private var didCommit = false
  private var didDiscard = false

  fileprivate init(bridge: ObservationBridge, viewGraph: ViewGraph?, pass: UInt64) {
    self.bridge = bridge
    self.viewGraph = viewGraph
    self.pass = pass
  }

  deinit {
    bridge.discardDraftWindowChanges(forPass: pass)
  }

  package func commit() {
    precondition(!didCommit && !didDiscard)
    bridge.publish(self)
    didCommit = true
  }

  package func suspendRecording() {
    precondition(!didCommit && !didDiscard)
    bridge.finishRecording(self)
  }

  package func resumeRecording() {
    precondition(!didCommit && !didDiscard)
    bridge.resumeRecording(self)
  }

  package func discard() {
    precondition(!didCommit && !didDiscard)
    bridge.discardDraftWindowChanges(forPass: pass)
    bridge.finishRecording(self)
    didDiscard = true
  }
}

extension ObservationBridge {
  package struct Checkpoint {
    package var currentPass: UInt64
    package var observedPasses: [ObservationRegistration: ObservationPassRecord]
    package var invalidator: (any Invalidating)?
    package var viewGraph: ViewGraph?
  }

  package func makeCheckpoint() -> Checkpoint {
    Checkpoint(
      currentPass: currentPass,
      observedPasses: mailbox.withLock { $0.published },
      invalidator: invalidator,
      viewGraph: viewGraph
    )
  }

  package func restoreCheckpoint(_ checkpoint: Checkpoint) {
    // Restore retires draft mailbox state. Reject an active recorder here,
    // before mutation, instead of failing later when its owner tries to commit.
    precondition(
      activeDraft == nil, "Cannot restore observation checkpoint while recording a draft")
    currentPass = checkpoint.currentPass
    nextPass = max(nextPass, currentPass)
    mailbox.withLock { mailbox in
      mailbox.published = checkpoint.observedPasses
      mailbox.drafts.removeAll()
      mailbox.pendingChanges = mailbox.pendingChanges.filter { registration, change in
        mailbox.published[registration]?.pass == change.pass
      }
    }
    activeDraft = nil
    attachInvalidator(checkpoint.invalidator)
    viewGraph = checkpoint.viewGraph
  }
}

package struct ObservationPassRecord: Equatable, Sendable {
  package var viewNodeID: ViewNodeID?
  package var pass: UInt64

  package init(viewNodeID: ViewNodeID?, pass: UInt64) {
    self.viewNodeID = viewNodeID
    self.pass = pass
  }
}
