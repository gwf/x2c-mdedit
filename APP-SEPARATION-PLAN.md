# MDEditor application and embed demo

Status — document integration implemented and validated against merged shared packages.
Updated — 2026-12-01.

## Goal

Develop MDEditor as a working editor for one Markdown file per window. Keep a dedicated embed demo for the reusable component.

Desktop and browser builds use the same application commands, dialogs, document state, and editor. A thin platform adapter handles storage and platform lifecycle differences. Each application remains in its own directory.

This document records a plan. Implementation follows review of the proposed boundaries and storage behavior.

## Original organization and evidence (2026-11-30)

- `packages/md_edit/src/` contains the reusable editor, including its document model, Markdown conversion, formatted and source views, Find, style controls, and ordered input handling.
- `md-editor/demo.x` contains `MdApp`. It owns the Markdown buffer, path, saved flag, status message, style catalog, style persistence, and Save dialog.
- `md-editor/main.x` selects notebook, embedded, or full-window presentation. Every presentation uses `MdApp`. The browser launcher selects embedded or full-window presentation.
- The notebook presentation exposes a Save button. Embedded and full-window presentations omit that button, but retain the host's Command-S handler and Save dialog.
- `md-edit-host/main.x` already demonstrates a separate host with a Markdown field and title field. It imports the public component interface.
- The existing save operation calls `Path.write_text`. The baseline runtime opens the destination with mode `w`, writes, and flushes. An application save needs a replacement operation that preserves the previous file if writing fails.
- In the freshly built browser loader, `FS.staticInit` mounts `MEMFS` at `/`. The loader contains no IDBFS backend or persistent document mount. `style-storage.c` explicitly uses `localStorage` for styles. Ordinary Markdown writes currently reach memory within the running browser instance. Browser persistence requires additional wiring.
- The installed `App.frame` interface returns false after Cocoa close or quit sets the internal running flag to false. The native window remains allocated until destruction. There is no public close-request callback or resume operation.

The source baseline is x2c `ae9056997721b4ec5337829ae3ef9e2179568d80`, version 0.16.2, with CUI profile `1.4.0-dev.532c9c23fcbc`.

## Proposed source organization

| Location | Responsibility |
| --- | --- |
| `packages/md_edit/` | Reusable editing component and public API. |
| `md-editor/` | MDEditor application, shared document commands and UI, platform adapters, native and browser entry points. |
| `md-edit-host/` | Dedicated embed demo using the public component API. Include representative surrounding controls and optional component toolbar/status controls. |
| `packages/md_edit/examples/host/` | Small external-consumer example that stays useful outside this checkout. |

Use “MDEditor” for the application and “MdEditor” for the component. Build targets and window titles should identify the application and embed demo clearly. Native and WebAssembly are build targets for both hosts.

Retire the three presentation modes in `MdApp` after their useful demonstrations have moved to the embed host. Preserve the embedded and full-bleed component options there. Update existing tests that instantiate `MdApp` as the host changes.

## Component boundary

Keep these operations in `MdEditor`.

- Text editing, selection, navigation, clipboard editing, formatting, Markdown conversion, and shared undo/redo across source and formatted views.
- Source-view switching, Find, link editing and its popover, block controls, and editor keyboard commands.
- Optional editing toolbar, status bar, style controls, width adjustment, and framed or full-bleed presentation.
- Input ownership, focus restoration, ordered event handling, reconciliation, read-only behavior, and disabled behavior.
- Reporting edits, refusals, selection, command availability, and style requests through the public interface.

The host supplies the Markdown buffer and capacity, saved-state indication, style catalog, and persistence results. The component can display those values. File identity, New/Open/Save commands, file dialogs, unsaved-work decisions, and window lifetime belong to the application.

A containing application can assign Command-S to its own operation. The embed demo must demonstrate this boundary explicitly.

## Responsibilities extracted from demo.x

| Current responsibility | Proposed destination |
| --- | --- |
| Markdown buffer, current path, saved flag | Application document state. Replace the saved boolean with comparison against the last successfully saved Markdown snapshot. |
| Save shortcut, path dialog, save status | Shared application commands and dialogs. Add New, Open, and Save As through the same command path. |
| `Path.write_text` call | Desktop storage adapter. Implement safe replacement before using it for application saves. |
| Style catalog loading, request handling, persistence | Application-owned style configuration. Keep component style controls and preset request protocol. Reuse this support in the demo only where needed. |
| Sample Markdown and presentation-mode branches | Embed-demo fixtures and layout controls. The application starts with an untitled document, or opens a supplied file. |
| Draw/event callbacks and input reconciliation | Small host wiring in each executable, using the existing component protocol. |
| Native fallback-font setup | Host/platform setup. |
| Tests coupled to demo geometry and state | Appropriate application or embed-host fixtures. Retain behavioral coverage during the move. |

Split files by these concrete responsibilities as implementation requires. Avoid introducing a general document framework for the first application.

## Shared application design

Each window owns one editor, one Markdown buffer, one optional storage identity, and the last saved snapshot. Undo/redo remains specific to that document. Compare current Markdown with the saved snapshot so undoing back to saved content clears the modified indication.

The initial layout has an application command bar above the editor. It exposes New, Open, Save, and Save As. Show the document name and modified indication in the shared UI. Mirror the name in the native window title or browser tab title where supported. Place file errors beside the application controls.

The editor fills the remaining window using full-bleed presentation. Its existing toolbar continues to provide editing commands. Its optional status bar continues to show editor information. Keep application file commands visually distinct from formatting controls.

Use shared CUI dialogs for choosing a document and entering a Save As destination. On desktop the dialog presents filesystem locations. In the browser it presents named documents in MDEditor's storage for the current origin. Labels must identify that storage location so users know where their work is saved.

Command-S runs Save. A named document saves to its current identity. An untitled document asks for a destination. Save As chooses a new identity and confirms replacement of an existing destination. Cancellation preserves the current document and selection.

New and Open first resolve unsaved changes with Save, Discard, or Cancel. If Save fails or its destination dialog is cancelled, stop the pending operation. Load and validate an opened document before replacing the current buffer. Reject unsupported size or encoding with an error while retaining the current document. Opening another document establishes fresh history and a new saved snapshot.

A successful save records the exact snapshot written. If editing can continue during asynchronous storage, later edits remain modified. Failure preserves the buffer and modified state and keeps the previous destination contents intact.

Use the same transition rules for application Close and Quit. Native window-close interception must occur before destruction. A browser tab close may permit only the browser's own unsaved-work prompt. That platform constraint must be established before promising identical close dialogs.

## Thin platform adapter

Keep document decisions and user-visible command flows in shared x2c code. The shared file_store package provides document listing, read, conditional safe write, and completion results. MDEditor selects the platform store and uses those shared operations. It also supplies narrowly scoped title and close integration where required.

A storage identity is opaque to the shared document code. The app receives a display name and location from the adapter. Completion distinguishes success, cancellation, storage failure, and changed destination. The shared app decides what to show and whether a pending command can continue.

Desktop reads and writes use the installed x2c runtime where its operations meet the required semantics. The adapter adds safe replacement and any required synchronization. Save must preserve file permissions and define symbolic-link handling before implementation is complete.

The proposed browser adapter persists named UTF-8 Markdown documents in browser storage for the current origin. Reuse the existing Emscripten interop pattern in `style-storage.c` where appropriate. A virtual path or document name maps to persistent content. Report success only after persistence completes.

The current MEMFS implementation provides transient file operations. It does not by itself satisfy this save contract. Emscripten supplies IDBFS as an optional link dependency, but the current build does not enable it. The capability investigation below reproduces destructive reconciliation between stale shared-directory mounts. The recommended browser adapter uses per-document IndexedDB transactions. This remains a proposal for review before implementation.

Browser Open lists documents saved in this browser profile at the same origin. Browser Save persists there across reloads. The application must make that location visible. Access to arbitrary desktop files would need an additional import/export or file-access feature and a separate design decision.

Keep the browser origin stable during iteration. Changing the hostname or port selects different browser storage. Handle storage denial and quota failures as save failures. Browser-managed storage can be cleared by the user or browser, so the application must describe its location accurately.

## Two instances

The initial desktop model permits two processes, each with one window and a different file. Browser tabs provide the equivalent independent instances. Each instance owns its buffer, selection, undo history, pending commands, and modified indication.

Different files must save independently. Store browser documents independently or use transactions that update only the selected document. A full virtual-filesystem flush must not overwrite another tab's newer documents. Verify this property before selecting a persistent mount.

Two instances can also reach the same file. Track the version read or last written. If the destination changes, stop an ordinary Save and offer a deliberate recovery choice, such as Save As or explicit replacement. Check and replacement must be coordinated together. A comparison followed by an unprotected write leaves a race. For cooperating MDEditor desktop processes, use the selected directory lock around reading the expected contents and replacing the file. For browser documents, compare and write within one IndexedDB read/write transaction. Arbitrary external filesystem writers do not participate in the directory lock. Their writes cannot be given a general compare-and-swap guarantee with these APIs.

