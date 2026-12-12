import SwiftTUICore

#if canImport(SwiftTUIVendorPNG)
  import SwiftTUIVendorPNG
#endif

#if canImport(SwiftTUIVendorJPEG)
  import SwiftTUIVendorJPEG
#endif

#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Android)
  import Android
#elseif canImport(WASILibc)
  import WASILibc
#elseif canImport(ucrt)
  import CRT
#endif

// Internal (not file-private) so the sampled-hash contract below is
// directly testable: forced bucket collisions must stay separable by `==`.
struct ImageLookupKey: Sendable {
  var source: ImageSource
  var resourceRoots: [String]
  var cellPixelSize: PixelSize
  var contentID: ImageContentOwnerID? = nil
}

/// Entry-count + byte cost for the repository's decode/resolution caches.
private struct ImageAssetCacheCost: BoundedLRUCost {
  var entryCount: Int
  var byteCount: Int

  static let zero = ImageAssetCacheCost(entryCount: 0, byteCount: 0)

  static func + (lhs: Self, rhs: Self) -> Self {
    Self(entryCount: lhs.entryCount + rhs.entryCount, byteCount: lhs.byteCount + rhs.byteCount)
  }

  static func - (lhs: Self, rhs: Self) -> Self {
    Self(entryCount: lhs.entryCount - rhs.entryCount, byteCount: lhs.byteCount - rhs.byteCount)
  }

  func violates(_ policy: ImageAssetCachePolicy) -> Bool {
    entryCount > policy.maxEntries || byteCount > policy.maxBytes
  }
}

struct ImageAssetCachePolicy: Sendable {
  var maxEntries: Int
  var maxBytes: Int

  static let resolutionDefault = Self(
    maxEntries: 512,
    maxBytes: 128 * 1_024 * 1_024
  )

  static let decodedDefault = Self(
    maxEntries: 64,
    maxBytes: 128 * 1_024 * 1_024
  )
}

extension ImageLookupKey: Hashable {
  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.source == rhs.source
      && lhs.contentID == rhs.contentID
      && lhs.resourceRoots == rhs.resourceRoots
      && lhs.cellPixelSize.width == rhs.cellPixelSize.width
      && lhs.cellPixelSize.height == rhs.cellPixelSize.height
  }

  func hash(into hasher: inout Hasher) {
    switch source {
    case .data(let bytes):
      // Hashing the full payload on every lookup dominates animated-image
      // resolve cost (F153): the repository re-hashes the same PNG bytes per
      // tick even on cache hits. Sample the buffer instead — `==` above
      // stays byte-exact, so same-shaped payloads can only cost a bucket
      // collision, never a wrong hit. (Equal sources sample identically, so
      // the equal-implies-equal-hash contract holds.)
      hasher.combine(0x6461_7461)  // 'data' — keeps the case discriminated
      hasher.combine(bytes.count)
      let sampleCount = 64
      if bytes.count <= sampleCount * 2 {
        hasher.combine(bytes)
      } else {
        for offset in 0..<sampleCount {
          hasher.combine(bytes[offset])
          hasher.combine(bytes[bytes.count - 1 - offset])
        }
      }
    case .path, .fileURL:
      hasher.combine(source)
    }
    hasher.combine(resourceRoots)
    hasher.combine(contentID)
    hasher.combine(cellPixelSize.width)
    hasher.combine(cellPixelSize.height)
  }
}

#if canImport(SwiftTUIVendorPNG)
  private struct InMemoryPNGSource: PNG.BytestreamSource {
    private let buffer: [UInt8]
    private var index = 0

    init(
      _ buffer: [UInt8]
    ) {
      self.buffer = buffer
    }

    mutating func read(
      count: Int
    ) -> [UInt8]? {
      guard count >= 0, index + count <= buffer.count else {
        return nil
      }
      let chunk = Array(buffer[index..<(index + count)])
      index += count
      return chunk
    }
  }
#endif

