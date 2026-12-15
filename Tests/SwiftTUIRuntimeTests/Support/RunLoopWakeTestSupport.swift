@testable import SwiftTUIRuntime

extension RunLoop {
  /// Service one event batch through the same wake path as a running session.
  /// Tests can supply an exact batch and retain the frame count between wakes.
  func serviceTestWake(
    from eventPump: EventPump,
    acquiredFrames: inout Int
  ) async throws -> RunLoopExitReason? {
    var session = EventLoopSession(eventPump: eventPump, acquiredFrames: acquiredFrames)
    defer { acquiredFrames = session.acquiredFrames }
    return try await serviceWake(in: &session)?.exitReason
  }
}
