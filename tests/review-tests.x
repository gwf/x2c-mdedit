// Exercise approved literal edits at the host buffer boundary, without review UI.
import "x2cui" with Offscreen;
import "md_edit" with MdDocument, MdEditor, MdEditorOptions, MdEditorResult,
  MdReviewEdit, MD_BOLD, MD_ITALIC;

static int checks, failures;
static void expect(bool condition, const char *label) {
  checks++;
  if (condition) return;
  fprintf(stderr, "Review FAIL: %s\n", label);
  failures++;
}

static MdReviewEdit correction(MdDocument d, int start, const char *old, const char *text) =>
  (MdReviewEdit){.id = 42, .revision = d.revision, .start = start, .removed = strlen(old),
    .inserted = strlen(text), .expected = old, .replacement = text};

static MdEditorResult draw(Offscreen screen, MdEditor e, char *text, size_t capacity,
                           const MdReviewEdit *edit, bool read_only, bool disabled) {
  screen.begin();
  MdEditorResult result = e.draw(screen.ui(), "note", text, capacity,
    (MdEditorOptions){.review_edit = edit, .read_only = read_only, .disabled = disabled});
  screen.end();
  return result;
}

static void spelling(Offscreen screen, bool source) {
  char text[128] = "##  Title ##\n\nA _teh_ dog.\n";
  MdEditor e = auto MdEditor.new();
  MdDocument d = e.document;
  draw(screen, e, text, sizeof text, NULL, false, false);
  e.set_source_view(source);
  d.source_select(20, 17);
  int at = d.cursor;
  MdReviewEdit edit = correction(d, 17, "teh", "the");
  MdEditorResult result = draw(screen, e, text, sizeof text, &edit, false, false);
  expect(result.changed && !result.refused && result.review_id == 42 &&
    result.review_outcome == <applied> && d.history.count == 1 &&
    !strcmp(text, "##  Title ##\n\nA _the_ dog.\n") && d.content.style[at].marks == MD_ITALIC,
    "exact source and italic word survive in either view");
  expect(d.cursor == at + 3 && d.anchor == d.cursor && d.source.cursor == 20 &&
    d.source.anchor == 20, "affected reversed selection collapses to replacement end");
  result = draw(screen, e, text, sizeof text, NULL, false, false);
  expect(!result.review_id && !result.review_outcome && !result.changed, "one-shot result");
  e.undo(false);
  draw(screen, e, text, sizeof text, NULL, false, false);
  expect(!strcmp(text, "##  Title ##\n\nA _teh_ dog.\n") && d.anchor == at + 3 &&
    d.cursor == at && d.source.anchor == 20 && d.source.cursor == 17, "Undo restores directed selections");
  e.undo(true);
  draw(screen, e, text, sizeof text, NULL, false, false);
  expect(!strcmp(text, "##  Title ##\n\nA _the_ dog.\n"), "Redo restores correction");
}

static void trailing(Offscreen screen) {
  char text[128] = "teh\n";
  MdEditor e = auto MdEditor.new();
  MdDocument d = e.document;
  draw(screen, e, text, sizeof text, NULL, false, false);
  d.select(3, 3);
  d.newline();
  d.format(MD_BOLD);
  MdReviewEdit edit = correction(d, 0, "teh", "their");
  MdEditorResult result = draw(screen, e, text, sizeof text, &edit, false, false);
  expect(result.review_outcome == <applied> && !strcmp(text, "their\n") &&
    !strcmp(d.content.text, "their\n") && d.source.mapped_length == 5 &&
    d.cursor == 6 && d.source.cursor == 6 && d.typing.marks == MD_BOLD,
    "length change preserves omitted paragraph and independent typing style");
  d.undo(false);
  expect(d.cursor == 4 && d.typing.marks == MD_BOLD && !strcmp(d.content.text, "teh\n"),
    "Undo preserves trailing paragraph");
}

