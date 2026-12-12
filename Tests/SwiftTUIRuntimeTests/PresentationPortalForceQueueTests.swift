import Foundation
@_spi(Launch) import SwiftTUIProfiling
@_spi(Testing) import SwiftTUITestSupport
import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

/// Runtime coverage for the presentation-portal force-queue narrowing (F08
/// step 4): a selective frame with a non-empty invalidation set no longer
/// queues the portal root unconditionally. Declarative open/close and
/// source-removal prune are preserved by the post-evaluation reconcile
/// escalation, pinned here through the publication diagnostics TSV.
///
/// Serialized: the tests toggle the process-wide publication-diagnostics
/// configuration around each run.
@MainActor
@Suite(.serialized)
struct PresentationPortalForceQueueTests {
  @Test("unrelated invalidation leaves the portal root unqueued and unescalated")
  func unrelatedInvalidationLeavesPortalRootUnqueued() async throws {
    let outcome = try await runPortalForceQueueScenario(
      rootLabel: "PortalForceQueueCounterRoot",
      steps: { terminal in
        [
          .awaitCondition {
            terminal.frames.contains { $0.contains("Count 0") }
          },
          .press(KeyPress(.return)),
          .awaitCondition {
            terminal.frames.contains { $0.contains("Count 1") }
          },
          .press(KeyPress(.character("c"), modifiers: .ctrl)),
        ]
      },
      viewBuilder: {
        SheetForceQueueCounterProbe()
      }
    )

    #expect(outcome.frames.contains { $0.contains("Count 1") })
    let interactionRows = outcome.rows.filter { row in
      (Int(row["invalidated"] ?? "") ?? 0) > 0 && isSelectiveRow(row)
    }
    #expect(!interactionRows.isEmpty)
    #expect(
      interactionRows.allSatisfy { row in
        row["runtime_publication_portal_root_queued"] == "0"
      }
    )
    #expect(
      interactionRows.allSatisfy { row in
        row["runtime_publication_portal_escalated"] != "1"
      }
    )
  }

  @Test("declarative sheet opens in the committed frame via reconcile escalation")
  func declarativeSheetOpensSameFrameViaEscalation() async throws {
    let outcome = try await runPortalForceQueueScenario(
      rootLabel: "PortalForceQueueSheetOpenRoot",
      steps: { terminal in
        [
          .awaitCondition {
            terminal.frames.contains { $0.contains("Open Sheet") }
          },
          .press(KeyPress(.return)),
          .awaitCondition {
            terminal.frames.contains { $0.contains("SheetBodyMarker") }
          },
          .press(KeyPress(.character("c"), modifiers: .ctrl)),
        ]
      },
      viewBuilder: {
        SheetForceQueueOpenProbe()
      }
    )

    // Same-frame visibility IS the escalation evidence for sheets: the
    // committed open frame is the eager focus-sync rerender (default focus
    // adopts into the modal), which only runs because the discarded selective
    // pass escalated and composed the sheet into its focus regions. The
    // committed row is therefore root-forced; the escalation flag is pinned
    // directly on the (focus-neutral) toast scenario instead.
    //
    // A selective row may queue the portal root only through the PRE-PLAN
    // reconcile prediction (a queued-dirty emitter for a declared source —
    // the open sheet's follow-up frames); the unconditional install-queue
    // stays retired.
    #expect(outcome.frames.contains { $0.contains("SheetBodyMarker") })
    let selectiveRows = outcome.rows.filter(isSelectiveRow)
    #expect(!selectiveRows.isEmpty)
    #expect(
      selectiveRows.allSatisfy { row in
        row["runtime_publication_portal_root_queued"] == "0"
          || row["runtime_publication_portal_root_predicted"] == "1"
      }
    )
  }

  @Test("declarative toast open and close escalate the committed selective frame")
  func declarativeToastTogglesViaEscalation() async throws {
    let outcome = try await runPortalForceQueueScenario(
      rootLabel: "PortalForceQueueToastToggleRoot",
      steps: { terminal in
        [
          .awaitCondition {
            terminal.frames.contains { $0.contains("Toggle Toast") }
          },
          .press(KeyPress(.return)),
          .awaitCondition {
            terminal.frames.contains { $0.contains("ToastBodyMarker") }
          },
          .press(KeyPress(.return)),
          .awaitCondition {
            terminal.frames.last.map { !$0.contains("ToastBodyMarker") } ?? false
          },
          .press(KeyPress(.character("c"), modifiers: .ctrl)),
        ]
      },
      viewBuilder: {
        ToastForceQueueToggleProbe()
      }
    )

    #expect(outcome.frames.contains { $0.contains("ToastBodyMarker") })
    let finalFrame = try #require(outcome.frames.last)
    #expect(!finalFrame.contains("ToastBodyMarker"))
    // Toasts adopt no focus, so no eager focus-sync rerender replaces the
    // reconciling pass. The OPEN reaches the portal via the post-plan
    // escalation (the source is not yet declared, so the pre-plan prediction
    // cannot see it): a formed, never install-queued selective plan whose
    // emitter observation escalates. The CLOSE reaches it via the pre-plan
    // prediction instead (declared source + queued-dirty emitter), so the
    // committed close frame roots the plan at the portal directly — one
    // pass, no narrow-plan-then-escalation double resolve.
    let escalatedRows = outcome.rows.filter { row in
      row["runtime_publication_portal_escalated"] == "1"
    }
    #expect(escalatedRows.count >= 1)
    #expect(
      escalatedRows.allSatisfy { row in
        row["runtime_publication_portal_root_queued"] == "0"
          && isSelectiveRow(row)
      }
    )
    let predictedRows = outcome.rows.filter { row in
      row["runtime_publication_portal_root_predicted"] == "1"
    }
    #expect(predictedRows.count >= 1)
    #expect(
      predictedRows.allSatisfy { row in
        row["runtime_publication_portal_root_queued"] == "1"
      }
    )
  }

  @Test("declarative sheet dismiss prunes the overlay via reconcile escalation")
  func declarativeSheetClosesViaEscalation() async throws {
    let outcome = try await runPortalForceQueueScenario(
      rootLabel: "PortalForceQueueSheetCloseRoot",
      steps: { terminal in
        [
          .awaitCondition {
            terminal.frames.contains { $0.contains("Open Sheet") }
          },
          .press(KeyPress(.return)),
          .awaitCondition {
            terminal.frames.contains { $0.contains("SheetBodyMarker") }
          },
          .press(KeyPress(.escape)),
          .awaitCondition {
            terminal.frames.last.map { !$0.contains("SheetBodyMarker") } ?? false
          },
          .press(KeyPress(.character("c"), modifiers: .ctrl)),
        ]
      },
      viewBuilder: {
        SheetForceQueueOpenProbe()
      }
    )

    // Visibility both ways is the contract; the committed open/close frames
    // are focus-sync rerenders (focus moves into and back out of the modal),
    // so the escalation flag is pinned on the toast scenario instead.
    #expect(outcome.frames.contains { $0.contains("SheetBodyMarker") })
    let finalFrame = try #require(outcome.frames.last)
    #expect(!finalFrame.contains("SheetBodyMarker"))
  }

  @Test("removing a declared source subtree prunes its overlay")
  func declaredSourceRemovalPrunesOverlay() async throws {
    let outcome = try await runPortalForceQueueScenario(
      rootLabel: "PortalForceQueueToastRemovalRoot",
      steps: { terminal in
        [
          .awaitCondition {
            terminal.frames.contains { $0.contains("Show Toast") }
          },
          .press(KeyPress(.return)),
          .awaitCondition {
            terminal.frames.contains { $0.contains("ToastBodyMarker") }
          },
          .press(KeyPress(.tab)),
          .press(KeyPress(.return)),
          .awaitCondition {
            terminal.frames.last.map { frame in
              frame.contains("SectionRemoved") && !frame.contains("ToastBodyMarker")
            } ?? false
          },
          .press(KeyPress(.character("c"), modifiers: .ctrl)),
        ]
      },
      viewBuilder: {
        ToastForceQueueRemovalProbe()
      }
    )

    #expect(outcome.frames.contains { $0.contains("ToastBodyMarker") })
    let finalFrame = try #require(outcome.frames.last)
    #expect(finalFrame.contains("SectionRemoved"))
    #expect(!finalFrame.contains("ToastBodyMarker"))
  }

  @Test("focus-sync rerender passes do not re-carry the trigger into a portal-root pass")
  func rerenderPassesDropInertTriggerReCarry() async throws {
    let outcome = try await runPortalForceQueueScenario(
      rootLabel: "PortalForceQueueRerenderReCarryRoot",
      steps: { terminal in
        [
          .awaitCondition {
            terminal.frames.contains { $0.contains("Open Sheet") }
          },
          .press(KeyPress(.return)),
          .awaitCondition {
            terminal.frames.contains { $0.contains("SheetBodyMarker") }
          },
          .press(KeyPress(.character("x"))),
          .awaitCondition {
            terminal.frames.contains { $0.contains("x") }
          },
          .press(KeyPress(.escape)),
          .awaitCondition {
            terminal.frames.last.map { !$0.contains("SheetBodyMarker") } ?? false
          },
          .press(KeyPress(.character("c"), modifiers: .ctrl)),
        ]
      },
      viewBuilder: {
        SheetRerenderReCarryProbe()
      }
    )

    // Behavior contract: the sheet opens same-frame, focus relocates into its
    // TextField (the typed character echoes), and ESC dismisses it — all the
    // semantics the trigger's ORIGINAL invalidation (pass 1) provides.
    #expect(outcome.frames.contains { $0.contains("SheetBodyMarker") })
    #expect(outcome.frames.contains { $0.contains("x") })
    let finalFrame = try #require(outcome.frames.last)
    #expect(!finalFrame.contains("SheetBodyMarker"))
    #expect(finalFrame.contains("Background"))
    // Narrowing contract: the committed row is the focus-sync rerender pass
    // (focus relocation into/out of the modal reruns the frame body). The
    // rerender re-carries the original invalidation set for reuse-denial
    // safety, but the presentation trigger is a childless zero-size leaf —
    // re-carrying it re-queues it dirty, which predicts a portal reconcile
    // escalation and roots the ENTIRE rerender pass at the portal
    // (re-resolving background + overlay a second time each open). The
    // trigger's activation was fully consumed by the eager pass; the
    // committed rerender rows must plan narrowly.
    #expect(
      outcome.rows.allSatisfy { row in
        row["runtime_publication_portal_root_predicted"] != "1"
      }
    )
    #expect(
      outcome.rows.allSatisfy { row in
        row["runtime_publication_portal_escalated"] != "1"
      }
    )
  }

  @Test("portal attachment content keeps one stable state owner across passes")
  func portalAttachmentStateOwnerStableAcrossPasses() async throws {
    ViewNode.RuntimeStateFlipProbe.reset()
    let outcome = try await runPortalForceQueueScenario(
      rootLabel: "PortalForceQueueStateOwnerRoot",
      steps: { terminal in
        [
          .awaitCondition {
            terminal.frames.contains { $0.contains("Open Sheet") }
          },
          .press(KeyPress(.return)),
          .awaitCondition {
            terminal.frames.contains { $0.contains("SheetBodyMarker") }
          },
          .press(KeyPress(.escape)),
          .awaitCondition {
            terminal.frames.last.map { !$0.contains("SheetBodyMarker") } ?? false
          },
          .press(KeyPress(.character("c"), modifiers: .ctrl)),
        ]
      },
      viewBuilder: {
        SheetStateOwnerProbe()
      }
    )

    // The palette-shaped sheet adopts default focus into its TextField; the
    // rendered command row proves the body carrying that state resolved.
    #expect(outcome.frames.contains { $0.contains("SheetBodyMarker") })
    // The runtime focus flip must land EXACTLY once (the adoption). A
    // second reader-attributed flip invalidation means the flip RE-FIRED:
    // the attachment content's state owner moved to a different host node
    // on a later pass, the re-hosted slot re-seeded from its authored
    // default, and focus-sync treated the unchanged runtime value as a
    // change — re-invalidating the sheet cone one extra frame per open
    // (and, in the same class, dropping any @State written by a superseded
    // pass). Single-child declared-child flattening lets the wrapper's
    // committed snapshot claim the child's identity
    // (`normalizeResolvedElements` count==1 returns the child element as
    // the wrapper's resolved root); the flatten-shadowed state-owner
    // tiebreak (`ViewGraph.flattenedAuthoredOwnerNodeIDByIdentity`) keeps the
    // authored child node hosting the slots across every later pass.
    // DEBUG-only: the probe's increment compiles out of release (F118), so
    // the release soundness lane sees a permanent 0 — the flip-count oracle
    // only exists in DEBUG builds.
    #if DEBUG
      #expect(ViewNode.RuntimeStateFlipProbe.count == 1)
    #endif
  }

  @Test("imperative presentation still opens without the portal force-queue")
  func imperativePresentationUnaffected() async throws {
    let outcome = try await runPortalForceQueueScenario(
      rootLabel: "PortalForceQueueImperativeRoot",
      steps: { terminal in
        [
          .awaitCondition {
            terminal.frames.contains { $0.contains("Show Imperative") }
          },
          .press(KeyPress(.return)),
          .awaitCondition {
            terminal.frames.contains { $0.contains("ImpToastUp") }
          },
          .press(KeyPress(.character("c"), modifiers: .ctrl)),
        ]
      },
      viewBuilder: {
        ImperativeToastForceQueueProbe()
      }
    )

    #expect(outcome.frames.contains { $0.contains("HandleLive") })
    #expect(outcome.frames.contains { $0.contains("Presses 1") })
    #expect(outcome.frames.contains { $0.contains("ImpToastUp") })
  }
}

