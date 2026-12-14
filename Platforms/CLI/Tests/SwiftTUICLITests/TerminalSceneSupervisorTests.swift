// Excluded from Windows builds (Windows plan, Stage 6 item 3): exercises a
// POSIX-only subsystem whose modules build empty (or not at all) on Windows.
#if !os(Windows)

  import Foundation
  import Dispatch
  @_spi(Launch) import SwiftTUI
  import SwiftTUIPlatformIO
  @_spi(Testing) import SwiftTUITestSupport
  import Synchronization
  import Testing

  @testable import SwiftTUICLIAttach
  @testable import SwiftTUITerminalCLI

  #if canImport(Darwin)
    import Darwin
  #elseif canImport(Glibc)
    import Glibc
  #endif

  @Suite
  @MainActor
  struct TerminalSceneSupervisorTests {
    @Test("the CLI diagnostics table is private and refuses a symlink")
    func privateFrameDiagnostics() throws {
      let fm = FileManager.default
      let directory = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      try fm.createDirectory(at: directory, withIntermediateDirectories: false)
      defer { try? fm.removeItem(at: directory) }
      let file = directory.appendingPathComponent("frame-diagnostics.tsv")
      let target = directory.appendingPathComponent("target")
      try Data("saved".utf8).write(to: target)
      try fm.createSymbolicLink(at: file, withDestinationURL: target)
      #expect(FrameDiagnosticsFileSink(path: file.path) == nil)
      #expect(try Data(contentsOf: target) == Data("saved".utf8))
      try fm.removeItem(at: file)
      try #require(FrameDiagnosticsFileSink(path: file.path) != nil)
      let attributes = try fm.attributesOfItem(atPath: file.path)
      #expect(attributes[.posixPermissions] as? Int == 0o600)
    }

    @Test(
      "companion secondary graph starts dormant and survives PTY reattachment",
      .timeLimit(.minutes(1)))
    func companionSecondaryRetainsItsRunLoop() async throws {
      let selection = collectWindowSceneSelections(
        from: WindowGroup("Secondary", id: "secondary") { Text("Retained") })[0]
      let changed = MainActorConditionSignal()
      var invocations = 0
      let supervisor = try TerminalSceneSupervisor(
        selection: selection, isPrimary: false,
        sessionRunner: { _, _ in
          invocations += 1
          changed.notify()
          await AsyncEvent().wait()
          return .init(finalState: SceneSessionState(), acquiredFrames: 1, exitReason: .inputEnded)
        })
      let endpoint = supervisor.enableCompanion()
      let task = Task {
        try await supervisor.run(
          sessionName: "Retained",
          onAttachmentChanged: { _ in
            MainActor.assumeIsolated { changed.notify() }
          })
      }
      defer {
        task.cancel()
        supervisor.shutdown()
      }
      await changed.wait { invocations == 1 }
      #expect(!endpoint.host.terminalIsAttached)
      let path = try #require(supervisor.attachPtyPath)
      for _ in 0..<2 {
        let fd = sceneOpen(path, O_RDWR | O_NOCTTY)
        #expect(fd >= 0)
        await changed.wait { endpoint.host.terminalIsAttached }
        sceneClose(fd)
        await changed.wait { !endpoint.host.terminalIsAttached }
      }
      #expect(invocations == 1)
      task.cancel()
      _ = try await task.value
    }

    @Test("--debug and SWIFTTUI_TRACE=frame-diagnostics arm the frame diagnostics table")
    func frameDiagnosticsPath() throws {
      func fileName(debug: Bool, trace: String?) -> String? {
        TerminalSceneSupervisor.frameDiagnosticsPath(
          configuration: .init(debug: debug), selection: .parse(trace)
        )?.split(separator: "/").last.map(String.init)
      }
      #expect(fileName(debug: true, trace: nil) == "frame-diagnostics.tsv")
      #expect(fileName(debug: false, trace: "frame-diagnostics") == "frame-diagnostics.tsv")
      #expect(fileName(debug: false, trace: "frames") == nil)
      #expect(fileName(debug: false, trace: nil) == nil)
    }

    @Test("Secondary scene input end suspends and reattaches")
    func secondarySceneSuspendsAndReattaches() async throws {
      let selection = collectWindowSceneSelections(
        from: WindowGroup("Secondary", id: WindowIdentifier("secondary")) {
          Text("Secondary")
        }
      )[0]

      let invocationCount = Mutex<Int>(0)
      let attachmentEvents = Mutex<[Bool]>([])
      // Fired by the test to release the first mock session; AsyncEvent.wait()
      // is cancellation-aware, so the second session parks on a never-fired
      // event until the supervisor's run task is cancelled.
      let firstSessionShouldEnd = AsyncEvent()
      // Notified on every attachment change and every mock session invocation,
      // so the test awaits each step poll-free.
      let changed = MainActorConditionSignal()
      var firstClientFD: Int32 = -1
      var secondClientFD: Int32 = -1

      let supervisor = try TerminalSceneSupervisor(
        selection: selection,
        isPrimary: false,
        sessionRunner: { _, _ in
          let invocation = invocationCount.withLock { count -> Int in
            count += 1
            return count
          }
          changed.notify()

          if invocation == 1 {
            await firstSessionShouldEnd.wait()
          } else {
            // Park until the supervisor's run task is cancelled.
            await AsyncEvent().wait()
          }

          return RunLoopResult(
            finalState: SceneSessionState(),
            acquiredFrames: 1,
            exitReason: .inputEnded
          )
        }
      )

      let task = Task { @MainActor in
        try await supervisor.run(
          sessionName: "TerminalSceneSupervisorTests",
          onAttachmentChanged: { isAttached in
            attachmentEvents.withLock {
              $0.append(isAttached)
            }
            // `onAttachmentChanged` is invoked by the MainActor-isolated
            // TerminalSceneSupervisor.
            MainActor.assumeIsolated {
              changed.notify()
            }
          }
        )
      }
      defer {
        firstSessionShouldEnd.fire()
        task.cancel()
        if firstClientFD >= 0 {
          sceneClose(firstClientFD)
        }
        if secondClientFD >= 0 {
          sceneClose(secondClientFD)
        }
        supervisor.shutdown()
      }

      guard let slavePath = supervisor.attachPtyPath else {
        throw RuntimeTestError.missingSlavePath
      }
      #expect(attachmentEvents.withLock { $0 }.isEmpty)

      firstClientFD = sceneOpen(slavePath, O_RDWR | O_NOCTTY)
      #expect(firstClientFD >= 0)

      await changed.wait {
        invocationCount.withLock { $0 } == 1 && attachmentEvents.withLock { $0 } == [true]
      }

      firstSessionShouldEnd.fire()
      sceneClose(firstClientFD)
      firstClientFD = -1

      await changed.wait {
        attachmentEvents.withLock { $0 } == [true, false]
      }

      secondClientFD = sceneOpen(slavePath, O_RDWR | O_NOCTTY)
      #expect(secondClientFD >= 0)

      await changed.wait {
        invocationCount.withLock { $0 } == 2
          && attachmentEvents.withLock { $0 } == [true, false, true]
      }

      task.cancel()
      sceneClose(secondClientFD)
      secondClientFD = -1

      supervisor.shutdown()
      _ = try? await task.value

      #expect(attachmentEvents.withLock { $0 } == [true, false, true])
    }
  }

  private enum RuntimeTestError: Error {
    case missingSlavePath
  }

#endif
