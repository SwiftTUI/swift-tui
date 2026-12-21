# Host Wire Contract

This document is the normative description of the converged host wire at
`HEAD`. It covers record shapes, cross-frame state, capability ingress,
transport ratchets, and current consumer obligations. The versioned
[public contract kit](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.1/Contracts/1/README.md) owns schemas, grammar, generated
leaf definitions and the offline conformance runner. `HostWireSchema` retains
the Swift source-property mappings and checks them against those generated
field sets. This document explains the runtime details behind the kit's profiles.

For host ownership and execution modes, see
[HOSTS-AND-PLATFORMS.md](HOSTS-AND-PLATFORMS.md). This contract covers the
host wire stream shared by the WASI browser host and localhost WebHost.
The terminal uses a separate native protocol.

## Strict admission and session correlation

Browser readers reject malformed UTF-8, duplicate JSON keys,
nonfinite binary64 values (including overflowing exponents), and extended cell
tuples. State-bearing failure preserves the previous presentation and coalesces
a keyframe repair; a matching delta cannot cancel that repair. A replacement
full frame reanchors the baseline. A generation jump is valid when its declared
baseline matches. Unknown optional object keys remain ignorable.

Accessibility replies settle only the exact outstanding request ID and target
in the active session. Malformed optional replies are discarded locally. Pending
requests expire after 30 seconds, are capped at 256, and retire when their target
or session disappears. An epoch change counts as a new session even when the
application reuses its frame sequence or target text. IDs are not reused on
reset. Request IDs are lossless ASCII decimal UInt64 strings; command writers
normalize bounded legacy zero padding before framing.

## Admitted raster rows

A raster may omit trailing empty rows. A full frame omits those row arrays;
a delta replacing a missing row sends an explicit empty array, clearing any
previous contents. A wide lead clipped by the grid retains its glyph and uses
the remaining grid columns for both the cell tuple and its hyperlink span.
Style opacity is normalized to `0...1`; NaN becomes zero. Serialized style
numbers are always finite.

## Record framing and shapes

Browser host render-style controls and `SWIFTTUI_RENDER_STYLE` accept optional
`reduceMotion: "true" | "false"`. The string tokens are intentional: older
style codecs accept unknown string fields, while an unknown boolean would
invalidate their whole style record. Absence preserves runtime configuration.
The layout snapshot captures this preference with geometry and theme;
`SWIFTTUI_REDUCE_MOTION=1` still forces reduced motion regardless of host input.
Browser media-query changes update this style live. `AnimatedImage` then emits
its first PNG frame while reduced, and the browser presents the producer's
selected frames while active. Raw GIF payloads are static first-frame images
in both browser presenters; they have no independent browser animation clock.

Style color fields retain their existing RGB hex representation. Optional
`appearance.alpha` and `theme.alpha` objects map color field names to decimal
alpha strings; `appearance.paletteAlpha` maps palette indexes to alpha strings.
These additive fields preserve alpha without eight-bit quantization, while
older readers continue to understand the RGB fields. Opaque colors need no
extension and keep their existing bytes. Supplied alpha values must be finite
and in `0...1`. A legacy hex color's alpha is used when no override is present.

Host JSON writers share one string escaping rule and byte counter: C0, DEL,
and C1 controls are escaped. This applies to surface records, style transport,
scene manifests, and CLI scene responses. Admission counts the emitted bytes.

Every typed record is UTF-8 and has the same outer framing:

```text
0x1E <record-type> ":" <payload> "\n"
```

The Swift encoder currently emits four record types:

