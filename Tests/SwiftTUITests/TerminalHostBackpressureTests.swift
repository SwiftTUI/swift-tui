#if canImport(Darwin) || canImport(Glibc)
  import Dispatch
  import Synchronization
  import Testing
  @_spi(Testing) import SwiftTUITestSupport
  @testable import SwiftTUIRuntime
  #if canImport(Darwin)
    import Darwin
  #else
    import Glibc
  #endif

  @MainActor
  @Suite(.serialized)
  struct TerminalHostBackpressureTests {
    @Test(
      "PTY teardown restores attributes and flags with an unread output peer",
      arguments: [false, true])
    func stalledPTY(presentation: Bool) throws {
      let completed = Mutex(false)
      DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
        precondition(completed.withLock { $0 }, "terminal teardown watchdog expired")
      }
      defer { completed.withLock { $0 = true } }
      var master: Int32 = -1
      var slave: Int32 = -1
      #expect(unsafe openpty(&master, &slave, nil, nil, nil) == 0)
      defer {
        _ = close(master)
        _ = close(slave)
      }
      var original = termios()
      #expect(unsafe tcgetattr(slave, &original) == 0)
      let flags = fcntl(slave, F_GETFL)
      let host = POSIXTerminalHost(
        inputFileDescriptor: slave, outputFileDescriptor: slave,
        fallbackSize: .init(width: 80, height: 24), controller: POSIXTerminalController(),
        capabilityProfile: .previewUnicode, environment: [:])
      try host.enableRawMode()
      var bytes = [UInt8](repeating: 0x61, count: 4096)
      while unsafe write(slave, &bytes, bytes.count) > 0 {}
      #expect(errno == EAGAIN || errno == EWOULDBLOCK)
      // Linux may move queued bytes into another kernel buffer after EAGAIN.
      // Freeze output flow so even a small reset remains backpressured.
      #expect(tcflow(slave, TCOOFF) == 0)
      if presentation {
        _ = try host.present(RasterSurface(size: .init(width: 1, height: 1), lines: ["x"]))
      }
      let start = ContinuousClock.now
      #expect(throws: TerminalHostError.self) { try host.disableRawMode() }
      #expect(start.duration(to: .now) < .seconds(1))
      var restored = termios()
      #expect(unsafe tcgetattr(slave, &restored) == 0)
      let modeMask = tcflag_t(ICANON | ECHO | ISIG | IEXTEN)
      #expect(restored.c_lflag & modeMask == original.c_lflag & modeMask)
      #expect(restored.c_iflag == original.c_iflag)
      #expect(fcntl(slave, F_GETFL) & O_NONBLOCK == flags & O_NONBLOCK)
      // Idempotent after output timeout; the writer has joined before returning.
      try host.disableRawMode()
    }

    enum Control: CaseIterable { case move, clipboard, hover }

    @Test(
      "control writes bound an in-flight frame and recover after backpressure",
      arguments: Control.allCases)
    func stalledControl(_ control: Control) throws {
      let completed = Mutex(false)
      DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
        precondition(completed.withLock { $0 }, "control write watchdog expired")
      }
      defer { completed.withLock { $0 = true } }
      var master: Int32 = -1
      var slave: Int32 = -1
      #expect(unsafe openpty(&master, &slave, nil, nil, nil) == 0)
      defer {
        _ = close(master)
        _ = close(slave)
      }
      let host = POSIXTerminalHost(
        inputFileDescriptor: slave, outputFileDescriptor: slave,
        fallbackSize: .init(width: 80, height: 24), controller: POSIXTerminalController(),
        capabilityProfile: .trueColor, environment: [:],
        mouseInputResolution: .preResolved(.cell))
      try host.enableRawMode()
      var bytes = [UInt8](repeating: 0x61, count: 4096)
      while unsafe write(slave, &bytes, bytes.count) > 0 {}
      #expect(errno == EAGAIN || errno == EWOULDBLOCK)
      // Linux may move queued bytes into another kernel buffer after EAGAIN.
      // Freeze output flow so even a small reset remains backpressured.
      #expect(tcflow(slave, TCOOFF) == 0)
      defer { try? host.disableRawMode() }
      let surface = RasterSurface(size: .init(width: 1, height: 1), lines: ["x"])
      _ = try host.present(surface)
      let start = ContinuousClock.now
      #expect(throws: TerminalHostError.failedToWrite(errno: ETIMEDOUT)) {
        switch control {
        case .move: try host.moveCursor(to: .zero)
        case .clipboard: _ = try host.writeClipboard("value")
        case .hover: try host.setPointerHoverEnabled(true)
        }
      }
      #expect(start.duration(to: .now) < .seconds(2))
      #expect(tcflow(slave, TCOON) == 0)
      #expect(fcntl(master, F_SETFL, fcntl(master, F_GETFL) | O_NONBLOCK) == 0)
      while unsafe read(master, &bytes, bytes.count) > 0 {}
      let recovery = try host.present(surface)
      #expect(recovery.strategy == .fullRepaint)
      try host.drainPendingPresentation()
    }

    @Test("an in-flight raw terminal write preserves flags restored through an alias")
    func writeFinishingAfterEmergencyRestore() async throws {
      var master: Int32 = -1
      var slave: Int32 = -1
      try #require(unsafe openpty(&master, &slave, nil, nil, nil) == 0)
      defer {
        _ = close(master)
        _ = close(slave)
      }
      let output = dup(slave)
      try #require(output >= 0)
      defer { _ = close(output) }
      // Darwin includes the kernel's sticky FWASWRITTEN bit in F_GETFL. Prime
      // the shared file description before taking the full-word baseline.
      var marker = UInt8(ascii: "x")
      try #require(unsafe write(output, &marker, 1) == 1)
      try #require(unsafe read(master, &marker, 1) == 1)
      let originalFlags = fcntl(slave, F_GETFL)
      try #require(originalFlags >= 0 && originalFlags & O_NONBLOCK == 0)
      let host = POSIXTerminalHost(
        inputFileDescriptor: slave, outputFileDescriptor: output,
        fallbackSize: .init(width: 80, height: 24), controller: POSIXTerminalController(),
        capabilityProfile: .previewUnicode, environment: [:])
      try host.enableRawMode()
      defer { try? host.disableRawMode() }
      try #require(fcntl(master, F_SETFL, fcntl(master, F_GETFL) | O_NONBLOCK) == 0)
      var bytes = [UInt8](repeating: 0, count: 4096)
      while unsafe read(master, &bytes, bytes.count) > 0 {}

      // The payload exceeds the PTY's buffer. Its first byte proves the worker
      // has entered the write, while the remaining payload keeps it in flight.
      let payload = String(repeating: "x", count: 512 * 1024)
      let controller = host.controller
      try await withThrowingTaskGroup(of: Void.self) { group in
        group.addTask {
          try controller.write(
            payload, to: output, budget: .init(deadline: .now + .seconds(5)))
        }
        var readiness = pollfd(fd: master, events: Int16(POLLIN), revents: 0)
        try #require(unsafe poll(&readiness, 1, 5_000) == 1)
        let first = unsafe read(master, &bytes, bytes.count)
        try #require(first > 0 && bytes[0] == UInt8(ascii: "x"))
        // A fatal signal would restore the shell's shared file description here.
        try #require(fcntl(slave, F_SETFL, originalFlags) == 0)
        var received = first
        while received < payload.utf8.count {
          try #require(unsafe poll(&readiness, 1, 5_000) == 1)
          let count = unsafe read(master, &bytes, bytes.count)
          try #require(count > 0)
          received += count
        }
        try await group.waitForAll()
      }
      #expect(fcntl(slave, F_GETFL) == originalFlags)
    }

    @Test("process-exit restoration does not wait on blocked reset output")
    func stalledExitReset() throws {
      var master: Int32 = -1
      var slave: Int32 = -1
      #expect(unsafe openpty(&master, &slave, nil, nil, nil) == 0)
      defer {
        _ = close(master)
        _ = close(slave)
      }
      let snapshot = try POSIXTerminalController().enterRawMode(input: slave, output: slave)
      var bytes = [UInt8](repeating: 0x61, count: 4096)
      while unsafe write(slave, &bytes, bytes.count) > 0 {}
      #expect(tcflow(slave, TCOOFF) == 0)
      let start = ContinuousClock.now
      TerminalProcessExitResetAction(
        inputFileDescriptor: slave, outputFileDescriptor: slave,
        savedSnapshot: snapshot, resetBytes: Array("reset".utf8)
      ).perform()
      #expect(start.duration(to: .now) < .seconds(1))
      var restored = termios()
      #expect(unsafe tcgetattr(slave, &restored) == 0)
      #expect(
        restored.c_lflag & tcflag_t(ICANON | ECHO) == snapshot.attributes.c_lflag
          & tcflag_t(ICANON | ECHO))
      #expect(fcntl(slave, F_GETFL) & O_NONBLOCK == snapshot.inputFileStatusFlags & O_NONBLOCK)
    }

    @Test("retrying failed activation does not release another host's screen ownership")
    func failedActivationOwnership() throws {
      let goodController = RestoreFailureController()
      let badController = RestoreFailureController()
      let good = POSIXTerminalHost(
        inputFileDescriptor: 0, outputFileDescriptor: 1,
        fallbackSize: .init(width: 80, height: 24), controller: goodController,
        capabilityProfile: .previewUnicode, environment: [:])
      let bad = POSIXTerminalHost(
        inputFileDescriptor: 0, outputFileDescriptor: 1,
        fallbackSize: .init(width: 80, height: 24), controller: badController,
        capabilityProfile: .previewUnicode, environment: [:])
      try good.enableRawMode()
      defer { try? good.disableRawMode() }
      badController.failures.withLock { $0 = (true, true) }
      #expect(throws: TerminalHostError.self) { try bad.enableRawMode() }
      badController.failures.withLock { $0 = (false, false) }
      try bad.disableRawMode()
      #expect(TerminalScreenOwnership.isScreenOwned)
    }

    @Test("write failure restores modes; failed restoration can be retried")
    func failedOutputAndRestore() throws {
      let controller = RestoreFailureController()
      let host = POSIXTerminalHost(
        inputFileDescriptor: 0, outputFileDescriptor: 1,
        fallbackSize: .init(width: 80, height: 24), controller: controller,
        capabilityProfile: .previewUnicode, environment: [:])
      try host.enableRawMode()
      controller.failures.withLock { $0 = (true, true) }
      #expect(throws: TerminalHostError.self) { try host.disableRawMode() }
      #expect(controller.restores.withLock { $0 } == 1)
      controller.failures.withLock { $0 = (false, false) }
      try host.disableRawMode()
      #expect(controller.restores.withLock { $0 } == 2)
      try host.disableRawMode()
      #expect(controller.restores.withLock { $0 } == 2)
    }
  }

  private final class RestoreFailureController: TerminalControlling {
    let failures = Mutex((false, false))
    let restores = Mutex(0)
    func isATTY(_: Int32) -> Bool { true }
    func windowSize(of _: Int32) throws -> CellSize { .init(width: 80, height: 24) }
    func enterRawMode(input _: Int32, output _: Int32) throws -> TerminalModeSnapshot { .init() }
    func restore(_: TerminalModeSnapshot, input _: Int32, output _: Int32) throws {
      restores.withLock { $0 += 1 }
      if failures.withLock({ $0.1 }) { throw TerminalHostError.failedToSetAttributes(errno: EIO) }
    }
    func write(_: String, to _: Int32) throws {
      if failures.withLock({ $0.0 }) { throw TerminalHostError.failedToWrite(errno: EIO) }
    }
    func read(from _: Int32, maxBytes _: Int, timeoutMilliseconds _: Int) throws -> [UInt8] { [] }
  }
#endif
