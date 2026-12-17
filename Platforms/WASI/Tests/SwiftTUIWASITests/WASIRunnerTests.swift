import SwiftTUIViews
import Testing

@_spi(Launch) @testable import SwiftTUICore
@_spi(Launch) @testable import SwiftTUIRuntime
@testable import SwiftTUIWASI

struct WASIRunnerTests {
  private struct TwoScenes: Scene {
    @SceneBuilder var body: some Scene {
      WindowGroup("Alpha", id: "alpha") { Text("alpha") }
      WindowGroup("Beta", id: "beta") { Text("beta") }
    }
  }

  @Test("WASI errors retain released Hashable conformance with scene payloads")
  func releasedHashableConformance() {
    let errors: Set<WASIRunnerError> = [
      .nativeExecutionUnsupported, .nativeExecutionUnsupported,
      .sceneNotFound("alpha"), .sceneNotFound("alpha"), .sceneNotFound("beta"),
    ]
    #expect(errors.count == 3)
  }

  @Test("native manifest selects the explicit second scene and derives legacy flags")
  func manifestExplicitDefault() throws {
    let scenes = [
      SceneDescriptor(id: "alpha", title: "Alpha", isDefault: true),
      SceneDescriptor(id: "beta", title: "Beta", isDefault: false),
    ]
    let manifest = try wasiManifest(scenes: scenes, selector: "beta")
    #expect(manifest.defaultSceneID == "beta")
    #expect(manifest.scenes.map(\.isDefault) == [false, true])
    #expect(try wasiManifest(scenes: [], selector: nil).defaultSceneID == nil)
    #expect(throws: WASIRunnerError.sceneNotFound("missing")) {
      try wasiManifest(scenes: scenes, selector: "missing")
    }
  }

  @MainActor
  @Test("a scene selector that names no scene is an error, as it is in manifest mode")
  func sceneSelector() throws {
    let selections = collectWindowSceneSelections(from: TwoScenes())
    #expect(try wasiSelection(from: selections, selector: nil).identifier == "alpha")
    #expect(try wasiSelection(from: selections, selector: "beta").identifier == "beta")
    #expect(throws: WASIRunnerError.sceneNotFound("missing")) {
      try wasiSelection(from: selections, selector: "missing")
    }
  }

  @Test("each value of the page's environment that has no meaning is one issue")
  func environmentIssues() {
    let environment = [
      "SWIFTTUI_HOST_WIRE_DELTA": "maybe", "SWIFTTUI_COLUMNS": "80", "SWIFTTUI_ROWS": "many",
      "SWIFTTUI_HOST_WIRE_RELATIVE_ACCESSIBILITY_PATHS": "maybe",
      "SWIFTTUI_HOST_WIRE_EDITING_CONVENTION": "terminal",
      "SWIFTTUI_HOST_WIRE_EDITING_INPUT_V2": "sometimes",
      "SWIFTTUI_RENDER_STYLE": "%%%", "SWIFTTUI_TRACE": "nonsense", "COLUMNS": "wide",
    ]
    let issues = wasiEnvironmentIssues { environment[$0] }
    #expect(issues.allSatisfy { $0.typedCode == .Configuration.unrecognizedValue })
    #expect(
      Set(issues.map(\.reason)) == [
        .init(SwiftTUIEnvironmentVariable.hostWireDelta), .init(SwiftTUIEnvironmentVariable.rows),
        .init(SwiftTUIEnvironmentVariable.hostWireRelativeAccessibilityPaths),
        .init(SwiftTUIEnvironmentVariable.hostWireEditingConvention),
        .init(SwiftTUIEnvironmentVariable.hostWireEditingInputV2),
        .init(SwiftTUIEnvironmentVariable.renderStyle), .init(SwiftTUIEnvironmentVariable.trace),
      ])
    #expect(wasiEnvironmentIssues { _ in nil }.isEmpty)
    #expect(wasiEnvironmentIssues { _ in "" }.isEmpty)
  }

  @Test("WASI declares the convention at startup and cannot select a terminal convention")
  func editingConvention() {
    for token in ["apple", "desktop", "unknownBrowser", "terminal", "unrecognized"] {
      let settings = [
        "SWIFTTUI_HOST_WIRE_EDITING_INPUT_V2": "1",
        "SWIFTTUI_HOST_WIRE_EDITING_CONVENTION": token,
      ]
      let capabilities = wasiHostWireCapabilities { settings[$0] }
      #expect(capabilities.editingInputV2)
      #expect(capabilities.negotiatedEncodingState().editingInputV2Enabled)
      #expect(
        capabilities.editingConvention.rawValue
          == (token == "apple" || token == "desktop" ? token : "unknownBrowser"))
    }
  }

  @Test("native execution without manifest mode reports an explicit error")
  func nativeExecutionWithoutManifestModeReportsError() {
    #expect(WASIRunnerError.nativeExecutionUnsupported.description.contains("manifest mode"))
  }

  @Test("the host wire is the transport of a page that names surface or nothing")
  func hostWireTransportIsAccepted() throws {
    for name in [nil, "", "surface", "Surface"] {
      try validateWASITransport { variable in
        #expect(variable == "SWIFTTUI_TRANSPORT")
        return name
      }
    }
  }

  @Test(
    "a page that names another transport gets an error that names it",
    arguments: ["ansi", "terminal", "xterm", "ghostty-web", "canvas"])
  func anotherTransportIsRefused(name: String) {
    #expect(throws: WASIRunnerError.transportUnsupported(name)) {
      try validateWASITransport { _ in name }
    }
    let description = WASIRunnerError.transportUnsupported(name).description
    #expect(description.hasPrefix("wasi.transport.unsupported: "))
    #expect(description.contains(name))
  }

  @Test("surface delta parser enables only explicit truthy values")
  func surfaceDeltaParser() {
    #expect(wasiHostWireDeltaEnabled(environmentValue: { _ in nil }) == false)
    #expect(wasiHostWireDeltaEnabled(environmentValue: { _ in "1" }) == true)
    #expect(wasiHostWireDeltaEnabled(environmentValue: { _ in "true" }) == true)
    #expect(wasiHostWireDeltaEnabled(environmentValue: { _ in "yes" }) == true)
    #expect(wasiHostWireDeltaEnabled(environmentValue: { _ in "on" }) == true)
    #expect(wasiHostWireDeltaEnabled(environmentValue: { _ in "0" }) == false)
    #expect(wasiHostWireDeltaEnabled(environmentValue: { _ in "false" }) == false)
    #expect(wasiHostWireDeltaEnabled(environmentValue: { _ in "off" }) == false)
  }

  @Test("env capability resolution: absence means today's defaults")
  func wireCapabilitiesResolution() {
    #expect(
      wasiHostWireCapabilities(environmentValue: { _ in nil })
        == HostWireCapabilities()
    )
    #expect(
      wasiHostWireCapabilities(environmentValue: { name in
        name == "SWIFTTUI_HOST_WIRE_STYLE_APPEND" ? "1" : nil
      }).styleAppend)
    // Delta frames can also be negotiated independently.
    #expect(
      wasiHostWireCapabilities(environmentValue: { name in
        name == "SWIFTTUI_HOST_WIRE_DELTA" ? "1" : nil
      })
        == HostWireCapabilities(acceptsDeltaFrames: true)
    )
  }

  @Test("WASI negotiates relative accessibility paths only for a truthy environment value")
  func relativeAccessibilityPaths() {
    let key = "SWIFTTUI_HOST_WIRE_RELATIVE_ACCESSIBILITY_PATHS"
    for value in ["1", "true", " YES ", "on"] {
      let capabilities = wasiHostWireCapabilities { $0 == key ? value : nil }
      #expect(capabilities == HostWireCapabilities(relativeAccessibilityPaths: true))
      #expect(wasiEnvironmentIssues { $0 == key ? value : nil }.isEmpty)
    }
    for value in ["", "0", "false", "off", "maybe"] {
      let capabilities = wasiHostWireCapabilities { $0 == key ? value : nil }
      #expect(capabilities == HostWireCapabilities())
    }
  }

  @Test("the retired version-ceiling key is inert")
  func retiredVersionCeilingKeyIsInert() {
    // This pins the resolution of a real defect rather than a hypothetical.
    // SWIFTTUI_SURFACE_MAX_VERSION used to overwrite a declared ceiling while
    // the transport took its delta switch from a second, independently
    // resolved env read — so this exact pairing declared a ceiling without
    // deltas and then emitted delta records into it. The ceiling is gone and the
    // transport has only one answer to take, so the key now does nothing.
    let withCeiling = wasiHostWireCapabilities(environmentValue: { name in
      switch name {
      case "SWIFTTUI_HOST_WIRE_DELTA": "1"
      case "SWIFTTUI_SURFACE_MAX_VERSION": "2"
      default: nil
      }
    })
    #expect(withCeiling == HostWireCapabilities(acceptsDeltaFrames: true))

    let ceilingAlone = wasiHostWireCapabilities(environmentValue: { name in
      name == "SWIFTTUI_SURFACE_MAX_VERSION" ? " 3 " : nil
    })
    #expect(ceilingAlone == HostWireCapabilities())
  }

  @Test("SWIFTTUI_TRACE=frame-diagnostics sends the frame diagnostics table to the page")
  func frameDiagnosticsSwitch() {
    func isEnabled(_ trace: String?) -> Bool {
      wasiFrameDiagnosticsEnabled { $0 == "SWIFTTUI_TRACE" ? trace : "1" }
    }
    #expect(isEnabled("frame-diagnostics"))
    #expect(isEnabled("memo@8,frame-diagnostics"))
    #expect(!isEnabled("frames"))
    #expect(!isEnabled(nil))
    #expect(!isEnabled(""))
  }
}
