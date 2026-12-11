/// Why a frame must evaluate the view graph from its root instead of from its
/// dirty nodes.
///
/// A reason reaches a frame on one of two carriers. The carriers stay apart
/// because their lifetimes differ:
///
/// - A ``ScheduledFrame`` carries the reason that belongs to that one frame
///   request. The run loop copies it to the frame's root resolve context.
/// - The renderer's frame resolve state collects the reasons that callers
///   request for the next frame it prepares. Preparing that frame takes them.
///
/// Frame diagnostics name the carrier: `context_force_root` for a scheduled
/// frame's reason, and `frame_state_force_root` for the requested reasons,
/// followed by their raw values so that a root-forced frame names who asked.
package enum RootEvaluationReason: String, Hashable, Sendable, CaseIterable {
  /// The state that the run loop renders differs from the state of the last
  /// rendered frame. The run loop sets this reason on the scheduled frame.
  case externalStateChanged = "external_state_changed"
  /// A focus-synchronization rerender moved a scroll position. The move
  /// repositions viewport content and has no identity to invalidate.
  case focusSyncRerender = "focus_sync_rerender"
  /// A terminal handoff ended. The other program owned the screen and can have
  /// changed every cell.
  case terminalHandoff = "terminal_handoff"
  /// The caller named no cause.
  case unattributed = "unattributed"
}
