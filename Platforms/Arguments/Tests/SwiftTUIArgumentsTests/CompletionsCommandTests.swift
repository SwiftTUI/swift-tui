import ArgumentParser
import Foundation
import Testing

@testable import SwiftTUIArguments

@MainActor
struct CompletionsCommandTests {
  @Test(
    "installation replaces an existing file and reports missing homes and write errors",
    arguments: ["bash", "zsh", "fish"])
  func installation(_ shell: String) throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let install = try CompletionsCommand.Install.parse([shell])
    #expect(throws: ValidationError.self) {
      try install.install(script: "script", commandName: "demo", environment: [:])
    }
    let home = ["HOME": root.path]
    let first = try install.install(script: "old", commandName: "demo", environment: home)
    #expect(try String(contentsOf: first, encoding: .utf8) == "old")
    #if !os(Windows)
      // On POSIX a hard link retains the original inode across an atomic rename.
      let retained = root.appendingPathComponent("original")
      try FileManager.default.linkItem(at: first, to: retained)
    #endif
    let custom = try CompletionsCommand.Install.parse([shell, "--output", first.path])
    let output = try custom.install(script: "雪\n", commandName: "demo", environment: [:])
    #expect(try String(contentsOf: output, encoding: .utf8) == "雪\n")
    #if !os(Windows)
      #expect(try String(contentsOf: retained, encoding: .utf8) == "old")
    #endif
    let bad = try CompletionsCommand.Install.parse([shell, "--output", first.path + "/file"])
    #expect(throws: (any Error).self) {
      try bad.install(script: "invalid", commandName: "demo", environment: home)
    }
    #expect(try String(contentsOf: first, encoding: .utf8) == "雪\n")
  }

  @Test("CompletionsCommand.print parses shell argument")
  func parsesPrintWithZsh() throws {
    let command = try CompletionsCommand.Print.parse(["zsh"])
    #expect(command.shell.rawValue == "zsh")
  }

  @Test("CompletionsCommand.print rejects empty input")
  func rejectsEmpty() {
    #expect(throws: (any Error).self) {
      _ = try CompletionsCommand.Print.parse([])
    }
  }

  @Test("CompletionsCommand.install parses shell argument")
  func parsesInstallWithZsh() throws {
    let command = try CompletionsCommand.Install.parse(["zsh"])
    #expect(command.shell.rawValue == "zsh")
  }

  @Test("CompletionsCommand.install parses output after shell argument")
  func parsesInstallOutputAfterShell() throws {
    let command = try CompletionsCommand.Install.parse([
      "fish", "--output", "/tmp/myapp.fish",
    ])
    #expect(command.shell.rawValue == "fish")
    #expect(command.outputPath == "/tmp/myapp.fish")
  }

  @Test("CompletionsCommand.install resolves user-writable default paths")
  func installDefaultPaths() throws {
    let environment = ["HOME": "/tmp/swifttui-home"]

    let zshURL = try CompletionsCommand.Install.defaultInstallURL(
      for: .zsh,
      commandName: "myapp",
      environment: environment
    )
    #expect(zshURL.path == "/tmp/swifttui-home/.zsh/completions/_myapp")

    let bashURL = try CompletionsCommand.Install.defaultInstallURL(
      for: .bash,
      commandName: "myapp",
      environment: environment
    )
    #expect(bashURL.path == "/tmp/swifttui-home/.local/share/bash-completion/completions/myapp")

    let fishURL = try CompletionsCommand.Install.defaultInstallURL(
      for: .fish,
      commandName: "myapp",
      environment: environment
    )
    #expect(fishURL.path == "/tmp/swifttui-home/.config/fish/completions/myapp.fish")
  }

  @Test(
    "a completions subcommand that runs without its root fails",
    arguments: [["print", "zsh"], ["install", "zsh"]])
  func completionsSubcommandFailsWithoutRoot(arguments: [String]) throws {
    var command = try CompletionsCommand.parseAsRoot(arguments)
    let error = try #require(throws: ValidationError.self) {
      try command.run()
    }
    #expect(error.message.contains("does not support `completions`"))
    // A clean exit would write the message into the file that the user
    // redirects the script to.
    #expect(CompletionsCommand.exitCode(for: error) != .success)
  }

  @Test("SwiftTUICommand default configuration exposes completions print")
  func swiftTUICommandDefaultConfigurationExposesCompletionsPrint() throws {
    let command = try TestSwiftTUICommand.parseAsRoot(["completions", "print", "zsh"])
    let printCommand = try #require(command as? CompletionsCommand.Print)
    #expect(printCommand.shell.rawValue == "zsh")
  }

  @Test("SwiftTUICommand detects completions before root argument parsing")
  func swiftTUICommandDetectsCompletionsBeforeRootArgumentParsing() throws {
    let command = try TestSwiftTUICommand.completionCommand(forRawArguments: [
      "completions", "install", "fish", "--output", "/tmp/myapp.fish",
    ])
    let installCommand = try #require(command as? CompletionsCommand.Install)
    #expect(installCommand.shell.rawValue == "fish")
    #expect(installCommand.outputPath == "/tmp/myapp.fish")
  }

  @Test("SwiftTUICommand emits root completion script for completions print")
  func swiftTUICommandEmitsRootCompletionScript() throws {
    let command = try TestSwiftTUICommand.parseAsRoot(["completions", "print", "zsh"])
    let script = try #require(TestSwiftTUICommand.completionScript(forParsedCommand: command))
    #expect(script.contains("--accessible"))
    #expect(script.contains("--cursor-follows-focus"))
    #expect(script.contains("--widgets"))
    #expect(script.contains("completions"))
  }

  @Test("SwiftTUICommand installs root completion script for completions install")
  func swiftTUICommandInstallsRootCompletionScript() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("swift-tui-completions-\(UUID().uuidString)", isDirectory: true)
    let outputURL = directory.appendingPathComponent("test-app.fish")
    defer {
      try? FileManager.default.removeItem(at: directory)
    }

    let command = try TestSwiftTUICommand.parseAsRoot([
      "completions", "install", "fish", "--output", outputURL.path,
    ])
    let installedPath = try TestSwiftTUICommand.installCompletionScript(forParsedCommand: command)
    let installed = try #require(installedPath)

    #expect(installed == outputURL.path)
    let script = try String(contentsOfFile: installed, encoding: .utf8)
    #expect(script.contains("-l 'accessible'"))
    #expect(script.contains("-l 'widgets'"))
    #expect(script.contains("completions"))
  }
}
