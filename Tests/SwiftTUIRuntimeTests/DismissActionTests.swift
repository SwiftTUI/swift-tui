@_spi(Testing) import SwiftTUITestSupport
import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

// What `@Environment(\.dismiss)` and `@Environment(\.isPresented)` do in each
// presentation and in a navigation stack (STUI-1646).
//
// The fixtures and the log have the shape of SwiftUI reference experiment 12 in
// swift-tui-examples (`SwiftUIReferenceDismissExperiments.swift`), so a log here
// can be compared with the log of SwiftUI. A test says so where SwiftTUI differs.
//
// Views present and dismiss through real input: a click or a key that the run
// loop handles. A test calls a kept action directly only where the question is
// what an action does after its view has gone, or outside a handler.

@MainActor
@Suite("The dismiss action")
struct DismissActionTests {
  private func harness<Content: View>(
    _ name: String, @ViewBuilder content: @escaping () -> Content
  ) throws -> StressRuntimeHarness<Content> {
    try StressRuntimeHarness(
      rootIdentity: testIdentity("DismissAction", name),
      size: .init(width: 60, height: 20),
      content: content)
  }

  // MARK: Presentations

  @Test(arguments: DismissPresentation.allCases)
  func contentDismissesItsPresentation(presentation: DismissPresentation) throws {
    let log = DismissLog()
    let h = try harness("Content-\(presentation)") {
      DismissPresenterFixture(log: log, presentation: presentation)
    }
    defer { h.shutdown() }
    #expect(log.isPresented["presenter"] == false)

    _ = try h.clickText("Present")
    #expect(log.isPresented["content"] == true)
    #expect(log.isPresented["presenter"] == false)
    #expect(log.take() == ["shown=true"])

    let frame = try h.clickText("Close content")
    #expect(log.take() == ["call content", "shown=false", "returned", "onDismiss"])
    #expect(!frame.contains("Close content"))
    #expect(frame.contains("Present"))
  }

  @Test func returnOnTheFocusedButtonDismissesTheSheet() throws {
    let log = DismissLog()
    let h = try harness("Return") { DismissPresenterFixture(log: log, presentation: .sheet) }
    defer { h.shutdown() }
    _ = try h.clickText("Present")
    _ = try h.focusText("Close content")
    _ = log.take()

    #expect(h.runLoop.handle(.input(.key(KeyPress(.return)))) == nil)
    let frame = try h.render()

    #expect(log.take() == ["call content", "shown=false", "returned", "onDismiss"])
    #expect(!frame.contains("Close content"))
  }

  // A view can keep its action. After the sheet has gone, a call writes the
  // binding again and shows nothing. While the sheet is presented again, the
  // kept action dismisses it: the action names the presentation, not one
  // activation of it.
  @Test func aKeptActionWritesTheBindingOfItsPresentation() throws {
    let log = DismissLog()
    let h = try harness("Kept") { DismissPresenterFixture(log: log, presentation: .sheet) }
    defer { h.shutdown() }
    _ = try h.clickText("Present")
    let kept = try #require(log.actions["content"])
    _ = try h.clickText("Close content")
    _ = log.take()

    kept()
    _ = try h.render()
    #expect(log.take() == ["shown=false"])

    _ = try h.clickText("Present")
    #expect(h.frame.contains("Close content"))
    _ = log.take()
    kept()
    let frame = try h.render()
    #expect(log.take() == ["shown=false", "onDismiss"])
    #expect(!frame.contains("Close content"))
  }

  // The usual shape of a save button: the handler starts a task, and the task
  // dismisses after it has waited.
  @Test func aTaskThatAHandlerStartsCanDismiss() async throws {
    let log = DismissLog()
    let (saved, save) = AsyncStream.makeStream(of: Void.self)
    let h = try harness("Task") { DismissAfterSavingFixture(log: log, saved: saved) }
    defer { h.shutdown() }
    _ = try h.clickText("Present")
    _ = log.take()

    _ = try h.clickText("Save")
    #expect(log.take() == ["saving"])
    #expect(h.frame.contains("Save"))

    save.yield()
    await log.task?.value
    let frame = try h.render()
    #expect(log.take() == ["shown=false"])
    #expect(!frame.contains("Save"))
  }

