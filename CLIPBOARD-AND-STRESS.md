# Clipboard and native document repair - 2026-12-03

## Clipboard

Formatted Copy/Cut previously exported visible text. Formatting survived only
when the receiving editor retained its own matching copy metadata. Unknown
clipboard text was inserted literally, causing Markdown delimiters to become
escaped on source serialization. This reproduced in a native Cocoa fixture.

Selection Copy/Cut now exports Markdown, as the Copy Markdown tool does.
Formatted Paste parses portable Markdown. Source Paste inserts actual clipboard
bytes directly, without escaping, normalization or added separators. Existing
same-instance metadata still preserves selection attributes and quote recovery.
Inline paste retains surrounding whitespace. Oversized external paste is
refused before parsing. Empty selection Copy/Cut and the disabled empty-document
Copy Markdown tool retain the clipboard. Paste never writes the clipboard.

Before the repair, new cross-instance tests had 29 failures. The final dispatch
suite has 313 checks across native and WebAssembly, including reversed/partial
selections, Copy/Cut/tool exports, source/formatted destinations, Unicode, CRLF,
links/code, escaped literals, empty clipboard, refused edits, and Undo/Redo.
The last focused result is in `builds/clipboard-empty-check.log` and the matching
WebAssembly result in `builds/clipboard-web-final-check.log`.

The optional Cocoa fixture uses separate copying processes and real Copy/Cut/
Paste keys. Ten Copy/Cut paths cover both destination views, repeated Paste,
and switching views. Each asserts exact source and unchanged NSPasteboard text
and changeCount. Existing clipboard formats are preserved/restored; observed
external changes stop the checks. Log: `builds/clipboard-native-check.log`.

The reported native clipboard disappearance and source-view escaping were not
reproduced. Native getters, repeated paste, stale metadata and cross-process
probes retained clipboard contents. Headless Chromium uses a virtual clipboard,
so browser checks cannot establish physical browser-to-macOS pasteboard behavior.
Do not claim that an unobserved clipboard-loss cause has been repaired.

## Native lifetime crash and stress

A native app probe submitted the editor canvas, issued New, and ended the
frame. It crashed with SIGSEGV because `MdApp.poll` released the editor while
CUI still retained the submitted canvas handle. Moving replacement to the
start of `MdApp.draw` keeps that editor alive until the submitted frame ends.
The same probe then passed. Document replacement also requests input
reconciliation and focuses the new canvas after its UI identity is established.
Typing queued immediately after toolbar New then reaches the new document.
That case failed before the focus/reconciliation change and now passes.
No additional retirement queue or CUI API was added.
Evidence: `builds/replacement-probe/{current-frame,fixed}.log`.

The optional stress fixture now covers that sequence, asynchronous app Open,
model/source/visible limits, distinct-link limits, GL rendering in both views,
scrolling, edits, Undo/Redo, and transactional refusals. The final native run
passed 776 checks, including 20 repository Markdown files. Source sizes ranged
from 417 to 87,627 bytes. The largest plan exceeded the visible-text limit and
was refused while retaining the prior document. Log: `builds/stress-final.log`.
The synthetic cases include long paragraphs, many lines, Unicode, dense markup,
nested lists and exact boundaries. The original fixture had a teardown error;
final evidence flushes its borrowed canvas before disposing the fixture editor.

Limits remain 65,535 visible UTF-8 bytes, 262,143 source bytes, and 4,095 link
entries. The lifecycle bug needs no large file to reproduce. These results do
not establish that every native crash previously reported has the same cause.

## Commands and remaining design work

`make -C md-editor check check-windows web-check` runs existing functional checks.
`check-clipboard` and `stress` are optional focused native targets. They add no
publication gate or recurring precommit requirement.

See [Markdown coverage](MARKDOWN-COVERAGE.md) for the separate read-only audit.
Tables currently remain literal source. The next design decision is rendered
tables with source editing versus in-place editable cells. Footnotes and alerts
also have semantic-preservation gaps after formatted edits; this repair does
not add their rendering or change the parser architecture.

A fresh Chromium run passed the browser clipboard event bridge: external
Markdown, selection Copy, Copy Markdown, cross-tab Paste, source Paste, Cut,
empty Copy, and repeated Paste. Browser Paste events were supplied with a
DataTransfer; native Cocoa keys were tested separately. Browser fixture
failures caused by unfocused test tabs were corrected by explicitly focusing
each owned test page. Final evidence: `builds/clipboard-browser-final.log`.

The native fixture also exercises a deliberately failed copier and verifies
that its write remains owned for restoration. A child write receipt allows
cleanup to distinguish test writes from later external clipboard changes.

The coverage audit also verified the existing shared `Ui.markdown` renderer
with a table, Setext heading and autolink. It is read-only and cannot replace
the editable view without losing selection and editing. A preview/source mode
is an existing-capability option; editable cells need a separate design.