Style presets remain shared preferences. The current native style writer locks, compares the previous snapshot, and replaces the file. Browser style storage compares and writes without a cross-tab lock. Preserve existing behavior during extraction and record that browser race for resolution before claiming concurrent preset updates are safe.

Launching a second native instance must retain the requested file identity. Verify startup arguments, window titles, file routing, and the eventual macOS application wrapper. Decide separately whether Finder opens files in new processes or new windows. The single-document state model should support either policy.

## Implementation sequence

1. Review the component boundary, proposed native layout, and browser-local document behavior in this plan.
2. Review the capability investigation below. Decide the browser adapter and native close integration, then verify the remaining lifecycle and storage cases before implementing the affected behavior.
3. Extract the dedicated embed demo and application responsibilities. Keep both hosts building natively and for WebAssembly. Preserve existing component and focus checks.
4. Add the shared one-document state and New/Open/Save/Save As flows. Implement the selected thin adapters and truthful error reporting.
5. Add native application launch/title/close integration and browser initialization/reload/close integration. Launch two instances with different documents.
6. Verify the application and embed demo through their normal entry points. Update launch instructions to identify each host and storage behavior.

## Acceptance checks

- The embed demo edits a host-owned buffer and demonstrates focus with neighboring controls. Its file-command behavior belongs to that host.
- MDEditor presents the same file commands and document transitions on desktop and in the browser.
- Both builds open an existing document, edit in both views, save, reopen, and preserve the resulting Markdown.
- Browser documents survive reload and a fresh tab at the same origin.
- New, Open, and application Close handle Save, Discard, and Cancel. Save failure prevents loss of unsaved work.
- Failed writes preserve the existing destination and current editor contents. Saving a snapshot does not clear later edits.
- Undoing back to saved content clears the modified indication. Switching views alone does not mark a document modified.
- Two instances editing different files cannot overwrite each other's documents. A changed destination is detected before ordinary replacement of the same file.
- Shared style storage and its concurrency limitations are verified independently of document storage.
- Existing native and WebAssembly component, dispatch, focus, transition, and window checks pass after extraction.

## Decisions for review

The proposed first application edits one file per window and uses shared CUI file controls. Browser documents live in persistent storage for the current origin. Desktop documents live in the filesystem. These are proposed product choices.

The recommended browser backend is per-document IndexedDB transactions. Desktop writes need a cooperating-process lock and safe replacement. The proposed native close integration belongs in x2cui platform support, using the existing native-window access. Extend CUI only if a bounded integration probe demonstrates a missing capability. The earlier investigation records the baseline behavior. These recommendations require review. Symlink/metadata policy, Finder launch policy, and the verification limits below remain open.


## Capability investigation — 2026-11-30

### Baseline and method

Inspected the exact x2c revision and the CUI sources selected by its native and WebAssembly dependency manifests. Probes used the installed matching native CUI archive and Emscripten 6.0.13, plus the running Chrome session at `127.0.0.1:4400`. The compiler and component sources were unchanged.

Local probe source and output are under `md-editor/builds/capability-probes/`. These are ignored build artifacts. The findings below retain the relevant operations and observed results in this plan.

### Browser persistence

x2c's `make wasm-runtime` compiles the ordinary runtime C through Emscripten. `tools/wasm-build` and MDEditor's browser link do not mount persistent storage. `Path.read_text` and `Path.write_text` reach the Emscripten filesystem. There is no x2c persistent-browser-file API in this baseline.

Emscripten's installed `src/lib/libidbfs.js` supplies optional IndexedDB-backed files. A probe linked with `-lidbfs.js -sFORCE_FILESYSTEM=1`, exposed `FS` and `IDBFS`, and used Memory64, matching the application. The setup operations are `FS.mkdir(path)`, `FS.mount(IDBFS, {}, path)`, then `FS.syncfs(true, callback)` before loading files. `FS.syncfs(false, callback)` persists the memory contents. The adapter must wait for successful completion before reporting Saved.

Observed persistence and concurrency behavior in independent module instances sharing an origin and mount name follows.

1. Instances A and B populated the same empty mount.
2. A wrote `a.md` and flushed successfully.
3. A fresh module populated the mount and read the expected contents of `a.md`.
4. Stale instance B wrote `b.md` and flushed successfully.
5. Another fresh module found only `b.md`. B's flush deleted A's `a.md`.

The probe used independent filesystem instances within one page. It establishes a stale-instance reconciliation failure without requiring simultaneous transactions or separate tabs. Emscripten's `IDBFS.reconcile` explains the result. It creates entries whose timestamps differ and removes destination entries absent from the source snapshot. Its IndexedDB transaction protects that reconciliation operation, but does not merge independent in-memory filesystem snapshots.

A shared-directory IDBFS mount therefore fails the required independent-file behavior as currently configured. Different mount layouts or synchronization schemes need their own evaluation if proposed. This result applies to the tested setup.

Recommended browser adapter operations use `indexedDB.open`, `createObjectStore`, `db.transaction(store, "readonly")` for reads/listing, and `db.transaction(store, "readwrite")` for conditional saves. Within the latter transaction, `get(documentId)` checks the expected version and `put(record, documentId)` writes only that document. Report success on `transaction.oncomplete`. Handle `onabort` and `onerror` as failures. Each record should carry a revision token and Markdown content.

A small browser probe submitted two conditional transactions for the same initially absent key. One returned saved and the other conflict. Transactions for two different keys both returned saved. This probe used one database connection. Independent-tab and independent-connection tests, transaction abort/quota handling, and reload/browser-restart tests remain required for the adapter. Fresh module readback establishes IndexedDB readback only.

This adapter introduces explicit asynchronous JavaScript interop, using the existing `EM_JS` style as a starting point. Shared x2c commands initiate operations and consume completion results on later frames. It requires no compiler or document-model change. `localStorage.getItem` followed by `setItem` cannot provide the same conditional transaction. Browser style presets retain that existing race until addressed.

### Desktop saves and multiple processes

Concrete baseline APIs are `Path.read_text`, `Path.write_text`, `Path.move_to`, `File.write_all`, `File.flush`, and `File.fdopen`. `Path.write_text` opens with `w`, then writes and calls `fflush` through `File.flush`. It has no safe-replacement or conflict-check contract. `Path.move_to` tries `rename`, then copies and removes across filesystems after `EXDEV`. It must not be used as an unconditional atomic-save abstraction.

The application already has a relevant C helper in `style-storage.c`. `md_style_write` uses `open`, `flock(LOCK_EX)`, reads the previous snapshot under the lock, and calls a replacement helper using `mkstemp`, `fdopen`, `fwrite`, `fflush`, `fsync`, `fclose`, and `rename`. Those are macOS/POSIX operations available through a thin C adapter. They are not a dedicated x2c transaction API.

A two-process probe used stable per-destination sidecar locks, compared the expected contents under the lock, wrote a temporary file in the destination directory, flushed and synced it, then renamed it. For the same initially absent destination, one process saved and the other reported conflict. For two different destinations, both saved and the contents remained A and B. The probe exercised OS primitives through Python. It did not validate an implemented x2c document adapter.

Recommended desktop save sequence follows that existing style-storage pattern, scoped to one document. The later implementation decision below uses directory locks instead of sidecars. Locking only the destination inode is insufficient because rename replaces that inode. Compare the expected snapshot while holding the lock, and retain the lock through replacement. Use a same-directory temporary file and direct `rename` so a cross-filesystem copy fallback cannot weaken the operation.

The lock coordinates participating MDEditor processes. An external editor can write without acquiring it. Checking the destination detects changes already present at the check, but POSIX rename does not condition replacement on an unchanged destination version. State this limit in the save contract.

Before implementation, define canonical identity for path aliases and symbolic links, replacement permissions and metadata, and lock-file location when a directory is unwritable. Atomic replacement and power-loss durability are separate guarantees. The probe did not test injected failures, crashes, directory synchronization, permissions, extended attributes, or symlink replacement. Those cases remain adapter work.

### Native close and quit

Concrete C APIs are `cui_app_frame`, `cui_app_quit`, `cui_app_destroy`, `cui_app_native_window`, and `cui_app_set_title`. x2c exposes `App.frame` and `App.close`. The public `cui_app_desc` has no close-request callback, and the input-event interface has no close-veto event. `cui_app_quit` ends the loop. There is no public operation to reset the internal running flag.

In the pinned `src/platform/cui_app_cocoa.m`, `CUIPlat.windowShouldClose:` sets `app->running = false` and returns NO. `applicationShouldTerminate:` also sets that flag, posts a wake event, and returns `NSTerminateCancel`. The latter covers AppKit termination requests. Both return control to application cleanup through the frame loop.

