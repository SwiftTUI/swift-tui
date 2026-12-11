import Testing

@_spi(Testing) @testable import SwiftTUICore
@testable import SwiftTUIGraph

/// The equality gate for the three enums that compare their cases by hand:
/// `DrawPayload`, `LayoutBehavior` and `DrawCommand`.
///
/// Each `==` switches over one operand and has no `default`, so the compiler
/// refuses a new case until `==` has an arm for it. This suite checks what the
/// compiler cannot check: that every case is equal to itself and to no other
/// case, and that the measurement and placement equivalences of a payload and
/// of a behavior hold between a value and itself.
///
/// A case cannot be left out of the suite. Each catalogue below names the case
/// of a value through a switch with no `default`, and gives a sample of each
/// case through a second one. A new case of the enum stops `init(of:)` from
/// compiling until the catalogue has a case for it, and the new catalogue case
/// stops `sample` from compiling until it has a sample.
@Suite("Hand-compared enums: every case equals itself and no other case")
struct HandComparedEnumEqualityTests {
  @Test("DrawPayload")
  func drawPayload() {
    expectEveryCaseEqualsOnlyItself(in: DrawPayloadCase.self)
  }

  @Test("LayoutBehavior")
  func layoutBehavior() {
    expectEveryCaseEqualsOnlyItself(in: LayoutBehaviorCase.self)
  }

  @Test("DrawCommand")
  func drawCommand() {
    expectEveryCaseEqualsOnlyItself(in: DrawCommandCase.self)
  }

  // `DrawPayload.isEquivalentForMeasurement(to:)` compares both operands in one
  // switch that ends in `default`, so the compiler accepts a new case that has
  // no arm there. This test is what refuses it.
  @Test("DrawPayload: every case is equivalent to itself for measurement and for placement")
  func drawPayloadEquivalences() {
    let samples = DrawPayloadCase.allCases.map { (name: $0, value: $0.sample) }
    for sample in samples {
      #expect(
        sample.value.isEquivalentForMeasurement(to: sample.value),
        "\(sample.name) is not equivalent to itself for measurement"
      )
      for other in samples {
        #expect(
          sample.value.isEquivalentForPlacement(to: other.value) == (sample.value == other.value),
          "placement equivalence of \(sample.name) and \(other.name) differs from =="
        )
      }
    }
  }

  @Test("LayoutBehavior: every case is equivalent to itself for measurement and for placement")
  func layoutBehaviorEquivalences() {
    for name in LayoutBehaviorCase.allCases {
      let sample = name.sample
      #expect(
        sample.isEquivalentForMeasurement(to: sample),
        "\(name) is not equivalent to itself for measurement"
      )
      #expect(
        sample.isEquivalentForPlacement(to: sample),
        "\(name) is not equivalent to itself for placement"
      )
    }
  }
}

/// The cases of a hand-compared enum, with a sample value of each.
private protocol CaseCatalogue: CaseIterable, Equatable {
  associatedtype Value: Equatable

  /// The catalogue case that `value` is a case of.
  init(of value: Value)

  /// A value of this case. A call can build a new value: a case that compares
  /// by object identity gives a sample that is equal only to itself.
  var sample: Value { get }
}

private func expectEveryCaseEqualsOnlyItself<Catalogue: CaseCatalogue>(
  in catalogue: Catalogue.Type
) {
  let samples = Catalogue.allCases.map { (name: $0, value: $0.sample) }
  for (index, sample) in samples.enumerated() {
    #expect(
      Catalogue(of: sample.value) == sample.name,
      "the sample for \(sample.name) is a value of another case"
    )
    let sameValue = sample.value
    #expect(sample.value == sameValue, "\(sample.name) is not equal to itself")
    for other in samples.dropFirst(index + 1) {
      #expect(sample.value != other.value, "\(sample.name) is equal to \(other.name)")
      #expect(other.value != sample.value, "\(other.name) is equal to \(sample.name)")
    }
  }
}

