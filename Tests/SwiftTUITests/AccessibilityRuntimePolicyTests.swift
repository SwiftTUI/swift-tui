import Testing

@testable import SwiftTUICore
@_spi(Runners) @testable import SwiftTUIRuntime
@testable import SwiftTUIViews

@MainActor
@Suite
struct AccessibilityRuntimePolicyTests {
  @Test("focused node uses cursorAnchor when present")
  func focusedNodeUsesCursorAnchor() {
    let focusedID = testIdentity("Focused")
    let snapshot = SemanticSnapshot(
      accessibilityNodes: [
        AccessibilityNode(
          identity: focusedID,
          rect: rect(x: 2, y: 3, width: 8, height: 1),
          role: .button,
          cursorAnchor: CellPoint(x: 6, y: 3)
        )
      ]
    )

    let point = AccessibilityRuntimePolicy().focusedCursorPoint(
      in: snapshot,
      focusedIdentity: focusedID
    )

    #expect(point == CellPoint(x: 6, y: 3))
  }

  @Test("runtime focus identity is the action identity when present (STUI-1211)")
  func runtimeFocusIdentityPrefersActionIdentity() {
    let rowID = testIdentity("Row")
    let selectionID = testIdentity("SelectRow")
    var selectionButton = AccessibilityNode(
      identity: selectionID,
      rect: rect(x: 1, y: 1, width: 10, height: 1),
      role: .button
    )
    selectionButton.actionIdentity = rowID
    let plainNode = AccessibilityNode(
      identity: rowID,
      rect: rect(x: 1, y: 1, width: 10, height: 1),
      role: .tableRow
    )

    #expect(selectionButton.runtimeFocusIdentity == rowID)
    #expect(plainNode.runtimeFocusIdentity == rowID)
    #expect(
      AccessibilityNode(
        identity: selectionID, rect: rect(x: 0, y: 0, width: 1, height: 1), role: .button
      )
      .runtimeFocusIdentity == selectionID)
  }

  @Test("focused node without cursorAnchor falls back to rect origin")
  func focusedNodeWithoutCursorAnchorFallsBackToOrigin() {
    let focusedID = testIdentity("Focused")
    let snapshot = SemanticSnapshot(
      accessibilityNodes: [
        AccessibilityNode(
          identity: focusedID,
          rect: rect(x: 4, y: 5, width: 8, height: 1),
          role: .button
        )
      ]
    )

    let point = AccessibilityRuntimePolicy().focusedCursorPoint(
      in: snapshot,
      focusedIdentity: focusedID
    )

    #expect(point == CellPoint(x: 4, y: 5))
  }

  @Test("missing focused accessibility node yields no cursor point")
  func missingFocusedAccessibilityNodeYieldsNil() {
    let focusedID = testIdentity("Hidden")
    let snapshot = SemanticSnapshot(
      accessibilityNodes: [
        AccessibilityNode(
          identity: testIdentity("Visible"),
          rect: rect(x: 0, y: 0, width: 8, height: 1),
          role: .button
        )
      ]
    )

    let point = AccessibilityRuntimePolicy().focusedCursorPoint(
      in: snapshot,
      focusedIdentity: focusedID
    )

    #expect(point == nil)
  }

  @Test("unfocused frame yields no cursor point")
  func unfocusedFrameYieldsNil() {
    let snapshot = SemanticSnapshot(
      accessibilityNodes: [
        AccessibilityNode(
          identity: testIdentity("Visible"),
          rect: rect(x: 0, y: 0, width: 8, height: 1),
          role: .button
        )
      ]
    )

    let point = AccessibilityRuntimePolicy().focusedCursorPoint(
      in: snapshot,
      focusedIdentity: nil
    )

    #expect(point == nil)
  }

  @Test("run loop leaves terminal cursor untouched by default after presenting focused control")
  func runLoopLeavesCursorUntouchedByDefault() throws {
    let terminalSize = CellSize(width: 24, height: 6)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("CursorFocusRoot")
    let buttonID = testIdentity("CursorFocusButton")
    let focusTracker = FocusTracker(invalidationIdentities: [rootIdentity])
    let runLoop = cursorFocusRunLoop(
      rootIdentity: rootIdentity,
      terminal: terminal,
      terminalSize: terminalSize,
      focusTracker: focusTracker
    ) {
      Button("Run") {}
        .id(buttonID)
    }

    focusTracker.invalidator = runLoop.scheduler
    runLoop.scheduler.requestInvalidation(of: [rootIdentity])
    var acquiredFrames = 0
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)

    #expect(focusTracker.currentFocusIdentity == buttonID)
    #expect(terminal.movedCursorPoints.isEmpty)
    #expect(!terminal.writes.contains("\u{001B}[?25h"))
    #expect(!terminal.writes.contains("\u{001B}[?25l"))
  }

  @Test(
    "run loop leaves terminal cursor untouched by default for focus without a text caret",
    arguments: [false, true])
  func runLoopLeavesCursorUntouchedForCaretlessFocusByDefault(
    authoredCursorAnchor: Bool
  ) throws {
    let terminalSize = CellSize(width: 24, height: 6)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("CaretlessCursorRoot")
    let focusedID = testIdentity("CaretlessCursorFocus")
    let focusTracker = FocusTracker(invalidationIdentities: [rootIdentity])
    let runLoop = cursorFocusRunLoop(
      rootIdentity: rootIdentity,
      terminal: terminal,
      terminalSize: terminalSize,
      focusTracker: focusTracker
    ) {
      // An editing control without a caret, or an authored cursor anchor,
      // which the terminal uses only when cursor-following is enabled.
      if authoredCursorAnchor {
        Button("Run") {}
          .accessibilityCursorAnchor(CellPoint(x: 1, y: 0))
          .id(focusedID)
      } else {
        Slider("Volume", value: .constant(5), in: 0...10)
          .id(focusedID)
      }
    }

    focusTracker.invalidator = runLoop.scheduler
    runLoop.scheduler.requestInvalidation(of: [rootIdentity])
    var acquiredFrames = 0
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)
    runLoop.scheduler.requestInvalidation(of: [rootIdentity])
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)

    // Without a text caret there is no cursor to show, on the focusing
    // frame or after it.
    #expect(focusTracker.currentFocusIdentity == focusedID)
    #expect(runLoop.currentFocusPresentation.prefersTextInput == !authoredCursorAnchor)
    #expect(terminal.movedCursorPoints.isEmpty)
    #expect(!terminal.writes.contains("\u{001B}[?25h"))
    #expect(!terminal.writes.contains("\u{001B}[?25l"))
  }

  @Test("run loop shows terminal cursor at a SecureField caret by default")
  func runLoopShowsCursorAtSecureFieldCaretByDefault() throws {
    let terminalSize = CellSize(width: 32, height: 6)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("DefaultSecureFieldCursorRoot")
    let secureFieldID = testIdentity("DefaultSecureFieldCursor")
    let focusTracker = FocusTracker(invalidationIdentities: [rootIdentity])
    let runLoop = cursorFocusRunLoop(
      rootIdentity: rootIdentity,
      terminal: terminal,
      terminalSize: terminalSize,
      focusTracker: focusTracker
    ) {
      SecureField("Password", text: .constant("secret"))
        .id(secureFieldID)
        .frame(width: 16)
    }

    focusTracker.invalidator = runLoop.scheduler
    runLoop.scheduler.requestInvalidation(of: [rootIdentity])
    var acquiredFrames = 0
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)

    // The secure field withholds `textInput` but still owns a text caret.
    let node = try #require(
      runLoop.routingSemanticSnapshot.accessibilityNodes.first { $0.identity == secureFieldID }
    )
    #expect(focusTracker.currentFocusIdentity == secureFieldID)
    #expect(node.textInput == nil)
    #expect(terminal.movedCursorPoints.last == node.cursorAnchor)
    #expect(terminal.writes.last == "\u{001B}[?25h")
  }

  @Test(
    "run loop hides the text caret cursor by default once focus leaves the field",
    arguments: [false, true])
  func runLoopHidesTextCaretCursorWhenFocusLeavesField(toValueControl: Bool) throws {
    let terminalSize = CellSize(width: 32, height: 6)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("CaretHandOffRoot")
    let fieldID = testIdentity("CaretHandOffField")
    let otherID = testIdentity("CaretHandOffOther")
    let focusTracker = FocusTracker(invalidationIdentities: [rootIdentity])
    let runLoop = cursorFocusRunLoop(
      rootIdentity: rootIdentity,
      terminal: terminal,
      terminalSize: terminalSize,
      focusTracker: focusTracker
    ) {
      VStack {
        TextField("Name", text: .constant("abc"))
          .id(fieldID)
          .frame(width: 14)
        if toValueControl {
          Slider("Volume", value: .constant(5), in: 0...10)
            .id(otherID)
        } else {
          Button("Run") {}
            .id(otherID)
        }
      }
    }

    focusTracker.invalidator = runLoop.scheduler
    runLoop.scheduler.requestInvalidation(of: [rootIdentity])
    var acquiredFrames = 0
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)
    #expect(focusTracker.currentFocusIdentity == fieldID)
    #expect(terminal.writes.last == "\u{001B}[?25h")

    // The caret this policy showed must not linger once focus moves to a
    // control without one.
    _ = focusTracker.setFocus(to: otherID)
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)
    #expect(focusTracker.currentFocusIdentity == otherID)
    #expect(terminal.writes.last == "\u{001B}[?25l")

    // With the caret hidden, later frames leave the cursor untouched.
    let writesAfterHide = terminal.writes.count
    let cursorMovesAfterHide = terminal.movedCursorPoints.count
    runLoop.scheduler.requestInvalidation(of: [rootIdentity])
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)
    #expect(terminal.writes.count == writesAfterHide)
    #expect(terminal.movedCursorPoints.count == cursorMovesAfterHide)
  }

  @Test("run loop moves and shows terminal cursor when cursor focus-following is enabled")
  func runLoopMovesCursorWhenFocusFollowingEnabled() throws {
    let terminalSize = CellSize(width: 24, height: 6)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("EnabledCursorFocusRoot")
    let buttonID = testIdentity("EnabledCursorFocusButton")
    let focusTracker = FocusTracker(invalidationIdentities: [rootIdentity])
    let runLoop = cursorFocusRunLoop(
      rootIdentity: rootIdentity,
      terminal: terminal,
      terminalSize: terminalSize,
      focusTracker: focusTracker,
      runtimeConfiguration: .init(cursorFollowsFocus: true)
    ) {
      Button("Run") {}
        .id(buttonID)
    }

    focusTracker.invalidator = runLoop.scheduler
    runLoop.scheduler.requestInvalidation(of: [rootIdentity])
    var acquiredFrames = 0
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)

    let expected = try #require(
      AccessibilityRuntimePolicy().focusedCursorPoint(
        in: runLoop.routingSemanticSnapshot,
        focusedIdentity: focusTracker.currentFocusIdentity
      )
    )

    #expect(focusTracker.currentFocusIdentity == buttonID)
    #expect(terminal.movedCursorPoints.last == expected)
    #expect(terminal.writes.contains("\u{001B}[?25h"))
  }

  @Test("run loop skips cursor focus-following outside TUI output")
  func runLoopSkipsCursorFocusFollowingOutsideTUIOutput() throws {
    let terminalSize = CellSize(width: 24, height: 6)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("JSONCursorFocusRoot")
    let buttonID = testIdentity("JSONCursorFocusButton")
    let focusTracker = FocusTracker(invalidationIdentities: [rootIdentity])
    let runLoop = cursorFocusRunLoop(
      rootIdentity: rootIdentity,
      terminal: terminal,
      terminalSize: terminalSize,
      focusTracker: focusTracker,
      runtimeConfiguration: .init(output: .json, cursorFollowsFocus: true)
    ) {
      Button("Run") {}
        .id(buttonID)
    }

    focusTracker.invalidator = runLoop.scheduler
    runLoop.scheduler.requestInvalidation(of: [rootIdentity])
    var acquiredFrames = 0
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)

    #expect(focusTracker.currentFocusIdentity == buttonID)
    #expect(terminal.movedCursorPoints.isEmpty)
    #expect(!terminal.writes.contains("\u{001B}[?25h"))
    #expect(!terminal.writes.contains("\u{001B}[?25l"))
  }

  @Test("run loop hides cursor when focused control is accessibility hidden")
  func runLoopHidesCursorForHiddenFocusedControl() throws {
    let terminalSize = CellSize(width: 24, height: 6)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("HiddenCursorFocusRoot")
    let hiddenID = testIdentity("HiddenCursorFocusButton")
    let focusTracker = FocusTracker(invalidationIdentities: [rootIdentity])
    let runLoop = cursorFocusRunLoop(
      rootIdentity: rootIdentity,
      terminal: terminal,
      terminalSize: terminalSize,
      focusTracker: focusTracker,
      runtimeConfiguration: .init(cursorFollowsFocus: true)
    ) {
      Button("Hidden") {}
        .id(hiddenID)
        .accessibilityHidden()
    }

    focusTracker.invalidator = runLoop.scheduler
    runLoop.scheduler.requestInvalidation(of: [rootIdentity])
    var acquiredFrames = 0
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)

    #expect(focusTracker.currentFocusIdentity == hiddenID)
    #expect(
      AccessibilityRuntimePolicy().focusedCursorPoint(
        in: runLoop.routingSemanticSnapshot,
        focusedIdentity: focusTracker.currentFocusIdentity
      ) == nil
    )
    #expect(terminal.movedCursorPoints.isEmpty)
    #expect(terminal.writes.contains("\u{001B}[?25l"))
  }

  @Test("run loop hides cursor for unfocused frames")
  func runLoopHidesCursorForUnfocusedFrame() throws {
    let terminalSize = CellSize(width: 24, height: 6)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("UnfocusedCursorRoot")
    let focusTracker = FocusTracker(invalidationIdentities: [rootIdentity])
    let runLoop = cursorFocusRunLoop(
      rootIdentity: rootIdentity,
      terminal: terminal,
      terminalSize: terminalSize,
      focusTracker: focusTracker,
      runtimeConfiguration: .init(cursorFollowsFocus: true)
    ) {
      Text("Static")
    }

    focusTracker.invalidator = runLoop.scheduler
    runLoop.scheduler.requestInvalidation(of: [rootIdentity])
    var acquiredFrames = 0
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)

    #expect(focusTracker.currentFocusIdentity == nil)
    #expect(terminal.movedCursorPoints.isEmpty)
    #expect(terminal.writes.contains("\u{001B}[?25l"))
  }

  @Test(
    "Duplicate row identities retain their own caret and focus cursor", arguments: [false, true])
  func duplicateRowCursor(cursorFollowsFocus: Bool) throws {
    let size = CellSize(width: 32, height: 8)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { size })
    let root = testIdentity("DuplicateRowCursor")
    let tracker = FocusTracker(invalidationIdentities: [root])
    let loop = cursorFocusRunLoop(
      rootIdentity: root, terminal: terminal,
      terminalSize: size, focusTracker: tracker,
      runtimeConfiguration: .init(cursorFollowsFocus: cursorFollowsFocus)
    ) {
      VStack {
        ForEach(["same", "same"], id: \.self) { _ in
          TextField("Name", text: .constant("abc")).frame(width: 14)
        }
      }
    }
    tracker.invalidator = loop.scheduler
    loop.scheduler.requestInvalidation(of: [root])
    var frames = 0
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    _ = loop.handle(.input(.key(.init(.tab))))
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    let nodes = loop.routingSemanticSnapshot.accessibilityNodes.filter { $0.role == .textField }
    #expect(nodes.count == 2)
    let second = try #require(nodes.last)
    #expect(nodes.first?.identity == second.identity)
    #expect(nodes.first?.actionIdentity != second.actionIdentity)
    #expect(tracker.currentFocusIdentity == second.actionIdentity)
    let anchor = try #require(second.cursorAnchor)
    #expect(terminal.movedCursorPoints.last == anchor)
    #expect(
      AccessibilityRuntimePolicy().focusedCursorPoint(
        in: loop.routingSemanticSnapshot, focusedIdentity: tracker.currentFocusIdentity) == anchor)
    #expect(
      HostWireFrameModel.WireAccessibilityNode(
        second,
        focusedIdentity: tracker.currentFocusIdentity
      ).isFocused)
  }

  @Test(
    "Extreme anchors inside scrolling content cannot overflow cursor emission",
    arguments: [Int.min, Int.max], [0, 3])
  func extremeScrollingAnchor(offset: Int, padding: Int) throws {
    let size = CellSize(width: 32, height: 8)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { size })
    let root = testIdentity("ExtremeScrollingCursor")
    let tracker = FocusTracker(invalidationIdentities: [root])
    let loop = cursorFocusRunLoop(
      rootIdentity: root, terminal: terminal,
      terminalSize: size, focusTracker: tracker,
      runtimeConfiguration: .init(cursorFollowsFocus: true)
    ) {
      ScrollView {
        Button("Bounded") {}.accessibilityCursorAnchor(.init(x: offset, y: offset))
          .padding(padding)
      }.frame(width: 20, height: 5)
    }
    tracker.invalidator = loop.scheduler
    loop.scheduler.requestInvalidation(of: [root])
    var frames = 0
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    let initialNode = try #require(
      loop.routingSemanticSnapshot.accessibilityNodes.first { $0.role == .button })
    let target = try #require(initialNode.actionTarget)
    #expect(loop.handleAccessibilityAction(.init(target: target, action: .focus)) == .accepted)
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    let node = try #require(
      loop.routingSemanticSnapshot.accessibilityNodes.first { $0.role == .button })
    #expect(tracker.currentFocusIdentity == node.actionIdentity)
    let anchor = try #require(node.cursorAnchor)
    #expect(anchor.x >= node.rect.origin.x && anchor.x < node.rect.maxX)
    #expect(anchor.y >= node.rect.origin.y && anchor.y < node.rect.maxY)
    #expect(terminal.movedCursorPoints.last == anchor)
    #expect(
      TerminalHostEscapeSequences.cursor(to: .init(x: offset, y: offset))
        == "\u{1B}[\(offset == Int.max ? Int.max : 1);\(offset == Int.max ? Int.max : 1)H")
  }

  @Test("run loop anchors cursor-following to a TextField caret")
  func runLoopAnchorsCursorFollowingToTextFieldCaret() throws {
    let terminalSize = CellSize(width: 32, height: 6)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("TextFieldCursorRoot")
    let textFieldID = testIdentity("TextFieldCursor")
    let focusTracker = FocusTracker(invalidationIdentities: [rootIdentity])
    let runLoop = cursorFocusRunLoop(
      rootIdentity: rootIdentity,
      terminal: terminal,
      terminalSize: terminalSize,
      focusTracker: focusTracker,
      runtimeConfiguration: .init(cursorFollowsFocus: true)
    ) {
      TextField("Name", text: .constant("abc"))
        .id(textFieldID)
        .frame(width: 14)
    }

    focusTracker.invalidator = runLoop.scheduler
    runLoop.scheduler.requestInvalidation(of: [rootIdentity])
    var acquiredFrames = 0
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)

    let node = try #require(
      runLoop.routingSemanticSnapshot.accessibilityNodes.first { $0.identity == textFieldID }
    )
    let cursorAnchor = try #require(node.cursorAnchor)

    #expect(focusTracker.currentFocusIdentity == textFieldID)
    #expect(node.textInput?.selection == 3..<3)
    #expect(node.textInput?.endAnchor == cursorAnchor)
    #expect(cursorAnchor != node.rect.origin)
    #expect(terminal.movedCursorPoints.last == cursorAnchor)
    #expect(!(terminal.latestSurface?.lines.joined(separator: "\n").contains("abc_") ?? false))
  }

  @Test("run loop anchors cursor-following to a SecureField caret without exposing value")
  func runLoopAnchorsCursorFollowingToSecureFieldCaret() throws {
    let terminalSize = CellSize(width: 32, height: 6)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("SecureFieldCursorRoot")
    let secureFieldID = testIdentity("SecureFieldCursor")
    let focusTracker = FocusTracker(invalidationIdentities: [rootIdentity])
    let runLoop = cursorFocusRunLoop(
      rootIdentity: rootIdentity,
      terminal: terminal,
      terminalSize: terminalSize,
      focusTracker: focusTracker,
      runtimeConfiguration: .init(cursorFollowsFocus: true)
    ) {
      SecureField("Password", text: .constant("secret"))
        .id(secureFieldID)
        .frame(width: 16)
    }

    focusTracker.invalidator = runLoop.scheduler
    runLoop.scheduler.requestInvalidation(of: [rootIdentity])
    var acquiredFrames = 0
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)

    let node = try #require(
      runLoop.routingSemanticSnapshot.accessibilityNodes.first { $0.identity == secureFieldID }
    )
    let cursorAnchor = try #require(node.cursorAnchor)
    let surface = terminal.latestSurface?.lines.joined(separator: "\n") ?? ""

    #expect(focusTracker.currentFocusIdentity == secureFieldID)
    #expect(node.textInput == nil)
    #expect(terminal.movedCursorPoints.last == cursorAnchor)
    #expect(!surface.contains("secret"))
    #expect(
      !String(describing: runLoop.routingSemanticSnapshot.accessibilityNodes).contains("secret"))
  }

  @Test("run loop anchors cursor-following to a TextEditor caret")
  func runLoopAnchorsCursorFollowingToTextEditorCaret() throws {
    let terminalSize = CellSize(width: 32, height: 8)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { terminalSize })
    let rootIdentity = testIdentity("TextEditorCursorRoot")
    let textEditorID = testIdentity("TextEditorCursor")
    let focusTracker = FocusTracker(invalidationIdentities: [rootIdentity])
    let runLoop = cursorFocusRunLoop(
      rootIdentity: rootIdentity,
      terminal: terminal,
      terminalSize: terminalSize,
      focusTracker: focusTracker,
      runtimeConfiguration: .init(cursorFollowsFocus: true)
    ) {
      TextEditor(text: .constant("a\nbc"))
        .id(textEditorID)
        .frame(width: 16, height: 5)
    }

    focusTracker.invalidator = runLoop.scheduler
    runLoop.scheduler.requestInvalidation(of: [rootIdentity])
    var acquiredFrames = 0
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)

    let node = try #require(
      runLoop.routingSemanticSnapshot.accessibilityNodes.first { $0.identity == textEditorID }
    )
    let cursorAnchor = try #require(node.cursorAnchor)

    #expect(focusTracker.currentFocusIdentity == textEditorID)
    #expect(node.textInput?.selection == 4..<4)
    #expect(node.textInput?.endAnchor == cursorAnchor)
    #expect(node.textInput?.clusters.count == 4)
    _ = runLoop.handle(.input(.key(.init(.arrowLeft))))
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)
    let moved = try #require(
      runLoop.routingSemanticSnapshot.accessibilityNodes.first { $0.identity == textEditorID })
    #expect(moved.textInput?.selection == 3..<3)
    #expect(moved.cursorAnchor?.x == cursorAnchor.x - 1)
    #expect(cursorAnchor != node.rect.origin)
    #expect(terminal.movedCursorPoints.last == moved.cursorAnchor)
    #expect(!(terminal.latestSurface?.lines.joined(separator: "\n").contains("bc_") ?? false))
  }

  @Test("run loop prefers semantic host-frame surface over raster damage surface")
  func runLoopPrefersSemanticHostFrameSurfaceOverRasterDamageSurface() throws {
    let surface = SemanticHostFrameDispatchSurface()
    let rootIdentity = testIdentity("SemanticHostFrameDispatchRoot")
    let focusTracker = FocusTracker(invalidationIdentities: [rootIdentity])
    let runLoop = semanticHostFrameDispatchRunLoop(
      rootIdentity: rootIdentity,
      surface: surface,
      focusTracker: focusTracker
    )

    focusTracker.invalidator = runLoop.scheduler
    runLoop.scheduler.requestInvalidation(of: [rootIdentity])
    var acquiredFrames = 0
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)

    let frame = try #require(surface.semanticFrames.last)
    #expect(surface.rasterOnlyPresentations == 0)
    #expect(surface.rasterDamagePresentations == 0)
    #expect(frame.sequence == 0)
    #expect(frame.raster.lines.joined(separator: "\n").contains("Run"))
    #expect(
      frame.semantics.focusRegions.map(\.identity).contains(testIdentity("SemanticHostButton")))
    #expect(frame.focusedIdentity == testIdentity("SemanticHostButton"))

    runLoop.scheduler.requestInvalidation(of: [rootIdentity])
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)

    #expect(surface.semanticFrames.count >= 2)
    let hasContiguousSequences = surface.semanticFrames.enumerated().allSatisfy { index, frame in
      frame.sequence == UInt64(index)
    }
    #expect(hasContiguousSequences)
  }

  @Test("run loop accepts semantic host-frame surfaces without terminal obligations")
  func runLoopAcceptsSemanticOnlyHostFrameSurface() throws {
    let surface = SemanticOnlyHostFrameSurface()
    let rootIdentity = testIdentity("SemanticOnlyRoot")
    let valueIdentity = testIdentity("SemanticOnlyValue")
    let sceneStateStore = SceneStateStore(
      initialState: 0,
      invalidationIdentities: [valueIdentity]
    )
    let focusTracker = FocusTracker(invalidationIdentities: [rootIdentity])
    let runLoop = RunLoop<Int, SemanticOnlyStateView>(
      rootIdentity: rootIdentity,
      presentationSurface: surface,
      terminalInputReader: CursorFocusTestInputReader(),
      signalReader: CursorFocusTestSignalReader(),
      scheduler: FrameScheduler(),
      sceneStateStore: sceneStateStore,
      focusTracker: focusTracker,
      runtimeConfiguration: .default,
      proposal: .init(width: surface.surfaceSize.width, height: surface.surfaceSize.height),
      viewBuilder: ScopedMapper { input in
        SemanticOnlyStateView(value: input.state, identity: valueIdentity)
      }
    )
    let erasedSurface: AnyObject = surface

    #expect(!(erasedSurface is any PresentationSurface))
    #expect(!(erasedSurface is any RasterPresentationSurface))
    #expect(!(erasedSurface is any TerminalCommandPresentationSurface))

    sceneStateStore.invalidator = runLoop.scheduler
    focusTracker.invalidator = runLoop.scheduler
    runLoop.scheduler.requestInvalidation(of: [rootIdentity])

    var acquiredFrames = 0
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)

    sceneStateStore.mutate { $0 = 1 }
    try runLoop.renderPendingFramesSync(acquiredFrames: &acquiredFrames)

    #expect(surface.frames.count >= 2)
    let firstFrame = try #require(surface.frames.first)
    let secondFrame = try #require(surface.frames.last)
    #expect(firstFrame.sequence == 0)
    #expect(secondFrame.sequence == UInt64(surface.frames.count - 1))
    #expect(secondFrame.raster.lines.joined(separator: "\n").contains("Value 1"))
    #expect(
      secondFrame.semantics.focusRegions.map(\.identity).contains(valueIdentity)
    )
    #expect(secondFrame.focusedIdentity == valueIdentity)
    #expect(firstFrame.rasterDamage == nil)
  }
}

