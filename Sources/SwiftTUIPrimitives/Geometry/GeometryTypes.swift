import Synchronization

/// Horizontal and vertical spacing preferences for a view.
public struct Spacing: Equatable, Sendable {
  public var horizontal: Int?
  public var vertical: Int?

  public init(horizontal: Int? = nil, vertical: Int? = nil) {
    self.horizontal = horizontal
    self.vertical = vertical
  }

  public func merging(_ other: Self) -> Self {
    Self(
      horizontal: other.horizontal ?? horizontal,
      vertical: other.vertical ?? vertical
    )
  }
}

/// An edge of a rectangle.
public enum Edge: Int8, CaseIterable, Sendable {
  case top, leading, bottom, trailing

  /// An option set of edges.
  public struct Set: OptionSet, Sendable {
    public let rawValue: Int8

    public init(rawValue: Int8) {
      self.rawValue = rawValue
    }

    public static let top = Set(rawValue: 1 << 0)
    public static let leading = Set(rawValue: 1 << 1)
    public static let bottom = Set(rawValue: 1 << 2)
    public static let trailing = Set(rawValue: 1 << 3)

    public static let horizontal: Set = [.leading, .trailing]
    public static let vertical: Set = [.top, .bottom]
    public static let all: Set = [.top, .leading, .bottom, .trailing]

    public init(_ edge: Edge) {
      switch edge {
      case .top: self = .top
      case .leading: self = .leading
      case .bottom: self = .bottom
      case .trailing: self = .trailing
      }
    }
  }
}

/// Edge insets expressed in terminal cells.
public struct EdgeInsets: Equatable, Sendable {
  public var top: Int
  public var leading: Int
  public var bottom: Int
  public var trailing: Int

  public init(
    top: Int = 0,
    leading: Int = 0,
    bottom: Int = 0,
    trailing: Int = 0
  ) {
    self.top = top
    self.leading = leading
    self.bottom = bottom
    self.trailing = trailing
  }

  public init(all value: Int) {
    self.init(top: value, leading: value, bottom: value, trailing: value)
  }

  public init(horizontal: Int = 0, vertical: Int = 0) {
    self.init(top: vertical, leading: horizontal, bottom: vertical, trailing: horizontal)
  }

  /// The leading and trailing insets together, saturating at `Int.min` and
  /// `Int.max`.
  public var horizontal: Int {
    SaturatingConversion.adding(leading, trailing)
  }

  /// The top and bottom insets together, saturating at `Int.min` and
  /// `Int.max`.
  public var vertical: Int {
    SaturatingConversion.adding(top, bottom)
  }

  public static let zero = Self()

  public var isZero: Bool {
    top == 0 && leading == 0 && bottom == 0 && trailing == 0
  }

  public func value(for edge: Edge) -> Int {
    switch edge {
    case .top:
      top
    case .leading:
      leading
    case .bottom:
      bottom
    case .trailing:
      trailing
    }
  }

  public func masked(to edges: Edge.Set) -> Self {
    Self(
      top: edges.contains(.top) ? top : 0,
      leading: edges.contains(.leading) ? leading : 0,
      bottom: edges.contains(.bottom) ? bottom : 0,
      trailing: edges.contains(.trailing) ? trailing : 0
    )
  }

  public func zeroing(_ edges: Edge.Set) -> Self {
    Self(
      top: edges.contains(.top) ? 0 : top,
      leading: edges.contains(.leading) ? 0 : leading,
      bottom: edges.contains(.bottom) ? 0 : bottom,
      trailing: edges.contains(.trailing) ? 0 : trailing
    )
  }

  /// The edge-wise sum, each edge saturating at `Int.min` and `Int.max`.
  public func adding(_ other: Self) -> Self {
    Self(
      top: SaturatingConversion.adding(top, other.top),
      leading: SaturatingConversion.adding(leading, other.leading),
      bottom: SaturatingConversion.adding(bottom, other.bottom),
      trailing: SaturatingConversion.adding(trailing, other.trailing)
    )
  }

  /// These insets with `amount` added to each edge in `edges`, saturating at
  /// `Int.min` and `Int.max`.
  public func adding(
    _ amount: Int,
    to edges: Edge.Set
  ) -> Self {
    Self(
      top: SaturatingConversion.adding(top, edges.contains(.top) ? amount : 0),
      leading: SaturatingConversion.adding(leading, edges.contains(.leading) ? amount : 0),
      bottom: SaturatingConversion.adding(bottom, edges.contains(.bottom) ? amount : 0),
      trailing: SaturatingConversion.adding(trailing, edges.contains(.trailing) ? amount : 0)
    )
  }
}

