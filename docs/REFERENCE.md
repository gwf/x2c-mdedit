# MDEdit reference

`MdEditor` is a reusable x2cui component: a multi-line field that edits
Markdown in formatted or editable source view. One frame encloses the document
and its optional toolbar and status bar. The component owns source view, the
Link popover, and the keyboard-accessible Find bar. The host owns files,
saving, and the saved-state indication.

```sh
make run
```

The executable is `builds/mdedit`. Without a file argument, it
keeps its notes in `~/Documents/MDEdit` and creates that folder if it is
missing.

Both builds add example notes from `examples/` when the document library is
empty. The native library is `~/Documents/MDEdit`; a launch with a file
argument does not use or seed it. The app then opens `Welcome.md` and shows the
sidebar, unless the URL names a file. The examples are a welcome note, a full user guide
(`MDEdit Guide.md`), and a scratch note at the top level, and folders
`Reference`, `Work`, `Personal`, and an empty `Archive`. The folders hold a
sampler of every supported Markdown construct, a 154 KB long document for
scrolling and Find, and short everyday notes, two levels deep in places.
`build-public.py` embeds them in `builds/generated/examples-text.h`.

The browser has no real folders. Each browser folder is its own storage
namespace, named by its parent's namespace, `/`, and the folder name. A hidden
`.folders` file in each namespace lists its child folders, one per line. A library
that already has notes is not changed.
`app.x` owns its commands, styles, file dialog, and full-window layout.
The sample is used only by screenshot and native-window fixtures.
The independent [embed demo](../embed/README.md) shows the component
inside another host, on native and WebAssembly builds.

MDEdit uses the shared `file_store` package for documents and x2cui's
`AppExit` for deferred close/quit. The application commands and dialogs are
shared between native and browser builds. 

## Editing notes

File actions live in the sidebar, not in a File menu. The editor command bar
starts with a Show sidebar button while the sidebar is hidden. Command-N starts
a new note in the sidebar. Command-O, Command-S, Command-Shift-S, and Command-W
still open, save, save as, and close. The browser also accepts Ctrl for these
shortcuts. The document name and
modified indicator remain in the window/tab title metadata. Native windows hide
the drawn title text while retaining macOS controls and the dragging area.
The footer shows filename and caret position on the left, status or hover help
in the center, and line/word/character totals on the right. Standard tooltip
bubbles are disabled for the application.

- New note and Open checkpoint the current session before switching. Close Note
  offers Save, Discard, or Cancel for a dirty note. Cancelling or failing Save
  leaves that note open.
- Save asks for a destination for an untitled document. Save As selects a
  directory and filename on desktop, or a named browser document. Enter in
  the filename field submits the choice. Existing files require confirmation.
- Native Open/Save As use x2cui's built-in file picker, including Places,
  folders, path navigation, filtering, sorting, and keyboard/double-click
  selection. FileStore handles the selected file's read or conditional save.
- Browser documents live in IndexedDB for the current browser profile and
  origin. The dialog describes that location. An empty library offers
  New document and Cancel, rather than an empty file-name prompt. This is not desktop file access,
  MEMFS saving, or a download. Keep the development host and port stable.
- A changed destination stops ordinary Save. The conflict dialog retains the
  current buffer and offers Save As. Choosing the same destination through
  Save As reads its current version and asks for explicit replacement; a
  further change still conflicts.
- An acknowledged save records the submitted snapshot. Later edits stay
  modified. Undoing back to the saved bytes clears the modified indication.
  A clean untitled document does not claim that it has been saved to storage.
- Open rejects embedded NULs, invalid UTF-8, oversize files, and documents
  outside the component's limits before replacing the current buffer/history.
- While I/O is pending, file commands are disabled. Closing waits for a save's
  outcome. Read-only chooser work can be cancelled; a submitted write is not
  cancelled. The editor can continue accepting edits during a named save.

