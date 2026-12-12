# Markdown editor interaction contract

This document specifies expected behavior for the rebuilt editor. A case in this
document is a requirement, not a claim that a test has passed.

The formatted surface contains visible text and formatting. The source surface
contains editable Markdown, including delimiters. Both share document history. The reusable editor owns text, formatting,
selection, navigation, and history. The Markdown adapter owns Markdown syntax.

## Focused-component input

The focused editor owns its key map and commands. The key-map resolver may use
its defaults, return a command, consume an event, or decline an event. A declined
event reaches the host and then CUI's built-in behavior. A consumed event cannot
trigger a second action from CUI's held-key handling.

Physical key state is independent of action consumption. Window focus loss clears
held input and component ownership. Focus transfer cancels release bindings;
a repeat arriving after transfer cannot arm a release in the new owner.

Keyboard, toolbar, and programmatic commands use the same component operations.
Link commands use the component popover by default. A host callback can override
that behavior with a typed request carrying the editor and selection. Opening a dialog blocks background editor shortcuts; closing it
restores editor ownership before later queued input is dispatched.

Committed text is separate from key events. Typed Markdown prefixes form one
undo transaction. Clipboard Markdown is parsed in formatted view and inserted
verbatim in source view. Read-only mode permits copy and
navigation but rejects mutation. Disabled mode does not own keyboard input.

The capture callback stores errors and returns normally to CUI. The next input
draw raises the saved error outside the C callback. Route callback errors follow
the shared `Ui.dispatch_input` boundary.

## Selection and navigation

- Store cursor and anchor at valid UTF-8 boundaries. An empty selection has equal
  cursor and anchor offsets. Reversed selections remain reversed until changed.
- A click selects the nearest visible insertion position. A drag extends from
  its initial anchor. Shift-click extends the existing anchor.
- Left and Right collapse an existing selection to its corresponding edge.
  Shift extends selection without changing the anchor.
- Up and Down move exactly one visual row. Soft wraps, empty blocks, paragraph
  gaps, indentation, and different font sizes must not skip or trap the caret.
- The first vertical move records the caret's horizontal coordinate within the
  editor. Subsequent vertical moves retain that coordinate. A short or empty row
  clamps the visible caret without replacing the recorded coordinate.
- Left, Right, Home, End, pointer placement, and text edits reset the recorded
  horizontal coordinate. Shift-Up and Shift-Down retain the coordinate and anchor.
- At a wrap boundary, the editor distinguishes the previous row's end from the
  next row's start when both represent the same text offset. End must visibly
  reach the current row's end. The next arrow must make progress.
- Home and End, including Command-Left and Command-Right on macOS, reach the
  current visual row's ends. Document-boundary commands reach the document ends.
- Control-A and Control-E also reach the current visual row's ends.
  Control-Left and Control-Right move to the start of the preceding word and
  the end of the following word, respectively. Control-Up and Control-Down
  move between paragraph starts. Blank lines separate paragraphs in source view.
  Shift extends the selection for each caret motion.
- Page navigation moves approximately one viewport height and preserves the
  horizontal coordinate. It must land on an existing row and reveal the caret.
- Repeated navigation events must not be lost when several arrive in one frame.

## Review

- Click a marked word or its squiggle to open the review menu beside the word. F7 and Shift-F7 cycle through the marks in source order, including overlapping marks.
- F7 reveals the passage and preserves the selection. A click places the caret. Dragging selects text without opening the menu. Changing views keeps the same marks until the document changes.
- Choose an alternative or press Enter to apply the first correction. An observation without a correction cannot change text. Escape returns focus to the editor.
- The editor applies an accepted correction before dispatching the next input event. Undo restores the original source and selections.
- Checking, inspecting, and ignoring a word do not change the note or its Undo history. Find retains its shortcuts while open.
- In the desktop app, select a short run of prose in formatted view to show **Rewrite**. Selecting text and opening the chooser make no request. Choosing a style sends the selection to local Ollama.
- In the desktop app, **Settings → Auto-review this note with Ollama** enables review of the current paragraph after a pause. Switching notes clears the setting. A purple underline opens the same menu of alternatives. **Dismiss** removes the suggestion. **Try again** resubmits the original passage.
- **Settings → Writing checks** lists the individual checks and the searchable personal dictionary.

## Editing and formatting

- Typing replaces the selection in one edit. Text outside the selection keeps
  its inline attributes. Insertion uses the active typing attributes.
- Formatting a selection applies the selected mark to all selected text. If
  every selected character already has that mark, the command removes it.
- Formatting with no selection changes subsequent typing. It does not change
  neighboring text or move the caret.