A hidden-window Objective-C probe linked the installed CUI archive, obtained the native window with `cui_app_native_window`, and invoked the existing delegate methods directly. Window close returned NO. Termination returned `NSTerminateCancel`. In both cases, the native-window pointer remained non-null and the next `cui_app_frame` returned false. The probe used no desktop input and did not test clicking the close button, Command-Q, Finder events, or operating-system shutdown.

Correction to the earlier plan wording — the frame loop stops before application cleanup destroys the window. That retained window alone does not enable an ordinary CUI Save/Discard/Cancel dialog, because subsequent frames return false.

The capability investigation identified delegate interception and an upstream CUI API as possible paths. The revised proposal below first investigates a shared x2cui-owned delegate bridge using existing CUI access. Its reliability remains to be established. A CUI extension requires a demonstrated missing capability.

The current baseline supports an explicit application Close command that runs the shared dialog before calling `cui_app_quit`. Protection for title-bar close and AppKit Quit requires verified interception. Multi-window routing requires its own investigation of the existing ownership model. Verify the chosen integration before claiming complete unsaved-work protection.

Browser reload/tab close remains a separate lifecycle limit. `beforeunload` can request the browser's own confirmation when edits are pending. Custom asynchronous Save/Discard/Cancel UI and completion of storage during teardown cannot be assumed. The shared in-application Close/New/Open commands can use the normal dialogs. The unload behavior has not been probed here.

### Source anchors

- Pinned x2c `Makefile` target `wasm-runtime`, `tools/wasm-build`, `lib/path.x` methods `read_text`, `write_text`, and `move_to`, and `lib/file.x` methods `flush` and `fdopen` establish the runtime behavior.
- Pinned x2c `packages/x2cui/src/x2cui.x` and CUI `include/cui/cui_app.h` establish the public window interface.
- CUI `src/platform/cui_app_cocoa.m`, at pinned dependency revision `532c9c23fcbc5c8f916680f8ea9549227998eb68`, establishes native close and termination behavior.
- Installed Emscripten 6.0.13 `src/lib/libidbfs.js`, especially `syncfs` and `reconcile`, establishes persistent-filesystem reconciliation behavior.
- This checkout's `md-editor/build-public.py`, `md-editor/web/index.html`, and `md-editor/style-storage.c` establish current browser linking, initialization, and style persistence.

## Proposed shared APIs — for review before implementation

The declarations below specify proposed interfaces. They are not APIs supplied by the pinned baseline, and their spelling remains subject to review. Shared storage belongs in an optional `file_store` package distributed with x2c. Deferred close belongs in x2cui, with platform implementation inside that shared package. CUI changes require evidence that its existing interfaces cannot support the required behavior. MDEditor supplies document policy and shared dialogs.

### File storage interface

Use byte contents so the shared package can serve applications beyond Markdown. MDEditor validates UTF-8, rejects embedded NULs, and enforces its own size limits. A native store opens a filesystem directory. A browser store opens an IndexedDB namespace within the current origin.

The public proposal uses x2c classes for managed objects and symbols for semantic choices. The following is an interface sketch. Class fields remain private implementation details, represented by ellipses here.

```c
class FileStore struct { … } *;
class FileOp struct { … } *;
class FileVersion struct { … } *;

typedef struct FileStoreOptions {
  Symbol backend;    // <directory> or <browser>
  String location;   // native absolute directory, or browser namespace
} FileStoreOptions;

typedef struct FileResult FileResult;

FileOp FileStore.open(FileStoreOptions options);
FileOp FileStore.list(FileStore store);
FileOp FileStore.read(FileStore store, String name, size_t limit);
FileOp FileStore.create(FileStore store, String name,
                        const void *bytes, size_t length);
FileOp FileStore.replace(FileStore store, String name,
                         FileVersion expected,
                         const void *bytes, size_t length);
Symbol FileOp.poll(FileOp operation); // <pending> or <done>
const FileResult *FileOp.result(FileOp operation);
FileStore FileOp.take_store(FileOp operation);
FileVersion FileVersion.copy(FileVersion version);
FileVersion FileVersion.close(FileVersion version);
FileOp FileOp.close(FileOp operation);
FileStore FileStore.close(FileStore store);
```

`FileResult.status` is a Symbol with the supported values `<ok>`, `<not-found>`, `<conflict>`, `<invalid>`, `<denied>`, `<quota>`, `<io-fail>`, `<unavail>`, `<uncertain>`, `<large>`, `<alloc-fail>`, and `<busy>`. Successful writes report a Symbol durability value, `<unknown>` or `<synced>`. Unknown backend symbols are rejected before submitting an operation. The result's operation tag is also a Symbol.

Classes express object identity and provide the package's method/protocol surface. They do not establish automatic ownership, reference counting, or cleanup by themselves. Implement resource cleanup with the existing x2c class and cleanup conventions. Review the package's retention mechanism before introducing per-operation allocations or shared ownership machinery.

Options, results, and exit-request records remain value structs where they have no independent managed lifetime. Their fields can contain symbols or references to owned class objects with the explicit lifetimes below.

No proposed public enum has a demonstrated compact-storage requirement. Symbols express backend choice, operation state, status, durability, close kind, and response. Reconsider enums only for an actual representation requirement, including an existing foreign ABI. Translate at that boundary. Do not add numeric codes to the x2c interface merely because the platform implementation calls C.

`FileResult` is a tagged result matching the requested operation. It contains a status and diagnostic, plus the opened store, listing, read contents/version, or saved version as appropriate. A successful write also reports durability. Lists contain names only. A read returns bytes and their version from the same snapshot. Empty content is a successful zero-length read. `limit` bounds allocation and read size. Oversize reads fail without returning partial content as a successful document.

Version tokens are opaque, independently owned values, scoped to a store and name. The result accessor borrows data until operation disposal. An explicit `FileVersion.copy` operation lets an application retain a token after disposing a read result. An opened store is transferred out through an explicit `FileOp.take_store` accessor. Each accessor has the ownership stated here. Avoid implicit allocations during polling. FileStore and FileOp handles are confined to the owning application thread. Backend callbacks publish completion to that thread.

Names in the first interface are single UTF-8 filename components, excluding empty names, NUL, separators, `.` and `..`. Open another store to browse a different native directory. Native name comparison follows the filesystem. Browser comparison is case-sensitive. The shared file dialog must handle that difference when confirming a destination. Native files whose names cannot be represented by this interface require a later API decision.

Opening an existing native directory does not create it. Opening a browser namespace initializes its database schema. Browser data is scoped by origin, namespace, and name. Store creation/upgrade failure returns a result and leaves the editor document intact. Schema upgrades must tolerate another tab holding an older connection, with a visible blocked state or error rather than an unexplained indefinite wait.

### Completion and lifetime

All operations use the same pending/completed interface. A native operation may complete immediately. Browser IndexedDB operations complete asynchronously. Operations copy input names, bytes, and expected tokens before returning, so subsequent editing cannot change an in-flight save.

`poll` observes progress and never starts a second operation. `result` is valid only after completion. Completion occurs exactly once while the process/page remains alive. A pending browser operation captures its own inputs and backend resources before submission returns. Disposing an operation releases the application's interest but does not promise to cancel a write already submitted. Application code must retain pending saves until their outcome is known. Store disposal closes the store handle; pending browser operations retain independent captures and do not use the closed handle.

Use the existing `Ui.request_wakeup(seconds)` on each frame while an operation remains pending. The pinned x2cui already exposes this CUI timer. The probes below demonstrate native timed frames and browser IndexedDB completion observation without input. `file_store` remains independent of CUI. Native operations may complete synchronously, requiring no completion polling after submission. Browser callbacks update operation state, which the next scheduled frame observes. Stop requesting storage wakes when no operations remain pending. This approach requires no new wake API, worker threads, global executor, or continuous rendering. Choose the pending-operation interval before implementation. Native submission and lock-wait costs still require review before promising responsiveness.

### Save guarantees

- `create` succeeds only if the destination is absent at commit under the backend's concurrency contract.
- `replace` requires the version returned by a read or successful write. An absent or changed destination returns conflict. No unconditional overwrite operation is proposed. After explicit user approval to replace changed content, the application reads the new version and submits another conditional replacement. A further conflict requires another decision.
- Different names retain independent contents. Saving one name cannot delete or rewrite another document.
- A successful save makes one complete snapshot visible. Readers see the previous or replacement content. Successful replacement does not expose a partially written destination.
- Conflict and ordinary pre-commit failure preserve the previous destination. A failure whose commit outcome cannot be established returns `<uncertain>`. The application rereads before retrying and retains its unsaved snapshot.
- `<ok>` means the backend acknowledged the commit. It does not imply immunity to device failure or browser storage eviction. Durability is reported separately. Failure to sync a directory after a successful native rename must not be reported as an ordinary unchanged-destination failure.
- MDEditor records the exact bytes acknowledged as saved. Edits made after submission remain modified. A storage failure cannot clear the modified indication.

