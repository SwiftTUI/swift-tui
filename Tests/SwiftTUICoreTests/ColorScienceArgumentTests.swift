import SwiftTUICore
import Testing

/// What the color-science types do with numbers that are no color.
@Suite("Invalid arguments of the color-science types")
struct ColorScienceArgumentTests {
  enum BadArgument: String, CaseIterable, Codable, Sendable {
    case vector, matrix, singularMatrix, xyz, lab, lch, oklab, oklch
    case chromaticity, negativeChromaticity, unnamedWhite, whiteOutsideDiagram
    case unnamedProfile, gammaProfile, flatProfile, overflowingAdaptation

    func use() {
      let white = ReferenceWhite.d65
      switch self {
      case .vector: _ = Vector3(x: .nan, y: 0, z: 0)
      case .matrix:
        _ = Matrix3x3(
          m11: .infinity, m12: 0, m13: 0, m21: 0, m22: 1, m23: 0, m31: 0, m32: 0, m33: 1)
      case .singularMatrix:
        _ = Matrix3x3(
          m11: 0, m12: 0, m13: 0, m21: 0, m22: 0, m23: 0, m31: 0, m32: 0, m33: 0
        ).inverted()
      case .xyz: _ = XYZColor(x: .nan, y: 0, z: 0, whitePoint: white)
      case .lab: _ = LabColor(l: .nan, a: 0, b: 0, whitePoint: white)
      case .lch: _ = LChColor(l: .nan, c: 0, h: 0, whitePoint: white)
      case .oklab: _ = OklabColor(l: .nan, a: 0, b: 0)
      case .oklch: _ = OklchColor(l: .nan, c: 0, h: 0)
      case .chromaticity: _ = Chromaticity(x: .nan, y: 0.3)
      case .negativeChromaticity: _ = Chromaticity(x: 0.3, y: 0)
      case .unnamedWhite: _ = ReferenceWhite(name: " ", x: 0.3, y: 0.3)
      case .whiteOutsideDiagram: _ = ReferenceWhite(name: "w", x: 0.9, y: 0.9)
      case .unnamedProfile:
        _ = RGBColorProfile(
          name: " ", primaries: RGBColorProfile.sRGB.primaries, whitePoint: white,
          transferFunction: .linear)
      case .gammaProfile:
        _ = RGBColorProfile(
          name: "gamma", primaries: RGBColorProfile.sRGB.primaries, whitePoint: white,
          transferFunction: .gamma(0))
      case .flatProfile:
        let point = Chromaticity(x: 0.3, y: 0.3)
        _ = RGBColorProfile(
          name: "flat", primaries: RGBPrimaries(red: point, green: point, blue: point),
          whitePoint: white, transferFunction: .linear)
      case .overflowingAdaptation:
        let huge = Double.greatestFiniteMagnitude
        _ = adapt(XYZColor(x: huge, y: huge, z: huge, whitePoint: white), to: .d50)
      }
    }
  }

  @Test("numbers that are no color end the process", arguments: BadArgument.allCases)
  func traps(_ argument: BadArgument) async {
    await #expect(processExitsWith: .failure) { [argument] in argument.use() }
  }
}
