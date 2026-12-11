import SwiftTUITestSupport
import Testing

@testable import SwiftTUICore
@_spi(Runners) @testable import SwiftTUIRuntime
@testable import SwiftTUIViews

@MainActor
@Suite
struct StyledControlAccessibilityTests {
  @Test("labeled values own their names and values across styles without repeated chrome")
  func labeledValues() {
    for style in [AnyLabeledContentStyle.automatic, .stacked, .init(RepeatedPairStyle())] {
      let snapshot = render(
        LabeledContent {
          HStack {
            Text("Ada")
            Text("Lovelace")
          }
        } label: {
          HStack {
            Text("Full")
            Text("name")
          }
        }.labeledContentStyle(style))
      #expect(snapshot.accessibilityNodes.compactMap(\.label) == ["Full name"])
      #expect(
        snapshot.accessibilityNodes.compactMap { $0.properties?.valueDescription }
          == ["Ada Lovelace"])
    }
    let omitted = render(
      LabeledContent("Full name", value: "Ada")
        .labeledContentStyle(OmittedPairStyle()))
    #expect(omitted.accessibilityNodes.compactMap(\.label) == ["Full name"])
    #expect(omitted.accessibilityNodes.compactMap { $0.properties?.valueDescription } == ["Ada"])
    let control = render(
      LabeledContent("Preferences") {
        VStack {
          Text("Select an option")
          Toggle("Enabled", isOn: .constant(true))
        }
      })
    #expect(
      control.accessibilityNodes.compactMap(\.label)
        == ["Preferences", "Select an option", "Enabled"])
    let controlDescriptions = control.accessibilityNodes.compactMap {
      $0.properties?.valueDescription
    }
    #expect(controlDescriptions.isEmpty)
    #expect(
      control.accessibilityNodes.first { $0.role == .toggle }?.control?.value == .boolean(true))
  }

  @Test("standalone links expose their destination without replacing the authored name")
  func linkDestination() {
    let snapshot = render(
      Link("Guide", destination: "https://example.com/guide")
        .accessibilityHint("Opens documentation"))
    let link = snapshot.accessibilityNodes.first { $0.role == .link }
    #expect(link?.label == "Guide")
    #expect(link?.hint == "Opens documentation")
    #expect(link?.control?.value == .text("https://example.com/guide"))
    #expect(link?.control?.actions == [.focus, .activate])
    #expect(link?.control?.opensLink == true)
    let overridden = render(
      Link("Guide", destination: "https://example.com/guide")
        .accessibilityAction {})
    #expect(overridden.accessibilityNodes.first { $0.role == .link }?.control?.opensLink == false)
    let custom = render(
      Link("Guide", destination: "https://example.com/guide")
        .openLinkAction(OpenLinkAction { _ in true }))
    #expect(custom.accessibilityNodes.first { $0.role == .link }?.control?.opensLink == false)
    let plain = render(
      Text("Title").accessibilityRole(.heading(level: 4))
        .accessibilityRemoveTraits(.isHeader))
    #expect(plain.accessibilityNodes.first { $0.label == "Title" }?.role == .group)
    let described = render(
      Text("Rating")
        .accessibilityValue(2, in: 0...5, description: "Two stars"))
    #expect(
      described.accessibilityNodes.first { $0.label == "Rating" }?.control?.value == .number(2))
    #expect(
      described.accessibilityNodes.first { $0.label == "Rating" }?.properties?.valueDescription
        == "Two stars")
  }

  @Test("rich prose exposes inline links once in authored reading order")
  func inlineLinks() {
    let snapshot = render(
      Text(
        "Read \(Link("Guide", destination: "https://example.com/guide")) and \(Link("API", destination: "https://example.com/api")) next."
      ).paragraph().accessibilityProperties(.init(language: "en-GB")))
    #expect(
      snapshot.accessibilityNodes.compactMap(\.label) == [
        "Read ", "Guide", " and ", "API", " next.",
      ])
    let prose = snapshot.accessibilityNodes.filter { $0.label != nil && $0.role != .link }
    for node in prose {
      #expect(node.properties?.textKind == .plain, "\(node.label ?? "nil")")
      #expect(
        node.properties?.language == "en-GB",
        "\(node.label ?? "nil") parent=\(node.parentIdentity?.path ?? "nil")")
    }
    #expect(
      snapshot.accessibilityNodes.contains {
        $0.properties?.textKind == .paragraph && $0.label == nil
      })
    let links = snapshot.accessibilityNodes.filter { $0.role == .link }
    #expect(links.allSatisfy { $0.control?.opensLink == true })
    #expect(
      links.map { $0.control?.value } == [
        .text("https://example.com/guide"), .text("https://example.com/api"),
      ])
    let owned = render(
      Button {
      } label: {
        Text("Read \(Link("Guide", destination: "https://example.com/guide"))")
      })
    #expect(owned.accessibilityNodes.compactMap(\.label) == ["Read Guide"])
    #expect(owned.accessibilityNodes.allSatisfy { $0.role != .link })
  }

  @Test("counter button title survives built-in styles and shortcut chrome")
  func counterButton() {
    for style in [AnyButtonStyle.automatic, .plain, .bordered, .borderedProminent] {
      let snapshot = render(Button("Increment") {}.systemHint("Ctrl+I").buttonStyle(style))
      #expect(snapshot.accessibilityNodes.first { $0.role == .button }?.label == "Increment")
      #expect(LinearAccessibilityRenderer().render(snapshot).contains("button: Increment"))
      #expect(!LinearAccessibilityRenderer().render(snapshot).contains("Ctrl+I"))
      #expect(snapshot.accessibilityNodes.compactMap(\.label) == ["Increment"])
    }
  }

  @Test("generic labels use authored order, overrides, and hidden policy without style chrome")
  func genericLabel() {
    let snapshot = render(
      Button {
      } label: {
        HStack {
          Text("Save")
          Text("decorative").accessibilityHidden()
          Text("disk glyph").accessibilityLabel("document")
        }
      }.buttonStyle(DecoratedButtonStyle())
    )
    #expect(snapshot.accessibilityNodes.first { $0.role == .button }?.label == "Save document")
    #expect(snapshot.accessibilityNodes.allSatisfy { !$0.hidden })
    #expect(snapshot.accessibilityNodes.compactMap(\.label) == ["Save document"])
  }

  @Test("Label contributes its title without its icon, including icon-only presentation")
  func composedLabel() {
    let snapshot = render(
      VStack {
        Button {
        } label: {
          Label("Open") { Text("icon") }
        }
        Button {
        } label: {
          Label("Close") { Text("icon") }.labelStyle(.iconOnly)
        }
      }
    )
    #expect(
      snapshot.accessibilityNodes.filter { $0.role == .button }.map(\.label) == ["Open", "Close"])
  }

  @Test("a label with multiple top-level elements contributes every element once")
  func multipleLabelElements() {
    let snapshot = render(
      Button {
      } label: {
        Text("decoration").accessibilityHidden()
        Text("Save")
        Text("document")
      }.buttonStyle(DecoratedButtonStyle())
    )
    #expect(snapshot.accessibilityNodes.first { $0.role == .button }?.label == "Save document")
    #expect(snapshot.accessibilityNodes.compactMap(\.label) == ["Save document"])
  }

  @Test("ordinary text, paragraphs, rich text and status read once in authored order")
  func ordinaryReadingContent() {
    let snapshot = render(
      VStack {
        Text("Instructions").accessibilityRole(.heading(level: 2))
        Text("Read before continuing.")
        Text("First paragraph.").bold().paragraph()
        Text("Second paragraph.").paragraph()
        Text("Rich \(Text("words").italic()).")
        Text("Ready").accessibilityRole(.status)
        Text("Visual name").accessibilityLabel("Authored name")
        Text("Omitted").accessibilityLabel("")
        Text("Decoration").accessibilityHidden()
        Text("")
        Text(" \n\t")
        Label("Standalone title") { Text("icon glyph") }.labelStyle(.iconOnly)
        Button("Continue") {}.buttonStyle(DecoratedButtonStyle())
      }
    )
    #expect(
      snapshot.accessibilityNodes.compactMap(\.label) == [
        "Instructions", "Read before continuing.", "First paragraph.", "Second paragraph.",
        "Rich words.", "Ready", "Authored name", "", "Standalone title", "Continue",
      ])
    #expect(
      snapshot.accessibilityNodes.first { $0.label == "Instructions" }?.role == .heading(level: 2))
    #expect(snapshot.accessibilityNodes.first { $0.label == "Ready" }?.liveRegion == nil)
  }

  @Test("disclosed content reopens reading while custom style chrome and labels stay owned")
  func disclosedReadingContent() {
    let snapshot = render(
      DisclosureGroup("Details", isExpanded: .constant(true)) {
        Text("Disclosed paragraph.").paragraph()
        Button("Nested action") {}
      }.disclosureGroupStyle(DecoratedDisclosureStyle())
    )
    #expect(
      snapshot.accessibilityNodes.compactMap(\.label)
        == ["Details", "Disclosed paragraph.", "Nested action"])
  }

  @Test("label-owned state updates the name without an outer control state change")
  func labelOwnedState() throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("LabelOwnedState"), size: .init(width: 40, height: 8)
    ) {
      Button {
      } label: {
        LocalStateLabel()
      }
    }
    defer { harness.shutdown() }
    for generation in 1...3 {
      _ = try harness.clickText("Local \(generation - 1)")
      #expect(
        harness.runLoop.routingSemanticSnapshot.accessibilityNodes.first { $0.role == .button }?
          .label
          == "Local \(generation)")
    }
  }

  @Test("explicit control labels win and an empty override stays empty")
  func explicitOverrides() {
    let snapshot = render(
      VStack {
        Button("Increment") {}.accessibilityLabel("Add one")
        Button("Increment") {}.accessibilityLabel("")
        Button("Secret") {}.accessibilityHidden()
        Button("Omitted title") {}.buttonStyle(OmittedButtonStyle())
      }
    )
    #expect(
      snapshot.accessibilityNodes.filter { $0.role == .button }.map(\.label)
        == ["Add one", "", "Omitted title"])
  }

  @Test("value controls use their authored labels rather than values or glyphs")
  func valueControls() {
    let snapshot = render(
      VStack {
        Toggle("Enabled", isOn: .constant(true))
        Slider("Volume", value: .constant(3), in: 0...10)
        Stepper("Count", value: .constant(2), in: 0...10)
        Picker("Choice", selection: .constant(1)) { Text("First").tag(1) }
        TextField(text: .constant("entered value")) { Text("Account") }
        TextField("Search", text: .constant("query"))
        SecureField(text: .constant("private-password")) { Text("Password") }
        DisclosureGroup(isExpanded: .constant(true)) {
          Text("Expanded content")
        } label: {
          Text("Details")
        }
        ProgressView("Download", value: 0.5)
      }
    )
    let names = snapshot.accessibilityNodes.filter {
      [
        .toggle, .slider, .stepper, .picker, .textField, .secureField, .button,
        .progressBar,
      ]
      .contains($0.role)
    }.map(\.label)
    #expect(
      names == [
        "Enabled", "Volume", "Count", "Choice", "Account", "Search", "Password", "Details",
        "Download",
      ])
    #expect(!String(describing: snapshot.accessibilityNodes).contains("private-password"))
    #expect(
      snapshot.accessibilityNodes.compactMap(\.label) == names.prefix(8) + [
        "Expanded content", "Download",
      ])
  }

  @Test("stateful generic label refreshes through the real input and retained graph path")
  func statefulLabel() throws {
    let harness = try StressRuntimeHarness(
      rootIdentity: testIdentity("AuthoredLabel"), size: .init(width: 40, height: 8)
    ) { StatefulLabelFixture() }
    defer { harness.shutdown() }
    for generation in 1...3 {
      _ = try harness.clickText("Advance")
      #expect(
        harness.runLoop.routingSemanticSnapshot.accessibilityNodes.last { $0.role == .button }?
          .label
          == "Generation \(generation)")
    }
  }

  @Test("an authored name claims its one decorative icon the way an explicit label does")
  func authoredNameClaimsDecorativeIcon() throws {
    let icon = Image(
      data: try makePNGBytes(
        width: 1, height: 1, pixels: [rgbaPixel(red: 255, green: 0, blue: 0)]))
    let named = render(
      VStack {
        Label("Open", image: icon)
        Button {
        } label: {
          HStack {
            icon
            Text("Save")
          }
        }
        Label("Explicit", image: icon).accessibilityLabel("Explicit")
        DisclosureGroup(isExpanded: .constant(true)) {
          Text("Body")
        } label: {
          HStack {
            icon
            Text("Details")
          }
        }
      }
    )
    #expect(named.accessibilityWarnings.isEmpty)
    #expect(named.accessibilityNodes.first { $0.role == .button }?.label == "Save")
    #expect(named.accessibilityNodes.first { $0.properties?.expanded == true }?.label == "Details")

    // Without a usable name, or outside the label, the icon is a genuine omission.
    let unnamed = render(
      VStack {
        Label("", image: icon)
        Button {
        } label: {
          icon
        }
        Button {
        } label: {
          HStack {
            icon
            icon
            Text("Pair")
          }
        }
        DisclosureGroup("Diagram", isExpanded: .constant(true)) {
          icon
        }
      }
    )
    #expect(unnamed.accessibilityWarnings.count == 5)
    #expect(unnamed.accessibilityWarnings.allSatisfy { $0.kind == "Image" })
  }

  private func render<V: View>(_ view: V) -> SemanticSnapshot {
    DefaultRenderer().render(
      view, context: ResolveContext(identity: testIdentity("StyledControl")),
      proposal: .init(width: 80, height: 30)
    ).semanticSnapshot
  }
}

