import SwiftTUICore

/// What the type of a row view says about the tags a row can carry.
///
/// A collection that shows a selection must find the row that a value names,
/// and that row is usually not realized. Most row types cannot carry a tag at
/// all, so the element ID is each row's value and no row has to be asked. The
/// type also says when a tag can be read from the row's view value, which costs
/// one call of the row closure, and when only resolving the row can tell.
package struct RowTagDeclaration {
  /// The value types of the tags the row's type names.
  package private(set) var valueTypes: [Any.Type] = []
  /// Whether each tag can be read from the row's view value. A tag inside the
  /// body of a view or behind an erased type cannot: only resolving the row
  /// shows it.
  package private(set) var isReadableFromValue = true
  /// Whether the type hides a view, as `AnyView` does, so that the row can
  /// carry a tag the type does not name.
  package private(set) var hasErasedView = false

  package init() {}

  package var canCarryTags: Bool { !valueTypes.isEmpty || hasErasedView }

  package mutating func addTag(of valueType: Any.Type) {
    valueTypes.append(valueType)
  }

  package mutating func addErasedView() {
    hasErasedView = true
    isReadableFromValue = false
  }

  /// Adds what a view declares in its body.
  package mutating func addBody(_ body: RowTagDeclaration) {
    guard body.canCarryTags else { return }
    valueTypes += body.valueTypes
    hasErasedView = hasErasedView || body.hasErasedView
    isReadableFromValue = false
  }
}

/// A view that a row's tag passes through: it stands for the views it wraps,
/// and adds no container of its own.
@MainActor
protocol RowTagProvidingView {
  /// Adds the tags that the type of this view names.
  static func declareRowTags(in declaration: inout RowTagDeclaration)
  /// Adds the tags of one of the rows that this value makes, innermost first.
  func appendRowTags(ofRow row: Int, to tags: inout [SelectionTag])
}

/// A modifier that gives its content a tag.
@MainActor
protocol RowTagModifier {
  static var rowTagValueType: Any.Type { get }
  var rowTag: SelectionTag { get }
}

extension TagValueModifier: RowTagModifier {
  static var rowTagValueType: Any.Type { Value.self }
  var rowTag: SelectionTag { SelectionTag(value: tag, includeOptional: includeOptional) }
}

/// What the type `V` says about the tags of the rows it makes.
@MainActor
func rowTagDeclaration<V: View>(of type: V.Type) -> RowTagDeclaration {
  let key = ObjectIdentifier(type)
  if let cached = RowTagTypeWalk.cache[key] { return cached }
  // A view whose body holds a view of its own type ends the walk: the type
  // has already said what it can say.
  guard RowTagTypeWalk.entered.insert(key).inserted else { return RowTagDeclaration() }
  defer { RowTagTypeWalk.entered.remove(key) }
  var declaration = RowTagDeclaration()
  if let provider = type as? any RowTagProvidingView.Type {
    provider.declareRowTags(in: &declaration)
  } else if V.Body.self != Never.self {
    declaration.addBody(rowTagDeclaration(of: V.Body.self))
  }
  if RowTagTypeWalk.entered.count == 1 { RowTagTypeWalk.cache[key] = declaration }
  return declaration
}

/// The types ``rowTagDeclaration(of:)`` has read, and is reading.
@MainActor
private enum RowTagTypeWalk {
  static var entered: Set<ObjectIdentifier> = []
  static var cache: [ObjectIdentifier: RowTagDeclaration] = [:]
}

@MainActor
private func declareRowTags<V: View>(of type: V.Type, in declaration: inout RowTagDeclaration) {
  if let provider = type as? any RowTagProvidingView.Type {
    provider.declareRowTags(in: &declaration)
  } else {
    declaration.addBody(rowTagDeclaration(of: type))
  }
}

/// The tags that one of the rows `view` makes carries as a value, innermost
/// first.
@MainActor
func appendRowTags<V: View>(of view: V, row: Int = 0, to tags: inout [SelectionTag]) {
  (view as? any RowTagProvidingView)?.appendRowTags(ofRow: row, to: &tags)
}

/// The tags of each row that `view` makes, as far as its value tells.
@MainActor
func rowTags<V: View>(of view: V, rowCount: Int) -> [[SelectionTag]] {
  (0..<rowCount).map { row in
    var tags: [SelectionTag] = []
    appendRowTags(of: view, row: row, to: &tags)
    return tags
  }
}

extension TupleView: RowTagProvidingView {
  static func declareRowTags(in declaration: inout RowTagDeclaration) {
    for child in repeat (each Content).self {
      SwiftTUIViews.declareRowTags(of: child, in: &declaration)
    }
  }

  func appendRowTags(ofRow row: Int, to tags: inout [SelectionTag]) {
    var row = row
    for child in repeat each value {
      guard case .fixed(let count) = SwiftTUIViews.declaredViewCount(of: type(of: child)) else {
        return
      }
      if row < count { return SwiftTUIViews.appendRowTags(of: child, row: row, to: &tags) }
      row -= count
    }
  }
}

extension ModifiedContent: RowTagProvidingView where Content: View, Modifier: ViewModifier {
  static func declareRowTags(in declaration: inout RowTagDeclaration) {
    if let modifier = Modifier.self as? any RowTagModifier.Type {
      declaration.addTag(of: modifier.rowTagValueType)
    } else if Modifier.Body.self != Never.self {
      declaration.addBody(rowTagDeclaration(of: Modifier.Body.self))
    }
    SwiftTUIViews.declareRowTags(of: Content.self, in: &declaration)
  }

  func appendRowTags(ofRow row: Int, to tags: inout [SelectionTag]) {
    SwiftTUIViews.appendRowTags(of: content, row: row, to: &tags)
    if let modifier = modifier as? any RowTagModifier { tags.append(modifier.rowTag) }
  }
}

extension Group: RowTagProvidingView {
  static func declareRowTags(in declaration: inout RowTagDeclaration) {
    SwiftTUIViews.declareRowTags(of: Content.self, in: &declaration)
  }

  func appendRowTags(ofRow row: Int, to tags: inout [SelectionTag]) {
    SwiftTUIViews.appendRowTags(of: content, row: row, to: &tags)
  }
}

extension EquatableView: RowTagProvidingView {
  static func declareRowTags(in declaration: inout RowTagDeclaration) {
    SwiftTUIViews.declareRowTags(of: Content.self, in: &declaration)
  }

  func appendRowTags(ofRow row: Int, to tags: inout [SelectionTag]) {
    SwiftTUIViews.appendRowTags(of: content, row: row, to: &tags)
  }
}

extension ConditionalContent: RowTagProvidingView {
  static func declareRowTags(in declaration: inout RowTagDeclaration) {
    SwiftTUIViews.declareRowTags(of: TrueContent.self, in: &declaration)
    SwiftTUIViews.declareRowTags(of: FalseContent.self, in: &declaration)
  }

  func appendRowTags(ofRow row: Int, to tags: inout [SelectionTag]) {
    switch storage {
    case .trueContent(let content): SwiftTUIViews.appendRowTags(of: content, row: row, to: &tags)
    case .falseContent(let content): SwiftTUIViews.appendRowTags(of: content, row: row, to: &tags)
    }
  }
}

extension AnyView: RowTagProvidingView {
  static func declareRowTags(in declaration: inout RowTagDeclaration) {
    declaration.addErasedView()
  }

  func appendRowTags(ofRow _: Int, to _: inout [SelectionTag]) {}
}