#if canImport(SwiftTUIVendorJPEG)
  private struct InMemoryJPEGSource: JPEG.BytestreamSource {
    private let buffer: [UInt8]
    private var index = 0

    init(
      _ buffer: [UInt8]
    ) {
      self.buffer = buffer
    }

    mutating func read(
      count: Int
    ) -> [UInt8]? {
      guard count >= 0, index + count <= buffer.count else {
        return nil
      }
      let chunk = Array(buffer[index..<(index + count)])
      index += count
      return chunk
    }
  }
#endif

/// Returns `true` if `bytes` begins with the JPEG SOI marker (`FF D8 FF`).
private func isJPEGBytes(_ bytes: [UInt8]) -> Bool {
  bytes.count >= 3 && bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF
}

/// Returns `true` if `bytes` begins with the PNG signature
/// (`89 50 4E 47 0D 0A 1A 0A`).
private func isPNGBytes(_ bytes: [UInt8]) -> Bool {
  bytes.count >= 8
    && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47
    && bytes[4] == 0x0D && bytes[5] == 0x0A && bytes[6] == 0x1A && bytes[7] == 0x0A
}

final class ImageAssetRepository: Sendable {
  private enum DecodedKey: Hashable, Sendable {
    case content(ImageContentOwnerID)
    case named(String)
  }
  // Both caches live for the process (`sharedImageAssetRepository`), so without a
  // bound a long session that views many distinct images grows them without
  // limit (and leaks across tests sharing the singleton). F52 moved them onto
  // the shared generational-LRU ``BoundedLRUCache`` (recency-ordered, O(1)
  // eviction). Both caches are entry- and byte-bounded: resolution entries can
  // retain encoded payloads in both their lookup key and normalized reference,
  // while decoded entries retain encoded bytes plus RGBA pixels.

  private struct Storage {
    var resolutions = BoundedLRUCache<ImageLookupKey, ResolvedImageAsset, ImageAssetCacheCost>()
    var decodedImages = BoundedLRUCache<DecodedKey, DecodedImage, ImageAssetCacheCost>()
  }

  private let resolutionPolicy: ImageAssetCachePolicy
  private let decodedPolicy: ImageAssetCachePolicy
  let contents: ImageContentRepository
  private let storage = PlatformLock(uncheckedState: Storage())

  init(
    resolutionCachePolicy: ImageAssetCachePolicy = .resolutionDefault,
    decodedCachePolicy: ImageAssetCachePolicy = .decodedDefault,
    contentRepository: ImageContentRepository = .shared
  ) {
    resolutionPolicy = resolutionCachePolicy
    decodedPolicy = decodedCachePolicy
    contents = contentRepository
  }

  func resolver() -> ImageAssetResolver {
    { [weak self] source, resourceRoots, cellPixelSize in
      try self?.resolveThrowing(
        source,
        resourceRoots: resourceRoots,
        cellPixelSize: cellPixelSize
      )
    }
  }

  func resolve(
    _ source: ImageSource,
    resourceRoots: [String],
    cellPixelSize: PixelSize
  ) -> ResolvedImageAsset? {
    // recovery-reported: image.unresolvedSource, by the image that has no asset.
    try? resolveThrowing(source, resourceRoots: resourceRoots, cellPixelSize: cellPixelSize)
  }

  private func resolveThrowing(
    _ source: ImageSource, resourceRoots: [String], cellPixelSize: PixelSize
  ) throws -> ResolvedImageAsset? {
    guard let reference = resolvedReference(for: source, resourceRoots: resourceRoots),
      let content = contents.content(for: reference)
    else { return nil }
    let lookupKey = ImageLookupKey(
      source: source,
      resourceRoots: resourceRoots,
      cellPixelSize: cellPixelSize,
      contentID: content.ownerID
    )

    if let cached = storage.withLockUnchecked({ $0.resolutions.recordAccess(lookupKey) }) {
      return cached
    }

    guard let image = try decodedImageThrowing(for: content)
    else {
      return nil
    }

    let resolved = ResolvedImageAsset(
      reference: reference,
      pixelSize: image.pixelSize,
      intrinsicCellSize: intrinsicCellSize(
        pixelSize: image.pixelSize,
        cellPixelSize: cellPixelSize
      ),
      cellPixelSize: cellPixelSize
    )

    if let byteCount = resolutionCacheByteCount(lookupKey, resolved) {
      let cost = ImageAssetCacheCost(entryCount: 1, byteCount: byteCount)
      if !cost.violates(resolutionPolicy) {
        storage.withLockUnchecked { storage in
          storage.resolutions.upsert(
            lookupKey,
            value: resolved,
            cost: cost,
            policy: resolutionPolicy
          )
        }
      }
    }
    return resolved
  }

