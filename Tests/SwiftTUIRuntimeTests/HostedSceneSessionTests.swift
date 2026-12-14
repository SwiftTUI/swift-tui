@_spi(Testing) import SwiftTUITestSupport
import SwiftTUIViews
import Testing

@_spi(Testing) @testable import SwiftTUICore
@_spi(Host) @_spi(Testing) @testable import SwiftTUIRuntime

@MainActor
@Suite(.serialized)
struct HostedSceneSessionTests {
  private struct ValidationScrollApp: App {
    var body: some Scene {
      WindowGroup(id: "validation") { ValidationScrollForm() }
    }
  }

  private struct ValidationScrollForm: View {
    @State private var name = ""
    @State private var suite = ""
    @State private var submitted = false
    @FocusState private var focus: String?

    var body: some View {
      ScrollViewReader { proxy in
        ScrollView {
          VStack(alignment: .leading, spacing: 1) {
            VStack(alignment: .leading, spacing: 0) {
              Text("Name")
              TextField("Agent name", text: $name).focused($focus, equals: "name")
              if submitted && name.isEmpty { Text("Enter an agent name.") }
            }.id("name")
            Text("Details").frame(height: 6)
            VStack(alignment: .leading, spacing: 0) {
              Text("Test suite")
              TextField("Test suite", text: $suite).focused($focus, equals: "suite")
              if submitted && suite.isEmpty { Text("Enter a test suite.") }
            }.id("suite")
            Text("Start immediately").frame(height: 8)
          }
        }
        .scrollIndicators(.hidden)
        .onAppear { focus = "name" }
        .onKeyPress(.character("s"), modifiers: .ctrl) { _ in
          submitted = true
          focus = name.isEmpty ? "name" : "suite"
          return .handled
        }
        .onChange(of: focus) {
          if let focus { proxy.scrollTo(focus, anchor: .top) }
        }
        .onChange(of: submitted) {
          if let focus { proxy.scrollTo(focus, anchor: .top) }
        }
      }
    }
  }

  @Test("terminal input cannot resize a hosted surface")
  func terminalInputCannotResizeHost() throws {
    let size = CellSize(width: 32, height: 5)
    let surface = NativeRasterHost(surfaceSize: size, appearance: .fallback, onFrame: { _ in })
    let session = try HostedSceneSession(
      for: ValidationScrollApp(), sceneID: "validation", host: surface)
    defer { session.stop() }
    session.sendInput(Array("\u{1E}resize:80:24\n".utf8))
    #expect(surface.surfaceSize == size)
  }

  @Test("validation scrolls the focused field and its error into a narrow hosted viewport")
  func validationScrollAfterNativeFocusReveal() async throws {
    let recorder = SemanticFrameRecorder()
    let surface = NativeRasterHost(
      surfaceSize: CellSize(width: 32, height: 5), appearance: .fallback,
      onFrame: { recorder.record($0) })
    let session = try HostedSceneSession(
      for: ValidationScrollApp(), sceneID: "validation", host: surface)
    let task = Task { try await session.start() }
    defer { session.stop() }

    func wait(_ label: String, until predicate: @escaping @MainActor () -> Bool) async throws {
      try await withStageBudget(label, within: .init(stages: 1), on: ManualStageClock()) {
        await recorder.updates.wait(until: predicate)
      }
    }
    try await wait("initial field focus") {
      guard let frame = recorder.frames.last else { return false }
      return frame.snapshot.accessibilityNodes.contains {
        $0.identity == frame.focused && $0.label == "Agent name"
      }
    }
    session.send(.key(.init(.character("s"), modifiers: .ctrl)))
    try await wait("first invalid field") {
      recorder.latestSurface?.lines.contains { $0.contains("Enter an agent name.") } == true
    }
    session.sendInput(Array("Verifier".utf8))
    try await wait("corrected first field") {
      recorder.latestSurface?.lines.contains { $0.contains("Verifier") } == true
    }
    session.send(.key(.init(.character("s"), modifiers: .ctrl)))
    try await wait("remaining invalid field focus") {
      guard let frame = recorder.frames.last else { return false }
      return frame.snapshot.accessibilityNodes.contains {
        $0.identity == frame.focused && $0.label == "Test suite"
      }
    }
    let text = recorder.latestSurface?.lines.joined(separator: "\n") ?? ""
    #expect(text.contains("Test suite"), "\(text)")
    #expect(text.contains("Enter a test suite."), "\(text)")
    #expect(!text.contains("Enter an agent name."), "\(text)")
    session.stop()
    #expect(try await task.value == .inputEnded)
  }