private enum DrawPayloadCase: CaseCatalogue {
  case none
  case text
  case textFigure
  case richText
  case image
  case shape
  case rule
  case list
  case table
  case canvas
  case foreignSurface

  init(of value: DrawPayload) {
    switch value {
    case .none: self = .none
    case .text: self = .text
    case .textFigure: self = .textFigure
    case .richText: self = .richText
    case .image: self = .image
    case .shape: self = .shape
    case .rule: self = .rule
    case .list: self = .list
    case .table: self = .table
    case .canvas: self = .canvas
    case .foreignSurface: self = .foreignSurface
    }
  }

  var sample: DrawPayload {
    switch self {
    case .none:
      .none
    case .text:
      .text("text")
    case .textFigure:
      .textFigure(TextFigurePayload(content: "figure", font: .standard))
    case .richText:
      .richText(RichTextPayload(runs: [RichTextRun(text: "rich")]))
    case .image:
      .image(ImagePayload(source: .path("image.png")))
    case .shape:
      .shape(ShapePayload(geometry: .rectangle, operation: .fill(style: nil, mode: .full)))
    case .rule:
      .rule(.single)
    case .list:
      .list(
        ListPayload(
          items: [ListItemPayload(kind: .row, text: "row")],
          selectedRowIndex: nil,
          style: .plain
        )
      )
    case .table:
      .table(
        TablePayload(
          columns: [TableColumnPayload(title: "column")],
          rows: [TableRowPayload(cells: [TableCellPayload(text: "cell")])],
          selectedRowIndex: nil,
          style: .bordered
        )
      )
    case .canvas:
      .canvas(CanvasPayload(drawing: SampleDrawing()))
    case .foreignSurface:
      .foreignSurface(SampleForeignSurface())
    }
  }
}

private enum LayoutBehaviorCase: CaseCatalogue {
  case intrinsic
  case stack
  case lazyStack
  case overlay
  case padding
  case safeAreaIgnoring
  case safeAreaInset
  case border
  case frame
  case offset
  case position
  case flexibleFrame
  case decoration
  case viewThatFits
  case custom

  init(of value: LayoutBehavior) {
    switch value {
    case .intrinsic: self = .intrinsic
    case .stack: self = .stack
    case .lazyStack: self = .lazyStack
    case .overlay: self = .overlay
    case .padding: self = .padding
    case .safeAreaIgnoring: self = .safeAreaIgnoring
    case .safeAreaInset: self = .safeAreaInset
    case .border: self = .border
    case .frame: self = .frame
    case .offset: self = .offset
    case .position: self = .position
    case .flexibleFrame: self = .flexibleFrame
    case .decoration: self = .decoration
    case .viewThatFits: self = .viewThatFits
    case .custom: self = .custom
    }
  }

  var sample: LayoutBehavior {
    switch self {
    case .intrinsic:
      .intrinsic
    case .stack:
      .stack(axis: .vertical, spacing: 1, horizontalAlignment: .leading, verticalAlignment: .top)
    case .lazyStack:
      .lazyStack(
        axis: .vertical, spacing: 1, horizontalAlignment: .leading, verticalAlignment: .top)
    case .overlay:
      .overlay(alignment: .center)
    case .padding:
      .padding(EdgeInsets(top: 1, leading: 2, bottom: 3, trailing: 4))
    case .safeAreaIgnoring:
      .safeAreaIgnoring(EdgeInsets(top: 1, leading: 2, bottom: 3, trailing: 4), fillsProposal: true)
    case .safeAreaInset:
      .safeAreaInset(edge: .top, alignment: .center, spacing: 1, safeArea: EdgeInsets())
    case .border:
      .border(
        .single,
        placement: .outset,
        foreground: BorderEdgeStyle(Color.red),
        background: nil,
        blend: nil,
        blendPhase: 0.5,
        sides: .all
      )
    case .frame:
      .frame(width: 3, height: 2, alignment: .center)
    case .offset:
      .offset(x: 1, y: 2)
    case .position:
      .position(x: 1, y: 2)
    case .flexibleFrame:
      .flexibleFrame(
        minWidth: .finite(1), idealWidth: nil, maxWidth: .infinity,
        minHeight: nil, idealHeight: .finite(2), maxHeight: nil,
        alignment: .center
      )
    case .decoration:
      .decoration(primaryIndex: 0, alignment: .center)
    case .viewThatFits:
      .viewThatFits(.vertical)
    case .custom:
      .custom(SampleCustomLayoutToken())
    }
  }
}