/// A normalized point in a shape's bounds where `(0, 0)` is the
/// top-leading corner and `(1, 1)` is the bottom-trailing corner.
///
/// Gradient start and end points use this type for continuous unit coordinates.
/// ``Alignment`` identifies named layout slots through `AlignmentID`-keyed guides.
/// ``UnitPoint`` is a concrete `(x, y)` pair.
/// The animation pipeline can interpolate each element of the pair. The named static constants, such as
/// ``topLeading`` and ``center``, mirror the named ``Alignment`` constants.
/// Thus, most gradient call sites compile without changes.
public struct UnitPoint: Equatable, Hashable, Sendable {
  public var x: Double
  public var y: Double

  public init(x: Double, y: Double) {
    self.x = x
    self.y = y
  }

  public static let zero = UnitPoint(x: 0, y: 0)

  public static let topLeading = UnitPoint(x: 0, y: 0)
  public static let top = UnitPoint(x: 0.5, y: 0)
  public static let topTrailing = UnitPoint(x: 1, y: 0)

  public static let leading = UnitPoint(x: 0, y: 0.5)
  public static let center = UnitPoint(x: 0.5, y: 0.5)
  public static let trailing = UnitPoint(x: 1, y: 0.5)

  public static let bottomLeading = UnitPoint(x: 0, y: 1)
  public static let bottom = UnitPoint(x: 0.5, y: 1)
  public static let bottomTrailing = UnitPoint(x: 1, y: 1)
}

extension UnitPoint: Animatable {
  public var animatableData: AnimatablePair<Double, Double> {
    get { .init(x, y) }
    set {
      x = newValue.first
      y = newValue.second
    }
  }
}

/// A size expressed in unit coordinates.
public struct UnitSize: Equatable, Hashable, Sendable {
  public var width: Double
  public var height: Double

  public init(
    width: Double,
    height: Double
  ) {
    self.width = width
    self.height = height
  }

  public static let zero = UnitSize(width: 0, height: 0)
}

/// A rectangle expressed relative to another rectangle's bounds.
public struct UnitRect: Equatable, Hashable, Sendable {
  public var origin: UnitPoint
  public var size: UnitSize

  public init(
    origin: UnitPoint,
    size: UnitSize
  ) {
    self.origin = origin
    self.size = size
  }

  /// The complete bounds of the source rectangle.
  public static let bounds = UnitRect(
    origin: .zero,
    size: UnitSize(width: 1, height: 1)
  )
}

extension EdgeInsets: Animatable {
  public typealias AnimatableData = AnimatablePair<
    AnimatablePair<Int, Int>,
    AnimatablePair<Int, Int>
  >

  public var animatableData: AnimatableData {
    get {
      AnimatablePair(
        AnimatablePair(top, leading),
        AnimatablePair(bottom, trailing)
      )
    }
    set {
      top = newValue.first.first
      leading = newValue.first.second
      bottom = newValue.second.first
      trailing = newValue.second.second
    }
  }
}

/// A combined horizontal and vertical alignment.
public struct Alignment: Equatable, Hashable, Sendable {
  public let horizontal: HorizontalAlignment
  public let vertical: VerticalAlignment

  public init(
    horizontal: HorizontalAlignment,
    vertical: VerticalAlignment
  ) {
    self.horizontal = horizontal
    self.vertical = vertical
  }

  public var debugName: String {
    switch (horizontal, vertical) {
    case (.leading, .top):
      return "topLeading"
    case (.center, .top):
      return "top"
    case (.trailing, .top):
      return "topTrailing"
    case (.leading, .center):
      return "leading"
    case (.center, .center):
      return "center"
    case (.trailing, .center):
      return "trailing"
    case (.leading, .bottom):
      return "bottomLeading"
    case (.center, .bottom):
      return "bottom"
    case (.trailing, .bottom):
      return "bottomTrailing"
    default:
      return "\(horizontal.debugName)-\(vertical.debugName)"
    }
  }

  public var rawValue: String {
    debugName
  }
}

/// Protocol used to define custom alignment guides.
public protocol AlignmentID: Sendable {
  static func defaultValue(in context: ViewDimensions) -> Int
}

/// A horizontal alignment guide.
public struct HorizontalAlignment: Sendable {
  package let key: ObjectIdentifier
  public let debugName: String
  private let defaultValueProvider: @Sendable (ViewDimensions) -> Int