  private struct HostedApp: App {
    var body: some Scene {
      WindowGroup("Primary", id: WindowIdentifier("primary")) {
        Text("Primary")
      }
      WindowGroup("Secondary", id: WindowIdentifier("secondary")) {
        Text("Secondary")
      }
    }
  }

  private struct FocusIndicatorApp: App {
    var body: some Scene {
      WindowGroup("Primary", id: WindowIdentifier("primary")) {
        VStack {
          Text("Activate")
            .focusable(true, interactions: .activate)
          Text("Edit")
            .focusable(true, interactions: .edit)
        }
      }
    }
  }

  private struct AccessibilitySurfaceApp: App {
    var body: some Scene {
      WindowGroup("Primary", id: WindowIdentifier("primary")) {
        Button("Primary") {}
          .accessibilityLabel("Primary action")
      }
    }
  }

  private struct ClipboardSurfaceApp: App {
    var body: some Scene {
      WindowGroup("Primary", id: WindowIdentifier("primary")) {
        ClipboardTextEditorFixture()
      }
    }
  }

  private struct CounterSurfaceApp: App {
    var body: some Scene {
      WindowGroup("Primary", id: WindowIdentifier("primary")) {
        CounterSurfaceView()
      }
    }
  }

  @MainActor
  private struct CounterSurfaceView: View {
    @State private var count = 0

    var body: some View {
      Panel(id: "counter") {
        Text("Count \(count)")
          .focusable(true)
      }
      .keyCommand("Increment", key: .character("i"), modifiers: .ctrl) {
        count += 1
      }
    }
  }

  private struct ClipboardTextEditorFixture: View {
    @State private var text = "hello"

    var body: some View {
      TextEditor(text: $text)
        .frame(width: 12, height: 3)
    }
  }

