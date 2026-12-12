public import SwiftTUIRuntime

/// Explicit inputs for a snapshot test, without exposing graph or phase state.
@_spi(Testing) public struct ViewTestContext {
  public var identity: Identity
  public var environmentValues: EnvironmentValues
  public var invalidatedIdentities: Set<Identity>

  public init(
    identity: Identity = Identity(components: ["ViewTest"]),
    environmentValues: EnvironmentValues = .init(),
    invalidatedIdentities: Set<Identity> = []
  ) {
    self.identity = identity
    self.environmentValues = environmentValues
    self.invalidatedIdentities = invalidatedIdentities
  }
}

/// Snapshot facade for external view-library tests. It renders synchronously on
/// the main actor; it does not start application tasks or dispatch user input.
///
/// Each call is a one-shot render, and its behavior does not predict a session:
/// a write of a `State` value asks for no frame, no `onAppear` action runs, and
/// no view takes focus by itself. Use ``RunLoopTestHarness`` to test what a
/// session does.
///
/// A runtime issue that a render raises fails the test, unless the test
/// declared its code. See ``RuntimeIssueCollector``.
@MainActor
@_spi(Testing) public final class ViewTestRenderer {
  private var renderer = DefaultRenderer()
  private let issueCollector: RuntimeIssueCollector
  private let issueMailbox = RuntimeIssueMailbox.Contents()

  /// - Parameter expectedIssues: The codes of the runtime issues that the test
  ///   allows its views to raise.
  public init(expecting expectedIssues: Set<RuntimeIssue.Code> = []) {
    issueCollector = RuntimeIssueCollector(expecting: expectedIssues)
  }

  /// The runtime issues that the renders raised so far, each distinct one once.
  public var runtimeIssues: [RuntimeIssue] { issueCollector.issues }

  /// Drops retained rendering state. Previously returned values remain owned by
  /// their caller and are valid after another render, reset, or renderer teardown.
  public func reset() { renderer = DefaultRenderer() }

  public func render<Content: View>(
    _ content: Content,
    context: ViewTestContext = .init(),
    proposal: ProposedSize = .unspecified,
    frameInstant: MonotonicInstant = .now()
  ) -> RenderResult {
    let frame = RuntimeIssueMailbox.$substitute.withValue(issueMailbox) {
      renderer.render(
        content,
        context: .init(
          identity: context.identity,
          environmentValues: context.environmentValues,
          invalidatedIdentities: context.invalidatedIdentities
        ),
        proposal: proposal,
        frameInstant: frameInstant
      )
    }
    renderer.reportRuntimeIssues(of: frame, to: issueCollector.sink)
    // The public initializer deliberately does not retain the private phase trees.
    return RenderResult(
      rasterSurface: frame.rasterSurface,
      semanticSnapshot: frame.semanticSnapshot,
      hostDamage: frame.hostDamage,
      diagnostics: frame.diagnostics
    )
  }
}