// MARK: - Live-state handle unit probe

extension PresentationPortalForceQueueTests {
  @Test("live-state handles present onto the live registry and survive a draft publish")
  func liveStateHandlePresentsOntoLiveRegistry() {
    let state = PresentationPortalState()
    var environment = EnvironmentValues()
    state.injectHandles(
      into: &environment,
      hostIdentity: testIdentity("Host"),
      invalidator: nil
    )

    let portalEntryID = PortalEntryID(
      sourceIdentity: Identity(components: ["__ImperativePresentation", "unit-toast"]),
      token: .imperative("unit-toast")
    )
    // Present while a draft is in flight: the publish must replay the
    // operation instead of wiping it.
    let draft = state.makeDraft()
    environment.toastPresentationCoordinator.present(
      ToastPresentationItem(
        id: portalEntryID,
        contentPayloads: portalDeclaredBuilderChildren(from: Text("UnitToast")),
        style: .info,
        duration: nil,
        dismiss: {}
      )
    )
    #expect(state.overlayEntries().count == 1)
    draft.commit()
    #expect(state.overlayEntries().count == 1)
    #expect(state.makeDraft().overlayEntries().count == 1)
  }
}

// MARK: - Scenario Runner

private struct PortalForceQueueOutcome {
  var frames: [String]
  var rows: [[String: String]]
}