Native launch accepts a file path. Each invocation creates one process/window:

```sh
./builds/mdedit /absolute/path/notes.md
# Use --file for names that begin with a dash.
./builds/mdedit --file -notes.md
```

The browser URL uses `?file=notes.md`. After MDEdit checkpoints an open note,
the URL also identifies its editing session. Reload resumes that session.
A fresh tab can open a different document.

Native saves serialize cooperating package users through directory locks.
They detect stale content before atomic replacement. Arbitrary external
writers can bypass those locks. Browser compare/write uses one IndexedDB
transaction per save. Successful browser saving does not prevent browser
storage eviction or user clearing. File permissions and metadata follow the
shared package's macOS contract; symbolic links and multiple hard links are
unsupported destinations.

Close Note prompts to save or discard changes to that session. On macOS,
closing the window or quitting waits for the active checkpoint. Linux window
close and browser reload recover through the last acknowledged checkpoint.
The browser can request its standard unsaved-work confirmation while a
checkpoint is pending.

Current browser CUI filename fields use Ctrl-A to select all. The filename
clear button is another option. The component itself accepts Command-A.
Aligning generic CUI browser field modifiers is a separate shared UI issue.

Style presets retain their existing persistence adapter. Their browser
concurrency limitation remains separate from document safe saves.

## Review and spelling