  func decodedImage(
    for reference: ImageAssetReference
  ) -> DecodedImage? {
    if case .namedResource(let name) = reference {
      return storage.withLockUnchecked { $0.decodedImages.recordAccess(.named(name)) }
    }
    guard let content = contents.content(for: reference) else { return nil }
    return decodedImage(for: content)
  }

  func decodedImage(for content: ImageContent) -> DecodedImage? {
    // recovery-reported: image.unresolvedSource, when the image resolved its asset.
    try? decodedImageThrowing(for: content)
  }

  private func decodedImageThrowing(for content: ImageContent) throws -> DecodedImage? {
    let key = DecodedKey.content(content.ownerID)
    if let cached = storage.withLockUnchecked({ $0.decodedImages.recordAccess(key) }) {
      return cached
    }

    guard let decoded = try decodeImageBytes(content.bytes) else {
      return nil
    }

    storeDecodedImage(decoded, key: key)
    return decoded
  }

  /// Stores a decoded image when its dimensions and retained byte cost are
  /// valid and fit the configured cache policy. Oversized images may still be
  /// rendered by the caller, but never make this process-lived cache exceed
  /// its hard bound.
  @discardableResult
  func storeDecodedImage(
    _ decoded: DecodedImage,
    for reference: ImageAssetReference
  ) -> Bool {
    guard let key = decodedKey(for: reference) else { return false }
    return storeDecodedImage(decoded, key: key)
  }

  @discardableResult
  private func storeDecodedImage(_ decoded: DecodedImage, key: DecodedKey) -> Bool {
    guard let byteCount = decodedImageCacheByteCount(decoded) else {
      return false
    }

    let cost = ImageAssetCacheCost(entryCount: 1, byteCount: byteCount)
    guard !cost.violates(decodedPolicy) else {
      return false
    }

    storage.withLockUnchecked { storage in
      storage.decodedImages.upsert(
        key,
        value: decoded,
        cost: cost,
        policy: decodedPolicy
      )
    }
    return true
  }

  private func decodedKey(for reference: ImageAssetReference) -> DecodedKey? {
    if case .namedResource(let name) = reference { return .named(name) }
    return contents.content(for: reference).map { .content($0.ownerID) }
  }

  private func resolvedReference(
    for source: ImageSource,
    resourceRoots: [String]
  ) -> ImageAssetReference? {
    switch source {
    case .path(let name):
      guard !name.utf8.contains(0) else { return nil }
      if isAbsoluteImagePath(name) {
        return .filePath(name)
      }
      for root in resourceRoots {
        let candidate = joinedPath(root: root, component: name)
        if fileExists(at: candidate) {
          return .filePath(candidate)
        }
      }
      return nil
    case .fileURL(let value):
      return parseFileURL(value).map(ImageAssetReference.filePath)
    case .data(let bytes):
      return .embeddedImage(bytes)
    }
  }

  /// Decodes a raster image from its bytes, dispatching by magic bytes
  /// between PNG (89 50 4E 47…) and JPEG (FF D8 FF…). Unknown formats return
  /// nil; recognized formats retain their decoder's actionable failure.
  private func decodeImageBytes(_ bytes: [UInt8]) throws -> DecodedImage? {
    if isJPEGBytes(bytes) {
      #if canImport(SwiftTUIVendorJPEG)
        var source = InMemoryJPEGSource(bytes)
        let image = try JPEG.Image.decompress(stream: &source)
        let pixels = image.unpack(as: JPEG.RGBA<UInt8>.self).map(RGBAImagePixel.init)
        return DecodedImage(
          encodedBytes: bytes,
          encodedFormat: .jpeg,
          pixelSize: .init(width: image.size.x, height: image.size.y),
          pixels: pixels
        )
      #else
        return nil
      #endif
    }
    if isPNGBytes(bytes) {
      #if canImport(SwiftTUIVendorPNG)
        var source = InMemoryPNGSource(bytes)
        let image = try PNG.Image.decompress(stream: &source)
        let pixels = image.unpack(as: PNG.RGBA<UInt8>.self).map(RGBAImagePixel.init)
        return DecodedImage(
          encodedBytes: bytes,
          encodedFormat: .png,
          pixelSize: .init(width: image.size.x, height: image.size.y),
          pixels: pixels
        )
      #else
        return nil
      #endif
    }
    return nil
  }

