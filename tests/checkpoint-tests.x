import "x2cui" with Ui, Offscreen;
import "md_edit" with MdEditor, MdDocument, MdStyle, MdEditorResult, MdEditorOptions, MdReviewEdit;

static int checks, failures;

static void expect(bool condition, const char *label) {
  checks++;
  if (!condition) {
    failures++;
    fprintf(stderr, "Checkpoint FAIL: %s\n", label);
  }
}

static double now_ms(void) {
  struct timespec time;
  timespec_get(&time, TIME_UTC);
  return time.tv_sec * 1000.0 + time.tv_nsec / 1000000.0;
}

static bool equal_style(MdStyle a, MdStyle b) =>
  a.marks == b.marks && a.kind == b.kind && a.depth == b.depth &&
  a.link == b.link && a.info == b.info;

static bool equal_document(MdDocument a, MdDocument b) {
  if (a.content.length != b.content.length || a.source.length != b.source.length ||
      strcmp(a.content.text, b.content.text) || strcmp(a.source.text, b.source.text) ||
      a.cursor != b.cursor || a.anchor != b.anchor ||
      a.source.cursor != b.source.cursor || a.source.anchor != b.source.anchor ||
      a.history.at != b.history.at || a.history.count != b.history.count ||
      a.history.bytes != b.history.bytes || !equal_style(a.typing, b.typing) ||
      a.content.link_count != b.content.link_count ||
      a.source.mapped_length != b.source.mapped_length) return false;
  for (int i = 0; i <= a.content.length; i++)
    if (!equal_style(a.content.style[i], b.content.style[i])) return false;
  for (int i = 1; i <= a.content.link_count; i++) {
    const char *left = a.content.links[i], *right = b.content.links[i];
    if ((left || right) && (!left || !right || strcmp(left, right))) return false;
  }
  for (int i = 0; i <= a.source.mapped_length; i++)
    if (a.source.boundaries[i].start != b.source.boundaries[i].start ||
        a.source.boundaries[i].end != b.source.boundaries[i].end) return false;
  return !memcmp(a.source.syntax, b.source.syntax, a.source.length);
}

static MdEditor mixed_fixture(void) {
  MdEditor editor = MdEditor.new();
  MdDocument d = editor.document;
  d.load("##  Heading ##\n\n_é_ and [link](https://example.test/kept)\n");
  int link = strstr(d.source.text, "[link]") - d.source.text;
  d.source_replace(link, d.source.length - 1, "", 0, false);
  d.select(d.content.length, d.content.length);
  d.format(1);
  d.newline();
  d.undo(false);
  int accent = strstr(d.source.text, "é") - d.source.text;
  d.source_select(accent + 2, accent);
  editor.source_view = true;
  return editor;
}

static MdEditor budget_fixture(void) {
  MdEditor editor = MdEditor.new();
  MdDocument d = editor.document;
  char *text = xmalloc(60001);
  defer xfree(text);
  memset(text, 'x', 60000); text[60000] = 0;
  d.load(String.new(text));
  for (int i = 0; i < 160; i++) {
    memset(text, i % 2 ? 'b' : 'a', 60000);
    if (!d.replace(0, d.content.length, text, 60000, false)) abort();
  }
  d.undo(false);
  return editor;
}

static void walk(MdDocument a, MdDocument b, bool redo) {
  bool same = true;
  while (redo ? a.history.at < a.history.count : a.history.at > 0) {
    a.undo(redo);
    b.undo(redo);
    if (!equal_document(a, b)) { same = false; break; }
  }
  expect(same, redo ? "every Redo step matches" : "every Undo step matches");
}

static void round_trip(MdEditor control, Block encoded, bool draw, const char *label) {
  MdEditor restored = auto MdEditor.new();
  size_t capacity = control.document.source.length + 1;
  char *host = xcalloc(capacity, 1);
  defer xfree(host);
  double start = now_ms();
  bool loaded = restored.load_checkpoint(encoded.bytes, encoded.len(), host, capacity);
  double elapsed = now_ms() - start;
  expect(loaded, label);
  if (!loaded) return;
  printf("%s: %zu encoded bytes, %zu retained history bytes, %d transactions, decode %.1f ms\n",
    label, encoded.len(), restored.document.history.bytes, restored.document.history.count, elapsed);
  expect(!strcmp(host, control.document.source.text), "host buffer has exact Markdown");
  expect(restored.source_view == control.source_view, "active view survives");
  expect(equal_document(control.document, restored.document), "initial editor state matches");
  if (draw) {
    Offscreen screen = auto Offscreen.open(640, 480);
    screen.begin();
    MdEditorResult result = restored.draw(screen.ui(), "checkpoint", host, capacity, (MdEditorOptions){0});
    screen.end();
    int at = control.document.history.at;
    expect(result.can_undo == (at > 0) && result.can_redo == (at < control.document.history.count) &&
      !result.changed &&
      equal_document(control.document, restored.document), "first draw preserves restored state");
  }
  walk(control.document, restored.document, false);
  walk(control.document, restored.document, true);
  walk(control.document, restored.document, false);
}

