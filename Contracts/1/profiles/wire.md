# SwiftTUI host wire profile 2

Profile ID: `swifttui.host-wire/2`. JSON Schema dialect: 2020-12.
The schema defines structure. This document defines semantics and admission;
passing the schema alone does not establish conformance. Package versions,
contract kit revisions and wire capabilities are separate.
Every `surface` record carries version 4. A record with `encoding: "delta"` is
a delta, a record without `encoding` is a full frame, and any other `encoding`
is invalid. A reader reports a record of any other version as unsupported and
keeps its last valid frame.

## Admission and evolution

Apply transport ingress limits first, then the 4 MiB record limit (RS through
payload, excluding LF), UTF-8 and nesting depth (at most 32), JSON structure,
field semantics, and session applicability. Grid axes are at most 1,024 and area
at most 65,536. Limits, canonical vocabularies and tuple arities are indexed in
`../schemas/host.schema.json`. Cells are exactly `[x,text,spanWidth,styleIndex]`.
A cell lies in the current grid, has positive span, follows its predecessor
without overlap, and references the effective style table. Omitted trailing
full-frame rows are empty; an empty delta row clears the retained row.

Writers never extend tuples. Unknown optional object keys are ignored. Display
vocabularies are open: unknown focus semantics is nonediting automatic focus,
unknown announcement politeness is polite, unknown live-region tokens are
unset, unknown image formats are skipped and unknown scaling modes fit. Unknown action names are never dispatched.
Optional is distinct from nullable: only styles and legacy scene titles/defaults
admit JSON null. A malformed optional action response is discarded locally;
its surrounding otherwise valid frame remains usable. Secure-field values are
never presented to accessibility clients.

Canonical writers emit ASCII decimal UInt64 IDs, bounded by
18,446,744,073,709,551,615. IDs are strings, never JSON numbers. Legacy action
ID ingress may normalize up to twenty decimal digits of zero padding. Signs,
separators, non-ASCII digits, empty IDs and overflow are invalid. Target tokens
are opaque, nonempty and distinct from presentation IDs. Text selection units
are UTF-16. Percent escapes decode once to valid UTF-8; LF, RS, percent and
colon in a value are escaped before framing.

The strict admission profile rejects duplicate JSON keys and nonfinite numbers,
including finite JSON exponent spellings that overflow the receiver's binary64.
A delta may jump generation numbers when its declared baseline exactly matches
the retained generation. Generation is not an acknowledgement watermark. Legacy
reader differences are retained as explicit expectations in the conformance
corpus; they are not permission for new writers to emit ambiguous records.

The optional `dragRegions` array gives visible cell rectangles whose pointer
hit target captures drags, sampled at cell centers in hit-test order. Scroll
bodies use `scrollRegions` so a host can test directional headroom. Both fields
describe the current frame in full, including on deltas. Omission means empty.

## Receiver transitions

| Event | Preconditions and commit | Failure and recovery |
| --- | --- | --- |
| Full frame | Validate all state-bearing fields, then replace grid, style table and metadata atomically. New epoch clears session image knowledge and pending requests. | Preserve the last valid presentation and request a keyframe. |
| Delta | Same epoch, dimensions and `baselineGen` as retained frame; apply validated whole rows atomically. `stylesBase`, when present, equals retained style count. | Preserve grid/styles and coalesce a keyframe request until repair. |
| Style append | Consumer declared `styleAppend`; concatenate at `stylesBase` and validate indices against the resulting table. | No partial splice; keyframe repair. |
| Image payload | Retain payload by opaque image ID; placement may omit bytes for a known ID. | A missing/evicted/failed image requests its ID; image repair does not invalidate grid state. |
| Image repair request | `scope=images`, with requested IDs; missing/empty IDs means all. | Retransmit requested payloads while preserving the raster baseline. |
| Keyframe repair request | `scope=keyframe`. | Invalidate raster baseline, preserve delivered image knowledge. |
| Action reply | Request ID and target exactly match an outstanding request in the current session. Settle it once. | Unissued, repeated, other-target or old-session replies have no effect. |
| Reset | Clear parser fragments, raster/image state and pending requests; retain no previous-session action target. | Late responses cannot settle new requests. |

