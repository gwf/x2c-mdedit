# Editor design implementation

Implemented from the November 19 written specification and Gary's clarifications.
The reference boards required sign-in; visual parity with those boards was not
verified. Shared CUI was not changed. The editor later moved to
`packages/md_edit` and now needs the x2cui cursor setter in x2c 0.16.2.

## Delivered behavior

One frame contains the optional icon toolbar, document, and optional status bar.
The component owns formatted and editable source views, a shared undo history,
selection mapping, the Link popover, and Find in the command bar. Hosts without
a command bar show Find at the bottom of the frame.
The app owns files, Save, and `MdEditorOptions.saved`.

Auto-hide uses a 42-point overlay reveal strip without reserving document space. Moving the pointer out hides the controls.
Moving back into that strip reveals them. The visible Hide control
can disable auto-hide. Document pointer movement and selection do not reveal it.

Source edits preserve raw Markdown spelling. Formatted edits use the existing
normalizing serializer. Switching views alone does not serialize or add an undo
step. Selection maps to the same visible text; a caret within syntax maps to its
associated text boundary. Source syntax byte positions are not round-trip identities.

## Approved CUI approximations

Native controls preserve CUI behavior and defaults:

- Small icon buttons are 30 points, with 14-point glyphs and 10-point corners.
  The specification requests 16-point glyphs and 8-point corners.
- The block trigger is a native 36-point icon-only menu button without a chevron.
  The menu enforces 180-point minimum width and 32-point rows, versus 176 and 30.
- The Link popover anchors to its toolbar button, not the selected text rectangle.
- Small inputs and Apply retain CUI padding, corner radius, and font sizing.

No new read-only or disabled appearance was introduced. Existing input restrictions
remain. Fenced code uses a small generic lexer for keyword, function, and string
colors; it is not a complete language parser.

CUI has no platform accessibility tree for these canvas controls. Tooltips and
keyboard navigation remain, but screen-reader names, pressed state, and menu roles
are not implemented. IME composition and full grapheme editing remain unsupported.
The browser font bundle lacks the sample's Japanese glyphs; native fallback renders
them. These limitations were not addressed by this component rebuild.

## Validation

Passed native `make check check-windows` and WebAssembly `make web-check`.
The [root README](../README.md) records
the current check counts.

- Document, source-model, component, and source-view checks.
- Dispatch, focus, and transition suites, including toolbar keyboard access,
  source editing, link close-to-editor input, auto-hide, and host saved state.
- Hidden native-window input ordering, navigation, scrolling, rendering, and save
  success/failure checks.

Inspected native formatted, source, light, dark, hidden/revealed toolbar, and Link
screenshots. In the shared browser, exercised source typing, switching to formatted
view, Undo, block menu, Link popover, and auto-hide on pointer exit. Restored the sample
and left the updated demo at http://127.0.0.1:4400/.

## Model cost

A model-only native O2 probe performed 60 single-character edits in plain paragraphs.
These measurements exclude UI layout, drawing, input replay, and browser execution.

| Visible document | Previous formatted edit plus export | New formatted edit | New source edit |
| --- | ---: | ---: | ---: |
| 35 KB | 0.326 ms/edit | 0.450 ms/edit | 0.131 ms/edit |
| 62 KB | 0.576 ms/edit | 0.788 ms/edit | 0.239 ms/edit |

Formatted edits now rebuild source mappings as part of commit. Source history adds
raw snapshots, up to roughly 12 MiB across 48 full 256 KiB snapshots. Visible content
remains limited to 65,535 bytes; raw source is limited to 262,143 bytes. The host
buffer can impose a smaller limit.

This rebuild changed only the md-editor app directory, which is tracked in this
repository. It included no shared-package PR and no production deployment.

Auto-hide keeps an open block menu or Link popover available while the pointer
moves into it. Once closed, visibility follows the pointer again. Typing alone
does not change toolbar visibility.

## Overlay presentation revision

The document scroll area spans the entire component height. Toolbar and status
bar are stacked over it, leaving a scrollbar lane at the right. Toolbar visibility
uses CUI opacity animation; no slide or reflow accompanies pointer entry/exit.
`MD_FRAMED` retains the border and rounded frame. `MD_FULL_BLEED` removes both.
The two comparison demos use the same component and editing model.

## Compact spacing and style coverage

Document padding is 16 points, matching CUI code-editor padding rather than the
original design specification's 40-point sides and 28-point top. Both views use
the same inset. The toolbar adds numbered lists and strikethrough; Heading 4-6
and Divider join the block menu. Numbered lists were already available in that
menu. These controls use existing editor commands and document styles.