  @Test func itemSheetContentClearsTheItem() throws {
    let log = DismissLog()
    let h = try harness("Item") { DismissItemFixture(log: log) }
    defer { h.shutdown() }
    _ = try h.clickText("Present")
    _ = log.take()

    _ = try h.clickText("Close item1")
    #expect(log.take() == ["call item1", "item=nil", "returned", "onDismiss"])

    // The action of item 1 writes `nil` while item 2 shows, so item 2 goes.
    _ = try h.clickText("Present")
    let first = try #require(log.actions["item1"])
    _ = try h.clickText("Replace item1")
    #expect(h.frame.contains("Close item2"))
    _ = log.take()
    first()
    let frame = try h.render()
    #expect(log.take() == ["item=nil", "onDismiss"])
    #expect(!frame.contains("Close item2"))
  }

  @Test func nestedSheetsDismissOneAtATimeFromTheInnerContent() throws {
    let log = DismissLog()
    let h = try harness("NestedInner") { DismissNestedFixture(log: log) }
    defer { h.shutdown() }
    _ = try h.clickText("Present outer")
    _ = try h.clickText("Present inner")
    #expect(log.isPresented["outer"] == true)
    #expect(log.isPresented["inner"] == true)
    _ = log.take()

    var frame = try h.clickText("Close inner")
    #expect(log.take() == ["call inner", "inner sheet=false", "returned", "inner onDismiss"])
    #expect(frame.contains("Close outer"))

    frame = try h.clickText("Close outer")
    #expect(log.take() == ["call outer", "outer sheet=false", "returned", "outer onDismiss"])
    #expect(!frame.contains("Close outer"))
  }

  // The outer content's action takes the inner sheet with it. The binding of
  // the inner sheet is not written, because its presenter goes.
  @Test func theOuterActionDismissesBothSheets() throws {
    let log = DismissLog()
    let h = try harness("NestedOuter") { DismissNestedFixture(log: log) }
    defer { h.shutdown() }
    _ = try h.clickText("Present outer")
    _ = try h.clickText("Present inner")
    _ = log.take()

    try log.callAction(of: "outer")
    let frame = try h.render()

    let events = log.take()
    #expect(events.first == "outer sheet=false")
    #expect(events.dropFirst().sorted() == ["inner onDismiss", "outer onDismiss"])
    #expect(!frame.contains("Close inner"))
    #expect(!frame.contains("Close outer"))
  }

  // SwiftUI differs in one way: the root view of one of its windows reads
  // `isPresented == true`, and its action closes the window. A scene here is
  // not a presentation; `requestTermination` ends a session.
  @Test func nothingPresentedMeansNothingToDismiss() throws {
    let log = DismissLog()
    let h = try harness("Nothing") { DismissReader(name: "root", log: log) }
    defer { h.shutdown() }
    #expect(log.isPresented["root"] == false)

    let before = h.frame
    let frame = try h.clickText("Close root")
    #expect(log.take() == ["call root", "returned"])
    #expect(frame.contains("Close root"))
    #expect(before.contains("Close root"))
  }

  @Test func toastContentDismissesItsToastOnly() throws {
    let log = DismissLog()
    let h = try harness("Toast") { DismissToastFixture(log: log) }
    defer { h.shutdown() }
    _ = try h.clickText("Present")
    #expect(log.isPresented["first"] == true)
    #expect(log.isPresented["second"] == true)
    _ = log.take()

    // A toast takes no pointer or key input, so its content calls the action
    // from a task or a callback. The test calls it directly.
    try log.callAction(of: "first")
    let frame = try h.render()
    #expect(log.take() == ["first=false"])
    #expect(!frame.contains("Close first"))
    #expect(frame.contains("Close second"))
  }

  // MARK: The presenter's own action

  // A presenter's property names the presentation around the presenter, also
  // when the presenter's closure runs inside the sheet that it presents.
  @Test func aPresentersActionInItsSheetDoesNotDismissThatSheet() throws {
    let log = DismissLog()
    let h = try harness("Presenter") { DismissInlineFixture(log: log) }
    defer { h.shutdown() }
    _ = try h.clickText("Present")
    #expect(log.isPresented["inline"] == false)
    _ = log.take()

    let frame = try h.clickText("Inline")
    #expect(log.take() == ["inline isPresented=false", "returned"])
    #expect(frame.contains("Inline"))
  }

