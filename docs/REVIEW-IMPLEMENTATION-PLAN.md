# Review, spelling, and co-editing in MDEdit

Implementation plan for x2c-mdedit at `663a59b` · 12 December 2026

See the [implementation record](#implementation-record--12-december-2026) for the features available in this checkout and the checks still pending.

**Build one way to point at a passage and one way to accept a change.**
The writer can use both for a spelling correction, a local writing rule, or a conversation with a co-editor.
An observation can stand on its own. The writer alone decides whether to change the document.

Start with a repeated-word correction, then ship offline spelling.
Prove asynchronous review with a scripted conversation before connecting a service.
Keep each step useful when the next feature is absent.

## What the writer should be able to do

Use this example as an end-to-end acceptance test.

```md
##  Schedule ##

We’ll ship _teh_ update soon because it is ready.
```

1. Finish typing the misspelled word. Inspect its underline and choose **the**. The italics, heading spelling, and blank line survive.
2. Undo once and see **teh** again. Redo once. Switch to Source and verify the exact Markdown.
3. Select the sentence and choose **Ask about selection**. Ask “What would a customer still need to know?”
4. Review the outgoing excerpt. The co-editor points to **soon** and asks “Can you give a date?” The question creates no edit.
5. Reply “Friday is confirmed.” Compare **soon** with **on Friday**. Edit the proposed wording or request another version.
6. Accept once. Undo restores **soon** and leaves the spelling correction intact. Save remains a separate action.
7. Repeat the request and type elsewhere while waiting. Read the answer against the earlier excerpt. **Review again** replaces **Apply**.

The application must also work without a dictionary or service. A host embedding `md_edit` can omit all review options.

## Work sequence

Each row is a proposed change set with a result that can be reviewed independently. The table shows dependencies. Timing depends on the dictionary and service decisions.

| Step | Depends on | Deliverable | Evidence to finish |
| --- | --- | --- | --- |
| 1 | Current tree | [Reproducible editing fixtures and baseline measurements](#1-establish-the-baseline) | Record the two existing replacement behaviors and distinguish them from the desired behavior. |
| 2 | 1 | [Checked literal replacement](#2-apply-one-literal-correction-safely) | Prove exact source, visible state, refusal, Undo, and Redo on native and Wasm. |
| 3 | 1 | [Passage mapping and marks in both views](#3-locate-passages-and-draw-marks) | Drive the component with fixed marks. Verify navigation, overlaps, and unchanged text. |
| 4 | 2, 3 | [First usable review feature](#4-deliver-the-first-complete-interaction) | Find “the the”, inspect the suggestion, dismiss it or remove one occurrence, and undo. |
| 5 | 3, 4 | [Offline spelling](#5-ship-offline-spelling) | Check real prose, select alternatives, ignore a word, and retain personal words across restart. |
| 6 | 4 | [Co-editor conversation with a delayed test responder](#6-prove-the-co-editor-interaction-without-a-service) | Prove the example above, including cancellation, late replies, and exact outgoing data. Use a fixed spelling fixture if step 5 is pending. |
| 7 | 6 | [Reviewed Markdown changes and longer previews](#7-review-larger-changes-explicitly) | Show exact source and formatted effects. Refuse unverified changes outside the selection. |
| 8 | 6 and a service decision | [One optional live connection](#8-connect-one-approved-service) | Run the same conversation against the chosen service with an approved sample. Keep step 7 features disabled until validated. |
| 9 | 5, 7, 8 | [Integrated application and distribution checks](#9-verify-the-combined-application) | Verify macOS, Linux, Wasm, and independent hosts. Document any differences. |

Start the test harness and baseline measurements in [step 9](#9-verify-the-combined-application) with the first fixture. Rerun the relevant checks at each step.
Steps 4 and 5 are useful release points. Step 6 can proceed independently of the dictionary choice.
Steps 7 and 8 can proceed independently of one another. A live connection can initially support questions and literal alternatives.

## Code ownership

| Location | Responsibility |
| --- | --- |
| [Package document model](../packages/md_edit/src/document.x) | Stage a candidate, verify its effect, commit it, and record history. Keep the existing private edit helpers here. |
| New `packages/md_edit/src/review.x` | Identify prose, map ranges, project marks into the active view, locate an item, and draw underlines. Register it in [md_edit.x](../packages/md_edit/src/md_edit.x). |
| [Editor](../packages/md_edit/src/editor.x) | Add optional review input, a one-shot result, and the checked apply call at the buffer synchronization boundary. |
| [Formatted view](../packages/md_edit/src/formatted-view.x) and [Source view](../packages/md_edit/src/source-view.x) | Call the same mark painter on visible rows. Keep selection, Find, and caret rendering intact. |
| New app-level `app-review.x` | Own items, pending decisions, dismissal, scheduling, and the first local rule. Put the review menu and pane in `review-pane.x` when the conversation arrives. |
| New app-level `spelling.x` and `co-editor.x` | Own language and dictionary operations, and conversation and request handling, respectively. Add platform glue only at a concrete dependency boundary. |
| [Application](../app.x) | Connect review to the active editor, route commands, draw controls, and release resources. Keep rules and service parsing outside this file. |
| [Build script](../build-public.py) | Add app units to `COMMON` as introduced. Keep the editor package and example host free of dictionary and service dependencies. |

Use ordinary x2c records, `Block` arrays, functions, and explicit owners. Use the existing app and package build conventions.
Use distinct names such as `MdReviewMark` for the component and `MdReviewItem` for the app.
Keep the x2c compiler, runtime, x2cui, CUI, and shared packaging tools unchanged.
Defer a provider registry, general event system, persistent annotation format, and cross-editor abstraction until a second concrete use justifies their costs.

## Data and lifetime

These are proposed field contracts. Settle the exported names after the first working correction.

| Record | Fields | Owner and lifetime |
| --- | --- | --- |
| Review request | Instance number, revision, request ID, permitted range, excerpt, and mapping from passage IDs to local positions | App. Retain only the requested context while it is needed. |
| Review item | Stable item ID, origin, display range, explanation, zero or more mutually exclusive alternatives | App. Keep active items separate from the history of a conversation. |
| Proposed edit | Source range, expected source bytes, replacement bytes, explicit lengths, and literal or Markdown mode | App. Own the bytes through the decision. The writer controls Markdown mode. |
| `MdReviewMark` | Nonzero item ID, source start and end, presentation kind | Compact app-owned array sorted by start, end, and ID. No strings or callbacks. |
| Review input | Document revision, mark generation, array and count, optional reveal ID, optional approved edit and decision ID | Optional pointer in `MdEditorOptions`. Zero initialization disables review. |
| Review result | Activated item ID, decision ID, outcome, and reason when refused | Return once via `MdEditorResult`. Clear after delivery, like `file_action`. |

Use half-open UTF-8 byte ranges in the exact current Markdown. A display range may differ from the edit range.
For “the the”, underline the second word and show deletion of the preceding space with that word.
Check the complete edit against the permitted range. Require a nonempty target in the first version. Allow deletion with an empty replacement. Reject a replacement identical to the original.

The app allocates a new instance number on initial creation, session installation, or editor replacement.
A session ID, path, editor pointer, or revision alone cannot distinguish every reopening.
Use `MdDocument.revision` for content validity. `MdEditorResult.changed` indicates a host-buffer change and can miss typing-style or trailing-paragraph changes.
Keep provider request IDs distinct from item IDs and decision IDs. Never reuse an ID while an earlier response could still arrive.

Borrow edit bytes only during the apply call. Keep the mark array immutable through `end_frame`.
The editor may retain compact projected ranges and IDs for subsequent input. Retain no borrowed app pointer between frames.
Discard projections on revision, view, or mark generation change. Increment the generation when the app publishes a new batch for the same revision.
Use the next draw boundary to replace or free published arrays. Release private storage in `MdEditor.close` and app storage in `MdApp.close`.

Prefer a one-shot decision in the draw inputs over a second host call immediately after drawing.
That lets the component validate against the synchronized host buffer and its actual capacity before it changes history.
The app must clear the decision after that draw, even if the decision failed. A response from a checker can never supply a decision.

Keep all review state out of Markdown, per-byte `MdStyle`, the clipboard, Undo records, and checkpoints.
Only accepted edits participate in ordinary history and persistence. Personal spelling preferences are separate.
Rebuild the component and its consumers together when the public records grow.

## 1. Establish the baseline

Reproduce these cases in a focused model fixture. The observations below came from a native probe of the unchanged document and Markdown modules.
They describe the existing operations. The acceptance tests for the new operation follow in step 2.

| Input and operation | Observed at this revision |
| --- | --- |
| Load `##  Title ##\n\nA _teh_ dog.\n`. Select the visible word and call `replace` with `the`. | The source became `## Title\nA _the_ dog.\n`. The serializer also changed the heading and spacing. |
| Repeat with `source_replace` at [17, 20). | Only the three requested bytes changed. Undo restored the original in both cases. |
| Load `teh\n`, put the caret at visible byte 3, call `newline`, then replace source bytes [0, 3). | Visible length fell from 4 bytes to 3. Source length stayed at 4. Undo restored the trailing paragraph and caret. |
| Map the visible word in `t**eh** dog`. | The source range [0, 5) contains `t**eh` and omits the closing markers. |

Capture exact source, visible bytes, all style fields including the end style, reference values, both directed selections, typing style, and history position.
Compare with a control editor after Undo and Redo. Reuse the comparisons from [checkpoint tests](../tests/checkpoint-tests.x).
Record the performance baseline described below before adding any review work.

## 2. Apply one literal correction safely

Keep normal typing, Paste, formatting, and Source editing on their current paths.
Add a small model operation for review. Use the same operation for spelling, rules, and literal co-editor changes.

### Validate before changing the live document

1. In the app, match the active instance, request, item, and decision. Reject a pending note switch, obsolete request, or stale alternative.
2. In `MdEditor.draw`, configure access and synchronize the host buffer first. Run the approved decision before layout. Reject a reload that invalidated the revision, an unloaded buffer, read-only or disabled access, and conflicting dialogs.
3. Check revision, bounds, UTF-8 boundaries, expected bytes, valid replacement encoding, and absence of embedded NULs. Use checked length arithmetic. Account for the terminator in the host buffer and the source and visible limits.
4. Map both endpoints with the existing source maps. Use `source_offset(left, false)` and `source_offset(right, true)` on the visible span. Require an exact round trip, matching literal bytes, one prose run, and uniform style. Reject hidden syntax, ambiguous boundaries, and cross-block changes for this operation.
5. Construct candidate source from the exact prefix, replacement, and suffix. Parse once into a temporary document. Factor the source construction out of `source_replace_with_caret` if that avoids duplication. Keep its current behavior covered by [source model tests](../tests/source-model-tests.x).
6. Compare the candidate with the intended visible splice. Check the mapped prefix and suffix, inherited formatting, block boundaries, list metadata, and surrounding links. Compare link destinations and reference values, since temporary IDs can differ. Verify literal punctuation stayed literal. Reject any other parse effect.

### Preserve editor state and commit once

For a literal fix, use the existing visible `splice` after validation. It captures a before-image and moves the untouched suffix, including the end style.
Assign the original run style to inserted bytes. Adopt only the candidate source and its maps using `take_source`.
The existing document keeps its references, trailing paragraphs, and other independently stored visible state.
Do not call `finish_edit` here because it serializes the entire document.

Use `source.mapped_length` to distinguish mapped text from an omitted tail. For the first implementation, support a verified suffix of empty trailing paragraphs.
Require the new mapped length to match the old mapped length plus the visible change. Retain that suffix and its styles.
If the mismatch has another cause, refuse the edit and leave the suggestion available as advice. Never infer missing formatting from the new parse.

Preserve a disjoint selection in each coordinate system. Shift positions at or after the interval’s right boundary by the corresponding byte delta.
Keep a selection ending exactly at the start on the left. Preserve reversed selections.
Collapse a selection intersecting the edit to the replacement end. A caret at the start follows the replacement.
Keep the typing style for a disjoint caret. For a collapsed affected selection use the resulting run’s typing style.
Handle a caret in an omitted trailing paragraph independently of its clamped source position.

Before mutation, check that one retained transaction fits the existing history budget. For a literal edit, bound its payload using both replaced spans, both inserted spans, and the changed styles.
If the bound is too large, refuse the review edit without changing the ordinary history policy.
Record one non-typing transaction with `record_edit` after setting both selections and typing state.
Synchronize the host buffer again before drawing or reporting success. Use the existing changed and dirty reporting.
Return the decision outcome separately. On success, invalidate all competing marks for the earlier revision.
On refusal, preserve text, styles, selections, typing group, dirty state, and both history branches.
Never create a transaction and undo it to simulate refusal. Recording an edit can already discard Redo.

Report distinct reasons for **Out of date**, **Editing unavailable**, **Cannot preserve formatting**, **Invalid replacement**, and **Does not fit**.
Keep existing limit diagnostics for genuine capacity failures. A stale response should never look like a full document.

**Proof.** Correct the first two fixtures without incidental changes. Preserve the trailing paragraph in the third.
Show advice without a one-click fix for the fourth. Also test CRLF, multibyte text, apostrophes, escaped punctuation, entities, italic link labels, repeated identical words, and markup introduced by a replacement.
Refuse split UTF-8, wrong expected bytes, invalid lengths, and a too-small host buffer with a live Redo branch.
Verify one Undo after adjacent typing restores only the correction. Verify Redo and a checkpoint round trip.

## 3. Locate passages and draw marks

1. Expose a bounded prose iterator in the component. Return visible spans and their source mapping. Skip `MD_CODE`, `MD_FENCE`, `MD_RAW`, rules, and syntax. Include headings, list text, quotations, and link labels. Exclude destinations. Treat bare URLs separately because they can be ordinary text.
2. Keep word recognition separate from formatting runs. A word crossing a style boundary must never produce two false misspellings. It may receive advice without a literal edit. For complex mappings, display a verified range or offer **Show in Source**.
3. Project the current mark array into the active view. Preserve the original source coordinates. On view switches, reproject without requesting analysis. On resize, use the current layout positions. Check the revision again during paint because a toolbar command can run after canvas submission.
4. Clip marks to each visible row. Share the range-to-pixel calculation with [Find](../packages/md_edit/src/find.x) where it matches. Support variable lengths and overlaps. Find’s fixed-length search is insufficient for this case. Use sorted starts and running maximum ends to skip earlier ranges safely.
5. Paint underlines without changing glyph positions, line height, selection background, Find matches, or the caret. Use distinct line patterns plus a text label. Group coincident items in the menu. Use the same projected ranges for pointer and keyboard inspection.
6. Reveal a requested item without changing the selection. Resizing, incoming batches, and background spelling must never request focus or scroll. Keep hidden source issues in the list until the writer explicitly chooses Source.

**Proof.** Exercise wrapped lines, mixed font sizes, horizontal scrolling where available, dark and light themes, narrow windows, overlapping marks, Find, and both selections.
Test a stale batch arriving after an edit and a view switch in the same frame. Test two embedded editors with overlapping item IDs.
With no supplied marks, verify no scanning, dictionary loading, per-byte review data, or extra layout pass.

## 4. Deliver the first complete interaction

Start with adjacent identical words separated by a single ordinary space in one prose run.
For `Read the the guide`, offer **Remove duplicate**. Preserve the first word and delete the space and second word.
Do not cross punctuation, block boundaries, or code. Allow intentional repetition. There is no automatic replacement.

Add **Review at caret**, **Previous**, and **Next** as keyboard-accessible commands and visible controls.
Use a small word menu with the original, alternatives, explanation, and **Dismiss**.
Keep ordinary clicks, word selection, dragging, task toggles, and link editing unchanged.
Use a deliberate underline action or the review command to open the menu.
Order navigation by source position and ID. When items overlap, show all of them and apply only the chosen alternative.

### Event order

1. [MdInput.draw](../packages/md_edit/src/input.x) routes one event and finishes its frame before the next event. Route an open review control before editor shortcuts. Respect active file and editor dialogs.
2. At the start of `MdApp.draw`, complete pending session installation and file replacement. Retire the old review state before exposing results to the new editor. Poll completed work without waiting.
3. In `MdApp.draw_notes`, resolve a user decision before calling `editor.draw`. Draw review controls early enough to include an acceptance in that event’s draw. Use the previous completed geometry for anchoring. Pass the decision once. Never defer an accepted edit beyond a queued Save, Undo, or typing event.
4. Handle the one-shot result. Clear the pending decision on success or refusal. Recheck current revision before exposing any marks. Do not release published storage until the canvas has finished.
5. Escape closes the innermost review control and restores the previous focus. Use existing focus reconciliation before the next queued key. `MdEditor.suggestion` currently participates in Escape handling. Preserve its [dispatch test](../tests/dispatch-tests.x) and avoid two owners consuming the same Escape.

**Proof.** Test Accept followed immediately by typing, Undo, Save, and a note switch in separate queued sequences.
Test Escape with Find, the notes sidebar, and a modal open. Verify dismissal leaves the document and its checkpoint unchanged.
Use a fixed misspelling with two alternatives to prove the second producer needs no second edit path.

## 5. Ship offline spelling

### Choose an implementation with comparable evidence

Build a small app-only comparison using the same words, language, and devices.
Compare one portable dictionary implementation on all targets with platform-specific adapters where available.
Include the engine, data, and word segmentation in the comparison. Evaluate each dictionary’s language variants and redistribution terms separately.
Record compressed download size, installed size, cold start, retained memory, lookup time, suggestion time, false positives, missed errors, and ranking of the expected correction.

Use an annotated fixture with ordinary prose, names, technical terms, contractions, hyphens, smart quotes, combining characters, accented text, URLs, and code.
Include a small real note and the long document. Report which languages the sample covers.
Prefer one portable implementation if its quality and costs are acceptable. Decide the engine, initial languages, and dictionary distribution before adding a dependency.
If no suitable dictionary is available, keep local rules usable and show the unavailable language in settings.

### Run checks without interrupting typing

- Start with explicit language selection and a spelling toggle. Check completed words first. Delay the word under the caret until a boundary or pause.
- Schedule visible paragraphs first, then the rest in bounded work slices. Use `ui.request_wakeup` while there is work. Yield between chunks even inside one huge paragraph. Carry incomplete tokens across chunk boundaries.
- Invalidate positions on every revision. Restart visible work first and reuse word verdicts keyed by language, dictionary version, personal-word generation, and lookup form. Keep the original bytes for replacement.
- Use a bounded cache. Request ranked alternatives only when a writer opens the menu. Keep suggestion generation out of paint and input dispatch. If a lookup cannot meet the measured budget, compare a worker against smaller batches before changing threading or ownership.
- Reuse the same review items for spelling and local rules. Deduplicate identical findings from the same check. Keep distinct explanations from different checks.

### Give the writer control

**Ignore once** suppresses one occurrence for the current revision. **Ignore in this note** suppresses the word for this open document instance.
**Add to dictionary** adds the word for the selected language across notes. Provide a way to remove personal words. None of these actions edits Markdown.

Use a separate versioned `spelling.json` in app preferences, following the [existing preference operations](../app.x) for styles.
Store the enabled flag, language, and personal words grouped by language. Keep a separate file version and pending operation.
Load into temporary state. Validate version, sizes, and entries before adoption. Use conditional create or replace.
On a concurrent change, reload and reapply a pending single-word action once. Surface an unresolved conflict.
Keep a failed addition available for retry and identify it as unsaved. Preserve an unreadable file. Do not change styles or sessions.

**Proof.** Check ordinary link labels but skip code, destinations, raw blocks, and bare URLs. Exercise language changes during an active scan, dictionary removal, malformed preferences, two windows adding different words, and disabled storage.
Restart native and browser builds. Verify spelling works with external requests blocked after local assets are available. Test a missing dictionary explicitly.

## 6. Prove the co-editor interaction without a service

Use one active request per open document initially. The app owns the conversation and all request state.
Keep the conversation in memory for the active instance. On replacement, cancel work and discard that instance’s conversation.
A late answer for a still-open edited document may remain beside its original excerpt. A reply for a closed or replaced instance must be dropped.

### Writer experience

Open a review pane beside the editor when there is room. At narrow widths use a temporary panel with a direct return to the passage.
Keep the notes sidebar and the selection intact. Show the original excerpt, the writer’s instruction, the answer, and separate changes.
Support **Ask**, **Stop**, **Reply**, **Compare**, **Edit proposal**, **Accept**, **Dismiss**, and **Review again** as relevant.
An edited proposal must be validated and previewed again. **Edit proposal** changes only the draft in the pane.

Start with selected visible prose. With an empty selection, offer the current paragraph explicitly.
Show the exact excerpt and instruction before sending. Keep other notes, paths, hidden link destinations, and unselected text out of the request.
A raw block can itself contain a URL. Display the actual bytes to be sent in readable form.
Require a new choice to widen scope or include Markdown. Declining an expansion keeps the existing scope.

### Minimal agent operations

| Operation | Input or output | Local responsibility |
| --- | --- | --- |
| Read approved text | Request ID, instruction, passage IDs, approved text, and approved prior turns | Keep the document identity, revision, file path, and coordinate maps local. |
| Return observations | Passage ID, exact quotation, explanation or question, and optional replacement alternatives | Resolve only inside the captured passage. Validate every item before display. |
| Receive an outcome | Request ID, item ID, and accepted, revised, dismissed, cancelled, or stale status | Record locally. Include in a later approved exchange only when relevant. Do not automatically transmit edited prose. |

For the example, the app can assign passage `p1` to the selected sentence.
A complete first response could be as small as the following.

```json
{
  "request": "r1",
  "items": [
    {"passage": "p1", "quote": "soon", "question": "Can you give a date?"}
  ]
}
```

After the reply, a new request can return the same quotation with `"alternatives": ["on Friday"]`.
The app assigns item IDs and resolves offsets. A missing or repeated quotation permits a comment only. Offer reselection.
Never guess which occurrence the agent meant. Resolve the expected source bytes locally. Only a writer action can submit an edit.

### Lifecycle and failure handling

| Event | Behavior |
| --- | --- |
| Submit | Copy the approved excerpt and mapping. Mark the request pending. Keep typing available. |
| Matching response | Verify request, active instance, revision, and passage IDs. Publish complete items at a draw boundary. |
| Selection or view changes | Keep the original target. Never retarget a reply to the current selection. |
| Content changes, including Undo or Redo | Expire edit locations. Preserve the earlier excerpt for comparison. Require a fresh review to apply. |
| Cancel, replacement request, or note switch | Retire the old request immediately. Discard later events for that request, even if transport cancellation fails. |
| Failure, timeout, malformed reply, or excessive payload | Leave the document alone. Explain the failure and offer a manual retry using a fresh scope check. |
| Accept one of several suggestions | Expire the other alternatives and all old positions. Keep the explanations and offer to review remaining items again. |

Use an injected clock and a queue of scripted responses in the test executable. Do not ship a simulated assistant in the application.
Exercise a question with no edit, two alternatives, an ambiguous quote, a changed selection, identical text in two notes, replies in reverse order, cancellation, application shutdown, and rejection after a note switch.
Compare the entire serialized request to the approved fixture, including follow-up context. Assert no unsolicited requests during typing, open, or save.

## 7. Review larger changes explicitly

For a paragraph revision, first trim verified unchanged text at both ends on UTF-8 boundaries.
If the remaining edit qualifies for literal replacement, use step 2. Do not discard context used to validate the original request.
Keep multiline or formatting changes behind a separate **Review Markdown** choice.

1. Show the exact original and proposed Markdown side by side or stacked at narrow widths. Include whitespace and delimiters.
2. Parse the candidate in the surrounding document. Show the formatted result and identify structural changes, including links, list nesting, and fences. Use the editor’s supported Markdown subset.
3. Verify unchanged text, formatting, and semantic references outside the permitted range. If a delimiter changes later paragraphs, block acceptance and offer explicit reselection. Preserve independent visible state or refuse.
4. Bind the preview to the current request, source revision, edit range, and exact replacement. Recheck all four on acceptance. Validate reference capacity before merging IDs and preserve history-only references.
5. Use the same checked decision and single history transaction. Limit the first version to one contiguous change. Keep unsupported cases available for discussion or manual editing.

**Proof.** Test a changed emphasis delimiter, a link destination, a list item, an unclosed fence, omitted trailing paragraphs, and reference exhaustion with Redo available.
Verify an old preview cannot authorize newly edited wording. Compare the approved preview with the actual result after acceptance, Undo, Redo, and restart.

If a future task needs an atomic multi-passage revision, validate all ranges against one base, reject overlaps, build one candidate, and record a single transaction.
Measure history growth first. The current delta spans from the first changed byte to the last. Two distant edits can retain most of a note.
Defer automatic rebasing, background AI review, cross-note access, and persistent conversations until each has a specific use and an explicit decision.

## 8. Connect one approved service

Choose the service, model, supported platforms, data handling, usage limits, and account setup before live integration.
Decide separately how the hosted browser app can connect. A native integration alone does not establish browser support.
Do not embed a private service credential in a distributed application or site.
If a hosted relay would be required, describe its operation, maintenance, and cost for a separate decision before adding it.

Keep the adapter in the application. Use direct start, poll, cancel, and close operations, following the existing application polling pattern.
Pass owned request bytes and consume bounded replies. No worker or transport callback may retain a live editor or UI pointer.
Translate the chosen service response into the records from step 6. Keep incomplete output in the conversation view only.
Set explicit timeout, excerpt, reply, alternative-count, and cost limits appropriate to the service. Show truncation before submission or ask for a smaller selection.
Never silently retry a paid request.

Run the deterministic conversation suite against synthetic adapter fixtures first.
Then use an approved synthetic note for one live question, one follow-up, one cancellation, and one accepted correction per supported platform.
Verify the transmitted excerpt and displayed outcome. Keep live usage outside routine checks. If disconnected, retain local spelling and all ordinary editing.

## 9. Verify the combined application

### Test placement and execution

Add `tests/review-tests.x` with its own `main` and offscreen fixtures.
Register `review-tests` in `build-public.py` under `TESTS` with only the package and its test source.
Add explicit invocations of `./builds/review-tests` to `check-input` and `node builds/web/review-tests-node.cjs` to `check-web` in the [Makefile](../Makefile).
Building the executable alone does not run it. Run spelling and co-editor fixtures in the app dispatch tests.
Keep these fixtures out of the shipped app. Exercise real browser storage and canvas input separately from Node.

| Concern | Existing checks to extend or rerun |
| --- | --- |
| Source fidelity and history | [Source model](../tests/source-model-tests.x), [Undo](../tests/undo-tests.x), and [checkpoint](../tests/checkpoint-tests.x) |
| Keyboard, focus, and view switches | [Dispatch](../tests/dispatch-tests.x), [focus](../tests/focus-tests.x), and [transitions](../tests/transition-tests.x) |
| Active document identity, dirty state, and restart | [Session app](../tests/session-app-tests.x) with isolated native storage and the browser procedure in [editing sessions](EDITING-SESSIONS-SPIKE.md#application-integration) |
| Browser behavior | [Site checks](../tests/site.cjs) plus a dedicated local page for deterministic review actions if needed. Check narrow layouts, blocked service access, personal words, and reload. |
| Host compatibility | [Package example](../packages/md_edit/examples/host/main.x) with no review input and [independent embed](../embed/README.md) with review off. Exercise an opt-in host in the offscreen tests. |

Use a toolchain prepared by [tools/build-toolchain](../tools/build-toolchain) and set `X2C_HOME` to its installation.
Record the actual toolchain revision. The script currently pins `60fe1435`. The root README names `16034164`.
Use the script for this checkout. Run builds sequentially because they share output directories.

```sh
make check-native
make check-web
make check-site
make embed-check
make -C packages/md_edit/examples/host check web-check

python3 build-public.py undo-tests
./builds/undo-tests
python3 build-public.py web-undo-tests
node builds/web/undo-tests-node.cjs
python3 build-public.py checkpoint-tests
./builds/checkpoint-tests
python3 build-public.py web-checkpoint-tests
node builds/web/checkpoint-tests-node.cjs
```

Run the separate [session integration procedure](EDITING-SESSIONS-SPIKE.md#application-integration) for note switching and recovery.
Keep routine UI tests offscreen. Verify platform-specific controls separately on macOS, Linux, and in the browser.
Report untested paths explicitly.

### Performance and capacity

Compare the unchanged baseline, the new build with review disabled, local rules enabled, spelling enabled, and a delayed co-editor request.
Use identical builds, hardware, viewport, and scripted edits for each comparison.
Use a short note, [Long Document.md](../examples/Reference/Long%20Document.md) at 153,621 bytes, a single long paragraph, dense overlapping marks, and a synthetic near-limit document.
Measure model capacity separately from full-window layout. A successful model test establishes no rendering budget.

| Measurement | Record |
| --- | --- |
| Typing and scrolling | Median and 95th-percentile input-to-completed-frame time in milliseconds. Report event count and separate cold and warm runs. |
| Checking | Time to first visible underline, total scan time, longest uninterrupted work slice, and peak queued bytes. |
| Applying a change | Time and peak memory for one word and one paragraph, separately from background checking. Include preview, Undo, and Redo costs. |
| Distribution | Native archive and compressed web bytes before and after dictionaries. Record dictionary memory and Wasm memory growth separately. |
| Conversation | Requests sent, cancelled, and made stale by unrelated edits in the scripted workload. Measure waiting time separately from UI work. |

Start with a proposed 2 ms budget per background slice and a 250 ms typing pause. Tune them from measurements.
With review disabled, require zero additional document scans, mark allocations, dictionary loads, and service calls.
With review enabled, investigate any repeated typing regression outside baseline variation before adding threads or caches.
Check the existing 16 MiB source and visible capacities, 4,095 reference slots, host buffer limits, and 128 MiB history budget.
If a near-limit test cannot complete, retain the failing workload and report the last measured size for each target.

### Distribution and documentation

- Keep portable engine and dictionary inputs pinned and reproducible. Include notices and language data in the appropriate app bundles and web assets. Verify packaged builds offline. Inspect the web output from `make web-build` because it copies an explicit asset list.
- Preserve the existing manifest, release targets, and `export-subst`. Keep app inputs here. Discuss any required shared packaging change in x2c separately.
- Update [the reference](REFERENCE.md), [interaction guide](INTERACTIONS.md), [package contract](../packages/md_edit/README.md), and user examples as each feature becomes available. Explain what remains local, what leaves the app, what persists, and why Apply may be unavailable.
- Verify that disabling the service stops new requests and retires pending work. Disabling spelling removes its marks. Neither action changes the note. A build without review must still open saved notes and existing checkpoints.

## Decisions before implementation expands

| Decision | Recommendation | When to resolve |
| --- | --- | --- |
| Correction fidelity | Preserve unrelated source and visible state. Offer advice alone when proof fails. | Before step 2 |
| Public component interface | Start with optional review input and one-shot output. Confirm lifetime and rebuilding costs against both hosts. | Before exporting the interface in step 3 |
| Dictionary and languages | Prefer a portable offline engine if quality, licensing, memory, and download measurements support it. | After the comparison in step 5 |
| AI access | Start on explicit request with selected prose, in-memory conversation, and approval for each change. | Before the first real request |
| Additional infrastructure | Require measured need and a separate decision for workers, a hosted relay, automatic rebasing, or persistent conversations. | Only if the corresponding limitation appears |

The first user-facing milestone ends with one exact, undoable repeated-word correction in both views.
That result establishes the component boundary before committing to either external dependency.

## Implementation record · 12 December 2026

The current build includes literal corrections, marks in both views, repeated-word removal, offline English spelling, optional writing checks, and inline local rewrites. The [Review menu](../examples/MDEdit%20Guide.md#review) opens beside the marked word. It lists corrections above a row of icon buttons.

- The [component](../packages/md_edit/README.md#marking-passages-for-review) stores source and visible byte ranges for the current revision. It accepts delayed marks and orders them by source position. F7 and Shift-F7 reach coincident findings individually. The editor checks an approved correction before committing one history entry.
- The [app](../app-review.x) waits 250 ms after an edit. It scans about 4 KiB per pass, starting near the viewport when a paragraph boundary is available within 4 KiB. It wraps to earlier text once. The first 512 local marks limit memory and drawing work. A fresh scan can flag a word again after a change to settings. The cache holds 128 positive lookups from the immutable dictionary.
- [Spelling preferences](../spelling/preferences.x) use conditional writes. A conflicting save reloads the latest data and retries the pending change once. The supported language is English. The personal dictionary holds up to 1,024 words.
- [Local review](../coedit.x) snapshots a selection when the writer chooses a rewrite style. With per-note permission it can instead review one visible paragraph after a pause. The desktop app uses [system curl](../ollama.c) to contact Ollama on loopback. The WebAssembly app omits the rewrite controls and the connection to Ollama. The app keeps one request in memory, discards stale responses, and retires the excerpt on note replacement.
- [Dispatch tests](../tests/dispatch-tests.x) exercise the chooser and supply replies directly. A paragraph suggestion needs a unique quotation. The editor checks the original source before accepting either alternative. [Session tests](../tests/session-app-tests.x) check that switching notes ends automatic review.

### Earlier verification before local rewrites

The native and Node/Wasm suites each passed 44 review checks and 332 input checks. Both embedding examples passed on both targets. The macOS development bundle passed `codesign --verify` and its built-in checks. The browser site test passed. In a separate Chrome session, the editor corrected “recieve” and removed a repeated “the” after the browser went offline. The two edits left the caret in the next paragraph. These checks used the toolchain built from `60fe1435`.

### English data and measurement

The app includes 84,103 entries in [the dictionary](../spelling/english.gz). Run `python3 spelling/import-english.py --download` to fetch missing inputs and rebuild the dictionary and its [notice](../spelling/NOTICE). Use `--cache DIRECTORY` for a local copy of `esdb.tgz`, `cspell.tgz`, and `written.csv`. The importer verifies all three SHA-256 hashes. Normal builds use the checked-in data offline.

The [importer](../spelling/import-english.py) combines the standard US and both standard British [ESDB word lists](https://github.com/en-wl/wordlist-diff/tree/rel-2026.02.25) with lowercase ASCII entries from [CSpell software terms](https://github.com/streetsidesoftware/cspell-dicts/tree/main/dictionaries/software-terms) 5.4.11. It retains calendar names and editing terms. Written lemma counts from [Lingevo’s Open American National Corpus lists](https://lingevo.com/resources/) rank existing entries only. The counts favor US prose and can undercount inflected forms. Each entry stores a one-byte logarithmic weight. The generated table occupies 909,434 bytes including offsets. Hosts that use only the component omit the table.

The [dispatch suite](../tests/dispatch-tests.x) checks dictionary membership, the first result for 47 typos, and a word with no close match. In a development sample with those 47 typos plus “excersize” and “definatly”, the intended word ranked first for 34 of 49 at `28865c1` and 47 of 49 after the change. The last two still missed “exercise” and “definitely”. These examples guided tuning. They do not estimate accuracy on new writing.

### Historical measurements with the original dictionary

The complete browser application grew from 9,551,695 to 10,315,049 bytes of Wasm between the step 2 build and the original spelling build. Gzip at level 6 reduced those sizes to 4,054,623 and 4,284,819 bytes respectively. These sizes include changes to the app, component, examples, and dictionary. Actual transfer size depends on server settings.

A local comparison used 43 English words, including names, US and British variants, and editing terms, plus 19 deliberate typos. The original subset missed five valid words, including Friday. After the supplemental words, the list missed one name, Gary, and recognized none of the typos. The Mac's lowercased `/usr/share/dict/words` missed seven valid words and accepted one typo. This sample measures dictionary membership only. Platform spelling services, multilingual detection, and broad correction quality remain untested.

The comparison used lowercase lookups on these two lists in order.

```text
Please review the draft before Friday and check spelling in this sentence color colour gray grey organise organize receive their friend spelling address necessary definitely separate tomorrow written sending changes suggestions dictionary browser offline undo redo link folder code Markdown MDEdit Wasm Gary
teh recieve freind adress necesary definitly seperate tomorow writen sendng chagnes sugestions dictionry broswer speling untill wierd mispell langauge
```

A native offscreen sample on this Mac timed the checking calls separately from layout and paint. One pass over a 40-byte example took 0.27 ms. Generating alternatives and the menu for “recieve” took 0.50 ms. The 153,621-byte Long Document example used 37 passes, 3.72 ms total, with a longest pass of 0.25 ms. A 111,000-byte text with frequent misspellings reached the 512-mark limit in three passes. These are single elapsed-time samples.

### Initial performance sample

Compared the unmodified package at `663a59b` with the component change and no supplied review edit.
Used x2c 0.16.3 from the pinned toolchain on this Mac. Each of four alternating runs drew a fresh 1040 × 820 offscreen editor.
Each run then inserted one ASCII character at the beginning of the formatted document on each of 40 frames.
The unit below is elapsed milliseconds. The first draw is the median of four samples.
The two insertion columns summarize all 160 frames per build from frame start through completion. This measures command execution and drawing, excluding OS input delivery.

| Target and document | First draw, before → after | Median insert, before → after | 95th percentile insert, before → after |
| --- | ---: | ---: | ---: |
| Native, 22-byte note | 1.87 → 1.89 | 0.76 → 0.77 | 0.80 → 0.82 |
| Native, Long Document.md | 10.06 → 9.98 | 6.26 → 6.30 | 6.71 → 6.88 |
| Native, single 153,621-byte paragraph | 5.85 → 5.87 | 3.88 → 4.03 | 4.28 → 4.29 |
| Node/Wasm, 22-byte note | 8.33 → 8.42 | 0.97 → 0.98 | 1.32 → 2.57 |
| Node/Wasm, Long Document.md | 21.13 → 21.33 | 12.45 → 12.40 | 13.09 → 13.10 |
| Node/Wasm, single 153,621-byte paragraph | 10.43 → 10.59 | 9.51 → 9.52 | 9.97 → 9.81 |

The short-note Wasm tail varied. In ten additional runs per build, the 95th percentile was
2.45 ms before and 2.46 ms after across 400 insertions each. Excluding the first five insertions
of each run, it was 1.10 ms before and 1.11 ms after across 350 insertions each.

A separate model-only probe replaced three bytes in a 153,621-byte synthetic paragraph in
0.90 ms native and 3.30 ms under Node/Wasm. At 16,777,215 bytes, the same operation took
116 ms native and 266 ms under Node/Wasm. Both runs restored the original with Undo and the correction with Redo.
Peak resident memory for the entire near-limit process, including load, Undo, and Redo, was
1,009,664,000 bytes native and 915,865,600 bytes under Node. These are single observations.
They do not establish that a near-limit note fits with layout, a dictionary, and retained history.
This initial sample excluded scrolling, marks, background scans, and service calls.
