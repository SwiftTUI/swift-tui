# Host Wire Contract

This document is the normative description of the converged host wire at
`HEAD`. It covers record shapes, cross-frame state, capability ingress,
transport ratchets, and current consumer obligations. The versioned
[public contract kit](../Contracts/1/README.md) owns schemas, grammar, generated
leaf definitions and the offline conformance runner. `HostWireSchema` retains
the Swift source-property mappings and checks them against those generated
field sets. This document explains the runtime details behind the kit's profiles.

For host ownership and execution modes, see
[HOSTS-AND-PLATFORMS.md](HOSTS-AND-PLATFORMS.md). This contract covers the
host wire stream shared by the WASI browser host, localhost WebHost, and the
host-managed Android path. It does not change the terminal-native protocol.
The external native `SwiftUIHost` receives committed frames directly and does
not consume this serialized stream.

## Strict admission and session correlation

Browser and Android readers reject malformed UTF-8, duplicate JSON keys,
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
`accessibility`, `key`, `mouse`, `mouseGeometry`, `mouseViewport`, and `paste`.
It buffers a partial control record until newline. Malformed or unknown controls
are dropped. They are not terminal input. The `accessibility` record format is
documented in [ACCESSIBILITY.md](ACCESSIBILITY.md). The `geometry`,
`mouseGeometry` and `mouseViewport` formats are in
[Captured browser geometry](#captured-browser-geometry).

The host-managed Android path has one more ingress that this stream parser
does not accept: a `textInput` record on the optional
`swift_tui_android_text_input` ABI operation, carrying an input method's
full-state edit of the focused text control. It adds no frame field and no
capability bit: the host reads the already-emitted `value`, `textSelection`
and `accessibilityActionResponse`. See
[Android input-method editing](ACCESSIBILITY.md#android-input-method-editing).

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

The browser and SwiftUI hosts carry sub-cell travel per axis to the next wheel
event, drop it when the direction reverses, and send no record for an event
without a whole cell. The receiver coalesces consecutive wheel events, whether
from records or from SGR notches, by summing their deltas when they share a
cell, modifiers, location precision and geometry revision. A sum that would
overflow `Int` stays as separate events.

First-party hosts bound each axis of one record to 16 cells and discard the
excess:

- the browser host (`swift-tui-web`);
- the SwiftUI host's `NativeScrollWheelAccumulator`;
- Android's `SwiftTUIInput.verticalScroll`, which sends one gesture as at most
  `maxNotches` (16) SGR wheel notches of one cell each in the terminal byte
  stream.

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
`gen`, links, the focus indicator, preferred grid size, and Android's terminal
style can appear in both shapes without changing the version. The encoder emits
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
   browser decoder requires their exact arity. Android currently reads known
   slots leniently. Extend the enclosing object with a parallel key instead of
   adding a tuple element, because deployed browser decoders reject an added
   slot.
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

Browser and Android decoders accept exactly one `surface` version and report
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
| Encoded record | 4 MiB (4,194,304 UTF-8 bytes), including RS and record name, excluding terminal LF | Browser byte framing before text decoding/JSON parsing; Android before JSON parsing and before allocating ABI copy buffers; Swift before growing encoded output |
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
| Raster/image dimensions | At most 8,192 pixels per axis and 16,777,216 pixels per bitmap | Before browser canvas sizing; before default browser PNG/GIF/JPEG decode or Android bitmap decode; also checked on declared image pixel sizes |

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
uses 80×24. Android rejects oversized size-query and retry results before
`ByteArray` allocation.

Consumer refusal never replaces the last accepted baseline or advances its
generation. Budget failures request one deduplicated keyframe repair until a
full frame arrives; there is no diagnostic copy of rejected payload bytes.
Browser deltas that still name the retained baseline can apply; Android waits
for the full frame while its repair is pending. Invalid delta row/span/style
metadata is refused before mutation. Android also builds the complete candidate
frame before committing its baseline and consumed generation.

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
`accessibility.budgetExceeded` to the log of the run (`RuntimeIssueSink.runLog`),
or on Android to the system log.
Diagnostics remain outside the surface record: Android accepts one record per
copy, and appending a diagnostic could overflow WebHost's outbound byte budget.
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
retransmission but never re-sends a payload that record could omit. Android
recovery tracking also caps admission and releases IDs when payloads arrive or
placements disappear.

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
| Image scaling mode | `fit` |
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
generation immediately preceding it in that epoch. On the Android copy ABI, the
commit is the delivery leg. The encoder discards a generation for a handshake
that never copied. Thus, a consumer never receives a `baselineGen` that names an
unsent record.

The tuple `(epoch, gen)` is encoder-owned. It is not the runtime frame
`sequence`. A keyframe repair can re-encode the same Android frame sequence at a
new generation. The host can skip several runtime frames before it consumes one
Android record. Reconstructing the complete encoding state, such
as an accepted WebSocket capability declaration, allocates a new epoch.
Repairing an existing state does not.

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

Android resolves the resync JNI entry point lazily for version-skew
compatibility. A return value of zero means the old native host does not expose
the entry point. Android treats that request as unavailable and keeps the ID
outstanding and deduplicated until its payload arrives or the encoding epoch is
reset or restarted. It does not retry-poll the unavailable symbol, and an
incidental keyframe does not count as image repair.

The browser canvas painter retains a first-seen payload through at most three
decode attempts. It drops the retained base64 after decode succeeds. It requests
the ID after the retry budget ends or after a payload-less record misses its
cache. It tracks at most 256 unresolved entries and 64 MiB of retained
payload. The consumer defers overflow and can retry it on a later presented
frame instead of admitting it immediately. The DOM painter also offers an
unknown payload-less ID for resync instead of silently omitting it. Browser
resync admission is capped at 1,024 outstanding IDs. A successfully delivered
request stays deduplicated while its ID remains present and unresolved. Payload
arrival, removal from a presented frame, or an encoding epoch reset clears the
request. Disappearance therefore lets a later reappearance
request the ID again.

Android keeps its decoded bitmap cache bounded at 8 MiB. An ordinary eviction
is repaired through the same per-ID request and payload re-application path
rather than by pinning every transmitted image in memory. Oversized Android
images continue to bypass the cache.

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
| Host-managed Android | **Delivery-coupled.** Encoding is deferred to `copyLatestFrameBytes` and runs against a *candidate* copy of the encoding state. A size query for a newer sequence encodes and stores that candidate beside committed state. A copy serves the scratch that its preceding size query measured. It never serves a newer re-encode. It promotes candidate → committed only after it writes bytes into the caller's buffer. An accepted resync drops the whole scratch, including any uncommitted candidate, so the next handshake re-encodes from repaired committed state. |

The WASI and WebHost rows are encode-time epochs. A failed write, a failed
asynchronous send, or a consumer eviction does not roll the encoder state back.
Android is the only transport where encode and delivery are separate calls.
Its ratchet is therefore coupled to delivery. See
[Android delivery-coupled commit](#android-delivery-coupled-commit).

## Capability ingress

`HostWireSchema.capabilityMappings` is the canonical mapping. There are
currently four named bits:

| Capability | Default | Effect |
| --- | --- | --- |
| `acceptsDeltaFrames` | `false` | Permits delta records after a full baseline. |
| `styleAppend` | `false` | A delta carries `stylesBase` plus only the styles it added, instead of the whole accumulated table. |
| `geometryRevisions` | `false` | Full and delta frames acknowledge geometry support with revision zero, then echo the positive revision captured before layout. |
| `sharedViewport` | `false` | With `geometryRevisions`, permit a producer-bounded common grid and optional `viewportRevision`; used by terminal companions. |

Absence begins with full-frame output. A rejected declaration leaves the
existing state unchanged. Each accepted declaration constructs the whole
encoding state rather than patching one field.

The ingress lifecycle differs by transport:

- **WASI browser: construction only.** `SWIFTTUI_HOST_WIRE_DELTA` is resolved
  once when the transport is built. Runtime `caps` input is deliberately
  ignored because reload creates a new in-process transport.
- **Localhost WebHost: once per connection, before any surface record.** The
  browser client sends one `caps` object declaring the named bits after
  opening a socket. Unknown keys and mistyped known values are ignored. The channel accepts a
  declaration from the current connection only while the connection is in the
  pre-capabilities phase. A second declaration on the same connection does not
  start a new epoch. An accepted declaration clears the delta baseline and transmitted-image
  set, marks the session surface-active, and requests a refresh.
- **Host-managed Android: before scene start only.** `declareCapabilities`
  rejects malformed declarations and declarations after start. The JNI bridge
  resolves the declaration symbol lazily, so a newer AAR against an older
  native host degrades to defaults.

`SWIFTTUI_SURFACE_MAX_VERSION` is retired and inert. Versions are decoder
shape guards, not negotiated ceilings.

## Authored paragraphs

`Text.paragraph()` supplies optional `paragraphs: [{"id": string, "rect": [x,y,w,h]}]`
metadata. It is independent of accessibility visibility and carries no source
text. Full and delta records each carry a complete snapshot; absence clears the
prior boundaries. The encoder clips regions to the viewport. Overlapping
paragraph rectangles are ambiguous, so it omits their paragraph snapshot while
retaining the raster. The browser validates unique ids and positive, disjoint,
in-grid bounds before retaining them; ownership work is bounded by grid cells.
Older browser and Android consumers ignore this additive object key.

The DOM presenter groups the existing visible runs into `<p>` elements with
`display: contents`; the row fragments retain their Swift-authored positions.
There is no duplicated hidden prose or offscreen search index. The host measures
uniform computed paragraph `margin-bottom` and requests its ceiling in whole
cell rows. Swift adds that many bottom-padding rows after every marked Text;
ordinary Text and newlines are unchanged. Authored stack spacing is additional.
Paragraph-specific nonuniform margins and overlapping paragraph layouts are
outside this uniform spacing contract.

Receipt of paragraph metadata acknowledges support for the optional seventh
geometry component `paragraphSpacing`, an integer in 0…8192. Hosts must omit
that component until receipt of paragraph metadata from the producer. Old
six-component requests imply zero; an explicit zero clears a prior override.
Spacing is captured atomically with layout geometry and resets on reconnect.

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
producer's common grid or paragraph spacing changes, including physical-terminal
changes independent of a browser request. Terminal-origin pointers require the
committed session and viewport revision, so browser-only pixel pitch changes do
not block fresh terminal clicks. A browser may accept a bounded grid no larger than its
requested dimensions, still with the matching browser geometry revision. It
publishes pointer metadata only when that frame is painted. The corresponding
record is `mouseViewport:<geometryRevision>:<viewportRevision>:<kind>:<x>:<y>:<button>:<deltaX>:<deltaY>:<modifiers>`.
The Canvas legacy-resize path uses browser revision zero; DOM uses its positive
request revision. Both values must match the current producer configuration and
committed interaction map. The viewport revision is a positive JavaScript-safe
integer; browser revision zero is allowed only in this shared-viewport record.
WASI and Android own their requested grid and do not emit this extension.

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

A DOM host retains its previous presentation while waiting, then paints the
matching text, accessibility bounds and pointer geometry together. It rejects
old responses as paint candidates without skipping transport decoding. Android
has no geometry input ingress; declaring this optional field yields zero only.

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
- **Host-managed Android:** `AndroidHostSceneHost.requestResync(json:)` and
  the `swift_tui_android_request_resync` C ABI route it to mutex-guarded host
  state.

## Current consumer contract

Every delta-capable consumer is required to:

1. Apply accepted surface records in order.
2. Reject a delta unless its retained `(epoch, gen)` matches the delta's
   `(epoch, baselineGen)`, preserving the last internally consistent frame.
3. Request one keyframe repair for a rejected stamped delta. Deduplicate that
   request until a full frame is applied. Retry only delivery failures that the
   transport defines as retryable.
4. Request selected image payloads after bounded decode retries or cache
   misses while bounding admission and retained unresolved data. Browser can
   defer overflow and deduplicates an admitted ID until payload, disappearance,
   or epoch reset, while Android deduplicates until payload, disappearance, or
   restart. An unavailable Android JNI request remains outstanding instead of being
   retried or cleared by an incidental keyframe.
5. Read the style table of a delta as the capabilities say. Without
   `styleAppend`, replace the retained table with the complete accumulated one.
   With `styleAppend`, append the new styles at `stylesBase`; see
   [Persistent style epoch](#persistent-style-epoch).

The sibling browser and Android decoders both consume the producer's additive
generation fields. They retain the last applied `(epoch, gen)`, refuse a
stamped delta whose baseline does not match, and request a keyframe instead of
corrupting the retained grid. Their delivery paths deduplicate an outstanding
keyframe request until a full frame is applied. Browser transports requeue
retryable send or queue failures. Android's lazy-JNI old-host return of zero
means unavailable. It remains deduplicated instead of repeatedly invoking a
missing entry point.

Both consumers also implement resend-on-miss without making image retention
unbounded. Browser decode failures use the bounded retry path above. The limits
are 256 unresolved canvas entries, 64 MiB of retained payload, and 1,024
admitted outstanding request IDs. Capacity overflow can be deferred for
a later frame. A browser request is cleared by payload repair, disappearance
from a presented frame, or epoch reset. Android keeps its 8 MiB `LruCache` and
drains missing payload IDs into image-resync requests. It suppresses another
successful request for an ID until a payload-carrying record or disappearance
clears it. When the Android resync entry point is unavailable, the ID remains outstanding
until payload repair, disappearance, or restart. An incidental
keyframe retaining the placement does not clear it. Browser and Android accept
unknown string tokens
structurally. Browser consumption applies the defaults above. Android retains
focus, accessibility, and scaling strings, omits image format from its model,
and applies host-side defaults.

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

## Android delivery-coupled commit

The two-phase copy ABI is a size query (`outBuffer == nil`) followed by a copy.
Because those are two calls, a frame commit can land between them, and the
first call can be abandoned entirely. The ABI is sound under both:

- **The size query is not a delivery acknowledgement.** It encodes against a
  candidate copy of the encoding state. This copy contains the transmitted-image
  set, the accumulated style epoch, and the delta baseline. The query leaves
  committed state untouched. A handshake that is never copied consumes no generation, transmits
  no image, and advances no baseline. The next size query re-encodes from
  committed state. Therefore, the record after an abandoned candidate uses the
  generation and baseline generation that the consumer holds.
- **A copy delivers what its size query measured.** A commit that lands
  mid-handshake does not make the copy re-encode: reporting one frame's size
  and delivering another is exactly the straddle this coupling closes. The
  newer frame is picked up by the next poll.
- **Accumulated damage follows the same candidate rule.** Damage unions across
  committed-but-unpolled frames, because a consumed frame's own damage
  under-covers the diff against the previous *consumed* frame. The candidate
  encode consumes that union. Frames that arrive during the handshake
  accumulate from empty. Thus, a commit drops exactly the damage that the
  delivered record covered. An abandoned candidate folds its damage back into the live
  accumulator instead of dropping it.
- **An undersized copy is not a delivery.** When the caller's capacity cannot
  hold the record, the reported size is returned, no bytes leave the process,
  and nothing ratchets. The client retries with the reported size and receives
  the same record.

A host can therefore commit frames from a thread other than the one performing
the handshake without corrupting the wire. The shipped Kotlin poll loop still
calls `tick()` and then the handshake sequentially on the Android main looper.
That ordering is a scheduling property of the client, not a soundness
requirement of the ABI.

## Contract stage status

The coordination root tracks this program in
`docs/plans/2026-07-28-006-delivery-coupled-wire-epochs-plan.md`. That plan is
forward-looking. The rows below describe only the state at this package's
`HEAD`.

| Coordination stage | State at `HEAD` |
| --- | --- |
| S1 | Complete: every surface record carries an epoch and generation. Deltas name their baseline generation. All three Swift host ingresses accept keyframe/image resync. The sibling browser and Android decoders compare stamped baselines and emit deduplicated keyframe repairs. |
| S2 | Resend-on-miss is complete. Browser decode/cache misses enter bounded unresolved/request tracking, with overflow deferred and admitted IDs deduplicated until payload repair, disappearance, or epoch reset. Android bitmap-cache eviction requests selected IDs deduplicated until payload repair or epoch reset. Android treats a lazy-JNI old-host return of zero as unavailable rather than retrying it or treating an incidental keyframe as image repair. The wire still has no retained-image acknowledgement. |
| S3a | Complete: the Android copy ABI encodes against a candidate and commits only when bytes are copied out. An abandoned size query, an undersized copy, or a commit landing mid-handshake leaves committed encoder state and accumulated damage intact. See [Android delivery-coupled commit](#android-delivery-coupled-commit). |
| S3b | Complete: the detached backlog drops surface records and bounds reliable controls at 32 records / 4 MiB, refusing overflow. Connected output has bounded admission and socket-write acknowledgement. A client close is connection-local and leaves scene input alive. Connection tokens gate input, capabilities, sends, completions, and failures. Session stop is the sole idempotent terminal transition. See [WebHost connection lifecycle](#webhost-connection-lifecycle). |
| S3d | Complete: with `styleAppend` negotiated, a delta carries `stylesBase` and only its appended styles. All three decoders splice onto their retained table and refuse a base that does not match it. Undeclared streams keep the full retransmit byte for byte. See [Style epoch](#persistent-style-epoch). |
| S3e | Complete. The browser/WASI shared input queue writes a control record larger than its remaining 64 KiB capacity as ordered chunks. It does not reject the record, so a large paste arrives intact. A write that fits with nothing queued ahead of it still lands **synchronously**. Only a write that cannot fit suspends and waits for capacity. Writes are **serialized**. A small write issued while a chunked one is suspended queues behind it. It does not take the fast path or land inside the first record. Capacity waits are bounded by a caller-owned deadline, and a deadline failure surfaces as a runtime issue in the mount, not console-only. |

The Stage SV investigation also tested the claimed unbounded Android damage
union. That claim is **refuted**, not a current gap:
`HostDamage` normalizes duplicate rows and overlapping ranges during
construction. After 10,000 unpolled one-cell commits, the public copy seam
still emitted one row and one range. There is no required S3c stage unless
different evidence establishes a separate bound problem.
The measurement is recorded in the coordination root's
`docs/reports/2026-07-28-006-delivery-coupled-wire-epochs-sv-evidence.md`.

## Conformance corpus

`Fixtures/Transport/conformance-manifest.json` and its `conformance-*.jsonl`
bodies are the wire fixtures of the cross-host conformance corpus. The recorder
test (`Scripts/record_host_wire_conformance_fixtures.sh`) writes them from the
production encoder. The web and Android repositories mirror them byte for
byte, and the coordination gate for wire fixtures compares the three copies. A
`record` fixture replays its emits through each runner it lists: the Swift
reference applier, the browser Canvas and DOM painters, and the Android
decoder. Each expectation compares retained explicit cells, visible images,
resync requests and, when present, resolved style runs. The loaders bind each
mutation class to the fixture kinds, stage and runners it may use.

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
contract does not say whether a syntax refusal requests a repair. Android
requests one deduplicated keyframe. The browser decoder returns the line as
plain text output and requests nothing. The mutated records therefore arrive
while a keyframe repair is already outstanding, so the corpus does not assert
that host policy.

## Source anchors

The principal Swift sources for this contract are:

- `Sources/SwiftTUIRuntime/HostWire/HostWireSchema.swift`
- `Sources/SwiftTUIRuntime/HostWire/HostWireCapabilities.swift`
- `Sources/SwiftTUIRuntime/HostWire/HostWireFrameModel.swift`
- `Sources/SwiftTUIRuntime/HostWire/HostWireStyleTable.swift`
- `Sources/SwiftTUIRuntime/HostWire/HostWireBudget.swift`
- `Sources/SwiftTUIRuntime/HostWire/HostWireFrameEncoder.swift`
- `Sources/SwiftTUIRuntime/HostWire/HostWireImageEncoder.swift`
- `Sources/SwiftTUIRuntime/Input/TextInputEditWire.swift`
- `Platforms/WASI/Sources/WASIHostWireBridge/HostWireInputParser.swift`
- `Platforms/WASI/Sources/WASIHostWireBridge/HostWireTransport.swift`
- `Platforms/WebHost/Sources/SwiftTUIWebHost/WebSocketHostWireTransport.swift`
- `Platforms/WebHost/Sources/SwiftTUIWebHost/WebHostServer.swift`
- `Platforms/Android/Sources/SwiftTUIAndroidHost/AndroidHostSceneHost.swift`
- `Platforms/Android/Sources/SwiftTUIAndroidHost/AndroidHostABI.swift`
- `Sources/SwiftTUICore/Commit/HostDamage.swift`

Consumer behavior is implemented in the sibling repositories by
`swift-tui-web/packages/web/src/HostWireTransport.ts`, its DOM and canvas
painters, and
`swift-tui-android/swift-tui-host/src/main/kotlin/sh/swifttui/android/host/`.
Those repositories remain the source of truth for their own decoder and
renderer behavior.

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