  // The usual "Really close?" prompt: the presenter is in a sheet, and the
  // action of its prompt calls the presenter's `dismiss`. The sheet goes, and
  // the prompt goes with it.
  @Test(arguments: DismissPrompt.allCases)
  func aPromptActionDismissesTheSheetAroundThePresenter(prompt: DismissPrompt) throws {
    let log = DismissLog()
    let h = try harness("Prompt-\(prompt)") {
      DismissPromptFixture(log: log, prompt: prompt, isInSheet: true)
    }
    defer { h.shutdown() }
    _ = try h.clickText("Present")
    _ = try h.clickText("Ask")
    #expect(log.isPresented["prompt action"] == true)
    _ = log.take()

    let frame = try h.clickText("Discard")
    let events = log.take()
    #expect(events.prefix(2) == ["sheet=false", "returned"])
    #expect(!frame.contains("Discard"))
    #expect(!frame.contains("Ask"))
    #expect(frame.contains("Present"))
  }

  // A view among the prompt's actions reads the same action as the presenter.
  @Test(arguments: DismissPrompt.allCases)
  func aViewInAPromptReadsTheActionAroundThePresenter(prompt: DismissPrompt) throws {
    let log = DismissLog()
    let h = try harness("PromptView-\(prompt)") {
      DismissPromptFixture(log: log, prompt: prompt, isInSheet: true)
    }
    defer { h.shutdown() }
    _ = try h.clickText("Present")
    _ = try h.clickText("Ask")
    _ = log.take()

    try log.callAction(of: "prompt action")
    let frame = try h.render()
    #expect(log.take().first == "sheet=false")
    #expect(!frame.contains("Discard"))
    #expect(!frame.contains("Ask"))
  }

  // With no presentation around the presenter, the prompt's actions have
  // nothing to dismiss. The prompt still closes after its button's action.
  @Test(arguments: DismissPrompt.allCases)
  func aPromptAloneIsNotWhatItsActionsDismiss(prompt: DismissPrompt) throws {
    let log = DismissLog()
    let h = try harness("PromptAlone-\(prompt)") {
      DismissPromptFixture(log: log, prompt: prompt, isInSheet: false)
    }
    defer { h.shutdown() }
    _ = try h.clickText("Ask")
    #expect(log.isPresented["prompt action"] == false)
    _ = log.take()

    try log.callAction(of: "prompt action")
    var frame = try h.render()
    #expect(log.take() == [])
    #expect(frame.contains("Discard"))

    frame = try h.clickText("Discard")
    #expect(log.take() == ["returned", "prompt=false"])
    #expect(!frame.contains("Discard"))
  }

  @Test func aMenuItemDismissesTheSheetAroundTheMenu() throws {
    let log = DismissLog()
    let h = try harness("Menu") { DismissMenuFixture(log: log) }
    defer { h.shutdown() }
    _ = try h.clickText("Present")
    _ = try h.clickText("Options")
    #expect(log.isPresented["item"] == true)
    _ = log.take()

    let frame = try h.clickText("Close item")
    #expect(log.take() == ["call item", "sheet=false", "returned"])
    #expect(!frame.contains("Options"))
  }

  // MARK: Navigation

  @Test func aDestinationPopsThePath() throws {
    let log = DismissLog()
    let h = try harness("Path") { DismissNavigationFixture(log: log, isInSheet: false) }
    defer { h.shutdown() }
    #expect(log.isPresented["root"] == false)
    _ = try h.clickText("Close root")
    #expect(log.take() == ["call root", "returned"])

    _ = try h.clickText("Push one")
    #expect(log.isPresented["pushed1"] == true)
    _ = log.take()
    var frame = try h.clickText("Close pushed1")
    #expect(log.take() == ["call pushed1", "path=[]", "returned"])
    #expect(frame.contains("Close root"))

    // The action removes the last value, whichever destination read it.
    _ = try h.clickText("Push two")
    #expect(h.frame.contains("Close pushed2"))
    _ = log.take()
    try log.callAction(of: "pushed1")
    frame = try h.render()
    #expect(log.take() == ["path=[1]"])
    #expect(frame.contains("Close pushed1"))
  }

