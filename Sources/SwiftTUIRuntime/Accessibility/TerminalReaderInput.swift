import SwiftTUICore

@MainActor
package final class TerminalReaderInput: @preconcurrency TerminalInputReading,
  @preconcurrency TerminalInputCapabilityConfiguring, TerminalInputHandoffSuspending
{
  private let source: any TerminalInputReading
  private nonisolated let handoff: (any TerminalInputHandoffSuspending)?
  private let host: TerminalReaderHost
  private enum Control: Character {
    case interrupt = "c"
    case endOfInput = "d"
    case clear = "u"

    init?(_ chord: KeyPress) {
      guard case .character(let letter) = chord.key else { return nil }
      self.init(rawValue: letter)
    }
  }

  private var line = ""
  private var rejectedLine = false
  package weak var sceneHub: TerminalReaderSceneHub?

  package init(source: any TerminalInputReading, host: TerminalReaderHost) {
    self.source = source
    handoff = source as? any TerminalInputHandoffSuspending
    self.host = host
  }

  package func inputEvents() -> AsyncStream<InputEvent> {
    let events = source.inputEvents()
    return AsyncStream { continuation in
      let task = Task { @MainActor [weak self] in
        for await event in events {
          guard !Task.isCancelled, let self else { break }
          do {
            let result = try process(event)
            for input in result.events { continuation.yield(input) }
            if result.exit { break }
          } catch {
            // recovery-reported: terminal.outputFailed
            // End the input stream so the run loop performs normal terminal restoration.
            if let issue = RuntimeIssue.terminalOutputFailed(error, during: .reader) {
              RuntimeIssueMailbox.record(issue)
            }
            break
          }
        }
        continuation.finish()
      }
      continuation.onTermination = { _ in task.cancel() }
    }
  }

  package func process(_ event: InputEvent) throws -> (events: [InputEvent], exit: Bool) {
    if case .key(let press) = event, press == KeyPress(.functionKey(12)) {
      line = ""
      rejectedLine = false
      try setReading(!host.isReading)
      return ([], false)
    }
    guard host.isReading else { return ([event], false) }
    let host = sceneHub?.selectedHost ?? self.host
    switch event {
    case .key(let press):
      guard press.modifiers.intersection([.command, .hyper, .meta]).isEmpty else {
        return ([], false)
      }
      if press.modifiers == .ctrl, case .character = press.key {
        let control = Control(press.shortcut) ?? press.alternateShortcut.flatMap(Control.init)
        if control == .interrupt || (control == .endOfInput && line.isEmpty) {
          line = ""
          host.commands.editor = nil
          try host.emit("\nReturn to shell.")
          return ([], true)
        }
        if control == .clear {
          line = ""
          rejectedLine = false
          host.commandIsBeingTyped = false
          try host.emit("\nCommand cleared.")
          try host.prompt()
        }
        return ([], false)
      }
      if let text = press.metadata.committedText {
        try append(text)
        return ([], false)
      }
      guard press.modifiers.isEmpty || press.modifiers == .shift else { return ([], false) }
      switch press.key {
      case .return where press.modifiers.isEmpty:
        try host.echo("\r\n")
        if rejectedLine {
          line = ""
          rejectedLine = false
          host.commandIsBeingTyped = false
          try host.emit(
            "Command exceeded 65536 UTF-8 bytes and was discarded. Use smaller edits.")
          try host.prompt()
          return ([], false)
        }
        if line == "scenes", let sceneHub {
          line = ""
          host.commandIsBeingTyped = false
          try host.emit(sceneHub.listing)
          try host.prompt()
          return ([], false)
        }
        if line.hasPrefix("scene "), let sceneHub {
          let message = sceneHub.select(WindowIdentifier(line.dropFirst(6)))
          line = ""
          let selected = sceneHub.selectedHost ?? host
          try selected.emit(message)
          try selected.prompt()
          return ([], false)
        }
        let current = host.commands.model.current
        let result = host.commands.command(line)
        line = ""
        host.commandIsBeingTyped = false
        try host.emit(result.output)
        if result.exit { return ([], true) }
        if result.grid {
          try setReading(false)
          return ([], false)
        }
        try host.prompt()
        var requests = result.request.map { [InputEvent.accessibility($0)] } ?? []
        if current != host.commands.model.current,
          let node = host.commands.model.currentChunk?.node,
          node.control?.actions.contains(.accessibilityFocus) == true,
          let target = node.typedActionTarget
        {
          requests.append(.accessibility(.init(actionTarget: target, action: .accessibilityFocus)))
        }
        return (sceneHub?.route(requests) ?? requests, false)
      case .escape where press.modifiers.isEmpty:
        line = ""
        rejectedLine = false
        host.commandIsBeingTyped = false
        host.commands.editor = nil
        try host.emit("\nCommand and draft canceled.")
        try host.prompt()
      case .backspace where press.modifiers.isEmpty, .delete where press.modifiers.isEmpty:
        if !line.isEmpty {
          line.removeLast()
          if !host.commands.protectsInput { try host.echo("\u{8} \u{8}") }
        }
        host.commandIsBeingTyped = !line.isEmpty
      case .character(let char):
        if press.modifiers == .shift, case .character(let shifted) = press.metadata.shiftedKey {
          try append(String(shifted))
        } else {
          try append(String(char))
        }
      case .space: try append(" ")
      default: break
      }
    case .paste(let paste):
      // A paste is data in one command, never a sequence of automatically executed commands.
      guard !paste.rejected, paste.content.utf8.count <= 65_536 else {
        rejectedLine = true
        try host.emit("\nPaste exceeds the size limit. Control+U clears this command.")
        return ([], false)
      }
      let text = TerminalReaderModel.safe(paste.content, limit: 65_536)
      let singleLine = text.utf8.map { byte in
        byte == 0x0A || byte == 0x09 ? UInt8(ascii: " ") : byte
      }
      try append(String(decoding: singleLine, as: UTF8.self))
    default: break
    }
    return ([], false)
  }

  private func setReading(_ enabled: Bool) throws {
    sceneHub?.reset()
    try host.setReading(enabled)
    updateInputCapabilities(host.resolvedInputCapabilities)
  }

  private func append(_ text: String) throws {
    let host = sceneHub?.selectedHost ?? self.host
    guard !rejectedLine else { return }
    guard line.utf8.count + text.utf8.count <= 65_536 else {
      rejectedLine = true
      return
    }
    guard text.unicodeScalars.allSatisfy(TerminalReaderModel.isSafeInputScalar)
    else { return }
    line += text
    host.commandIsBeingTyped = true
    if !host.commands.protectsInput {
      try host.echo(TerminalReaderModel.safe(text, limit: 65_536))
    }
  }

  package func updateInputCapabilities(_ capabilities: ResolvedTerminalInputCapabilities) {
    (source as? any TerminalInputCapabilityConfiguring)?.updateInputCapabilities(capabilities)
  }
  package nonisolated var hasIncompleteEnvelope: Bool {
    handoff?.hasIncompleteEnvelope ?? false
  }

  package nonisolated func replayProbeInput(_ bytes: [UInt8]) {
    handoff?.replayProbeInput(bytes)
  }

  package nonisolated func replayProbeInput(
    _ bytes: [UInt8], keyboardProtocol: TerminalKeyboardProtocol
  ) {
    handoff?.replayProbeInput(bytes, keyboardProtocol: keyboardProtocol)
  }

  package nonisolated func withInputSuspended<T>(_ body: () throws -> T) rethrows -> T {
    if let handoff { return try handoff.withInputSuspended(body) }
    return try body()
  }
  package func withInputSuspended<T: Sendable>(
    _ body: @MainActor @Sendable () async throws -> T
  ) async rethrows -> T {
    if let handoff { return try await handoff.withInputSuspended(body) }
    return try await body()
  }
}

extension SceneSessionResources {
  @MainActor
  package func withTerminalReader() -> SceneSessionResources {
    let readerHost = TerminalReaderHost(
      terminal: host,
      enabled: runtimeConfiguration.terminalReader)
    let resources = SceneSessionResources(
      host: readerHost,
      terminalInputReader: TerminalReaderInput(source: terminalInputReader, host: readerHost),
      signalReader: signalReader, scheduler: scheduler, sceneHostKind: sceneHostKind,
      environmentValues: environmentValues, frameSink: frameSink, progressProbe: progressProbe,
      runtimeConfiguration: runtimeConfiguration, renderMode: renderMode)
    resources.runtimeIssueSink = runtimeIssueSink
    return resources
  }
}