- A toolbar command preserves the text selection. After an inline command,
  typing replaces that selection or inserts at the existing caret.
- Undo and Redo restore text, inline attributes, block attributes, selection,
  and the typing state required to continue editing consistently. A new edit
  after Undo removes the abandoned Redo branch.
- A refused edit leaves text, attributes, selection, and history unchanged.
- Control-D deletes forward and Control-Backspace deletes back to the start
  of a word. Both delete an active selection. Control-K cuts to the end of
  the visual row. At a hard line ending it cuts the newline. At a soft wrap
  it cuts to the end of the following row.
- Two editor instances keep separate focus, selection, history, and document
  state. A key event changes only the focused editor.

## Blocks and lists

- Enter inside a paragraph splits at the caret. Inline attributes stay attached
  to the text on each side. Enter at the end creates an empty editable paragraph.
- Enter after a heading starts a body paragraph. Heading text before the split
  remains a heading. The following text uses the body block style.
- Enter inside a nonempty list item splits it into two items at the same depth.
  Enter at its end creates an empty item. Enter on an empty item exits the list.
- Backspace at a styled block's start first removes its block style, as documented
  by the application. A subsequent Backspace merges with the preceding paragraph.
- Delete at a block's end merges with the following block. The surviving block
  uses the first block's attributes. Characters retain their inline attributes.
- Tab and Shift-Tab change selected list items' depth. A selection ending at the
  next block's start does not change that unselected block.
- Tab and Shift-Tab keep focus in the text editor. They insert four spaces in
  code blocks and make no edit in ordinary text. Indentation and space
  insertion can be undone and redone.
- Ordered numbering follows the current list structure. Task toggles change only
  the selected task's checked state and form an undoable operation.
- Selection replacement across blocks removes the selected boundaries without
  leaving stale block attributes or inaccessible empty text.

## Clipboard and focus

- Copy exports the selected Markdown, including inline marks and block markers.
  Cut performs the same copy and removes the selection as one undoable edit.
  The clipboard representation travels between editor instances and platforms.
  Command-A/C/X/V use the same operations as toolbar/programmatic commands.
- Copy Markdown exports the entire exact source. Formatted Paste parses external
  Markdown; source Paste inserts the clipboard bytes directly, including its
  line endings. Source Paste adds no escaping or automatic blank-line separators.
  Retained in-process metadata can preserve selection formatting and original
  quotes when the clipboard text still matches, including straightened quotes.
- Repeated Paste must not clear or write the clipboard. Empty clipboard content
  preserves the selection. Refused oversized paste preserves text and history.
  Formatted block paste splits surrounding text; inline paste retains spaces.
- A formatting toolbar receives pointer events without losing the editor's
  selection. Controls outside the editor must not receive editor shortcuts.
- Link and Find fields receive their own text input. Find updates matches as
  the user types, stays open while stepping through them, and keeps its query
  when the view changes. Escape returns focus from Find to the editor.
- Apply, Cancel, and Escape in Link restore editor focus and preserve or update
  selection explicitly.
- Save dialogs and disabled editor regions must prevent document mutations.
- Dragging beyond the viewport scrolls the document and extends selection.
  Scrolling does not change the selection or move focus.

## Unicode

The minimum contract is valid UTF-8 insertion, selection, movement, deletion,
clipboard transfer, and export. Tests cover accented letters, CJK, and emoji.
The editor must state whether movement and deletion use Unicode scalar values
or grapheme clusters. Combining marks and joined emoji are explicit cases;
passing a precomposed accented-letter test does not establish grapheme support.
IME composition and bidirectional editing require separate verification and
must not be claimed from committed-text injection alone.

## Regression matrix

Each automated interaction case must send input through the UI frame loop.
Calling a navigation helper directly does not verify event routing or focus.
Public document setup and selection setup may prepare fixtures, but the action
under test must use its real input path.