  func occupancy() -> (
    resolutionCount: Int,
    decodedCount: Int,
    resolutionApproxBytes: Int,
    decodedApproxBytes: Int,
    approxBytes: Int
  ) {
    storage.withLockUnchecked { storage in
      let resolutionBytes = storage.resolutions.totalCost.byteCount
      let decodedBytes = storage.decodedImages.totalCost.byteCount
      let (totalBytes, overflow) = resolutionBytes.addingReportingOverflow(decodedBytes)
      return (
        storage.resolutions.count,
        storage.decodedImages.count,
        resolutionBytes,
        decodedBytes,
        overflow ? .max : totalBytes
      )
    }
  }

  private func intrinsicCellSize(
    pixelSize: PixelSize,
    cellPixelSize: PixelSize
  ) -> CellSize {
    guard pixelSize.width > 0, pixelSize.height > 0 else {
      return .zero
    }

    let cellWidth = max(1, cellPixelSize.width)
    let cellHeight = max(1, cellPixelSize.height)

    return .init(
      width: max(1, (pixelSize.width + cellWidth - 1) / cellWidth),
      height: max(1, (pixelSize.height + cellHeight - 1) / cellHeight)
    )
  }
}

private func resolutionCacheByteCount(
  _ lookupKey: ImageLookupKey,
  _ resolved: ResolvedImageAsset
) -> Int? {
  var retainedBytes = 0

  func add(_ byteCount: Int) -> Bool {
    let (result, overflow) = retainedBytes.addingReportingOverflow(byteCount)
    guard !overflow else {
      return false
    }
    retainedBytes = result
    return true
  }

  switch lookupKey.source {
  case .path(let value), .fileURL(let value):
    guard add(value.utf8.count) else {
      return nil
    }
  case .data(let bytes):
    guard add(bytes.count) else {
      return nil
    }
  }

  for root in lookupKey.resourceRoots {
    guard add(root.utf8.count) else {
      return nil
    }
  }

  switch resolved.reference {
  case .namedResource(let value), .filePath(let value):
    guard add(value.utf8.count) else {
      return nil
    }
  case .embeddedImage(let bytes):
    guard add(bytes.count) else {
      return nil
    }
  }

  return retainedBytes
}

private func decodedImageCacheByteCount(
  _ decoded: DecodedImage
) -> Int? {
  let width = decoded.pixelSize.width
  let height = decoded.pixelSize.height
  guard width > 0, height > 0 else {
    return nil
  }

  let (pixelCount, pixelCountOverflow) = width.multipliedReportingOverflow(by: height)
  guard !pixelCountOverflow, pixelCount == decoded.pixels.count else {
    return nil
  }

  let (pixelBytes, pixelBytesOverflow) = pixelCount.multipliedReportingOverflow(
    by: MemoryLayout<RGBAImagePixel>.stride
  )
  guard !pixelBytesOverflow else {
    return nil
  }

  let (retainedBytes, retainedBytesOverflow) = decoded.encodedBytes.count.addingReportingOverflow(
    pixelBytes
  )
  guard !retainedBytesOverflow else {
    return nil
  }
  return retainedBytes
}

let sharedImageAssetRepository: ImageAssetRepository = {
  let repo = ImageAssetRepository()
  // Only the shared repository is counted; per-test instances never register,
  // so the occupancy signal tracks the real process-lived decode cache.
  MemoryMetricRegistry.shared.registerPermanent(
    ClosureMemoryMetricProvider { [weak repo] in
      guard let repo else {
        return MemoryMetricSnapshot(name: "ImageAssetRepository.decodedImages", count: 0)
      }
      let occupancy = repo.occupancy()
      return MemoryMetricSnapshot(
        name: "ImageAssetRepository.decodedImages",
        count: occupancy.decodedCount,
        approxBytes: occupancy.decodedApproxBytes,
        detail: [
          "decodedImages": occupancy.decodedCount,
          "decodedApproxBytes": occupancy.decodedApproxBytes,
          "resolutions": occupancy.resolutionCount,
          "resolutionApproxBytes": occupancy.resolutionApproxBytes,
        ]
      )
    }
  )
  return repo
}()

