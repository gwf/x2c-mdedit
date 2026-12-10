# Ordered input: feasibility and UI-pass cost

Investigation date: 2026-11-13. No library changes, installs, or downloads.

## Subsequent prototype result

[RECONCILIATION-PROTOTYPE.md](RECONCILIATION-PROTOTYPE.md) supersedes the initial
recommendation below for the tested paths. All 84 functional cases passed,
including 28 with structural reconciliation suppressed. A separate modal-close
reconciliation pass was not necessary with the installed code editor's deferred
selection/focus request. Conditional reconciliation is therefore a tested option,
not a demonstrated requirement. The proposed custom surface remains untested.

## Finding

Replace the unconditional two-pass rule with **one input pass per event and
reconciliation only when the submitted interaction state becomes stale**.
This preserves existing immediate-mode button actions and avoids rebuilding the
entire UI twice after ordinary events. It remains a proposed library change.

A public-API probe against the installed binary demonstrated correct action and
text ordering with one pass per event, in both toolbar/editor declaration orders.
It did not implement a custom text surface, ordered native input, or conditional
modal reconciliation. Those capabilities remain unverified.

The event FIFO is still necessary. Current input aggregation loses chronological
order before application code runs. Extra UI passes cannot recover that order.

## Evidence and provenance

The installed package contains public headers, x2c wrappers, and static libraries.
It does not contain CUI implementation source. An existing archive at
`builds/richtext/CUI-1.3.1.tar.gz` matches the installed dependency manifest's
SHA-256 exactly:

```
d925329943d377b748995efed5603b47ff469eb956c297244b562a73b74641d5
```

Original members were inspected in memory. No implementation was downloaded,
extracted, compiled, linked, or modified. The rejected extracted/modified tree
was not used as authoritative source. The installed profile applies two patches:
`table-row-state` and `focusable-canvas`. Their implementation bodies were not
verified here. Original-source findings below are therefore source evidence for
the pinned base, not proof that every installed instruction matches that base.
Public-API behavior probes supply separate installed-binary evidence.

All installed x2cui files were hashed before and after the investigation.
The inventories and hashes match. Receipts are in
`builds/scheduling-probe/package-before.json` and `package-after.json`.

## What the existing implementation does

Line references here name original archive members under `CUI-1.3.1/`.

| Path and lines | Observed operation | Consequence |
| --- | --- | --- |
| `src/cui_core.c:500–507` | Accumulates per-key counts and stores one modifier state | Interleaved key/text order and per-event modifiers are unavailable afterward |
| `src/cui_core.c:545–555`; `src/cui_internal.h:521–523` | Concatenates text into a 256-byte input buffer; key counters are byte-sized | A new ordered queue must receive input before this aggregation; repeating frames cannot reconstruct it |
| `src/platform/cui_app_cocoa.m:405–412` | Drains pending Cocoa events | Several events can enter one UI frame |
| `src/platform/cui_app.c:246–248` | Begins a frame after waiting/dispatch | Native scheduling must change for ordered delivery |
| `src/cui_editor.c:819–831,909–920` | Processes left/right, net vertical movement, Enter, and text in groups | The code editor does not execute the original mixed-event sequence |
| `src/cui_core.c:745–755` | Swaps hit/focus lists and remembers the prior modal layer | Event routing uses the preceding construction |
| `src/cui_core.c:761–779` | Handles Tab against that prior focus order, then clears its count | A custom input callback needs to precede this default action in ordered mode |
| `src/cui_core.c:623–628` | Registers current focusable controls during construction | The completed pass can provide the next event's focus registry |
| `src/cui_overlay.c:560–585,652–657` | Registers a modal from an open-state snapshot; closure can happen afterward | Closing a dialog can leave the submitted registry stale |
| `src/cui_overlay.c:673–682` | Ends dialog construction without reconciling focus/modal registration | Another routing event must not use that stale modal state |
| `src/cui_core.c:729–740,814–840` | Advances frame/time, finishes layout/paint, clears input, collects state, uploads fonts | An ordinary extra frame is not free or semantically neutral |
| `src/platform/cui_app.c:151–177,193–195` | Finishes/presents the constructed frame before waiting | Presentation is separable in source, but ordered draining needs changes to this path |

The installed x2c wrapper adds two relevant constraints. `App.frame` delegates
to `cui_app_frame`. `Offscreen.begin` supplies a fixed 1/60-second interval, and
`Offscreen.end` software-renders every pass. Internal passes must not advance
animation by an artificial display interval or rasterize every intermediate
frame. Those wrapper paths need explicit handling in an implementation plan.

## Installed-binary behavior probe

Source: `probes/scheduling-cost.x`. Reproduce with:

```sh
sh md-edit/archive/probes/run-scheduling.sh
```

The script uses `$HOME/.local/x2c/bin/x2c` and installed x2cui only. Products and
cache stay in `md-edit/builds/scheduling-probe/`. It does not invoke the current
application Makefile, extension installer, or old executable.