  private struct ScrollSurfaceApp: App {
    var body: some Scene {
      WindowGroup("Primary", id: WindowIdentifier("primary")) {
        ScrollView(.vertical) {
          VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<20) { index in
              Text("Row \(index)")
            }
          }
        }
      }
    }
  }

  private struct ExitBindingApp: App {
    var exitKey = KeyPress(.character("c"), modifiers: .ctrl)
    var editsText = false

    init() {}

    init(exitKey: KeyPress, editsText: Bool) {
      self.exitKey = exitKey
      self.editsText = editsText
    }

    var body: some Scene {
      WindowGroup("Primary", id: WindowIdentifier("primary")) {
        ExitBindingView(editsText: editsText)
      }
      .exitOnKeys([exitKey])
    }
  }

  private struct ExitBindingView: View {
    let editsText: Bool
    @State private var count = 0
    @State private var text = "hello"

    var body: some View {
      Panel(id: "exit-test") {
        VStack {
          Text("Count \(count)")
          if editsText {
            TextEditor(text: $text).frame(width: 12, height: 3)
          } else {
            Text("Focus").focusable(true)
          }
        }
      }
      .keyCommand("Increment", key: .character("i"), modifiers: .ctrl) {
        count += 1
      }
    }
  }

  @Test(
    "unclaimed hosted exit keys report an error and keep accepting input",
    .timeLimit(.minutes(1)),
    arguments: [
      KeyPress(.character("c"), modifiers: .ctrl),
      KeyPress(.character("q"), modifiers: .ctrl),
      KeyPress(.character("q")),
    ], [false, true]
  )
  func hostedExitKeysKeepSessionAlive(exitKey: KeyPress, editsText: Bool) async throws {
    let recorder = SurfaceRecorder()
    var issues: [RuntimeIssue] = []
    let session = try HostedSceneSession(
      for: ExitBindingApp(exitKey: exitKey, editsText: editsText),
      sceneID: WindowIdentifier("primary"),
      host: hostedSurface(surfaceRecorder: recorder),
      runtimeIssueSink: RuntimeIssueSink { issues.append($0) }
    )
    let task = Task { try await session.start() }
    defer { session.stop() }
    await recorder.updates.wait { recorder.surfaceCount >= 1 }

    session.send(.key(exitKey))
    session.send(.key(exitKey))
    session.send(.key(.init(.character("i"), modifiers: .ctrl)))
    await recorder.updates.wait {
      recorder.latestSurface?.lines.contains(where: { $0.contains("Count 1") }) == true
    }

    #expect(issues.count == 1)
    #expect(issues.first?.severity == .error)
    #expect(issues.first?.typedCode == .Lifecycle.userExitUnsupported)
    if editsText {
      #expect(recorder.latestSurface?.lines.contains(where: { $0.contains("hello") }) == true)
      #expect(recorder.latestSurface?.lines.contains(where: { $0.contains("qhello") }) == false)
    }
    session.stop()
    #expect(try await task.value == .inputEnded)
  }

  @Test("hosted scene session rerenders when the native raster host refreshes")
  func hostedSceneSessionRerendersOnSurfaceRefresh() async throws {
    let recorder = SurfaceRecorder()
    let surface = hostedSurface(surfaceRecorder: recorder)
    let session = try HostedSceneSession(
      for: HostedApp(),
      sceneID: WindowIdentifier("primary"),
      host: surface
    )

    let task = Task {
      try await session.start()
    }

    await recorder.updates.wait { recorder.surfaceCount >= 1 }

    surface.updateSurfaceSize(.init(width: 32, height: 8))
    session.requestSurfaceRefresh()

    await recorder.updates.wait {
      recorder.surfaceCount >= 2 && recorder.latestSurface?.size == .init(width: 32, height: 8)
    }

    session.stop()
    let exitReason = try await task.value

    #expect(exitReason == .inputEnded)
  }

  @Test("hosted scene session publishes raster surfaces and accepts direct input events")
  func hostedSurfaceSessionPublishesRasterSurfaceAndAcceptsDirectInputEvents() async throws {
    let recorder = SurfaceRecorder()
    let session = try HostedSceneSession(
      for: CounterSurfaceApp(),
      sceneID: WindowIdentifier("primary"),
      host: hostedSurface(surfaceRecorder: recorder)
    )

    let task = Task {
      try await session.start()
    }

    await recorder.updates.wait { recorder.surfaceCount >= 1 }

    #expect(recorder.latestSurface?.lines.contains(where: { $0.contains("Count 0") }) == true)

    session.send(.key(.init(.character("i"), modifiers: .ctrl)))
    await recorder.updates.wait {
      recorder.latestSurface?.lines.contains(where: { $0.contains("Count 1") }) == true
    }

    session.stop()
    let exitReason = try await task.value

    #expect(exitReason == .inputEnded)
  }

  @Test("hosted scene session forwards live scroll-region offsets in semantic frames")
  func hostedSceneSessionForwardsScrollOffsets() async throws {
    // This is the path the native SwiftUI and Android hosts consume: the
    // SemanticFrame delivered to `onFrame` must carry each scroll region's
    // live offset (enriched from the scroll-position registry), so those hosts
    // can route nested scrolling the way the web host already does.
    let recorder = SemanticFrameRecorder()
    let session = try HostedSceneSession(
      for: ScrollSurfaceApp(),
      sceneID: WindowIdentifier("primary"),
      host: hostedSurface(semanticRecorder: recorder)
    )

    let task = Task {
      try await session.start()
    }

    await recorder.updates.wait { recorder.latestSnapshot?.scrollRoutes.isEmpty == false }
    let route = try #require(recorder.latestSnapshot?.scrollRoutes.first)
    #expect(route.contentOffset == .zero)

    let viewport = route.viewportRect
    let center = Point(
      CellPoint(
        x: viewport.origin.x + max(0, viewport.size.width / 2),
        y: viewport.origin.y + max(0, viewport.size.height / 2)
      )
    )
    session.send(.mouse(.init(kind: .scrolled(deltaX: 0, deltaY: 2), location: center)))

    await recorder.updates.wait {
      (recorder.latestSnapshot?.scrollRoutes.first?.contentOffset.y ?? 0) == 2
    }
    #expect(recorder.latestSnapshot?.scrollRoutes.first?.contentOffset.y == 2)

    session.stop()
    _ = try await task.value
  }

  @Test("native raster host forwards focused text clipboard writes")
  func hostedRasterSurfaceForwardsFocusedTextClipboardWrites() async throws {
    let surfaceRecorder = SurfaceRecorder()
    let clipboardRecorder = ClipboardRecorder()
    var issues: [RuntimeIssue] = []
    let session = try HostedSceneSession(
      for: ClipboardSurfaceApp(),
      sceneID: WindowIdentifier("primary"),
      host: hostedSurface(
        surfaceRecorder: surfaceRecorder,
        clipboardRecorder: clipboardRecorder
      ),
      runtimeIssueSink: RuntimeIssueSink { issues.append($0) }
    )

    let task = Task {
      try await session.start()
    }

    await surfaceRecorder.updates.wait { surfaceRecorder.surfaceCount >= 1 }

    session.send(.key(.init(.character("a"), modifiers: .ctrl)))
    session.send(.key(.init(.character("c"), modifiers: .ctrl)))

    await clipboardRecorder.updates.wait { clipboardRecorder.writes == ["hello"] }

    #expect(issues.isEmpty)
    session.stop()
    let exitReason = try await task.value
    #expect(exitReason == .inputEnded)
  }

  @Test("native raster host publishes damage-bearing semantic frames beside raster surfaces")
  func hostedRasterSurfacePublishesDamageBearingSemanticFramesBesideRasterSurfaces() async throws {
    let surfaceRecorder = SurfaceRecorder()
    let semanticRecorder = SemanticFrameRecorder()
    let session = try HostedSceneSession(
      for: AccessibilitySurfaceApp(),
      sceneID: WindowIdentifier("primary"),
      host: hostedSurface(
        surfaceRecorder: surfaceRecorder,
        semanticRecorder: semanticRecorder
      )
    )

    let task = Task {
      try await session.start()
    }

    await semanticRecorder.updates.wait {
      surfaceRecorder.surfaceCount >= 1
        && semanticRecorder.frameCount >= 1
        && semanticRecorder.latestSnapshot?.accessibilityNodes.contains {
          $0.label == "Primary action"
        } == true
    }

    #expect(surfaceRecorder.latestSurface == semanticRecorder.latestSurface)
    #expect(semanticRecorder.frames.first?.sequence == 0)

    let stopExitReason = try await session.stopAndWait()
    let taskExitReason = try await task.value

    #expect(stopExitReason == .inputEnded)
    #expect(taskExitReason == .inputEnded)
  }

  @Test("native raster host damage matches the committed raster diff")
  func hostedRasterSurfaceDamageMatchesCommittedRasterDiff() async throws {
    let surface = hostedSurface()
    let session = try HostedSceneSession(
      for: CounterSurfaceApp(),
      sceneID: WindowIdentifier("primary"),
      host: surface
    )

    let task = Task {
      try await session.start()
    }

    let firstFrames = await surface.waitForFrames { frames in
      frames.contains { frame in
        rasterText(in: frame).contains("Count 0")
      }
    }
    let first = try #require(
      firstFrames.first { frame in
        rasterText(in: frame).contains("Count 0")
      })

    session.send(.key(.init(.character("i"), modifiers: .ctrl)))

    let updatedFrames = await surface.waitForFrames { frames in
      frames.contains { frame in
        frame.sequence > first.sequence && rasterText(in: frame).contains("Count 1")
      }
    }
    let second = try #require(
      updatedFrames.first { frame in
        frame.sequence > first.sequence && rasterText(in: frame).contains("Count 1")
      })
    let previous = try #require(
      updatedFrames
        .filter { frame in frame.sequence < second.sequence }
        .max { lhs, rhs in lhs.sequence < rhs.sequence })

    #expect(
      second.rasterDamage
        == RasterSurfaceDamageDiff.diff(
          previous: previous.raster,
          current: second.raster
        ).map { HostDamage($0) }
    )

    let stopExitReason = try await session.stopAndWait()
    let taskExitReason = try await task.value

    #expect(stopExitReason == .inputEnded)
    #expect(taskExitReason == .inputEnded)
  }

  @Test("hosted scene session throws when the requested scene does not exist")
  func hostedSceneSessionThrowsForUnknownScene() throws {
    do {
      _ = try HostedSceneSession(
        for: HostedApp(),
        sceneID: WindowIdentifier("missing"),
        host: hostedSurface()
      )
      Issue.record("Expected a missing-scene error")
    } catch let error as HostedSceneSessionError {
      #expect(error == .sceneNotFound(WindowIdentifier("missing")))
    } catch {
      Issue.record("Unexpected error: \(error)")
    }
  }

  @Test("hosted scene session schedules a new frame after direct style updates")
  func hostedSceneSessionRerendersOnStyleUpdate() async throws {
    let recorder = SurfaceRecorder()
    let surface = hostedSurface(surfaceRecorder: recorder)
    let session = try HostedSceneSession(
      for: HostedApp(),
      sceneID: WindowIdentifier("primary"),
      host: surface
    )

    let task = Task {
      try await session.start()
    }

    await recorder.updates.wait { recorder.surfaceCount >= 1 }

    surface.updateStyle(
      .init(
        appearance: .init(
          foregroundColor: .black,
          backgroundColor: .white,
          tintColor: .blue,
          source: .override
        ),
        theme: .init(
          foreground: try! .hex("#0F172A"),
          background: try! .hex("#F8FAFC"),
          tint: try! .hex("#2563EB"),
          separator: try! .hex("#CBD5E1"),
          selection: try! .hex("#DBEAFE"),
          placeholder: try! .hex("#94A3B8"),
          link: try! .hex("#2563EB"),
          fill: try! .hex("#F1F5F9"),
          windowBackground: try! .hex("#E2E8F0"),
          success: try! .hex("#16A34A"),
          warning: try! .hex("#D97706"),
          danger: try! .hex("#DC2626"),
          info: try! .hex("#0284C7"),
          muted: try! .hex("#64748B")
        )
      )
    )
    session.requestSurfaceRefresh()

    await recorder.updates.wait { recorder.surfaceCount >= 2 }

    session.stop()
    let exitReason = try await task.value

    #expect(exitReason == .inputEnded)
  }

  @Test("hosted scene session publishes committed focus indicator changes")
  func hostedSceneSessionPublishesFocusIndicatorChanges() async throws {
    let recorder = FocusIndicatorRecorder()
    let session = try HostedSceneSession(
      for: FocusIndicatorApp(),
      sceneID: WindowIdentifier("primary"),
      host: hostedSurface(),
      onFocusIndicatorChange: { indicator in
        recorder.record(indicator)
      }
    )

    let task = Task {
      try await session.start()
    }

    await recorder.updates.wait { recorder.indicators.last?.semantics == .activate }
    #expect(session.currentFocusIndicator.prefersTextInput == false)

    session.sendInput([0x09])

    await recorder.updates.wait { recorder.indicators.last?.semantics == .edit }
    #expect(session.currentFocusIndicator.prefersTextInput)

    let stopExitReason = try await session.stopAndWait()
    let taskExitReason = try await task.value

    #expect(stopExitReason == .inputEnded)
    #expect(taskExitReason == .inputEnded)
    #expect(session.currentFocusIndicator == .none)
    #expect(recorder.indicators.map(\.semantics) == [.activate, .edit, .none])
  }

  @Test("hosted scene session stopAndWait returns nil when the session was never started")
  func hostedSceneSessionStopAndWaitReturnsNilWhenNeverStarted() async throws {
    let session = try HostedSceneSession(
      for: HostedApp(),
      sceneID: WindowIdentifier("primary"),
      host: hostedSurface()
    )

    let exitReason = try await session.stopAndWait()

    #expect(exitReason == nil)
    #expect(session.currentFocusIndicator == .none)
  }

  @Test(
    "hosted scene session stopAndWait owns shutdown after the original start waiter is cancelled"
  )
  func hostedSceneSessionStopAndWaitOwnsShutdownAfterCancelledStartWaiter() async throws {
    let recorder = SurfaceRecorder()
    let session = try HostedSceneSession(
      for: HostedApp(),
      sceneID: WindowIdentifier("primary"),
      host: hostedSurface(surfaceRecorder: recorder)
    )

    let task = Task {
      try await session.start()
    }

    await recorder.updates.wait { recorder.surfaceCount >= 1 }

    task.cancel()

    let stopExitReason = try await session.stopAndWait()
    let taskExitReason = try await task.value

    #expect(stopExitReason == .inputEnded)
    #expect(taskExitReason == .inputEnded)
  }

  private func hostedSurface(
    surfaceRecorder: SurfaceRecorder? = nil,
    semanticRecorder: SemanticFrameRecorder? = nil,
    clipboardRecorder: ClipboardRecorder? = nil
  ) -> NativeRasterHost {
    NativeRasterHost(
      surfaceSize: .init(width: 24, height: 6),
      appearance: .fallback,
      onFrame: { frame in
        surfaceRecorder?.record(frame.raster)
        semanticRecorder?.record(
          frame
        )
      },
      onClipboardWrite: { text in
        clipboardRecorder?.record(text)
        return clipboardRecorder != nil
      }
    )
  }
}