private func joinedPath(
  root: String,
  component: String
) -> String {
  guard !root.isEmpty else {
    return component
  }
  if root.hasSuffix("/") {
    return root + component
  }
  return root + "/" + component
}

private func isAbsoluteImagePath(_ path: String) -> Bool {
  if path.hasPrefix("/") { return true }
  #if os(Windows)
    if path.hasPrefix("\\") { return true }
    let prefix = Array(path.unicodeScalars.prefix(3))
    return prefix.count == 3 && isASCIILetter(prefix[0]) && prefix[1] == ":"
      && (prefix[2] == "/" || prefix[2] == "\\")
  #else
    return false
  #endif
}

private func fileExists(
  at path: String
) -> Bool {
  let fileDescriptor = openReadOnlyFile(path)
  guard fileDescriptor >= 0 else {
    return false
  }
  closeFile(fileDescriptor)
  return true
}

func parseFileURL(
  _ rawValue: String
) -> String? {
  guard let pathComponent = localFileURLPathComponent(rawValue),
    let decoded = percentDecoded(pathComponent), !decoded.utf8.contains(0)
  else { return nil }
  #if os(Windows)
    // A file URL spells an absolute drive-lettered path as `/C:/…`; the
    // filesystem wants it without the leading slash (the CRT open path
    // accepts forward separators).
    let scalars = Array(decoded.unicodeScalars)
    if scalars.count >= 3, scalars[0] == "/", scalars[2] == ":",
      isASCIILetter(scalars[1])
    {
      return String(decoded.dropFirst())
    }
  #endif
  return decoded
}

// periphery:ignore - called only from the Windows drive-letter branches above
private func isASCIILetter(
  _ scalar: Unicode.Scalar
) -> Bool {
  ("A"..."Z").contains(scalar) || ("a"..."z").contains(scalar)
}

private func percentDecoded(
  _ rawValue: String
) -> String? {
  let scalars = Array(rawValue.unicodeScalars)
  var bytes: [UInt8] = []
  var index = 0

  while index < scalars.count {
    let scalar = scalars[index]
    if scalar == "%" {
      guard index + 2 < scalars.count,
        let high = hexNibble(scalars[index + 1]),
        let low = hexNibble(scalars[index + 2])
      else {
        return nil
      }
      bytes.append((high << 4) | low)
      index += 3
      continue
    }

    if scalar.value <= 0x7F {
      bytes.append(UInt8(scalar.value))
    } else {
      bytes.append(contentsOf: String(scalar).utf8)
    }
    index += 1
  }

  return String(validating: bytes, as: UTF8.self)
}

private func hexNibble(
  _ scalar: UnicodeScalar
) -> UInt8? {
  switch scalar.value {
  case 48...57:
    return UInt8(scalar.value - 48)
  case 65...70:
    return UInt8(scalar.value - 55)
  case 97...102:
    return UInt8(scalar.value - 87)
  default:
    return nil
  }
}

private func openReadOnlyFile(
  _ path: String
) -> Int32 {
  // Every source form crosses this C boundary, including raw path initializers.
  guard !path.utf8.contains(0) else { return -1 }
  return hostWireOpenRead(path)
}

private func closeFile(
  _ fileDescriptor: Int32
) {
  #if canImport(Darwin)
    _ = Darwin.close(fileDescriptor)
  #elseif canImport(Glibc)
    _ = Glibc.close(fileDescriptor)
  #elseif canImport(Android)
    _ = Android.close(fileDescriptor)
  #elseif canImport(WASILibc)
    _ = WASILibc.close(fileDescriptor)
  #elseif canImport(ucrt)
    _ = _close(fileDescriptor)
  #endif
}
