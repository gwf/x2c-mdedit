# md_edit

`md_edit` is an x2c source package for editing Markdown in formatted and
source views. The host owns the window, Markdown buffer, and persistence.
The package supplies `MdEditor`, `MdEditorOptions`, `MdEditorResult`,
`MdInput`, and the editing commands. The [example host](examples/host/main.x)
shows how to draw the editor and route input using its public interface.

## Build outside the checkout

Run `make -C packages/md_edit dist` to create
`packages/md_edit/builds/md_edit-source.tar.gz`. The archive includes the
source, build files, browser glue, example host, and
[fonts with their notices](fonts/README.md).
Extract it into a package directory and keep the extracted directory named
`md_edit` so x2c can resolve `import "md_edit"`.

Use x2c 0.16.3 or newer and an x2cui package containing
[PR #768](https://github.com/gwf/x2c/pull/768) and
[PR #769](https://github.com/gwf/x2c/pull/769). These supply the shared
presentation controls and empty TextField repair. See the
[toolchain baseline](../../README.md#toolchain-baseline) for package sources.
Set `X2C_HOME`
to select that installation. The default installation is `~/.local/x2c`.
The native build needs Python 3 and the installed native x2cui package.
For WebAssembly, use matching CUI headers and libraries in
`packages/x2cui/wasm` and the Memory64 runtime in `lib/wasm/libx2c.a` under
the same installation. The WebAssembly build uses Emscripten and the
off-screen check uses Node with JSPI support.

The example is a host you can copy out of the package and build on its own.
From the directory where you extracted the archive, run:

```sh
cp -R md_edit/examples/host ./host
make -C host MD_EDIT_DIR=../md_edit X2C_HOME=/path/to/x2c check web-check
```

Both checks edit a host-owned buffer and verify the resulting Markdown.
Use the same variables with `make run` to open a native window or with
`make web` to produce a browser app in `host/builds/web`. Serve that
directory over HTTP and open `index.html` in a browser with Memory64,
JSPI, and WebGL 2.

For your own host, follow the [example Makefile](examples/host/Makefile).
Register the directory containing `md_edit` with `--package-dir`. Native
imports link `builds/libmd_edit.a`. WebAssembly hosts compile against
the WebAssembly CUI headers and link `builds/web/libmd_edit.a` with
the installed WebAssembly x2cui, CUI, and x2c runtime archives.

`make build web` in one invocation translates the package twice, once with
the native CUI headers and once with the WebAssembly headers. `builds/md_edit.h`
holds the translation of the target built last.

## Browser hosts

[`web/`](web/) holds the glue a browser host needs. `make web` compiles the
two C files to `builds/web/glue/`.

| File | What it does |
| --- | --- |
| `web/browser-input.c` | Connects the system clipboard to copy, cut, and paste in the editor and in CUI text fields. Cancels the browser's own action for the editor's shortcuts, such as Command-F, Command-B, and Command-K. |
| `web/canvas-resize.c` | Resizes the canvas when CUI presents the frame laid out for the new size. |
| `web/md-host.js` | `startEditor(moduleUrl, { canvas, notice, name, ...settings })` loads the Emscripten module. It names a missing feature (Memory64, JSPI, or WebGL 2) in `notice`, installs the input glue, focuses the canvas, and reports an abort or exit in `notice`. |

Link the browser app with both objects and these options, as the example
Makefile and `build-public.py` in gwf/x2c-mdedit do:

```sh
builds/web/glue/browser-input.o builds/web/glue/canvas-resize.o \
  -Wl,--wrap=SDL_SetClipboardText -Wl,--wrap=emscripten_set_canvas_element_size \
  -Wl,--wrap=SDL_GL_GetDrawableSize -Wl,--wrap=cui_app_frame
```

Copy `web/md-host.js` next to the page and start the app as
[`examples/host/index.html`](examples/host/index.html) does. A page that does
not use `md-host.js` must call `Module._md_install_browser_input()` once in
`onRuntimeInitialized`. The glue handles the editor's shortcuts only. A host
that binds its own, such as Command-S, cancels the browser's action for that
key in its page. Node builds for off-screen checks link neither object.

## File menu and settings

With `toolbar: true`, the command bar starts with a standard x2cui File menu,
Undo, Redo, and Find. Set `sidebar_toggle: true` to draw a Show sidebar button
before them; a click sets `result.sidebar_toggled` for that frame. The host
draws its own Hide button at the same position in its sidebar header. Find's controls replace the formatting tools while open.
Below 600 points the command bar stays one row: the formatting tools collapse
into one Format menu, and an open Find uses a second row.

The default File menu contains Clear, an undoable edit. It contains no Close
command and does not open or save files. A parent can set
`MdEditorOptions.file_menu` to a borrowed `MdFileMenu` containing an array of
`MdFileMenuItem` values. Each item supplies an action Symbol, label, shortcut,
icon, and disabled state. An empty menu hides the tool. The array and strings
must remain valid through `draw`; the component does not own them.

The `<clear>` action edits the document. Other action Symbols appear once in
`MdEditorResult.file_action`; the parent implements them. File actions do not
change the component's storage or saved state by themselves. Parents should
route menu requests through the same commands as their keyboard shortcuts.

Settings starts with **View** toggle buttons: **Pinned** (the command bar
stays visible) and **Source** (editable Markdown source). **Markdown Theme**
follows below. Set `ui_theme_control: true` to add a **Dark** toggle for the
parent application's UI.
A selection returns `<light>` or `<dark>` once in `result.ui_theme`. The parent
sets its Ui theme and can stop following the system theme. This option is off
by default because an embed must not change its parent's theme implicitly.
Markdown Theme uses the existing Default/saved preset catalog and Custom/Edit
controls. Without a catalog it offers Default and Custom. Markdown theme
choices affect the document pane, independently of the application's UI.

These additions preserve existing source hosts with zero-initialized or named
options. Rebuild the component and its consumers together because the options
and result records grew. No CUI or x2cui change is required.

For example, a parent can provide only its Open and Save commands:

```x2c
MdFileMenuItem items[] = {
  {.action = <open>, .label = "Open...", .icon = CUI_ICON_FOLDER_OPEN},
  {.action = <save>, .label = "Save", .icon = CUI_ICON_SAVE}
};
MdFileMenu menu = {items, 2};
MdEditorOptions options = {.toolbar = true, .file_menu = &menu};
MdEditorResult result = editor.draw(ui, "notes", buffer, capacity, options);
if (result.file_action) handle_file_command(result.file_action);
```

## Footer and hover help

The status bar has three fixed regions. The left region shows optional
`MdEditorOptions.file_name` and the caret line/column. The center displays
`status_text`, or Saved when the host supplies `saved`. Set `host_status: true`
when the parent controls that text, including an intentionally empty status;
this suppresses the automatic Saved/Modified fallback. The right displays
logical lines, words, and Unicode code points in the active view.
The component borrows both strings during `draw`. Status changes do not move
the other regions. Long names and messages truncate within their region.

A parent can call `Ui.set_tooltips_enabled(false)` to suppress standard CUI
bubbles. The component then uses `Ui.hover_hint()` in the center region while
a control is hovered. This policy belongs to the parent UI context; the
component does not change it for other embedded controls.
These APIs require the matching shared x2cui presentation package.

## Clipboard contract

Selection Copy/Cut exports portable Markdown. Copy Markdown exports the whole
source. Formatted Paste parses Markdown from any clipboard source. Source
Paste inserts exact clipboard bytes without escaping or adding separators.
Paste does not write or consume the clipboard. Empty or refused paste retains
the document and selection. Same-instance formatting metadata is an optimization;
copying between windows or platforms does not require that metadata.

Submitted canvas callbacks borrow the editor until the CUI frame finishes.
Retain the editor through `end_frame`; the standalone app replaces an editor
at the next draw boundary rather than while its canvas is pending.

## Undo retention

Undo stores reversible source and visible/style deltas, including selections
and typing style. History has a 128 MiB budget for payloads and edit records,
with no fixed step limit. The oldest transactions are evicted when necessary.
Both Undo and Redo records count toward this budget. Temporary edit images,
current-document storage, reference strings, and layout are separate.

The existing 4,095-reference limit also applies to IDs retained by history.
An operation that requires another ID when all IDs remain live is refused.
History remains usable after refusal. New and successful Open clear history;
Save and switching between formatted/source views do not.