@MainActor
private func semanticHostFrameDispatchRunLoop(
  rootIdentity: Identity,
  surface: SemanticHostFrameDispatchSurface,
  focusTracker: FocusTracker
) -> RunLoop<Int, SemanticHostFrameButtonView> {
  RunLoop(
    rootIdentity: rootIdentity,
    presentationSurface: surface,
    terminalInputReader: CursorFocusTestInputReader(),
    signalReader: CursorFocusTestSignalReader(),
    scheduler: FrameScheduler(),
    sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [rootIdentity]),
    focusTracker: focusTracker,
    runtimeConfiguration: .default,
    proposal: .init(width: surface.surfaceSize.width, height: surface.surfaceSize.height),
    viewBuilder: ScopedMapper { _ in
      SemanticHostFrameButtonView()
    }
  )
}

private struct SemanticHostFrameButtonView: View {
  var body: some View {
    Button("Run") {}
      .id(testIdentity("SemanticHostButton"))
  }
}

private struct SemanticOnlyStateView: View {
  var value: Int
  var identity: Identity

  var body: some View {
    Button("Value \(value)") {}
      .id(identity)
  }
}

@MainActor
private func cursorFocusRunLoop<Content: View>(
  rootIdentity: Identity,
  terminal: CursorFocusTestTerminalHost,
  terminalSize: CellSize,
  focusTracker: FocusTracker,
  runtimeConfiguration: RuntimeConfiguration = .default,
  @ViewBuilder view: @escaping () -> Content
) -> RunLoop<Int, Content> {
  var environmentValues = EnvironmentValues()
  environmentValues.terminalAppearance = terminal.appearance
  environmentValues.terminalSize = terminalSize

  let runLoop = RunLoop<Int, Content>(
    rootIdentity: rootIdentity,
    presentationSurface: terminal,
    terminalInputReader: CursorFocusTestInputReader(),
    signalReader: CursorFocusTestSignalReader(),
    scheduler: FrameScheduler(),
    sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [rootIdentity]),
    focusTracker: focusTracker,
    environmentValues: environmentValues,
    runtimeConfiguration: runtimeConfiguration,
    proposal: .init(width: terminalSize.width, height: terminalSize.height),
    viewBuilder: ScopedMapper { _ in view() }
  )
  return runLoop
}