static void selections(Offscreen screen) {
  char text[128] = "teh **teh** café";
  MdEditor e = auto MdEditor.new();
  MdDocument d = e.document;
  draw(screen, e, text, sizeof text, NULL, false, false);
  d.source_select(d.source.length, d.source.length - 5);
  int anchor = d.anchor, cursor = d.cursor;
  MdReviewEdit edit = correction(d, 6, "teh", "their");
  draw(screen, e, text, sizeof text, &edit, false, false);
  expect(!strcmp(text, "teh **their** café") && d.anchor == anchor + 2 &&
    d.cursor == cursor + 2 && d.source.anchor == d.source.length &&
    d.source.cursor == d.source.length - 5, "only the specified occurrence changes");
  d.select(0, 3);
  edit = correction(d, 6, "their", "the");
  draw(screen, e, text, sizeof text, &edit, false, false);
  expect(d.anchor == 0 && d.cursor == 3 && d.source.anchor == 0 && d.source.cursor == 3,
    "earlier selection stays put");
}

static void typing(Offscreen screen) {
  char text[32] = "te";
  MdEditor e = auto MdEditor.new();
  MdDocument d = e.document;
  draw(screen, e, text, sizeof text, NULL, false, false);
  d.source_replace(2, 2, "h", 1, true);
  MdReviewEdit edit = correction(d, 0, "teh", "the");
  draw(screen, e, text, sizeof text, &edit, false, false);
  expect(!strcmp(text, "the") && !d.group.active && d.history.count == 2,
    "correction ends the typing group");
  d.undo(false);
  expect(!strcmp(d.source.text, "teh"), "Undo correction leaves prior typing");
  d.undo(false);
  expect(!strcmp(d.source.text, "te"), "next Undo removes prior typing");
}

static void literal(Offscreen screen, const char *original, const char *word,
                    const char *replacement, const char *expected) {
  char text[256];
  strcpy(text, original);
  MdEditor e = auto MdEditor.new();
  MdDocument d = e.document;
  draw(screen, e, text, sizeof text, NULL, false, false);
  MdReviewEdit edit = correction(d, strstr(text, word) - text, word, replacement);
  MdEditorResult result = draw(screen, e, text, sizeof text, &edit, false, false);
  expect(result.review_outcome == <applied> && !strcmp(text, expected), original);
}

static void refuse(Offscreen screen, MdEditor e, char *text, size_t capacity,
                   MdReviewEdit edit, Symbol reason, const char *label) {
  Block before = auto Block.new(1);
  Block after = auto Block.new(1);
  e.encode_checkpoint(before);
  unsigned revision = e.document.revision;
  MdEditorResult result = draw(screen, e, text, capacity, &edit, false, false);
  e.encode_checkpoint(after);
  expect(!result.changed && result.review_outcome == reason && result.refused == (reason == <limit>) &&
    e.document.revision == revision && !strcmp(text, e.document.source.text) &&
    before.len() == after.len() && !memcmp(before.bytes, after.bytes, before.len()), label);
}

