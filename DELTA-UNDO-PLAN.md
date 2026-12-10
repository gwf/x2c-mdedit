# Delta-based Undo and document capacity

Status: implemented and checked in native and WebAssembly builds, 2026-12-04.
Gary selected delta-based Undo design before increasing document limits.
This replaces the full-snapshot history direction in
`IDIOMATIC-REWRITE-PLAN.md` for this change only.

## Goal and boundaries

Keep exact source, formatted editing, selection restoration, and typing
grouping consistent in native and browser builds. Retain changes instead of
whole documents for ordinary edits. Keep the implementation in `md_edit`.
The application, platform shim, file_store, CUI, and x2cui need no Undo API.
New and successful Open still create fresh history. Save does not clear it.
The saved snapshot remains application-owned and determines Modified.

Do not raise the current limits until the new history passes both builds.
The present maxima are 65,535 visible UTF-8 bytes, 262,143 source bytes,
and 4,095 shared link/formatting references. These are independent bounds.
Opening must validate before replacing the current document or file identity.

## Evidence behind the design

Native probes used an isolated copy with larger limits and x2c 0.16.3.
The ordinary corpus contains headings, paragraphs, inline styles, and links.
A 1,048,576-byte source produced 716,384 visible bytes.
After 48 edits, retained full snapshots used 359,820,000 bytes approximately
(343.15 MiB). The former 48-snapshot ceiling permitted 47 Undo transactions.
Snapshot payload is `(visible_length + 1) * 9 + source_length + 1` bytes.
The native style record occupies eight bytes, plus one visible byte per entry.

Three executed cases reject a source-only representation:

1. Collapsed Bold changes typing style without changing source.
2. An empty trailing paragraph changes visible state without changing source.
3. Formatting a word also canonicalizes earlier heading syntax. The source
   change begins outside the selected visible span.

Therefore, visible and source changes need independent offsets and contents.
Styles include the sentinel after the last visible byte. That sentinel can
represent an empty block and must participate in comparison and restoration.

Independent layout arrays reduced the same ordinary corpus's source-view
allocation from 120,352,680 to 31,538,984 bytes. Peak resident memory did not
fall comparably because unused baseline allocations were not fully resident.
Native timings were single runs and do not establish an interactive speedup.
No browser memory or latency claim follows from these native probes.

Reproduction artifacts remain under ignored `builds/capacity-probe/`:
`REPORT.md`, `delta-cases.x`, `delta-cases.log`, and `LAYOUT-AFTER.md`.
The implementation tests must retain the three counterexamples above.

## Proposed internal representation

Use a heap-owned `MdUndoEdit` class for one reversible transaction. Keep
small splice descriptors, selection state, and history bookkeeping as value
records inside their owners. Use symbols for operation categories if needed;
do not introduce an enum for transaction dispatch. Existing compact per-byte
style fields and simultaneous mark bits retain their current representation.

Each edit owns one immutable payload containing:

- A source splice: offset, removed source bytes, and inserted source bytes.
- A visible splice: offset, removed and inserted visible bytes and styles.
  Include a changed trailing style sentinel even if no text changed.
- Before and after visible cursor/anchor, source cursor/anchor, and typing
  style. Text lengths follow from the splices and current model.

The two splices can have different positions and lengths. A style-only edit
can have equal removed and inserted text. A typing-style edit can contain
only metadata. Do not treat every caret movement as a transaction.

Find common prefixes and suffixes separately for source and visible state.
Compare style fields explicitly; `MdStyle` contains padding, so `memcmp`
does not establish semantic equality. One outer changed range per model is
the initial proposal. Distant changes can retain unchanged bytes between them;
multiple disjoint patches are a later optimization only if measurements warrant.

The history owns retained edit objects and releases them on eviction, redo
truncation, New/Open, and close. No process-wide owner or intern pool is needed.
Store no geometry, syntax flags, or source-boundary arrays in history.
Its cursor counts applied transactions, from zero through the retained count.
Undo requires a nonzero cursor; Redo requires a cursor below that count.
Update internal tests that currently interpret the cursor as a snapshot index.

## Capturing transactions

Source editing already parses a staged document. Map its link and metadata IDs
into the live document's stable IDs, then compute both splices before releasing
the old arrays. Publish the staged state and edit together after validation.

Formatted operations currently mutate arrays in place. Two implementations
are possible:

| Approach | Cost and consequence |
| --- | --- |
| One transient before-image | Simple first implementation; copies the current source, visible bytes, and styles once per transaction, then retains only the delta. Comparison and copying remain O(document size). |
| Capture touched ranges before writes | Reduces transient copying, but every mutator and block repair must report all affected ranges. Adds obligations to splice, prefix, normalization, style, task, link, and indentation code. |

Recommend one transient before-image for the first implementation. This removes
retained snapshot multiplication without changing every mutation contract.
For the measured 1 MiB ordinary document, that transient payload is about
7.5 MB, excluding staged parsing and allocations. It does not promise constant
typing latency. Measure end-to-end editing before deciding whether range
capture is necessary. Release the before-image immediately after commit or
refusal. Gary approved proceeding with the recommended implementation.

Serialized source is now validated before committing a formatted edit.
The former `refresh_source` could generate source beyond the source limit
through metadata expansion. A refusal preserves both models,
selections, history, and saved-state behavior. Use the staged result or the
transaction's before-image to preserve that atomicity.