| Record | Payload |
| --- | --- |
| `surface` | A JSON object containing a full or delta surface frame. |
| `clipboard` | A JSON object containing text requested for the system clipboard. |
| `runtimeIssue` | A JSON object containing a runtime warning or error. See [Runtime issues](#runtime-issues). |
| `frameDiagnostic` | A JSON object containing the format plus its header and fields. |

The input parser accepts terminal bytes mixed with RS-prefixed control
records: `geometry`, `resize`, `style`, `caps`, `pointer`, `resync`,
`accessibility`, `key`, `mouse`, `mouseGeometry`, `mouseViewport`, `paste`,
and the negotiated `key2`, `textEdit2`, `clipboardResult2` and `mouse2` forms.
It buffers a partial control record until newline. Malformed or unknown controls
are dropped. They are not terminal input. The `accessibility` record format is
documented in [ACCESSIBILITY.md](ACCESSIBILITY.md). The `geometry`,
`mouseGeometry` and `mouseViewport` formats are in
[Captured browser geometry](#captured-browser-geometry).

A pointer record is
`mouse:<kind>:<x>:<y>:<button>:<deltaX>:<deltaY>:<modifiers>`; the
`mouseGeometry` and `mouseViewport` forms below prefix revisions to the same
fields. `x` and `y` are decimal cell coordinates,
`[+-]digits[.digits][(e|E)[+-]digits]` with at least one mantissa digit, so
every spelling JavaScript's `String(number)` produces for a finite number is
valid; hexadecimal, infinity and NaN spellings are not. `deltaX` and `deltaY`
are decimal integers. Coordinates and deltas have a magnitude of at most
16,777,216 (2^24, `HostWireBudget.pointerMagnitude`) on every platform,
including wasm32's 32-bit `Int`. A record outside this grammar or bound is
dropped.

Wheel deltas are signed integer counts of terminal cells, the unit of
`ScrollWheelEvent`. Positive `deltaX` scrolls right and positive `deltaY`
scrolls down, matching the SGR wheel buttons: 64 is `deltaY` -1, 65 is +1, 66
is `deltaX` -1, and 67 is +1. A host converts its device units to cells before
it sends a record:

- Pixel and point deltas divide by the presented cell pitch, the same pitch
  that pointer hit-testing uses.
- A line is one cell.
- A browser page is the presented grid on that axis.

The browser carries sub-cell travel per axis to the next wheel event,
drops it when the direction reverses, and sends no record for an event
without a whole cell. The receiver coalesces consecutive wheel events, whether
from records or from SGR notches, by summing their deltas when they share a
cell, modifiers, location precision and geometry revision. A sum that would
overflow `Int` stays as separate events.

The browser host (`swift-tui-web`) limits each axis of one record to 16 cells
and discards the excess.

The 16-cell bound is host policy, not grammar. A receiver must accept any delta
within the 2^24 bound above.

`pointer` is the only control record whose payload is `key=value` tokens
rather than positional fields:

```text
0x1E "pointer:" <key> "=" <value> [":" <key> "=" <value> …] "\n"
```

`panning` is the only key today. `panning=1` declares that the client's
native interaction paradigm scrolls by dragging content directly, which is
true of touch devices and coarse-pointer browsers and false of desktop
pointers. Absence of the record means the desktop paradigm, so a page bundle
that predates it behaves exactly as before. Unrecognized keys are skipped and
a record carrying only unrecognized keys is dropped, so a later key can be
added without changing this record's arity.

Unlike `caps`, this record is live on every ingress including the in-process
WASI transport: it describes the browsing device rather than the decoder, and
a device can change paradigm mid-session without reconnecting.

Every `surface` record carries `version: 4`, and has one of two shapes:

- A full frame has `styles` and `rows`, and no `encoding`.
- A delta has `encoding: "delta"` and replaces `rows` with `deltaRows`.

A record with any other `encoding` is invalid. Optional fields such as `epoch`,
`gen`, links, the focus indicator and preferred grid size can appear in both
shapes without changing the version. The encoder emits
a delta only after a consumer declares `acceptsDeltaFrames` and establishes
a compatible baseline. The record also carries `baselineGen`.

### Runtime issues

A `runtimeIssue` record has these fields:

| Field | Value |
| --- | --- |
| `severity` | `warning` or `error`. |
| `code` | The stable name of the issue, such as `identity.duplicateEntity`. |
| `message`, `description` | The message alone, and the whole line that a log shows. |
| `origin` | Who caused the issue: `app`, `terminal`, `host`, `system` or `framework`. |
| `identity` | Optional. The identity of the view that raised the issue. |
| `viewType` | Optional. The type of the view whose `body` raised the issue. |

A reader accepts a record without `origin`.

A full frame of the WebHost and WASI transports carries `debugBuild: true` when
the application is a debug build. A browser writes every issue to its console,
and shows the issues on the page only after a frame with that field. No other
transport emits the field, and a delta never carries it.

## Assistive focus and named navigation

Full and delta frames may carry `accessibilityFocusRequest` with a decimal-string
UInt64 `generation` and an optional opaque `target`. An absent target requests
clearing semantic focus. Hosts apply each increasing generation once; a repeat
frame must not take focus back after the user reviews elsewhere. This serial is
independent of keyboard focus and frame sequence. Accessibility nodes may carry
`isAccessibilityFocused` and a unique array of nonblank `navigationCategories`.
Older consumers ignore these additive fields.

The parameterless `accessibilityFocus` and `accessibilityBlur` input actions report
observable semantic DOM focus. They use the ordinary correlated action envelope,
opaque target lifetime and published modal-scope guards. They can review disabled
controls but never activate them, and do not change terminal keyboard focus.
They do not report a reader's unobservable virtual cursor.

## Evolution rules

The following rules are load-bearing:

1. Unknown JSON object keys are additive and must be ignored. New optional
   data ships as a new key. Absence means that feature is not present.
2. Cell, rectangle, point, size, hyperlink, and damage tuples are frozen. The
   browser decoder requires their exact arity. Extend the enclosing object with
   a parallel key because deployed browser decoders reject added tuple slots.
3. The version changes only when a reader of the old one would misread a
   record: a field has another name or another meaning. Additive fields do not
   change it. Both shapes of a record carry the same number. No release carries
   version 4 yet, so an optional field can still join it.
4. A new record shape under the same version requires a named capability in
   `HostWireCapabilities`, with an ingress and an absence-means-current-bytes
   default for every transport.
5. String token vocabularies are manifest-frozen for emission but open-world
   at decoding. Extending an emitted vocabulary requires both a
   `HostWireSchema` manifest edit and review of every decoder's degradation
   default. An unknown string must not reject an otherwise-structural frame.

Browser decoders accept exactly one `surface` version and report
any other as unsupported, older ones included. Versions 1 to 3 have other field
names, and a decoder that read them would drop the focus indicator and refuse
a frame with a picker without naming the cause. The app and its host therefore
move to a new version together. This skew guard is separate from capability
negotiation. There is no encoder-side version ceiling.

## Allocation budgets

The wire has fixed admission limits, independent of version/capability
negotiation. These limits apply to legacy unstamped records too. Ordinary
records keep their existing bytes; over-budget records that older hosts
accepted are now refused. Native terminal grids are outside this host-wire
policy.

| Resource | Inclusive limit | Admission point |
| --- | --- | --- |
| Encoded record | 4 MiB (4,194,304 UTF-8 bytes), including RS and record name, excluding terminal LF | Browser byte framing before text decoding/JSON parsing; Swift before growing encoded output |
| Incomplete input/output record | Same 4 MiB; the input introducer counts as one byte | Swift WASI/WebHost input parser and browser output parser, across arbitrary chunk boundaries |
| WebSocket message envelope | 8 MiB, possibly containing several records | Server frame/message admission; browser before copying a string or Blob to bytes |
| Grid | Each axis 0…1,024 cells; area at most 65,536 cells | Producer size ingress before raster creation; consumer before baseline retention, row expansion, or painting |
| Full rows / delta rows | At most grid height; delta row indexes unique and inside the grid | Before copying a delta baseline |
| Cells in a row | At most grid width; ordered, nonoverlapping positive spans contained in the row | Before row retention or expansion |
| Cell text | 256 UTF-8 bytes per lead cell | Before producer escaping or consumer row retention |
| Retained styles | `max(1,024, grid area + 1)` entries, including null; append base plus append count must fit | Before concatenating an appended table |
| One style's content | 1,024 accounting units: 8 for each JSON value (including strings and containers), plus UTF-8 bytes in object keys and string values | Before retaining a style; avoids host-specific JSON number spelling or slash escaping |
| Image placements / recovery IDs | 1,024 entries; image/recovery ID at most 1,024 UTF-8 bytes | Before image mapping/retention and recovery admission |
| Accessibility nodes, announcements, scroll regions, link targets | 65,536 entries per table, also subject to the record byte cap | Before consumer model construction |
| Link and damage rows/ranges | At most grid height rows, unique row indexes; at most grid width ranges per row, endpoints within grid | Before range expansion; link runs ordered/nonoverlapping, damage ranges may be unordered/overlapping |
| Preferred grid dimensions | Same axis/area limits as the grid when both dimensions are supplied | Before passing preferences to host layout |
| Consumer JSON nesting | 32 object/array levels, including unknown additive values | Lexical scan before JSON parsing |
| Raster/image dimensions | At most 8,192 pixels per axis and 16,777,216 pixels per bitmap | Before browser canvas sizing; before default browser PNG/GIF/JPEG decode; also checked on declared image pixel sizes |

Product checks use bounded operands or widened arithmetic. A dense 256×256
text frame remains supported. A 65,537-cell rectangular grid cannot be formed
within the axis limit (65,537 is prime); the shared corpus therefore tests
255×257, 256×256, and the next fixed-height size, 257×256.

Transport backlog limits apply in addition to record admission. WebHost's
existing 4 MiB outbound budget includes terminal LF and active writes, so an
otherwise empty queue can carry at most 4,194,303 record bytes plus LF. A
decoder-admissible record that exceeds available outbound capacity follows
the existing WebHost backlog-disconnect policy below.

Browser framing counts incoming bytes, including incomplete UTF-8 sequences,
without first decoding or concatenating the entire incoming chunk. On overflow
it drops the buffered fragment, emits one small `surfaceDropped` record, and
discards bytes through the next LF. RS inside the rejected line does not restart
framing. EOF clears that discard state. A refused WebSocket envelope is dropped
as a whole and resets its incomplete fragment. Swift input framing follows the
same discard-through-LF rule and produces no input event for a rejected command.
Rejected resizes retain the current grid; an oversized configured initial grid
uses 80×24.

Consumer refusal never replaces the last accepted baseline or advances its
generation. Budget failures request one deduplicated keyframe repair until a
full frame arrives; there is no diagnostic copy of rejected payload bytes.
Browser deltas that still name the retained baseline can apply. The browser
checks delta rows, spans and styles before updating that baseline.

Swift encoding uses candidate delivery state, bounded component collection,
and a byte-counted output builder. Renderer damage from an older grid or
with duplicate rows is clipped and normalized before wire encoding. If a surface
exceeds the budget and carries an accessibility tree, the encoder retries from
the last delivered state with that entire tree omitted. This covers oversized
labels, editable values, aggregate text, node count, and encoded JSON overhead.
Values are never truncated. A successful retry admits the visual frame and
clears the host's previous accessibility tree, on both full and delta frames.
The complete tree returns automatically on the next frame that fits. Other
metadata retains its normal validation and admission rules.

The first successful omission in an episode reports the fixed warning
`accessibility.budgetExceeded` to the run log (`RuntimeIssueSink.runLog`).
Diagnostics stay outside the surface record because appending a diagnostic
could overflow WebHost's outbound byte budget.
Repeated omitted frames do not repeat the warning; an admitted complete tree or
a new negotiated encoding epoch starts a new episode. The internal encoding
outcome also returns the warning separately. Omission is a degraded accessibility
state, not full assistive conformance; applications should keep visible semantic
content within the published wire budget.

If the retry also fails, surface encoding emits a fixed
`surface.budgetExceeded` runtime issue, preserves generation/style/image
delivery state, and forces the next admitted surface to be full. Over-budget
clipboard writes fail with `ClipboardFailure` (`overWireBudget`) before queue
admission. Image transmit-once
history is capped at 1,024 IDs. At the cap the encoder forgets only IDs that
the record being encoded does not place, so forgetting causes a later payload
retransmission but never re-sends a payload that record could omit.

Canvas backing stores reduce their rendering scale to fit the pixel budget;
CSS geometry and input coordinates retain their original scale. Image decode
admission reads actual container dimensions rather than trusting `pixelSize`.
Malformed/unsupported image containers are omitted by the default painter,
using the existing bounded image-recovery behavior. Custom browser image
decoders remain responsible for their own native allocations.

These are per-resource limits, not a total process-memory promise. JSON object
overhead, caller-owned input chunks/strings, authored raster/image sources,
image decompressor scratch/animation storage, and OS buffers have separate
lifetimes. Retained row text and appended styles are bounded even across an
arbitrarily long stream; the record cap alone would not achieve that.

`Fixtures/Transport/wire-budget-boundaries.json` contains shared boundary
recipes (not multi-megabyte padding files). Swift tests verify the policy and
producer/input paths; both consumer suites materialize the same recipes,
including non-ASCII byte boundaries, and test refusal/recovery. The coordination
gate for wire fixtures byte-compares all three copies.

## String token vocabularies

The public schema generates the frozen emitted sets used by `HostWireSchema` for focus semantics,
announcement politeness, accessibility live regions, image formats, and image
scaling modes. Consumers normalize unknown strings at the point where a token
affects behavior:

| Unknown token | Browser degradation |
| --- | --- |
| Focus semantics | `automatic` |
| Announcement politeness | `polite` |
| Accessibility-node live region | Ignored |
| Image scaling mode | Use the supplied bounds and clip. A host that interprets the mode locally falls back to `fit`. |
| Image format | Skip that image only |

Unknown image formats do not reject the frame or suppress sibling images.
Structural type errors remain frame-invalidating. Open-world treatment applies
only when the field is otherwise a string.

## Cross-frame encoder state

`HostWireEncodingState` has four stateful axes. It carries record identity and
repairable baseline/image state, but still has no delivery acknowledgement.

### Encoding epoch and record generation

Each newly negotiated encoding state receives a process-local `UInt32`
`epochID`. Records emitted from that state carry the additive-optional keys
`epoch` and `gen`. `gen` begins at 1 and increases once for every full or delta
record the encoding state commits. A delta also carries `baselineGen`, the
generation immediately preceding it in that epoch.

The encoder owns the tuple `(epoch, gen)` independently of the runtime frame
`sequence`. Rebuilding the encoding state after an accepted WebSocket
capability declaration allocates a new epoch. Repairing an existing state
keeps the same epoch.

These fields are optional in the schema for legacy compatibility but are
always emitted by the current Swift encoder.

### Ordered blended image preparation

Full and delta records use the same portable ordered-image preparation before
encoding `images`. Upper blended images include preceding image pixels and
intervening cell occlusion in their captured backdrop. They travel as ordinary
PNG attachments, preserving the existing protocol version and decoder paths.
Changes to a lower image's content, geometry or opacity invalidate a dependent
variant. The upper image's own opacity remains placement metadata. This does not
add a general ordered cell/image scene to the wire format.

### Transmit-once images

`knownImageIDs` records which payloads were transmitted within one encoding
state. The first appearance of an image ID includes `dataBase64`. Later
appearances retain the image's geometry and metadata but omit the payload.
The additive `opacity` field is a normalized `0...1` placement value. It is
metadata, not image content: an opacity-only update retains the same image ID
and does not retransmit `dataBase64`; every host reapplies the current value
when it paints the placement.
Reconstructing the encoding state empties the set and causes payloads to be
sent again.

A `resync:{"scope":"images","ids":[...]}` uplink removes those IDs from the
set so their next appearance includes payload bytes again. Omitting `ids`, or
sending an empty list, clears the whole set. The encoder still has no
downlink acknowledging which images a consumer retained.

Consumers can keep decoded images in bounded caches. A payload-less record with
an uncached ID is a recoverable miss. The consumer admits eligible missing IDs
to an `images` resync request, subject to its documented resource bounds. The
accepted surface frame still advances. An unresolved
image is absent, or an existing cached image remains visible, until a
payload-carrying appearance repairs that ID. Requests are deduplicated per ID
while outstanding. A consumer retries a delivery failure only when its
transport defines that failure as retryable.

The browser canvas painter retains a first-seen payload through at most three
decode attempts. It drops the retained base64 after decode succeeds. It requests
the ID after the retry budget ends or after a payload-less record misses its
cache. It tracks at most 256 unresolved entries and 64 MiB of retained
payload. The consumer defers overflow and can retry it on a later presented
frame instead of admitting it immediately. Browser
resync admission is capped at 1,024 outstanding IDs. A successfully delivered
request stays deduplicated while its ID remains present and unresolved. Payload
arrival, removal from a presented frame, or an encoding epoch reset clears the
request. Disappearance therefore lets a later reappearance
request the ID again.

### Delta baseline

`hasBaseline` and `baselineSize` are the entire baseline currency. A full
frame establishes a baseline. A later frame can be a delta when all of these
conditions are true:

- delta emission is enabled.
- damage is non-`nil`.
- the baseline grid size equals the current grid size.
- damage does not request a full text repaint or graphics replay.

The state does not retain baseline rows. A delta identifies its immediately
preceding record through `baselineGen`. Together with `epoch`, a consumer can
reject a stale, reordered, or non-contiguous delta. A
`resync:{"scope":"keyframe"}` request clears `hasBaseline`, so the next record
is full in the same epoch and consumes the next generation.

### Persistent style epoch

A full frame builds a first-appearance-ordered style table and, on a
delta-capable stream, starts a new persistent style epoch. Each delta interns
new styles into that table.

How a delta *transmits* that table depends on one negotiated bit:

| `styleAppend` | Delta `styles` | `stylesBase` |
| --- | --- | --- |
| Undeclared (deployed default) | The entire accumulated table | Absent |
| Declared | Only the styles this record added | The retained table's length |

The append shape is negotiated rather than additive because its *presence*
changes how `styles` must be read. A decoder that replaces its table wholesale
mis-indexes every style in the record. A consumer that declared
`styleAppend` splices `styles` onto its retained table at `stylesBase`. If
`stylesBase` does not equal that table's length, the consumer refuses the record
and requests a keyframe. Splicing at the wrong offset silently repaints cells in
the wrong style, which is strictly worse than refusing and recovering.

The full retransmit it replaces was measured at Stage SV as 69.7% of
late-record bytes in a style-churning epoch. The append shape cuts a
300-frame 80×24 opacity-fade run by 62.9% overall and 75.8% across its last
50 frames.

The table budget is `max(1,024, grid area + 1)`, including the explicit
`null` style in slot zero. If a delta exceeds the budget, encoding falls
back to a full frame and starts a new style epoch.

## Where state ratchets

Encoding mutates the state before any transport has proof that a consumer
retained the bytes.

| Transport | Current ratchet |
| --- | --- |
| WASI browser | Capabilities and state are created with the transport. `present` encodes and mutates state, then synchronously writes the complete record to stdout. A write error can occur after the mutation. There is no acknowledgement. Reloading constructs a fresh transport. A parsed `resync` record mutates the existing state under its mutex. |
| Localhost WebHost | `present` encodes and mutates state before enqueuing bytes on the asynchronous FIFO sink pump. Send completion and failure are observed later through `drain` or a subsequent enqueue. An accepted `caps` declaration replaces all encoding state and begins a new connection epoch. `resync` instead repairs the current epoch under the same state mutex. Whether a record is *delivered* is a separate decision the channel makes from its connection phase — see [WebHost connection lifecycle](#webhost-connection-lifecycle). |

The WASI and WebHost rows are encode-time epochs. A failed write, a failed
asynchronous send, or a consumer eviction does not roll the encoder state back.

## Capability ingress

`HostWireSchema.capabilityMappings` defines the following capabilities.

| Capability | Default | Effect |
| --- | --- | --- |
| `acceptsDeltaFrames` | `false` | Permits delta records after a full baseline. |
| `styleAppend` | `false` | A delta carries `stylesBase` plus only the styles it added, instead of the whole accumulated table. |
| `geometryRevisions` | `false` | Full and delta frames acknowledge geometry support with revision zero, then echo the positive revision captured before layout. |
| `sharedViewport` | `false` | With `geometryRevisions`, permit a producer-bounded common grid and optional `viewportRevision`; used by terminal companions. |
| `relativeAccessibilityPaths` | `false` | Permit a node to refer to a parent earlier in the same accessibility tree. |
| `editingInputV2` | `false` | Publish a focus-scoped capture list and acknowledge versioned browser input on full and delta surfaces. |
| `editingConvention` | `unknownBrowser` | Resolve keyboard bindings for this input device. Recognized values are `apple`, `desktop` and `unknownBrowser`. |

Absence begins with full-frame output. A rejected declaration leaves the
existing state unchanged. Each accepted declaration constructs the whole
encoding state rather than patching one field.

The ingress lifecycle differs by transport:

- **WASI browser: construction only.** `SWIFTTUI_HOST_WIRE_DELTA` is resolved
  once when the transport is built. Runtime `caps` input is deliberately
  ignored because reload creates a new in-process transport.
- **Localhost WebHost: once per connection, before any surface record.** The
  browser client sends one `caps` object declaring the named bits after
  opening a socket. A repeated known key rejects the entire declaration,
  including when one spelling uses a JSON escape. Unknown keys and mistyped
  known values are ignored. The channel accepts a
  declaration from the current connection only while the connection is in the
  pre-capabilities phase. A second declaration on the same connection does not
  start a new epoch. An accepted declaration clears the delta baseline and transmitted-image
  set, marks the session surface-active, and requests a refresh.

`SWIFTTUI_SURFACE_MAX_VERSION` is retired and inert. Versions are decoder
shape guards, not negotiated ceilings.

## Browser editing

Advertise `editingInputV2` and `editingConvention` in the WebSocket declaration.
A WASI host sets `SWIFTTUI_HOST_WIRE_EDITING_INPUT_V2=1` and
`SWIFTTUI_HOST_WIRE_EDITING_CONVENTION` at module startup. The client waits
for an `editingInputV2` object in a painted surface. The
[wire profile](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.1/Contracts/1/profiles/wire.md#negotiated-editing-input)
defines the records, limits, admission rules and acknowledgement lifecycle.
The [host schema](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.1/Contracts/1/schemas/host.schema.json) contains executable
definitions for the frame field and each JSON body.

The active record identifies the focused control by its opaque action target
and generation. A focused editor also supplies its revision, editability and
visible selection geometry. The accessibility tree supplies the native
input's value and directed UTF-16 selection. Secure input publishes neither.
The capture list combines active application shortcuts, exact key handlers and
editor bindings for the client's convention. The browser reserves system and
navigation commands and keeps marked text in the native element until commit.

With a panel open, a paste or composition retains its phase. The panel
receives a range relative to an empty input. A prompt edits its own
query. Typing over a definition or suggestion can return to the document,
where a paste or IME commit must remain literal even in overwrite mode.
Discard queued input if the destination changes generation. For a paste
key with a trusted native payload, answer the matching clipboard read
before sending a following edit or click. This keeps Save in sync with
the text the user just pasted.

When overwrite or a writing option changes the result of ordinary typing,
the accepted frame may include `typingTransformed: true`. A browser can
continue queued typing at the new caret. A change made by an application
binding, an intervening selection change or a different target invalidates
that acknowledgement. A stale key cannot delete from a replacement document
while the previous frame is still visible.

An editor in an accessibility representation can receive browser focus
through its published focus action even when it has no keyboard stop on
the Canvas. Swift checks the action target, document and modal scope on
each presentation and each input. Removal, replacement or a move to another
control retires that grant. Rebinding a mounted editor invalidates the
action target even if the new document has the same text. For a secure
editor, changing the text externally also expires the target because the
client has no readable value to compare. Ordinary local typing keeps the
target stable. Once editing is negotiated, text and selection
changes to a live editor require `textEdit2`. Legacy accessibility setters
cannot supply the generation and revision and are rejected.

The following payloads illustrate a captured Command+Right, a final composition
and a failed clipboard read. Each line begins with RS on the wire and ends in LF.

```text
key2:{"sequence":"1","target":"field","generation":"3","key":"arrowRight","modifiers":8,"phase":"press"}
textEdit2:{"sequence":"2","target":"field","generation":"3","revision":"6","phase":"commit","start":0,"end":0,"replacement":"日","anchor":1,"head":1}
clipboardResult2:{"sequence":"3","target":"field","generation":"3","requestID":"2","outcome":"denied"}
```

Every surface repeats the last processed sequence and its acceptance. Repeated
paints cannot enqueue duplicate clipboard operations. A browser keeps a
single outstanding transaction and a FIFO of dependent edits. A rejection,
target change or divergence restores the current document. A reconnect
retires pending edits and requests before the new client negotiates.

With a legacy peer, use `key`, `paste` and typed accessibility actions.
The legacy key and pointer masks are 0–7. Reject a larger mask as a whole.
Only negotiated `key2` and `mouse2` records can carry Command and the other
high bits. A `mouse2` sample carries the geometry revision, viewport revision,
pointer ID, click count and touch flag ahead of the normal sample fields.
Zero revisions denote absent correlations. On a negotiated editor a plain-text
drop uses a `textEdit2` paste at a validated cell in the editor's viewport.

## Relative accessibility paths

The browser declares `relativeAccessibilityPaths` in WebSocket `caps` or sets
`SWIFTTUI_HOST_WIRE_RELATIVE_ACCESSIBILITY_PATHS=1` at WASI startup. Without
the declaration, the producer sends literal string IDs as before.

On a negotiated stream, a full frame or delta can mix literal IDs with
`"id":[parentIndex,"/suffix"]`. The index addresses a strictly earlier row
in **this record's** `accessibilityTree`, starting at zero. The compact row
omits `parentId`. The reader restores it from the indexed row's expanded ID
and appends the suffix verbatim to form the child's ID. Neither Unicode
normalization nor splitting on slashes is part of this operation. Unrelated
paths and parents that have yet to appear stay literal.

The producer charges both expanded strings to its usual metadata budget.
The browser checks the decoded IDs and parent IDs against a combined 4 MiB
UTF-8 limit before building the expanded paths. The
[wire profile](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.1/Contracts/1/profiles/wire.md) specifies the rejection rules.

## Captured browser geometry

The browser declares `geometryRevisions` in WebSocket `caps`, or sets
`SWIFTTUI_GEOMETRY_REVISIONS=1` when constructing WASI. A capable producer
first emits optional `geometryRevision: 0` on a surface frame. The browser
waits for this acknowledgement before sending the new controls; older producers
ignore the declaration and keep the legacy `resize`/`mouse` path.

All controls are RS-prefixed and LF-terminated:

```text
geometry:<revision>:<columns>:<rows>:<cellWidth>:<cellHeight>
mouseGeometry:<revision>:<kind>:<x>:<y>:<button>:<deltaX>:<deltaY>:<modifiers>
```

Positive revisions are strictly increasing JavaScript-safe integers
(1…9,007,199,254,740,991), parsed as `UInt64` on wasm32. Grid dimensions use
`HostWireBudget`; cell pitches are integral CSS pixels in 1…8192. Coordinates
are finite fractional cell coordinates in the pointer-record grammar above.
The transport atomically captures grid,
cell metrics, appearance, theme, pointer capabilities and revision before each
layout acquisition. Full and delta frames echo that captured revision, including
same-grid metric changes and empty damage. Revisions do not replace delivery
`epoch`/`gen`, and every delivered delta must still be decoded.

A shared terminal/browser scene also emits optional positive `viewportRevision`
when `sharedViewport` and `geometryRevisions` were declared. It changes when the
producer's common grid changes, including physical-terminal
changes independent of a browser request. Terminal-origin pointers require the
committed session and viewport revision, so browser-only pixel pitch changes do
not block fresh terminal clicks. A browser may accept a bounded grid no larger than its
requested dimensions, still with the matching browser geometry revision. It
publishes pointer metadata only when that frame is painted. The corresponding
record is `mouseViewport:<geometryRevision>:<viewportRevision>:<kind>:<x>:<y>:<button>:<deltaX>:<deltaY>:<modifiers>`.
The legacy resize path uses browser revision zero. A measured Canvas grid uses
its positive request revision. The browser and viewport revisions must match
the current producer configuration and committed interaction map. The viewport revision is a positive JavaScript-safe
integer; browser revision zero is allowed only in this shared-viewport record.
WASI owns its requested grid and does not emit this extension.

After the first positive request, a transport ignores legacy resizes. Pointer
records retain their revision through parsing, coalescing and the async input
queue. Application-time routing requires both the current geometry request and
the applied interaction map to match. Geometry changes cancel pressed, gesture,
hover and momentum state without synthesizing an activation. WebSocket input
also carries a private session token, so a reconnect cannot reuse another
connection's queued pointer event. Reconnect acknowledges revision zero again.

The `mouse` and `mouseGeometry` kind `cancelled` ends the current pointer stream
without activation or release momentum. Hosts send it on native pointer cancel,
lost capture, window blur or scene suspension. It retains the presented geometry
revision and is an ordering barrier for motion coalescing. Receivers predating
this kind ignore it; reliable cancellation requires a receiver implementing it.

The Canvas host retains its previous presentation while waiting, then paints the
matching pixels, accessibility bounds and pointer geometry together. It rejects
old responses as paint candidates without skipping transport decoding.

## Delivery repair uplink

`HostWireSchema.DeliveryUplink` manifests the two records that change or
repair cross-frame wire state: `caps` and `resync`. Resync is always safe and
therefore is not a capability bit. The Foundation-free request parser accepts:

- `{"scope":"keyframe"}` to force the next surface record full.
- `{"scope":"images","ids":[...]}` to request selected image payloads, with
  omitted or empty `ids` meaning all images.

Malformed requests and unknown scope tokens are rejected without mutation.
Unknown object keys are skipped for additive compatibility.

The scopes are independent and can be requested together. Keyframe resync
clears only the delta baseline. It does not clear `knownImageIDs` or force all
image payloads to repeat. Image resync removes only the selected IDs. It does
not clear the delta baseline. If both repairs are outstanding, the next record
is a full keyframe whose image list re-carries only the requested payloads
(or every payload when the image request omitted `ids`).

Ingress follows each host's existing control channel:

- **WASI browser:** the shared input parser produces the request and
  `WASIRunner` routes it to `HostWireTransport`. Runtime `caps` remains
  deliberately ignored because WASI capability negotiation is
  environment-owned.
- **Localhost WebHost:** `WebSocketInputReader` routes it to
  `WebSocketHostWireTransport`.

## Current consumer contract

Every delta-capable consumer is required to:

1. Apply accepted surface records in order.
2. Reject a delta unless its retained `(epoch, gen)` matches the delta's
   `(epoch, baselineGen)`, preserving the last internally consistent frame.
3. Request one keyframe repair for a rejected stamped delta. Deduplicate that
   request until a full frame is applied. Retry only delivery failures that the
   transport defines as retryable.
4. Request selected image payloads after bounded decode retries or cache
   misses while bounding admission and retained unresolved data. The browser
   can defer overflow and deduplicates an admitted ID until payload repair,
   disappearance or epoch reset.
5. Read the style table of a delta as the capabilities say. Without
   `styleAppend`, replace the retained table with the complete accumulated one.
   With `styleAppend`, append the new styles at `stylesBase`; see
   [Persistent style epoch](#persistent-style-epoch).

The browser transports requeue retryable send or queue failures. The Canvas
painter bounds image recovery as described in
[Transmit-once images](#transmit-once-images). Browser decoders accept unknown
string tokens and apply the defaults in
[String token vocabularies](#string-token-vocabularies).

## WebHost connection lifecycle

One scene input stream lives for the whole session. A client connection comes
and goes beneath it. The channel is in one of four phases.

| Phase | Surface records | Non-surface records | Scene input |
| --- | --- | --- | --- |
| `detached` | Dropped | Retained FIFO, at most 32 records / 4 MiB; new records fail explicitly at capacity | Alive |
| `pre-capabilities` | Dropped, observed as suppressed | Delivered, after the detached backlog is flushed in order | Alive |
| `active` | Delivered | Delivered | Alive |
| `terminal` | Dropped | Dropped | Finished |

**Blank beats stale.** A surface record buffered while no client is attached
cannot serve the next client. A delta names a baseline that the fresh decoder
does not have. Even a full frame belongs to the encoding epoch that ended with
the previous client. Neither record can become a fallback delivery. The
reconnecting client's first surface record is the keyframe produced by its own
declaration.

**A client close is connection-local.** It transitions the channel to
`detached` and must not finish the scene input continuation. Finishing it
terminates `WebSocketInputReader` permanently, so a reattaching client's
declaration cannot be read and the session cannot leave
`pre-capabilities`. Only `shutdown()` finishes scene input, and
`WebHostServerSession.stop()` calls it before the server stop handler on every
path so no stop can omit it. `shutdown()` is idempotent: the second call is a
no-op, and later attach, send, input, and close callbacks cannot reactivate or
deliver.

**Connection tokens.** Each `attach` takes the next monotonically increasing
token. The channel accepts a `close` message, capability declaration, or parsed
input record only while its token names the current connection. This rule stops
a late callback from a replaced client from detaching, activating, or injecting
input into its successor. Ordinary teardown of a connection the channel already
retired is not counted as an ignored stale callback. An explicit stale `close`
message is.

**Inbound bytes are tagged, and refused in three places.** Scene input is a
stream of `connectionOpened` / `bytes(token:)` / `connectionClosed` / `shutdown`
events rather than raw chunks, and the reader owns parser state for exactly one
connection:

| Refusal point | Reason recorded | What it prevents |
| --- | --- | --- |
| Before parsing | `stale-at-ingress` (already superseded when it arrived) or `stale-at-consumption` (current on arrival, still queued when superseded) | A chunk in flight during a reconnect combining with the new client's bytes |
| At `connectionOpened` | `connection-boundary` | The successor's first chunk completing a partial record the previous client left in the parser |
| Before applying a parsed record | Not recorded as a chunk. The record has no effect. | A connection retires while the code holds a parsed declaration or input event. |

A retired connection's receive loop deliberately outlives detachment so bytes
already in flight are refused *with a reason* rather than vanishing.
`shutdown()` cancels whatever is left.

### WebHost outbound delivery budget

Each of the transport pump, acknowledged scene-output queue, and socket outbox
admits at most **32 records and 4 MiB**, including its active write. The socket
budget counts WebSocket framing as well as payload bytes. The detached control
backlog has the same limits. These are fixed package-owned limits, shared by
`WebHostOutboundBudget`; they are not per-frame delivery guarantees.

The pump checks record capacity before encoding another surface and byte
capacity before enqueueing its encoded record. Encoding and enqueueing are
serialized with capability changes. Once the budget is exceeded, the pump
refuses further publications until a new capability declaration. Presentation
continues retaining the latest authoritative frame, and rejected presentations
report zero admitted bytes rather than terminating the scene's run loop.
`drain()` reports the overflow; clipboard admission returns `false` and runtime
issue admission throws when refused.

The connected channel's `send` completes only when the socket writer has
finished that entire record. The bridge awaits the writer instead of draining
an AsyncStream into another queue. The socket outbox also budgets HTTP replies,
WebSocket control frames, and pongs, which do not pass through the frame pump.
In-process test adapters can use bounded stream delivery without socket-write
acknowledgements; that adapter caps each record at 4 MiB and the stream at 32
records, rather than tracking consumption bytes.

Overflow or a failed/10-second timed-out pump send ends the affected connection.
If a socket write might be partial, the descriptor is shut down: a close record
cannot safely be inserted into an unfinished frame. The client therefore may
observe abnormal closure rather than a WebSocket close status. The browser's
existing abnormal-close reconnect path redeclares capabilities, resets the wire
epoch, and receives a full keyframe with image payloads from the retained latest
frame. Tagged sends, acknowledgements, and failures from an older connection
cannot enter or detach its successor. No already-encoded delta is skipped while
continuing the same connection. A failed encoding generation also forces the
next surface attempt to start a new baseline, even if a control send succeeds
in between.

Clipboard records, runtime issues, and frame-embedded accessibility
announcements remain FIFO alongside visual frames. They are never evicted to
admit newer records. A connection failure invalidates outstanding delivery;
there is no exactly-once delivery or replay guarantee across disconnects.
Controls still waiting in the pump at a capability declaration have never been
sent, so they retain their order and are assigned to the new connection. The
detached backlog refuses new controls at capacity and preserves previously
admitted records. Reconnect refreshes the retained semantic frame, so its last
announcement may be repeated, as with any full semantic refresh.

This policy bounds queued encoded data, not total process memory. The retained
authoritative raster, image source data, encoder image/style state, OS socket
buffers, and temporary encoding of an oversized individual record are separate
allocations. Diagnostic samples of suppressed surfaces are also capped at 32
records / 4 MiB. A sustained slow consumer is disconnected once it exceeds the
budget; visual coalescing is not part of this policy.

## Contract stage status

The coordination root tracks this program in
`docs/plans/2026-07-28-006-delivery-coupled-wire-epochs-plan.md`. That plan is
forward-looking. The rows below describe only the state at this package's
`HEAD`.

| Coordination stage | State at `HEAD` |
| --- | --- |
| S1 | Every surface record carries an epoch and generation. Deltas name their baseline generation. WASI and WebHost accept keyframe and image resync. Browser decoders compare stamped baselines and request a single keyframe repair when needed. |
| S2 | Browser decode and cache misses enter bounded recovery tracking. Consumers defer overflow and deduplicate admitted IDs until payload repair, disappearance or epoch reset. The wire has no retained-image acknowledgement. |
| S3b | Complete: the detached backlog drops surface records and bounds reliable controls at 32 records / 4 MiB, refusing overflow. Connected output has bounded admission and socket-write acknowledgement. A client close is connection-local and leaves scene input alive. Connection tokens gate input, capabilities, sends, completions, and failures. Session stop is the sole idempotent terminal transition. See [WebHost connection lifecycle](#webhost-connection-lifecycle). |
| S3d | Complete: with `styleAppend` negotiated, a delta carries `stylesBase` and only its appended styles. The browser and Swift reference decoders append to the retained table and reject mismatched bases. Undeclared streams keep the full retransmit byte for byte. See [Style epoch](#persistent-style-epoch). |
| S3e | Complete. The browser/WASI shared input queue writes a control record larger than its remaining 64 KiB capacity as ordered chunks. It does not reject the record, so a large paste arrives intact. A write that fits with nothing queued ahead of it still lands **synchronously**. Only a write that cannot fit suspends and waits for capacity. Writes are **serialized**. A small write issued while a chunked one is suspended queues behind it. It does not take the fast path or land inside the first record. Capacity waits are bounded by a caller-owned deadline, and a deadline failure surfaces as a runtime issue in the mount, not console-only. |

## Conformance corpus

`Fixtures/Transport/conformance-manifest.json` and its `conformance-*.jsonl`
bodies are the wire fixtures of the cross-host conformance corpus. The recorder
test (`Scripts/record_host_wire_conformance_fixtures.sh`) writes them from the
production encoder. The web repository mirrors them byte for byte. The
coordination gate compares both copies. A `record` fixture replays its emits
through the runners it lists, drawn from the Swift reference applier and the
browser Canvas painter. Each expectation compares retained explicit
cells, visible images, resync requests and, when present, resolved style runs.
The loaders bind each mutation class to the fixture kinds, stage and runners
it may use.

- `conformance-omitted-trailing-row.jsonl` (`control`) covers
  [Admitted raster rows](#admitted-raster-rows). A full frame omits its empty
  second row, and a delta then populates that row. After a reconnect, a second
  stream clears the omitted row with an explicit empty array. Every decoder
  applies both deltas.
- `conformance-non-json-number.jsonl` (`non-json-number`) replaces the style
  opacity `0.5` in a production keyframe with `NaN`, then with `Infinity`. A
  `surface` payload is a JSON object, and RFC 8259 §6 has no spelling for
  either value. Every decoder refuses both records and keeps its retained
  baseline. The unmutated keyframe is then applied.

`non-json-number` is the only class whose `surface` payload may fail JSON
parsing. Every other emitted `surface` payload must be a JSON object. The
contract leaves repair after syntax refusal to the host. The browser decoder
returns the line as plain text and requests nothing. The mutated records arrive
while a keyframe repair is already outstanding, so the corpus does not assert
that host policy.

## Source anchors

The principal Swift sources for this contract live in the
[core package](https://github.com/SwiftTUI/swift-tui-core/tree/1.0.0-alpha.1):

- [`Sources/SwiftTUIRuntime/HostWire/HostWireSchema.swift`](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.1/Sources/SwiftTUIRuntime/HostWire/HostWireSchema.swift)
- [`Sources/SwiftTUIRuntime/HostWire/HostWireCapabilities.swift`](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.1/Sources/SwiftTUIRuntime/HostWire/HostWireCapabilities.swift)
- [`Sources/SwiftTUIRuntime/HostWire/HostWireFrameModel.swift`](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.1/Sources/SwiftTUIRuntime/HostWire/HostWireFrameModel.swift)
- [`Sources/SwiftTUIRuntime/HostWire/HostWireStyleTable.swift`](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.1/Sources/SwiftTUIRuntime/HostWire/HostWireStyleTable.swift)
- [`Sources/SwiftTUIRuntime/HostWire/HostWireBudget.swift`](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.1/Sources/SwiftTUIRuntime/HostWire/HostWireBudget.swift)
- [`Sources/SwiftTUIRuntime/HostWire/HostWireFrameEncoder.swift`](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.1/Sources/SwiftTUIRuntime/HostWire/HostWireFrameEncoder.swift)
- [`Sources/SwiftTUIRuntime/HostWire/HostWireImageEncoder.swift`](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.1/Sources/SwiftTUIRuntime/HostWire/HostWireImageEncoder.swift)
- [`Platforms/WASI/Sources/WASIHostWireBridge/HostWireInputParser.swift`](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.1/Platforms/WASI/Sources/WASIHostWireBridge/HostWireInputParser.swift)
- [`Platforms/WASI/Sources/WASIHostWireBridge/HostWireTransport.swift`](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.1/Platforms/WASI/Sources/WASIHostWireBridge/HostWireTransport.swift)
- [`Platforms/WebHost/Sources/SwiftTUIWebHost/WebSocketHostWireTransport.swift`](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.1/Platforms/WebHost/Sources/SwiftTUIWebHost/WebSocketHostWireTransport.swift)
- [`Platforms/WebHost/Sources/SwiftTUIWebHost/WebHostServer.swift`](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.1/Platforms/WebHost/Sources/SwiftTUIWebHost/WebHostServer.swift)
- [`Sources/SwiftTUICore/Commit/HostDamage.swift`](https://github.com/SwiftTUI/swift-tui-core/blob/1.0.0-alpha.1/Sources/SwiftTUICore/Commit/HostDamage.swift)

The web package owns the browser decoder in
`swift-tui-web/packages/web/src/HostWireTransport.ts`. Its
`CanvasSurfacePainter` draws the decoded cells and images.

### Composite presentation properties

The optional accessibility `properties` object includes `popup` (`menu`,
`listbox`, `tree`, `grid`, or `dialog`) and Boolean `modal`. Both are additive;
missing values retain the previous protocol shape. Browser clients expose them
as `aria-haspopup` and `aria-modal`. Modal alert surfaces use `alertdialog`.
Expanded triggers remain buttons, with `expanded` and `controls`; their content
is a sibling region/menu, so nested controls are not children of an ARIA button.
Logical tabs expose `selected`, `controls` and panel `labelledBy` relationships.


## WebHost inbound delivery budget

Socket messages, tagged scene events, and decoded event queues each admit at
most 256 records and 4 MiB of logical payload. They are single-consumer FIFOs;
their AsyncStream adapters do not add another buffer. Capacity exhaustion
explicitly disconnects the client and retires its input lease, rather than
selectively dropping a key, button release, or control record and accepting
later input from that connection. Reconnection creates a fresh token and parser
session. Shutdown finishes queues and wakes waiting consumers.

Decoded scoped events carry a count/byte reservation until their final copy is
released, including time spent in the runtime event pump. Thus an eager pump
cannot move the browser backlog outside the budget. Mouse coalescing retains
one reservation for the surviving event. Strings in paste, key, accessibility,
and drop events contribute to the decoded byte charge, along with fixed event
storage. Parsing feeds at most 4 KiB at a time to bound temporary arrays of
expanded input events; the existing wire-record limit separately bounds partial
commands. Socket framing/assembly and one in-flight item per boundary are
additional bounded storage. These limits describe logical retained payload,
not process RSS or allocator overhead, and apply per scene/connection.

Queue observations expose record/byte high-water marks, refusal counts, oldest
queued age, and maximum consumed age. Diagnostic samples of discarded inbound
chunks are separately capped at 32 records and 4 MiB; reading observations resets
that sample budget. Stale samples preserve the same reason and bytes while they
fit. Completed receive-task handles are removed when their tagged loop ends;
shutdown cancels the remaining active loops.