  @Test func aDestinationResetsTheBindingThatPresentsIt() throws {
    let log = DismissLog()
    let h = try harness("Flag") { DismissNavigationFixture(log: log, isInSheet: false) }
    defer { h.shutdown() }
    _ = try h.clickText("Show flag")
    #expect(log.isPresented["flagged"] == true)
    _ = log.take()
    var frame = try h.clickText("Close flagged")
    #expect(log.take() == ["call flagged", "flag=false", "returned"])
    #expect(frame.contains("Close root"))

    _ = try h.clickText("Show item")
    #expect(log.isPresented["item1"] == true)
    _ = log.take()
    frame = try h.clickText("Close item1")
    #expect(log.take() == ["call item1", "item=nil", "returned"])
    #expect(frame.contains("Close root"))
  }

  // In a sheet, a destination pops and the root dismisses the sheet. SwiftUI
  // on macOS differs for one root: a reader inside `navigationDestination(for:)`
  // reads `isPresented == false` there, and its action does nothing.
  @Test func inASheetADestinationPopsAndTheRootDismisses() throws {
    let log = DismissLog()
    let h = try harness("NavigationSheet") { DismissNavigationFixture(log: log, isInSheet: true) }
    defer { h.shutdown() }
    _ = try h.clickText("Present")
    #expect(log.isPresented["root"] == true)
    _ = try h.clickText("Push one")
    _ = log.take()

    var frame = try h.clickText("Close pushed1")
    #expect(log.take() == ["call pushed1", "path=[]", "returned"])
    #expect(frame.contains("Close root"))

    frame = try h.clickText("Close root")
    #expect(log.take() == ["call root", "sheet=false", "returned"])
    #expect(!frame.contains("Close root"))
  }

  // MARK: Reuse

  // An action is equal for reuse while it names the same presentation, so a
  // frame that resolves the presentation again can keep its content.
  @Test func actionsAreEqualForReusePerPresentation() {
    let first = DismissAction(presentation: "a") {}
    #expect(first.isEqualForReuse(to: DismissAction(presentation: "a") {}))
    #expect(!first.isEqualForReuse(to: DismissAction(presentation: "b") {}))
    #expect(!first.isEqualForReuse(to: EnvironmentValues().dismiss))
    #expect(EnvironmentValues().dismiss.isEqualForReuse(to: EnvironmentValues().dismiss))
    #expect(!first.isEqualForReuse(to: 0))
    #expect(!EnvironmentValues().dismiss.isEqualForReuse(to: 0))
  }

  // The presenter changes the binding of a sheet that is open. The content's
  // action then writes the new binding.
  @Test func theActionFollowsTheBindingOfAnOpenSheet() throws {
    let log = DismissLog()
    let h = try harness("Retarget") { DismissRetargetFixture(log: log) }
    defer { h.shutdown() }
    _ = try h.clickText("Present")
    _ = try h.clickText("Retarget")
    #expect(h.frame.contains("Close content"))
    _ = log.take()

    _ = try h.clickText("Close content")
    #expect(log.take() == ["call content", "second=false", "returned"])
  }
}

// MARK: - Log

/// What the views read and what their bindings received, in order.
@MainActor
private final class DismissLog {
  var events: [String] = []
  /// The newest action that each named view read.
  var actions: [String: DismissAction] = [:]
  /// The newest `isPresented` that each named view read.
  var isPresented: [String: Bool] = [:]
  var task: Task<Void, Never>?

  func note(_ event: String) { events.append(event) }

  /// Records what the view `name` read in its body.
  func read(_ name: String, _ dismiss: DismissAction, _ isPresented: Bool) {
    actions[name] = dismiss
    self.isPresented[name] = isPresented
  }

  func take() -> [String] {
    defer { events.removeAll() }
    return events
  }

  /// Calls the action that `name` read, outside every handler.
  func callAction(of name: String) throws {
    let action = try #require(actions[name])
    action()
  }

  /// A binding that logs each write under `name` before it stores it.
  func logged<Value: Sendable>(_ name: String, _ binding: Binding<Value>) -> Binding<Value> {
    Binding(
      get: { binding.wrappedValue },
      set: { value in
        self.note("\(name)=\(value)")
        binding.wrappedValue = value
      })
  }
}

private struct DismissItem: Identifiable, Sendable, CustomStringConvertible {
  let id: Int
  var description: String { "item\(id)" }
}

