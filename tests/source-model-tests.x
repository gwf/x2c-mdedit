import "md_edit" with MdDocument, MD_BOLD, MD_CAP, MD_ITALIC, MD_SOURCE_CAP;

typedef struct SourceModelCheck {
  int checks, failures;
} SourceModelCheck;
static void SourceModelCheck.expect(
  SourceModelCheck &test, bool ok, String name) {
  test.checks++;
  if (ok) return;
  test.failures++;
  fprintf(stderr, "SOURCE FAIL: %s\n", name);
}

int md_source_model_check(void) {
  SourceModelCheck test = {0};
  MdDocument d = auto MdDocument.new();
  String original = "##  Title ##\n\nA _word_ and &amp; text.\n";
  test.expect(d.load(original), "load source");
  test.expect(!strcmp(d.source.text, original), "exact spelling retained");
  int word = strstr(d.content.text, "word") - d.content.text;
  d.select(word, word + 4);
  test.expect(!strncmp(d.source.text + d.source.anchor, "word", 4) &&
                d.source.cursor - d.source.anchor == 4,
    "formatted selection maps content");
  d.source_select(d.source.cursor, d.source.anchor);
  test.expect(
    d.anchor == word + 4 && d.cursor == word, "reversed selection maps");
  int before = d.history.count;
  d.source_from_selection();
  test.expect(!strcmp(d.source.text, original) && d.history.count == before,
    "view mapping preserves bytes and history");
  d.source_select(d.source.length, d.source.length);
  test.expect(
    d.source_replace(d.source.cursor, d.source.cursor, "**", 2, false),
    "partial delimiter edit");
  test.expect(
    strstr(d.source.text, "\n**") != NULL,
      "partial syntax remains literal source");
  d.undo(false);
  test.expect(!strcmp(d.source.text, original), "source undo exact");
  d.undo(true);
  test.expect(strstr(d.source.text, "\n**") != NULL, "source redo exact");
  d.select(word, word + 4);
  d.format(MD_BOLD);
  test.expect(
    (d.content.style[word].marks & (MD_BOLD | MD_ITALIC))
      == (MD_BOLD | MD_ITALIC) &&
      strcmp(d.source.text, original),
    "formatted command updates source");
  d.undo(false);
  test.expect(strstr(d.source.text, "_word_") != NULL,
    "undo formatted command restores source spelling");
  d.load("# \n");
  test.expect(d.content.length == 0 && d.source_offset(0, false) == 2,
    "empty heading content boundary");
  d.load("a\xc3\xa9\xe4\xb8\xad");
  d.source_select(1, 6);
  test.expect(d.anchor == 1 && d.cursor == 6, "Unicode boundaries map");
  test.expect(
    !d.source_replace(2, 3, "x", 1, false), "split UTF8 source edit refused");
  test.expect(
    !strcmp(d.source.text, "a\xc3\xa9\xe4\xb8\xad"),
      "refusal preserves source");
  d.load("```c\n```\n");
  test.expect(d.content.length == 0 && d.source_offset(0, false) == 5,
    "empty fence content boundary");
  d.load("**a** _b_ &amp; \xc3\xa9");
  test.expect(d.visible_offset(3) == 1 && d.visible_offset(5) == 1,
    "closing delimiters attach to text end");
  int entity = strstr(d.source.text, "&amp;") - d.source.text;
  int amp = strchr(d.content.text, '&') - d.content.text;
  test.expect(
    d.visible_offset(entity) == amp && d.visible_offset(entity + 5) == amp + 1,
    "entity span maps endpoints");
  test.expect(d.source.syntax[0] && !d.source.syntax[2] && d.source.syntax[3],
    "source syntax mask distinguishes markers");
  test.check_serialized_selection(d);
  d.load("x");
  d.source_select(1, 1);
  d.source_replace(1, 1, "a", 1, true);
  d.source_replace(2, 2, "b", 1, true);
  d.undo(false);
  test.expect(!strcmp(d.source.text, "x"), "adjacent source typing groups");
  d.undo(true);
  test.expect(!strcmp(d.source.text, "xab") && d.source.cursor == 3,
    "source typing redo restores caret");
  char *large = xmalloc(MD_CAP);
  defer xfree(large);
  memset(large, 'x', MD_CAP - 1);
  large[MD_CAP - 1] = 0;
  test.expect(d.load(String.new(large)), "source capacity baseline");
  d.source_select(3, 1);
  int history = d.history.count;
  test.expect(!d.source_replace(MD_CAP - 1, MD_CAP - 1, "x", 1, false) &&
    d.history.count == history && d.source.anchor == 3 &&
    d.source.cursor == 1 && !strcmp(d.source.text, large),
    "source capacity refusal preserves source, selection, and history");
  char *escaped = xmalloc(80001);
  defer xfree(escaped);
  for (int i = 0; i < 40000; i++) {
    escaped[2 * i] = '\\';
    escaped[2 * i + 1] = '*';
  }
  escaped[80000] = 0;
  test.expect(d.load(String.new(escaped)) && d.content.length == 40000 &&
    d.source.length == 80000,
    "source can exceed visible capacity through syntax");
  test.expect(
    d.source_replace(80000, 80000, "x", 1, false) && d.content.length == 40001,
    "large source remains editable");
  test.check_reclaimed_links(d);
  printf("Source model: %d checks, %d failures\n", test.checks, test.failures);
  return test.failures ? 1 : 0;
}

