# MDEditor Markdown coverage audit - 2026-12-03

Read-only audit of the hand-written parser/renderer. The audit made no
implementation changes. The isolated package and 24 feature
samples are in `builds/coverage-probe`; `coverage.txt` records load, styles, exact
source, canonical export, and visible text. `table-current.png` verifies rendering.

## Verdict

Tables load and survive as literal source, but do not render as cells. The
parser is custom x2c code, not MD4C/CommonMark. The current editable model has
paragraph, heading, list, quote, code-fence, rule, task and raw block kinds;
there is no table/cell/image/document-AST model.

| Feature | Formatted view/editing | Source preservation |
|---|---|---|
| ATX headings H1-H6, bold/italic, code spans | Rendered and editable | Exact until formatted edit; then canonical Markdown |
| Bullets, ordered lists, bounded nesting | Rendered/editable | Ordinal metadata retained; not a complete CommonMark list audit |
| Task checkboxes | Rendered/editable | Supported |
| Simple block quotes, thematic rules | Rendered/editable | Supported |
| Fenced code | Rendered/editable, generic lexical tint | Fence info stored; no Mermaid rendering or language-specific parser |
| Inline links without titles | Rendered and link metadata editable | Supported |
| Double-tilde strikethrough | Rendered/editable | Supported; single-tilde sample remains literal |
| Tables | Literal MD_RAW text, including pipes and ** inside cells** | Probe export exactly matched input |
| Images, raw HTML, reference links, link titles | Literal MD_RAW text; not rendered/resolved | Probe export exactly matched input |
| Setext headings, indented code, nested quotes | Literal MD_RAW rather than semantic block | Probe export exactly matched input |
| Hard-break spellings | Raw line rather than dedicated hard-break model | Source preserved in probe |
| Angle autolinks | Literal MD_RAW | Source preserved |
| Bare URLs | Plain text, no link ID | Source initially exact; canonical output may normalize whitespace |
| Entities | Numeric + six named entities supported | Unknown named entities make the line raw |
| Footnotes | Reference is ordinary text; definition raw | Formatted edit escapes reference brackets; semantics change |
| GitHub alerts | Ordinary quote, no callout | Formatted edit escapes [!NOTE]; semantics change |
| Math | Plain text/ordinary inline Markdown, no typesetting | Simple sample retained; no general TeX fidelity guarantee |
| Mermaid | Ordinary fenced code | Source retained, no diagram |

The current source buffer preserves every accepted input byte immediately after
load. That is different from preserving its meaning after formatted editing:
MdDocument.refresh_source serializes the entire visible model on formatted
edits. Footnote and alert probes demonstrate that unsupported constructs are
not all protected by raw fallback.

Concrete probe examples:
- `word[^n]` canonical export becomes `word\[^n\]`; after editing the note,
  that escaping appears in source.text too.
- `> [!NOTE]` becomes `> \[\!NOTE\]`, followed by a separated quote paragraph.
- Table cell `**two**` remains visible with its asterisks, not bold table text.

## Source evidence

- `packages/md_edit/src/markdown.x`: `raw_line`, `read_inline`, `read_entity`,
  and `read_line` define recognition and literal fallback.
- `packages/md_edit/src/document.x`: `MdStyle` defines the flat block/style
  representation; `refresh_source` serializes formatted edits.
- `packages/md_edit/src/formatted-view.x`: raw lines use ordinary text layout.
- `md-editor/model-tests.x`: `check_import` and raw block cases verify source
  preservation for tables/images, indented code, Setext and nested quotes.

## Expansion options

1. First establish a coverage corpus and preserve unsupported syntax through
   unrelated formatted edits. This prevents footnote/alert degradation without
   claiming rendering support. Continue to distinguish exact source, semantic
   render, editable structure, and export fidelity in tests.
2. Make GFM tables the next explicit feature. Parse header/delimiter/body rows,
   cell spans and column alignments. Decide between rendered preview with source
   editing and true in-place cell editing before implementation.