[Review](../examples/MDEdit%20Guide.md#review) checks visible prose in both editor views. English spelling uses the standard US and British ESDB lists and CSpell software terms. The app also detects adjacent identical words separated by a space. It marks up to 512 findings after a pause in typing. Click a marked word or press F7 to open the review menu beside the word.

The spelling check skips contractions, non-ASCII words, and many identifiers. The editor searches for one letter change, insertion, deletion, or adjacent transposition. For words of five or more letters, it tries up to two edits. It ranks up to three matches using the kind of edit, QWERTY key proximity, and written word frequency. A spelling mark can have no close match. If the editor cannot preserve formatting, edit the passage manually.

The app saves the switches and up to 1,024 personal words in `spelling.json` in the app preferences. The browser uses IndexedDB for the current origin. Failed saves can be retried from Review. When storage is unavailable, switch changes apply to the current run. No review data goes in the Markdown. Use **Settings → Writing checks** to filter or remove learned words. Capitalization, repeated punctuation, and extra spaces are off by default.

### Local rewrites (desktop only)

In formatted view, **Rewrite** appears for a selection of up to 256 UTF-8 bytes within one continuous run of prose. Choosing a style sends that selection to `gemma3:4b` at `http://127.0.0.1:11434/api/chat`. MDEdit uses the running Ollama installation. It never downloads a model or contacts a remote fallback. The WebAssembly editor has no rewrite controls or connection to Ollama.

**Settings → Auto-review this note with Ollama** starts off for each note. Enabling it or editing the note schedules one check after 1.2 seconds of inactivity. The request includes only the visible paragraph at the caret (12 to 4,096 bytes). MDEdit skips code, raw blocks and paragraphs containing inline code. Hidden link destinations and other notes are excluded. Switching notes cancels the request and turns the setting off.

The menu shows up to two alternatives. **Try again** requests a new response for the same passage. **Dismiss** discards the suggestion. Only applying a suggestion changes the document. Editing the document invalidates pending suggestions. Requests time out after 45 seconds.

## Using the component

The caller owns a NUL-terminated Markdown buffer and its capacity, as with
`ui.code_editor`. Each frame, the editor writes the user's edits to the buffer.
If the host changes the buffer, the editor reloads it on the next frame.

```c
import "md_edit" with MdEditor, MdEditorOptions, MdEditorResult, MdInput;

MdEditor editor = MdEditor.new();
MdInput input = MdInput.new(ui);
TextField notes = TextField.new(64 * 1024);

// In the draw callback that MdInput.draw calls:
MdEditorResult r = editor.draw(ui, "notes", notes.buffer, notes.capacity,
  (MdEditorOptions){.label = "Notes", .height = 240, .placeholder = "Write…"});
if (r.changed) save_later(notes.buffer);

// In the route callback:
return editor.event(ui, event);
```

Options follow `ui.textarea`: `label`, `hint`, `error`, `placeholder`,
`width`, `height` (component height, default 320; negative fills the space),
`presentation` (`MD_FRAMED` by default, or `MD_FULL_BLEED` without outer border
and corner rounding), `read_only`, and
`disabled`. `toolbar` and `status_bar` are independent booleans, both false by
default. The demo enables both. They overlay a document viewport that spans
the full component height. `saved` is supplied by the host; the status bar shows "Saved" only when true
and no edit occurred in the current draw, unless `host_status` supplies the
parent's explicit status. The host must clear `saved` after edits.

The result reports `changed`, `refused`, `focused`, `cursor`, `anchor`, the
typing `marks`, the `block` kind at the caret, the `link` at the caret, and
`can_undo` / `can_redo`. A host can build alternative controls from these.

To offer named styles, pass a host-owned `MdPresetCatalog` in `options.presets`.
Keep the catalog valid through the draw. ID zero selects Default. Read
`result.preset` after each draw. A nonzero request kind asks the host to select,
create, update, rename, or delete a style. Save with ID zero creates a style.
Supply `default_appearance` to let the editor send `MD_PRESET_SAVE_DEFAULT`
requests. Each style's **Theme** is App, Light, or Dark. It colors the document
pane only. App follows the host's CUI theme, which also colors the command bar,
status bar, and panels. The demo's window follows the system setting; its web
page passes the browser's setting at load.
Publish the updated catalog after the host saves it, then call
`editor.finish_preset_request(NULL)`. On failure, pass an error message to that
method so the editor can keep the draft open. Style requests are independent of
the Markdown `changed` flag.

Commands act on the document immediately and focus the editor:

- `editor.format(MD_BOLD)`, also `MD_ITALIC`, `MD_CODE`, and `MD_STRIKE`
- `editor.block(MD_H2)`, also paragraph, lists, quotation, code block, divider, and tasks
- `editor.set_link(url)`; an empty URL removes the link
- `editor.undo(redo)`, `editor.select(anchor, cursor)`, `editor.find(query)`
- `editor.request_focus()`, to request focus on the next completed draw
- `editor.restore_focus()`, to request focus and reconciliation after closing a host dialog

`MdInput` captures CUI input in delivery order. After `App.frame()`, call
`input.draw(draw_callback, route_callback, state)`. Use one active editor per
input queue. Close the queue before disposing the UI, and call
`editor.close()` when finished. The host build registers the repository's
`packages/` directory so x2c can resolve the
[editor package](../packages/md_edit/README.md).

Call `editor.sync_focus(ui)` from `input.after_frame` so the editor updates
its input ownership after CUI settles focus. In `input.needs_reconcile`, call
`editor.take_reconcile_request()` to read and clear the request for an extra
pass. Collect that result before combining it with any host request, so both
requests are cleared when both are pending. See the
[minimal host](../embed/main.x) for the callback wiring.

If the host changes `disabled` or `read_only` between draws, call
`editor.set_access(ui, options)` before routing the next event. The notebook
uses this operation for option changes that arrive in the same input batch.

## Appearance

The component uses CUI theme colors and fonts with the specified editor sizing:

- One frame contains a full-height document viewport with the toolbar and
  32-point status bar overlaid on it. Below 600 points the toolbar's formatting tools collapse into one Format menu.
- Both views share one page: the page background fills the whole document
  pane. The text fills the pane's width inside the page padding, which is 16
  points by default on each side and at the top and bottom.
- Body text is 13 points; headings are 22, 17, and 15 points; code is 12 points.
- Toolbar actions use quiet icon buttons, neutral selected fills, and grouped separators.
- Fenced code has lightweight keyword, function, and string tinting. This is a generic lexer, not a language-specific highlighter.

In the demo, open **Markdown styles** in the formatted view to choose **Default**
or a saved style. Choose **Custom…** to open the style editor. Changes preview
live. Enter a name and choose **Save style** to add it to the menu. The menu
offers **Edit current style…**, **Rename current style…**, and
**Delete current style…** when a saved style is active. The demo remembers the
selected style in `styles.json`. On macOS, the file is in
`~/Library/Application Support/org.flake.mdedit/`. On Linux, it is in
`$XDG_CONFIG_HOME/org.flake.mdedit/`, with `~/.config` as the default
config directory. The browser uses the `org.flake.mdedit` IndexedDB
database for the current origin. On first use, MDEdit copies an existing
catalog from the previous native location or browser localStorage.
If the JSON is unreadable, MDEdit shows the default styles and can replace
the catalog when you explicitly save a style. If another window changed
the catalog first, MDEdit reports a conflict. Reload to use that catalog.

To change the default appearance, select **Default**, then choose
**Edit Default…** and **Save Default**. **Restore factory style** previews
the original settings. Save to keep them.

In the **Text** tab, scrub left or right through the font families. Drag or type
in the body text size, line spacing, and paragraph spacing fields. Each saved
style, including Default, remembers its Light or Dark setting. In **Headings**, drag H1–H6 on
the shared size track. Each size stays between its neighbors. When the track
has focus, Up and Down select a heading and Left and Right adjust its size.
Set the selected heading's text and background colors below the track. The
**Page** tab sets the body text and page background colors, side padding, and
top and bottom padding for both views. Headings with a custom text color use their own color. **Auto**
restores the theme color for each page setting. **Reset to defaults** previews
the current Default style.
The writing area has a fixed default width. Its edges are not draggable.
Click a task box in the formatted view to check or uncheck it. Undo and redo
work on these changes just as they do on text edits.

**Pinned** in Settings keeps the command bar visible. Turn it off to let the
bar fade when the pointer leaves the toolbar. Move the pointer back into the toolbar strip
to reveal it. Selection and pointer movement over the document do not reveal it.
Settings sits at the far right, after Copy Markdown.

Native CUI controls retain their standard sizing where customization is absent.
The Link popover anchors to its toolbar button. See `DESIGN-IMPLEMENTATION.md`
for the approved approximations.

Glyph coverage is CUI's embedded fonts. The demo host adds the macOS
Hiragino face as a CJK fallback; the component loads no system fonts.

## Editing

- Click to position the caret; drag or Shift-click to select. Double-click
  selects a word; triple-click selects a paragraph.
- Type `# ` through `###### `, `- `, `1. `, or `> ` at the start of a paragraph
  to change its block type.
- Enter continues a list. Enter on an empty list item returns to a paragraph.
  Tab and Shift-Tab change list indentation. Backspace at a styled block's
  beginning changes it to a paragraph before removing preceding text.
- Tab and Shift-Tab keep focus in the text editor. In a code block they
  insert four spaces. On ordinary text they leave the document unchanged.
- Command-B and Command-I format. Command-C and Command-X export selected text.
  Command-V preserves formatting when pasting that selection back into the
  same formatted editor. Command-Z undoes and Command-Shift-Z redoes. History has a 128 MiB
  budget for delta payloads and records, with no fixed step limit. The oldest
  transactions are discarded only when the budget is exceeded.
- Up/Down follow wrapped visual lines. Home/End and Command-Left/Right move to
  the visible line's ends. Escape clears a selection.

## Demo host

`MdEditor.draw` owns Undo/Redo, block type, inline formatting, Link, bullet/task
lists, and Settings with its View toggles. Command-K opens Link.

The magnifying glass after Undo/Redo and Command-F open Find.
The query field and its controls appear in the command bar next to the
magnifying glass; click it again to close Find. Formatting hides while Find is
open. Below 600 points Find uses a second command-bar row. The query field
grows to at most 280 points. The match count, such as `3/12` or `0/0`, follows
the arrows so a changing count never moves them.
A host that hides the command bar gets Find at the bottom.
Use Control-F or the magnifying glass in a browser that reserves Command-F.
Typing highlights matches and
moves to the first match at or after the caret. Press Return or Shift-Return
to step forward or backward, or use the arrows. Command-G and
Command-Shift-G also step through matches while Find is open. Command-F
advances when the Find field already has focus. Escape closes Find and
selects the current match when leaving the Find controls. Literal search ignores
ASCII case by default. Use **Aa** to match case and **Word** to match whole words.
Formatted view searches visible text, and Source searches the Markdown itself.
The query and search options stay open when switching views.
`request_link` can override the default Link popover with a typed host request.

`app.x` owns the command UI and editor lifetime. `document.x` owns document
identity, snapshots, conditional operations, and pending commands. The app
supplies `saved`; the editor supplies word and caret status. Document storage
and close handling stay in the shared packages. `document-platform.c` only
mirrors browser document identity in the URL; backend selection is in
`platform.h`.

Source view is editable and shares history with formatted view. Switching views
does not create an undo step. Source selection uses raw Markdown byte offsets;
formatted selection uses visible text byte offsets. `set_source_view(bool)` maps
the current selection between views. Both offsets refer to UTF-8 boundaries.

## Build

`build-public.py` links the shared x2cui package. The editor requires the
x2cui update described in the [package README](../packages/md_edit/README.md).
Set `X2C_HOME` to select an installation. It defaults to `~/.local/x2c`.
`X2C`, `PACKAGE_DIR`, and `CUI_INCLUDE` override individual paths.

`build-public.py` stops with a message when `x2c --version` reports less than
0.16.3. When a build step fails, it prints the end of that step's log and the
log's path under `builds/`.

`make web-build` builds browser and Node versions using the installed Memory64
libraries. The defaults are `$X2C_HOME/packages/x2cui/wasm` for CUI,
`$X2C_HOME/lib/wasm/libx2c.a` for the runtime, and
`$X2C_HOME/packages/x2cui/wasm/lib/libx2cui.a` for x2cui. Document storage links
`$X2C_HOME/packages/file_store/wasm/lib/libfile_store.a` and
`libfile_store_support.a`. Compile-time helpers use the package's native
support dependency.
`WASM_CUI_PREFIX`, `WASM_RUNTIME`, and `WASM_PACKAGE` can override these paths. `make check-web` runs the model,
component, dispatch, focus, and transition checks in Node. `make serve`
serves MDEdit at `http://127.0.0.1:4420/app.html`. The browser document-command fixture
is ``builds/web/document-tests.html` (serve `builds/web`)` after `make check-web`.
It requires a browser and reports its results in the page; the model and input
suites still run under Node.

The browser build links the clipboard, shortcut, and canvas glue from
[`packages/md_edit/web`](../packages/md_edit/README.md#browser-hosts).
[`web/index.html`](../web/index.html) starts the app through that directory's
`md-host.js`, which names a missing browser feature before loading the module.
Document saves use FileStore rather than the earlier download-only behavior.

## Focused input

The editor owns its key map and command dispatch. Its resolver can select a
command, consume a key without a command, or decline it. Declined input reaches
the host, then CUI's default handling. Text insertion remains a separate event;
Markdown prefixes are converted within the same document transaction.

CUI grants keyboard ownership to the focused component. Dialogs and window
focus loss suspend that ownership. `MdInput` preserves delivery order and
replays each event against the current UI. Closing a dialog can require one
additional draw to reconcile focus before the next queued event.

A host may override typed link requests to present a different dialog. By
default, the component supplies its Link popover.
Toolbars and keyboard shortcuts call the same editor commands. No editor key
map or Markdown command is installed in CUI.

## Supported Markdown and limits

The component supports ATX headings, paragraphs, bold, italic, strikethrough,
inline code, inline links, bullet and numbered lists, nested list indentation,
tasks, block quotations, fenced code, and horizontal rules.

It is **not a full CommonMark implementation**.
Tables, images, HTML, reference links, footnotes, math, setext headings, and
nested block containers are not implemented. Unsupported syntax can appear as
ordinary text. Source edits preserve raw spelling. Formatted edits use the
existing Markdown serializer, which normalizes blank lines, delimiters, and
list numbering. Switching views alone does not normalize the source.

The visible text and raw source capacities are 16 MiB each. The host buffer
must also have room for the edited source. An edit that does not fit the
document or the host buffer is refused and reported in `refused`. There are up
to 4,095 distinct link destinations and code-language labels per document.
Selection offsets are UTF-8 byte offsets. The installed UI lacks an
accessibility text tree and inline IME composition. The component has no
bidirectional layout or full grapheme-cluster editing.

## Verification

```sh
make check
make check-windows
```

`check` runs the document model, source model, component, and source-view
checks, plus the focused-input dispatch, focus, and dialog-transition suites. The
component checks drive the application host off screen: clicks, Unicode typing and
deletion, selection, toolbar formatting, clipboard, undo and redo, wrapped-line
navigation, lists, dialog focus, resizing, scrolling, the buffer contract,
capacity refusal, read-only, disabled, and find. It renders `builds/editor.png`.

`check-windows` uses a hidden native window. It tests Cocoa text and key
ordering, navigation, scrolling, rendering, native document titles, safe saves,
real window-close cancellation, conflict refusal, and saving before real native
Quit is accepted. It does not
exercise the native clipboard or take desktop focus. Automated tests do not
replace a manual check of keyboard, trackpad, and IME behavior.

Auto-hide keeps an open block menu or Link popover available while the pointer
moves into it. Once closed, visibility follows the pointer again. Typing alone
does not change toolbar visibility.

## Application and embed demo

`http://127.0.0.1:4420/app.html` runs MDEdit. The editor fills the application, including
its component command bar. There are no embedded/standalone modes in this binary.

Run `make -C embed web-serve` for the separate embed demo at port 4401.
The default is a framed component with a neighboring host title field.
`?controls` enables its optional toolbar and status bar;
`?view=full-bleed&controls` demonstrates full-bleed component presentation.
Native equivalents are `builds/md-edit-host --controls` and
`builds/md-edit-host --full-bleed --controls`, in `embed/`.

The application starts with the toolbar and status bar visible and auto-hide off.
Enable auto-hide by turning off **Pinned** in Settings. Both bars then fade out on pointer exit;
hover the top 42 points of the editor to reveal them. Revealing the overlay can temporarily cover text. With auto-hide
disabled, document padding keeps its first line below the toolbar. The scroll area
still spans the full component height. Bottom padding lets the final line scroll
above the status bar; caret scrolling accounts for the visible overlay bars.

Document padding comes from the Markdown style's page padding, 16 points by
default. Visible persistent bars add separate top/bottom clearance. The toolbar exposes
numbered lists and strikethrough; the block menu includes all six heading levels
and a divider.

## Component menus

MDEdit passes an empty `MdEditorOptions.file_menu`, so the component draws
no File menu. It sets `sidebar_toggle` while the sidebar is hidden and shows
the sidebar when `result.sidebar_toggled` is true. An embed without menu
configuration still gets Clear and no Close. Clear is undoable.
See the [component API](../packages/md_edit/README.md#file-menu-and-settings).

Settings starts with **View**, a row of three toggle buttons: **Pinned** keeps
the command bar visible, **Source** shows editable Markdown source, and
**Dark** sets the application's UI theme. Choosing Dark or turning it off
stops native system-theme following for that window.
**Markdown Theme** lists Default and saved Markdown styles below it, with
Custom/Edit controls. Markdown style colors still apply only to the document
pane. UI-theme changes are independent of saved Markdown styles and document
content. UI-theme selection lasts for the running instance.

Native and browser selection use the same document commands and FileStore
operations. The native picker browses filesystem metadata through CUI. The
browser shows its flat saved-document library with standard CUI list rows.
An empty browser library offers New document and Cancel; it does not imply
access to desktop files. Operation failures use the shared file-error dialog
and preserve the current document.

## Clipboard and document stress checks

Copy/Cut selections and Copy Markdown carry Markdown between native and browser
editors. Formatted Paste interprets the markup; source Paste inserts its exact
bytes. Paste leaves the clipboard unchanged and supports repeated use.

The native clipboard fixture starts separate copier processes, sends real Cocoa
Copy/Cut/Paste keys, checks both views and view changes, and restores all saved
pasteboard formats. It stops if an external clipboard change is detected.
Run it while you are not using the clipboard:

```sh
make check-clipboard
```

The optional stress fixture opens the repository's Markdown with FileStore,
renders both views with native GL, scrolls, edits, undoes/redoes, and checks
refusal at source, visible-text, and link limits. It also covers replacing a
document after its canvas has been submitted:

```sh
make stress
python3 tools/stress-native.py --repository /path/to/another/checkout
```

Current limits remain 65,535 visible UTF-8 bytes, 262,143 source bytes, and
4,095 link entries. These are representation limits, not file-size estimates;
markup-heavy documents may use more source bytes. Exceeding a limit must refuse
the operation and retain the current document. No limits were raised here.

Open errors identify the selected file and the failed source, visible-text,
or reference bound. A failed bounded read reports its read limit; the storage
API does not provide the exact file size for that failure.

See [Markdown coverage](MARKDOWN-COVERAGE.md) for the audited rendering and
editing gaps, including options for tables. New table features are not included
in the clipboard/lifetime repair.

## Footer message lifetime

A clean document has a quiet center footer. Open and New do not leave routine
messages there. Modified remains visible while the document has unsaved edits;
Working appears while file I/O is pending. A confirmed save shows a three-second
acknowledgment, then returns to the quiet baseline. Repeated saves restart the
acknowledgment. Hover help temporarily replaces the displayed status without
extending its lifetime or moving the neighboring footer regions.

File errors remain with their dialog and disappear when Keep editing/Cancel
acknowledges them. An unconfirmed storage-sync warning remains until a later
save confirms it or another document replaces that context. A style-catalog
warning remains until the styles are successfully replaced. Storage warnings
take priority over style warnings; neither is hidden by Modified.

## Sidebar

Show the sidebar with the command bar's first button or Command/Ctrl-Shift-B.
Hide it with the rightmost button in the sidebar header. Drag the
divider to resize it. Visibility and width last while the app runs.

The three-bar button at the left of the sidebar toolbar shows or hides the
collection picker above the file tree. The picker lists **Notes**,
**Modified**, **Archived**, and **Trash**, followed by your pinned files and
folders. Empty collections remain visible and dimmed. Selecting a collection
changes the list below and keeps the current note on screen.
Drag the divider below the picker to make it shorter. Scroll the picker to
reach the rows that no longer fit. Drag the divider down to show all rows and
let the picker grow as you add pins.

The toolbar shows the collection toggle, Back, Forward, Reload, and Hide
sidebar. On native, Open Folder… appears while browsing Notes.
The sidebar footer shows help for the hovered row or control.

**Notes** shows the base folder. Hover its row for **+** to name a note.
When you browse another folder, hover its breadcrumb for **+** in that folder.
Notes and Modified have a title above their contents.

- **Breadcrumb**: click a segment to show that folder at the top. Native paths
  start at `~` inside the user's home folder or at `/`. When the segments do not fit,
  the first one stays and "…"
  stands for the hidden ones; it opens the nearest hidden folder.
- **Back** and **Forward** step through up to 64 visits across folders and notes,
  including pinned documents.
- **Reload** rereads the folders and titles after files change.
- **Notes** shows the folder the sidebar started with: `~/Documents/MDEdit`,
  the folder of the file given at launch, or the browser library.
- **Folders** list before notes. The folder icon shows whether a folder is open.
  A click on the row opens or closes it. The folder icon fills in on hover; a
  click on the icon shows that folder at the top of the tree. A hovered folder
  row shows **+** for a new note in that folder.
- **Notes** show their front matter `title:` or first level-one heading, else
  their file name without the extension. The open note's title follows unsaved
  edits.
- **New note** (+ or Command-N) shows a small name field where the note's row
  will appear: after the folder's subfolders, before its notes. Its
  placeholder suggests an unused name such as `Untitled.md`. Enter creates an
  empty note in that folder and opens it; Escape or a click elsewhere cancels. Names gain
  `.md` unless they end in `.md` or `.markdown`. Existing names, empty names
  after trimming, leading dots, and slashes are refused before any file I/O.
- Click a note to open it.
- A note shows a dot while it has unsaved edits, even when another note is active.

The app owns the sidebar. Folder and file rows use CUI's selectable rows.
The embed demo keeps its File menu.

Folders load when expanded. Open Folder… selects an unrelated native root.
Reload rereads the collection and its titles after files change. The root
lasts while the app runs; the next launch starts from the open note's folder.
On native, hidden files,
symlinks, unsupported hard links, and non-Markdown files are omitted. Both `.md`
and `.markdown` extensions are accepted without case restrictions.

Browser notes come from the existing IndexedDB library, including saved notes
with names that lack a filename extension. An open empty folder appears muted. A
failed listing shows a message inside the pane.

**Modified** lists only
unsaved edits in active or paused notes, including untitled drafts and notes
outside the current folder. Save or undo back to the saved text to remove a
file from the list. If you save or undo the last draft while viewing Modified,
the sidebar returns to Notes and dims Modified.
Click a note to switch when its current checkpoint is ready. The previous note
keeps its selection and retained Undo and Redo history. Save writes only the
active note's Markdown. A failed checkpoint or destination read keeps the current
editor available.
If a recovery write prevents Save, the failure dialog offers an explicit Save
without a recovery checkpoint.

Hover a file or folder and click its bookmark button. The shortcut
appears directly in the collection picker. Selecting a pinned note opens it
and shows its table of contents below the picker. The outline updates as you
edit, and selecting a heading scrolls the editor to it. Hiding the picker
keeps the outline visible. Selecting a pinned folder shows its tree below the
picker, even if the folder is outside Notes.
Hover a pin and drag its left-hand handle to reorder it. A filled bookmark marks a
pinned item. Click that bookmark to unpin it.
MDEdit saves the list across launches in the native MDEdit state directory
or in a separate IndexedDB database on the app's origin.

Hover a note and click its trash button to move it directly to **Trash**. Hover
a note in Trash and click Restore to return it to its original folder. If another file
occupies the original name, the trashed note stays in Trash. Restoring a
note also makes its unsaved draft and undo history available again.

**Archived** is inactive in this build.

Native checkpoints live in `$XDG_STATE_HOME/mdedit/sessions/` with an absolute
override, or `~/.local/state/mdedit/sessions/` by default. Browser checkpoints
live in a separate IndexedDB database on the app's origin. MDEdit checkpoints
ordinary drafts automatically. Large histories checkpoint on switch, explicit
save, or deferred quit. These large checkpoints can take longer.

Optional focused pane checks:

```sh
python3 build-public.py notes-tests
./builds/notes-tests
python3 build-public.py web-notes-tests
# With the development server running, open /notes-tests.html.
```