private final class CursorFocusTestTerminalHost: PresentationSurface,
  DamageAwarePresentationSurface, TerminalCursorFocusPresentationSurface
{
  var surfaceSize: CellSize { surfaceSizeProvider() }
  let capabilityProfile: TerminalCapabilityProfile
  let appearance: TerminalAppearance
  var graphicsCapabilities: TerminalGraphicsCapabilities { .init() }
  var theme: Theme? { nil }
  private(set) var latestSurface: RasterSurface?
  private(set) var movedCursorPoints: [CellPoint] = []
  private(set) var writes: [String] = []
  private let surfaceSizeProvider: () -> CellSize

  init(
    surfaceSizeProvider: @escaping () -> CellSize,
    capabilityProfile: TerminalCapabilityProfile = .previewUnicode,
    appearance: TerminalAppearance = .fallback
  ) {
    self.surfaceSizeProvider = surfaceSizeProvider
    self.capabilityProfile = capabilityProfile
    self.appearance = appearance
  }

  func enableRawMode() throws {}
  func disableRawMode() throws {}
  func write(_ output: String) throws { writes.append(output) }
  func clearScreen() throws {}
  func moveCursor(to point: CellPoint) throws { movedCursorPoints.append(point) }

  @discardableResult
  func present(_ surface: RasterSurface) throws -> TerminalPresentationMetrics {
    latestSurface = surface
    return TerminalPresentationMetrics(
      bytesWritten: 0,
      linesTouched: surface.lines.count,
      cellsChanged: 0
    )
  }

  @discardableResult
  func present(
    _ surface: RasterSurface,
    damage _: PresentationDamage?
  ) throws -> TerminalPresentationMetrics {
    try present(surface)
  }
}

private final class CursorFocusTestInputReader: TerminalInputReading {
  func inputEvents() -> AsyncStream<InputEvent> {
    AsyncStream { $0.finish() }
  }
}

private final class SemanticHostFrameDispatchSurface:
  PresentationSurface, DamageAwarePresentationSurface, SemanticHostFramePresentationSurface
{
  let surfaceSize = CellSize(width: 24, height: 6)
  let capabilityProfile: TerminalCapabilityProfile = .previewUnicode
  let appearance: TerminalAppearance = .fallback
  let semanticHostFrameCapabilities: SemanticHostFrameCapabilities = []
  private(set) var semanticFrames: [SemanticHostFrame] = []
  private(set) var rasterOnlyPresentations = 0
  private(set) var rasterDamagePresentations = 0

  func enableRawMode() throws {}
  func disableRawMode() throws {}
  func write(_: String) throws {}
  func clearScreen() throws {}
  func moveCursor(to _: CellPoint) throws {}

  @discardableResult
  func present(_ surface: RasterSurface) throws -> TerminalPresentationMetrics {
    rasterOnlyPresentations += 1
    return TerminalPresentationMetrics.rasterHostMetrics(
      for: surface,
      damage: nil
    )
  }

  @discardableResult
  func present(
    _ surface: RasterSurface,
    damage: PresentationDamage?
  ) throws -> TerminalPresentationMetrics {
    rasterDamagePresentations += 1
    return TerminalPresentationMetrics.rasterHostMetrics(
      for: surface,
      damage: damage
    )
  }

  @discardableResult
  func present(_ frame: SemanticHostFrame) throws -> PresentationMetrics {
    semanticFrames.append(frame)
    return TerminalPresentationMetrics.rasterHostMetrics(
      for: frame.raster,
      damage: frame.rasterDamage
    )
  }
}

private final class SemanticOnlyHostFrameSurface:
  PresentationSurfaceMetricsProvider, SemanticHostFramePresentationSurface
{
  let surfaceSize = CellSize(width: 24, height: 6)
  let capabilityProfile: TerminalCapabilityProfile = .previewUnicode
  let appearance: TerminalAppearance = .fallback
  let semanticHostFrameCapabilities: SemanticHostFrameCapabilities = .standard
  private(set) var frames: [SemanticHostFrame] = []

  @discardableResult
  func present(_ frame: SemanticHostFrame) throws -> PresentationMetrics {
    frames.append(frame)
    return TerminalPresentationMetrics.rasterHostMetrics(
      for: frame.raster,
      damage: frame.rasterDamage
    )
  }
}

private final class CursorFocusTestSignalReader: SignalReading {
  func events() -> AsyncStream<String> {
    AsyncStream { $0.finish() }
  }
}

private func rect(
  x: Int,
  y: Int,
  width: Int,
  height: Int
) -> CellRect {
  CellRect(
    origin: CellPoint(x: x, y: y),
    size: CellSize(width: width, height: height)
  )
}

