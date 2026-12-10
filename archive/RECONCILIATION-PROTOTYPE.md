# Isolated conditional-reconciliation prototype

Date: 2026-11-13.

## Result

The prototype passes **84 functional cases** and **25,200 benchmark batches**
against the installed x2cui package. No package file was changed.

Conditional reconciliation works in the tested sequences and costs less than an
unconditional second pass. However, a control with structural reconciliation
suppressed also passes every sequence. **Withdraw the earlier claim that a
separate reconciliation pass is necessary for these modal-close/text paths.**

The result concerns the installed code editor, toolbar, and dialog. It does not
implement the proposed custom text surface or establish a general routing rule
for arbitrary controls, changing geometry, or disabled/removed targets.

## What was built

- `probes/reconciliation.x`: standalone x2c program with an application-owned
  FIFO, scheduling policies, actual public toolbar and dialog controls, and
  correctness checks.
- `probes/run-reconciliation.sh`: builds with `$HOME/.local/x2c/bin/x2c` and the
  installed package. It does not invoke the rejected application Makefile.
- `probes/summarize-reconciliation.py`: independently checks case counts, pass
  counts, benchmark coverage, and failure totals; produces `summary.json`.

The FIFO copies the complete test batch before dispatch. It delivers each event
through `cui_input_mouse_*`, `cui_input_key`, or `cui_input_text`, followed by a
complete begin/draw/end pass. Button actions come from the real components;
tests do not call those action handlers directly.

The FIFO has explicit test capacities: 128 events and 63 text bytes per event.
It aborts on oversized input instead of truncating it. This is an isolation
harness, not a production queue implementation or native event interceptor.

The document uses the installed code editor as a text-input/focus stand-in.
Bold changes a probe flag; insertion records that flag's value. This verifies
formatting-command order, not rich-text rendering. The modal contains the
installed single-line input, Apply, and Cancel.

Application invalidation is explicit on dialog open/close. The scheduler drains
that invalidation before the next event under the conditional policy. It
retains selection data for focus restoration, never a borrowed callback.
Existing `cui_code_editor_select` supplies the focus request for this stand-in.
It is not a substitute implementation of the proposed generic focus API.

## Policies compared

| Policy | Behavior |
| --- | --- |
| Unconditional | One input pass, then one no-input pass for every event |
| Conditional | One input pass per event; no-input pass only after modal invalidation |
| Suppressed control | One input pass per event; modal invalidation does not cause a no-input pass |

All policies perform a final focus flush if a batch ends with a pending editor
focus request. The installed code-editor setter applies the request on its next
submission. That flush is counted, not hidden as setup. Only Text → Bold needs
it in this matrix under the conditional and suppressed policies.

A reconciliation pass receives no injected event. The probe checks that it
replays neither button actions nor text changes. A four-pass convergence guard
rejects repeated invalidation instead of hanging.

## Coverage

Seven sequences run with both toolbar/editor declaration orders and both
dialog/editor declaration orders, varied independently. The conditional and
unconditional policies give 56 cases; the suppressed control gives another 28.

Each sequence is queued in full before dispatch begins. A click comprises
pointer movement to a measured control rectangle, press, and release. Text is
committed UTF-8 input. Escape press and release are separate events.

| Sequence | Events | Unconditional passes | Conditional passes | Suppressed passes |
| --- | ---: | ---: | ---: | ---: |
| Bold → text | 4 | 8 | 4 | 4 |
| Text → Bold | 4 | 8 | 5 | 5 |
| URL text → Apply → document text | 5 | 10 | 6 | 5 |
| URL text → Cancel → document text | 5 | 10 | 6 | 5 |
| URL text → Escape twice → document text | 6 | 12 | 7 | 6 |
| Open Link → URL text → Apply → document text | 8 | 16 | 10 | 8 |
| Bold → text → Bold → text | 8 | 16 | 8 | 8 |

The installed dialog uses the first Escape to leave a focused text field and
the second to close the modal. The test preserves that behavior. It does not
silently implement a different one-Escape application policy.

Checks cover exact document and URL text, action counts, edit counts, final
focus, cursor and anchor, the Bold state observed at each insertion, no document
mutation under the modal, and no actions or edits during reconciliation.
Final selection is 2..2 after one replacement and 3..3 after two insertions.

The cold-open case does not preopen its actual dialog. Coordinates for its future
Apply button come from a separate sacrificial context with the same layout.
The tested dialog is first registered during the queued Open Link action.
URL typing relies on its real first-open autofocus; no URL click is inserted.

## Concrete conditional trace

Start with `abcd`, selection 1..3, and Link open. The URL input owns focus.
The entire batch is URL text `Z`, pointer move to Apply, press, release, text `X`.

| Step | Result |
| --- | --- |
| URL text input pass | URL becomes `Z`; document remains `abcd` |
| Move and press passes | Document and selection remain unchanged |
| Apply release pass | Apply runs once, closes Link, requests editor selection/focus, and marks interaction stale |
| One reconciliation pass | Link is absent; public code-editor selection request applies; document owns focus |
| Document text input pass | Document becomes `aXd`; cursor and anchor are 2; URL remains `Z` |