static void rejects_bad_record(Block encoded) {
  MdEditor editor = auto MdEditor.new();
  editor.document.load("keep this");
  char host[128] = "keep this";
  expect(!editor.load_checkpoint(encoded.bytes, encoded.len() - 1, host, sizeof host),
    "truncated checkpoint is refused");
  unsigned char *bytes = encoded.bytes;
  bytes[3] = '2';
  expect(!editor.load_checkpoint(encoded.bytes, encoded.len(), host, sizeof host),
    "unknown checkpoint version is refused");
  bytes[3] = '1';
  bytes[8] ^= 1;
  expect(!editor.load_checkpoint(encoded.bytes, encoded.len(), host, sizeof host),
    "damaged checkpoint is refused");
  bytes[8] ^= 1;
  expect(!strcmp(host, "keep this") && !strcmp(editor.document.source.text, "keep this"),
    "refusal leaves the current editor and host buffer unchanged");
}

static void branch_fixture(void) {
  MdEditor original = auto MdEditor.new();
  MdDocument d = original.document;
  d.load("x\n");
  d.source_replace(0, 1, "discarded", 9, false);
  d.undo(false);
  d.select(1, 1);
  d.format(1);
  expect(d.typing.marks == 1 && !strcmp(d.source.text, "x\n"),
    "typing state changes while Markdown stays the same");
  d.newline();
  expect(d.content.length == 2 && !strcmp(d.source.text, "x\n") &&
    d.history.count == 2 && d.history.at == 2, "branch ends at an unsaved visible-model-only change");
  Block encoded = auto Block.new(1);
  original.encode_checkpoint(encoded);
  round_trip(original, encoded, false, "typing and trailing paragraph");
}

static void review_fixture(void) {
  Offscreen screen = auto Offscreen.open(640, 480);
  MdEditor editor = auto MdEditor.new();
  MdDocument d = editor.document;
  char host[128] = "teh [link](u)\n";
  screen.begin();
  editor.draw(screen.ui(), "review", host, sizeof host, (MdEditorOptions){0});
  screen.end();
  d.select(d.content.length, d.content.length);
  d.newline();
  d.format(1);
  MdReviewEdit edit = {.id = 1, .revision = d.revision, .start = 0,
    .removed = 3, .expected = "teh", .inserted = 5, .replacement = "their"};
  screen.begin();
  MdEditorResult result = editor.draw(screen.ui(), "review", host, sizeof host,
    (MdEditorOptions){.review_edit = &edit});
  screen.end();
  expect(result.review_outcome == <applied> && d.history.count == 3 &&
    !strcmp(host, "their [link](u)\n"), "review after typing style change");
  Block encoded = auto Block.new(1);
  editor.encode_checkpoint(encoded);
  round_trip(editor, encoded, true, "correction with trailing paragraph and link");
}

int main(int argc, char **argv) {
  Pool.open();
  defer Pool.close();
  MdEditor control = auto mixed_fixture();
  expect(!strstr(control.document.source.text, "example.test") &&
    control.document.history.at > 0 && control.document.history.at < control.document.history.count &&
    control.document.source.anchor == control.document.source.cursor + 2,
    "mixed fixture has a deleted link, Redo, and a reversed UTF-8 selection");
  Block encoded = auto Block.new(1);
  if (argc == 3 && !strcmp(argv[1], "--read")) {
    FILE *stream = fopen(argv[2], "rb");
    if (!stream) return 2;
    char chunk[4096];
    size_t size;
    while ((size = fread(chunk, 1, sizeof chunk, stream))) encoded.append(chunk, size);
    bool ok = !ferror(stream);
    if (fclose(stream) || !ok) return 2;
    round_trip(control, encoded, true, "cross-target fixture");
  } else if (argc == 1 || (argc == 3 && !strcmp(argv[1], "--write"))) {
    MdEditor original = mixed_fixture();
    original.encode_checkpoint(encoded);
    original.close();
    round_trip(control, encoded, true, "mixed editing");
    expect(strstr(control.document.source.text, "[link](https://example.test/kept)") != NULL,
      "undo reaches the exact original link spelling");
    rejects_bad_record(encoded);
    if (argc == 3) {
      FILE *stream = fopen(argv[2], "wb");
      if (!stream) return 2;
      bool ok = fwrite(encoded.bytes, 1, encoded.len(), stream) == encoded.len();
      if (fclose(stream) || !ok) return 2;
    }
    if (argc == 1) {
      branch_fixture();
      review_fixture();
      MdEditor large = auto budget_fixture();
      Block large_record = auto Block.new(1);
      double start = now_ms();
      large.encode_checkpoint(large_record);
      printf("Near-budget history encode: %.1f ms\n", now_ms() - start);
      // The original here is also the control. Run both histories in parallel.
      round_trip(large, large_record, false, "near-budget history");
      expect(large.document.content.text[0] != 'x',
        "the retained history stops after the original saved state");
    }
  } else return 2;
  printf("Checkpoint: %d checks, %d failures\n", checks, failures);
  return failures != 0;
}