@MainActor
@Suite("Semantic action dispatch")
struct AccessibilityActionRuntimeTests {
  @Test("A retained four-style form restores conditionally removed Picker options")
  func pickerConditionalRestore() throws {
    let root = testIdentity("PickerConditionalRoot")
    let size = CellSize(width: 160, height: 60)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { size })
    let focus = FocusTracker(invalidationIdentities: [root])
    let loop = cursorFocusRunLoop(
      rootIdentity: root, terminal: terminal, terminalSize: size, focusTracker: focus
    ) { PickerConditionalFixture() }
    focus.invalidator = loop.scheduler
    loop.scheduler.requestInvalidation(of: [root])
    var frames = 0
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    func send(_ name: String, _ action: AccessibilityAction) throws {
      let target = try #require(
        loop.routingSemanticSnapshot.accessibilityNodes.first { $0.label == name }?.actionTarget)
      _ = loop.handle(
        .input(.accessibility(.init(target: target, action: action, requestID: UInt64(frames)))))
      try loop.renderPendingFramesSync(acquiredFrames: &frames)
    }
    for name in ["Inline mode", "Menu mode", "Radio mode", "Segmented mode"] {
      try send(name, .focus)
      let option = try #require(
        loop.routingSemanticSnapshot.accessibilityNodes.first { $0.label == name }?
          .control?.selection?.options.first { $0.label == "Second" })
      try send(name, .setValue(.text(option.id)))
    }
    let fourth = try #require(
      loop.routingSemanticSnapshot.accessibilityNodes.first { $0.label == "Segmented mode" }?
        .control?.selection?.options.first { $0.label == "Fourth" })
    try send("Segmented mode", .setValue(.text(fourth.id)))
    try send("Reset choices", .focus)
    try send("Reset choices", .activate)
    try send("Toggle second choices", .focus)
    try send("Toggle second choices", .activate)
    try send("Toggle second choices", .activate)
    #expect(
      loop.routingSemanticSnapshot.accessibilityNodes.filter { $0.role == .picker }.allSatisfy {
        $0.control?.selection?.options.count == 4
      })
  }

  @Test("Picker choices route by live identity across styles and option changes", arguments: 0..<4)
  func pickerChoices(styleIndex: Int) throws {
    let styles: [AnyPickerStyle] = [.inline, .menu, .radioGroup, .segmented]
    let root = testIdentity("PickerAssistiveRoot")
    let size = CellSize(width: 70, height: 30)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { size })
    let focus = FocusTracker(invalidationIdentities: [root])
    var selection = 1
    var writes = 0
    var options = [1, 2, 3]
    var disabled = false
    let loop = cursorFocusRunLoop(
      rootIdentity: root, terminal: terminal, terminalSize: size, focusTracker: focus
    ) {
      VStack {
        Picker(
          selection: Binding(
            get: { selection },
            set: {
              selection = $0
              writes += 1
            })
        ) {
          ForEach(options, id: \.self) { option in
            PickerOption("Visual \(option)", value: option)
              .accessibilityLabel("Choice \(option)")
              .disabled(option == 3)
          }
        } label: {
          HStack {
            Text("Choose")
            Text("mode")
          }
        }
        .pickerStyle(styles[styleIndex])
        .pickerViewportLineCount(3)
        .disabled(disabled)
        .id(testIdentity("Choice"))
        Picker("Other picker", selection: .constant(10)) {
          PickerOption("Ten", value: 10)
          PickerOption("Twenty", value: 20)
        }
      }
    }
    focus.invalidator = loop.scheduler
    var frames = 0
    func render() throws {
      loop.scheduler.requestInvalidation(of: [root])
      try loop.renderPendingFramesSync(acquiredFrames: &frames)
    }
    func node() throws -> AccessibilityNode {
      try #require(
        loop.routingSemanticSnapshot.accessibilityNodes.first { $0.label == "Choose mode" })
    }
    func choices() throws -> [AccessibilitySelectionOption] {
      try #require(node().control?.selection?.options)
    }
    func send(_ token: String) throws -> AccessibilityActionResult {
      loop.handleAccessibilityAction(
        .init(
          target: try #require(node().actionTarget), action: .setValue(.text(token))))
    }
    try render()
    let initial = try choices()
    if styleIndex == 1 {
      let collapsed = try node().rect
      #expect(collapsed.size.height == 1)
      let target = try #require(node().actionTarget)
      #expect(loop.handleAccessibilityAction(.init(target: target, action: .focus)) == .accepted)
      try render()
      #expect(try node().rect == collapsed)
      #expect(writes == 0)
    }
    if styleIndex >= 2 {
      let picker = try node()
      #expect(picker.selectionOptionRects.count == initial.count)
      for option in initial {
        let bounds = try #require(picker.selectionOptionRects[option.id])
        // The label and border are not options, including for disabled rows.
        #expect(bounds.origin.y > picker.rect.origin.y)
        #expect(bounds.size.height == 1)
        #expect(bounds.origin.x > picker.rect.origin.x)
      }
      let firstBounds = try #require(picker.selectionOptionRects[initial[0].id])
      let secondBounds = try #require(picker.selectionOptionRects[initial[1].id])
      #expect(firstBounds.intersection(secondBounds) == nil)
    }
    #expect(initial.map(\.label) == ["Choice 1", "Choice 2", "Choice 3"])
    #expect(initial.map(\.isEnabled) == [true, true, false])
    #expect(try node().control?.value == .text(initial[0].id))
    #expect(try send(initial[1].id) == .accepted)
    #expect(selection == 2 && writes == 1)
    try render()
    #expect(try choices() == initial)
    #expect(try node().control?.value == .text(initial[1].id))
    #expect(try send(initial[1].id) == .accepted)
    #expect(writes == 1)
    #expect(try send(initial[2].id) == .invalidValue)
    #expect(try send("not-an-option") == .invalidValue)
    #expect(writes == 1)
    options = [3, 2, 1]
    try render()
    #expect(try choices().map(\.id) == initial.reversed().map(\.id))
    options = [3, 1]
    try render()
    #expect(try send(initial[1].id) == .invalidValue)
    options = [3, 2, 1]
    try render()
    #expect(try choices()[1].id != initial[1].id)
    #expect(try send(initial[1].id) == .invalidValue)
    disabled = true
    try render()
    if styleIndex >= 2 {
      #expect(try node().selectionOptionRects.count == options.count)
    }
    #expect(try send(initial[0].id) == .disabled)
    #expect(writes == 1)
  }

  @Test("Rejected and no-op correlated requests still publish an acknowledgement")
  func actionAcknowledgements() throws {
    let surface = SemanticHostFrameDispatchSurface()
    let root = testIdentity("SemanticHostFrameDispatchRoot")
    let focus = FocusTracker(invalidationIdentities: [root])
    let loop = semanticHostFrameDispatchRunLoop(
      rootIdentity: root, surface: surface, focusTracker: focus)
    focus.invalidator = loop.scheduler
    loop.scheduler.requestInvalidation(of: [root])
    var frames = 0
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    _ = loop.handle(
      .input(.accessibility(.init(target: "missing", action: .activate, requestID: 1))))
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    #expect(
      surface.semanticFrames.last?.semantics.accessibilityActionResponse
        == .init(requestID: 1, target: "missing", result: .staleTarget))
    let target = try #require(
      loop.routingSemanticSnapshot.accessibilityNodes.first {
        $0.role == .button
      }?.actionTarget)
    _ = loop.handle(.input(.accessibility(.init(target: target, action: .focus, requestID: 2))))
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    #expect(
      surface.semanticFrames.last?.semantics.accessibilityActionResponse
        == .init(requestID: 2, target: target, result: .accepted))
  }

  @Test("SecureField selection responses never confirm text guesses", arguments: [false, true])
  func secureFieldSelectionDoesNotRevealText(readOnly: Bool) throws {
    var text = "secret"
    var writes = 0
    var reads = 0
    let binding = Binding(
      get: {
        reads += 1
        return text
      },
      set: {
        text = $0
        writes += 1
      })
    let surface = SemanticHostFrameDispatchSurface()
    let root = testIdentity("SecureSelectionRoot")
    let focus = FocusTracker(invalidationIdentities: [root])
    let loop = RunLoop(
      rootIdentity: root, presentationSurface: surface,
      terminalInputReader: CursorFocusTestInputReader(),
      signalReader: CursorFocusTestSignalReader(), scheduler: FrameScheduler(),
      sceneStateStore: SceneStateStore(initialState: 0, invalidationIdentities: [root]),
      focusTracker: focus, runtimeConfiguration: .default,
      proposal: .init(width: 24, height: 6),
      viewBuilder: ScopedMapper { _ in
        SecureField("Password", text: binding)
          .accessibilityProperties(.init(readOnly: readOnly))
      })
    focus.invalidator = loop.scheduler
    loop.scheduler.requestInvalidation(of: [root])
    var frames = 0
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    let node = try #require(
      loop.presentedSemanticSnapshot.accessibilityNodes.first { $0.role == .secureField })
    let target = try #require(node.actionTarget)
    let identity = try #require(node.actionIdentity)
    #expect(node.control?.actions.contains(.selectText) == false)
    #expect(node.control?.value == nil && node.textInput == nil)
    let encodedTarget = target.utf8.map { "%" + String($0, radix: 16) }.joined()
    for (index, guess) in ["wrong", "secret", "", "%73%65%63%72%65%74", "%F0%9F%98%80"].enumerated()
    {
      let request = try #require(
        AccessibilityActionWire.parseCommand(
          "accessibility:\(index + 1):\(encodedTarget):selectText:text:\(guess):0:0"))
      _ = loop.handle(.input(.accessibility(request)))
      try loop.renderPendingFramesSync(acquiredFrames: &frames)
      #expect(
        surface.semanticFrames.last?.semantics.accessibilityActionResponse
          == .init(requestID: UInt64(index + 1), target: target, result: .unsupported))
      // A direct registry caller also cannot bypass the advertised action set.
      let readsBeforeDispatch = reads
      #expect(
        loop.liveActionRegistry.dispatchAccessibility(identity: identity, action: request.action)
          == .unsupported)
      #expect(reads == readsBeforeDispatch)
    }
    #expect(text == "secret" && writes == 0)
    #expect(
      loop.liveActionRegistry.dispatchAccessibility(
        identity: identity,
        action: .selectText(.init(text: "a😀b", anchor: 2, head: 999))) == .unsupported)
    // Retained registrations reject guesses even before an externally changed
    // binding has rendered, and uncorrelated commands use the same policy.
    text = "replacement"
    for guess in ["secret", "replacement", "line%0Abreak"] {
      let request = try #require(
        AccessibilityActionWire.parseCommand(
          "accessibility:\(encodedTarget):selectText:text:\(guess):0:0"))
      let readsBeforeDispatch = reads
      #expect(loop.handleAccessibilityAction(request) == .unsupported)
      #expect(
        loop.liveActionRegistry.dispatchAccessibility(identity: identity, action: request.action)
          == .unsupported)
      #expect(reads == readsBeforeDispatch)
    }
    #expect(text == "replacement" && writes == 0)
    text = "secret"
    if !readOnly {
      for (index, replacement) in ["secret", "changed", "changed", "next"].enumerated() {
        let action: AccessibilityAction =
          index < 2
          ? .editText(.init(text: replacement, anchor: 0, head: 0))
          : .setValue(.text(replacement))
        _ = loop.handle(
          .input(
            .accessibility(
              .init(
                target: target, action: action, requestID: UInt64(10 + index)))))
        try loop.renderPendingFramesSync(acquiredFrames: &frames)
        #expect(
          surface.semanticFrames.last?.semantics.accessibilityActionResponse?.result == .accepted)
        #expect(text == replacement)
        let latest = surface.semanticFrames.last?.semantics.accessibilityNodes.first {
          $0.role == .secureField
        }
        #expect(latest?.control?.value == nil && latest?.textInput == nil)
      }
      #expect(writes == 2)
    }
  }

  @Test("Assistive requests reach retained controls and publish typed values")
  func retainedControlActions() throws {
    let root = testIdentity("AssistiveRoot")
    let size = CellSize(width: 60, height: 24)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { size })
    let focus = FocusTracker(invalidationIdentities: [root])
    let loop = cursorFocusRunLoop(
      rootIdentity: root, terminal: terminal, terminalSize: size, focusTracker: focus
    ) { AssistiveControls() }
    focus.invalidator = loop.scheduler
    loop.scheduler.requestInvalidation(of: [root])
    var frames = 0
    try loop.renderPendingFramesSync(acquiredFrames: &frames)

    func node(_ name: String) throws -> AccessibilityNode {
      try #require(
        loop.routingSemanticSnapshot.accessibilityNodes.first {
          $0.identity == testIdentity(name)
        })
    }
    func request(_ name: String, _ action: AccessibilityAction) throws
      -> AccessibilityActionResult
    {
      loop.handleAccessibilityAction(
        .init(target: try #require(node(name).actionTarget), action: action))
    }
    #expect(try request("ReadOnly", .focus) == .accepted)
    #expect(try request("ReadOnly", .setValue(.text("must not mutate"))) == .unsupported)
    #expect(try node("Name").control?.value == .text(""))
    let sliderTarget = try #require(node("Gain").actionTarget)
    #expect(try request("Toggle", .activate) == .accepted)
    #expect(try request("Gain", .increment) == .accepted)
    #expect(try request("Count", .decrement) == .accepted)
    #expect(try request("Name", .setValue(.text("Ada"))) == .accepted)
    #expect(try request("Secret", .setValue(.text("hidden value"))) == .accepted)
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    #expect(try node("Toggle").control?.value == .boolean(true))
    #expect(try node("Gain").control?.value == .number(3))
    #expect(try node("Count").control?.value == .number(4))
    #expect(try node("Name").control?.value == .text("Ada"))
    #expect(try node("Secret").control?.value == nil)
    #expect(!String(describing: loop.routingSemanticSnapshot).contains("hidden value"))
    #expect(try node("Gain").actionTarget == sliderTarget)
    #expect(try request("Gain", .setValue(.number(8))) == .accepted)
    #expect(try request("Toggle", .setValue(.boolean(false))) == .accepted)
    #expect(try request("Name", .focus) == .accepted)
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    #expect(focus.currentFocusIdentity == testIdentity("Name"))
    #expect(try node("Gain").control?.value == .number(8))
    #expect(try node("Toggle").control?.value == .boolean(false))
    let priorFrames = frames
    #expect(try request("Name", .focus) == .accepted)
    #expect(try request("Name", .setValue(.text("Ada"))) == .accepted)
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    #expect(frames == priorFrames)

    #expect(try request("Disabled", .activate) == .disabled)
    #expect(try request("Gain", .activate) == .unsupported)
    #expect(try request("Gain", .setValue(.text("bad"))) == .invalidValue)
    #expect(try request("Gain", .setValue(.number(.nan))) == .invalidValue)
    #expect(try request("Gain", .setValue(.number(11))) == .invalidValue)
    #expect(try request("Gain", .setValue(.number(2.5))) == .invalidValue)
    #expect(
      loop.handleAccessibilityAction(.init(target: "missing", action: .activate)) == .staleTarget)

    _ = try request("Visibility", .activate)
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    #expect(
      loop.handleAccessibilityAction(.init(target: sliderTarget, action: .increment))
        == .staleTarget)
    _ = try request("Visibility", .activate)
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    #expect(try node("Gain").actionTarget != sliderTarget)
    #expect(
      loop.handleAccessibilityAction(.init(target: sliderTarget, action: .increment))
        == .staleTarget)
    let button = try #require(node("Toggle").actionTarget)
    _ = loop.handle(.input(.accessibility(.init(target: button, action: .activate))))
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    #expect(try node("Toggle").control?.value == .boolean(true))
    _ = try request("Modal", .activate)
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    #expect(
      !loop.routingSemanticSnapshot.accessibilityNodes.contains {
        $0.identity == testIdentity("Toggle")
      })
    #expect(
      loop.handleAccessibilityAction(.init(target: button, action: .activate)) == .staleTarget)
    #expect(try request("ModalChild", .focus) == .accepted)
  }

  @Test(
    "Assistive steps in a bounds-blocked direction leave an out-of-range Stepper model untouched",
    arguments: 0..<4)
  func blockedAssistiveStepperStepPreservesOutOfRangeModel(combination: Int) throws {
    let useDouble = combination % 2 == 1
    let below = combination / 2 == 1
    let raw = below ? -5 : 10
    let integer = AssistiveValueProbe(raw)
    let floating = AssistiveValueProbe(Double(raw))
    let root = testIdentity("AssistiveBoundsRoot")
    let size = CellSize(width: 40, height: 4)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { size })
    let focus = FocusTracker(invalidationIdentities: [root])
    let loop = cursorFocusRunLoop(
      rootIdentity: root, terminal: terminal, terminalSize: size, focusTracker: focus
    ) {
      if useDouble {
        Stepper("Bounded", value: floating.binding(), in: 0.0...5.0).id(testIdentity("Bounded"))
      } else {
        Stepper("Bounded", value: integer.binding(), in: 0...5).id(testIdentity("Bounded"))
      }
    }
    focus.invalidator = loop.scheduler
    loop.scheduler.requestInvalidation(of: [root])
    var frames = 0
    try loop.renderPendingFramesSync(acquiredFrames: &frames)

    let target = try #require(
      loop.routingSemanticSnapshot.accessibilityNodes.first {
        $0.identity == testIdentity("Bounded")
      }?.actionTarget)
    let result = loop.handleAccessibilityAction(
      .init(target: target, action: below ? .decrement : .increment))
    try loop.renderPendingFramesSync(acquiredFrames: &frames)

    #expect(result == .accepted)
    #expect(integer.value == raw)
    #expect(floating.value == Double(raw))
    #expect(integer.writes.isEmpty)
    #expect(floating.writes.isEmpty)
  }
}