/// Whether the row's frame evaluated selectively. A frame that evaluates from
/// the root forms a plan too, so the plan's result alone does not say it.
private func isSelectiveRow(_ row: [String: String]) -> Bool {
  row["runtime_dirty_plan_result"] == "formed"
    && row["runtime_selective_evaluation_disabled_reasons"] == "-"
}

@MainActor
private func runPortalForceQueueScenario<V: View>(
  rootLabel: String,
  steps: (PortalForceQueueRecordingTerminalHost) -> [PortalForceQueueInputStep],
  viewBuilder: @escaping @MainActor () -> V
) async throws -> PortalForceQueueOutcome {
  let wasEnabled = RuntimeRegistrationPublicationDiagnosticsConfiguration.isEnabled
  RuntimeRegistrationPublicationDiagnosticsConfiguration.isEnabled = true
  defer {
    RuntimeRegistrationPublicationDiagnosticsConfiguration.isEnabled = wasEnabled
  }

  let timeoutLog = PortalForceQueueTimeoutLog()
  let terminal = PortalForceQueueRecordingTerminalHost(
    surfaceSize: .init(width: 60, height: 16),
    timeline: timeoutLog
  )
  let rootIdentity = testIdentity(rootLabel)
  let diagnosticsURL = FileManager.default.temporaryDirectory
    .appendingPathComponent("termui-portal-force-queue-\(UUID().uuidString).tsv")
  defer {
    try? FileManager.default.removeItem(at: diagnosticsURL)
  }

  let inputReader = PortalForceQueueAwaitedInputReader(
    frameSignal: terminal.frameSignal,
    timeoutLog: timeoutLog,
    frameCount: { terminal.frames.count },
    steps: steps(terminal)
  )
  let runLoop = RunLoop(
    rootIdentity: rootIdentity,
    host: terminal,
    inputReader: inputReader,
    signalReader: PortalForceQueueEmptySignalReader(),
    sceneStateStore: SceneStateStore(
      initialState: 0,
      invalidationIdentities: [rootIdentity]
    ),
    focusTracker: FocusTracker(invalidationIdentities: [rootIdentity]),
    proposal: .init(width: 60, height: 16),
    viewBuilder: { _, _ in
      viewBuilder()
    }
  )
  runLoop.frameSink = TSVFileSink(path: diagnosticsURL.path)

  let result = try await runLoop.run()
  #expect(result.exitReason == .userExit(KeyPress(.character("c"), modifiers: .ctrl)))
  if !timeoutLog.timedOutSteps.isEmpty {
    Issue.record(
      """
      input steps \(timeoutLog.timedOutSteps) timed out awaiting their frame \
      condition; timeline:
      \(timeoutLog.events.joined(separator: "\n"))
      last frames:
      \(terminal.frames.suffix(3).joined(separator: "\n=== frame ===\n"))
      """
    )
  }

  let diagnostics = try String(contentsOf: diagnosticsURL, encoding: .utf8)
  try? diagnostics.write(toFile: "/tmp/pfq-last.tsv", atomically: true, encoding: .utf8)
  return PortalForceQueueOutcome(
    frames: terminal.frames,
    rows: portalForceQueueDiagnosticRows(diagnostics)
  )
}

