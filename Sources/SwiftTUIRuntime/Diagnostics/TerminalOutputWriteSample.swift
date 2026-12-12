import SwiftTUICore

/// One submission of terminal output and its fate.
///
/// The frame row in `frame-diagnostics.tsv` is emitted at commit, but the `write(2)` that
/// puts those bytes on the wire completes later on the output writer's
/// queue. The sink does not delay the frame row because a delay can reorder the sink contract.
/// A delay can also lose rows during teardown.
/// Instead, write completion is a separate record with the same run-loop frame ordinal.
/// A reducer can join the two records by `frame` and calculate input→write latency.
@_spi(Launch) public struct TerminalOutputWriteSample: Sendable {
  @_spi(Launch) public enum Outcome: String, Sendable {
    /// The submission reached `write(2)`.
    case written
    /// The controller failed after attempting this submission. A prefix may
    /// have reached the terminal; there is no successful completion timestamp.
    case failed
    /// A newer frame superseded it while it was still pending, or a write
    /// failure discarded it. These bytes never reached the terminal. The
    /// record exists so the join stays total and a dropped frame is visible
    /// as a drop rather than as a missing row.
    case superseded
  }

  /// Run-loop frame ordinal this submission carries, the same value as the
  /// `frame` column in `frame-diagnostics.tsv`.
  @_spi(Launch) public var frame: Int
  /// When the frame was handed to the output writer, on the main actor.
  @_spi(Launch) public var submittedAt: MonotonicInstant
  /// When `write(2)` returned, on the writer queue. `nil` when superseded or failed.
  @_spi(Launch) public var writtenAt: MonotonicInstant?
  /// UTF-8 byte count of the submitted emission.
  @_spi(Launch) public var bytes: Int
  @_spi(Launch) public var outcome: Outcome

  @_spi(Launch) public init(
    frame: Int,
    submittedAt: MonotonicInstant,
    writtenAt: MonotonicInstant?,
    bytes: Int,
    outcome: Outcome
  ) {
    self.frame = frame
    self.submittedAt = submittedAt
    self.writtenAt = writtenAt
    self.bytes = bytes
    self.outcome = outcome
  }
}

/// Sink for the write records of terminal output.
///
/// Conformers must accept calls from the output writer's queue and the main actor.
/// The main actor records submission and supersession.
/// The writer queue records completion.
@_spi(Launch) public protocol TerminalOutputWriteSink: Sendable {
  func record(_ sample: TerminalOutputWriteSample)
}

/// The run-loop frame ordinal currently being presented.
///
/// Published by the frame driver for the dynamic extent of the present call so
/// the terminal host can stamp the submission it hands to the output
/// writer. The writer's own sequence counter cannot serve as the join key: it
/// only advances when a frame actually emits bytes, so a cell-identical frame
/// desynchronises it from the run-loop frame ordinal that `frame-diagnostics.tsv` reports.
package enum PresentingFrameOrdinal {
  @TaskLocal package static var current: Int?
}

/// The scroll-translation candidate for the frame currently being presented
/// (R2.2), published by the frame driver for the dynamic extent of the
/// present call — the same channel as ``PresentingFrameOrdinal``, and for the
/// same reason: the host role protocols stay untouched while the
/// terminal host reads the frame-scoped value it needs. Consumers MUST
/// resolve it through
/// `TerminalOutputSession.outputTranslationCandidate(requested:)`
/// before the trust latch re-arms, exactly like the damage hint.
package enum PresentingScrollTranslation {
  @TaskLocal package static var current: ScrollTranslationCandidate?
}
