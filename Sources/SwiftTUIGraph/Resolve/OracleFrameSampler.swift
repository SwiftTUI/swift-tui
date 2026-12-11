import SwiftTUIPrimitives

/// The one frame sampler behind the soundness oracles.
///
/// A sampler answers one question for one frame of one graph: do the oracles
/// it serves run? The answer comes from the graph's monotonic frame counter
/// and the sampler's rate, never from a clock or a random number, so a run
/// replays exactly.
///
/// Two configurations use it. ``SoundnessProbeConfiguration/sampler`` serves
/// the reconciliation oracles and ``MemoSkipTrace/sampler`` serves the memo
/// shadow oracle. Each keeps the switch and the rate that its own environment
/// variables set. ``ViewGraph/beginFrame()`` asks both once per frame and
/// keeps the two answers on that graph (``ViewGraph/frameSampling``). A reader
/// asks the graph whose frame it is in, so two graphs alive in one process
/// cannot change each other's answer.
package struct OracleFrameSampler: Sendable, Equatable {
  /// Whether the oracles this sampler serves run at all.
  package var isEnabled: Bool

  /// Run the oracles on 1-in-`N` frames. Clamped to `>= 1` at read time so a
  /// `0` can never produce a `% 0` trap.
  package var sampleEveryNFrames: Int

  package init(isEnabled: Bool, sampleEveryNFrames: Int) {
    self.isEnabled = isEnabled
    self.sampleEveryNFrames = sampleEveryNFrames
  }

  /// Whether the frame with this ID runs the oracles. Always `false` while
  /// ``isEnabled`` is `false`.
  package func samples(frameID: UInt64) -> Bool {
    isEnabled && frameID % UInt64(max(1, sampleEveryNFrames)) == 0
  }

  /// Whether work on a graph that has not begun a frame runs the oracles.
  /// Such a graph has no frame to count, so only a sampler that takes every
  /// frame answers yes. At a lower rate the answer is no, so the checkpoint
  /// that a renderer makes before a graph's first frame runs no oracle.
  package var samplesBeforeFirstFrame: Bool {
    isEnabled && sampleEveryNFrames <= 1
  }

  /// The rate a sampler starts with: the override variable when it holds a
  /// positive integer, else the `@N` of the named `SWIFTTUI_TRACE` entry, else
  /// every frame under DEBUG and one frame in 256 in release.
  ///
  /// One in 256 is rare enough that oracle frames vanish in steady-state
  /// profiles, and frequent enough that a persistent unsoundness surfaces
  /// within seconds at interactive frame rates (F34, F90).
  package static func initialSampleEveryNFrames(
    environmentVariableName: String,
    trace: DebugTraceName
  ) -> Int {
    if let rawValue = FeatureFlags.environmentValue(named: environmentVariableName),
      let parsed = Int(rawValue), parsed > 0
    {
      return parsed
    }
    if let selected = DebugTraceSelection.current.entry(named: trace)?.sampleEveryNFrames {
      return selected
    }
    #if DEBUG
      return 1
    #else
      return 256
    #endif
  }
}

/// One graph's sampling answers for its current frame.
///
/// ``ViewGraph`` holds one value. It starts as ``beforeFirstFrame()``, and
/// ``ViewGraph/beginFrame()`` replaces it for each frame.
package struct OracleFrameSampling: Sendable, Equatable {
  /// The reconciliation soundness oracles run on this frame.
  package var soundnessOracles: Bool

  /// The memo shadow oracle observes this frame.
  package var memoShadowOracle: Bool

  package init(soundnessOracles: Bool, memoShadowOracle: Bool) {
    self.soundnessOracles = soundnessOracles
    self.memoShadowOracle = memoShadowOracle
  }

  /// The answers for a graph that has not begun a frame.
  @MainActor
  package static func beforeFirstFrame() -> OracleFrameSampling {
    OracleFrameSampling(
      soundnessOracles: SoundnessProbeConfiguration.sampler.samplesBeforeFirstFrame,
      memoShadowOracle: MemoSkipTrace.sampler.samplesBeforeFirstFrame
    )
  }

  /// The answers for the frame with this ID.
  @MainActor
  package static func latched(frameID: UInt64) -> OracleFrameSampling {
    OracleFrameSampling(
      soundnessOracles: SoundnessProbeConfiguration.sampler.samples(frameID: frameID),
      memoShadowOracle: MemoSkipTrace.sampler.samples(frameID: frameID)
    )
  }
}