The same trace passes with dialog construction before or after the document,
and with the toolbar before or after it.

In the suppressed control, the reconciliation row is omitted. Before the next
input pass, the probe submits the pending public selection request. The code
editor applies it during its own submission, before processing `X`. The final
state is still correct.

This behavior is consistent with the pinned base source already inspected:
`src/cui_editor.c:567–571` stores the selection request; `630–635` applies it and
sets focus; `1263–1265` checks that focus before key/text processing. These are
original archive-member references, not proof that every installed instruction
matches unpatched base source. The running public-API probe supplies the
installed-binary observation.

This explains the control result without claiming that the proposed custom
surface already has equivalent behavior. In particular, the earlier proposal
reserved an input owner from previous layout/focus before current construction.
That is different from the installed widget resolving a pending request during
submission. Do not import the earlier reservation rule without testing it.

## Measured cost

Host: macOS 15.7.9, arm64. Viewport: 1040 × 820 logical points, scale 1.
Reduced motion is enabled, and pass dt is zero to isolate scheduling from
animation. This does not validate modal animations or native frame timing.

Each benchmark mode/scenario has seven trials. Each trial contains 100 fresh
batches for each of four declaration-order combinations: 400 batches per trial.
Mode order rotates across trials. Each reported number is the median of seven
trial means. There are 2,800 batches per table row, 25,200 in total.

Timing surrounds queue draining, input injection, UI construction, layout, and
draw-data generation. It excludes fixture construction, queue setup, checks,
software rasterization, native presentation, and OS event collection. The
cold-open modal initialization inside the batch is included. Fixture setup and
sacrificial geometry contexts are excluded equally for all policies.

| Sequence | Policy | Passes/batch | Process CPU µs/batch | Wall µs/batch |
| --- | --- | ---: | ---: | ---: |
| Bold → text | Unconditional | 8 | 20.192 | 20.625 |
| Bold → text | Conditional | 4 | 12.457 | 12.883 |
| Bold → text | Suppressed | 4 | 12.225 | 12.545 |
| URL text → Apply → document text | Unconditional | 10 | 38.017 | 38.930 |
| URL text → Apply → document text | Conditional | 6 | 25.988 | 26.632 |
| URL text → Apply → document text | Suppressed | 5 | 22.950 | 23.620 |
| Open Link → URL text → Apply → document text | Unconditional | 16 | 71.985 | 72.608 |
| Open Link → URL text → Apply → document text | Conditional | 10 | 57.330 | 59.615 |
| Open Link → URL text → Apply → document text | Suppressed | 8 | 49.778 | 50.255 |

These are small, fixed-height editor workloads. They do not estimate the finished
Markdown editor's cost or native input-to-visible latency. The minor difference
between the two four-pass Bold rows is measurement variation, not evidence of
a useful difference between their identical pass schedules.

## Reproduce and inspect

From the project root:

```sh
sh md-edit/archive/probes/run-reconciliation.sh
sh md-edit/archive/probes/run-reconciliation.sh --trace
sh md-edit/archive/probes/run-reconciliation.sh --no-reconcile
sh md-edit/archive/probes/run-reconciliation.sh --bench
python3 md-edit/archive/probes/summarize-reconciliation.py
```

All generated products and caches stay under `md-edit/builds/reconciliation-probe/`.

- `results.csv`: 56 conditional/unconditional case results.
- `trace.csv`: event-pass and reconciliation-pass state traces.
- `no-reconcile.csv`: 28 suppressed-control case results.
- `benchmark.csv`: 252 trial/order/mode records, each covering 100 batches.
- `summary.json`: validated median costs and trial ranges.
- `build.log`: installed-toolchain build output.
- `package-before.json`, `package-after.json`: matching installed-package hashes.

Exploratory failures were retained in `initial-results.csv`. They exposed stale
saved selection in the first probe, the dialog's two-Escape behavior, and a
prewarmed autofocus fixture. The final tests correct those fixtures and assert
selection explicitly. `negative.csv` records an intentionally challenged
assumption: suppressing reconciliation did not lose Apply-following text.
The current suppressed control expects and verifies its actual successful result.

## Conclusion and limits

The isolated conditional scheduler is executable and tested. Its additional
passes are measurable, but the complete tested matrix also succeeds without
structural reconciliation. For these installed-widget paths, prefer one input
pass per event plus a final focus flush only when needed. Do not add mandatory
modal reconciliation based solely on the previous source-level inference.

Still untested: a custom text-input surface, generic focus ownership, dynamic
removal/disablement, reflow-driven outer geometry changes, toolbar overflow,
scroll/capture invalidation, native event interception, animation, and native
presentation. The standalone `md-edit` editor is still not rebuilt or delivered.
No private implementation was copied into the prototype, no supplementary
native library was built, and no installed package was changed.