@MainActor
@Suite("Public custom assistive actions")
struct CustomAccessibilityActionTests {
  @Test func inlineLinksUseTheirExistingTypedActionRoutes() throws {
    let calls = AssistiveValueProbe(0)
    let root = testIdentity("InlineLinks")
    let size = CellSize(width: 60, height: 10)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { size })
    let focus = FocusTracker(invalidationIdentities: [root])
    let loop = cursorFocusRunLoop(
      rootIdentity: root, terminal: terminal, terminalSize: size, focusTracker: focus
    ) {
      Text("Read \(Link("Guide", destination: "https://example.com/guide")) now.")
        .openLinkAction(
          OpenLinkAction { _ in
            calls.value += 1
            return true
          })
    }
    focus.invalidator = loop.scheduler
    loop.scheduler.requestInvalidation(of: [root])
    var frames = 0
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    let link = try #require(
      loop.routingSemanticSnapshot.accessibilityNodes.first { $0.role == .link })
    let target = try #require(link.actionTarget)
    #expect(link.control?.opensLink == false)
    #expect(loop.handleAccessibilityAction(.init(target: target, action: .activate)) == .accepted)
    #expect(calls.value == 1)
  }

  @Test func primitiveAndAuthoredActivationRemainIndependent() throws {
    let calls = AssistiveValueProbe(0)
    let root = testIdentity("AuthoredButton")
    let size = CellSize(width: 40, height: 10)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { size })
    let focus = FocusTracker(invalidationIdentities: [root])
    let loop = cursorFocusRunLoop(
      rootIdentity: root, terminal: terminal, terminalSize: size, focusTracker: focus
    ) {
      VStack {
        Button("Original") { calls.value += 1 }
          .accessibilityAction(named: "Extra") { calls.value += 10 }
        Button("Override") { calls.value += 100 }
          .accessibilityAction { calls.value += 1000 }
          .accessibilityAddTraits(.isSelected)
          .accessibilityRemoveTraits(.isSelected)
      }
    }
    focus.invalidator = loop.scheduler
    loop.scheduler.requestInvalidation(of: [root])
    var frames = 0
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    let original = try #require(
      loop.routingSemanticSnapshot.accessibilityNodes.first { $0.label == "Original" })
    let override = try #require(
      loop.routingSemanticSnapshot.accessibilityNodes.first { $0.label == "Override" })
    #expect(override.properties?.selected == false)
    #expect(
      loop.handleAccessibilityAction(
        .init(target: try #require(original.actionTarget), action: .activate)) == .accepted)
    #expect(calls.value == 1)
    #expect(
      loop.handleAccessibilityAction(
        .init(target: try #require(original.actionTarget), action: .custom("Extra"))) == .accepted)
    #expect(calls.value == 11)
    #expect(
      loop.handleAccessibilityAction(
        .init(target: try #require(override.actionTarget), action: .activate)) == .accepted)
    #expect(calls.value == 1011)
  }

  @Test func actionsComposeAndRespectCommittedState() throws {
    let root = testIdentity("CustomActions")
    let size = CellSize(width: 40, height: 10)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { size })
    let focus = FocusTracker(invalidationIdentities: [root])
    var disabled = false
    var shown = true
    let loop = cursorFocusRunLoop(
      rootIdentity: root, terminal: terminal, terminalSize: size, focusTracker: focus
    ) {
      VStack {
        Text("Custom controls")
        if shown { CustomAccessibilityRating().disabled(disabled) }
      }
    }
    focus.invalidator = loop.scheduler
    var frames = 0
    func render() throws {
      loop.scheduler.requestInvalidation(of: [root])
      try loop.renderPendingFramesSync(acquiredFrames: &frames)
    }
    func rating() throws -> AccessibilityNode {
      try #require(loop.routingSemanticSnapshot.accessibilityNodes.first { $0.label == "Rating" })
    }
    try render()
    let target = try #require(rating().actionTarget)
    func send(_ action: AccessibilityAction) -> AccessibilityActionResult {
      loop.handleAccessibilityAction(.init(target: target, action: action))
    }
    #expect(try rating().control?.customActions == ["Reset", "Maximum"])
    #expect(try rating().control?.value == .number(2))
    #expect(send(.increment) == .accepted)
    try render()
    #expect(try rating().control?.value == .number(3))
    #expect(try rating().properties?.valueDescription == "3 stars; 1 writes")
    #expect(send(.custom("Reset")) == .accepted)
    try render()
    #expect(try rating().control?.value == .number(0))
    #expect(try rating().properties?.valueDescription == "0 stars; 2 writes")
    #expect(send(.custom("Maximum")) == .accepted)
    try render()
    #expect(try rating().control?.value == .number(5))
    #expect(send(.decrement) == .accepted)
    try render()
    #expect(try rating().control?.value == .number(4))
    #expect(send(.custom("Forged")) == .unsupported)
    #expect(send(.setValue(.number(1))) == .unsupported)
    disabled = true
    try render()
    #expect(send(.increment) == .disabled)
    #expect(send(.custom("Reset")) == .disabled)
    shown = false
    try render()
    #expect(send(.increment) == .staleTarget)
    shown = true
    try render()
    #expect(try rating().actionTarget != target)
    #expect(send(.custom("Reset")) == .staleTarget)
  }
}

private struct CustomAccessibilityRating: View {
  @State private var value = 2
  @State private var writes = 0
  var body: some View {
    Text("Stars: \(value)")
      .accessibilityLabel("Rating")
      .accessibilityValue(Double(value), in: 0...5)
      .accessibilityValue("\(value) stars; \(writes) writes")
      .accessibilityAdjustableAction { direction in
        value = min(5, max(0, value + (direction == .increment ? 1 : -1)))
        writes += 1
      }
      .accessibilityAction(named: "Reset") {
        value = 1
        writes += 100
      }
      .accessibilityAction(named: "Reset") {
        value = 0
        writes += 1
      }
      .accessibilityAction(named: "Maximum") {
        value = 5
        writes += 1
      }
  }
}

@MainActor
private final class AssistiveValueProbe<Value> {
  var value: Value
  var writes: [Value] = []

  init(_ value: Value) {
    self.value = value
  }

  func binding() -> Binding<Value> {
    Binding(
      get: { self.value },
      set: {
        self.value = $0
        self.writes.append($0)
      }
    )
  }
}

private struct AssistiveControls: View {
  @State private var enabled = false
  @State private var gain = 2
  @State private var count = 5
  @State private var name = ""
  @State private var secret = ""
  @State private var visible = true
  @State private var modal = false

  var body: some View {
    VStack {
      Toggle("Enabled", isOn: $enabled).id(testIdentity("Toggle"))
      if visible { Slider("Gain", value: $gain, in: 0...10).id(testIdentity("Gain")) }
      Stepper("Count", value: $count, in: 0...10).id(testIdentity("Count"))
      TextField("Name", text: $name).id(testIdentity("Name"))
      TextField("Read only", text: $name)
        .accessibilityProperties(.init(readOnly: true)).id(testIdentity("ReadOnly"))
      SecureField("Secret", text: $secret).id(testIdentity("Secret"))
      Button("Disabled") {}.disabled(true).id(testIdentity("Disabled"))
      Button("Visibility") { visible.toggle() }.id(testIdentity("Visibility"))
      Button("Modal") { modal = true }.id(testIdentity("Modal"))
        .sheet(isPresented: $modal) {
          Button("Close") { modal = false }.id(testIdentity("ModalChild"))
        }
    }
  }
}

private struct PickerConditionalFixture: View {
  @State private var inline = 1
  @State private var menu = 1
  @State private var radio = 1
  @State private var segmented = 1
  @State private var writes = 0
  @State private var secondVisible = true
  @State private var disabled = false

  private func counted(_ value: Binding<Int>) -> Binding<Int> {
    Binding(
      get: { value.wrappedValue },
      set: {
        value.wrappedValue = $0
        writes += 1
      })
  }

  private func choices(_ title: String, value: Binding<Int>, style: AnyPickerStyle) -> some View {
    Picker(title, selection: counted(value)) {
      PickerOption("First", value: 1)
      if secondVisible {
        Text("Visual second").tag(2).accessibilityLabel("Second")
      }
      PickerOption("Unavailable", value: 3).disabled(true)
      PickerOption("Fourth", value: 4)
    }
    .pickerStyle(style)
    .pickerViewportLineCount(3)
    .disabled(disabled)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(alignment: .top) {
        choices("Inline mode", value: $inline, style: .inline)
        choices("Menu mode", value: $menu, style: .menu)
        choices("Radio mode", value: $radio, style: .radioGroup)
        choices("Segmented mode", value: $segmented, style: .segmented)
      }
      Text("Picker writes \(writes)")
      Text("Selections \(inline) \(menu) \(radio) \(segmented)")
      Button("Reset choices") {
        inline = 1
        menu = 1
        radio = 1
        segmented = 1
      }
      Button("Toggle second choices") { secondVisible.toggle() }
      Button("Toggle picker availability") { disabled.toggle() }
    }
  }
}

@MainActor
@Suite
struct AccessibilityStructureRuntimeTests {
  @Test("named containing groups preserve static reading content in representations")
  func namedContainerReading() {
    let result = DefaultRenderer().render(
      Text("Terminal pixels").accessibilityRepresentation {
        VStack {
          Text("Child caret: row 41, column 8")
          Text("Earlier output 界").accessibilityLabel("Earlier output 界")
          Button("Copy output") {}
        }.accessibilityElement(children: .contain).accessibilityLabel("Terminal pane")
      }.frame(width: 4, height: 1),
      context: .init(identity: testIdentity("NamedVirtualContainer")),
      proposal: .init(width: 4, height: 1))
    let nodes = result.semanticSnapshot.accessibilityNodes
    for label in [
      "Terminal pane", "Child caret: row 41, column 8", "Earlier output 界", "Copy output",
    ] {
      #expect(nodes.contains { $0.label == label })
    }
    #expect(result.rasterSurface.size == CellSize(width: 4, height: 1))
    #expect(result.semanticSnapshot.focusRegions.isEmpty)
  }

  @Test("large semantic representations do not enlarge the painted surface")
  func virtualSurfaceExtent() {
    let renderer = DefaultRenderer()
    let identity = testIdentity("VirtualSurfaceExtent")
    for count in [2, 50, 3] {
      let result = renderer.render(
        Text("Plot").accessibilityRepresentation {
          VStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { index in
              Text("Source record \(index)")
            }
          }
        }.frame(width: 4, height: 1),
        context: .init(identity: identity, invalidatedIdentities: [identity]),
        proposal: .init(width: 4, height: 1))
      #expect(result.rasterSurface.size == CellSize(width: 4, height: 1))
      #expect(result.rasterSurface.lines == ["Plot"])
      #expect(
        result.semanticSnapshot.accessibilityNodes.filter {
          $0.label?.hasPrefix("Source record ") == true
        }.count == count)
    }
  }

  @Test("unpainted representations act on shared state without keyboard or pointer targets")
  func virtualControls() throws {
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: {
      CellSize(width: 50, height: 10)
    })
    let root = testIdentity("VirtualRoot")
    let focus = FocusTracker(invalidationIdentities: [root])
    var writes = 0
    let loop = cursorFocusRunLoop(
      rootIdentity: root, terminal: terminal, terminalSize: CellSize(width: 50, height: 10),
      focusTracker: focus
    ) {
      VStack {
        Button("Painted") {}
        Text("Visual rating").accessibilityRepresentation {
          Button("Semantic rating") { writes += 1 }
        }
      }
    }
    focus.invalidator = loop.scheduler
    loop.scheduler.requestInvalidation(of: [root])
    var frames = 0
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    let nodes = loop.routingSemanticSnapshot.accessibilityNodes
    let virtual = try #require(nodes.first { $0.label == "Semantic rating" })
    #expect(!nodes.contains { $0.label == "Visual rating" })
    #expect(!focus.focusRegions.contains { $0.identity == virtual.actionIdentity })
    // The virtual control answers assistive actions through a region of its
    // own type, which keyboard focus traversal never reads.
    let actionRegions: [AccessibilityActionRegion] =
      loop.routingSemanticSnapshot.accessibilityActionRegions
    #expect(actionRegions.contains { $0.identity == virtual.actionIdentity })
    #expect(
      !loop.routingSemanticSnapshot.focusRegions.contains {
        $0.identity == virtual.actionIdentity
      })
    #expect(
      !loop.routingSemanticSnapshot.interactionRegions.contains {
        $0.identity == virtual.actionIdentity
      })
    #expect(
      loop.handleAccessibilityAction(
        .init(target: try #require(virtual.actionTarget), action: .activate)) == .accepted)
    #expect(writes == 1)
    let painted = terminal.latestSurface?.lines.joined(separator: "\n") ?? ""
    #expect(painted.contains("Visual rating"))
    #expect(!painted.contains("Semantic rating"))
  }

  @Test("combined text and button offer one named action with exactly one mutation")
  func combinedActions() throws {
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: {
      CellSize(width: 50, height: 10)
    })
    let root = testIdentity("CombinedRoot")
    let focus = FocusTracker(invalidationIdentities: [root])
    var writes = 0
    let loop = cursorFocusRunLoop(
      rootIdentity: root, terminal: terminal, terminalSize: CellSize(width: 50, height: 10),
      focusTracker: focus
    ) {
      VStack {
        Text("Ada")
        Text("Available")
        Button("Send challenge") { writes += 1 }
      }.accessibilityElement(children: .combine)
    }
    focus.invalidator = loop.scheduler
    loop.scheduler.requestInvalidation(of: [root])
    var frames = 0
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    let node = try #require(
      loop.routingSemanticSnapshot.accessibilityNodes.first { $0.control != nil })
    #expect(node.label == "Ada, Available, Send challenge")
    #expect(node.control?.customActions == ["Send challenge"])
    #expect(
      loop.handleAccessibilityAction(
        .init(target: try #require(node.actionTarget), action: .custom("Send challenge")))
        == .accepted)
    #expect(writes == 1)
  }

  @Test("children replace painted descendants and sort as semantic subtrees")
  func syntheticChildrenAndOrdering() throws {
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: {
      CellSize(width: 50, height: 15)
    })
    let root = testIdentity("SyntheticRoot")
    let focus = FocusTracker(invalidationIdentities: [root])
    let loop = cursorFocusRunLoop(
      rootIdentity: root, terminal: terminal, terminalSize: CellSize(width: 50, height: 15),
      focusTracker: focus
    ) {
      VStack {
        VStack { Text("Painted detail") }.accessibilityLabel("Chart").accessibilityChildren {
          VStack {
            Text("Later").accessibilitySortPriority(-1)
            Text("First").accessibilitySortPriority(1)
          }
        }
        VStack { Text("Ignored detail") }.accessibilityElement(children: .ignore)
          .accessibilityLabel("Summary")
        VStack {
          Text("A")
          Text("B")
        }.accessibilityElement(children: .contain)
      }
    }
    focus.invalidator = loop.scheduler
    loop.scheduler.requestInvalidation(of: [root])
    var frames = 0
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    let labels = loop.routingSemanticSnapshot.accessibilityNodes.compactMap(\.label).filter {
      !$0.isEmpty
    }
    #expect(labels == ["Chart", "First", "Later", "Summary", "A", "B"])
    let painted = terminal.latestSurface?.lines.joined(separator: "\n") ?? ""
    #expect(painted.contains("Painted detail") && painted.contains("Ignored detail"))
    #expect(!painted.contains("Later") && !painted.contains("First"))
  }

  @Test("virtual controls reject disabled, read-only, modal and retired requests")
  func virtualActionGuards() throws {
    let size = CellSize(width: 60, height: 20)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { size })
    let root = testIdentity("VirtualGuards")
    let focus = FocusTracker(invalidationIdentities: [root])
    var shown = true
    var disabled = false
    var readOnly = false
    var modal = false
    var writes = 0
    let loop = cursorFocusRunLoop(
      rootIdentity: root, terminal: terminal,
      terminalSize: size, focusTracker: focus
    ) {
      VStack {
        Button("Ordinary") {}
        if shown {
          Text("Painted action").accessibilityRepresentation {
            Button("Virtual action") { writes += 1 }
              .accessibilityProperties(.init(readOnly: readOnly))
          }.disabled(disabled)
        }
      }.sheet(isPresented: Binding(get: { modal }, set: { modal = $0 })) {
        Button("Dismiss") { modal = false }
      }
    }
    focus.invalidator = loop.scheduler
    var frames = 0
    func render() throws {
      loop.scheduler.requestInvalidation(of: [root])
      try loop.renderPendingFramesSync(acquiredFrames: &frames)
    }
    func target() throws -> String {
      try #require(
        loop.routingSemanticSnapshot.accessibilityNodes.first {
          $0.label == "Virtual action"
        }?.actionTarget)
    }
    try render()
    let original = try target()
    #expect(loop.handleAccessibilityAction(.init(target: original, action: .activate)) == .accepted)
    disabled = true
    try render()
    #expect(
      loop.handleAccessibilityAction(.init(target: try target(), action: .activate)) == .disabled)
    disabled = false
    readOnly = true
    try render()
    #expect(
      loop.handleAccessibilityAction(.init(target: try target(), action: .activate)) == .unsupported
    )
    readOnly = false
    modal = true
    try render()
    let modalResult = loop.handleAccessibilityAction(.init(target: original, action: .activate))
    #expect(modalResult == .outOfScope || modalResult == .staleTarget)
    modal = false
    shown = false
    try render()
    #expect(
      loop.handleAccessibilityAction(.init(target: original, action: .activate)) == .staleTarget)
    shown = true
    try render()
    #expect(try target() != original)
    #expect(
      loop.handleAccessibilityAction(.init(target: original, action: .activate)) == .staleTarget)
    #expect(writes == 1)
  }

  @Test("combined action membership changes invalidate duplicate-name requests")
  func combinedMembership() throws {
    let size = CellSize(width: 40, height: 12)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { size })
    let root = testIdentity("CombinedMembership")
    let focus = FocusTracker(invalidationIdentities: [root])
    var firstShown = true
    var first = 0
    var second = 0
    let loop = cursorFocusRunLoop(
      rootIdentity: root, terminal: terminal,
      terminalSize: size, focusTracker: focus
    ) {
      VStack {
        if firstShown { Button("Run") { first += 1 } }
        Button("Run") { second += 1 }
      }.accessibilityElement(children: .combine)
    }
    focus.invalidator = loop.scheduler
    var frames = 0
    func render() throws {
      loop.scheduler.requestInvalidation(of: [root])
      try loop.renderPendingFramesSync(acquiredFrames: &frames)
    }
    try render()
    let group = try #require(
      loop.routingSemanticSnapshot.accessibilityNodes.first { $0.control != nil })
    #expect(group.control?.customActions == ["Run", "Run (2)"])
    let target = try #require(group.actionTarget)
    #expect(
      loop.handleAccessibilityAction(.init(target: target, action: .custom("Run (2)"))) == .accepted
    )
    #expect(first == 0 && second == 1)
    firstShown = false
    try render()
    #expect(
      loop.handleAccessibilityAction(.init(target: target, action: .custom("Run"))) == .staleTarget)
    let replacement = try #require(
      loop.routingSemanticSnapshot.accessibilityNodes.first { $0.control != nil })
    #expect(replacement.control?.customActions == ["Run"])
    #expect(
      loop.handleAccessibilityAction(
        .init(target: try #require(replacement.actionTarget), action: .custom("Run"))) == .accepted)
    #expect(first == 0 && second == 2)
  }
}