The ordering fixture contains an existing button and code editor with `abcd`
and selection 1..3. The button sets a probe flag and restores selection through
the public code-editor API. On insertion, the probe records whether that flag
has already been set. This tests action timing, not actual rich-text formatting.

| Injected order | One batch, toolbar declared first | One batch, editor declared first | Separate input passes, either declaration order |
| --- | --- | --- | --- |
| Click then text `X` | Insertion sees flag set: correct | Insertion sees flag unset: wrong order | Insertion sees flag set: correct |
| Text `X` then click | Insertion sees flag set: wrong order | Insertion sees flag unset: correct | Insertion sees flag unset: correct |

Both final strings are `aXd`; inspecting only final text would miss the defect.
The probe also records text as seen by the button action and final selection.
Each split event receives one complete UI pass. There is no intervening empty
reconciliation pass. Focus restoration and insertion succeed in both orders.

A second fixture injects text `A`, Left, then text `B` into an empty code editor.
The batched result is `AB`; the split result is the expected `BA`.
This confirms chronological information matters independently of toolbar logic.
The split key-down/up pair is sufficient for this fixture; the proposed queue
must still preserve individual transitions for general input.

## Measured UI-pass cost

Host: macOS 15.7.9, arm64. Viewport: 1040 × 820 logical points, scale 1.
Seven trials per case, each with 200 logical work units. One case performs one
full UI pass per unit; the other performs two. Case order alternates between
trials. Each workload has 12 warm-up passes. Values below are trial medians.

The timed region includes `cui_begin_frame`, UI construction, `cui_end_frame`,
layout, and draw-data generation. It excludes pixel rasterization, presentation,
OS input, and event-queue implementation. Documents remain unchanged. These are
pass-cost measurements, not an implemented scheduler benchmark or finished
md-edit performance measurements. CPU time is process CPU time, not instructions.

| Public-component workload | One pass: CPU ms/unit | Two passes: CPU ms/unit | Additional CPU ms/unit | One / two passes: wall ms/unit |
| --- | ---: | ---: | ---: | ---: |
| Five toolbar buttons | 0.00191 | 0.00384 | 0.00193 | 0.00192 / 0.00384 |
| Toolbar + canvas painting 36 fixed visible rows | 0.04348 | 0.08672 | 0.04324 | 0.04349 / 0.08672 |
| Toolbar + scrolling Markdown viewer, 20 paragraphs | 0.07560 | 0.15094 | 0.07534 | 0.07561 / 0.15102 |
| Toolbar + scrolling Markdown viewer, 400 paragraphs | 0.72094 | 1.44342 | 0.72248 | 0.72135 / 1.44377 |

The extra pass approximately doubles this work, as expected. Absolute cost
matters: projecting the 400-paragraph result onto 100 work units gives about
72.1 ms CPU for one pass each and 144.3 ms for two, before input and presentation.
That projection is not a measured 100-event interaction latency.

The fixed-row canvas is a small cached-layout proxy. It does not measure the
future editor's wrapping, hit testing, history, Unicode processing, or changed
text. The Markdown viewer reparses its document and is a contrasting workload,
not a prediction for a cached custom editor. Neither workload establishes a
universal cost for the unfinished editor.

Raw results: `builds/scheduling-probe/results.csv`. Summary:
`builds/scheduling-probe/summary.json`. Build output: `build.log` in that directory.

## Smaller contract: conditional reconciliation

Retain the proposed ordered queue and custom text surface. Retain one full input
pass per event so existing boolean-return controls can run application actions.
Remove the unconditional no-input pass.

At end-pass, resolve focus against the current submitted interaction registry
when that registry is valid. If application or library code invalidated it,
reconcile before dispatching the next event. The invalidation flag is per
context; multiple invalidations in one pass coalesce into one rebuild request.

The application needs an explicit operation, provisionally:

```c
/* A submitted control tree, modal state, or hit-test extent is now stale. */
CUI_API void cui_invalidate_interaction(cui_ctx *ui);
```

This would make eight proposed functions. More declarations can require less
runtime work; API count alone is not the measure of implementation simplicity.
The library must also mark its own late changes, particularly dialog closure.
The function is a proposal, not an available or implemented API.

| Change | Required handling |
| --- | --- |
| Caret or selection changes, same component tree and outer geometry | Update document/caret and paint in the input pass; no reconciliation |
| Focus request to an existing enabled surface, no stale modal | Resolve after current registration completes; no reconciliation |
| Toolbar Bold with stable outer extent | Update runs and row map before paint; resolve focus in current pass; no reconciliation |
| Formatting or typing changes canvas height or another submitted extent | Update local row map; invalidate if submitted extent is stale; reconcile before the next routing event |
| Open/close Link, Find, Save, or a popup after its construction point | Invalidate; reconcile current controls/modal eligibility before next event |
| Remove, reorder, or disable a submitted control | Invalidate; reconcile, validate pending focus, and cancel capture as needed |
| Pointer movement, unchanged layout | Route using completed geometry; no automatic reconciliation |
| Window-focus loss | Clear focus/capture according to existing policy; do not wait for a stale owner to return |

