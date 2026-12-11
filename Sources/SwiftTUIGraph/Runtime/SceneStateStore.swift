/// Main-actor store for the state value that one scene's run loop carries.
///
/// A change to the value requests an invalidation. The view graph holds the
/// `@State` values of the views; they are not in this store.
@MainActor
public final class SceneStateStore<State: Equatable & Sendable> {
  private var storage: State
  public weak var invalidator: (any Invalidating)?
  public let invalidationIdentities: Set<Identity>

  public init(
    initialState: State,
    invalidationIdentities: Set<Identity> = [
      Identity(components: [] as [IdentityComponent])
    ]
  ) {
    storage = initialState
    self.invalidationIdentities = invalidationIdentities
  }

  public var state: State {
    storage
  }

  @discardableResult
  public func replace(with newState: State) -> Bool {
    guard newState != storage else {
      return false
    }
    storage = newState
    requestInvalidation()
    return true
  }

  @discardableResult
  public func mutate(_ update: (inout State) -> Void) -> Bool {
    var candidate = storage
    update(&candidate)
    guard candidate != storage else {
      return false
    }
    storage = candidate
    requestInvalidation()
    return true
  }

  private func requestInvalidation() {
    let animationRequest = AnimationContextStorage.currentRequest
    let batchID = AnimationContextStorage.currentBatchID
    let tracksVelocity = AnimationContextStorage.currentTracksVelocity
    if animationRequest != .inherit || batchID != nil || tracksVelocity,
      let animationAware = invalidator as? any AnimationAwareInvalidating
    {
      AnimationContextStorage.currentCompletionScope?.didSubmitInvalidation = true
      animationAware.requestInvalidation(
        of: invalidationIdentities,
        animation: animationRequest,
        batchID: batchID,
        isContinuous: AnimationContextStorage.currentIsContinuous,
        customValues: AnimationContextStorage.currentCustomValues,
        tracksVelocity: tracksVelocity
      )
    } else {
      invalidator?.requestInvalidation(of: invalidationIdentities)
    }
  }
}
