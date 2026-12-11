import Testing

@testable import SwiftTUICore
@testable import SwiftTUIGraph

@Suite
struct FocusIndicatorTests {
  @Test("semantic snapshot reports no focus indicator without a focused identity")
  func noFocusIndicatorWithoutFocusedIdentity() {
    let snapshot = SemanticSnapshot(
      focusRegions: [
        makeFocusRegion(
          "button",
          interactions: .activate
        )
      ]
    )

    #expect(snapshot.focusIndicator(for: nil) == .none)
  }

  @Test("semantic snapshot maps focused region interactions into focus indicator semantics")
  func mapsFocusedRegionInteractions() {
    let activateIdentity = testIdentity("button")
    let automaticIdentity = testIdentity("label")
    let editIdentity = testIdentity("field")
    let snapshot = SemanticSnapshot(
      focusRegions: [
        makeFocusRegion(
          activateIdentity,
          interactions: .activate
        ),
        makeFocusRegion(
          automaticIdentity,
          interactions: .automatic
        ),
        makeFocusRegion(
          editIdentity,
          interactions: .edit
        ),
      ]
    )

    let activateIndicator = snapshot.focusIndicator(for: activateIdentity)
    #expect(activateIndicator.focusedIdentity == activateIdentity)
    #expect(activateIndicator.semantics == .activate)
    #expect(activateIndicator.prefersTextInput == false)

    let editIndicator = snapshot.focusIndicator(for: editIdentity)
    #expect(editIndicator.focusedIdentity == editIdentity)
    #expect(editIndicator.semantics == .edit)
    #expect(editIndicator.prefersTextInput)

    let automaticIndicator = snapshot.focusIndicator(for: automaticIdentity)
    #expect(automaticIndicator.focusedIdentity == automaticIdentity)
    #expect(automaticIndicator.semantics == .automatic)
    #expect(automaticIndicator.prefersTextInput == false)
  }

  @Test("semantic snapshot reports no focus indicator when the focused identity is absent")
  func missingFocusedIdentityFallsBackToNoFocus() {
    let snapshot = SemanticSnapshot(
      focusRegions: [
        makeFocusRegion(
          "button",
          interactions: .activate
        )
      ]
    )

    #expect(
      snapshot.focusIndicator(for: testIdentity("missing")) == .none
    )
  }
}

private func makeFocusRegion(
  _ identity: Identity,
  interactions: FocusInteractions
) -> FocusRegion {
  FocusRegion(
    identity: identity,
    rect: CellRect(
      origin: CellPoint(x: 0, y: 0),
      size: CellSize(width: 1, height: 1)
    ),
    focusInteractions: interactions
  )
}

private func makeFocusRegion(
  _ identity: String,
  interactions: FocusInteractions
) -> FocusRegion {
  makeFocusRegion(
    testIdentity(identity),
    interactions: interactions
  )
}