A valid registry includes current hit regions, modal eligibility, focus order,
and enabled/disabled state. A font or text change that affects only the editor's
internal caret map is different from a change to its submitted outer extent.
Initially, uncertain geometry changes must invalidate. Skipping a rebuild needs
an invariant and a test, not a guess based on command name.

The frame has already seen current components in most ordinary input passes.
The exceptional problem is application state changing after the affected
component was submitted. That is why invalidation must include explicit
application changes; the library cannot discover arbitrary state mutations.

The proposed `cui_request_focus` still reports acceptance rather than committed
success. Hold its target ID until the current pass or necessary reconciliation
validates it. If a requested target is missing without explicit invalidation,
request one reconciliation before rejecting it; do not retain the request or
text indefinitely. A registered but stale modal still needs invalidation.

### Sequences

**Bold then text, either toolbar/editor order:**

1. Process the button activation event in one input pass. Apply formatting and
   request the editor ID. If the editor's submitted outer extent remains valid,
   no invalidation occurs.
2. Finish the same pass. Rebuild local rows before paint and commit editor focus
   against the completed current registration.
3. Process the next queued text event in its input pass. Insert with the new
   formatting exactly once. No empty full-UI pass intervenes.

**Link Apply then text:**

1. Apply changes the document, closes Link, requests editor focus, and invalidates
   interaction state. Its already-submitted modal registration may be stale.
2. Run one no-input reconciliation. Link is absent, the editor is enabled, and
   the focus request commits. No action or text is replayed.
3. Dispatch the queued text once to the editor.

A reconciliation may discover another invalidation. Continue rebuilding until
stable before consuming input, but diagnose repeated invalidation as an
application error. Do not spin indefinitely or release input against a stale
registry. The implementation plan must choose the diagnostic and limit.

### Relative work

For N events and R required reconciliation passes, after initial registration:

- Unconditional proposal: N input passes + N reconciliation passes.
- Conditional proposal: N input passes + R reconciliation passes.
- When every event invalidates structure, R can equal N; savings are workload
  dependent. Ordinary navigation with stable geometry can have R = 0.

This removes redundant rebuilding but still constructs the UI for each event.
It is a smaller change in scheduling behavior than a callback-based rewrite,
not a proven smaller source diff. The installed public-API split-event probe
supports the ordinary-action case; the conditional invalidation path needs
future implementation tests.

## Alternatives and boundaries

**Batch callbacks after one registration pass:** Could handle many text/key
inputs without full UI reconstruction. However, existing buttons, selectors,
and menus return actions during construction. A button callback alone would
not integrate selectors, menu items, dialogs, or late modal closure. Supporting
all of them requires new action delivery, callback lifetimes, geometry
invalidation, and dispatch barriers. It is a larger architectural proposal.

**Batch only consecutive events owned by the custom surface:** Promising later
optimization. The surface could update its local document/row map repeatedly.
Stop before any external action, focus/modal change, or stale hit geometry.
This could avoid most full passes during typing, but the prototype must prove
that scroll extents, caret reveal, and layout remain correct. It is not required
to eliminate the unconditional second pass and is not established by this probe.

**Only add a text getter or only rebuild twice:** Neither recovers mixed-event
order already lost by aggregation. Neither supplies exclusive Tab handling.

## Implementation feasibility and remaining work

The pinned source shows identifiable places to implement ordered capture,
frame advancement, default-key deferral, conditional reconciliation, and
presentation suppression. There is no evidence that a new native rendering or
rich-text library is necessary. There is also no basis to call this a trivial
wrapper change.

Before implementation approval, inspect the actual maintained library source
and both patch bodies. Compare with the pinned base and identify owners for:

1. Input capture before key/text aggregation, copied-text lifetime, overflow
   policy, event-specific modifiers, and pointer state.
2. Previous/current hit and focus registries, surface callback dispatch before
   Tab defaults, invalidation, and modal closure.
3. Native frame completion, no-wait batch draining, presentation fairness, and
   real elapsed time rather than artificial per-pass animation ticks.
4. x2c App/Offscreen integration and a way to test intermediate UI passes without
   rasterizing every pass.

Test stable navigation and Bold with zero reconciliation passes; dialog closure,
removal, disablement, and wrapping-height changes with the required rebuilds.
Record event count, input/reconciliation counts, queue depth, presentation count,
CPU/wall cost, and input-to-visible latency. Verify action side effects run once.
All existing ordering, focus, Unicode, clipboard, and Markdown tests still apply.

No native-window latency, queue allocation cost, conditional scheduler, new API,
or finished md-edit interaction was tested in this investigation. No library
implementation or installed-package change is authorized by this report.
