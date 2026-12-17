import Testing

@testable import SwiftTUIRuntime

@Suite("Input poll backoff")
struct InputPollBackoffTests {
  @Test("a cooperative deadline shares the idle poll, fires once and honors cancellation")
  func cooperativeDeadline() async {
    let state = DeadlineWakeState(polling: true)
    let (stream, continuation) = AsyncStream<Void>.makeStream()
    state.setContinuation(continuation)
    let start = ContinuousClock.now
    let idle = Duration.nanoseconds(InputPollBackoff.ceilingNanoseconds)
    #expect(state.nextPollDelay(maximum: idle, now: start) == idle)

    state.schedule(sleepDuration: .seconds(10), now: start)
    #expect(state.nextPollDelay(maximum: idle, now: start) == idle)
    let approaching = start.advanced(by: .milliseconds(9_999))
    #expect(state.nextPollDelay(maximum: idle, now: approaching) == .milliseconds(1))
    let due = start.advanced(by: .seconds(10))
    #expect(state.nextPollDelay(maximum: idle, now: due) == idle)
    #expect(state.nextPollDelay(maximum: idle, now: due) == idle)
    state.schedule(sleepDuration: .milliseconds(1), now: due)
    state.cancel()
    #expect(state.nextPollDelay(maximum: idle, now: due.advanced(by: .seconds(1))) == idle)
    continuation.finish()
    var wakes = 0
    for await _ in stream { wakes += 1 }
    #expect(wakes == 1)
  }

  @Test("starts at the floor delay")
  func startsAtFloor() {
    let backoff = InputPollBackoff()
    #expect(backoff.delayNanoseconds == InputPollBackoff.floorNanoseconds)
  }

  @Test("an idle poll doubles the delay")
  func idlePollDoubles() {
    var backoff = InputPollBackoff()
    backoff.recordIdlePoll()
    #expect(backoff.delayNanoseconds == InputPollBackoff.floorNanoseconds * 2)
  }

  @Test("repeated idle polls grow geometrically up to the ceiling")
  func idlePollsGrowToCeiling() {
    var backoff = InputPollBackoff()
    var seen: [UInt64] = [backoff.delayNanoseconds]
    for _ in 0..<10 {
      backoff.recordIdlePoll()
      seen.append(backoff.delayNanoseconds)
    }

    // Each step at most doubles, and never exceeds the ceiling.
    for (previous, next) in zip(seen, seen.dropFirst()) {
      #expect(next <= previous * 2)
      #expect(next <= InputPollBackoff.ceilingNanoseconds)
    }
    // Enough idle polls eventually pin the delay at the ceiling.
    #expect(backoff.delayNanoseconds == InputPollBackoff.ceilingNanoseconds)
  }

  @Test("real input resets the delay to the floor")
  func inputResetsToFloor() {
    var backoff = InputPollBackoff()
    for _ in 0..<10 {
      backoff.recordIdlePoll()
    }
    #expect(backoff.delayNanoseconds == InputPollBackoff.ceilingNanoseconds)

    backoff.recordInput()
    #expect(backoff.delayNanoseconds == InputPollBackoff.floorNanoseconds)
  }

  @Test("the ceiling stays a small multiple of the floor")
  func ceilingIsAModestMultiple() {
    // The ceiling bounds worst-case latency for the first keystroke
    // after an idle period; keep it within ~one display frame.
    #expect(InputPollBackoff.ceilingNanoseconds <= InputPollBackoff.floorNanoseconds * 16)
    #expect(InputPollBackoff.ceilingNanoseconds > InputPollBackoff.floorNanoseconds)
  }
}