static void refusals(Offscreen screen) {
  char text[256] = "teh café t**eh** `typo` [link](url) &amp; a\\*b\n";
  MdEditor e = auto MdEditor.new();
  MdDocument d = e.document;
  draw(screen, e, text, sizeof text, NULL, false, false);
  d.select(3, 0);
  d.source_replace(0, 3, "old", 3, false);
  d.undo(false);
  MdReviewEdit edit = correction(d, 0, "teh", "their");
  refuse(screen, e, text, strlen(text) + 1, edit, <limit>, "small host retains Redo");
  edit.revision--;
  refuse(screen, e, text, sizeof text, edit, <stale>, "stale revision");
  edit = correction(d, 0, "too", "the");
  refuse(screen, e, text, sizeof text, edit, <stale>, "wrong expected bytes");
  edit = correction(d, 0, "teh", "the");
  edit.inserted = -1;
  refuse(screen, e, text, sizeof text, edit, <invalid>, "negative length");
  edit = correction(d, 0, "teh", "a\0b");
  edit.inserted = 3;
  refuse(screen, e, text, sizeof text, edit, <invalid>, "embedded NUL");
  refuse(screen, e, text, sizeof text, correction(d, 0, "teh", "\xc0\x80"), <invalid>, "invalid UTF-8");
  refuse(screen, e, text, sizeof text, correction(d, 7, "\xc3", "e"), <invalid>, "split UTF-8");
  refuse(screen, e, text, sizeof text, correction(d, 0, "teh", "**the**"), <formatting>, "new markup");
  refuse(screen, e, text, sizeof text, correction(d, 0, "teh", "#"), <formatting>, "new heading");
  const char *excluded[] = {"t**eh", "typo", "url", "&amp;", "a\\*b"};
  for (int i = 0; i < 5; i++) {
    const char *word = excluded[i];
    refuse(screen, e, text, sizeof text, correction(d, strstr(text, word) - text, word, "abc"),
      <formatting>, word);
  }
  edit = correction(d, 0, "teh", "the");
  for (int i = 0; i < 2; i++) {
    MdEditorResult result = draw(screen, e, text, sizeof text, &edit, !i, i);
    expect(result.review_outcome == <blocked> && !result.changed && result.can_redo,
      "access check protects history");
  }
  d.undo(true);
  expect(!strncmp(d.source.text, "old ", 4), "Redo remains usable after refusals");
  strcpy(text, "teh different note");
  edit = correction(d, 0, "teh", "the");
  MdEditorResult result = draw(screen, e, text, sizeof text, &edit, false, false);
  expect(result.review_outcome == <stale> && !strcmp(text, "teh different note") &&
    !d.history.count, "reload before checking the decision");
}

static void marks(Offscreen screen) {
  MdEditor a = auto MdEditor.new();
  MdEditor b = auto MdEditor.new();
  char text[64] = "A **long** label café";
  char other[64] = "B **long** label café";
  draw(screen, a, text, sizeof text, NULL, false, false);
  draw(screen, b, other, sizeof other, NULL, false, false);
  expect(!a.review.marks && !b.review.marks, "no marks allocated by default");
  expect(a.add_review(11, 16, <spelling>) && a.add_review(4, 8, <spelling>) &&
    a.add_review(0, 16, <coedit>) && b.add_review(4, 8, <spelling>),
    "independent hosts accept overlapping and delayed marks");
  expect(a.review_mark(1).kind == <coedit> && a.review_mark(2).visible == 2 &&
    a.review_mark(2).max_end == 16 && a.review_mark(3).finish == 12,
    "source order and prefix maxima survive insertion");
  expect(!a.add_review(2, 4, <spelling>) && !a.add_review(17, 21, <spelling>),
    "reject hidden delimiters and split UTF-8");
  a.set_source_view(true);
  a.dismiss_review(2);
  expect(a.review_count() == 2 && b.review_count() == 1 &&
    a.review_mark(2).start == 11 && a.review_mark(2).visible == 7,
    "switching view and dismissal preserve both projections");
  a.document.source_replace(0, 1, "Z", 1, false);
  expect(!a.review_count() && b.review_count() == 1, "revision invalidates only one host");
}

int main(void) {
  Pool.open();
  defer Pool.close();
  Offscreen screen = auto Offscreen.open(640, 480);
  marks(screen);
  spelling(screen, false);
  spelling(screen, true);
  trailing(screen);
  selections(screen);
  typing(screen);
  literal(screen, "the the guide", " the", "", "the guide");
  literal(screen, "cafe\r\n", "cafe", "café", "café\r\n");
  literal(screen, "A [_cant_](u) &amp; tea.\n", "cant", "can’t", "A [_can’t_](u) &amp; tea.\n");
  refusals(screen);
  printf("Review: %d checks, %d failures\n", checks, failures);
  return failures != 0;
}
