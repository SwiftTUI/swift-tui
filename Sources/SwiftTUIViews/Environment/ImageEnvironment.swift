import SwiftTUICore

private enum ImageResourceRootsKey: EnvironmentKey, UnattributedEnvironmentKey {
  static let defaultValue: [String] = []
}

package typealias ImageAssetResolver =
  @Sendable (ImageSource, [String], PixelSize) throws -> ResolvedImageAsset?

extension EnvironmentValues {
  public var imageResourceRoots: [String] {
    get { self[ImageResourceRootsKey.self] }
    set { self[ImageResourceRootsKey.self] = newValue }
  }
}