## Undo, Redo, grouping, and references

Undo applies removed contents in place of inserted contents. Redo applies the
forward splice. Restore the corresponding selections and typing style.
Rebuild source mappings using the existing source-restoration operation,
without replacing the independently restored visible model. Invalidate layout
through the document revision. Switching views creates no history entry.

Preserve current one-second typing grouping and its selection/view boundaries.
Compose grouped changes into the preceding transaction, retaining its original
before state and the newest after state. Do not replace it with only the last
keystroke's delta. A new edit after Undo releases the abandoned redo branch.
There is no transaction-count ceiling. The 128 MiB budget controls retention.
For initial grouping, apply the preceding transaction's inverse to the temporary
before-image, then compare that original group state with the new result.
Replace the immutable grouped record only after the composed record is ready.
Do not retain a full before-image between keystrokes.

Reference reclamation must trace the current model, both sides of every retained
visible/style delta, and both typing styles. A link or formatting metadata ID
cannot be reused while any retained edit can restore it. Release unreachable
entries after redo truncation and history eviction. Review `can_merge_links`,
`merge_links`, and `reclaim_links` together; adding deltas must not weaken the
existing reference-capacity refusal behavior.

## Approved history memory policy

Use a 128 MiB retained-delta budget with no fixed transaction-count limit.
Count allocated payload bytes and edit-object storage, including list links and
selection metadata. Both Undo and Redo transactions count against the budget.
Keep 10,000 transactions if they fit. Evict the oldest completed transactions
only when appending a new transaction would exceed the budget. Grouped typing
counts its composed transaction once. New edits after Undo release the Redo branch.

The existing document limits keep any one transaction well below 128 MiB.
If future document limits permit a single larger transaction, decide its
refusal behavior before raising those limits. No over-budget fallback is needed
at today's capacities. The budget bounds retained delta allocation, not total
process memory, current-document reference strings, transient images, or layout.

Keep the existing 4,095-reference representation limit. Longer history can keep
more reference IDs live; a new reference may therefore reach this separate bound
before the delta budget is full. Refuse that edit without losing history or
reusing a referenced ID. Redesigning reference storage is outside this change.

## Implementation and validation sequence

1. Implement the approved transient capture and memory-only retention policy.
2. Replace snapshot ownership, capture, restoration, grouping, and reference
   tracing together. Keep existing document limits during this transition.
3. Run native and WebAssembly model and dispatch checks. Cover exact source
   spelling, empty blocks, formatting-only edits, reversed selections, UTF-8,
   grouped typing, Undo then branch, exhaustion, and reference reuse.
4. Compare full state before edit, after Undo, and after Redo. Exercise refused
   operations and verify that neither history nor either document model changes.
5. Measure retained history bytes and peak/transient allocation for isolated
   edits and whole-document replacements. Include actual layout and repaint
   for typing latency; model-only timings are insufficient.
6. Test real repository Markdown plus ordinary, newline-heavy, dense-markup,
   long-link, long-line, and many-frame fixtures in native and browser builds.
   Check saving and reopening at the selected boundaries.
7. Select larger limits from those measurements. An initial candidate is
   1 MiB visible and 4 MiB source, not a committed API guarantee. Check the
   complete browser heap, including transient parsing and layout, first.

These are focused checks for this change, not new recurring repository gates.
The optional directory/corpus panel remains a later design discussion. Opening
one file must not imply concatenating files or sharing their Undo histories.

## Implementation evidence

`MdHistory` owns a list of `MdUndoEdit` objects. Appending, evicting the oldest
edit, and moving the Undo cursor do not shift an array of retained records.
The byte count includes each edit object and its requested payload allocation.
No temporary before-image survives completion or refusal of an edit.
Undo/Redo currently also use a temporary image to apply the reversible splice,
then rebuild source mappings. This retains linear copying costs; it does not
claim constant-time editing or Undo for large documents.

Native and WebAssembly passed the same checks:

- Retain 10,000 independent edits below budget, Undo all, and branch afterward.
- Apply 160 replacements of 60,000 visible bytes. Retain 111 transactions at
  133,213,320 bytes, below the 134,217,728-byte budget. Undo to the eviction
  boundary and Redo all retained changes.
- Verify exact record accounting, Redo release after branching, and empty
  history after loading another document.
- Restore typing-only changes, empty trailing paragraphs, independent source
  canonicalization, styles, and reversed selections.
- Refuse serialization beyond the source limit without changing content,
  source, selection, history, or revision. Undo still works after refusal.
- Exercise retained-reference exhaustion without losing history or source.
- Pass 4,387 model checks, 34 source-model checks, 85 component-event checks,
  38 source-view checks, and 313 dispatch checks on each build.
- Pass 80 document-command checks natively and in the browser with IndexedDB.

The focused budget fixture is optional and can be repeated from `md-editor`:

```sh
python3 build-public.py undo-tests
./builds/undo-tests
python3 build-public.py web-undo-tests
node builds/web/undo-tests-node.cjs
```

These results cover the existing document limits. Multi-megabyte interactive
latency, browser peak heap use at increased limits, and a new capacity choice
remain future work. No document limits were raised in this implementation.
