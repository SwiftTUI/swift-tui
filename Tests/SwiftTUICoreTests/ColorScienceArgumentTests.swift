import SwiftTUICore
import Testing

/// The color-science types are not views and draw nothing, so they throw.
@Suite("Invalid arguments of the color-science types")
struct ColorScienceArgumentTests {
  enum BadArgument: String, CaseIterable, Codable, Sendable {
    case vector, matrix, singularMatrix, xyz, lab, lch, oklab, oklch
    case chromaticity, negativeChromaticity, unnamedWhite, whiteOutsideDiagram
    case unnamedProfile, gammaProfile, flatProfile, overflowingAdaptation

    func use() throws(ColorError) {
      let white = ReferenceWhite.d65
      switch self {
      case .vector: _ = try Vector3(x: .nan, y: 0, z: 0)
      case .matrix:
        _ = try Matrix3x3(
          m11: .infinity, m12: 0, m13: 0, m21: 0, m22: 1, m23: 0, m31: 0, m32: 0, m33: 1)
      case .singularMatrix:
        _ = try Matrix3x3(
          m11: 0, m12: 0, m13: 0, m21: 0, m22: 0, m23: 0, m31: 0, m32: 0, m33: 0
        ).inverted()
      case .xyz: _ = try XYZColor(x: .nan, y: 0, z: 0, whitePoint: white)
      case .lab: _ = try LabColor(l: .nan, a: 0, b: 0, whitePoint: white)
      case .lch: _ = try LChColor(l: .nan, c: 0, h: 0, whitePoint: white)
      case .oklab: _ = try OklabColor(l: .nan, a: 0, b: 0)
      case .oklch: _ = try OklchColor(l: .nan, c: 0, h: 0)
      case .chromaticity: _ = try Chromaticity(x: .nan, y: 0.3)
      case .negativeChromaticity: _ = try Chromaticity(x: 0.3, y: 0)
      case .unnamedWhite: _ = try ReferenceWhite(name: " ", x: 0.3, y: 0.3)
      case .whiteOutsideDiagram: _ = try ReferenceWhite(name: "w", x: 0.9, y: 0.9)
      case .unnamedProfile:
        _ = try RGBColorProfile(
          name: " ", primaries: RGBColorProfile.sRGB.primaries, whitePoint: white,
          transferFunction: .linear)
      case .gammaProfile:
        _ = try RGBColorProfile(
          name: "gamma", primaries: RGBColorProfile.sRGB.primaries, whitePoint: white,
          transferFunction: .gamma(0))
      case .flatProfile:
        let point = try Chromaticity(x: 0.3, y: 0.3)
        _ = try RGBColorProfile(
          name: "flat", primaries: RGBPrimaries(red: point, green: point, blue: point),
          whitePoint: white, transferFunction: .linear)
      case .overflowingAdaptation:
        let huge = Double.greatestFiniteMagnitude
        _ = try adapt(XYZColor(x: huge, y: huge, z: huge, whitePoint: white), to: .d50)
      }
    }

    var isExpected: (ColorError) -> Bool {
      { error in
        switch (self, error) {
        case (.vector, .nonFiniteComponent), (.matrix, .nonFiniteComponent),
          (.xyz, .nonFiniteComponent), (.lab, .nonFiniteComponent), (.lch, .nonFiniteComponent),
          (.oklab, .nonFiniteComponent), (.oklch, .nonFiniteComponent),
          (.singularMatrix, .conversionFailure), (.overflowingAdaptation, .conversionFailure),
          (.chromaticity, .invalidChromaticity), (.negativeChromaticity, .invalidChromaticity),
          (.unnamedWhite, .invalidChromaticity), (.whiteOutsideDiagram, .invalidChromaticity),
          (.unnamedProfile, .invalidProfile), (.gammaProfile, .invalidProfile),
          (.flatProfile, .invalidProfile):
          true
        default: false
        }
      }
    }
  }

  @Test("numbers that are no color are an error", arguments: BadArgument.allCases)
  func refused(_ argument: BadArgument) {
    do {
      try argument.use()
      Issue.record("\(argument) was accepted")
    } catch {
      #expect(argument.isExpected(error), "\(error)")
    }
  }

  @Test("a transfer function takes any number")
  func transferFunctions() {
    for function in [TransferFunction.sRGB, .linear, .gamma(0), .gamma(.nan), .gamma(2.2)] {
      for value in [Double.nan, .infinity, -.infinity, -1, 0] {
        _ = function.encode(value)
        _ = function.decode(value)
      }
    }
    #expect(TransferFunction.linear.decode(.infinity) == .infinity)
  }
}