Native coordination uses an exclusive flock on an independently opened directory descriptor, held through comparison and same-directory replacement. Gary selected directory locks on 2026-11-30. All cooperating saves within one directory serialize, including saves to different names. Directory aliases share the underlying lock. No persistent sidecar files or hidden metadata directories are created. Content-based versioning is acceptable for the first native backend. Its contract detects a different current snapshot and permits an unchanged snapshot even if an external writer changed and restored the same bytes.

Native replacement targets regular files. For the first contract, reject a final-component symbolic link and a multiply linked destination with an explicit unsupported result. Resolve parent-directory aliases when opening the store. Check identity under the lock. Preserve existing file permissions and required metadata before replacement. Specify the macOS ACL/extended-attribute copy behavior before shipping the adapter. A metadata-copy failure before commit leaves the destination intact. New-file permissions follow the platform creation policy and umask. Parent-directory replacement races and path security require review if the API is later used with untrusted locations.

The native lock protects cooperating package users. External editors, raw `Path.write_text`, and shell commands can bypass it. A general conditional replacement guarantee against those writers is unavailable from the baseline POSIX operations. MDEditor can report already-observed external changes, but cannot claim that all external-write races are prevented.

The browser backend checks the expected record revision and writes the new bytes and fresh revision within one IndexedDB read/write transaction. A transaction abort leaves the prior record intact. Completion follows `transaction.oncomplete`. Storage denial and quota exhaustion map to specific statuses. Independent names remain independent records even when the database serializes their write transactions internally.

Browser storage requires no shared IDBFS directory flush. `<unknown>` is the portable browser result unless the selected browser API can establish a stronger guarantee. A request for persistent browser storage can be exposed separately in future. It is not a prerequisite invented for ordinary Save.

### File storage compatibility and costs

Existing `File`, `Path`, native file behavior, and Emscripten MEMFS defaults retain their contracts. Applications opt into `file_store`. The WebAssembly backend adds IndexedDB interop and asynchronous operation state. Native locking and replacement apply only to calls through this package. Package users agree to its naming, ownership, and cooperative concurrency contract.

MDEditor's file controls select a native directory or a browser namespace and then use the same store operations. Platform-specific storage implementation lives in the shared package. File selection and user-facing document decisions remain in the application. Browser access to arbitrary desktop files would require another backend and permission contract.

The API deliberately supplies persistence without a global persistent mount or implicit flush of all application files. Shared style presets may later use a separate namespace in this package. Migrating their existing storage format is a separate change.

### Deferred close and quit in x2cui

Provide an optional managed `AppExit` object in x2cui. It attaches exit handling to an existing `App`. Its native helper belongs inside the package. The application uses the same interface on desktop and in the browser.

```c
class AppExit struct { … } *;

typedef struct AppExitSupport {
  bool window_close;
  bool application_quit;
  bool unsaved_notification;
} AppExitSupport;

typedef struct AppExitRequest {
  uint64_t id;
  Symbol kind;       // <close> or <quit>
} AppExitRequest;

AppExitSupport App.exit_support(App app);
AppExit AppExit.new(App app);
bool AppExit.pending(AppExit exit, AppExitRequest *request);
bool AppExit.request(AppExit exit, Symbol kind);
bool AppExit.respond(AppExit exit, uint64_t id, Symbol response);
void AppExit.set_unsaved(AppExit exit, bool unsaved);
AppExit AppExit.close(AppExit exit);
void AppExit.free(AppExit exit);
void App.set_title(App app, String title);
```

Supported response symbols are `<accept>` and `<cancel>`. Invalid symbols raise a normal x2c bad-argument error before changing lifecycle state. A stale response token returns false. Request and response records have value semantics. Their quantity does not justify a compact enum representation.

`AppExit.new` attaches once, immediately after app creation and before the first event-pumping frame. Unsupported attachment reports an error instead of silently accepting closes. One AppExit owns the attachment for an App. Its lifetime ends before `App.close`. Closing AppExit removes its hooks and restores the prior platform handling. Disposing it with a pending decision cancels that decision. Repeated attachment must be rejected.

With the attachment active, an ordinary platform close records a token and wakes the event loop. `App.frame` continues returning true, and drawing/input continue. `pending` returns the same request until it is answered. Repeated equivalent requests coalesce. A request token is scoped to its AppExit object and cannot be reused after resolution.

The application displays Save/Discard/Cancel. It retains the request while saving. Failure keeps the window alive and the decision pending. Cancel responds with `<cancel>`. A successful save or approved discard responds with `<accept>`. If editing continued after submission, the application resolves those remaining edits before accepting. Acceptance stops the window's loop through the existing `cui_app_quit`. The owner later destroys the window through `App.close`.

Application commands use `AppExit.request` so they follow the same state transition. Existing `cui_app_quit` remains an immediate operation. Code that intentionally calls it bypasses the deferred decision contract. No change to its existing semantics is proposed.

### Native implementation and CUI boundary

The pinned CUI exposes `cui_app_native_window`. On macOS this supplies the NSWindow. The probe verifies that x2cui's native helper can attach a forwarding delegate that handles `windowShouldClose:` while preserving the original CUI delegate's other methods. A similar forwarding arrangement for NSApplication termination must preserve the original delegate and restore it safely. Retain the helper and prior delegates explicitly. Restore a delegate slot only if it still contains that helper, so disposal cannot overwrite another subsystem's replacement. Catching requests before CUI's existing delegate clears `running` could provide deferral using the current dependency.

The forwarding probe below verifies this integration path for a hidden single-window application. It exercises real AppKit close/termination entry points, continued frames, representative forwarding, and restoration. General foreign termination policies and coordinated multi-window quit remain unverified. The probe is an Objective-C prototype of attachment mechanics. The proposed x2c class, token state machine, and save workflow remain to be implemented.

On approval, the helper calls existing `cui_app_quit` for the affected App. Title updates use existing `cui_app_set_title`. Browser support lives in x2cui's browser helper. The implementation must preserve native callbacks and x2c error boundaries. Platform callbacks record state and return normally. Application errors are handled on the x2c side during ordinary frames.

The previous proposal declared new functions with the `cui_` prefix and `CUI_API`. `CUI_API` is CUI's existing public export/visibility macro. Those declarations would have required an upstream CUI extension. This revised proposal defines x2cui-owned classes and methods. It makes no new CUI declarations.

A CUI extension becomes a separate proposal only if the integration probe demonstrates a required capability cannot be implemented reliably through existing interfaces. Record the specific failure, affected platform, and smallest missing operation before recommending an upstream change. Different platforms can have different integration findings.

### Quit and multiple instances

Two MDEditor processes own independent windows, stores, and exit decisions. This is the first application's target. Quit applies within the current process. Storage coordination between those processes remains the file_store package's responsibility.

A quit request can supersede an outstanding window-close request. It receives a new token so a late response cannot accept the wrong decision. Preserve an already-running save while updating the pending decision.

If the host runs multiple App windows in one process, application quit needs one coordinated decision across the attached windows. All loops must remain usable while any document still requires a decision. Cancellation by one window cancels the pending quit. Saving during a subsequently cancelled quit remains a successful save.

The earlier proposal specified process-wide quit coordination in CUI, including behavior for unmanaged windows. That placement and breadth were premature. First establish the existing CUI multi-window behavior and the host's ownership model. Specify any shared x2cui coordinator only if needed by that model. The first implementation must advertise its supported scope and reject unsupported combinations. Multi-window support is not implied by two independent MDEditor processes.

### Platform lifecycle differences

Desktop window-manager close and application quit require interception before their platform callbacks stop CUI. Report support through `App.exit_support`. Verify ordinary close, quit menu/shortcut, Dock termination, cancellation, repeated requests, and disposal. Signals, forced termination, and system shutdown require separate guarantees and tests.

Browser in-application Close/Quit follows the request/response flow. Acceptance ends the application loop or displays a closed-document page. Script cannot promise to close an ordinary browser tab.

`AppExit.set_unsaved` maintains the document's modified indication for browser unload notification. The browser helper manages `beforeunload` for the page, preserving other registered listeners and removing its handler when no longer needed. That requests the browser's standard confirmation, subject to browser lifecycle and interaction restrictions. It cannot supply an asynchronous custom save dialog during unload. Support reporting distinguishes that notification from in-application deferral.

Platform differences remain inside x2cui support and file_store backends. MDEditor retains the shared document decision and dialog code.

### Compatibility and implementation decisions

Existing App users retain their lifecycle behavior unless they attach AppExit. Existing File/Path callers retain their filesystem behavior. Public CUI headers, records, events, and functions remain the baseline dependency in this proposal. Optional package support adds its own classes and platform implementation without changing CUI's namespace.

Applications using the new package and methods need matching installed x2c packages and native/WebAssembly archives. Keep the editor's installation-only build rule. If investigation later justifies a CUI extension, dependency revision and matching libraries become part of that separately reviewed change.

