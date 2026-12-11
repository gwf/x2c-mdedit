# Persistent editing sessions in MDEdit

## Outcome

Edit A, select B, edit B, and return to A without a Save prompt. Both notes keep their dirty dots. A resumes at its selection with its own Undo and Redo history. Restart MDEdit and repeat the same checks. Only an explicit document save writes the edited Markdown back to its file.

Use the existing notes sidebar for this experiment. Add a **Modified files** section for unsaved edits, including untitled drafts and notes outside the displayed folder. The folder tree still opens saved notes and lets users resume their retained history.

## Storage convention

On macOS and Linux, use `$XDG_STATE_HOME/mdedit/sessions/` when the variable contains an absolute path. Otherwise use `~/.local/state/mdedit/sessions/`. Resolve the user's home once. Report an unavailable state directory if neither location can be resolved. Create the session directory on first use with user-only access. This home-relative convention works from a launcher, a shell, or an unrelated working directory. The XDG specification explicitly includes open files and undo history in persistent state. [XDG Base Directory Specification](https://specifications.freedesktop.org/basedir/latest/)

Use one logical checkpoint per session, named by an opaque session ID. Store it in one atomic file on native. In the browser, use an origin-local IndexedDB database, proposed name `MDEdit.sessions.v1`. Use bounded chunks and a small committed root for checkpoints above the browser's per-value limit. Keep the same checkpoint encoding on both platforms. The existing notes folder and browser document database still hold saved Markdown. For future native preferences, the matching convention is `$XDG_CONFIG_HOME/mdedit/`, defaulting to `~/.config/mdedit/`. Moving the existing style catalog would need a separate migration so users keep their presets.

## What each session owns

| Owner | State |
| --- | --- |
| Application | Stable session ID, document location and name if assigned, last acknowledged save baseline and version, checkpoint generation, and a short label for listing. Two windows can have distinct sessions for the same document. |
| Editor component | Exact source bytes, visible text and per-byte styles including the end style, reference strings with their original IDs, typing style, source and formatted selections, retained transactions in order, and the number currently applied. |
| Per-session view | Source or formatted view and scroll position. End the current typing group on switch. Restore scroll after layout at the current window width. |

Use a versioned binary format with explicit lengths, byte order, and a checksum. Encode the fields individually. The in-memory records contain pointers, native sizes, and padding. Rebuild source maps and layout when restoring. Keep the stored visible model intact because an empty trailing paragraph can have the same Markdown as a document without it. A deleted link can survive only in history, so its reference must also survive the round trip. [Document model](../packages/md_edit/src/document.x) · [Existing undo fixtures](../tests/undo-tests.x)

Track **dirty** and **needs checkpoint** separately. Dirty compares the current source with the acknowledged save baseline. Undoing to saved bytes clears the dot, even when Redo remains available. Observe changes to persisted editor state independently of the host buffer notification and document revision. The signal must cover history, typing style, both selections, view, and scroll. Only an acknowledged checkpoint covers the generation captured for that write.

## Implementation sequence

### 1. Prove the editor round trip in memory

Add an opt-in capture and restore API to `md_edit`. Keep file paths, storage, and scheduling in the application. Encode an editor, destroy it, and restore the bytes into a fresh editor. Compare the restored editor with a control after *every* retained Undo and Redo step.

Decode into a temporary document. Check lengths, arithmetic, selection offsets, reference IDs, undo ranges in both directions, and consistency of the applied position before adoption. Check bounds against the editor's supported inputs, including a single large transaction. Reject truncated, damaged, and unknown-version records while keeping the active editor usable. Use the existing capture, undo, and source-map operations where their semantics match. [Document restoration](../packages/md_edit/src/document.x) · [Editor synchronization](../packages/md_edit/src/editor.x)

Run the round trip on native and Wasm. Include a history-only link, reversed UTF-8 selection, typing-only formatting, an empty trailing paragraph, exact Markdown spelling, an abandoned redo branch, and a save point older than the retained history. Exchange an encoded fixture between the two builds. Verify the first editor draw against the restored host buffer.