extension DismissItem? {
  fileprivate var name: String { map(\.description) ?? "nil" }
}

// MARK: - Fixtures

/// Reads the two values under `name`. Its button calls the action between two
/// marks, so the log shows what the call did before it returned.
private struct DismissReader: View {
  let name: String
  let log: DismissLog
  @Environment(\.dismiss) private var dismiss
  @Environment(\.isPresented) private var isPresented

  var body: some View {
    let _ = log.read(name, dismiss, isPresented)
    Button("Close \(name)") {
      log.note("call \(name)")
      dismiss()
      log.note("returned")
    }
  }
}

enum DismissPresentation: String, CaseIterable, Sendable {
  case sheet, fullScreenCover, popover
}

private struct DismissPresenterFixture: View {
  let log: DismissLog
  let presentation: DismissPresentation
  @State private var isShown = false
  @Environment(\.dismiss) private var dismiss
  @Environment(\.isPresented) private var isPresented

  var body: some View {
    let _ = log.read("presenter", dismiss, isPresented)
    let shown = log.logged("shown", $isShown)
    let button = Button("Present") { shown.wrappedValue = true }
    let onDismiss: @MainActor @Sendable () -> Void = { log.note("onDismiss") }
    switch presentation {
    case .sheet:
      button.sheet(isPresented: shown, onDismiss: onDismiss) {
        DismissReader(name: "content", log: log)
      }
    case .fullScreenCover:
      button.fullScreenCover(isPresented: shown, onDismiss: onDismiss) {
        DismissReader(name: "content", log: log)
      }
    case .popover:
      button.popover(isPresented: shown, onDismiss: onDismiss) {
        DismissReader(name: "content", log: log)
      }
    }
  }
}

private struct DismissAfterSavingFixture: View {
  let log: DismissLog
  let saved: AsyncStream<Void>
  @State private var isShown = false

  private struct Editor: View {
    let log: DismissLog
    let saved: AsyncStream<Void>
    @Environment(\.dismiss) private var dismiss

    var body: some View {
      Button("Save") {
        log.note("saving")
        log.task = Task {
          for await _ in saved { break }
          dismiss()
        }
      }
    }
  }

  var body: some View {
    Button("Present") { isShown = true }
      .sheet(isPresented: log.logged("shown", $isShown)) { Editor(log: log, saved: saved) }
  }
}

private struct DismissItemFixture: View {
  let log: DismissLog
  @State private var item: DismissItem?

  var body: some View {
    Button("Present") { item = DismissItem(id: 1) }
      .sheet(
        item: Binding(
          get: { item },
          set: { value in
            log.note("item=\(value.name)")
            item = value
          }),
        onDismiss: { log.note("onDismiss") }
      ) { shown in
        VStack {
          DismissReader(name: shown.description, log: log)
          Button("Replace \(shown.description)") { item = DismissItem(id: shown.id + 1) }
        }
      }
  }
}

private struct DismissNestedFixture: View {
  let log: DismissLog
  @State private var isOuterShown = false

  private struct Outer: View {
    let log: DismissLog
    @State private var isInnerShown = false

    var body: some View {
      VStack {
        DismissReader(name: "outer", log: log)
        Button("Present inner") { isInnerShown = true }
      }
      .sheet(
        isPresented: log.logged("inner sheet", $isInnerShown),
        onDismiss: { log.note("inner onDismiss") }
      ) {
        DismissReader(name: "inner", log: log)
      }
    }
  }

  var body: some View {
    Button("Present outer") { isOuterShown = true }
      .sheet(
        isPresented: log.logged("outer sheet", $isOuterShown),
        onDismiss: { log.note("outer onDismiss") }
      ) {
        Outer(log: log)
      }
  }
}

private struct DismissToastFixture: View {
  let log: DismissLog
  @State private var isFirstShown = false
  @State private var isSecondShown = false

  var body: some View {
    Button("Present") {
      isFirstShown = true
      isSecondShown = true
    }
    .toast(isPresented: log.logged("first", $isFirstShown), duration: nil) {
      DismissReader(name: "first", log: log)
    }
    .toast(isPresented: log.logged("second", $isSecondShown), duration: nil) {
      DismissReader(name: "second", log: log)
    }
  }
}