Each action has four separate phases: validate encoding, enqueue, authorize at
dispatch, publish a correlated outcome. Queue acceptance does not imply runtime
acceptance. Runtime authorization checks target lifetime, modal scope, enabled
and read-only state, supported operation, and secure-text policy. Rejected input
emits no terminal keys. Unknown/malformed control records are discarded through
their LF. Partial records are buffered; an RS inside an admitted input command
abandons the fragment and starts a new control. Overflow discard continues
through LF even if it encounters RS. Connection replacement discards fragments.

Pending action retention is bounded (256 requests, 30 seconds) and targets
removed from a frame retire their requests. Request identifiers are not reused
within the lifetime of a host owner, including resets. App focus generation is
independent and is reset with the connection. Image recovery IDs are capped at
1,024, each at most 1,024 UTF-8 bytes; disappeared images retire pending repairs.

## Delivery profiles

WASI (`swifttui.wasi-command/1`) selects capabilities at startup from the documented
surface environment and advances encoding state when a record is encoded.
Input command boundaries are not read boundaries. Buffered input and terminal
escape handling retain event ordering. WASI's finite input queue can impose a
tighter per-command ingress budget; callers must observe delivery failure.

WebSocket (`swifttui.companion/1`) accepts one capability declaration per
connection. Acceptance starts a new epoch, baseline and image knowledge.
Encoding advances before asynchronous FIFO enqueue; failed sends do not rewind
that encoding state. The pump drops dependent queued batches and disconnects
the failed connection. Teardown retires its token and fragments/backlog. A replacement connection starts a
new session even if it selects the same scene. `sharedViewport` requires
`geometryRevisions`; pointer events echo the presented geometry/viewport.

## Negotiated editing input

A client declares `editingInputV2: true` and its local `editingConvention`
(`apple`, `desktop` or `unknownBrowser`). Unrecognized conventions resolve to
`unknownBrowser`. The client waits for a **presented** surface with an
`editingInputV2` object before sending any of the following records. An older
peer may ignore the declaration. Until acknowledgement, use only representable
legacy input. Legacy key and pointer masks have three bits and reject every
integer outside 0–7. Never strip an unrepresentable modifier.

Each full or delta surface supplies a complete acknowledgement. A decoder
uses this frame's object and never inherits the previous one. It gives the
opaque UTF-8 `target`, positive `generation`, document `revision`, last processed
`acknowledged` sequence (zero initially), Boolean `accepted` and `capture`
array. A new focus, document, modal scope, panel mode, binding set or connection
retires the generation. Only the listed cancelable chords can override browser
defaults. Browser navigation and system commands retain priority. An active
editing panel takes ordinary type-ahead. The optional `editor` names the focused
text input. Its `editable` flag, `panelActive`, caret, anchor bounds, selection rectangles in
scene cells and visible UTF-16 range describe the same committed presentation.
The accessibility node with the same action target supplies the value and
directed selection. Secure fields omit source text, selection, caret and ranges.

An optional `typingTransformed: true` acknowledges a successful `insert` that
Swift intentionally rewrote by overtyping or applying a writing option.
The field applies only to that sequence, target, generation and resulting
document and selection. It requires an editable, nonsecure input with no
active panel. A client may continue queued ordinary typing at the confirmed
collapsed caret. It must discard incompatible ranges and reconcile all
other unexpected results from the authoritative surface. An application
binding that rewrites the result does not receive this acknowledgement.

The `key2`, `textEdit2` and `clipboardResult2` bodies are single JSON objects.
See [the schemas](../schemas/host.schema.json) for field names and exact variants.
Every body has a positive connection-local `sequence`, the exact `target` and
`generation`. Sequence, generation, revision and request IDs are canonical
UInt64 decimal strings. A sequence must exceed the last processed sequence.
A rejected fresh request advances the acknowledgement with `accepted: false`
and the current authoritative state. Malformed input has no effect.

| Record | Semantics |
| --- | --- |
| `key2` | Named key or one non-control grapheme with modifier bits Shift 1, Alt 2, Control 4, Command 8, Hyper 16 and Meta 32. Phase is `press` or `repeat`. A character may include one alternate base character. Lock flags are metadata. |
| `textEdit2` | Quote the base `revision`. Supply one command, or a half-open UTF-16 replacement range `start..<end`, `replacement`, resulting directed `anchor` and `head`, and a phase. Offsets are nonnegative JSON integers through 2,147,483,647. |
| `clipboardResult2` | Return the current client's outstanding `requestID` once. A successful read carries `outcome: "text"` and `text`. A successful write uses `confirmed`. Other outcomes are `denied`, `failed` and `timeout`. A cut deletes its slice only after a matching confirmed write. |