  public init(_ id: any AlignmentID.Type) {
    key = ObjectIdentifier(id)
    debugName = String(reflecting: id)
    defaultValueProvider = { context in
      id.defaultValue(in: context)
    }
  }

  fileprivate init(
    key: ObjectIdentifier,
    debugName: String,
    defaultValueProvider: @escaping @Sendable (ViewDimensions) -> Int
  ) {
    self.key = key
    self.debugName = debugName
    self.defaultValueProvider = defaultValueProvider
  }

  fileprivate func defaultValue(in context: ViewDimensions) -> Int {
    defaultValueProvider(context)
  }
}

extension HorizontalAlignment: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.key == rhs.key
  }
}

extension HorizontalAlignment: Hashable {
  public func hash(into hasher: inout Hasher) {
    hasher.combine(key)
  }
}

/// A vertical alignment guide.
public struct VerticalAlignment: Sendable {
  package let key: ObjectIdentifier
  public let debugName: String
  private let defaultValueProvider: @Sendable (ViewDimensions) -> Int

  public init(_ id: any AlignmentID.Type) {
    key = ObjectIdentifier(id)
    debugName = String(reflecting: id)
    defaultValueProvider = { context in
      id.defaultValue(in: context)
    }
  }

  fileprivate init(
    key: ObjectIdentifier,
    debugName: String,
    defaultValueProvider: @escaping @Sendable (ViewDimensions) -> Int
  ) {
    self.key = key
    self.debugName = debugName
    self.defaultValueProvider = defaultValueProvider
  }

  fileprivate func defaultValue(in context: ViewDimensions) -> Int {
    defaultValueProvider(context)
  }
}

extension VerticalAlignment: Equatable {
  public static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.key == rhs.key
  }
}

extension VerticalAlignment: Hashable {
  public func hash(into hasher: inout Hasher) {
    hasher.combine(key)
  }
}

/// Size and alignment guide values exposed during layout.
public struct ViewDimensions: Sendable {
  public let width: Int
  public let height: Int
  /// Explicit guides as exact positions: the public integer value, and
  /// whether the exact position is half a cell past it
  /// (`halfCellPosition(of:)`).
  private let explicitHorizontalGuideProvider: @Sendable (HorizontalAlignment) -> GuidePosition?
  private let explicitVerticalGuideProvider: @Sendable (VerticalAlignment) -> GuidePosition?

  /// A guide's exact position: its integer value, and whether the exact
  /// position is half a cell past it.
  package typealias GuidePosition = (value: Int, isHalfCell: Bool)

  public init(width: Int, height: Int) {
    self.init(
      width: width,
      height: height,
      explicitHorizontalGuideProvider: { _ in nil },
      explicitVerticalGuideProvider: { _ in nil }
    )
  }

  /// The guide's public value: an explicit or custom guide's value, or the
  /// built-in default (`length / 2` truncated for the centre). A read inside
  /// a guide evaluation also records the value's provenance
  /// (`evaluatingGuide(_:)`).
  public subscript(guide: HorizontalAlignment) -> Int {
    let position = halfCellPosition(of: guide)
    AlignmentGuideEvaluation.noteRead(of: position)
    return position.value
  }

  public subscript(guide: VerticalAlignment) -> Int {
    let position = halfCellPosition(of: guide)
    AlignmentGuideEvaluation.noteRead(of: position)
    return position.value
  }

  package func explicitPosition(for guide: HorizontalAlignment) -> GuidePosition? {
    explicitHorizontalGuideProvider(guide)
  }

  package func explicitPosition(for guide: VerticalAlignment) -> GuidePosition? {
    explicitVerticalGuideProvider(guide)
  }

  /// The guide's integer value and whether its exact position is half a cell
  /// past it. The built-in centre default of an odd length is half a cell
  /// past `length / 2`; the other built-in defaults are integers. An explicit
  /// guide or a custom alignment's default is user code, evaluated once on
  /// public values only: its value is half a cell past its integer when the
  /// code read a half-cell guide value (`evaluatingGuide(_:)`), as an identity
  /// guide, `d[.center] + k`, or a default returning `context[.center]` does.
  /// Arithmetic on `width` or `height` alone is an integer.
  package func halfCellPosition(of guide: HorizontalAlignment) -> GuidePosition {
    if let position = explicitHorizontalGuideProvider(guide) {
      return position
    }
    if guide == .center {
      return (width / 2, width % 2 != 0)
    }
    if guide == .leading || guide == .trailing {
      return (guide.defaultValue(in: self), false)
    }
    return Self.evaluatingGuide { guide.defaultValue(in: self) }
  }