3. Add smaller CommonMark gaps using existing visual models: Setext headings,
   indented code, reference links/titles and autolinks. Each still needs source
   mapping and canonical-export tests; nested quotes need actual nesting rules.
4. Add images separately: loading policy, paths relative to the opened document,
   browser persistence/origin constraints, size/failure placeholders and caching
   are application/component contracts. CUI has PNG/JPEG image primitives, not
   an automatic Markdown resource resolver.
5. Footnotes, math, Mermaid and callouts are separate extensions. Select needed
   features rather than labeling all GitHub behavior as GFM compliance.

## Table feasibility and shared APIs

The installed `Ui.markdown(id, text, ...)` already renders pipe tables through
CUI's table controls. Its header also documents Setext headings, indented code,
autolinks, nested lists, task boxes, and image URLs shown as links. The
`builds/coverage-probe/shared-markdown.png` probe verifies actual table layout,
bold cell text, a Setext heading and an autolink using that shared API.

This is a read-only view: its text is not selectable or editable. It reports
link activation and task source offsets, not document-wide caret or selection
positions. It parses every frame. Its current implementation displays at most
32 table columns and nests containers at most 12 deep. Those are explicit
limitations to validate before adopting it for arbitrary documents.

A separate shared preview plus source editing is the shortest existing-capability
option. Integrating rendered table blocks into the current editable canvas is a
separate layout/source-mapping design. Replacing the editable document with
`Ui.markdown` would lose its text selection and editing behavior.

CUI/x2cui also exposes lower-level table/row/cell APIs. These do not themselves
parse Markdown or integrate cells into MDEditor's document-wide caret map,
selection, Undo, source offsets or clipboard model.

For in-place tables, a table-specific layout must produce caret positions for
cell text, support wrapping/horizontal overflow, and define arrows, Tab,
Enter, row/column operations, multiline selection and cell/row copy semantics.
The parser/exporter must handle escaped pipes, code spans containing pipes,
empty cells, alignment colons and malformed delimiters. The component should
own that model and behavior; no new CUI API is demonstrated as necessary yet.

A conforming parser library could replace or supplement syntax recognition
if broad CommonMark/GFM compliance becomes the goal. It would not provide
MDEditor's cell editing, source preservation or clipboard semantics by itself.
The current package has no Markdown parser dependency.

Primary specifications:
- CommonMark: https://spec.commonmark.org/current/
- GFM (tables/tasks/strike/autolinks): https://github.github.com/gfm/

Scope limits: 24 representative feature samples, two formatted-edit fidelity
probes, existing test/source inspection and one table render. This is not a
full CommonMark/GFM conformance run, and no implementation was authorized.

## Scope before implementation

The editable document currently paints through a single canvas and maps source bytes to
caret positions. CUI's table/row/cell primitives are useful shared capabilities,
but cannot simply replace text painting inside that canvas. Table layout,
source mapping, selection, and cell navigation need a deliberate integration.

There are two useful table scopes to compare before coding:

- Render GFM tables and edit their source. This provides aligned columns and
  useful reading while preserving the existing source representation. Decide
  how clicks, selection, copy, and transitions into source view work first.
- Edit cells in formatted view. This also needs two-dimensional caret and range
  behavior, Tab/Shift-Tab, row/column commands, Undo grouping, serialization,
  clipboard interchange, narrow-window overflow, and large-table limits.

Continue the custom parser incrementally, or assess a conforming parser such
as MD4C as a separate architectural choice. A parser library can improve
recognition and spec coverage; it does not provide those editing behaviors.
Measure source-position fidelity, extension handling, build/package costs,
and performance on this repository's documents before changing the parser.

A first coverage milestone should distinguish rendering, editable structure,
and preservation after unrelated formatted edits. Loading an extension's exact
bytes alone is insufficient evidence that editing preserves its meaning.
Tables and new Markdown extensions remain unimplemented by this repair.