Before implementation, review the class lifetimes, symbol vocabulary, storage guarantees, pending-operation wake interval, and attachment ownership limits. Use the probe results below to settle these choices. Shared retention, allocation, synchronization, or multi-window coordination changes need evidence of their cost and affected callers. The probes remain investigation of the proposal.

Required verification includes separate browser tabs/connections, reload/restart, transaction abort/quota handling, native same-file and different-file processes, failure outcomes around commit, metadata preservation, native delegate forwarding and restoration, repeated requests, save failure, stale tokens, and browser unload behavior. Record the actual platform support and remaining gaps before claiming the proposed contracts are implemented.


## Close attachment and storage wakeup probes — 2026-11-30

### Tested configuration and scope

These probes used the same pinned x2c 0.16.2 installation, its native and WebAssembly CUI archives, Emscripten 6.0.13, macOS, and an isolated headless Chrome session. No library, compiler, installation, or component source was changed. Native windows remained hidden. Browser probe pages and storage were isolated from the running MDEditor document. Probe artifacts remain within `md-editor/builds/capability-probes/`.

### Native forwarding attachment

`close-forwarding/probe.m` obtains an NSWindow through public `cui_app_native_window(app)`. An ARC-owned NSObject implements `windowShouldClose:` and `applicationShouldTerminate:`. It retains the previous delegates and forwards unrelated selectors using `respondsToSelector:`, `methodSignatureForSelector:`, and `forwardInvocation:`. It records a pending decision and returns NO or NSTerminateCancel before the original CUI close callback can clear the running flag. The separate idle probe below adds an internal Cocoa wake event so the host observes that decision during an event-driven wait.

All four modes completed with zero failures. The modes were a single hidden app, an existing foreign application delegate, two hidden apps with default rendering, and two hidden apps with explicit software rendering.

- `[window performClose:nil]` reached the interceptor. Repeated requests coalesced in the prototype's pending state.
- `[NSApp terminate:nil]` reached the interceptor. Frames remained usable during pending close/quit and after cancellation.
- `windowDidMove:` forwarded to CUI. A foreign delegate's `applicationShouldTerminateAfterLastWindowClosed:` also forwarded.
- Detachment restored original delegate identities. A restored foreign delegate survived subsequent CUI app destruction.
- Approval through `cui_app_quit(app)` made the next frame return false. The helper always used the explicit app pointer.

These modes used continuous frames to test continuation. They do not establish idle wake timing. They also do not implement the proposed request IDs, close-to-quit upgrade, full Save/Discard/Cancel workflow, arbitrary foreign termination-policy chaining, or visible interaction. Ordinary AppKit entry points were invoked programmatically, without moving focus or generating desktop input.

The two-window modes established an ownership limit. CUI leaves the first window's delegate in `NSApp.delegate` when a second window is created. Quitting the first app stops only its loop. Destroying it clears the application delegate while the second window can still frame. Shared process-wide delegate ownership therefore needs a deliberate design if multiple windows in one process are supported. Two independent MDEditor processes do not share this delegate.

The result supports an optional x2cui-owned attachment for the first one-window-per-process application. It supplies no demonstrated reason to extend CUI for that case.

### Deferred close while the native loop is idle

A second native probe, `close-forwarding/idle.m`, disabled continuous rendering and used a hidden software-rendered window. After settling startup frames, a main-runloop timer at 150 ms invoked either `[window performClose:nil]` or `[NSApp terminate:nil]`. A one-second watchdog bounded the probe.

The forwarding callback recorded the pending decision and posted an `NSEventTypeApplicationDefined` event with `[NSApp postEvent:atStart:]`. CUI's existing Cocoa wait receives that event. No new CUI wake API or global timer was required.

| Native idle run | Callback time | Application observed pending request | Outcome |
| --- | --- | --- | --- |
| Quit with posted event | 151.213 ms | 151.524 ms | Frame remained running, watchdog unused. |
| Window close with posted event | 151.649 ms | 152.185 ms | Frame remained running, watchdog unused. |
| Quit without posted event | 151.072 ms | 1002.593 ms | Watchdog had to quit and wake the stalled wait. |

Cancellation then allowed subsequent frames to continue in both posted-event runs. Acceptance through the existing quit function stopped the loop. This establishes idle interception and wakeup for the tested timer-triggered AppKit paths. The comparison shows that simply recording a decision is insufficient when a callback occurs inside an idle wait.

Use the native posted event internally in the x2cui helper whenever it records an exit request that must become visible to the host. The UI timer for pending storage operations is a separate mechanism. The helper posts a platform event to interrupt a current wait. `Ui.request_wakeup` arranges the next deadline from an active frame.

No desktop input or focus changes were used. These probes do not establish Dock-menu actions, visible close-button interaction, logout/shutdown, unrelated termination policies, or long-running lifecycle stress behavior.

### Storage completion and idle frames

The pinned CUI already supplies `cui_request_wakeup(ui, seconds)`, `cui_next_wakeup(ui)`, and `cui_request_redraw(ui)`. The installed x2cui exports `Ui.request_wakeup`, `Ui.next_wakeup`, and `Ui.request_redraw`. The timer must be requested each frame while needed. It asks the existing event loop to return for a frame without requiring input. It is not a cross-thread interrupt for an already-blocked wait.

`wakeup/timed.c` used a hidden native window with continuous rendering disabled and a 30 ms wake request. After initial frames at 24.61 and 32.99 ms from start, subsequent frames occurred at 63.27, 94.31, 120.13, 151.19, 182.25, 213.32, 244.38, and 274.66 ms. No input was supplied. These are observations of the scheduled frame mechanism, without an asynchronous native file operation.

`wakeup/browser.c` used the installed WebAssembly CUI and JSPI frame loop. It began a real IndexedDB transaction after a 120 ms JavaScript timer. Transaction completion called an exported C function to publish completion state. One run requested a 20 ms wake on each pending frame. A comparison run omitted wake requests.

| Browser run | Commit time from submission | C application observation |
| --- | --- | --- |
| 20 ms pending wake | 129.2 ms | Completion observed at 132.7 ms, after seven frames. |
| No pending wake | 124.7 ms | Still unobserved at 25,018.6 ms. An input event in the isolated probe then produced observation at 25,025.1 ms. |

JSPI suspension allows the IndexedDB callback and exported completion function to run, but does not automatically resume CUI's idle application frame. The timed wake resolves that gap with an existing API. A callback completing successfully is therefore distinct from the application having observed completion.

These single runs establish progress with and without a scheduled wake. They do not establish performance bounds, background-tab timing, quota/abort behavior, long disk-operation responsiveness, or thread safety. Timer intervals can be delayed by scheduling and browser throttling. A 20 ms interval nominally requests up to 50 storage-check frames per second while pending. A 50 ms interval requests up to 20. Idle operation should add zero storage-check frames once all operations are complete.

### API decisions to settle

1. Keep `AppExit` in x2cui and use the existing Cocoa access for the demonstrated case. Its helper owns its attachment and retains prior delegates. Detach before App destruction, restoring only slots it still owns. Decide how loss of delegate ownership is surfaced. The recommendation is an explicit attachment error rather than silently claiming exit protection remains active.
2. Initially advertise native support for the demonstrated single-window, CUI-owned application-delegate configuration. Forwarding one optional foreign selector does not prove that overriding a foreign termination decision is safe. Decide whether such configurations are rejected initially or supported through an explicit host contract. Multiple windows in one process remain a separate ownership design.
3. Reuse `Ui.request_wakeup` while storage operations are pending. Add no new wake interface for the first storage backend. Use the measured 20 ms browser interval as the proposed initial foreground polling interval, requesting a nominal maximum of 50 storage-check frames per second while pending. Confirm that latency/cost choice before implementation and verify it during integration. This is a scheduling request, not a latency guarantee.
4. Preserve `FileOp.poll` as observation of operation state. The host schedules UI wakes and consumes completion on its application thread. Browser storage completion updates state through the interop helper. Define callback disposal and late-completion handling in the implementation. Neither probe validates the proposed managed class lifetimes.

These choices permit the next shared-library work to stay in x2c's packages. MDEditor continues to own document decisions. Implementation of storage and AppExit remains pending review of the API decisions above.


## AppExit implementation and isolated validation — 2026-11-30

AppExit is implemented in x2cui on branch `codex/x2cui-app-exit`, commit `a95ece6f7428410d065933c5c178c4c23f3a0718`. The implementation starts from current dev commit `bcf0f5db8320e118a4ef41ccf760dd028b393530`, whose compiler reports 0.16.3. It uses the same CUI dependency revision as the earlier probes. There are no CUI source, public-header, pin, or dependency-manifest changes.

The source checkout is `/Users/gary/.codex/worktrees/x2cui-app-exit/x2c`. Its isolated compiler/runtime installation and native/WebAssembly x2cui packages are in `debug/app-exit-install`. Independent consumer sources, binaries, build logs, and browser results are in `debug/app-exit-consumer`. The home installation continues to report 0.16.2. MDEditor source and host wiring have not been changed by this implementation.