private struct OmittedButtonLabelStyle: ButtonStyle {
  func makeBody(configuration: ButtonStyleConfiguration) -> some View { Text("Button chrome") }
}
private struct OmittedToggleLabelStyle: ToggleStyle {
  func makeBody(configuration: ToggleStyleConfiguration) -> some View { Text("Toggle chrome") }
}
private struct OmittedSliderLabelStyle: SliderStyle {
  func makeBody(configuration: SliderStyleConfiguration) -> some View { Text("Slider chrome") }
}
private struct OmittedStepperLabelStyle: StepperStyle {
  func makeBody(configuration: StepperStyleConfiguration) -> some View { Text("Stepper chrome") }
}
private struct OmittedFieldLabelStyle: TextFieldStyle {
  func makeBody(configuration: TextFieldStyleConfiguration) -> some View {
    configuration.fieldContent
  }
}
private struct OmittedLabelTitleStyle: LabelStyle {
  func makeBody(configuration: LabelStyleConfiguration) -> some View { configuration.icon }
}
private struct OmittedLabeledContentStyle: LabeledContentStyle {
  func makeBody(configuration: LabeledContentStyleConfiguration) -> some View {
    Text("Pair chrome")
  }
}
private struct CompoundAccessibilityName: View {
  let name: String
  var body: some View {
    HStack {
      Text(name)
      Text("name")
    }
  }
}