private func rasterText(
  in frame: SemanticFrame
) -> String {
  frame.raster.lines.joined(separator: "\n")
}

@MainActor
private final class SurfaceRecorder {
  private(set) var surfaces: [RasterSurface] = []
  let updates = MainActorConditionSignal()

  var surfaceCount: Int {
    surfaces.count
  }

  var latestSurface: RasterSurface? {
    surfaces.last
  }

  func record(
    _ surface: RasterSurface
  ) {
    surfaces.append(surface)
    updates.notify()
  }
}

@MainActor
private final class SemanticFrameRecorder {
  private(set) var frames:
    [(
      sequence: SemanticFrameSequence,
      surface: RasterSurface,
      snapshot: SemanticSnapshot,
      focused: Identity?,
      damage: HostDamage?
    )] =
      []

  let updates = MainActorConditionSignal()

  var frameCount: Int {
    frames.count
  }

  var latestSurface: RasterSurface? {
    frames.last?.surface
  }

  var latestSnapshot: SemanticSnapshot? {
    frames.last?.snapshot
  }

  func record(
    _ frame: SemanticFrame
  ) {
    frames.append(
      (
        sequence: frame.sequence,
        surface: frame.raster,
        snapshot: frame.semantics,
        focused: frame.focusedIdentity,
        damage: frame.rasterDamage
      )
    )
    updates.notify()
  }
}

@MainActor
private final class FocusIndicatorRecorder {
  private(set) var indicators: [FocusIndicator] = []
  let updates = MainActorConditionSignal()

  func record(
    _ indicator: FocusIndicator
  ) {
    indicators.append(indicator)
    updates.notify()
  }
}

@MainActor
private final class ClipboardRecorder {
  private(set) var writes: [String] = []
  let updates = MainActorConditionSignal()

  func record(
    _ text: String
  ) {
    writes.append(text)
    updates.notify()
  }
}