### Implemented API decisions

- AppExit is an x2c class. AppExitRequest and AppExitSupport are value structs. Request kinds are `<close>` and `<quit>`, with `<accept>` and `<cancel>` responses. The compiler rejected the longer symbol spellings in the proposal, so the interface now uses these compact verbs.
- Repeated requests coalesce. Quit supersedes close with a new token. Stale responses return false. Invalid symbols raise `<bad-arg>` before changing state.
- AppExitSupport reports interception and unload-notification support for its App, including while a valid attachment is active. Unsupported construction raises `<init-fail>`. Duplicate attachment raises `<bad-state>`.
- The Cocoa helper is owned by x2cui. It retains the window and previous delegate, forwards other delegate methods, and posts an ordinary Cocoa application-defined event when recording a decision. Acceptance calls existing CUI quit with an explicit App pointer.
- Supported native hosts have one window per process and CUI-owned matching window/application delegates. Construction rejects ordinary foreign application-delegate configurations. Matching delegate slots are a host precondition and do not authenticate arbitrary replacement objects.
- A second `App.open` is rejected while AppExit is attached. Before and after frames, x2cui checks attachment ownership. Loss of ownership raises `<bad-state>`. Detachment restores only delegate slots still owned by the helper. Retained closed windows with cleared delegates do not prevent a later attachment.
- `AppExit.close` returns NULL and accepts NULL. The class `free` operation also detaches. Cleanup must precede `App.close` or raw CUI destruction. The App wrapper rejects destruction while its attachment is live. Declaration auto is appropriate when explicitly closing and clearing a mutable handle.
- The browser backend supports application requests and a standard beforeunload notification. `set_unsaved(false)` and disposal remove only the helper's own listener. Node and other native platforms are unsupported in this version. Native set_unsaved has no window-decoration effect.
- Existing Ui.request_wakeup remains available for storage completion. AppExit adds no storage package, worker, executor, or pending-storage polling policy.

### Verification

The native package tests passed, including existing component/input suites. The optional hidden-window AppExit fixture passed native request/token checks, invalid-input checks, real AppKit close/quit entry points, idle quit wakeup, cancellation, acceptance, delegate forwarding/restoration, ownership loss, and the original lifecycle without attachment. A raw class allocation can be freed while another attachment is live without disturbing it.

A fresh native consumer built and passed using the isolated compiler, installed package headers, and installed archives. Its dependency file references the installed package. It uses no source-package import path.

The WebAssembly gallery rendered all 31 pages. An independent browser consumer compiled and linked against the isolated installation passed close/quit token checks and active support reporting. Its unload notification could be enabled and removed while another listener remained registered. A real reload produced the browser's confirmation dialog. Dismissing it retained the running document context. Application close cancellation retained the loop, and quit acceptance ended the loop and removed the helper's unload listener. The browser fixture uses timed frames to accept exported test commands during JSPI suspension.

An isolated Node probe verified that the browser attachment helper reports unsupported and rejects attachment without accessing window listeners. This verifies the unsupported helper path, not a Node windowed application.

Limitations remain explicit. Hidden native tests do not establish visible Dock interactions, shutdown behavior, arbitrary foreign termination-policy chaining, or multiple-window coordination. Browser confirmation depends on browser policy and prior interaction. The implementation provides shared lifecycle support for the agreed one-window-per-process configuration. File storage and MDEditor integration are subsequent work.