// MARK: - Fixtures

/// The count belongs to a child view, so the key's own frame invalidates that
/// child and is selective. State in the root view would make it a root frame.
private struct SheetForceQueueCounterProbe: View {
  @State private var isPresented = false

  private struct CounterButton: View {
    @State private var count = 0

    var body: some View {
      Button("Count \(count)") {
        count += 1
      }
    }
  }

  var body: some View {
    VStack {
      CounterButton()
      Text("Filler")
        .sheet(isPresented: $isPresented) {
          Text("SheetBodyMarker")
        }
    }
  }
}

private struct SheetForceQueueOpenProbe: View {
  @State private var isPresented = false

  var body: some View {
    VStack {
      Button("Open Sheet") {
        isPresented = true
      }
      .sheet(isPresented: $isPresented) {
        Text("SheetBodyMarker")
      }
      Text("Background")
    }
  }
}

private struct SheetRerenderReCarryProbe: View {
  @State private var isPresented = false

  var body: some View {
    VStack {
      Button("Open Sheet") {
        isPresented = true
      }
      .sheet(isPresented: $isPresented) {
        SheetRerenderReCarryContent()
      }
      Text("Background")
    }
  }
}

private struct SheetStateOwnerProbe: View {
  @State private var isPresented = false

  var body: some View {
    VStack {
      Button("Open Sheet") {
        isPresented = true
      }
      .panel(id: "stateOwnerHost")
      // A contentless palette renders the framework's own body, which carries
      // the `@State`/`@FocusState` this probe is about. The absorbed command's
      // name is the body's rendered marker: the caller no longer supplies
      // content, so a contributed row is what proves the body is up.
      .paletteCommand(name: "SheetBodyMarker", action: {})
      .paletteSheet("Palette", isPresented: $isPresented)
      Text("Background")
    }
  }
}

