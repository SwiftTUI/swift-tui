import SwiftTUIGraph

func testIdentity(_ components: String...) -> Identity {
  Identity(components: components)
}

func testRoute(
  _ components: String...,
  kind: RouteKind = .primary
) -> OwnedRoute {
  OwnedRoute(identity: Identity(components: components), kind: kind)
}