@MainActor
@Suite
struct OmittedAccessibilitySlotTests {
  @Test("generic labels and values survive omitted style slots, update once and stay unpainted")
  func omittedSlots() throws {
    let size = CellSize(width: 60, height: 25)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { size })
    let root = testIdentity("OmittedSlots")
    let focus = FocusTracker(invalidationIdentities: [root])
    var prefix = "First"
    var writes = 0
    let loop = cursorFocusRunLoop(
      rootIdentity: root, terminal: terminal,
      terminalSize: size, focusTracker: focus
    ) {
      VStack {
        Button(action: { writes += 1 }) { CompoundAccessibilityName(name: prefix) }
          .buttonStyle(OmittedButtonLabelStyle())
        Toggle(isOn: .constant(false)) { CompoundAccessibilityName(name: "Toggle") }
          .toggleStyle(OmittedToggleLabelStyle())
        Slider(value: .constant(2), in: 0...5) { CompoundAccessibilityName(name: "Slider") }
          .sliderStyle(OmittedSliderLabelStyle())
        Stepper(value: .constant(2), in: 0...5) { CompoundAccessibilityName(name: "Stepper") }
          .stepperStyle(OmittedStepperLabelStyle())
        TextField(text: .constant("Value")) { CompoundAccessibilityName(name: "Field") }
          .textFieldStyle(OmittedFieldLabelStyle())
        SecureField(text: .constant("private")) { CompoundAccessibilityName(name: "Password") }
          .textFieldStyle(OmittedFieldLabelStyle())
        Label {
          CompoundAccessibilityName(name: "Status")
        } icon: {
          Text("*")
        }
        .labelStyle(OmittedLabelTitleStyle())
        LabeledContent {
          HStack {
            Text("Ada")
            Text("Lovelace")
          }
        } label: {
          CompoundAccessibilityName(name: "Person")
        }.labeledContentStyle(OmittedLabeledContentStyle())
      }
    }
    focus.invalidator = loop.scheduler
    var frames = 0
    func render() throws {
      loop.scheduler.requestInvalidation(of: [root])
      try loop.renderPendingFramesSync(acquiredFrames: &frames)
    }
    try render()
    let nodes = loop.routingSemanticSnapshot.accessibilityNodes
    let labels = nodes.compactMap(\.label).filter { !$0.isEmpty }
    #expect(
      labels == [
        "First name", "Toggle name", "Slider name", "Stepper name", "Field name", "Password name",
        "Status name", "Person name",
      ])
    #expect(
      nodes.first { $0.label == "Person name" }?.properties?.valueDescription == "Ada Lovelace")
    #expect(!labels.contains("private"))
    #expect(loop.routingSemanticSnapshot.accessibilityActionRegions.isEmpty)
    let button = try #require(nodes.first { $0.label == "First name" })
    #expect(
      loop.handleAccessibilityAction(
        .init(target: try #require(button.actionTarget), action: .activate)) == .accepted)
    #expect(writes == 1)
    prefix = "Updated"
    try render()
    #expect(
      loop.routingSemanticSnapshot.accessibilityNodes.filter { $0.label == "Updated name" }.count
        == 1)
    let painted = terminal.latestSurface?.lines.joined(separator: "\n") ?? ""
    #expect(!painted.contains("Updated") && !painted.contains("Ada"))
    #expect(painted.contains("Button chrome") && painted.contains("Pair chrome"))
  }
}

private struct StatefulOmittedAccessibilityName: View {
  let pulse: Int
  @State private var count = 0
  var body: some View {
    Text("Stateful name \(count)").onChange(of: pulse) { count += 1 }
  }
}

extension OmittedAccessibilitySlotTests {
  @Test("generic label state survives transitions between placed and omitted style slots")
  func labelStateAcrossStyles() throws {
    let size = CellSize(width: 50, height: 10)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { size })
    let root = testIdentity("OmittedState")
    let focus = FocusTracker(invalidationIdentities: [root])
    var omitted = true
    var pulse = 0
    let loop = cursorFocusRunLoop(
      rootIdentity: root, terminal: terminal,
      terminalSize: size, focusTracker: focus
    ) {
      Button(action: {}) { StatefulOmittedAccessibilityName(pulse: pulse) }
        .buttonStyle(omitted ? AnyButtonStyle(OmittedButtonLabelStyle()) : .plain)
    }
    focus.invalidator = loop.scheduler
    var frames = 0
    func render() throws {
      loop.scheduler.requestInvalidation(of: [root])
      try loop.renderPendingFramesSync(acquiredFrames: &frames)
    }
    func name() -> String? {
      loop.routingSemanticSnapshot.accessibilityNodes.first { $0.role == .button }?.label
    }
    try render()
    #expect(name() == "Stateful name 0")
    pulse = 1
    try render()
    #expect(name() == "Stateful name 1")
    omitted = false
    try render()
    #expect(name() == "Stateful name 1")
    omitted = true
    try render()
    #expect(name() == "Stateful name 1")
  }
}

private struct RepeatedStatefulLabelStyle: ButtonStyle {
  func makeBody(configuration: ButtonStyleConfiguration) -> some View {
    VStack {
      configuration.label
      configuration.label
    }
  }
}

extension OmittedAccessibilitySlotTests {
  @Test("repeated generic labels keep separate placements and one semantic name")
  func repeatedLabelPlacements() throws {
    let size = CellSize(width: 50, height: 10)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { size })
    let root = testIdentity("RepeatedGenericName")
    let focus = FocusTracker(invalidationIdentities: [root])
    var omitted = false
    var pulse = 0
    let loop = cursorFocusRunLoop(
      rootIdentity: root, terminal: terminal,
      terminalSize: size, focusTracker: focus
    ) {
      Button(action: {}) { StatefulOmittedAccessibilityName(pulse: pulse) }
        .buttonStyle(
          omitted
            ? AnyButtonStyle(OmittedButtonLabelStyle())
            : AnyButtonStyle(RepeatedStatefulLabelStyle()))
    }
    focus.invalidator = loop.scheduler
    var frames = 0
    func render() throws {
      loop.scheduler.requestInvalidation(of: [root])
      try loop.renderPendingFramesSync(acquiredFrames: &frames)
    }
    try render()
    pulse = 1
    try render()
    let lines = terminal.latestSurface?.lines.filter { $0.contains("Stateful name 1") } ?? []
    #expect(lines.count == 2)
    #expect(
      loop.routingSemanticSnapshot.accessibilityNodes.filter { $0.label == "Stateful name 1" }.count
        == 1)
    omitted = true
    try render()
    #expect(
      loop.routingSemanticSnapshot.accessibilityNodes.first { $0.role == .button }?.label
        == "Stateful name 1")
    omitted = false
    try render()
    #expect(
      loop.routingSemanticSnapshot.accessibilityNodes.first { $0.role == .button }?.label
        == "Stateful name 1")
    #expect(terminal.latestSurface?.lines.contains { $0.contains("Stateful name 0") } == true)
  }

  @Test(
    "generic name and value retain separate state when both slots move", arguments: [false, true])
  func nameAndValueState(multiple: Bool) throws {
    let size = CellSize(width: 60, height: 10)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { size })
    let root = testIdentity("PairGenericState")
    let focus = FocusTracker(invalidationIdentities: [root])
    var omitted = true
    var labelPulse = 0
    var valuePulse = 0
    let loop = cursorFocusRunLoop(
      rootIdentity: root, terminal: terminal,
      terminalSize: size, focusTracker: focus
    ) {
      LabeledContent {
        StatefulOmittedAccessibilityName(pulse: valuePulse)
        if multiple { Text("tail") }
      } label: {
        StatefulOmittedAccessibilityName(pulse: labelPulse)
        if multiple { Text("tail") }
      }.labeledContentStyle(
        omitted ? AnyLabeledContentStyle(OmittedLabeledContentStyle()) : .automatic)
    }
    focus.invalidator = loop.scheduler
    var frames = 0
    func render() throws {
      loop.scheduler.requestInvalidation(of: [root])
      try loop.renderPendingFramesSync(acquiredFrames: &frames)
    }
    try render()
    labelPulse = 1
    valuePulse = 1
    try render()
    labelPulse = 2
    try render()
    for placed in [true, false, true] {
      omitted = !placed
      try render()
      let node = try #require(
        loop.routingSemanticSnapshot.accessibilityNodes.first { $0.role == .group })
      #expect(node.label == "Stateful name 2" + (multiple ? " tail" : ""), "placed=\(placed)")
      #expect(
        node.properties?.valueDescription == "Stateful name 1" + (multiple ? " tail" : ""),
        "placed=\(placed)")
    }
  }
}

extension CustomAccessibilityActionTests {
  @Test("a removed root control never accepts a request from its earlier appearance")
  func rootControlTargetLifetime() throws {
    let size = CellSize(width: 50, height: 8)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { size })
    let root = testIdentity("RootActionLifetime")
    let focus = FocusTracker(invalidationIdentities: [root])
    var shown = true
    let loop = cursorFocusRunLoop(
      rootIdentity: root, terminal: terminal,
      terminalSize: size, focusTracker: focus
    ) {
      if shown { CustomAccessibilityRating() }
    }
    focus.invalidator = loop.scheduler
    var frames = 0
    func render() throws {
      loop.scheduler.requestInvalidation(of: [root])
      try loop.renderPendingFramesSync(acquiredFrames: &frames)
    }
    func rating() throws -> AccessibilityNode {
      try #require(loop.routingSemanticSnapshot.accessibilityNodes.first { $0.label == "Rating" })
    }
    try render()
    let first = try #require(rating().actionTarget)
    #expect(loop.handleAccessibilityAction(.init(target: first, action: .increment)) == .accepted)
    try render()
    #expect(try rating().actionTarget == first)
    shown = false
    try render()
    #expect(
      loop.handleAccessibilityAction(.init(target: first, action: .increment)) == .staleTarget)
    shown = true
    try render()
    let second = try #require(rating().actionTarget)
    #expect(second != first)
    let value = try rating().control?.value
    #expect(
      loop.handleAccessibilityAction(.init(target: first, action: .increment)) == .staleTarget)
    try render()
    #expect(try rating().control?.value == value)
    #expect(loop.handleAccessibilityAction(.init(target: second, action: .increment)) == .accepted)
  }
}