private struct DecoratedButtonStyle: ButtonStyle {
  func makeBody(configuration: ButtonStyleConfiguration) -> some View {
    HStack {
      Text("prefix chrome")
      configuration.label
      configuration.label
      Text("suffix chrome")
    }
  }
}

private struct OmittedButtonStyle: ButtonStyle {
  func makeBody(configuration: ButtonStyleConfiguration) -> some View { Text("chrome only") }
}

private struct DecoratedDisclosureStyle: DisclosureGroupStyle {
  func makeBody(configuration: DisclosureGroupStyleConfiguration) -> some View {
    VStack {
      configuration.trigger {
        HStack {
          Text("disclosure chrome")
          configuration.label
          configuration.label
        }
      }
      configuration.content
      Text("footer chrome")
    }
  }
}

private struct StatefulLabelFixture: View {
  @State private var generation = 0
  var body: some View {
    VStack {
      Button("Advance") { generation += 1 }
      Button {
      } label: {
        HStack {
          Text("Generation")
          Text("\(generation)")
        }
      }.buttonStyle(DecoratedButtonStyle())
    }
  }
}

private struct LocalStateLabel: View {
  @State private var generation = 0
  var body: some View {
    Text("Local \(generation)").onTapGesture { generation += 1 }
  }
}

private struct RepeatedPairStyle: LabeledContentStyle {
  func makeBody(configuration: LabeledContentStyleConfiguration) -> some View {
    VStack {
      Text("Style chrome")
      configuration.label
      configuration.label
      configuration.content
      configuration.content
    }
  }
}

private struct OmittedPairStyle: LabeledContentStyle {
  func makeBody(configuration: LabeledContentStyleConfiguration) -> some View {
    Text("Visual abbreviation")
  }
}