AppExit was merged through [PR 764](https://github.com/gwf/x2c/pull/764), merge commit `42c7a5eac05706a82e6369157c9aec140071d2df`. The storage implementation starts from dev `97f6dee6f8a5c3786148d0f92ce3f05bcc9751cf`, which includes that merge. MDEditor wiring remains pending.


## file_store implementation and validation - 2026-11-30

The optional `packages/file_store` package implements the shared API above.
It has no CUI or x2cui dependency. MDEditor source is unchanged. The isolated
compiler/runtime installation is `debug/file-store-install` in the x2c
checkout; independent consumers are in `debug/file-store-consumer`.

### API and ownership decisions

- `FileStore`, `FileOp`, and `FileVersion` are classes with Cleanup support.
  Options and results remain value structs. No public enums were added.
- All `close` methods return NULL and accept NULL. A closed non-NULL handle
  must not be used again. Pending operation close abandons observation;
  completion releases its captured resources and can still commit.
- `FileOp.names` copies a listing into caller-Scope Strings. Result bytes,
  versions, and diagnostics are borrowed until operation close. The diagnostic
  is a `const char *`; `String.new` explicitly copies it into a caller Scope.
  `FileVersion.copy` owns its buffers independently. Completion allocates no
  Strings and raises no Errors across a platform callback.
- Status names use the short symbols implemented by x2c: `<io-fail>`,
  `<unavail>`, `<uncertain>`, and durability `<unknown>`. Read-limit failure
  is `<large>`, allocation failure `<alloc-fail>`, and a blocked database
  upgrade `<busy>`. These supplement `<ok>`, `<not-found>`, `<conflict>`,
  `<invalid>`, `<denied>`, and `<quota>`.
- Directory locking is the selected synchronization scope. Native submission
  is synchronous and can block on directory locks. No worker, executor,
  shared handle reference count, or new wake API was introduced.
- macOS replacement copies metadata with `fcopyfile(COPYFILE_METADATA)`
  before content writes and preserves mode, ownership, ACLs, and extended
  attributes. Immutable/append-only files are rejected. Linux rejects
  replacement with extended attributes and preserves mode/ownership otherwise.
- Native versions compare content digest and length under the directory lock.
  Browser versions use fresh random 128-bit tokens, avoiding revision reuse
  after deletion or database recreation. Browser compare/write is one
  IndexedDB transaction; success follows transaction completion.
- Native save syncs staged contents, publishes atomically, then syncs the
  directory. A post-commit directory sync failure is successful with unknown
  durability and a diagnostic. Browser durability remains unknown.

### Evidence and remaining limits

Native public API checks passed eight cases and 63 assertions. The portable
browser API checks passed six cases and 45 assertions. They cover binary and
empty files, limits, conflicts, input snapshots, Scope lifetimes, explicit
ownership transfer, pending store closure, and abandoned pending operations.
Native checks additionally cover permissions, symbolic links, hard links, unsupported listing names, and a two-process conditional-save race.
The executable note example creates, saves, reads, and rejects a stale save.

Backend probes cover two-tab CAS races, different files, reload persistence,
malformed records, blocked upgrades, storage denial, injected abort/quota
failures, and stale tokens after record/database recreation. Native probes
cover directory-lock races, metadata, readonly/compressed files, and immutable
flags. These probes do not establish Linux runtime behavior, actual browser
quota exhaustion, restart persistence, or device-failure durability.

The package README records concrete build/import commands, status and lifetime
contracts, and platform limits. Existing File/Path and MEMFS behavior remain
unchanged. Package integration and MDEditor wiring are separate delivery steps.
The 20 ms MDEditor pending-storage wake interval remains an application choice
for integration; file_store does not impose a polling policy.

Independent consumers built against the isolated installed compiler, package
headers, and native/WebAssembly archives passed the same public suites.
Dependency files reference the installed package paths. The home installation
was not modified. These checks validate the new package independently of
MDEditor and of the existing AppExit isolated installation.

Storage delivery: [PR 765](https://github.com/gwf/x2c/pull/765), head
`5ae9c74eb1577f9be5e820558b1467449f4b04e4`, targets dev. The shared integrator
owns the combined publication gate. This is a package submission, not a
release or a home-installation update. MDEditor app extraction and wiring
remain the next destination after shared capability integration.


## Application/embed separation - 2026-12-01

Storage PR 765 merged as `784c129f8b25b37d85593156d421fdbab727a7eb`.
AppExit and file_store are now available from integrated x2c source. The
application checkout still builds with the home 0.16.2 installation; this
separation does not replace the home toolchain or install development packages.

- Renamed `md-editor/demo.x` to `md-editor/app.x`. Application file commands,
  styles, file dialog, and event routing now have an application owner.
- MDEditor starts with an empty document. The sample remains a screenshot and
  native-window fixture. The application has one full-window layout; the
  embedded/notebook presentation branches and CLI modes were removed.
- `md-edit-host` remains a separate public-component consumer. Its title field
  demonstrates neighboring host controls. Optional component bars and framed
  or full-bleed presentation are selectable in native and browser builds.
- The embed host demonstrates Command-S ownership by acknowledging the host
  command. It has no file identity, file dialog, or storage implementation.
- Added browser build/check/serve targets for the embed host. Both browser
  hosts reuse the existing clipboard and canvas-resize helpers; file commands
  and document state are not shared through those helpers.
- Existing model, component, dispatch, focus, and transition checks now include
  the application source. Native hidden-window checks retain save success and
  failure coverage. The fixture restores an empty original path by using
  TextField.take, rather than passing the null empty String to TextField.set.

This step preserves the existing application's legacy Save implementation.
It does not yet provide conditional document saves, New/Open/Save As,
last-saved-snapshot comparison, document titles, or deferred close handling.
Those are the next application integration step, using the merged shared
packages and their matching verified compiler/runtime installation.

The existing 20 ms foreground storage polling proposal is confined to pending
operations. No polling policy or new platform API was added during separation.

### Separation verification

- `make -C md-editor check` passed model (4324), source model (31), component
  (75), and source-view (34) checks, style configuration, dispatch, focus,
  dialog transitions, and screenshot rendering.
- `make -C md-editor web-check web check-windows` passed the WebAssembly suites
  under Node and the hidden native-window checks after extraction.
- `make -C md-edit-host check web-check web` passed and built both hosts.
  Explicit native and Node runs with `--check --controls` and
  `--check --full-bleed --controls` passed as well.
- Isolated headless Chrome checks loaded MDEditor and the embed host at separate
  local ports. Screenshots verified an empty application, framed/full-bleed
  embeds, and neighboring host controls. Actual Command-S opened the
  application's Save dialog and produced only the host acknowledgement in
  the embed demo. The embed's browser Save default was prevented.
- Builds used `$HOME/.local/x2c/bin/x2c`, version 0.16.2, and matching installed
  native/WebAssembly x2cui packages. No x2c checkout supplied build dependencies.

Separation sources are on local branch `codex/md-editor-app-separation` in the
x2c-ux checkout. This is not a release or completion of the document-flow work.


## Document integration - 2026-12-01

### Responsibilities and implemented behavior

`md-editor/document.x` defines the application-owned `MdFile` class. It owns the
buffer, saved snapshot, document identity/version, pending FileOp, and pending
New/Open/Close/Quit decision. `app.x` defines the `MdApp` class, its shared CUI
command bar/dialogs, component lifecycle, and AppExit observation. There are no
new public enums or CUI namespace declarations.

Both targets use FileStore open/list/read/create/replace and FileVersion.copy.
The app has no document write implementation in C and no Path.write_text save
path. The only document platform bridge is browser URL identity mirroring;
backend selection and browser/native labels use small platform functions.
Titles use the existing App.set_title. File dialogs stay in shared x2c code.
Existing style-preference storage is preserved separately.

- New/Open/Close/Quit share Save/Discard/Cancel decisions. Save failure,
  conflict, or destination cancellation stops a pending destructive command.
- Save As probes the destination. Existing content requires confirmation of
  the version just read. A later change still conflicts. There is no
  unconditional overwrite fallback. Conflict offers Save As or Keep editing.
- The acknowledged submitted buffer becomes the saved snapshot by ownership
  transfer. Edits made during an asynchronous save remain modified. Returning
  to the saved bytes, including through Undo, clears Modified.
- A clean untitled document does not display Saved. Named documents show the
  saved-state indication only when their buffer equals the acknowledged or
  loaded snapshot. View switching does not itself mark the document modified.
- Open validates size, NUL-free UTF-8, and component representability before
  adopting identity/content and recreating MdEditor with fresh history.
  Replacement owners are allocated before releasing the old identity.
- Pending listing/reading may be abandoned through Cancel; its callback has
  no application-state reference. Submitted writes wait for completion.
  Other file commands are disabled while I/O is pending; editor input can
  continue during a named save. Close waits for that save's result.
- Foreground pending operations request Ui.request_wakeup(0.02), and poll does
  not submit another operation. No wake is requested when no FileOp is pending.
  This is a scheduling request, not a background-tab latency guarantee.
- Native launch accepts a path, including an explicit --file argument. Browser
  launch uses a file query and passes --file, so names beginning with '-' do
  not become command options. Open/Save As update the URL after adoption;
  New removes the file query. Reload/bookmarks reopen the selected document.
- Explicit startup reads do not enumerate the directory first. A valid native
  file can open even if an unrelated filename cannot be listed by FileStore.

MdEditor is recreated in the application's owning allocation scope. The frame
loop does not introduce a temporary Scope that could invalidate retained
editor storage. Completion processing, filename snapshots for rendering, and
title formatting use bounded temporary scopes. Stored snapshots/identities
are independently owned bytes, rather than frame-Scope Strings.

### Dependency corrections found through integration

FileStore and x2cui compiled independently but their combined import exposed a
missing native dependency for x2cui's compile-time helper. PR 766 separates
FileStore's C support archive and declares it through the existing package
response/bundle machinery. It merged as
`3a4c25919cb710aa71582a3ccbb1fccf3d0dba97`. Native and WebAssembly support
archives are installed separately; compile-time helpers use native support.
No compiler or public storage API change was needed.

Visible native launch then exposed a gap hidden tests did not cover. AppKit
created a hidden TUINSWindow that delegates to itself. The main window and
application still delegated to AppExit, but its single-window check counted
the auxiliary window and raised ownership loss. PR 767 excludes self-delegated
auxiliary windows. A regression verifies that additional hidden and borderless
CUI windows are still rejected. Exact delegate identity, forwarding,
restoration, and one-CUI-window behavior remain intact. There are no CUI source,
header, dependency-pin, worker, or public API changes.

PR 767 merged as `cc7baad530dba97dea988348699ce132635dba07`. The installed package
sources match that merged revision. No application build depends on an
unmerged package change.

The native correction first passed an isolated installed visible AppExit
consumer, which opened, framed, accepted Close, and exited. It was then
installed for native MDEditor validation. Both normal native processes stayed
running, and CoreGraphics exposed their respective document titles. This
supersedes a hidden-window-only completion claim.

### Installation and verification

The home installation now reports x2c 0.16.3. Compiler/runtime source is merged
`026a2b1d82609c48940d60484d55c7d265800ce7`; subsequent package repairs change no
compiler/runtime source. Matching native and WebAssembly x2cui/FileStore
archives are installed in the home prefix. The previous home 0.16.2 installation
is retained in `md-editor/builds/toolchain-0.16.2-before-document-integration`.
Archive digests and source revisions are in `builds/document-toolchain.json`.

- Installed native document suite: 65 checks passed. Browser Memory64/JSPI
  document suite: 65 checks passed. These include pending chooser cancellation,
  exact snapshot acknowledgement, stale writes, Save As confirmation races,
  save failure before Quit, invalid UTF-8/NUL/oversize reads, startup identity,
  and startup reading independent of unsupported directory entries.
- Existing model (4324), source-model (31), component-event (75), source-view
  (34), style, dispatch, focus, and transition checks passed natively and under
  WebAssembly/Node. Dispatch adds checks for unnamed saved-state display,
  Undo returning to saved content, and a new document's fresh history.
- Hidden Cocoa integration passed actual close cancellation, conflicting save
  refusal, Save completion before actual Quit, and native document-title checks.
- Separate embed-host native and WebAssembly checks passed with the upgraded
  installation. The embed still owns no storage or document commands.
- Headless Chrome 158 verified full UI save/reopen, formatted/source edits,
  clean/modified titles, Undo to saved, file-picker Open, replacement
  confirmation/Cancel, reload and a fresh tab, and two-tab conflict recovery
  into a different named document. Independent stored contents were read back.
- A real beforeunload confirmation was dismissed and retained unsaved edits.
  An injected QuotaExceededError during Save-before-Close retained the old
  stored bytes and live dirty document. A successful retry committed the edits
  before the browser editor closed. Actual quota exhaustion was not attempted.
- Browser Save As updates the URL, including a leading-dash filename submitted
  with Enter. Reload reopened that exact identity. App Close ends the loop and
  displays a closed message instead of leaving a seemingly live canvas.
- Two native processes opened different validation files. Their PIDs and actual
  window titles are recorded in builds/document-native-processes.json and
  builds/document-native-titles.log. The visible windows remain available for
  iteration. The existing development server remains at port 4400.

### Remaining boundaries

Browser CUI filename fields currently use Ctrl-A rather than Command-A. The
filename clear button provides a pointer alternative. MdEditor and application
file commands support Command; aligning generic browser CUI field modifiers is
separate shared UI work, not an application interception shim.

Native directory lock waits are synchronous. Uncooperating native writes,
browser eviction, system/device failure, and browser shutdown have only the
shared package guarantees already recorded above. Linux application lifecycle,
Safari/Firefox, actual quota exhaustion, and OS shutdown were not validated.
Finder document routing and a macOS .app wrapper remain separate product work.
Style-preset browser concurrency remains unchanged.

## Editor baseline correction - 2026-12-01

The first document integration used stale local main at `01de08c` and omitted
three upstream MDEditor commits already merged into remote main: `f24ee7f`
(WebAssembly review fixes), `5ad89db` (Find in the command bar), and `c8963f9`
(document-only theme selection). The corrected component source matches remote
main at `8e54a78` exactly. The browser startup helper additionally honors the
application's onExit setting, so normal Close retains its closed-page message.

The app retains shared FileStore persistence and AppExit. Those contracts
supersede the earlier download-only Save and presentation-mode entry points.
Unreadable-style recovery and browser theme selection moved into the current
application host. The independent embed host now uses the package-owned browser
input/canvas glue and startup helper. No document storage moved into the embed.

Native and Node checks passed 4,386 model checks, 34 source-model checks,
82 component-event checks, and 38 source-view checks per target. Dispatch,
focus, transition, style, 65 native document checks, and actual Cocoa
close/quit/safe-save checks also passed. Dispatch verifies that the Find field
follows the left Find tool on the same row, and that the tool toggles Find.
Logs are in `builds/current-baseline-check.log`.

The real browser UI also showed left-positioned Find and its query/match
controls in the top bar. A named document saved, reopened after reload, and
closed normally through AppExit. The browser document fixture passed all
65 checks. Captures are `builds/current-browser-find-topbar.png` and
`builds/current-browser-reopened.png`. The embed host passed native and Node
checks and rebuilt its browser loader with the package-owned glue.

A normal updated native editor is open as PID 90375. Its actual window title
is `Untitled - MDEditor`, and its startup log is empty. The existing user browser
tab was not reloaded automatically because it can contain unsaved edits.

## Configurable component menus - 2026-12-01

The File menu moves into the component's command bar, before Undo/Redo/Find.
The user selected Clear-only as the default for embeds. Parent-supplied menu
items return action Symbols, so MDEditor retains its FileStore and AppExit
commands. Clear is an undoable source edit and introduces no file identity.
Empty menu configuration hides the tool. Menu records are values; there is no
new heap owner or enum. Existing hosts need no new configuration.

The user selected existing Markdown style presets for Markdown Theme. Settings
places an optional UI Theme Light/Dark control above that list. UI choices
return Symbols to the parent, which changes the application theme. Markdown
styles continue to affect the document pane and use existing preset requests.
The standalone host enables UI Theme and handles requests. The embed demo does
the same explicitly, while its File menu remains Clear-only with no Close.

Search moves after Redo. Open search hides formatting at every width; narrow
components use the second row for search controls. The standalone application's
duplicate file-action bar is removed. Storage, close handling, and CUI remain
unchanged.

Verification: native and Node dispatch each passed 217 checks, including
File/Undo/Redo/Find order, parent New requests using unsaved-work decisions,
one-shot UI-theme requests, and unchanged Markdown style/content after a UI
theme change. Existing model/source/component/style/focus/transition suites
passed, as did native close/quit/safe saves. Native and real-browser document
suites each passed 65 checks. The embed host passed native and Node checks for
its Clear-only menu, absence of Close, and undoing Clear.

Real browser checks showed both settings sections in one menu, a dark UI with
an explicitly light Markdown style, formatting hidden during Find at 1280 and
600 pixels, Save through File, and reopen after reload. The rendered embed
menu showed Clear only. Logs are `builds/menu-validation.log` and
`../md-edit-host/builds/menu-validation.log`; captures include
`builds/menu-settings.png`, `builds/menu-dark-ui-light-markdown.png`,
`builds/menu-search.png`, and `builds/menu-embed-clear-only.png`.

## Open picker and tooltip review - 2026-12-02

Native Open/Save As now use the installed `Ui.file_picker`: Places, folder
navigation, path breadcrumbs, filters, sorting, and keyboard/double-click
selection. CUI owns directory browsing. After selection, `MdFile.select_location`
opens FileStore and performs the existing read or conditional-save operation.
The controller no longer lists native directories before displaying the picker.
`select_on_open` describes both startup and picker selection; explicit paths
still open independently of unrelated unsupported directory entries.

Browser storage remains a flat, origin-local library. Its saved names use
standard `Ui.list_item` rows. The user selected New document and Cancel for
an empty library; `Ui.empty_state` now explains that no documents have been
saved here. This adds no import, download, fake filesystem, or new storage shim.
New document goes through the existing unsaved-work decision. Selection/read
failures use the shared file-error dialog and preserve the current buffer.

Tooltip investigation confirmed that the editor uses CUI buttons and their
standard tooltips, including when an icon is painted separately. The pinned
CUI tooltip code uses 0.55 seconds for a cold hover, zero delay while warm
(within 0.4 seconds of a shown hint), and animation between neighboring anchors.
It deliberately uses a light background in dark mode and a dark background in
light mode. A standalone probe with plain x2cui buttons and no MdEditor source
reproduced those colors, immediate neighbor changes, and tooltip overlap of a
second button row. Leaving the strip removed the hint. Artifacts are in
`builds/tooltip-probe/`, including `dark-neighbor.png`, `light-shown.png`, and
`dark-left.png`.

The shared tooltip policy remains unchanged. Suggested shared CUI work is to
require a settled hover on each new target, remove the traveling animation,
and dismiss hints when menus open or a button is pressed. Color policy should
be decided separately from timing. This review adds no editor-specific tooltip
replacement or CUI patch.

Validation used the selected Xcode installation's macOS 26.2 SDK explicitly.
The default Command Line Tools macOS 27.2 SDK failed even an inert C program
linked to Cocoa: its `arm64e.x1` target is unknown to the configured linker.
No developer selection, SDK installation, or global environment was changed.
A fresh scoped helper cache avoided reusing the earlier failed helper result:

```sh
x2c_ux_sdk=$(xcrun --sdk macosx --show-sdk-path)
SDKROOT="$x2c_ux_sdk" make -C md-editor \
  X2C_CACHE_DIR="$PWD/md-editor/builds/selected-sdk-cache" check check-windows web-check
```

The native and Node model/component/input suites passed after the picker
integration. Save-command tests accept the file-error dialog in Node, where
IndexedDB is unavailable, and verify that background shortcuts open no file
dialog. The native UI check renders `builds/native-cui-picker.png`, verifies
Cancel focus, and retains safe-save/close/quit checks. Browser empty-state
captures are `builds/picker-browser-empty.png`, `picker-new-document.png`, and
`picker-cancelled.png`. Focused logs use the `builds/picker-` prefix.

The real browser document fixture passed all 65 checks. New document and
Cancel both returned from the empty-library dialog. A document saved through
the browser UI appeared as a selected CUI list row and reopened through Open.
The updated normal native editor is running with `builds/picker-review.md`,
titled `picker-review.md - MDEditor`. The previously launched window was preserved.

## Footer, menu, and native presentation - 2026-12-02

The standalone application now uses one component footer. The previous extra
application message row is removed. Filename and caret line/column occupy the
left third, status the fixed center third, and logical line/word/Unicode code
point totals the right third. Totals describe the active formatted/source view.
Names and messages truncate within their region; status changes cannot resize
the neighboring regions. Narrow layouts use abbreviated total labels.
The parent supplies borrowed `file_name` and `status_text` option strings.

The File menu uses CUI's document icon and standard flyout corner marker.
The application and embed demo disable standard tooltip bubbles through
`Ui.set_tooltips_enabled(false)`. The component reads `Ui.hover_hint()` for
its center footer and restores the parent status after pointer departure.
The component does not change the enclosing UI's tooltip policy itself.

The user chose hidden native title text with existing macOS controls and
window dragging retained. `App.set_title_visible(false)` changes only Cocoa
presentation. File identity remains in actual native window metadata and in
the browser tab title. Standard title-bar height remains unchanged. Unsupported
platforms return false without a presentation change.

Shared APIs and the authoritative CUI profile patch are submitted in x2c
PR 768, head `63844ecfe79eae838c722b77d32d0176b853cee4`, based on
`cc7baad530dba97dea988348699ce132635dba07`. Existing tooltip defaults are unchanged.
Native title probes verified metadata, style, title-bar height, and delegates.
Public native/WASM hover probes verified suppression, active/passive help,
idempotence, late-widget redraw, eventual idle, presses, departure, and re-enable.
The native shared package suite passed 46 tests and 208 assertions. Fresh
Chromium AppExit checks passed startup, close cancellation, and quit acceptance.

MDEditor first built against `builds/presentation-install`, an isolated copy of
home x2c 0.16.3 with the new native/WASM packages. Native model/component/input,
65 document checks, and native save/close/quit checks passed. Final native/Node
checks passed in `builds/presentation-final-validation.log`; native window checks
are in `builds/presentation-native-validation.log`. The real browser displayed
hover help in the footer without a bubble after the normal delay. Captures use
`builds/presentation-*.png`. After isolated validation, the matching packages
were installed at home; the prior package is in `builds/x2cui-before-presentation`.
The selected Xcode SDK remains a per-command setting. No compiler or CUI
window/close interface changed.

The final real-browser document fixture passed 65 checks. The embed demo
passed native and Node checks against the home installation. Wide and
600-pixel browser captures verified the single footer and wrapped toolbar.