static void SourceModelCheck.check_serialized_selection(
  SourceModelCheck &test, MdDocument d) {
  String original = "##  Title ##\n\nA **bold** [l\\*](u\\(v\\)) and &amp;.";
  String edited = "## Note\nA **bold** [l\\*](u\\(v\\)) and &amp;.\n";
  d.load(original);
  d.select(0, 5);
  test.expect(
    d.replace(0, 5, "Note", 4, false) && !strcmp(d.source.text, edited),
    "formatted edit keeps the canonical spelling of isolated inline runs");
  int label = strstr(d.content.text, "l*") - d.content.text;
  d.select(label + 2, label);
  int anchor = d.source.anchor, cursor = d.source.cursor;
  test.expect(anchor - cursor == 3 &&
    !memcmp(d.source.text + cursor, "l\\*", 3) &&
    d.source.syntax[cursor + 1] && !d.source.syntax[cursor + 2],
    "formatted selection preserves escape bytes and reversed affinity");
  d.undo(false);
  test.expect(!strcmp(d.source.text, original) && d.anchor == 0 && d.cursor == 5,
    "undo restores original source spelling and selection");
  d.undo(true);
  test.expect(!strcmp(d.source.text, edited) && d.source.cursor == 7,
    "redo restores the serialized source and caret");

  d.load("last");
  d.select(d.content.length, d.content.length);
  for (int i = 0; i < 8; i++) d.newline();
  test.expect(!strcmp(d.source.text, "last\n") && d.source.cursor == 5 &&
    d.visible_offset(d.source.length) == 4,
    "empty trailing paragraphs leave one newline and a valid source caret");
  d.undo(false);
  test.expect(!strcmp(d.source.text, "last\n") && d.source.cursor == 5,
    "undo restores valid source offsets with omitted trailing paragraphs");
}

static void SourceModelCheck.check_reclaimed_links(
  SourceModelCheck &test, MdDocument d) {
  d.load("[a](u)\n\n![i](p.png)\n");
  bool accepted = true, transactional = true;
  for (int i = 0; i < 5000 && accepted; i++) {
    for (int phase = 0; phase < 2 && accepted; phase++) {
      String before = String.new(d.source.text);
      int count = d.history.count;
      int at = phase ? d.source.length - 6 : 5;
      accepted = d.source_replace(at, at, phase ? "y" : "x", 1, false);
      if (!accepted) transactional = !strcmp(d.source.text, before) && d.history.count == count;
    }
  }
  test.expect(!accepted && transactional && d.limit.kind == <refs> && d.history.count > 47,
    "retained reference exhaustion refuses without changing source or history");
  String source = String.new(d.source.text);
  String url = String.new(d.content.links[d.content.style[0].link]);
  d.undo(false);
  test.expect(d.content.links[d.content.style[0].link] != NULL,
    "Undo keeps references live after a refused source edit");
  d.undo(true);
  test.expect(!strcmp(d.source.text, source) &&
    !strcmp(d.content.links[d.content.style[0].link], url),
    "Redo restores exact source and references after exhaustion");
}
