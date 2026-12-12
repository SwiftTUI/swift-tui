import SwiftTUICore

/// An animated activity indicator.
///
/// The spinner's glyph frames, cadence, and paint come from the nearest
/// `spinnerStyle(_:)` environment value; the primitive owns the animation
/// task, iteration state, cancellation identity, stage semantics, and
/// reduced-motion behavior. Custom frame sequences use `GlyphSpinnerStyle`.
/// The accessible progress indicator reports stable inactive, in-progress or
/// completed state; glyph ticks do not change its name or value description.
/// Use `accessibilityLabel(_:)` to name the task. It has no actions, keyboard
/// focus stop or automatic live announcements.
///
/// An invalid resolved style (empty active frames, a non-positive cadence,
/// frames of zero or mixed cell width) renders the automatic style instead and
/// reports one `style.invalidResolution` issue per spinner and issue text:
/// the fallback keeps animating, and each tick re-validates the same style,
/// so the report repeats only when the style value changes.
public struct Spinner: View {
  public init(stage: Stage = .active) {
    self.stage = stage
  }

  let stage: Stage
  @State var iteration: Int = 0

  public var body: some View {
    // The spinner's own node, captured here: a tick invalidation re-runs
    // only the innermost environment closure, whose current node is a
    // descendant, and the reported-issue record must live on one node.
    let owner = ViewNodeContext.current
    return EnvironmentReader(\.spinnerStyle) { spinnerStyle in
      EnvironmentReader(\.renderingReduceMotion) { accessibilityReduceMotion in
        EnvironmentReader(\.styleEnvironmentSnapshot) { styleEnvironment in
          spinnerBody(
            resolvedStyle: resolvedStyle(
              style: spinnerStyle,
              accessibilityReduceMotion: accessibilityReduceMotion,
              styleEnvironment: styleEnvironment,
              owner: owner
            ),
            accessibilityReduceMotion: accessibilityReduceMotion
          )
        }
      }
    }
    .semanticMetadata(accessibilityMetadata)
  }

  private var accessibilityMetadata: SemanticMetadata {
    var metadata = SemanticMetadata(accessibilityRole: .progressBar, accessibilityLabel: "Progress")
    let value: AccessibilityValue? =
      switch stage {
      case .inactive: .number(0)
      case .active: nil
      case .finished: .number(1)
      }
    let description =
      switch stage {
      case .inactive: "Inactive"
      case .active: "In progress"
      case .finished: "Completed"
      }
    metadata.accessibilityControl = .init(actions: [], value: value, minimum: 0, maximum: 1)
    metadata.accessibilityProperties = .init(valueDescription: description)
    return metadata
  }

  @MainActor
  private func resolvedStyle(
    style: AnySpinnerStyle,
    accessibilityReduceMotion: Bool,
    styleEnvironment: StyleEnvironmentSnapshot,
    owner: SwiftTUICore.ViewNode?
  ) -> ResolvedSpinnerStyle {
    let resolvedStyle = style.resolveStyle(
      for: SpinnerStyleConfiguration(
        stage: stage,
        accessibilityReduceMotion: accessibilityReduceMotion,
        styleEnvironment: styleEnvironment
      )
    )
    var problems: [String] = []
    if resolvedStyle.activeFrames.isEmpty {
      problems.append("active frames are empty")
    }
    if resolvedStyle.interval <= .zero {
      problems.append("interval is not positive")
    }
    let frameWidths = Set(resolvedStyle.activeFrames.map(Self.frameCellWidth(of:)))
    if frameWidths.contains(0) {
      problems.append("active frames have zero terminal-cell width")
    }
    if frameWidths.count > 1 {
      problems.append("active frames mix terminal-cell widths \(frameWidths.sorted())")
    }
    if problems.isEmpty {
      // A valid style clears the record, so a later regression to the same
      // invalid style is a style change and reports again.
      Self.setReportedInvalidResolution(nil, on: owner)
    }
    return StyleMisuse.validatedResolvedStyle(
      resolvedStyle,
      problems: problems,
      family: "SpinnerStyle",
      styleLabel: style.description,
      identity: nil,
      report: { issue in
        // The spinner body resolves in composed (non-primitive) context, so
        // the issue rides the imperative queue and surfaces at the next
        // frame head — the `forEach.staleElementBindingWrite` route. That
        // queue dedupes only until the frame drains, while the automatic
        // fallback keeps ticking and every tick re-validates this style, so
        // the node remembers the issue it last reported and reports once
        // per spinner and issue text until the style value changes.
        guard Self.reportedInvalidResolution(on: owner) != issue.message else {
          return
        }
        Self.setReportedInvalidResolution(issue.message, on: owner)
        RuntimeIssueMailbox.record(issue)
      },
      fallback: {
        AnySpinnerStyle.automatic.resolveStyle(
          for: SpinnerStyleConfiguration(
            stage: stage,
            accessibilityReduceMotion: accessibilityReduceMotion,
            styleEnvironment: styleEnvironment
          )
        )
      }
    )
  }

  /// Framework-reserved slot ordinal on the spinner's node, in the negative
  /// range `StateSlotOrdinals` hands out (`menuExpansion` is -12_000_000):
  /// the issue text last reported for an invalid resolved style, or `nil`.
  private static let reportedInvalidResolutionOrdinal = -13_000_000