private enum DrawCommandCase: CaseCatalogue {
  case group
  case text
  case preformattedText
  case styledPreformattedText
  case richText
  case image
  case fill
  case stroke
  case rule
  case border
  case canvas
  case foreignSurface
  case clip

  init(of value: DrawCommand) {
    switch value {
    case .group: self = .group
    case .text: self = .text
    case .preformattedText: self = .preformattedText
    case .styledPreformattedText: self = .styledPreformattedText
    case .richText: self = .richText
    case .image: self = .image
    case .fill: self = .fill
    case .stroke: self = .stroke
    case .rule: self = .rule
    case .border: self = .border
    case .canvas: self = .canvas
    case .foreignSurface: self = .foreignSurface
    case .clip: self = .clip
    }
  }

  var sample: DrawCommand {
    let bounds = CellRect(origin: .zero, size: CellSize(width: 4, height: 2))
    let text = DrawCommand.text(
      bounds: bounds,
      content: "text",
      style: .init(),
      lineLimit: nil,
      truncationMode: .tail,
      wrappingStrategy: .wordBoundary
    )
    return switch self {
    case .group:
      .group(bounds: bounds, children: [text])
    case .text:
      text
    case .preformattedText:
      .preformattedText(bounds: bounds, lines: ["line"], style: .init())
    case .styledPreformattedText:
      .styledPreformattedText(
        bounds: bounds,
        lines: [PreformattedTextLine(runs: [PreformattedTextRun(content: "line")])],
        style: .init()
      )
    case .richText:
      .richText(
        bounds: bounds,
        payload: RichTextPayload(runs: [RichTextRun(text: "rich")]),
        lineLimit: nil,
        truncationMode: .tail,
        wrappingStrategy: .wordBoundary
      )
    case .image:
      .image(
        bounds: bounds,
        identity: testIdentity("image"),
        payload: ImagePayload(source: .path("image.png"))
      )
    case .fill:
      .fill(bounds: bounds, geometry: .rectangle, insetAmount: 0, style: .color(.red), mode: .full)
    case .stroke:
      .stroke(
        bounds: bounds,
        geometry: .rectangle,
        insetAmount: 0,
        style: .color(.red),
        strokeStyle: .single,
        strokeBorder: false
      )
    case .rule:
      .rule(bounds: bounds, style: .color(.red), strokeStyle: .single, stackAxis: .vertical)
    case .border:
      .border(
        bounds: bounds,
        stroke: .single,
        foreground: .init(.red),
        background: nil,
        blend: nil,
        blendPhase: 0.5,
        sides: .all
      )
    case .canvas:
      .canvas(
        bounds: bounds,
        payload: CanvasPayload(drawing: SampleDrawing()),
        foregroundStyle: .color(.red)
      )
    case .foreignSurface:
      .foreignSurface(bounds: bounds, payload: SampleForeignSurface())
    case .clip:
      .clip(bounds: bounds, child: text)
    }
  }
}

private struct SampleDrawing: CanvasDrawing, Equatable {
  func draw(into context: inout CanvasContext) {
    context.setSample(GridSample(x: 0, y: 0))
  }
}

private struct SampleForeignSurface: ForeignSurfacePayload {
  let grid = ForeignGrid(size: CellSize(width: 0, height: 0), cells: [])
}

private final class SampleCustomLayoutToken: CustomLayoutToken {
  let debugName = "SampleCustomLayoutToken"
  let canRunOnWorker = true
  let measurementReuseSignature: String? = nil
  let placementReuseSignature: String? = nil
}
