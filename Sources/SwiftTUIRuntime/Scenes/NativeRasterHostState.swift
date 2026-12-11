import SwiftTUICore

package struct HostedFrameWaiter: Sendable {
  var predicate: @Sendable (SemanticFrame) -> Bool
  var continuation: CheckedContinuation<SemanticFrame, Never>
}

package struct HostedFrameSequenceWaiter: Sendable {
  var predicate: @Sendable ([SemanticFrame]) -> Bool
  var continuation: CheckedContinuation<[SemanticFrame], Never>
}

package struct NativeRasterHostState: Sendable {
  var surfaceSize: CellSize
  var renderStyle: TerminalRenderStyle
  var graphicsCapabilities: TerminalGraphicsCapabilities
  var pointerInputCapabilities: PointerInputCapabilities
  var nextFrameSequence: SemanticFrameSequence
  var frames: [SemanticFrame] = []
  var frameWaiters: [HostedFrameWaiter] = []
  var frameSequenceWaiters: [HostedFrameSequenceWaiter] = []
}