Before building the session UI, measure one storage-backed switch and restart per backend using the ordinary workload and two large histories. Capture the peak while A is still resident and B is being decoded. Include a single transaction above the nominal undo budget. If a supported workload hits a memory or storage limit, require a recoverable error that preserves A and its last committed checkpoint. Report the largest verified workload, peak memory, and switch time. Decide whether to proceed with full checkpoints before adding the recovery UI and multi-window conflict handling.

### 2. Persist and enumerate independent records

Implement list, read, conditional write, and conditional removal for session records. Use a temporary state root for native tests and a dedicated IndexedDB database for browser tests. The current `FileStore` offers list, read, create, and conditional replace. Its public API has no remove operation. Reuse it where practical. Keep any missing session-specific operation local to MDEdit for the spike.

On native, publish a complete record by replacing it atomically in the same directory. Sync the file and directory and distinguish an uncertain sync from confirmed success. On the web, write the new generation's chunks first. Publish a version-checked root containing the chunk list and listing metadata only after all chunks commit. Readers follow one committed generation. Later cleanup must preserve the published generation and any chunks a reader still needs. Enumerate only small headers or metadata at startup. Load the history when the user selects a session.

Use the observed record version for updates and removal. Serialize writes for each ID. If two windows resume the same checkpoint and diverge, preserve the second writer's draft under a new ID on conflict. Show both drafts with enough location and time information to choose between them. A stale completion or close request must never remove a newer draft.

### 3. Switch through the application's normal entry points

Give the application a small table of open sessions and one active `MdEditor`. Keep only listing metadata for paused sessions after their checkpoint commits. Look up named sessions by the document store's normalized identity and filename within the window. Give each untitled note its own ID.

1. Route sidebar selection, Open, New, and Create through one session switch. Finish the current input event and typing group. Flush active edits to the host buffer.
2. Stage the destination. For a new file, use the existing bounded file read and validation. For an open session, decode its checkpoint. Hold the outgoing editor until staging succeeds and its latest checkpoint is acknowledged.
3. Install the destination at the existing frame boundary. Adopt its document, host buffer, and synchronization revision together. Otherwise the next draw can interpret the buffer change as a file load and erase the restored history. Clear stale input and layout state, then restore selection, view, scroll, and focus.
4. Update the sidebar selection, dots in both lists, window title, and browser file identity only after success. Keep A active on a failed checkpoint, cancelled Open, or unreadable B. During a pending switch, either finish an accepted edit to A and checkpoint it, or hold input before accepting another edit.

Use the existing named-file Save path. An asynchronous completion belongs to the submitting session and advances its baseline only to the submitted bytes. A successful Save As adopts the destination under the same session ID. Handle an already-open destination explicitly so its independent draft remains accessible. Duplicate creates a separate destination session and retains the source session. [File commands](../document.x) · [Frame and exit handling](../app.x) · [Sidebar](../notes-pane.x)

### 4. Recover after restart and handle close

Schedule a checkpoint after a short pause in editing. Also schedule a maximum interval during continuous typing. Coalesce changes while a write is pending, then write the newest generation. Flush on switch and orderly quit. A browser tab or native process can disappear between writes, so the recovery guarantee starts at the last completed checkpoint. Measure the interval from accepted edit to committed checkpoint under continuous typing.

List recoverable sessions before selecting a default note. An explicit launch path or browser file URL should select the matching session when unambiguous. If several drafts match, expose the choices. With no explicit file, prefer a recoverable session over automatic example selection. Preserve damaged or unsupported records and identify the affected entry. The user can still open other sessions.

Before issuing Save or Save As, checkpoint the submission's destination, expected storage version or expected absence, and digest of the submitted bytes. Keep the draft and its previous baseline in that checkpoint. On acknowledgment, advance the baseline to the submitted bytes and checkpoint the resulting identity and any newer edits. On recovery, inspect a pending submission's destination. Show the possible destination and keep the recovered draft if the outcome is ambiguous. Adopt a recovered destination only when there is sufficient evidence or the user explicitly confirms it. Never treat later edits as part of the acknowledged save.

