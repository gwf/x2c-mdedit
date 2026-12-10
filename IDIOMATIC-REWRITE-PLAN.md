# Rewrite the Markdown editor in idiomatic x2c

This plan covers `packages/md_edit/src/document.x` and `editor.x`.
Update the source view, hosts, and tests where they call a changed operation.
The current working tree contains the prior rewrite. Use that tree as the
behavior baseline and protect its edits when starting implementation.

## Document ownership

Keep one owned `MdDocument` handle. Give it value records for parsed content,
exact source and its maps, the undo history, and the active edit. Group fields
that move or reset together. These groups can live inside the document without
allocating a separate object for each one. Document the owner and any borrowed
views beside each record.

- **Visible text and styles.** Keep mutable, contiguous bytes and compact
  per-byte styles. Selection, wrapping, and source mapping share byte offsets.
  Keep the current document and source capacity limits. Avoid a change to
  character indexing or the width of the style record in this rewrite.
- **Exact source.** Give source bytes, visible-to-source offsets, and syntax
  flags a single owner. Use `Bytes` for owned byte payloads and consider
  fixed-width `Block` storage for the separately allocated offset tables.
  Use the existing typed operations where they cover the required access.
  A raw base pointer is a local borrow. Reacquire it after storage can grow.
- **History.** Keep the bounded array of snapshots and the current eviction and
  grouping rules. The array has a fixed limit and order. Let each snapshot own
  its text and styles, and let history release them on eviction, redo
  truncation, and close. Keep link and metadata IDs valid for every snapshot.
  The existing link table can keep indexed, explicitly owned byte values.
  This allows a reset or eviction to release storage without tying it to an
  intern pool.
- **Edit and import.** Parse into an `auto` staging owner. Move named storage
  groups on success and let cleanup release the rest. Replace the whole-record
  copy and shell free in `load`. Loading starts a new history. Source editing
  keeps history and remaps staged link and metadata IDs before commit. Check
  size and ID capacity before mutating the live document. Record revision,
  selection mapping, and typing-group invariants next to their operations.
- **Allocation.** Pair the document handle's `xcalloc` with `xfree`. Use
  container cleanup for migrated payloads. Acquire staging storage under an
  explicit lifetime and transfer backing storage with its owner. Verify the
  installed runtime's move operation before relying on it. Preserve the
  existing refusal result for input that exceeds a documented limit.

Affected callers include the host-buffer reload in `editor.x`, source edits in
`source-view.x`, and the model and source-model tests. Read the undo and redo
paths together with every writer of source mappings and link IDs.

## Strings and the UI boundary

Take `String` for whole-document input, Find queries, link URLs, and labels
where callers pass text values. Keep `Buffer` for Markdown assembly. Normalize
a C string once where it enters an operation. Preserve the established meaning
of an empty `String` in loading, searching, and link removal.

Parser spans and mutable edit ranges can stay byte ranges. Interning each
substring or each version of a mutable document would add allocation and
pool retention to ordinary typing. Search the current view with its byte
offsets and a `String` query. Use an installed search operation if it accepts
the existing storage. Otherwise keep the byte search local to Find and
preserve wrapping and selection behavior.

The editor borrows the host's writable buffer and capacity during `draw`.
Keep that signature. CUI events and clipboard transfers also have native
boundaries. Distinguish a missing clipboard value from an empty string before
converting. Copy any value that outlives its borrow into storage owned by the
editor, document, or queue. Retained canonical strings need an explicit pool
lifetime. This plan keeps editable source and undo payloads in owned storage
so ordinary edits need no new pool.

## Symbols, methods, and editor state

- Use `Symbol` for `MdCommand.kind` and the keymap decision. Use named values
  such as `<insert>`, `<format>`, and `<decline>`. Preserve the difference
  between falling back to the default mapping, running a command, consuming an
  event, and declining it. Handle unknown command symbols at the dispatch
  boundary. Migrate the callbacks in `dispatch-tests.x` and the command callers
  in the editor and source view together. Replace numeric test iteration with
  an explicit list of outcomes.
- Keep formatting marks as a bit mask because marks can coexist. Keep block
  kinds compact because they occupy every style record and heading code uses
  their order. Keep CUI keys and modifier masks in their native representation
  because routing receives them from CUI.
- Group editor state by the operation that owns it. Layout owns its cached
  geometry and invalidation keys. Selection interaction owns drag and caret
  state. Find and Link own their dialog inputs. Keep these groups inside the
  editor where their lifetime matches it. Make `draw` read in frame order and
  move input policy out of the layout path. Both hosts keep the existing
  `draw`, `event`, `sync_focus`, and `take_reconcile_request` wiring.
