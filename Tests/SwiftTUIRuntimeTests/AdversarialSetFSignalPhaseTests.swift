import Testing

@testable import SwiftTUIRuntime

/// In-process signal delivery across raw-mode transitions and render-suspension
/// phase accounting. A reader buffers signals until subscription and drops
/// unconsumed signals and subsequent sends when it finishes.
@Suite("set F signal and suspension phases", .serialized)
struct AdversarialSetFSignalPhaseTests {
  @Test("setF086 input outside a suspension bracket is not counted")
  func setF086InputOutsideSuspensionNotCounted() {
    let diagnostics = RenderSuspensionDiagnostics()
    #expect(!diagnostics.isSuspended)
    diagnostics.recordInputEventQueuedIfSuspended()
    #expect(diagnostics.drainInputEventsQueuedDuringSuspension() == 0)
  }

  @Test("setF087 a suspension bracket counts queued input and the drain resets it")
  func setF087SuspensionBracketCountsAndResets() {
    let diagnostics = RenderSuspensionDiagnostics()
    diagnostics.beginSuspension()
    #expect(diagnostics.isSuspended)
    diagnostics.recordInputEventQueuedIfSuspended()
    diagnostics.endSuspension()
    #expect(!diagnostics.isSuspended)
    #expect(diagnostics.drainInputEventsQueuedDuringSuspension() == 1)
    #expect(diagnostics.drainInputEventsQueuedDuringSuspension() == 0)
  }

  @Test("setF088 a nested suspension stays suspended until balanced and accumulates counts")
  func setF088NestedSuspensionAccumulates() {
    let diagnostics = RenderSuspensionDiagnostics()
    diagnostics.beginSuspension()
    diagnostics.beginSuspension()
    #expect(diagnostics.isSuspended)
    diagnostics.recordInputEventQueuedIfSuspended()
    diagnostics.endSuspension()
    #expect(diagnostics.isSuspended)
    diagnostics.recordInputEventQueuedIfSuspended()
    diagnostics.endSuspension()
    #expect(!diagnostics.isSuspended)
    #expect(diagnostics.drainInputEventsQueuedDuringSuspension() == 2)
  }

  @Test("setF089 an unbalanced end floors the depth at zero and a later begin still suspends")
  func setF089UnbalancedEndFloorsAtZero() {
    let diagnostics = RenderSuspensionDiagnostics()
    diagnostics.endSuspension()
    #expect(!diagnostics.isSuspended)
    diagnostics.beginSuspension()
    #expect(diagnostics.isSuspended)
  }

  @Test("setF090 the suspension-input drain resets the running count")
  func setF090DrainResetsCount() {
    let diagnostics = RenderSuspensionDiagnostics()
    diagnostics.beginSuspension()
    diagnostics.recordInputEventQueuedIfSuspended()
    diagnostics.recordInputEventQueuedIfSuspended()
    diagnostics.recordInputEventQueuedIfSuspended()
    diagnostics.endSuspension()
    #expect(diagnostics.drainInputEventsQueuedDuringSuspension() == 3)
    #expect(diagnostics.drainInputEventsQueuedDuringSuspension() == 0)
  }

  @Test("setF093 a stream installed after buffering replays the buffer then finishes")
  func setF093StreamReplaysBufferThenFinishes() async {
    let reader = InProcessSignalReader()
    reader.send("A")
    reader.send("B")
    let stream = reader.events()
    reader.finish()
    var collected: [String] = []
    for await name in stream {
      collected.append(name)
    }
    #expect(collected == ["A", "B"])
  }

  @Test("setF094 a stream installed after finish is already finished")
  func setF094StreamAfterFinishIsEmpty() async {
    let reader = InProcessSignalReader()
    reader.finish()
    let stream = reader.events()
    var collected: [String] = []
    for await name in stream {
      collected.append(name)
    }
    #expect(collected.isEmpty)
  }

  @Test("setF098 a live stream delivers sends in order then finishes")
  func setF098LiveStreamDeliversInOrder() async {
    let reader = InProcessSignalReader()
    let stream = reader.events()
    reader.send("A")
    reader.send("B")
    reader.finish()
    var collected: [String] = []
    for await name in stream {
      collected.append(name)
    }
    #expect(collected == ["A", "B"])
  }

  @Test("setF099 finish is idempotent and a post-finish stream is already finished")
  func setF099FinishIsIdempotent() async {
    let reader = InProcessSignalReader()
    let stream = reader.events()
    reader.finish()
    reader.finish()
    var collected: [String] = []
    for await name in stream {
      collected.append(name)
    }
    #expect(collected.isEmpty)
    var second: [String] = []
    for await name in reader.events() {
      second.append(name)
    }
    #expect(second.isEmpty)
  }

  @Test("setF100 finish discards signals buffered without a consumer")
  func setF100FinishDiscardsUnconsumedBuffer() async {
    let reader = InProcessSignalReader()
    reader.send("A")
    reader.finish()
    var iterator = reader.runtimeSignals().makeAsyncIterator()
    #expect(await iterator.next() == nil)
  }
}
