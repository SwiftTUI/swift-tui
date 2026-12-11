import SwiftTUIRuntime
import Testing

@testable import SwiftTUIWASI

struct WASIRunnerTests {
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

  @Test("native execution without manifest mode reports an explicit error")
  func nativeExecutionWithoutManifestModeReportsError() {
    #if canImport(WASILibc)
      #expect(resolveWASITransportMode(environmentValue: { _ in nil }) == .surface)
    #else
      #expect(
        WASIRunnerError.nativeExecutionUnsupported.description.contains("manifest mode")
      )
    #endif
  }

  @Test("transport mode defaults to surface and keeps ANSI aliases explicit")
  func transportModeResolution() {
    #expect(resolveWASITransportMode(environmentValue: { _ in nil }) == .surface)
    #expect(resolveWASITransportMode(environmentValue: { _ in "surface" }) == .surface)
    #expect(resolveWASITransportMode(environmentValue: { _ in "ansi" }) == .ansi)
    #expect(resolveWASITransportMode(environmentValue: { _ in "terminal" }) == .ansi)
    #expect(resolveWASITransportMode(environmentValue: { _ in "xterm" }) == .ansi)
    #expect(resolveWASITransportMode(environmentValue: { _ in "ghostty-web" }) == .ansi)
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

  @Test("frame diagnostics parser rejects falsey values")
  func frameDiagnosticsParser() {
    #expect(wasiFrameDiagnosticsEnabled(environmentValue: { _ in nil }) == false)
    #expect(wasiFrameDiagnosticsEnabled(environmentValue: { _ in "" }) == false)
    #expect(wasiFrameDiagnosticsEnabled(environmentValue: { _ in "0" }) == false)
    #expect(wasiFrameDiagnosticsEnabled(environmentValue: { _ in "false" }) == false)
    #expect(wasiFrameDiagnosticsEnabled(environmentValue: { _ in " NO " }) == false)
    #expect(wasiFrameDiagnosticsEnabled(environmentValue: { _ in "off" }) == false)
    #expect(wasiFrameDiagnosticsEnabled(environmentValue: { _ in "none" }) == false)
    #expect(wasiFrameDiagnosticsEnabled(environmentValue: { _ in "1" }) == true)
    #expect(wasiFrameDiagnosticsEnabled(environmentValue: { _ in "yes" }) == true)
    #expect(
      wasiFrameDiagnosticsEnabled(environmentValue: { name in
        name == "SWIFTTUI_FRAME_DIAGNOSTICS" ? "0" : "1"
      }) == false)
    #expect(
      wasiFrameDiagnosticsEnabled(environmentValue: { name in
        name == "SWIFTTUI_DIAGNOSTICS" ? "1" : nil
      }) == true)
  }
}