/// The presenter's own properties, used in the closure of its sheet.
private struct DismissInlineFixture: View {
  let log: DismissLog
  @State private var isShown = false
  @Environment(\.dismiss) private var dismiss
  @Environment(\.isPresented) private var isPresented

  var body: some View {
    Button("Present") { isShown = true }
      .sheet(isPresented: log.logged("sheet", $isShown)) {
        let _ = log.read("inline", dismiss, isPresented)
        Button("Inline") {
          log.note("inline isPresented=\(isPresented)")
          dismiss()
          log.note("returned")
        }
      }
  }
}

enum DismissPrompt: String, CaseIterable, Sendable {
  case alert, confirmationDialog
}

/// A view that asks before it closes. Alone, or as the content of a sheet.
private struct DismissPromptFixture: View {
  let log: DismissLog
  let prompt: DismissPrompt
  let isInSheet: Bool
  @State private var isSheetShown = false

  private struct Editor: View {
    let log: DismissLog
    let prompt: DismissPrompt
    @State private var isPromptShown = false
    @Environment(\.dismiss) private var dismiss

    /// The button calls the editor's action. The other view reads its own.
    @ViewBuilder private var actions: some View {
      Button("Discard") {
        dismiss()
        log.note("returned")
      }
      DismissReader(name: "prompt action", log: log)
    }

    var body: some View {
      let shown = log.logged("prompt", $isPromptShown)
      let button = Button("Ask") { isPromptShown = true }
      switch prompt {
      case .alert:
        button.alert("Really close?", isPresented: shown) {
          actions
        } message: {
          Text("The changes are not saved.")
        }
      case .confirmationDialog:
        button.confirmationDialog("Really close?", isPresented: shown) {
          actions
        } message: {
          Text("The changes are not saved.")
        }
      }
    }
  }

  var body: some View {
    if isInSheet {
      Button("Present") { isSheetShown = true }
        .sheet(isPresented: log.logged("sheet", $isSheetShown)) {
          Editor(log: log, prompt: prompt)
        }
    } else {
      Editor(log: log, prompt: prompt)
    }
  }
}

private struct DismissMenuFixture: View {
  let log: DismissLog
  @State private var isShown = false

  var body: some View {
    Button("Present") { isShown = true }
      .sheet(isPresented: log.logged("sheet", $isShown)) {
        Menu("Options") { DismissReader(name: "item", log: log) }
      }
  }
}

/// A stack with a path, a Boolean destination and an item destination. Alone,
/// or as the content of a sheet.
private struct DismissNavigationFixture: View {
  let log: DismissLog
  let isInSheet: Bool
  @State private var isSheetShown = false
  @State private var path: [Int] = []
  @State private var isFlagShown = false
  @State private var item: DismissItem?

  private var stack: some View {
    NavigationStack(path: log.logged("path", $path)) {
      VStack {
        DismissReader(name: "root", log: log)
        Button("Push one") { path = [1] }
        Button("Push two") { path = [1, 2] }
        Button("Show flag") { isFlagShown = true }
        Button("Show item") { item = DismissItem(id: 1) }
      }
      .navigationDestination(for: Int.self) { value in
        DismissReader(name: "pushed\(value)", log: log)
      }
      .navigationDestination(isPresented: log.logged("flag", $isFlagShown)) {
        DismissReader(name: "flagged", log: log)
      }
      .navigationDestination(
        item: Binding(
          get: { item },
          set: { value in
            log.note("item=\(value.name)")
            item = value
          })
      ) { shown in
        DismissReader(name: shown.description, log: log)
      }
    }
  }

  var body: some View {
    if isInSheet {
      Button("Present") { isSheetShown = true }
        .sheet(isPresented: log.logged("sheet", $isSheetShown)) { stack }
    } else {
      stack
    }
  }
}

private struct DismissRetargetFixture: View {
  let log: DismissLog
  @State private var usesSecond = false
  @State private var isFirstShown = false
  @State private var isSecondShown = false

  var body: some View {
    Button("Present") {
      isFirstShown = true
      isSecondShown = true
    }
    .sheet(
      isPresented: usesSecond
        ? log.logged("second", $isSecondShown) : log.logged("first", $isFirstShown)
    ) {
      VStack {
        DismissReader(name: "content", log: log)
        Button("Retarget") { usesSecond = true }
      }
    }
  }
}
