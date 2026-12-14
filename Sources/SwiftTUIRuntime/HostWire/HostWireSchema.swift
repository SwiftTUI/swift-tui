import SwiftTUICore

/// The canonical manifest of the cross-host wire schema: which source-of-truth
/// fields each host wire carries, under which key, and which divergences are
/// deliberate.
///
/// ``HostFrameProjection`` is the single seam host serialization reads a frame
/// through; the generated public contract supplies the serialized field sets.
/// This file retains the private Swift source-property mapping. Since the Android host converged onto the host wire and the
/// legacy keyed-JSON format was retired (convergence proposal
/// 2026-07-22-002, Stage C4), every host speaks ONE wire. It is pinned
/// against reality by two suites:
/// - `HostWireTotalityTests` encodes a fully-populated frame and
///   asserts the emitted JSON key sets equal the manifest's — both
///   directions, so an encoder-only field and a manifest-only field each
///   fail.
/// - `HostWireSchemaContractTests` (runtime) mirrors the source-of-truth types
///   and asserts every stored property has a mapping here — the ratchet for
///   the "add a field and forget its wire treatment" bug class.
///
/// Normative state, delivery, and consumer obligations: `docs/HOST-WIRE-CONTRACT.md`.
///
/// ## Wire-evolution policy (load-bearing)
///
/// Deployed decoders (browser `swift-tui-web/packages/web/src/HostWireTransport.ts`, Android
/// `SwiftTUIHostWireSession`) are positive-check allowlists:
/// - Unknown *object keys* are ignored, so new data MUST ship as new optional
///   object keys (additive evolution). Absent means "feature not present".
/// - The cell/rect/point/size *tuples* are validated with exact-length
///   guards; an extra element degrades the whole record to a text diagnostic
///   on deployed clients. Never extend a tuple — add a parallel keyed field.
/// - Every record carries ``recordVersion``, and a decoder accepts that
///   number only. Never bump it for an additive field. A full frame and a
///   delta have the same number: a delta has `encoding`, and it is negotiated
///   via ``HostWireCapabilities``.
/// - String token vocabularies are manifest-frozen below. Extending one
///   requires both a manifest edit and decoder-default review. Decoders accept
///   unknown tokens structurally and degrade only the affected field or
///   record according to the normative contract.
package enum HostWireSchema {
  /// The `version` of every `surface` record, full or delta.
  package static let recordVersion = 4

  // MARK: - Source-of-truth field mappings

  /// How one stored property of a source-of-truth type lands on a host wire.
  package enum WireTreatment: Equatable, Sendable {
    /// Serialized under this JSON object key.
    case key(String)
    /// Serialized positionally at this index of the named wire tuple.
    case tupleSlot(Int, of: String)
    /// Carried via several wire fields; the string names them.
    case decomposed(String)
    /// Not carried verbatim; transformed into the named emitted field(s).
    case derived(String)
    /// Deliberately not on this host's wire; the rationale is required.
    case notSerialized(String)
  }

  /// One stored property of a source-of-truth type and its treatment on the
  /// converged wire. `property` must match the `Mirror` child label exactly.
  package struct FieldMapping: Sendable {
    package let property: String
    package let wire: WireTreatment

    package init(
      _ property: String,
      wire: WireTreatment
    ) {
      self.property = property
      self.wire = wire
    }
  }

  /// Mappings keyed by source-of-truth type name, one entry per stored
  /// property. `HostWireSchemaContractTests` asserts each list matches the
  /// type's `Mirror` children exactly, in both directions.
  package static let sourceFieldMappings: [String: [FieldMapping]] = [
    "HostWireFrameModel": [
      .init("geometryRevision", wire: .key("geometryRevision")),
      .init("viewportRevision", wire: .key("viewportRevision")),
      .init("sequence", wire: .key("sequence")),
      .init("gridSize", wire: .decomposed("width/height")),
      .init("preferredLayoutSize", wire: .decomposed("preferredGridWidth/preferredGridHeight")),
      .init("focusedIdentity", wire: .derived("focusIndicator and per-node isFocused")),
      .init("damage", wire: .key("damage")),
      .init("focusIndicator", wire: .key("focusIndicator")),
      .init("terminalStyle", wire: .key("terminalStyle")),
      .init("surface", wire: .decomposed("rows/deltaRows/styles/links/linkTargets")),
      .init("accessibilityNodes", wire: .key("accessibilityTree")),
      .init("paragraphs", wire: .key("paragraphs")),
      .init("accessibilityAnnouncements", wire: .key("accessibilityAnnouncements")),
      .init("accessibilityActionResponse", wire: .key("accessibilityActionResponse")),
      .init("accessibilityFocusRequest", wire: .key("accessibilityFocusRequest")),
      .init("scrollRegions", wire: .key("scrollRegions")),
      .init("dragRegions", wire: .key("dragRegions")),
      .init("imageAttachments", wire: .key("images")),
    ],
    "HostWireEncodingState": [
      .init("epochID", wire: .key("epoch")),
      .init("recordsEncoded", wire: .derived("gen/baselineGen")),
      .init("geometryRevisionsEnabled", wire: .derived("gates geometryRevision")),
      .init("sharedViewportEnabled", wire: .derived("gates viewportRevision")),
      .init("deltaEnabled", wire: .derived("selects a full record or a delta, which has encoding")),
      .init("styleAppendEnabled", wire: .derived("gates stylesBase and appended styles")),
      .init("announcesDebugBuild", wire: .key("debugBuild")),
      .init("knownImageIDs", wire: .derived("gates images dataBase64")),
      .init("persistentStyles", wire: .derived("styles and stylesBase")),
      .init("hasBaseline", wire: .derived("selects full or delta record")),
      .init("baselineSize", wire: .derived("selects full or delta record")),
      .init(
        "omitsAccessibility", wire: .notSerialized("deduplicates accessibility budget diagnostics")),
    ],
    "AccessibilityFocusRequest": [
      .init("generation", wire: .key("generation")),
      .init("actionTarget", wire: .key("target")),
    ],
    "AccessibilityActionResponse": [
      .init("requestID", wire: .key("requestID")),
      .init("actionTarget", wire: .key("target")),
      .init("result", wire: .key("result")),
    ],
    "TerminalRenderStyle": [
      .init(
        "appearance", wire: .decomposed("terminalStyle.foregroundColor/backgroundColor/tintColor")),
      .init("theme", wire: .notSerialized("Theme is resolved into raster styles before encoding")),
      .init(
        "reduceMotion", wire: .notSerialized("Host input preference, applied before rendering")),
      .init("contrast", wire: .notSerialized("Host input preference, applied before rendering")),
      .init(
        "differentiateWithoutColor",
        wire: .notSerialized("Host input preference, applied before rendering")),
      .init(
        "reduceTransparency",
        wire: .notSerialized("Host input preference, applied before rendering")),
      .init(
        "accessibilityPalette",
        wire: .notSerialized("Host input preference, applied before rendering")),
    ],
    "TerminalAppearance": [
      .init("foregroundColor", wire: .key("foregroundColor")),
      .init("backgroundColor", wire: .key("backgroundColor")),
      .init("tintColor", wire: .key("tintColor")),
      .init("palette", wire: .notSerialized("Palette is resolved into per-cell colors")),
      .init("colorSchemeContrast", wire: .notSerialized("Contrast is resolved before encoding")),
      .init(
        "source",
        wire: .notSerialized("Local appearance provenance is not a rendering input on the receiver")
      ),
    ],
    "HostFrameProjection": [
      .init(
        "hostGeometryStamp",
        wire: .derived(
          "geometryRevision and viewportRevision when negotiated; private session is not serialized"
        )),
      .init("sequence", wire: .key("sequence")),
      .init(
        "raster",
        wire: .decomposed("width/height/styles/rows|deltaRows/images/links/linkTargets")),
      .init(
        "preferredLayoutSize",
        wire: .decomposed("preferredGridWidth/preferredGridHeight")),
      .init(
        "semantics",
        wire: .decomposed(
          "accessibilityTree/accessibilityAnnouncements/scrollRegions/dragRegions/paragraphs/focusIndicator"
        )
      ),
      .init(
        "focusedIdentity",
        wire: .derived("per-node isFocused + focusIndicator.focusedIdentity")),
      .init(
        "rasterDamage",
        wire: .key("damage")),
    ],
    "RasterSurface": [
      .init(
        "size",
        wire: .decomposed("width/height")),
      .init(
        "cells",
        wire: .decomposed("rows|deltaRows + links/linkTargets")),
      .init(
        "attachments",
        wire: .notSerialized("legacy debug strings; not part of any host render contract")),
      .init(
        "imageAttachments",
        wire: .key("images")),
      .init(
        "metadata",
        wire: .notSerialized("diagnostic key-values; hosts render cells, not metadata")),
      .init(
        "paintLayers",
        wire: .notSerialized("package-internal compositing intermediates, flattened into cells")),
      .init(
        "hadCellEffect",
        wire: .notSerialized("retained by the rasterizer to compute damage on the next frame")),
    ],
    "RasterCell": [
      .init(
        "character",
        wire: .tupleSlot(1, of: "cell")),
      .init(
        "spanWidth",
        wire: .tupleSlot(2, of: "cell")),
      .init(
        "continuationLeadX",
        wire: .notSerialized("web drops continuation cells; the lead cell's spanWidth covers them")),
      .init(
        "style",
        wire: .tupleSlot(3, of: "cell")),
      .init(
        "hyperlink",
        wire: .decomposed("links (per-row runs) + linkTargets (deduplicated URLs)")),
    ],
    "ResolvedTextStyle": [
      .init("foregroundColor", wire: .key("fg")),
      .init("backgroundColor", wire: .key("bg")),
      .init("foregroundPaletteIndex", wire: .derived("selected palette RGB in fg")),
      .init("backgroundPaletteIndex", wire: .derived("selected palette RGB in bg")),
      .init(
        "emphasis",
        wire: .key("em")),
      .init("underlineStyle", wire: .key("underline")),
      .init("strikethroughStyle", wire: .key("strikethrough")),
      .init("opacity", wire: .key("opacity")),
    ],
    "TextLineStyle": [
      .init("pattern", wire: .key("pattern")),
      .init("color", wire: .key("color")),
    ],
    "RasterImageAttachment": [
      .init("identity", wire: .key("id")),
      .init("bounds", wire: .key("bounds")),
      .init("visibleBounds", wire: .key("visibleBounds")),
      .init(
        "unoccludedVisibleBounds",
        wire: .notSerialized(
          "terminal-only occlusion trim (kitty placements / overlay stamps); layered hosts composite paint order natively and ignore it"
        )),
      .init(
        "source",
        wire: .derived("format + dataBase64 via the resolved reference")),
      .init(
        "resolvedReference",
        wire: .decomposed("format/dataBase64")),
      .init("pixelSize", wire: .key("pixelSize")),
      .init(
        "cellPixelSize",
        wire: .notSerialized("the browser derives cell metrics from its own font raster")),
      .init(
        "isResizable",
        wire: .notSerialized("web resizes are round-tripped through the runtime, not host-local")),
      .init("scalingMode", wire: .key("scalingMode")),
      .init("opacity", wire: .key("opacity")),
      .init(
        "compositing",
        wire: .derived("pre-blended PNG payload replaces the raw source when compositing is set")),
    ],
    "SemanticSnapshot": [
      .init("paragraphs", wire: .derived("paragraphs clipped to the visible grid")),
      .init("activeModalScopePath", wire: .notSerialized("local modal dispatch scope")),
      .init("mountedModalScopePaths", wire: .notSerialized("runtime modal lifetime tracking")),
      .init("accessibilityActionRegions", wire: .notSerialized("local action dispatch targets")),
      .init(
        "interactionRegions", wire: .derived("dragRegions for visible capture-on-press targets")),
      .init("focusRegions", wire: .derived("focusIndicator for the focused target")),
      .init("navigationRoutes", wire: .notSerialized("runtime navigation dispatch")),
      .init(
        "scrollRoutes",
        wire: .derived("scrollRegions and exclusion of scroll bodies from dragRegions")),
      .init(
        "programmaticScrollRoutes", wire: .notSerialized("programmatic scroll commands stay local")),
      .init("scrollTargets", wire: .notSerialized("runtime scroll-to lookup")),
      .init("textInputContentWidths", wire: .notSerialized("runtime caret movement")),
      .init("selectionRoutes", wire: .notSerialized("local selection dispatch")),
      .init("namedCoordinateSpaces", wire: .notSerialized("runtime geometry lookup")),
      .init("accessibilityNodes", wire: .derived("accessibilityTree with focus applied")),
      .init("accessibilityAnnouncements", wire: .key("accessibilityAnnouncements")),
      .init("accessibilityActionResponse", wire: .key("accessibilityActionResponse")),
      .init("accessibilityFocusRequest", wire: .key("accessibilityFocusRequest")),
      .init("accessibilityWarnings", wire: .notSerialized("runtime diagnostics")),
      .init("activeCommandScopePath", wire: .notSerialized("local command dispatch scope")),
    ],
    "InteractionRegion": [
      .init("identity", wire: .notSerialized("hit region IDs stay local")),
      .init("rect", wire: .derived("dragRegions clipped to the grid")),
      .init("route", wire: .derived("route identity excludes scroll bodies from dragRegions")),
      .init("hitTestOrder", wire: .derived("overlap order for dragRegions")),
      .init("captureOnPress", wire: .derived("selects dragRegions")),
      .init("contentShape", wire: .derived("cell mask for dragRegions")),
      .init("ancestorContentShapes", wire: .derived("ancestor clipping for dragRegions")),
      .init("pointerGesturePriority", wire: .derived("hit priority for dragRegions")),
    ],
    "FocusRegion": [
      .init("identity", wire: .derived("match for focusIndicator.focusedIdentity")),
      .init("rect", wire: .notSerialized("focus traversal geometry stays local")),
      .init("focusInteractions", wire: .derived("focusIndicator.semantics")),
      .init("ownerNodeID", wire: .notSerialized("graph node ownership")),
      .init("ownerIdentity", wire: .notSerialized("runtime owner lookup")),
      .init("collectionFocusTarget", wire: .notSerialized("runtime row focus")),
      .init("isCollectionEntry", wire: .notSerialized("entry point for local focus traversal")),
      .init("scopePath", wire: .notSerialized("local focus scope lookup")),
      .init("sectionIdentity", wire: .notSerialized("local focus section traversal")),
      .init("compositeTraversalOwner", wire: .notSerialized("local composite focus traversal")),
      .init("modalFocusScopePath", wire: .notSerialized("runtime modal focus confinement")),
    ],
    "ParagraphRegion": [
      .init("identity", wire: .derived("id")),
      .init("rect", wire: .key("rect")),
    ],
    "AccessibilityNode": [
      .init("properties", wire: .key("properties")),
      .init("typedActionTarget", wire: .key("actionTarget")),
      .init(
        "control",
        wire: .derived(
          "actions/value/valueMin/valueMax/valueStep/selection/customActions/opensLink")),
      .init("selectionOptionRects", wire: .derived("selection.options[].rect by opaque option ID")),
      .init(
        "combinedActions",
        wire: .notSerialized(
          "runtime-only child operation routes addressed by group customActions and actionTarget")),
      .init("isEnabled", wire: .key("isEnabled")),
      .init("isAccessibilityFocused", wire: .key("isAccessibilityFocused")),
      .init("navigationCategories", wire: .key("navigationCategories")),
      .init(
        "actionIdentity", wire: .notSerialized("runtime dispatch uses the opaque actionTarget")),
      .init(
        "occurrenceIdentity",
        wire: .notSerialized(
          "a later duplicate's runtime focus identity; the wire keys focus by focusedIdentity")),
      .init(
        "viewNodeID",
        wire: .notSerialized("package-internal graph plumbing")),
      .init("identity", wire: .key("id")),
      .init(
        "parentIdentity",
        wire: .key("parentId")),
      .init("rect", wire: .key("rect")),
      .init("role", wire: .key("role")),
      .init("label", wire: .key("label")),
      .init("hint", wire: .key("hint")),
      .init("hidden", wire: .key("hidden")),
      .init("liveRegion", wire: .key("liveRegion")),
      .init("cursorAnchor", wire: .key("cursorAnchor")),
      .init(
        "textInput",
        wire: .derived(
          "textSelection UTF-16 anchor/head; secure values and cluster geometry omitted")),
    ],
    "AccessibilityAnnouncement": [
      .init("message", wire: .key("message")),
      .init("politeness", wire: .key("politeness")),
    ],
    "ScrollRoute": [
      .init(
        "reducesMotion",
        wire: .notSerialized("runtime-owned momentum policy; hosts send scroll intent only")),
      .init(
        "scrollAnchorCorrection",
        wire: .notSerialized("frame commit command applied to the owning scroll binding")),
      .init(
        "collectionMaximumAnchorRow",
        wire: .notSerialized("collection scroll-currency clamp consumed by the owning view")),
      .init(
        "collectionScrollPosition",
        wire: .notSerialized(
          "measured layout position applied to contentOffset before host projection")),
      .init(
        "collectionScrollLayout",
        wire: .notSerialized(
          "measured row geometry and viewport consumed by native collection navigation")),
      .init(
        "collectionInteractionRows",
        wire: .notSerialized(
          "resolve-time row-action band the run loop checks against the frame's layout")),
      .init("identity", wire: .key("id")),
      .init(
        "viewNodeID",
        wire: .notSerialized("package-internal graph plumbing")),
      .init("viewportRect", wire: .key("rect")),
      .init(
        "contentBounds",
        wire: .derived("content = contentBounds.size")),
      .init("contentOffset", wire: .key("offset")),
      .init(
        "structuralHostChain",
        wire: .notSerialized("package-internal scope-containment routing")),
    ],
    "FocusIndicator": [
      .init("focusedIdentity", wire: .key("focusedIdentity")),
      .init("semantics", wire: .key("semantics")),
    ],
    "HostDamage": [
      .init("textRows", wire: .key("textRows")),
      .init(
        "graphicsInvalidation",
        wire: .notSerialized("package-internal invalidation bookkeeping")),
      .init(
        "requiresFullTextRepaint",
        wire: .key("requiresFullTextRepaint")),
      .init(
        "requiresFullGraphicsReplay",
        wire: .key("requiresFullGraphicsReplay")),
    ],
    "HostDamage.TextRow": [
      .init(
        "row",
        wire: .tupleSlot(0, of: "textRow")),
      .init(
        "columnRanges",
        wire: .tupleSlot(1, of: "textRow")),
    ],
  ]

  // MARK: - Wire key sets (`surface` records)

  /// The fields of the `surface` record. Key sets split required/optional; the
  /// totality test fully populates a frame so required ∪ optional must all be
  /// present on the wire.
  package enum WebWire {
    package static let fullFrameKeys: Set<String> = HostContract.fullWriterRequired
    package static let fullFrameOptionalKeys: Set<String> = HostContract.fullFields.subtracting(
      HostContract.fullWriterRequired)
    package static let deltaFrameKeys: Set<String> = HostContract.deltaWriterRequired
    package static let deltaFrameOptionalKeys: Set<String> = HostContract.deltaFields.subtracting(
      HostContract.deltaWriterRequired)
    package static let paragraphKeys: Set<String> = HostContract.paragraphFields
    package static let styleKeys: Set<String> = HostContract.styleObjectFields
    package static let lineStyleKeys: Set<String> = HostContract.lineStyleFields
    package static let imageKeys: Set<String> = HostContract.imageFields
    package static let damageKeys: Set<String> = HostContract.damageFields
    package static let accessibilityNodeKeys: Set<String> = HostContract.accessibilityNodeFields
    package static let accessibilityPropertyKeys: Set<String> = HostContract
      .accessibilityPropertiesFields
    package static let accessibilityAnnouncementKeys: Set<String> = HostContract.announcementFields
    package static let scrollRegionKeys: Set<String> = HostContract.scrollRegionFields
    package static let focusIndicatorKeys: Set<String> = HostContract.focusIndicatorFields
    /// Additive-optional: emitted only on streams whose host consumes a
    /// runtime-owned appearance (the converged Android path).
    package static let terminalStyleKeys: Set<String> = HostContract.terminalStyleFields
    package static let colorKeys: Set<String> = HostContract.colorFields
    /// `[x, text, spanWidth, styleIndex]` — FROZEN; see the tuple policy above.
    package static let cellTupleArity = HostContract.cellArity
    /// `[rowIndex, runs]`.
    package static let linkRowTupleArity = HostContract.linkRowArity
    /// `[x, spanWidth, linkTargetIndex]`.
    package static let linkRunTupleArity = HostContract.linkRunArity
  }

  // MARK: - Delivery uplink and capability declarations

  /// The typed delivery-control records a host may send upstream. This is
  /// intentionally separate from input controls such as key, mouse, resize,
  /// and style: these records change or repair cross-frame wire state.
  package enum DeliveryUplink {
    package static let recordTypes: Set<String> = ["caps", "resync"]
    package static let capabilityKeys: Set<String> = HostContract.capabilitiesFields
    package static let resyncRequiredKeys: Set<String> = ["scope"]
    package static let resyncOptionalKeys: Set<String> = ["ids"]
    package static let resyncScopeTokens: Set<String> = ["keyframe", "images"]
  }

  /// One ``HostWireCapabilities`` field and its declaration ingress on each
  /// transport. `field` must match the `Mirror` child label exactly —
  /// `HostWireSchemaContractTests` asserts the mapping list matches the
  /// struct's stored properties in both directions, so a capability cannot
  /// be added without naming how every transport declares it.
  package struct CapabilityMapping: Sendable {
    package let field: String
    /// The default's meaning is load-bearing: absence of a declaration must
    /// reproduce today's bytes exactly.
    package let defaultValue: String
    /// WASI browser ingress (worker + JSPI): environment keys, resolved by
    /// `wasiHostWireCapabilities` beside the transport-mode resolution.
    ///
    /// Lifecycle: construction only. There is no runtime declaration
    /// channel — a reload re-instantiates the in-process transport — so a
    /// `caps:` record on stdin is deliberately dropped.
    package let wasiIngress: String
    /// WebHost WebSocket ingress: the `caps:{json}` control record, sent
    /// once by the client after open. Absence = defaults; unknown record
    /// types are silently dropped by `HostWireInputParser`, so a new
    /// bundle against an old server degrades to defaults.
    ///
    /// Lifecycle: accepted once from the current connection, before delivery.
    /// Acceptance re-anchors its delta baseline and transmitted-image set;
    /// repeated declarations on the same connection are ignored.
    package let webSocketIngress: String
    /// Android JNI ingress: the `declareCapabilities` host call, accepted
    /// only before scene start. The JNI loader resolves the optional symbol once, so
    /// a new AAR against an old host library degrades to defaults.
    ///
    /// Lifecycle: pre-start only. The poll-model host cannot change record
    /// shape mid-session, so a post-start declaration is rejected.
    package let androidIngress: String

    package init(
      _ field: String,
      defaultValue: String,
      wasi: String,
      webSocket: String,
      android: String
    ) {
      self.field = field
      self.defaultValue = defaultValue
      wasiIngress = wasi
      webSocketIngress = webSocket
      androidIngress = android
    }
  }

  /// The canonical capability manifest: every ``HostWireCapabilities``
  /// field, its per-transport declaration ingress, and its
  /// absence-means-today default.
  ///
  /// All three transports negotiate emission from the declaration, through
  /// `HostWireCapabilities.negotiatedEncodingState()`. Declaring is always
  /// safe: the defaults reproduce today's bytes.
  ///
  /// Capabilities are named feature bits, so this list grows one entry per
  /// negotiable record shape. It does **not** carry a version ceiling: the
  /// retired `maxWebSurfaceVersion` was an integer only ever compared
  /// against one threshold, duplicating — more weakly — the decoder-side
  /// skew guard that hard-rejects a `surface` record of another version.
  /// Resync is an always-safe repair request rather than a record-shape
  /// capability, so it is manifest-owned by ``DeliveryUplink`` and does not
  /// add a capability bit.
  package static let capabilityMappings: [CapabilityMapping] = [
    .init(
      "sharedViewport", defaultValue: "false",
      wasi: "not applied; WASI owns its requested grid",
      webSocket: "caps record key sharedViewport",
      android: "not applied; native host owns its requested grid"
    ),
    .init(
      "geometryRevisions",
      defaultValue: "false",
      wasi: "env SWIFTTUI_GEOMETRY_REVISIONS",
      webSocket: "caps record key geometryRevisions",
      android:
        "declareCapabilities key geometryRevisions (revision zero; no geometry input ingress)"
    ),
    .init(
      "acceptsDeltaFrames",
      defaultValue: "false",
      wasi: "env SWIFTTUI_HOST_WIRE_DELTA",
      webSocket: "caps record key acceptsDeltaFrames",
      android: "declareCapabilities key acceptsDeltaFrames"
    ),
    .init(
      "styleAppend",
      defaultValue: "false",
      wasi: "env SWIFTTUI_HOST_WIRE_STYLE_APPEND",
      webSocket: "caps record key styleAppend",
      android: "declareCapabilities key styleAppend"
    ),
  ]

  // MARK: - Shared wire tokens

  /// Frozen tokens emitted for ``FocusIndicator/Semantics``.
  package static let focusSemanticsTokens: Set<String> = HostContract.focusSemanticsTokens

  /// Frozen tokens emitted for accessibility announcements.
  package static let politenessTokens: Set<String> = HostContract.politenessTokens

  /// Frozen tokens emitted for accessibility-node live regions.
  package static let liveRegionTokens: Set<String> = HostContract.politenessTokens

  /// Frozen image-container tokens emitted on surface image records.
  package static let imageFormatTokens: Set<String> = HostContract.imageFormatTokens

  /// Frozen image-scaling tokens emitted on surface image records.
  package static let scalingModeTokens: Set<String> = HostContract.scalingModeTokens

  /// The focus-semantics wire token for the converged wire; the encoder
  /// consumes it directly and `HostWireTotalityTests` pins the emitted
  /// values.
  package static func focusSemanticsToken(
    _ semantics: FocusIndicator.Semantics
  ) -> String {
    switch semantics {
    case .none:
      "none"
    case .automatic:
      "automatic"
    case .activate:
      "activate"
    case .edit:
      "edit"
    }
  }
}