When there is no pending submission, compare the original document's saved baseline and storage version before using ordinary conditional Save. If the file changed or disappeared, keep the recovered draft and offer Save As or explicit replacement. Test crashes before the write, after the write but before acknowledgment, and after acknowledgment but before the next checkpoint. Include a first Save As and a named Save As with edits made while the write is pending.

Closing a dirty *note* offers Save, Discard, or Cancel. Remove its recovery record only after the chosen action succeeds. Give that action a separate command from closing the window. Deferred macOS window close and quit wait for outstanding checkpoints and keep the window open on failure. For the existing direct Linux window close and browser unload paths, guarantee recovery through the last acknowledged checkpoint. Browser unload can prompt while a generation or save is pending. It cannot wait for a commit. Test immediate close or reload after an edit on each host. Base exit protection on pending persistence, including a clean note with newly available Redo. [Existing host exit handling](../main.x) · [Current save semantics](REFERENCE.md)

## Evidence required from the spike

| Check | Passing evidence |
| --- | --- |
| Two-note editing | Delete a formatted link in A, edit B, restart, undo in A, and save B. A recovers the exact link and selection. Both dots track their own note. Only B's saved Markdown changes. |
| Independent history | Undo to saved bytes, switch, restart, and redo. The dot clears and returns at the correct steps. Undo after Save crosses the save point while history is retained. A selection-only move survives restart without a text edit. |
| Failure and races | Inject write failure, browser quota failure, interrupted replacement, stale completion, and a failed destination load. Verify the last committed record and every accepted live edit. Run two writers against one Markdown file and two restorers against one checkpoint. |
| Identity and cleanup | Exercise an untitled note, equal basenames in different folders, Save As, Duplicate, a deleted original, explicit discard, and relaunch. Every retained draft is reachable. Closed sessions stay closed. |
| Host compatibility | Exercise the real application and a real browser reload against IndexedDB. Run the existing document, sidebar, undo, and independent embed checks. Run native integration on macOS and Linux and identify any untested host. |

Measure a clean A-to-B open on the original checkout as the baseline. On the same machine and files, time checkpoint encoding, storage commit, restoration, and the interval from note selection to the first editable frame. Report median and 95th-percentile elapsed milliseconds across 30 switches in each direction. Separate the first open from later switches.

Measure a 10 KiB note with 100 small edits, a 1 MiB note with edits in both views, and the existing 60,000-byte replacement workload near the history budget. Record actual source bytes, retained history bytes, checkpoint bytes, bytes written during one minute of typing, peak native memory or Wasm heap size, and the longest input stall. Repeat with 1 and 10 paused sessions to detect retained histories in memory. The existing Wasm link sets a 1 GiB maximum memory, so include peak usage during restoration. [Undo workload](../tests/undo-tests.x) · [Wasm build](../build-public.py)

Recommend proceeding when the correctness checks pass and the measured cost is acceptable for interactive switching. Use 100 ms at the 95th percentile for the 10 KiB switch as a **provisional spike target**. Report larger workloads separately. If full-record writes dominate the timings, measure one narrower alternative against the same workload before proposing an incremental journal or a cache of resident editors. The spike report should give the commands, fixtures, results by host, and any remaining limits.

## Initial round-trip results

The initial codec passed 31 checks on macOS arm64 and 31 in Wasm under Node. Both builds read the other's 603-byte mixed-editing checkpoint and ran nine checks on it. They produced identical bytes. The tests compare retained Undo and Redo states against a control and verify that the first offscreen draw preserves the restored history. [Test harness](../tests/checkpoint-tests.x)

The 60,000-byte replacement workload retained 111 transactions and 133,213,320 bytes of undo history. A single local run encoded that history and the current draft to 120,429,611 bytes. The native encode and decode took 145 ms and 141 ms. Under Node, Wasm took 328 ms and 329 ms. These are in-memory codec timings. The storage-backed switch and peak memory measurements are still open.

