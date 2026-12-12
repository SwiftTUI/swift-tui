import Testing

@testable import SwiftTUICore
@testable import SwiftTUIRuntime
@testable import SwiftTUIViews

@MainActor
@Suite("Picker option representability diagnostics", .serialized)
struct PickerOptionDiagnosticsTests {
  @Test("structured and modified options report once per option while tags remain active")
  func unrepresentableOptionsFailLoudWithoutBreakingSelection() {
    final class SelectionBox {
      var value = 1
    }

    let selection = SelectionBox()
    let pickerIdentity = testIdentity("PickerOptionDiagnostics", "Picker")
    let keyRegistry = KeyHandlerRegistry()
    var environment = EnvironmentValues()
    environment.focusedIdentity = pickerIdentity

    let artifacts = DefaultRenderer().render(
      Picker(
        "Mode",
        selection: Binding(
          get: { selection.value },
          set: { selection.value = $0 }
        )
      ) {
        HStack {
          Text("Structured")
          Text("label")
        }
        .tag(1)

        Text("Plain").tag(2)
        Text("Padded").padding(1).tag(3)
        Text("Disabled").disabled(true).tag(4)
      }
      .id(pickerIdentity)
      .pickerStyle(.inline),
      context: .init(
        identity: testIdentity("PickerOptionDiagnostics"),
        environmentValues: environment,
        draftKeyHandlerRegistry: keyRegistry,
        applyEnvironmentValues: true
      ),
      proposal: .init(width: 40, height: 8)
    )

    let issues = artifacts.diagnostics.runtime.issues.filter {
      $0.typedCode == .Picker.unrepresentableOptionContent
    }
    #expect(issues.count == 2)
    #expect(Set(issues.compactMap(\.identity)).count == 2)
    #expect(issues.allSatisfy { $0.source == "Picker" })
    #expect(issues.allSatisfy { $0.message.contains("tag remain active") })

    let frame = artifacts.rasterSurface.lines.joined(separator: "\n")
    #expect(frame.contains("Structured label"))
    #expect(keyRegistry.dispatch(identity: pickerIdentity, keyPress: KeyPress(.arrowDown)))
    #expect(selection.value == 2)
    #expect(keyRegistry.dispatch(identity: pickerIdentity, keyPress: KeyPress(.arrowDown)))
    #expect(selection.value == 3)
    #expect(!keyRegistry.dispatch(identity: pickerIdentity, keyPress: KeyPress(.arrowDown)))
    #expect(selection.value == 3)
  }

  @Test("plain Text options do not report representability issues")
  func plainTextOptionsRemainLossless() {
    let artifacts = DefaultRenderer().render(
      Picker("Mode", selection: .constant(1)) {
        Text("One").tag(1).disabled(false)
        Text("Two").tag(2).accessibilityLabel("Second")
        Text("Three").tag("three").tag(3)
      },
      context: .init(identity: testIdentity("PickerPlainText")),
      proposal: .init(width: 30, height: 6)
    )

    #expect(
      !artifacts.diagnostics.runtime.issues.contains {
        $0.typedCode == .Picker.unrepresentableOptionContent
      }
    )
  }

  @Test("metadata declarations support generated options and optional selection")
  func explicitMetadataOptions() {
    final class SelectionBox { var value: Int? = 1 }
    let selection = SelectionBox()
    let identity = testIdentity("PickerMetadata", "Picker")
    let keys = KeyHandlerRegistry()
    var environment = EnvironmentValues()
    environment.focusedIdentity = identity
    let artifacts = DefaultRenderer().render(
      Picker("Mode", selection: Binding(get: { selection.value }, set: { selection.value = $0 })) {
        ForEach(1..<4) { value in
          PickerOption("Option \(value)", value: value)
        }
      }.id(identity).pickerStyle(.inline),
      context: .init(
        identity: testIdentity("PickerMetadata"), environmentValues: environment,
        draftKeyHandlerRegistry: keys, applyEnvironmentValues: true),
      proposal: .init(width: 30, height: 8))
    #expect(
      !artifacts.diagnostics.runtime.issues.contains {
        $0.typedCode == .Picker.unrepresentableOptionContent
      })
    #expect(artifacts.rasterSurface.lines.joined().contains("Option 3"))
    #expect(keys.dispatch(identity: identity, keyPress: KeyPress(.arrowDown)))
    #expect(selection.value == 2)
  }
}
