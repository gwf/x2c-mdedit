# MDEdit embed demo

Run `make -C md-edit-host run` from the repository root. Click the editor and
type. Press Command-F to open the Find bar. Matches highlight as you type.
Press Return to step forward or Escape to return to the document.
Click the title field to edit it. Tab and Shift-Tab keep focus in the editor
while you edit a paragraph.

[main.x](main.x) imports the [md_edit package](../packages/md_edit/README.md).
Builds use the home x2c installation and its x2cui packages.
The host owns the Markdown buffer and the title field. The editor owns Find
and requests focus when Find closes.

| Host wiring | What it does |
| --- | --- |
| `attach_input` and the frame loop | Attach one `MdInput` to the window's Ui. After each successful `App.frame()`, call `input.draw(draw, route, &host)`. The queue closes before the window. |
| `draw` and `route` | Draw the editor with the host's buffer and capacity. Return `editor.event(ui, event)` so `MdInput` can deliver unhandled events to CUI controls. |
| `sync_focus` | Call `editor.sync_focus(ui)` after CUI ends each UI pass. The editor checks whether it owns input. |
| `take_reconcile` | Return `editor.take_reconcile_request()`. When true, `MdInput` runs an extra UI pass before the next queued event. Closing Find uses that pass to commit the focus return. |

`make -C md-edit-host check` runs the same callbacks offscreen. It checks
ordered text and cursor movement, Escape followed immediately by text, and
Tab and Shift-Tab followed by text delivered to the Markdown editor.


## Presentation and file-command ownership

This executable demonstrates embedding MdEditor. It has no file identity,
file dialog, or storage adapter. Command-S reaches the containing host after
the component declines it. The host displays an acknowledgement and keeps the
text in memory. MDEditor's file commands live in `md-editor/app.x`.

The default framed component has a neighboring title field. Pass `--controls`
to enable the component toolbar and status bar. Pass `--full-bleed` to remove
the component frame and fill the remaining host area. Options can be combined.

## Browser

```sh
make -C md-edit-host web-check
make -C md-edit-host web-serve
```

Open `http://127.0.0.1:4401/`. Add `?controls` for the optional editing bars,
or `?view=full-bleed&controls` for full-bleed presentation. The app at port
4400 remains separate. Both hosts use the same component package.

The native and WebAssembly offscreen checks exercise the same host callbacks,
including Command-S routing. The browser build uses the installed WebAssembly
runtime and x2cui archives. Build products remain in `md-edit-host/builds/`.

Both browser hosts reuse the existing clipboard and canvas-resize helpers in
`md-editor/web/`. These helpers contain no document state or file operations.

With `--controls` (or `?controls`), the component's default File menu offers
Clear only. Clear is undoable and the embed has no Close action. The Settings
menu offers the Pinned, Source, and Dark toggles and Markdown Theme Default/Custom. This host
explicitly handles UI-theme requests; it does not provide document storage.