  /// The slot is materialized only once a report happens, so a spinner with
  /// a valid style hosts no extra state.
  @MainActor
  private static func reportedInvalidResolution(
    on owner: SwiftTUICore.ViewNode?
  ) -> String? {
    guard let owner, owner.hasStateSlot(ordinal: reportedInvalidResolutionOrdinal) else {
      return nil
    }
    return owner.primedStateSlot(ordinal: reportedInvalidResolutionOrdinal, seed: nil as String?)
  }

  /// Silent by design: the record is resolve-time bookkeeping, and an
  /// invalidating write from inside the body would schedule a needless frame.
  @MainActor
  private static func setReportedInvalidResolution(
    _ message: String?,
    on owner: SwiftTUICore.ViewNode?
  ) {
    guard let owner, reportedInvalidResolution(on: owner) != message else {
      return
    }
    owner.setStateSlotSilently(ordinal: reportedInvalidResolutionOrdinal, value: message)
  }

  private static func frameCellWidth(of frame: String) -> Int {
    frame.reduce(0) { width, character in
      width + cellWidth(of: character)
    }
  }

  @ViewBuilder
  private func spinnerBody(
    resolvedStyle: ResolvedSpinnerStyle,
    accessibilityReduceMotion: Bool
  ) -> some View {
    if accessibilityReduceMotion {
      spinnerText(resolvedStyle: resolvedStyle, accessibilityReduceMotion: true)
    } else {
      spinnerText(resolvedStyle: resolvedStyle, accessibilityReduceMotion: false)
        .task(
          id: SpinnerTaskKey(
            activeFrames: resolvedStyle.activeFrames,
            stage: stage,
            interval: resolvedStyle.interval
          )
        ) {
          switch stage {
          case .active:
            while !Task.isCancelled {
              // recovery-ok: cancelled, and the code below asks for that.
              try? await SpinnerTaskClock.sleep(resolvedStyle.interval)
              guard !Task.isCancelled else { return }
              let max = resolvedStyle.activeFrames.count
              var newIteration = iteration + 1
              newIteration %= max
              iteration = newIteration
            }
          case .finished, .inactive:
            break
          }
        }
    }
  }

  @ViewBuilder
  private func spinnerText(
    resolvedStyle: ResolvedSpinnerStyle,
    accessibilityReduceMotion: Bool
  ) -> some View {
    Group {
      switch stage {
      case .active:
        if accessibilityReduceMotion {
          Text(resolvedStyle.activeFrames.first ?? resolvedStyle.inactiveFrame)
        } else {
          Text(
            resolvedStyle.activeFrames[safe: iteration]
              ?? resolvedStyle.activeFrames.first
              ?? resolvedStyle.inactiveFrame
          )
        }
      case .finished:
        Text(resolvedStyle.finishedFrame)
      case .inactive:
        Text(resolvedStyle.inactiveFrame)
      }
    }
    .modifier(SpinnerForegroundModifier(foregroundStyle: resolvedStyle.foregroundStyle))
  }

  public enum Stage: Hashable, Sendable, CustomStringConvertible {
    case inactive
    case active
    case finished
    public var description: String {
      switch self {
      case .inactive: "inactive"
      case .active: "active"
      case .finished: "finished"
      }
    }
  }
}

/// Task-scoped cadence dependency; production uses the continuous clock.
package enum SpinnerTaskClock {
  /// The cadence dependency as a nominal type. A task-local whose value type
  /// is an `async` function type crashed release builds inside
  /// `swift_task_localValuePush` with null value-type metadata (Swift 6.3.3,
  /// macOS and Linux); a struct's metadata is static, so the binding is sound.
  package struct Sleep: Sendable {
    private let sleep: @Sendable (Duration) async throws -> Void

    package init(_ sleep: @escaping @Sendable (Duration) async throws -> Void) {
      self.sleep = sleep
    }

    package func callAsFunction(_ duration: Duration) async throws {
      try await sleep(duration)
    }
  }

  @TaskLocal package static var sleep = Sleep { duration in
    try await Task.sleep(for: duration)
  }

  /// Binds `sleep` around the synchronous `operation`, so a task started
  /// inside it inherits the binding. Tests bind through here.
  package static func withSleep(_ sleep: Sleep, perform operation: () throws -> Void) rethrows {
    try $sleep.withValue(sleep, operation: operation)
  }
}

/// Applies the resolved style's paint only when one was resolved, so the
/// default (`nil`) path inherits the ambient foreground without adding a
/// styling node.
private struct SpinnerForegroundModifier: ViewModifier, Sendable {
  let foregroundStyle: AnyShapeStyle?

  func body(content: Content) -> some View {
    if let foregroundStyle {
      content.foregroundStyle(foregroundStyle)
    } else {
      content
    }
  }
}

/// Composite key used to drive the spinner's `.task(id:)` cancellation.
///
/// The resolved active frame sequence, the stage, and the cadence
/// participate, so changing any of them cancels the old tick loop cleanly.
/// Paint deliberately does not participate — a theme or
/// contrast change restyles the glyph without resetting the spinner's
/// phase — and replacing the style with one that resolves to the same
/// frames, cadence, and stage does not restart the loop.
private struct SpinnerTaskKey: Hashable, Sendable {
  let activeFrames: [String]
  let stage: Spinner.Stage
  let interval: Duration
}

extension Array {
  subscript(safe safe: Int) -> Element? {
    if safe < self.count {
      self[safe]
    } else {
      nil
    }
  }
}