/// Gallery-command-palette replica: the outer wrapper returns a single-child
/// `Group` (the gallery's documented workaround that gives the stateful body
/// a declared-child node of its own on the creation pass), and the body is a
/// @FocusState-bound TextField that takes default focus on open plus a
/// genuine value reader of the binding. The @FocusState slot lives on
/// whatever node hosts the body — the state owner the stable-owner test pins
/// across passes.
private struct SheetStateOwnerContent: View {
  var body: some View {
    Group {
      SheetStateOwnerBody()
    }
  }
}

private struct SheetStateOwnerBody: View {
  @State private var query = ""
  @FocusState private var isQueryFocused: Bool
  @Namespace private var focusNamespace

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(isQueryFocused ? "FocusedMarker" : "UnfocusedMarker")
      TextField("Filter", text: $query)
        .focused($isQueryFocused)
        .prefersDefaultFocus(in: focusNamespace)
      Divider()
      Text("SheetBodyMarker")
    }
    .padding(1)
    .frame(minWidth: 44, alignment: .leading)
    .focusScope(focusNamespace)
  }
}

/// Sheet content modeled on the gallery command palette: a TextField that
/// takes default focus on open, so the open frame is guaranteed to run the
/// focus-sync rerender (relocation into the modal).
private struct SheetRerenderReCarryContent: View {
  @State private var query = ""
  @Namespace private var focusNamespace