- Put stateful operations on their owners. History clears snapshots, source
  storage releases or transfers its buffers, and the document applies edits
  and maintains both selections. Keep pure scanners as functions. Before
  renaming private helpers, reproduce the pinned compiler's package method
  failure and test the intended private declaration form in a small fixture.
  If the compiler rejects it, use a short private function with an explicit
  receiver and document why. Preserve private linkage.
- Fix closing-brace and `else` placement. Review long functions for operations
  and invariants that belong to a named owner. Review types for fields that
  change together. Explain important storage and lifetime rules at their
  declarations.

## Implementation and verification order

1. Capture the starting native, WebAssembly, and second-host results and the
   rendered notebook screenshot. Record the private-method probe result.
2. Implement the document ownership and import changes first. Verify refused
   edits preserve text, selection, and history. Check exact source spelling,
   source-to-formatted selection round trips, undo grouping, redo truncation,
   and snapshot eviction. Add focused coverage where the existing tests
   leave an invariant untested.
3. Change editor text interfaces, symbols, and UI state. Verify keymap
   fallback and consumption, Find wrapping, paste, focus transfer, and
   Escape followed immediately by typing. Review every changed caller and
   callback, including source view and both hosts.
4. Rebuild and run `make -C md-editor check check-windows`,
   `make -C md-editor web-check`, and `make -C md-edit-host check`.
   Compare the notebook screenshot with the starting render. If a storage
   change alters allocation or traversal on the edit path, compare the same
   typing, source-edit, and undo workloads before and after with the same
   compiler and options. Record absolute results and the reason to keep the
   change. Review the final diff against the guide independently of test
   results.

If implementation calls for a wider style record, a new pool lifetime, or a
change to host obligations, identify the affected callers and cost before
adopting that design.

## Local verification

The native suite, native window check, WebAssembly suite, and second-host
check passed. The notebook screenshot matched the starting PNG byte for
byte. Added tests exercise payloads that survive a temporary scope, history
eviction, redo truncation, refusal before source-link remapping, and Find
wraparound.

On the pinned compiler, receiver-style calls to private package methods fail.
Type-qualified calls such as `MdHistory.clear(d.history)` work with a
`static` method declaration. Use that form for private operations with a
clear owner. Snapshots use owned `Bytes`. The exact source and its maps keep
typed native allocations because the parser sizes them once and indexes
them directly. The source record releases and transfers them together.

The document probe used the pinned native compiler with `-O2`, a document
of 20 Markdown paragraphs, and seven trials of 200 iterations per workload.
The final Markdown length and byte hash matched on each trial. Values are
median process CPU milliseconds per trial.

| Workload | Starting tree | Rewrite |
| --- | ---: | ---: |
| Formatted typing with a checkpoint per edit | 17.829 | 16.931 |
| Source replacement | 2.828 | 2.775 |
| Undo/redo pairs | 5.608 | 5.510 |

These measurements support keeping the ownership changes on these workloads.
Source replacement and undo/redo trial ranges overlapped. The probe measures
document operations and excludes UI drawing. Its source and CSV live under
`md-editor/builds/`.

## Deletion pass

Both views use the same command dispatch and selection movement. Each view
still translates its own byte offsets and geometry. The source view no
longer has its own pointer handler, autoscroll loop, or command dispatcher.

One staging document serves all inline round-trip checks for a serialization.
During a formatted edit, the same staging document then parses the resulting
bytes to recover source mappings. This avoids a document allocation per
inline check and avoids interning the whole serialized document before
reparsing it. Undo still parses the saved source to rebuild its maps. Saving
all maps in history would increase retained memory.

The visible buffers and layout arrays grow with the document. The document
retains its existing capacity limits and reserves space for the terminator
and its style. Each snapshot owns one byte block, and the two source offsets
at each boundary live together in one array. Glyph measurement and drawing
pass borrowed byte spans to CUI.

The following comparison starts from the local tree after the prelude
cleanup. It uses the same pinned native compiler, `-O2`, and seven trials of
200 iterations against 20 Markdown paragraphs. Every final Markdown length
and byte hash matched. Times are median process CPU milliseconds per trial.

| Workload | Before | After |
| --- | ---: | ---: |
| Formatted typing with a checkpoint per edit | 18.443 | 6.515 |
| Source replacement | 2.749 | 2.553 |
| Undo/redo pairs | 5.482 | 5.029 |

The source replacement and undo/redo ranges overlap. The probe does not
measure UI drawing.
