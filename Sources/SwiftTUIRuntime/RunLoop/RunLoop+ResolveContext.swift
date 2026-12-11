import SwiftTUICore
import SwiftTUIViews

// Runtime environment-action factories (focus reset, clipboard read/write)
// live in `RunLoop+EnvironmentActions.swift`.
extension RunLoop {
  package func resolveContext(
    for scheduledFrame: ScheduledFrame,
    frameInstant: MonotonicInstant = .now(),
    hostConfiguration: HostLayoutConfiguration? = nil
  ) -> ResolveContext {
    let hostConfiguration = hostConfiguration ?? presentationSurface.hostLayoutConfiguration()
    synchronizeInputCapabilities()
    let causeSummary = scheduledFrame.causes
      .map(\.rawValue)
      .sorted()
      .joined(separator: "+")
    var effectiveEnvironmentValues = environmentValues
    effectiveEnvironmentValues.terminalAppearance = hostConfiguration.appearance
    effectiveEnvironmentValues.theme = hostConfiguration.theme
    effectiveEnvironmentValues.terminalSize = hostConfiguration.size
    effectiveEnvironmentValues.hostParagraphSpacing = hostConfiguration.paragraphSpacing
    if let cellPixelSize = hostConfiguration.graphics.cellPixelSize {
      effectiveEnvironmentValues.cellPixelMetrics = CellPixelMetrics(
        width: cellPixelSize.width,
        height: cellPixelSize.height,
        source: .reported
      )
    } else {
      effectiveEnvironmentValues.cellPixelMetrics = .estimated
    }
    effectiveEnvironmentValues.pointerInputCapabilities =
      hostConfiguration.pointer
    effectiveEnvironmentValues.focusedIdentity = focusTracker.currentFocusIdentity
    effectiveEnvironmentValues.focusedValues = currentFocusedValues
    effectiveEnvironmentValues.pressedIdentity = pressedIdentity
    effectiveEnvironmentValues.pointerPressedIdentity = pointerPressedIdentity
    effectiveEnvironmentValues.accessibilityPreferences =
      effectiveAccessibilityPreferences(hostConfiguration: hostConfiguration)
    effectiveEnvironmentValues.stableOutput = runtimeConfiguration.stableOutput
    effectiveEnvironmentValues.cursorFollowsFocus =
      runtimeConfiguration.cursorFollowsFocus
      || usesTerminalCursorForTextInput
    if effectiveEnvironmentValues.openLinkAction.isPlaceholder {
      effectiveEnvironmentValues.openLinkAction = systemOpenLinkAction(
        presentingOn: presentationSurface)
    }
    if effectiveEnvironmentValues.requestTermination.isPlaceholder {
      effectiveEnvironmentValues.requestTermination = runtimeRequestTerminationAction()
    }
    if effectiveEnvironmentValues.resetFocus.isPlaceholder {
      effectiveEnvironmentValues.resetFocus = runtimeResetFocusAction()
    }
    if effectiveEnvironmentValues.clipboardWriteAction.isPlaceholder {
      effectiveEnvironmentValues.clipboardWriteAction = runtimeClipboardWriteAction()
    }
    if effectiveEnvironmentValues.clipboardReadAction.isPlaceholder {
      effectiveEnvironmentValues.clipboardReadAction = runtimeClipboardReadAction()
    }
    if effectiveEnvironmentValues.terminalHandoff.isPlaceholder {
      effectiveEnvironmentValues.terminalHandoff = runtimeTerminalHandoffAction()
    }
    // Batches the scheduler's latest-wins coalescing displaced never ride a
    // frame, so their `withAnimation` completions must be parked here or
    // they would never fire (F117). Parked regardless of reduced motion —
    // a superseded batch's animations were dropped either way.
    if !scheduledFrame.supersededAnimationBatchIDs.isEmpty {
      renderer.internalAnimationController.parkSupersededBatchCompletions(
        scheduledFrame.supersededAnimationBatchIDs,
        at: frameInstant
      )
    }
    var transactionSnapshot = TransactionSnapshot(debugSignature: causeSummary)
    var animationSegments = scheduledFrame.animationSegments
    if effectiveEnvironmentValues.renderingReduceMotion {
      // SwiftUI's reduced-motion contract: the state change applies
      // instantly AND the `withAnimation(_:completion:)` closure still
      // fires. Nil-ing the batch ID below means no animation will ever
      // retain the batch, so park its completion exactly like a
      // superseded batch (immediate deadline — fires on the next
      // controller tick). Without the park the registered completion was
      // orphaned: a live awaiter hung forever and the non-empty ledger
      // raised the `.animationCompletion` frame-drop blocker for the
      // whole session (F134).
      let reducedBatchIDs = scheduledFrame.liveAnimationBatchIDs
      if !reducedBatchIDs.isEmpty {
        renderer.internalAnimationController.parkSupersededBatchCompletions(
          reducedBatchIDs,
          at: frameInstant
        )
      }
      transactionSnapshot.animationRequest = .disabled
      transactionSnapshot.animationBatchID = nil
      animationSegments.removeAll(keepingCapacity: false)
    }
    // Phase 3's ``diffAndEnqueue`` retargets in-flight animations correctly via
    // ``sample(existing, at:)`` + ``effectiveFrom``. The scheduler stays
    // animation-unaware; all retarget state lives on the controller.
    var context = ResolveContext(
      identity: rootIdentity,
      environment: environment,
      environmentValues: effectiveEnvironmentValues,
      transaction: transactionSnapshot,
      invalidatedIdentities: focusNarrowedInvalidationIdentities(for: scheduledFrame),
      draftActionRegistry: liveActionRegistry,
      draftKeyHandlerRegistry: liveKeyHandlerRegistry,
      draftLifecycleRegistry: liveLifecycleRegistry,
      draftTaskRegistry: liveTaskRegistry,
      applyEnvironmentValues: true
    )
    context.animationSegments = animationSegments
    context.rootEvaluationReason = scheduledFrame.rootEvaluationReason
    context.draftPointerHandlerRegistry = livePointerHandlerRegistry
    context.draftTerminationRegistry = liveTerminationRegistry
    context.draftGestureRegistry = liveGestureRegistry
    context.draftGestureStateRegistry = liveGestureStateRegistry
    context.draftDefaultFocusRegistry = liveDefaultFocusRegistry
    context.draftFocusBindingRegistry = liveFocusBindingRegistry
    context.draftFocusedValuesRegistry = liveFocusedValuesRegistry
    context.draftScrollPositionRegistry = liveScrollPositionRegistry
    context.propagated.liveScrollPositionRegistry = liveScrollPositionRegistry
    context.draftPreferenceObservationRegistry = livePreferenceObservationRegistry
    context.draftCommandRegistry = liveCommandRegistry
    context.draftDropDestinationRegistry = liveDropDestinationRegistry
    context.invalidationProxy = .init(invalidator: scheduler)
    context.observationBridge = observationBridge
    context.requestDeadline = { [weak scheduler] in scheduler?.requestDeadline($0) }
    context.makeGestureDeadline = { [scheduler] in
      scheduler.makeDeadlineHandle()
    }
    return context
  }

  /// One live policy for rendering and input-driven motion. Explicit runtime
  /// preferences take precedence over the host and native discovery.
  func effectiveAccessibilityPreferences(
    hostConfiguration: HostLayoutConfiguration? = nil
  ) -> AccessibilityPreferences {
    let host = hostConfiguration ?? presentationSurface.hostLayoutConfiguration()
    var preferences = runtimeConfiguration.accessibilityPreferences.inheriting(
      host.accessibilityPreferences.inheriting(
        AccessibilityPreferences(reduceMotion: host.reduceMotion)))
    if runtimeConfiguration.motion == .reduced {
      preferences.reduceMotion = true
    }
    return preferences
  }

  package func proposal(hostConfiguration: HostLayoutConfiguration? = nil) -> ProposedSize {
    if let proposalOverride {
      return proposalOverride
    }

    let size = hostConfiguration?.size ?? presentationSurface.surfaceSize
    return .init(width: size.width, height: size.height)
  }
}
