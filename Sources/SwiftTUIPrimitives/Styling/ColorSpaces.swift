#if canImport(Darwin)
  internal import Darwin  // macOS, iOS, tvOS, watchOS
#elseif canImport(Glibc)
  internal import Glibc  // Linux, some older Wasm
#elseif canImport(Android)
  internal import Android
#elseif canImport(WASILibc)
  internal import WASILibc  // WebAssembly (WASI)
#elseif canImport(ucrt)
  internal import ucrt  // Windows
#endif

// MARK: - Science types

public struct XYZColor: Hashable, Sendable, Codable {
  public let x: Double
  public let y: Double
  public let z: Double
  public let whitePoint: ReferenceWhite

  /// - Throws: ``ColorError/nonFiniteComponent(_:)``
  public init(x: Double, y: Double, z: Double, whitePoint: ReferenceWhite) throws(ColorError) {
    try _PrismNumeric.requireFinite("XYZColor", x, y, z)
    self.init(uncheckedX: x, y: y, z: z, whitePoint: whitePoint)
  }

  init(uncheckedX x: Double, y: Double, z: Double, whitePoint: ReferenceWhite) {
    self.x = x
    self.y = y
    self.z = z
    self.whitePoint = whitePoint
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    try self.init(
      x: try c.decode(Double.self, forKey: .x),
      y: try c.decode(Double.self, forKey: .y),
      z: try c.decode(Double.self, forKey: .z),
      whitePoint: try c.decode(ReferenceWhite.self, forKey: .whitePoint)
    )
  }
}

public struct LabColor: Hashable, Sendable, Codable {
  public let l: Double
  public let a: Double
  public let b: Double
  public let whitePoint: ReferenceWhite

  /// - Throws: ``ColorError/nonFiniteComponent(_:)``
  public init(l: Double, a: Double, b: Double, whitePoint: ReferenceWhite) throws(ColorError) {
    try _PrismNumeric.requireFinite("LabColor", l, a, b)
    self.init(uncheckedL: l, a: a, b: b, whitePoint: whitePoint)
  }

  init(uncheckedL l: Double, a: Double, b: Double, whitePoint: ReferenceWhite) {
    self.l = l
    self.a = a
    self.b = b
    self.whitePoint = whitePoint
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    try self.init(
      l: try c.decode(Double.self, forKey: .l),
      a: try c.decode(Double.self, forKey: .a),
      b: try c.decode(Double.self, forKey: .b),
      whitePoint: try c.decode(ReferenceWhite.self, forKey: .whitePoint)
    )
  }
}

public struct LChColor: Hashable, Sendable, Codable {
  public let l: Double
  public let c: Double
  public let h: Double
  public let whitePoint: ReferenceWhite

  /// - Throws: ``ColorError/nonFiniteComponent(_:)``
  public init(l: Double, c: Double, h: Double, whitePoint: ReferenceWhite) throws(ColorError) {
    try _PrismNumeric.requireFinite("LChColor", l, c, h)
    self.init(uncheckedL: l, c: c, h: h, whitePoint: whitePoint)
  }

  init(uncheckedL l: Double, c: Double, h: Double, whitePoint: ReferenceWhite) {
    self.l = l
    self.c = c
    self.h = _PrismNumeric.wrapDegrees(h)
    self.whitePoint = whitePoint
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    try self.init(
      l: try c.decode(Double.self, forKey: .l),
      c: try c.decode(Double.self, forKey: .c),
      h: try c.decode(Double.self, forKey: .h),
      whitePoint: try c.decode(ReferenceWhite.self, forKey: .whitePoint)
    )
  }
}

public struct OklabColor: Hashable, Sendable, Codable {
  public let l: Double
  public let a: Double
  public let b: Double

  /// - Throws: ``ColorError/nonFiniteComponent(_:)``
  public init(l: Double, a: Double, b: Double) throws(ColorError) {
    try _PrismNumeric.requireFinite("OklabColor", l, a, b)
    self.init(uncheckedL: l, a: a, b: b)
  }

  package init(uncheckedL l: Double, a: Double, b: Double) {
    self.l = l
    self.a = a
    self.b = b
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    try self.init(
      l: try c.decode(Double.self, forKey: .l),
      a: try c.decode(Double.self, forKey: .a),
      b: try c.decode(Double.self, forKey: .b)
    )
  }
}

public struct OklchColor: Hashable, Sendable, Codable {
  public let l: Double
  public let c: Double
  public let h: Double

