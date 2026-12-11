// Optional focused checks for the actual retained-history memory budget.
import "md_edit" with MdDocument, MdUndoEdit, MD_HISTORY_BYTES, MD_SOURCE_CAP;

static int checks, failures;
static void expect(bool value, const char *name) {
  checks++;
  if (value) return;
  failures++;
  fprintf(stderr, "Undo FAIL: %s\n", name);
}

static void budget_and_branch(void) {
  MdDocument d = auto MdDocument.new();
  char *text = xmalloc(60001);
  defer xfree(text);
  memset(text, 'x', 60000); text[60000] = 0;
  d.load(String.new(text));
  bool accepted = true, bounded = true;
  for (int i = 0; i < 160; i++) {
    memset(text, i % 2 ? 'b' : 'a', 60000);
    accepted = d.replace(0, d.content.length, text, 60000, false) && accepted;
    bounded = d.history.bytes <= MD_HISTORY_BYTES && bounded;
  }
  expect(accepted && bounded, "all replacements fit the 128 MiB retained budget");
  int count = d.history.count;
  expect(count > 47 && count < 160, "only bytes trigger eviction, not the old step limit");
  size_t bytes = 0;
  int records = 0;
  for (MdUndoEdit edit = d.history.first; edit; edit = edit.next) { bytes += edit.bytes; records++; }
  expect(bytes == d.history.bytes && records == count, "budget includes every retained record");
  printf("Undo budget: %d retained transactions, %zu / %d bytes\n", count, bytes, MD_HISTORY_BYTES);
  for (int i = 0; i < count; i++) d.undo(false);
  char expected = (160 - count - 1) % 2 ? 'b' : 'a';
  expect(d.history.at == 0 && d.content.length == 60000 && d.content.text[0] == expected,
    "Undo stops at the oldest retained state after eviction");
  d.undo(false);
  expect(d.history.at == 0 && d.content.text[0] == expected, "extra Undo preserves the boundary");
  for (int i = 0; i < count; i++) d.undo(true);
  expect(d.history.at == count && d.content.text[0] == 'b', "Redo restores every retained transaction");
  for (int i = 0; i < count; i++) d.undo(false);
  d.replace(0, d.content.length, "branch", 6, false);
  expect(d.history.count == 1 && d.history.at == 1 && d.history.bytes < bytes,
    "a new branch releases all abandoned Redo allocation");
  d.load("fresh");
  expect(!d.history.count && !d.history.bytes && !d.history.first,
    "Open clears history and its byte accounting");
}

static void serialized_limit(void) {
  MdDocument d = auto MdDocument.new();
  d.load("x x x");
  // Two links fit. The third crosses the limit once the link markup is added.
  String url = "u".repeat(MD_SOURCE_CAP / 3);
  d.select(0, 1); d.set_link(url);
  d.select(2, 3); d.set_link(url);
  String source = String.new(d.source.text);
  int count = d.history.count;
  unsigned revision = d.revision;
  d.select(4, 5); d.set_link(url);
  expect(d.refused && d.limit.kind == <source>, "formatted serialization refuses an oversized source");
  expect(!strcmp(d.source.text, source) && !strcmp(d.content.text, "x x x") &&
    !d.content.style[4].link && d.anchor == 4 && d.cursor == 5,
    "refusal restores exact source, styles and selection");
  expect(d.history.count == count && d.revision == revision && !d.edit.data,
    "refusal preserves history and releases the temporary before-image");
  d.undo(false);
  expect(d.content.style[0].link && !d.content.style[2].link,
    "Undo remains usable after a refused transaction");
}

static void independent_models(void) {
  MdDocument d = auto MdDocument.new();
  d.load("x\n");
  d.select(1, 1);
  d.format(1);
  expect(!strcmp(d.source.text, "x\n") && d.typing.marks == 1,
    "typing-style transaction needs no source change");
  d.undo(false);
  expect(!d.typing.marks, "Undo restores typing style independently of source");
  d.undo(true);
  expect(d.typing.marks == 1, "Redo restores typing-only state");
  d.load("x\n"); d.select(1, 1); d.newline();
  expect(d.content.length == 2 && !strcmp(d.source.text, "x\n"),
    "empty trailing paragraph can differ from the reparsed source");
  d.undo(false);
  expect(d.content.length == 1, "Undo restores the original visible model");
  d.undo(true);
  expect(d.content.length == 2, "Redo preserves the empty trailing paragraph");
  String original = "##  Heading ##\n\n_word_\n";
  d.load(original);
  int word = strstr(d.content.text, "word") - d.content.text;
  d.select(word + 4, word); d.format(1);
  String changed = String.new(d.source.text);
  expect(strcmp(changed, original) && d.content.style[word].marks == 3,
    "formatted edit canonicalizes a separate source range");
  d.undo(false);
  expect(!strcmp(d.source.text, original) && d.anchor == word + 4 && d.cursor == word &&
    d.content.style[word].marks == 2, "Undo restores exact spelling, style and reversed selection");
  d.undo(true);
  expect(!strcmp(d.source.text, changed) && d.content.style[word].marks == 3,
    "Redo restores independently positioned source and visible changes");
}

int main(void) {
  Pool.open();
  defer Pool.close();
  budget_and_branch();
  serialized_limit();
  independent_models();
  printf("Undo: %d checks, %d failures\n", checks, failures);
  return failures != 0;
}