  var body: some View {
    VStack {
      Text("SheetBodyMarker")
      TextField("Query", text: $query)
        .prefersDefaultFocus(in: focusNamespace)
    }
    .focusScope(focusNamespace)
  }
}

private struct ToastForceQueueToggleProbe: View {
  @State private var isPresented = false

  var body: some View {
    VStack {
      Button("Toggle Toast") {
        isPresented.toggle()
      }
      .toast(isPresented: $isPresented, duration: nil) {
        Text("ToastBodyMarker")
      }
      Text("Background")
    }
  }
}

private struct ToastForceQueueRemovalProbe: View {
  @State private var showsSection = true
  @State private var isPresented = false

  var body: some View {
    VStack {
      if showsSection {
        Button("Show Toast") {
          isPresented = true
        }
        .toast(isPresented: $isPresented, duration: nil) {
          Text("ToastBodyMarker")
        }
      } else {
        Text("SectionRemoved")
      }
      Button("Remove Section") {
        showsSection = false
      }
    }
  }
}

private struct ImperativeToastForceQueueProbe: View {
  var body: some View {
    ImperativeToastForceQueueButton()
  }
}

private struct ImperativeToastForceQueueButton: View {
  @Environment(\.toastPresentationCoordinator) private var toastCoordinator
  @State private var presses = 0

  var body: some View {
    // Body-time read: @Environment resolves against the resolve-context
    // storage, so the handle VALUE must be captured here — a dispatch-time
    // read inside the action closure would see the environment default.
    let coordinator = toastCoordinator
    return VStack {
      Button("Show Imperative") {
        presses += 1
        let portalEntryID = PortalEntryID(
          sourceIdentity: Identity(components: ["__ImperativePresentation", "imperative-toast"]),
          token: .imperative("imperative-toast")
        )
        coordinator.present(
          ToastPresentationItem(
            id: portalEntryID,
            contentPayloads: portalDeclaredBuilderChildren(from: Text("ImpToastUp")),
            style: .info,
            duration: nil,
            dismiss: {}
          )
        )
      }
      Text(toastCoordinator.isAvailable ? "HandleLive" : "HandleDead")
      Text("Presses \(presses)")
    }
  }
}

