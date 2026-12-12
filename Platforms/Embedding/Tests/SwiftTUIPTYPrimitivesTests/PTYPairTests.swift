// Excluded from Windows builds (Windows plan, Stage 6 item 3): exercises a
// POSIX-only subsystem whose modules build empty (or not at all) on Windows.
#if !os(Windows)

  import SwiftTUI
  import Testing
  import SwiftTUIPlatformIO
  @_spi(Testing) import SwiftTUITestSupport
  import Dispatch
  import Synchronization

  @testable import SwiftTUIPTYPrimitives

  #if canImport(Darwin)
    import Darwin
  #elseif canImport(Glibc)
    import Glibc
  #endif

  @Suite("PTYPair", .serialized)
  struct PTYPairTests {
    @Test("init from handles exposes masterFD and slavePath")
    func initFromHandles() async throws {
      try await withPTYPair(retainSlaveFD: false) { handles, pair in
        #expect(await pair.rawMasterFD >= 0)
        #expect(await pair.slavePath == handles.slavePath)
      }
    }

    @Test("a read that fails ends the stream and leaves its errno")
    func failedRead() async throws {
      let directory = "/".withCString { unsafe open($0, O_RDONLY) }
      try #require(directory >= 0)
      let pair = PTYPair(
        handles: PTYHandles(masterFD: directory, slaveFD: -1, slavePath: ""), retainSlaveFD: false)
      for await _ in await pair.read() { Issue.record("a directory has no bytes") }
      #expect(await pair.readFailure == .readFailed(errno: EISDIR))
    }

    @Test("a child that closed its terminal is the ordinary end of the stream")
    func ordinaryEnd() async throws {
      try await withPTYPair(retainSlaveFD: true) { _, pair in
        await pair.releaseAndCloseSlaveFD()
        for await _ in await pair.read() {}
        #expect(await pair.readFailure == nil)
      }
    }

    @Test("write to master is readable on the slave")
    func writeMasterReadSlave() async throws {
      try await withPTYPair(retainSlaveFD: true) { handles, pair in
        try await pair.write(Array("hello\n".utf8))

        var buffer = [UInt8](repeating: 0, count: 16)
        let n = buffer.withUnsafeMutableBufferPointer { buf in
          unsafe read(handles.slaveFD, buf.baseAddress, buf.count)
        }
        #expect(n >= 5)
        let received = Array(buffer.prefix(Int(n)))
        #expect(received.starts(with: Array("hello".utf8)))
      }
    }

    @Test("resize updates the kernel winsize")
    func resize() async throws {
      try await withPTYPair(retainSlaveFD: true) { handles, pair in
        try await pair.resize(CellSize(width: 132, height: 50))

        var ws = winsize()
        _ = unsafe ioctl(handles.masterFD, UInt(TIOCGWINSZ), &ws)
        #expect(ws.ws_col == 132)
        #expect(ws.ws_row == 50)
      }
    }

    @Test("saturated writes cancel and close without a reader", arguments: [false, true])
    func saturatedWrite(cancel: Bool) async throws {
      let completed = Mutex(false)
      DispatchQueue.global().asyncAfter(deadline: .now() + 5) {
        precondition(completed.withLock { $0 }, "PTY cancellation/close watchdog expired")
      }
      defer { completed.withLock { $0 = true } }
      try await withPTYPair(retainSlaveFD: true) { handles, pair in
        try makeRaw(handles.slaveFD)
        let writer = Task { try await pair.write([UInt8](repeating: 0x61, count: 4 * 1024 * 1024)) }
        await pendingWrites(pair, atLeast: 1)
        if cancel { writer.cancel() } else { await pair.close() }
        let result = await writer.result
        switch result {
        case .success: Issue.record("A saturated write unexpectedly completed")
        case .failure(let error):
          #expect((error as? PTYError) == (cancel ? .writeFailed(errno: ECANCELED) : .notStarted))
        }
        #expect(await pair.pendingWriteCount == 0)
      }
    }

    @Test("partial writes remain ordered across readiness suspensions")
    func partialWriteOrdering() async throws {
      let completed = Mutex(false)
      DispatchQueue.global().asyncAfter(deadline: .now() + 10) {
        precondition(completed.withLock { $0 }, "PTY ordering watchdog expired")
      }
      defer { completed.withLock { $0 = true } }
      try await withPTYPair(retainSlaveFD: true) { handles, pair in
        try makeRaw(handles.slaveFD)
        _ = fcntl(handles.slaveFD, F_SETFL, O_NONBLOCK)
        let first = [UInt8](repeating: 0x61, count: 128 * 1024)
        let second = [UInt8](repeating: 0x62, count: 128 * 1024)
        let a = Task { try await pair.write(first) }
        await pendingWrites(pair, atLeast: 1)
        let b = Task { try await pair.write(second) }
        await pendingWrites(pair, atLeast: 2)
        var received: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 4096)
        while received.count < first.count + second.count {
          let n = unsafe read(handles.slaveFD, &buffer, buffer.count)
          if n > 0 {
            received.append(contentsOf: buffer.prefix(n))
          } else {
            await readable(handles.slaveFD)
          }
        }
        try await a.value
        try await b.value
        #expect(received == first + second)
      }
    }

    @Test("close and cancellation race without resuming or writing twice")
    func closeCancelRace() async throws {
      for _ in 0..<32 {
        try await withPTYPair(retainSlaveFD: true) { handles, pair in
          try makeRaw(handles.slaveFD)
          let writer = Task { try await pair.write([UInt8](repeating: 1, count: 128 * 1024)) }
          await pendingWrites(pair, atLeast: 1)
          let closer = Task { await pair.close() }
          writer.cancel()
          await closer.value
          #expect(await pair.rawMasterFD == -1)
          #expect(await pair.pendingWriteCount == 0)
          if case .success = await writer.result { Issue.record("saturated write completed") }
        }
      }
    }

    @Test(
      "a stalled reader bounds memory and resumes every byte through EOF", .timeLimit(.minutes(1)))
    func boundedLosslessRead() async throws {
      try await withPTYPair(retainSlaveFD: true) { handles, pair in
        try makeRaw(handles.slaveFD)
        _ = fcntl(handles.slaveFD, F_SETFL, O_NONBLOCK)
        let signal = ConditionSignal()
        let progress = Mutex((full: false, blocked: false, maximum: 0))
        await pair.observeReadQueue { count in
          progress.withLock {
            $0.maximum = max($0.maximum, count)
            if count == PTYPair.readBufferLimit { $0.full = true }
          }
          signal.notify()
        }
        let bytes = (0..<(1024 * 1024 + 137)).map { UInt8(truncatingIfNeeded: $0) }
        // startReading models the pre-fork eager reader. No stream consumer yet.
        await pair.startReading()
        let writer = Task {
          var offset = 0
          while offset < bytes.count {
            let n = bytes.withUnsafeBufferPointer {
              unsafe write(
                handles.slaveFD, $0.baseAddress! + offset, min(8192, bytes.count - offset))
            }
            if n > 0 {
              offset += n
            } else if errno == EINTR {
              continue
            } else if errno == EAGAIN || errno == EWOULDBLOCK {
              progress.withLock { $0.blocked = true }
              signal.notify()
              await writable(handles.slaveFD)
            } else {
              Issue.record("slave write failed: \(errno)")
              break
            }
          }
          await pair.finishChildOutput()
        }
        await signal.wait(until: { progress.withLock { $0.full && $0.blocked } })
        #expect(await pair.queuedReadBytes == PTYPair.readBufferLimit)
        var received: [UInt8] = []
        for await chunk in await pair.read() {
          #expect(chunk.count <= 4096)
          received.append(contentsOf: chunk)
        }
        await writer.value
        #expect(received == bytes)
        #expect(progress.withLock { $0.maximum } == PTYPair.readBufferLimit)
        #expect(await pair.queuedReadBytes == 0)
        #expect(await pair.rawMasterFD == -1)
      }
    }

    @Test(
      "child exit releases blocked input before a full output tail drains", .timeLimit(.minutes(1)))
    func exitWithBothDirectionsFull() async throws {
      try await withPTYPair(retainSlaveFD: true) { handles, pair in
        try makeRaw(handles.slaveFD)
        _ = fcntl(handles.slaveFD, F_SETFL, O_NONBLOCK)
        let signal = ConditionSignal()
        let full = Mutex(false)
        await pair.observeReadQueue { count in
          full.withLock { $0 = count == PTYPair.readBufferLimit }
          signal.notify()
        }
        await pair.startReading()
        let output = [UInt8](repeating: 0x62, count: PTYPair.readBufferLimit)
        var offset = 0
        while offset < output.count {
          let n = output.withUnsafeBufferPointer {
            unsafe write(handles.slaveFD, $0.baseAddress! + offset, output.count - offset)
          }
          if n > 0 {
            offset += n
          } else if errno == EINTR {
            continue
          } else {
            await writable(handles.slaveFD)
          }
        }
        await signal.wait(until: { full.withLock { $0 } })
        let tail = Array("EXIT-TAIL".utf8)
        let tailWritten = tail.withUnsafeBufferPointer {
          unsafe write(handles.slaveFD, $0.baseAddress!, $0.count)
        }
        #expect(tailWritten == tail.count)
        let input = Task { try await pair.write([UInt8](repeating: 0x61, count: 128 * 1024)) }
        await pendingWrites(pair, atLeast: 1)
        await pair.finishChildOutput()
        // Must complete before any output is consumed; otherwise a pump waiting
        // on a terminal reply can never free the queue or observe EOF.
        if case .failure(let error) = await input.result {
          #expect((error as? PTYError) == .notStarted)
        } else {
          Issue.record("backpressured input unexpectedly completed")
        }
        var received: [UInt8] = []
        for await chunk in await pair.read() { received += chunk }
        #expect(received == output + tail)
        #expect(await pair.rawMasterFD == -1)
      }
    }

    @Test("read cancellation races close without stranding a continuation", .timeLimit(.minutes(1)))
    func readCancellation() async throws {
      for closeFirst in [false, true] {
        for _ in 0..<32 {
          try await withPTYPair(retainSlaveFD: true) { _, pair in
            let stream = await pair.read()
            let reader = Task { for await _ in stream {} }
            if closeFirst { await pair.close() }
            reader.cancel()
            await reader.value
            await pair.close()
            #expect(await pair.rawMasterFD == -1)
            #expect(await pair.queuedReadBytes == 0)
          }
        }
      }
    }

    @Test("a child whose exec fails releases its PTY", .timeLimit(.minutes(1)))
    func failedChildExec() async throws {
      let child = ChildProcessPty(
        executable: "/nonexistent/swifttui-reliability-test",
        initialSize: .init(width: 80, height: 24))
      try await child.start()
      let pair = try #require(await child.pair)
      let exit = await child.waitForExit()
      #expect(exit == .exited(code: 127))
      // Process exit can be observed before the PTY finishes draining.
      var output = await pair.read().makeAsyncIterator()
      #expect(await output.next() == nil)
      #expect(await pair.rawMasterFD == -1)
    }

    @Test("last-owner cleanup preserves transferred and reused descriptors")
    func finalOwnerCleanup() async {
      // STUI-922: isolate ownership from other suites, and observe closure at
      // the peer of a pipe. Even in a fresh process, runtime threads can reuse
      // a closed descriptor number before fcntl checks it.
      await #expect(processExitsWith: .success) {
        for iteration in 0..<100 {
          let master = try descriptorLifetimePipe()
          defer { closeFD(master.reader) }
          let slave = try descriptorLifetimePipe()
          defer { closeFD(slave.reader) }
          // Cleanup only owns descriptors; it does not require terminal I/O.
          // Pipe writers let us observe the exact owned resources through EOF.
          let handles = PTYHandles(
            masterFD: master.writer, slaveFD: slave.writer, slavePath: "lifetime-probe")
          var pair: PTYPair? = PTYPair(handles: handles, retainSlaveFD: true)
          let transferred = iteration.isMultiple(of: 2)
          if transferred { #expect(await pair?.releaseSlaveFD() == handles.slaveFD) }
          if iteration.isMultiple(of: 3) { await pair?.close() }
          weak let weakPair = pair
          pair = nil
          #expect(weakPair == nil)
          try await requireWriterClosed(master.reader, owner: "master")
          if transferred {
            // A transferred writer must still keep its original pipe open.
            var readiness = pollfd(fd: slave.reader, events: Int16(POLLIN), revents: 0)
            try #require(
              unsafe poll(&readiness, 1, 0) == 0, "transferred slave writer closed with the actor")
            closeFD(slave.writer)
          }
          try await requireWriterClosed(slave.reader, owner: "slave")
        }
        let handles = try openPTY()
        var pair: PTYPair? = PTYPair(handles: handles, retainSlaveFD: true)
        _ = await pair?.read()
        await pair?.close()
        let replacement = unsafe open("/dev/null", O_RDONLY)
        defer { closeFD(replacement) }
        pair = nil
        // A source cancel handler owns a duplicate, never the now-reusable master.
        #expect(fcntl(replacement, F_GETFD) >= 0)
      }
    }

    @Test("openPTY resolves slave paths while other threads open PTYs")
    func concurrentOpenResolvesSlavePaths() async {
      let failures = await withTaskGroup(of: [String].self) { group in
        for _ in 0..<8 {
          group.addTask {
            var failures: [String] = []
            for _ in 0..<50 {
              do throws(PTYError) {
                let handles = try openPTY()
                if !handles.slavePath.hasPrefix("/dev/") {
                  failures.append("unexpected slave path \(handles.slavePath)")
                }
                closeFD(handles.masterFD)
                closeFD(handles.slaveFD)
              } catch {
                failures.append(error.description)
              }
            }
            return failures
          }
        }
        var failures: [String] = []
        for await taskFailures in group {
          failures += taskFailures
        }
        return failures
      }
      #expect(
        failures.isEmpty, "\(failures.count) of 400 opens failed; first: \(failures.first ?? "")")
    }
  }

  private func descriptorLifetimePipe() throws -> (reader: Int32, writer: Int32) {
    var descriptors: [Int32] = [-1, -1]
    try #require(openTestPipe(&descriptors, nonblockingRead: true) == 0)
    return (descriptors[0], descriptors[1])
  }

  private func requireWriterClosed(_ reader: Int32, owner: String) async throws {
    // Wait for EOF rather than assuming a cleared weak reference means the
    // final release on another executor has finished running the deinitializer.
    let ready = await withCheckedContinuation { continuation in
      // A missing close must not block the cooperative executor needed by
      // the actor's final release. The timeout bounds a leaking regression.
      DispatchQueue.global().async {
        var readiness = pollfd(fd: reader, events: Int16(POLLIN), revents: 0)
        continuation.resume(returning: unsafe poll(&readiness, 1, 5_000))
      }
    }
    try #require(ready == 1, "\(owner) writer did not close")
    var byte: UInt8 = 0
    try #require(unsafe read(reader, &byte, 1) == 0, "\(owner) pipe did not reach EOF")
  }

  private func pendingWrites(_ pair: PTYPair, atLeast target: Int) async {
    let signal = ConditionSignal()
    let count = Mutex(0)
    await pair.observePendingWrites { value in
      count.withLock { $0 = value }
      signal.notify()
    }
    await signal.wait(until: { count.withLock { $0 >= target } })
  }

  private func writable(_ fd: Int32) async {
    await withCheckedContinuation { continuation in
      #if canImport(Darwin)
        let source = DispatchSource.makeWriteSource(
          fileDescriptor: fd, queue: DispatchQueue.global())
      #else
        let source = POSIXReadinessSource(
          fileDescriptor: fd, writable: true, queue: DispatchQueue.global())
      #endif
      source.setEventHandler { source.cancel() }
      source.setCancelHandler { continuation.resume() }
      source.resume()
    }
  }

  private func readable(_ fd: Int32) async {
    await withCheckedContinuation { continuation in
      #if canImport(Darwin)
        let source = DispatchSource.makeReadSource(
          fileDescriptor: fd, queue: DispatchQueue.global())
      #else
        let source = POSIXReadinessSource(fileDescriptor: fd, queue: DispatchQueue.global())
      #endif
      source.setEventHandler { source.cancel() }
      source.setCancelHandler { continuation.resume() }
      source.resume()
    }
  }

  private func makeRaw(_ fd: Int32) throws {
    var attributes = termios()
    #expect(unsafe tcgetattr(fd, &attributes) == 0)
    unsafe cfmakeraw(&attributes)
    #expect(unsafe tcsetattr(fd, TCSANOW, &attributes) == 0)
  }

  private func withPTYPair<R>(
    retainSlaveFD: Bool,
    _ body: (PTYHandles, PTYPair) async throws -> R
  ) async throws -> R {
    let handles = try openPTY()
    let pair = PTYPair(handles: handles, retainSlaveFD: retainSlaveFD)
    do {
      let result = try await body(handles, pair)
      await pair.close()
      return result
    } catch {
      await pair.close()
      throw error
    }
  }

#endif