| Case | Fixture and action | Required observation |
| --- | --- | --- |
| N1 | Long row, empty row, short row, identical long row; Down three times | Each row is visited; final horizontal position matches the first row |
| N2 | Reverse N1 with Up, then repeat with Shift | Desired coordinate survives; Shift keeps the original anchor |
| N3 | Body, H1, body, indented list, code block; Up and Down | Exactly one row per event despite different heights and gaps |
| N4 | Narrow paragraph with several soft wraps; navigate from a nonzero coordinate | Every visual row is visited; desired coordinate survives short final rows |
| N5 | End at a soft wrap, then Left, Right, Down, Up | Correct visual side of boundary; no stationary or skipped movement |
| N6 | Clamp on short row; move Left; move Down | New horizontal coordinate replaces the old goal |
| N7 | Navigate beyond first and last rows; send repeated events in one frame | Cursor stays valid; repeats are honored |
| S1 | Drag forward and backward across paragraphs; Shift-click | Correct cursor and anchor; replacement removes exactly the selection |
| S2 | Select a range containing UTF-8 text and a newline | Endpoints remain valid; Copy and replacement preserve surrounding text |
| F1 | Select text; click Bold; type replacement; Undo; Redo | Toolbar focus, formatting, replacement, selection, and history agree |
| F2 | Toggle an insertion mark; type; Undo; type again | Typing attributes match the restored state |
| F3 | Mixed marks; apply and remove marks; undo block and link changes | Full attributes and selection restore, not only plain text |
| C1 | Copy, Cut, Paste over reversed selection, Undo | Visible clipboard text and document match exact expected strings |
| C2 | Paste multiple lines and CRLF into heading and list item | Split block attributes are correct; undo restores the original document |
| B1 | Split item at start, middle, end; Enter again on empty item | Text, item count, depth, caret, and list exit are correct |
| B2 | Backspace and Delete across styled block boundaries | Correct block style survives; inline marks remain attached |
| B3 | Indent selection ending at next block's start | Only selected items change; Undo restores depths |
| D1 | Open Link; type; Apply, Remove, Escape; then type in editor | Dialog input never changes document accidentally; focus returns |
| D2 | Open Save or disable editor; send text and shortcuts | Document and history remain unchanged |
| U1 | Insert, navigate, delete, cut, paste `é中🙂` | Exact UTF-8 text and valid cursor offsets after every action |
| U2 | Repeat with combining accent and joined emoji | Behavior matches the stated scalar-value or grapheme contract |
| V1 | Resize with a selection; move through new wraps | Reflow preserves document offsets and selection; navigation uses new rows |
| V2 | Scroll and drag beyond viewport | Selection extends, scrolling occurs, and caret remains reachable |
| I1 | Two editors; alternate pointer focus, typing, and Undo | Only the focused editor changes |
| R1 | Export and reload edited text, marks, links, depths, and empty blocks | Supported content remains equivalent; normalization is explicit |

## Test harness boundaries

Reuse the offscreen frame loop and `cui_input_*` event injection. Supply isolated
clipboard callbacks. Derive pointer coordinates from rendered control geometry,
then verify the resulting document selection independently.

Keep screenshots under `builds/`. A screenshot proves that rendering completed;
visual inspection must separately check caret, selection, wrapping, and markers.
The hidden native-window test verifies event-loop and renderer integration.
Neither offscreen nor hidden-window injection proves physical keyboard, trackpad,
IME, accessibility, or desktop-focus behavior.

The previous regression suite primarily checked successful example paths. Its
vertical-navigation test started at column zero and traversed only soft wraps.
Its formatting tests bypassed toolbar clicks. Its Unicode case used only `é`.
Its resize step saved an image without checking post-resize interaction. These
cases remain useful smoke tests but do not cover the matrix above.

## Optional component bars

`toolbar` and `status_bar` default to false and are independent. `height` is the
component height. Label and hint sit outside it. The document viewport fills
the component; both bars overlay it. Mutation controls are disabled for read-only
editors; Find remains available. Disabled editors disable all editing controls.
Each editor scopes its editing controls and dialogs by the caller-supplied ID.
Toolbar and dialog edits update the borrowed buffer and `changed` result before
`draw` returns. Source view belongs to the component. Save and save feedback remain host-owned.
The host supplies saved state; the component never infers persistence.

## Source view and toolbar visibility

Source edits preserve raw spelling and share Undo/Redo with formatted edits.
Changing views maps selection without adding a history entry. Formatted edits
may normalize Markdown through the existing serializer. Source formatting with
an empty selection inserts paired delimiters and puts the caret between them.

Auto-hide fades the toolbar without reserving document space. Moving the pointer out hides its controls; moving back into the strip reveals them. The visible Hide control disables
auto-hide. Selection and movement over document text do not reveal the toolbar.

Auto-hide keeps an open block menu or Link popover available while the pointer
moves into it. Once closed, visibility follows the pointer again. Typing alone
does not change toolbar visibility.

The status bar fades with the toolbar when auto-hide is enabled. Its hidden area
does not intercept document pointer input. A status bar without a toolbar stays visible.

Changing AutoHide mode animates the document top inset only at scroll top.
Away from the top, the inset and visible content position stay unchanged.
Pointer-driven overlay visibility still leaves document positions unchanged.
The animation follows CUI reduced-motion settings.

The right-side Copy control copies the full current Markdown source in either
view, independent of selection. It uses CUI copy-button checkmark feedback.