extension CustomAccessibilityActionTests {
  @Test("focus-convergence candidates cannot retire published assistive tokens")
  func candidateDoesNotReplacePublishedTarget() throws {
    let size = CellSize(width: 50, height: 8)
    let terminal = CursorFocusTestTerminalHost(surfaceSizeProvider: { size })
    let root = testIdentity("PublishedActionTarget")
    let focus = FocusTracker(invalidationIdentities: [root])
    let loop = cursorFocusRunLoop(
      rootIdentity: root, terminal: terminal,
      terminalSize: size, focusTracker: focus
    ) { CustomAccessibilityRating() }
    focus.invalidator = loop.scheduler
    var frames = 0
    loop.scheduler.requestInvalidation(of: [root])
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    let node = try #require(
      loop.routingSemanticSnapshot.accessibilityNodes.first { $0.label == "Rating" })
    let issued = try #require(node.actionTarget)
    var candidate = DefaultRenderer().renderArtifacts(Text("Candidate"))
    candidate.semanticSnapshot = loop.routingSemanticSnapshot
    for index in candidate.semanticSnapshot.accessibilityNodes.indices {
      if let target = candidate.semanticSnapshot.accessibilityNodes[index].actionTarget {
        candidate.semanticSnapshot.accessibilityNodes[index].actionTarget = String(
          target.split(separator: "#").dropLast().joined(separator: "#"))
      }
    }
    var convergence = type(of: loop).FocusSyncConvergenceState()
    _ = try loop.processFocusSyncIteration(candidate, convergence: &convergence)
    #expect(
      loop.routingSemanticSnapshot.accessibilityNodes.first { $0.label == "Rating" }?.actionTarget
        != issued)
    #expect(loop.handleAccessibilityAction(.init(target: issued, action: .increment)) == .accepted)
    loop.scheduler.requestInvalidation(of: [root])
    try loop.renderPendingFramesSync(acquiredFrames: &frames)
    #expect(
      loop.routingSemanticSnapshot.accessibilityNodes.first { $0.label == "Rating" }?.control?.value
        == .number(3))
  }
}

// MARK: - Wave 4 FW-J (STUI-1296): later duplicates publish their occurrence

/// A later duplicate's runtime identity carries its `ID[…#n]` occurrence, so a
/// host can tell it from a unique element and from the first duplicate. The
/// reported identity stays occurrence-free and a unique element is unchanged.
@MainActor
@Suite("Wave 4 FW-J: duplicate runtime identities", .serialized)
struct Wave4FJDuplicateRuntimeIdentityTests {
  fileprivate static func carriesOccurrence(_ identity: Identity) -> Bool {
    identity.strippingEntityOccurrences != identity
  }

  private static func nodes<V: View>(_ h: SetDLiveHarness<V>) -> [AccessibilityNode] {
    h.runLoop.presentedSemanticSnapshot.accessibilityNodes
  }

  // wave4j20: duplicate static text and its first copy.
  @Test func wave4j20DuplicateTextPublishesItsOccurrence() throws {
    let h = try SetDLiveHarness("w4j20", size: .init(width: 20, height: 6)) {
      VStack { ForEach(["Same", "Same", "Other"], id: \.self) { Text($0) } }
    }
    defer { h.shutdown() }
    let texts = Self.nodes(h).filter { $0.label == "Same" }
    try #require(texts.count == 2)
    #expect(texts[0].identity == texts[1].identity, "reported identities stay equal")
    #expect(texts[0].runtimeFocusIdentity == texts[0].identity)
    #expect(
      Self.carriesOccurrence(texts[1].runtimeFocusIdentity), "\(texts[1].runtimeFocusIdentity)")
    #expect(texts[1].runtimeFocusIdentity.strippingEntityOccurrences == texts[1].identity)
    let other = try #require(Self.nodes(h).first { $0.label == "Other" })
    #expect(other.runtimeFocusIdentity == other.identity)
  }

  // wave4j21: a builder List of duplicate rows. The later row's list item and
  // selector carry the occurrence; its selector's runtime identity is still
  // its keyboard focus identity (STUI-1211); unique rows keep their routes.
  @Test func wave4j21DuplicateListRowsPublishTheirOccurrence() throws {
    let box = SetDSelection<String?>(nil)
    let h = try SetDLiveHarness("w4j21", size: .init(width: 30, height: 10)) {
      List(selection: box.binding) {
        ForEach(["Same", "Same", "Other"], id: \.self) { item in Text(item).tag(item) }
      }
    }
    defer { h.shutdown() }
    let nodes = Self.nodes(h)
    let items = nodes.filter { $0.role == .custom("listitem") }
    try #require(items.count == 3)
    #expect(
      Self.carriesOccurrence(items[1].runtimeFocusIdentity), "\(items[1].runtimeFocusIdentity)")
    #expect(!Self.carriesOccurrence(items[0].runtimeFocusIdentity))
    #expect(!Self.carriesOccurrence(items[2].runtimeFocusIdentity))
    func selector(_ row: Int) throws -> AccessibilityNode {
      try #require(nodes.first { $0.label == "Select row \(row)" })
    }
    #expect(try selector(1).runtimeFocusIdentity.lastComponent?.rawValue == "ListRow[0]")
    #expect(try selector(3).runtimeFocusIdentity.lastComponent?.rawValue == "ListRow[2]")
    let second = try selector(2)
    #expect(Self.carriesOccurrence(second.runtimeFocusIdentity), "\(second.runtimeFocusIdentity)")
    #expect(second.identity == (try selector(1)).identity, "reported identities stay equal")
    try h.focus(second.runtimeFocusIdentity)
    #expect(h.runLoop.focusTracker.currentFocusIdentity == second.runtimeFocusIdentity)
    try h.key(.arrowDown)
    #expect(box.value == "Other")
    #expect(h.runLoop.focusTracker.currentFocusIdentity == (try selector(3)).runtimeFocusIdentity)
  }

  // wave4j22: a data List with duplicate IDs; the later row's route carries
  // its occurrence for activation, keyboard focus and the selector alike.
  @Test func wave4j22DuplicateDataListRowsRouteTheirOccurrence() throws {
    let box = SetDSelection<String?>(nil)
    let h = try SetDLiveHarness("w4j22", size: .init(width: 30, height: 10)) {
      List(["A", "A", "B"], id: \.self, selection: box.binding) { Text($0) }
    }
    defer { h.shutdown() }
    let second = try #require(Self.nodes(h).first { $0.label == "Select row 2" })
    #expect(Self.carriesOccurrence(second.runtimeFocusIdentity), "\(second.runtimeFocusIdentity)")
    #expect(
      h.runLoop.focusTracker.focusRegions.contains { $0.identity == second.runtimeFocusIdentity })
    #expect(try h.activate(label: "Select row 2") == .accepted)
    #expect(box.value == "A")
    try h.focus(second.runtimeFocusIdentity)
    try h.key(.arrowDown)
    #expect(box.value == "B")
  }

  // wave4j23: a data Table with duplicate IDs; clicks and selectors reach the
  // later row through its occurrence-qualified route.
  @Test func wave4j23DuplicateDataTableRowsRouteTheirOccurrence() throws {
    let box = SetDSelection<String?>(nil)
    let rows = ["A", "A", "B"].map { SetDRow(id: $0) }
    let h = try SetDLiveHarness("w4j23", size: .init(width: 30, height: 10)) {
      Table(rows, selection: box.binding, columns: [TableColumn("Name")]) { row in
        Text(row.id)
      }.tableHeaders(.hidden)
    }
    defer { h.shutdown() }
    let selectors = Self.nodes(h).filter { $0.label?.hasPrefix("Select row") == true }
    try #require(selectors.count == 3)
    #expect(!Self.carriesOccurrence(selectors[0].runtimeFocusIdentity))
    #expect(Self.carriesOccurrence(selectors[1].runtimeFocusIdentity))
    #expect(!Self.carriesOccurrence(selectors[2].runtimeFocusIdentity))
    #expect(try h.activate(label: "Select row 3") == .accepted)
    #expect(box.value == "B")
    let rowLines = h.lines.enumerated().filter { line in
      line.element.split(whereSeparator: { !$0.isLetter }).contains("A")
    }
    try #require(rowLines.count == 2, "\(h.frame)")
    let column = try #require(rowLines[1].element.firstIndex(of: "A"))
    let x = rowLines[1].element.distance(from: rowLines[1].element.startIndex, to: column)
    try h.click(.init(x: x, y: rowLines[1].offset))
    #expect(box.value == "A")
  }

  // wave4j24 (neighbour): unique rows, items and text keep every identity.
  @Test func wave4j24UniqueElementsKeepTheirIdentities() throws {
    let box = SetDSelection<String?>(nil)
    let h = try SetDLiveHarness("w4j24", size: .init(width: 30, height: 10)) {
      List(["A", "B"], id: \.self, selection: box.binding) { Text($0) }
    }
    defer { h.shutdown() }
    for node in Self.nodes(h) {
      #expect(!Self.carriesOccurrence(node.runtimeFocusIdentity), "\(node.runtimeFocusIdentity)")
      if node.label?.hasPrefix("Select row") != true, node.role != .stepper {
        #expect(node.runtimeFocusIdentity == node.actionIdentity ?? node.identity)
      }
    }
    let first = try #require(Self.nodes(h).first { $0.label == "Select row 1" })
    #expect(
      first.runtimeFocusIdentity == listRowIdentity(for: testIdentity("setD", "w4j24"), rowIndex: 0)
    )
  }

  // wave4j25: hiding the first duplicate leaves the later one's runtime
  // identity as it was (the SwiftUI host's scenario).
  @Test func wave4j25HidingTheFirstDuplicateKeepsTheLaterIdentity() throws {
    let model = Wave4FJHideModel()
    let box = SetDSelection<String?>(nil)
    let h = try SetDLiveHarness("w4j25", size: .init(width: 30, height: 10)) {
      List(selection: box.binding) {
        ForEach(Array(["Same", "Same"].enumerated()), id: \.element) { entry in
          Text(entry.element).tag(entry.element)
            .accessibilityHidden(model.hideFirst && entry.offset == 0)
        }
      }
    }
    defer { h.shutdown() }
    func later() throws -> (text: Identity, selector: Identity) {
      let nodes = Self.nodes(h)
      let text = try #require(nodes.last { $0.label == "Same" })
      let selector = try #require(nodes.first { $0.label == "Select row 2" })
      return (text.runtimeFocusIdentity, selector.runtimeFocusIdentity)
    }
    let before = try later()
    #expect(Self.carriesOccurrence(before.text) && Self.carriesOccurrence(before.selector))
    model.hideFirst = true
    try h.renderRoot()
    #expect(Self.nodes(h).filter { $0.label == "Same" }.count == 1)
    let after = try later()
    #expect(after.text == before.text)
    #expect(after.selector == before.selector)
  }
}

extension Wave4FJDuplicateRuntimeIdentityTests {
  // wave4j26 (neighbour): rows of a List that is itself a later duplicate
  // already carry its occurrence through the List's identity, and their
  // routes gain nothing more.
  @Test func wave4j26RowsOfADuplicateListKeepTheirRouteShape() throws {
    let box = SetDSelection<String?>(nil)
    let h = try SetDLiveHarness("w4j26", size: .init(width: 30, height: 14)) {
      VStack {
        ForEach(["L", "L"], id: \.self) { _ in
          List(["A", "B"], id: \.self, selection: box.binding) { Text($0) }.frame(height: 5)
        }
      }
    }
    defer { h.shutdown() }
    let selectors = h.runLoop.presentedSemanticSnapshot.accessibilityNodes.filter {
      $0.label == "Select row 1"
    }
    try #require(selectors.count == 2)
    #expect(
      selectors.allSatisfy { $0.runtimeFocusIdentity.lastComponent?.rawValue == "ListRow[0]" })
    #expect(!Self.carriesOccurrence(selectors[0].runtimeFocusIdentity))
    #expect(Self.carriesOccurrence(selectors[1].runtimeFocusIdentity))
  }
}

@MainActor
private final class Wave4FJHideModel {
  var hideFirst = false
}