// MARK: - Harness (modeled on PortalPrimitiveTests fixtures)

private func portalForceQueueDiagnosticRows(_ text: String) -> [[String: String]] {
  let lines = text.components(separatedBy: "\n").filter { !$0.isEmpty }
  guard let headerLine = lines.first else {
    return []
  }
  let headers = headerLine.components(separatedBy: "\t")
  return lines.dropFirst().map { line in
    let fields = line.components(separatedBy: "\t")
    var row: [String: String] = [:]
    for (index, header) in headers.enumerated() where index < fields.count {
      row[header] = fields[index]
    }
    return row
  }
}

private final class PortalForceQueueRecordingTerminalHost: TerminalHost {
  let surfaceSize: CellSize
  let capabilityProfile: TerminalCapabilityProfile
  let appearance: TerminalAppearance
  private(set) var frames: [String] = []
  private var lastPresentedSurface: RasterSurface?
  private let timeline: PortalForceQueueTimeoutLog?

  let frameSignal = MainActorConditionSignal()

  init(
    surfaceSize: CellSize,
    capabilityProfile: TerminalCapabilityProfile = .previewUnicode,
    appearance: TerminalAppearance = .fallback,
    timeline: PortalForceQueueTimeoutLog? = nil
  ) {
    self.surfaceSize = surfaceSize
    self.capabilityProfile = capabilityProfile
    self.appearance = appearance
    self.timeline = timeline
  }

  func enterSession() throws {}
  func exitSession() throws {}
  func clearScreen() throws {}
  func moveCursor(to _: CellPoint) throws {}

  @discardableResult
  func present(_ surface: RasterSurface) throws -> HostOutputMetrics {
    let renderer = TerminalSurfaceRenderer(
      capabilityProfile: capabilityProfile
    )
    let rendered = renderer.render(surface)
    frames.append(rendered.replacingOccurrences(of: "\r\n", with: "\n"))
    lastPresentedSurface = surface
    notifyFrameObservers()
    return HostOutputMetrics(
      bytesWritten: 0,
      linesTouched: 0,
      cellsChanged: 0,
      strategy: .fullRepaint
    )
  }

  func writeInvalidatingBaseline(_ output: String) throws {
    frames.append(output.replacingOccurrences(of: "\r\n", with: "\n"))
    notifyFrameObservers()
  }

  private func notifyFrameObservers() {
    let frameSignal = self.frameSignal
    let timeline = self.timeline
    let frameIndex = frames.count
    let summary = frames.last?
      .split(separator: "\n")
      .first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
      .map { String($0.trimmingCharacters(in: .whitespaces).prefix(24)) }
    MainActor.assumeIsolated {
      timeline?.note("frame \(frameIndex) presented: \(summary ?? "<blank>")")
      frameSignal.notify()
    }
  }
}

private enum PortalForceQueueInputStep {
  case press(KeyPress)
  case awaitCondition(predicate: @MainActor () -> Bool)
}

/// Records await steps that hit their deadline so a wrong predicate fails the
/// test with diagnosable state instead of hanging the serialized suite. Also
/// keeps an elapsed-time event timeline (frame arrivals, step transitions) so
/// a deadline hit on a starved CI runner shows *where* the time went.
@MainActor
private final class PortalForceQueueTimeoutLog {
  private(set) var timedOutSteps: [Int] = []
  private(set) var events: [String] = []
  private let start = ContinuousClock.now

  func recordTimeout(step: Int) {
    timedOutSteps.append(step)
    note("step \(step): timed out")
  }

  func note(_ message: String) {
    let elapsed = start.duration(to: .now)
    let milliseconds =
      elapsed.components.seconds * 1000
      + elapsed.components.attoseconds / 1_000_000_000_000_000
    events.append("+\(milliseconds)ms \(message)")
  }
}