```sh
python3 build-public.py checkpoint-tests
./builds/checkpoint-tests
python3 build-public.py web-checkpoint-tests
node builds/web/checkpoint-tests-node.cjs

./builds/checkpoint-tests --write builds/checkpoint-native.bin
node builds/web/checkpoint-tests-node.cjs --write builds/checkpoint-wasm.bin
./builds/checkpoint-tests --read builds/checkpoint-wasm.bin
node builds/web/checkpoint-tests-node.cjs --read builds/checkpoint-native.bin
cmp builds/checkpoint-native.bin builds/checkpoint-wasm.bin
```

## Storage-backed spike results

The macOS and Chrome tests used separate stores for Markdown and session state. On both builds, A kept its live edit and its last committed checkpoint after a failed write. A fresh process or page restored both drafts. Undo recovered A's exact link, Redo removed it again, and a conditional Save wrote B's draft. The native test induced a create conflict. The browser test induced a quota error in the real IndexedDB write transaction. [Storage tests](../tests/session-storage-tests.x) · [Browser reload runner](../tests/session-storage-browser.cjs)

| Workload | macOS arm64 | Chrome |
| --- | ---: | ---: |
| 60 clean opens of about 10 KiB | 0.8–1.1 ms p95 | about 7 ms p95 |
| 60 checkpoint switches with 101 edits per note | 3.0–4.9 ms p95 | about 17 ms p95 |
| One large switch with 133,213,320 history bytes on each side | 1.26–1.65 s | about 0.39 s |

The large switch held A's editor while reading and decoding B. Native peak RSS reached about 598 MiB. Wasm heap capacity reached about 401 MiB. The large switch used a first commit for A. Replacing an existing native checkpoint also checks the old version. Native RSS and Wasm heap capacity describe different memory measurements.

A permitted 7 MiB source replacement produced a 198,181,014-byte checkpoint. Native storage reopened it and Undo restored the original. Chrome rejected the checkpoint because IndexedDB reported a 133,169,152-byte limit for the serialized key and value. Storing 16 MiB chunks and publishing a small per-session root after the final chunk let Chrome reload the large edit and undo it. An injected quota failure after the first chunk of a second generation left the previous checkpoint readable after reload. The successful chunked commit took 138 ms after encoding. The read and decode took 435 ms and reached about 591 MiB of Wasm heap capacity in the same run.

The ordinary switch meets the provisional 100 ms target. One IndexedDB value per session cannot cover the editor's supported transactions. Use one logical record per session with a small committed root and bounded data chunks in the browser. Keep native atomic files available. Before enabling timed automatic writes for large histories, measure how long a background checkpoint blocks input. Large switching can report progress while the outgoing editor remains available if the write fails. A switch test cannot establish the cost to someone still typing while a checkpoint runs.

```sh
python3 build-public.py session-storage-tests
test_root=$(mktemp -d /tmp/mdedit-sessions.XXXXXX)
mkdir -p "$test_root/mdedit/sessions" "$test_root/documents"
for phase in prepare recover stress oversize; do
  ./builds/session-storage-tests "$phase" "$test_root/mdedit/sessions" "$test_root/documents" || break
done

npm ci
python3 build-public.py web-session-storage-tests
node tests/session-storage-browser.cjs
```

## Application integration

The app now uses the checkpoint codec through the editor package. The **Modified files** section shows unsaved drafts and the folder tree marks them with dots. Native storage writes the file on a worker and compares the observed version before publishing it. The browser writes bounded chunks and their root in one IndexedDB transaction. Startup restores a selected session when available and otherwise prefers a recovered draft.

Timed checkpoints cover ordinary drafts. For large drafts, the application starts checkpointing on explicit Save, switch, or deferred quit. Encoding still runs on the editor thread. This avoids an automatic pause during typing while preserving the full history when opening another note. The Linux direct close and browser unload paths recover through the last acknowledged checkpoint.

```sh
python3 build-public.py session-app-tests
test_root=$(mktemp -d /tmp/mdedit-app-sessions.XXXXXX)
mkdir "$test_root/documents"
for phase in prepare recover save-as recover-intent untitled store; do
  env XDG_STATE_HOME="$test_root/state" \
    ./builds/session-app-tests "$phase" "$test_root/documents" || break
done

python3 build-public.py web-session-app-tests
node tests/session-storage-browser.cjs --app
```