  /// The vertical counterpart of `halfCellPosition(of:)`.
  package func halfCellPosition(of guide: VerticalAlignment) -> GuidePosition {
    if let position = explicitVerticalGuideProvider(guide) {
      return position
    }
    if guide == .center {
      return (height / 2, height % 2 != 0)
    }
    if guide == .top || guide == .bottom || guide == .firstTextBaseline
      || guide == .lastTextBaseline
    {
      return (guide.defaultValue(in: self), false)
    }
    return Self.evaluatingGuide { guide.defaultValue(in: self) }
  }

  /// Runs user code that computes a guide value from public dimensions, once,
  /// and classifies the value by provenance: it is half a cell past its
  /// integer value when the code read a half-cell guide value through a
  /// public subscript, and an integer otherwise. The code never sees a value
  /// other than the public ones.
  package static func evaluatingGuide(_ body: () -> Int) -> GuidePosition {
    let evaluation = AlignmentGuideEvaluation()
    let value = AlignmentGuideEvaluation.$current.withValue(evaluation) { body() }
    return (value, evaluation.readsHalfCell)
  }

  /// `evaluatingGuide(_:)` for code that may decline to answer (`nil`).
  package static func evaluatingOptionalGuide(_ body: () -> Int?) -> GuidePosition? {
    let evaluation = AlignmentGuideEvaluation()
    let value = AlignmentGuideEvaluation.$current.withValue(evaluation) { body() }
    return value.map { ($0, evaluation.readsHalfCell) }
  }

  package func overridingVerticalGuides(
    with provider: @escaping @Sendable (VerticalAlignment) -> Int?
  ) -> Self {
    overridingVerticalGuides(positions: { alignment in provider(alignment).map { ($0, false) } })
  }

  /// Overrides guides with a provider of exact positions, for guides computed
  /// by user code or from other dimensions (modifier guides, wrapper
  /// propagation, custom layouts).
  package func overridingHorizontalGuides(
    positions provider: @escaping @Sendable (HorizontalAlignment) -> GuidePosition?
  ) -> Self {
    let currentHorizontalProvider = explicitHorizontalGuideProvider
    return Self(
      width: width,
      height: height,
      explicitHorizontalGuideProvider: { alignment in
        provider(alignment) ?? currentHorizontalProvider(alignment)
      },
      explicitVerticalGuideProvider: explicitVerticalGuideProvider
    )
  }

  package func overridingVerticalGuides(
    positions provider: @escaping @Sendable (VerticalAlignment) -> GuidePosition?
  ) -> Self {
    let currentVerticalProvider = explicitVerticalGuideProvider
    return Self(
      width: width,
      height: height,
      explicitHorizontalGuideProvider: explicitHorizontalGuideProvider,
      explicitVerticalGuideProvider: { alignment in
        provider(alignment) ?? currentVerticalProvider(alignment)
      }
    )
  }

  fileprivate init(
    width: Int,
    height: Int,
    explicitHorizontalGuideProvider: @escaping @Sendable (HorizontalAlignment) -> GuidePosition?,
    explicitVerticalGuideProvider: @escaping @Sendable (VerticalAlignment) -> GuidePosition?
  ) {
    self.width = width
    self.height = height
    self.explicitHorizontalGuideProvider = explicitHorizontalGuideProvider
    self.explicitVerticalGuideProvider = explicitVerticalGuideProvider
  }
}

/// One evaluation of user code that computes a guide
/// (`ViewDimensions.evaluatingGuide(_:)`): whether the code read a half-cell
/// guide value through a public `ViewDimensions` subscript. Nested
/// evaluations (a guide read inside a guide closure) bind their own record;
/// the outer read then notes the nested result's position.
private final class AlignmentGuideEvaluation: Sendable {
  @TaskLocal static var current: AlignmentGuideEvaluation?

  private let readHalfCell = Atomic<Bool>(false)

  var readsHalfCell: Bool { readHalfCell.load(ordering: .relaxed) }

  static func noteRead(of position: ViewDimensions.GuidePosition) {
    guard position.isHalfCell, let evaluation = current else { return }
    evaluation.readHalfCell.store(true, ordering: .relaxed)
  }
}

private enum LeadingAlignmentID: AlignmentID {
  static func defaultValue(in _: ViewDimensions) -> Int { 0 }
}

private enum HorizontalCenterAlignmentID: AlignmentID {
  static func defaultValue(in context: ViewDimensions) -> Int { context.width / 2 }
}