Use `insert` for typed insertion at the current selection, `commit` for the
final IME or replacement edit, `paste` for literal paste and `selection` with a
zero range and empty replacement for a selection-only move. Source and result
offsets must be grapheme boundaries. Secure fields use their private selection
for insertions and never issue clipboard writes.
During composition the client retains the preedit locally and commits once.

While `panelActive` is true, send typed, pasted and composed panel text
with the same `insert`, `paste` and `commit` phases. Supply a nonempty
`replacement`, set `start` and `end` to zero and set both `anchor` and
`head` to the UTF-16 length of the replacement. Omit drop coordinates.
An Edit filter or search prompt consumes this text even on a read-only
document. A suggestion or definition over an editable document can dismiss
and apply the text at the editor's current selection. Only typed insertion
can trigger overwrite or automatic rewriting. A change between a prompt,
writing assistance and a review changes the generation. Never resubmit an
old panel's input to its successor.

A plain-text drop uses `paste` with `dropX` and `dropY` in presented scene
cells. Set range and selection fields to zero. The focused editable control
maps the point to the nearest insertion position and inserts the dropped text.
Reject a partial point, an out-of-bounds drop, a secure field or a stale target.

Send one outstanding transaction and queue dependent operations in order.
Advance only on the matching successful acknowledgement and an agreeing
authoritative value and directed selection. On rejection, divergence, retirement
or reset discard the dependent chain, restore the current frame and abandon
unresolved clipboard work. A fresh gesture can request a new operation.
If a trusted paste event supplied text for the acknowledged shortcut,
return it to the matching read request before sending later edits or
focus changes. A delayed clipboard service reply still requires the original
request, target, revision and selection.

The `mouse2` command prefixes the usual pointer sample with geometry revision,
viewport revision (zero when absent), pointer ID (0–2,147,483,647), click
count (0–255) and touch flag (0 or 1). Its independent modifier suffix accepts
0–63. No other pointer command changes its mask.

The editing limits are 512 captured chords, 16,384 UTF-8 bytes per target,
256 UTF-8 bytes per character and 1,048,576 UTF-8 bytes per replacement or
clipboard text. Escaping still counts toward the 4 MiB record budget, and
the selected transport can have a tighter input limit.

## Relative accessibility paths

The optional capability `relativeAccessibilityPaths` defaults to false.
A browser declares it in WebSocket `caps` or sets
`SWIFTTUI_HOST_WIRE_RELATIVE_ACCESSIBILITY_PATHS=1` at WASI startup.
Without the capability, each accessibility node has a string `id` and an
optional string `parentId`.

With the capability, a writer may replace those two fields with a single
`id: [parentIndex, suffix]`. The index is a nonnegative integer strictly
less than the current row's zero-based position in this frame's
`accessibilityTree`. The suffix is a string that starts with `/`, including
that separator. Omit `parentId` on this row. A tree may mix both forms.

Read in array order. Set `parentId` to the referenced row's expanded ID and
`id` to that string followed by the exact suffix. Apply no decoding or
normalization to the paths. Both full and delta frames start with an empty
index. References never cross a frame boundary. Action targets and other
identity fields keep their original spelling.

A reader rejects the frame before committing any state if a reference is
invalid or if a tree using this form would exceed 4 MiB of expanded UTF-8
`id` and `parentId` strings in total. Count the inherited bytes before
concatenation. The ordinary record and entry limits still apply.

## Ordered scene catalogs

Canonical JSON uses `defaultSceneId`. Readers accept the historical
`defaultSceneID` and descriptor arrays. A valid explicit ID wins over flags;
without one, select the sole true flag, otherwise the first scene. Conflicting
explicit keys, unknown explicit IDs, duplicate IDs, nonboolean flags and
multiple true flags without an explicit ID are errors. Legacy missing/null
titles are allowed. Native empty discovery has no default; browser mount
requires a scene. Writers derive all compatibility flags from the selected ID.
The native manifest CLI retains its historical key spelling for deployed tools.