  /// - Throws: ``ColorError/nonFiniteComponent(_:)``
  public init(l: Double, c: Double, h: Double) throws(ColorError) {
    try _PrismNumeric.requireFinite("OklchColor", l, c, h)
    self.init(uncheckedL: l, c: c, h: h)
  }

  init(uncheckedL l: Double, c: Double, h: Double) {
    self.l = l
    self.c = c
    self.h = _PrismNumeric.wrapDegrees(h)
  }

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    try self.init(
      l: try c.decode(Double.self, forKey: .l),
      c: try c.decode(Double.self, forKey: .c),
      h: try c.decode(Double.self, forKey: .h)
    )
  }
}

// MARK: - Matrix generation and adaptation

internal func _chromaticityToXYZ(_ c: Chromaticity) -> Vector3 {
  Vector3(uncheckedX: c.x / c.y, y: 1.0, z: (1.0 - c.x - c.y) / c.y)
}

internal func _makeRGBToXYZMatrix(primaries: RGBPrimaries, whitePoint: ReferenceWhite) -> Matrix3x3
{
  let r = _chromaticityToXYZ(primaries.red)
  let g = _chromaticityToXYZ(primaries.green)
  let b = _chromaticityToXYZ(primaries.blue)
  let m = Matrix3x3(
    uncheckedM11: r.x, m12: g.x, m13: b.x,
    m21: r.y, m22: g.y, m23: b.y,
    m31: r.z, m32: g.z, m33: b.z
  )
  let whiteXYZ = whitePoint.xyz
  let s = m.uncheckedInverse * Vector3(uncheckedX: whiteXYZ.x, y: whiteXYZ.y, z: whiteXYZ.z)
  return Matrix3x3(
    uncheckedM11: m.m11 * s.x, m12: m.m12 * s.y, m13: m.m13 * s.z,
    m21: m.m21 * s.x, m22: m.m22 * s.y, m23: m.m23 * s.z,
    m31: m.m31 * s.x, m32: m.m32 * s.y, m33: m.m33 * s.z
  )
}

internal func _adaptationMatrix(_ method: ChromaticAdaptationMethod) -> Matrix3x3 {
  switch method {
  case .bradford:
    return Matrix3x3(
      uncheckedM11: 0.8951, m12: 0.2664, m13: -0.1614,
      m21: -0.7502, m22: 1.7135, m23: 0.0367,
      m31: 0.0389, m32: -0.0685, m33: 1.0296
    )
  case .cat02:
    return Matrix3x3(
      uncheckedM11: 0.7328, m12: 0.4296, m13: -0.1624,
      m21: -0.7036, m22: 1.6975, m23: 0.0061,
      m31: 0.0030, m32: 0.0136, m33: 0.9834
    )
  }
}

/// Adapts a color to another reference white.
///
/// - Throws: ``ColorError/conversionFailure(_:)`` when the result is too large
///   for a `Double`.
public func adapt(
  _ xyz: XYZColor,
  to targetWhite: ReferenceWhite,
  method: ChromaticAdaptationMethod = .bradford
) throws(ColorError) -> XYZColor {
  let adapted = _adapt(xyz, to: targetWhite, method: method)
  guard adapted.x.isFinite, adapted.y.isFinite, adapted.z.isFinite else {
    throw .conversionFailure("the adapted color is not finite")
  }
  return adapted
}

internal func _adapt(
  _ xyz: XYZColor,
  to targetWhite: ReferenceWhite,
  method: ChromaticAdaptationMethod = .bradford
) -> XYZColor {
  if xyz.whitePoint == targetWhite { return xyz }
  let m = _adaptationMatrix(method)
  let mInv = m.uncheckedInverse
  let sourceCone =
    m * Vector3(uncheckedX: xyz.whitePoint.xyz.x, y: xyz.whitePoint.xyz.y, z: xyz.whitePoint.xyz.z)
  let targetCone =
    m * Vector3(uncheckedX: targetWhite.xyz.x, y: targetWhite.xyz.y, z: targetWhite.xyz.z)
  let scale = Matrix3x3(
    uncheckedM11: targetCone.x / sourceCone.x, m12: 0, m13: 0,
    m21: 0, m22: targetCone.y / sourceCone.y, m23: 0,
    m31: 0, m32: 0, m33: targetCone.z / sourceCone.z
  )
  let adapted = mInv * (scale * (m * Vector3(uncheckedX: xyz.x, y: xyz.y, z: xyz.z)))
  return XYZColor(uncheckedX: adapted.x, y: adapted.y, z: adapted.z, whitePoint: targetWhite)
}