private enum TrailingAlignmentID: AlignmentID {
  static func defaultValue(in context: ViewDimensions) -> Int { context.width }
}

private enum TopAlignmentID: AlignmentID {
  static func defaultValue(in _: ViewDimensions) -> Int { 0 }
}

private enum VerticalCenterAlignmentID: AlignmentID {
  static func defaultValue(in context: ViewDimensions) -> Int { context.height / 2 }
}

private enum BottomAlignmentID: AlignmentID {
  static func defaultValue(in context: ViewDimensions) -> Int { context.height }
}

private enum FirstTextBaselineAlignmentID: AlignmentID {
  static func defaultValue(in context: ViewDimensions) -> Int { context.height }
}

private enum LastTextBaselineAlignmentID: AlignmentID {
  static func defaultValue(in context: ViewDimensions) -> Int { context.height }
}

extension HorizontalAlignment {
  public static let leading = Self(
    key: ObjectIdentifier(LeadingAlignmentID.self),
    debugName: "leading",
    defaultValueProvider: { _ in 0 }
  )
  public static let center = Self(
    key: ObjectIdentifier(HorizontalCenterAlignmentID.self),
    debugName: "center",
    defaultValueProvider: { context in context.width / 2 }
  )
  public static let trailing = Self(
    key: ObjectIdentifier(TrailingAlignmentID.self),
    debugName: "trailing",
    defaultValueProvider: { context in context.width }
  )
}

extension VerticalAlignment {
  public static let top = Self(
    key: ObjectIdentifier(TopAlignmentID.self),
    debugName: "top",
    defaultValueProvider: { _ in 0 }
  )
  public static let center = Self(
    key: ObjectIdentifier(VerticalCenterAlignmentID.self),
    debugName: "center",
    defaultValueProvider: { context in context.height / 2 }
  )
  public static let bottom = Self(
    key: ObjectIdentifier(BottomAlignmentID.self),
    debugName: "bottom",
    defaultValueProvider: { context in context.height }
  )
  public static let firstTextBaseline = Self(
    key: ObjectIdentifier(FirstTextBaselineAlignmentID.self),
    debugName: "firstTextBaseline",
    defaultValueProvider: { context in context.height }
  )
  public static let lastTextBaseline = Self(
    key: ObjectIdentifier(LastTextBaselineAlignmentID.self),
    debugName: "lastTextBaseline",
    defaultValueProvider: { context in context.height }
  )
}

extension Alignment {
  public static let topLeading = Self(horizontal: .leading, vertical: .top)
  public static let top = Self(horizontal: .center, vertical: .top)
  public static let topTrailing = Self(horizontal: .trailing, vertical: .top)
  public static let leading = Self(horizontal: .leading, vertical: .center)
  public static let center = Self(horizontal: .center, vertical: .center)
  public static let trailing = Self(horizontal: .trailing, vertical: .center)
  public static let bottomLeading = Self(horizontal: .leading, vertical: .bottom)
  public static let bottom = Self(horizontal: .center, vertical: .bottom)
  public static let bottomTrailing = Self(horizontal: .trailing, vertical: .bottom)
  public static let leadingLastTextBaseline = Self(
    horizontal: .leading,
    vertical: .lastTextBaseline
  )
  public static let trailingFirstTextBaseline = Self(
    horizontal: .trailing,
    vertical: .firstTextBaseline
  )
}

/// The high-level phases of the rendering pipeline.
public enum Phase: String, CaseIterable, Sendable {
  case resolve
  case measure
  case place
  case semantics
  case draw
  case raster
  case commit
}

/// A single proposed dimension used during measure.
public enum ProposedDimension: Equatable, Hashable, Sendable {
  case unspecified
  case finite(Int)
  case infinity
}

extension ProposedDimension: ExpressibleByIntegerLiteral {
  public init(integerLiteral value: Int) {
    self = .finite(value)
  }
}

/// A width and height proposal passed from parent to child during layout.
public struct ProposedSize: Equatable, Hashable, Sendable {
  public var width: ProposedDimension
  public var height: ProposedDimension

  public init(
    width: ProposedDimension = .unspecified,
    height: ProposedDimension = .unspecified
  ) {
    self.width = width
    self.height = height
  }

  public init(width: Int?, height: Int?) {
    self.width = width.map(ProposedDimension.finite) ?? .unspecified
    self.height = height.map(ProposedDimension.finite) ?? .unspecified
  }

  public static let unspecified = Self()
}