private final class PortalForceQueueAwaitedInputReader: InputReading {
  private let steps: [PortalForceQueueInputStep]
  private let frameSignal: MainActorConditionSignal
  private let timeoutLog: PortalForceQueueTimeoutLog
  private let frameCount: @MainActor () -> Int

  init(
    frameSignal: MainActorConditionSignal,
    timeoutLog: PortalForceQueueTimeoutLog,
    frameCount: @escaping @MainActor () -> Int,
    steps: [PortalForceQueueInputStep]
  ) {
    self.frameSignal = frameSignal
    self.timeoutLog = timeoutLog
    self.frameCount = frameCount
    self.steps = steps
  }

  func events() -> AsyncStream<KeyPress> {
    AsyncStream { continuation in
      let steps = self.steps
      let frameSignal = self.frameSignal
      let timeoutLog = self.timeoutLog
      let frameCount = self.frameCount
      let task = Task { @MainActor in
        for (index, step) in steps.enumerated() {
          switch step {
          case .press(let event):
            timeoutLog.note("step \(index): yield \(event.key)")
            continuation.yield(event)
          case .awaitCondition(let predicate):
            timeoutLog.note("step \(index): await start")
            // Progress-gated wait. The gate runs 260+ suites concurrently on
            // the MainActor; a multi-second stretch of synchronous actor
            // occupancy freezes this reader's whole event chain (yield ->
            // adapter -> pump -> frame) together with the deadline's own sleep
            // continuation. A fixed wall-clock budget cannot bound that — the
            // awaited frame can always land just past the last deadline
            // (2026-07-07 Linux gate: 4 ms late after a 35 s freeze; 2026-07-12:
            // 17 ms late after a second freeze inside the grace window). So
            // rather than a fixed number of fixed-length deadlines, treat the
            // run as alive while it keeps presenting frames: re-arm on any
            // forward progress and fail only after `maxIdleWindows` consecutive
            // windows present no new frame. A starved-but-progressing run waits
            // as long as it needs; a dead or mispredicated scenario goes
            // frame-idle and still records a diagnosable timeout within
            // idleWindow * maxIdleWindows.
            var satisfied = false
            let idleWindow = Duration.seconds(20)
            let maxIdleWindows = 3
            // Absolute termination guard: a legitimately progressing run
            // satisfies in one or two windows, so this only bites a pathological
            // perpetual-frame livelock (which would otherwise reset the idle
            // count forever and hang the serialized gate). Well clear of any
            // real starved-but-progressing run.
            let maxTotalWindows = 20
            var idleWindows = 0
            var totalWindows = 0
            while totalWindows < maxTotalWindows {
              totalWindows += 1
              let framesBefore = frameCount()
              let waitTask = Task { @MainActor in
                await frameSignal.wait(until: predicate)
              }
              let timeoutTask = Task { @MainActor in
                try? await Task.sleep(for: idleWindow)
                waitTask.cancel()
              }
              await waitTask.value
              timeoutTask.cancel()
              if predicate() {
                satisfied = true
                timeoutLog.note("step \(index): await satisfied")
                break
              }
              let framesAfter = frameCount()
              if framesAfter != framesBefore {
                // Starved but alive: frames were presented this window, the
                // predicate just is not satisfied yet. Reset and keep waiting.
                idleWindows = 0
                timeoutLog.note(
                  "step \(index): window presented \(framesAfter - framesBefore) frame(s)"
                )
                continue
              }
              idleWindows += 1
              timeoutLog.note(
                "step \(index): idle window \(idleWindows)/\(maxIdleWindows), no new frame"
              )
              if idleWindows >= maxIdleWindows {
                break
              }
            }
            if !satisfied {
              timeoutLog.recordTimeout(step: index)
            }
          }
        }
        continuation.finish()
      }

      continuation.onTermination = { _ in
        task.cancel()
      }
    }
  }
}

private final class PortalForceQueueEmptySignalReader: SignalReading {
  func events() -> AsyncStream<String> {
    AsyncStream { continuation in
      continuation.finish()
    }
  }
}
