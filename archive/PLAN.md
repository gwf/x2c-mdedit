# md-edit: isolated input-hook integration

The application has been replaced and rebuilt against the isolated patched
x2cui package. It uses public APIs, including the tested input-hook addition.
The installed package is unchanged: all 33 file hashes match.

## Delivered

- Application-owned Markdown model, editable styled canvas, selection, wrapping,
  caret navigation, history, and public Cocoa clipboard callbacks.
- Existing x2cui toolbar, block selector, scrolling, dialogs, fields, and status bar.
- Ordered input capture/replay, including toolbar focus and dialog closure.
- Build products and the isolated package under `builds/`.
- No hidden editor or rejected rich-text extension in the application.

## Verified

`make check check-windows` passes on the current executable.

- Model tests include all 4,096 adjacent-style combinations and literal roundtrips.
- 58 component assertions pass, including column preservation through blank and
  short lines, wrapped navigation, selection, clipboard, formatting, undo, resizing,
  same-batch toolbar/dialog typing, wheel scrolling, and drag autoscroll.
- A hidden native Cocoa window passes ordered committed text/key delivery and
  column navigation. Queued wheel input displaces the actual canvas rectangle.
- Sample and native renderer screenshots were produced; the sample was inspected.

The active x2c files have since been rewritten to use x2cui methods, Block,
Buffer, String, Path, and managed cleanup. The current run passes 4,261 model
checks, 58 component checks, and native checks including save success/failure.

Evidence: `builds/idiomatic-check.log`, `builds/idiomatic-verification.json`,
`builds/editor.png`, and `builds/native-public-editor.png`.

## Limits

Physical keyboard and trackpad feel still need Gary's manual test. Native tests
call Cocoa responder methods; they do not simulate physical hardware. Markdown
support is a documented subset. Full grapheme editing, bidirectional layout,
accessibility text exposure, and inline IME composition remain unsupported.

See the [editor README](../README.md) for the current build and verification steps.
