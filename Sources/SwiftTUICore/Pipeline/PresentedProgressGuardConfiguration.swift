/// Process-level switch for the Presented-Progress Guard
/// (`SWIFTTUI_PRESENTED_PROGRESS_GUARD`, opt-in).
///
/// With the guard on, a completed frame that differs from the last presented
/// surface is never drop-eligible
/// (``FrameDropBlocker/undeliveredHostDamage``): the bounded
/// completed-frame starvation backstop becomes the invariant "undelivered
/// pixels are never droppable", uniformly for every host. This is the Tier-2
/// insurance from docs/plans/2026-07-20-001 — the browser 0.1.9 coalescing
/// class cannot be re-entered through host configuration alone while the
/// guard is on. The default flip was measured against the plan's
/// pre-committed rusage A/B bound and DECLINED (2026-07-21): in the
/// drop-heavy browser regime the guard eliminates disposals at per-frame
/// cost parity, but its `.async` cadence (0.674 coverage) stays below the
/// 0.72 fix band that `async-no-cancel` reaches — so the mode remains the
/// cadence mechanism and the guard remains opt-in insurance.
///
/// The process default latches on first access. Tests can override it in
/// the task running a session without changing the policy of other runs.
@MainActor
package enum PresentedProgressGuardConfiguration {
  package static let environmentVariableName =
    FeatureGate.presentedProgressGuard.environmentVariableName

  private static let processDefault = FeatureGate.presentedProgressGuard.initialIsEnabled()
  @TaskLocal package static var override: Bool?
  package static var isEnabled: Bool { override ?? processDefault }
}
