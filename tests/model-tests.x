import "md_edit" with MdDocument, MdStyle, MD_CAP, MD_BOLD, MD_ITALIC,
  MD_BULLET, MD_FENCE, MD_H1, MD_H2, MD_HISTORY_BYTES, MD_LINKS, MD_ORDERED,
  MD_PARAGRAPH, MD_RAW, MD_TASK;

typedef struct MdChecks {
  int count, failures;
} MdChecks;

int md_model_check(void) {
  Pool.open();
  defer Pool.close();
  MdChecks checks = {0};
  checks.check_history();
  checks.check_retained_storage();
  checks.check_blocks();
  checks.check_import();
  checks.check_capacity();
  checks.check_markdown_spacing();
  checks.check_roundtrips();
  checks.check_block_fidelity();
  checks.check_inline_fidelity();
  checks.check_reference_limits();
  printf("Model: %d checks, %d failures (including 4096 style combinations)\n",
    checks.count, checks.failures);
  return checks.failures ? 1 : 0;
}

static bool edit_in_temporary_scope(MdDocument document) {
  Scope.open();
  defer Scope.close();
  return document.load("[first](https://example.test/first)") &&
    document.import_edit("[second](https://example.test/second)");
}

static void MdChecks.check_retained_storage(MdChecks &checks) {
  MdDocument document = auto MdDocument.new();
  checks.expect(edit_in_temporary_scope(document),
    "load and source edit in a temporary scope");
  checks.expect(
    !strcmp(document.source.text, "[second](https://example.test/second)") &&
    document.source_offset(0, false) == 1,
    "source bytes and maps survive the staging scope");
  document.undo(false);
  checks.expect(document.markdown().find("https://example.test/first") >= 0,
    "undo keeps the old snapshot and its link");
  document.undo(true);
  checks.expect(document.markdown().find("https://example.test/second") >= 0,
    "redo keeps the new snapshot and its link");
}

static void MdChecks.expect(MdChecks &checks, bool condition, String message) {
  checks.count++;
  if (condition) return;
  checks.failures++;
  fprintf(stderr, "MODEL FAIL: %s\n", message);
}

static bool same_content(MdDocument d, MdDocument other, bool blocks) {
  if (d.content.length != other.content.length || strcmp(d.content.text,
    other.content.text)) return false;
  for (int i = 0; i < d.content.length; i++) {
    MdStyle expected = d.content.style[i], actual = other.content.style[i];
    if (expected.marks != actual.marks) return false;
    if (blocks && expected.kind != actual.kind) return false;
    if ((!!expected.link) != (!!actual.link)) return false;
    if (expected.link &&
        strcmp(d.content.links[expected.link],
          other.content.links[actual.link]))
      return false;
  }
  return true;
}

static void MdChecks.check_history(MdChecks &checks) {
  MdDocument d = auto MdDocument.new();
  checks.expect(
    d.load(
      "# Heading\n\nA ***bold italic*** and `code` "
      "[link](https://example.com)."),
    "parse");
  char *word = strstr(d.content.text, "bold italic");
  checks.expect(word && d.content.style[word - d.content.text].marks
    == (MD_BOLD | MD_ITALIC),
    "application parser nested emphasis");
  checks.expect(
    !strstr(d.content.text, "***"), "visible text excludes supported markers");

  d.select(7, 7);
  d.newline();
  checks.expect(
    d.content.style[d.cursor].kind == MD_PARAGRAPH,
      "heading split becomes paragraph");
  d.undo(false);
  checks.expect(d.cursor == 7 && d.anchor == 7 && d.typing.kind == MD_H1,
    "undo restores cursor anchor typing");

  d.load("abcdef");
  d.select(5, 2);
  MdStyle typing = d.typing;
  d.replace(2, 5, "é", 2, false);
  d.undo(false);
  checks.expect(!strcmp(d.content.text, "abcdef") && d.anchor == 5 &&
    d.cursor == 2 &&
                  !memcmp(&typing, &d.typing, sizeof typing),
    "replacement undo restores backward selection");
  d.undo(true);
  checks.expect(!strcmp(d.content.text, "abéf") && d.anchor == 4 &&
    d.cursor == 4,
    "redo replacement");

  d.load("");
  d.replace(0, 0, "a", 1, true);
  d.replace(1, 1, "b", 1, true);
  d.replace(2, 2, "c", 1, true);
  d.undo(false);
  checks.expect(!d.content.length, "typing coalesces into one undo");
  d.undo(true);
  checks.expect(!strcmp(d.content.text, "abc"), "coalesced redo");
  d.select(3, 3);
  d.format(MD_BOLD);
  d.undo(false);
  checks.expect(!(d.typing.marks & MD_BOLD), "collapsed format undo");
  d.undo(true);
  checks.expect(d.typing.marks & MD_BOLD, "collapsed format redo");

  d.load("");
  for (int i = 0; i < 10000; i++)
    d.replace(0, d.content.length, i % 2 ? "b" : "a", 1, false);
  checks.expect(d.history.count == 10000 && d.history.bytes < MD_HISTORY_BYTES,
    "ten thousand transactions fit without a step ceiling");
  for (int i = 0; i < 10000; i++) d.undo(false);
  checks.expect(d.history.at == 0 && !d.content.length,
    "Undo reaches the initial document after ten thousand edits");
  d.replace(0, 0, "new", 3, false);
  d.undo(true);
  checks.expect(d.history.count == 1 && !strcmp(d.content.text, "new"),
    "an edit after Undo discards redo");
}

static void MdChecks.check_blocks(MdChecks &checks) {
  MdDocument d = auto MdDocument.new();
  d.load("one\n\ntwo\n\nthree");
  d.select(0, 4);
  d.block(MD_H2);
  checks.expect(d.content.style[0].kind == MD_H2 &&
    d.content.style[4].kind == MD_PARAGRAPH,
    "selection ending at next block excludes it");
  d.select(1, 6);
  d.format(MD_ITALIC);
  checks.expect((d.content.style[1].marks & MD_ITALIC) &&
                  (d.content.style[5].marks & MD_ITALIC) &&
                  !(d.content.style[3].marks & MD_ITALIC),
    "cross-block marks exclude separators");

  d.load("# Head\n\nbody");
  d.select(4, 5);
  d.replace(4, 5, "", 0, false);
  checks.expect(!strcmp(d.content.text, "Headbody") &&
    d.content.style[7].kind == MD_H1,
    "paragraph join adopts surviving first block");

  d.load("- [x] Task");
  d.select(d.content.length, d.content.length);
  d.newline();
  checks.expect(d.content.style[d.cursor].kind == MD_TASK,
    "completed task continuation unchecked");
  d.newline();
  checks.expect(
    d.content.style[d.cursor].kind == MD_PARAGRAPH,
      "empty list enter exits list");
  d.load("paragraph");
  d.indent(1);
  checks.expect(d.content.style[0].depth == 0, "paragraph indent is no-op");
  d.load("- first\n- second");
  d.select(0, 6);
  d.indent(1);
  checks.expect(d.content.style[0].depth == 1 && d.content.style[6].depth == 0,
    "indent excludes unselected next item");
}

static void MdChecks.check_import(MdChecks &checks) {
  MdDocument d = auto MdDocument.new();
  String raw =
    "| A | B |\n| --- | --- |\n| 1 | 2 |\n\n![alt](image.png)\n";
  d.load(raw);
  String exported = d.markdown();
  checks.expect(!strcmp(exported, raw),
    "unsupported tables/images preserved byte-for-byte");

  d.load("before **bold**");
  d.select(2, 5);
  checks.expect(d.import_edit("after [link](https://new.example)"),
    "source import transaction");
  d.undo(false);
  checks.expect(!strcmp(d.content.text, "before bold") && d.cursor == 5 &&
                  d.anchor == 2 && (d.content.style[7].marks & MD_BOLD),
    "source import undo retains old attributes and selection");
  d.undo(true);
  String redone = d.markdown();
  checks.expect(
    strstr(redone, "https://new.example"), "source import redo retains links");
}

static void MdChecks.check_capacity(MdChecks &checks) {
  MdDocument d = auto MdDocument.new();
  d.load("populated");
  String empty = "";
  checks.expect(d.load(empty) && d.content.length == 0 && !d.content.text[0],
    "canonical empty String clears a populated document");
  d.load("populated");
  checks.expect(d.import_edit(empty) && d.content.length == 0 &&
    !d.content.text[0],
    "canonical empty String imports as an empty edit");
  d.undo(false);
  checks.expect(
    !strcmp(d.content.text, "populated"), "empty source import remains undoable");
  d.load("safe");
  d.select(4, 1);
  String too_big = "x".repeat(MD_CAP);
  int history = d.history.count;
  checks.expect(
    !d.load(too_big) && !strcmp(d.content.text, "safe") &&
      d.history.count == history && d.anchor == 4 && d.cursor == 1,
    "load capacity refusal is transactional");
  checks.expect(!d.replace(0, 0, too_big, MD_CAP, false) &&
                  !strcmp(d.content.text, "safe") &&
                    d.history.count == history,
    "replacement capacity refusal is transactional");
  // Every slot must be in use, or the document reclaims the unused ones.
  String full = "x".repeat(MD_LINKS - 1);
  d.load(full);
  for (int i = 0; i < MD_LINKS - 1; i++) {
    String url = %"url$i";
    d.content.style[i].link = d.link(url, url.len());
  }
  d.select(0, 4);
  history = d.history.count;
  int first = d.content.style[0].link;
  d.set_link("overflow");
  checks.expect(d.refused && d.content.style[0].link == first &&
    d.history.count == history,
    "link capacity refusal is transactional");
  checks.expect(!d.import_edit("[new](https://example.test/overflow)") &&
    !strcmp(d.content.text, full) && !strcmp(d.source.text, full) &&
    d.anchor == 0 && d.cursor == 4 && d.history.count == history,
    "source import refuses an overflowing link remap before commit");
}

static void MdChecks.check_markdown_spacing(MdChecks &checks) {
  static const struct {
    String source, expected;
  } cases[] = {
    {"# Title\n\nFirst\n\nSecond\n\n\n", "# Title\nFirst\n\nSecond\n"},
    {"- one\n\n  - child\n\n- [x] two\n\n", "- one\n  - child\n- [x] two\n"},
    {"Intro\n\n- one\n\n- two\n\nAfter\n", "Intro\n- one\n- two\n\nAfter\n"},
    {"Intro\n\n7. seven\n\n8. eight\n\nAfter\n",
     "Intro\n\n7. seven\n8. eight\n\nAfter\n"},
    {"Intro\n\n- \n\nAfter", "Intro\n\n- \n\nAfter\n"},
    {"> Quote\n\n> Another\n\nAfter", "> Quote\n\n> Another\n\nAfter\n"},
    {"Before\n\n---\n\nAfter\n\n", "Before\n\n---\nAfter\n"},
    {"# Code\n\n~~~c\nline\n\n~~~\n\nAfter\n", "# Code\n```c\nline\n\n```\nAfter\n"},
    {"~~~\nline\n~~~\n\n", "```\nline\n```\n"},
    {"title\n===\n\n![alt](image.png)\n", "title\n===\n\n![alt](image.png)\n"},
    {"![alt](image.png)\r\n\r\n\n", "![alt](image.png)\r\n"},
  };
  MdDocument document = auto MdDocument.new();
  MdDocument reloaded = auto MdDocument.new();
  for (int i = 0; i < sizeof cases / sizeof cases[0]; i++) {
    checks.expect(document.load(cases[i].source), "spacing fixture loads");
    String markdown = document.markdown();
    checks.expect(markdown == cases[i].expected,
      "writer keeps only the blank lines needed by the spacing fixture");
    checks.expect(reloaded.load(markdown) && same_content(document, reloaded, true),
      "spacing preserves visible text and block styles");
    checks.expect(markdown == reloaded.markdown(),
      "compact Markdown is stable on the next serialization");
  }
  document.load("");
  checks.expect(!document.markdown().len(), "empty document serializes to empty source");
}

static void MdChecks.check_roundtrips(MdChecks &checks) {
  MdDocument d = auto MdDocument.new();
  foreach (
    String source in %("**bold *italic* bold**"
                        "A &amp; B &#233; &#x1f642;"
                        "***both***"
                        "**one**_two_"
                        "# Title ###"
                        "```\n```"
                        "title\n===\n"
                        "[foo][bar]\n\n[bar]: example.com\n"
                        "**a `**` b**"
                        "~~gone~~ and \\*literal\\*"
                        "- [ ] task\n  - child\n\n> quote\n\n7. seven")) {
    checks.expect(d.load(source), "subset sample load");
    MdDocument imported = auto MdDocument.new();
    String markdown = d.markdown();
    checks.expect(imported.load(markdown) && same_content(d, imported, true),
      "subset sample semantic roundtrip");
    checks.expect(markdown == imported.markdown(), "subset sample serialization is idempotent");
  }
  checks.expect(d.load("foo_bar_baz") && !strcmp(d.content.text,
    "foo_bar_baz"),
    "intraword underscores remain literal");
  checks.expect(
    d.load("A &amp; B &#233; &#x1f642;") && !strcmp(d.content.text,
      "A & B é 🙂"),
    "named and numeric entities");
  checks.expect(
    d.load("[label](https://example.com/a\\(b\\))") &&
      !strcmp(d.content.text, "label") &&
      !strcmp(d.content.links[d.content.style[0].link],
        "https://example.com/a(b)"),
    "escaped link destination");

  for (int first = 0; first < 16; first++) {
    for (int second = 0; second < 16; second++) {
      for (int third = 0; third < 16; third++) {
        d.load("abc");
        d.content.style[0].marks = first;
        d.content.style[1].marks = second;
        d.content.style[2].marks = third;
        MdDocument imported = auto MdDocument.new();
        String markdown = d.markdown();
        bool equal =
          imported.load(markdown) && same_content(d, imported, false);
        if (!equal)
          fprintf(stderr, "Style combination %d %d %d: %s\n", first, second,
            third, markdown);
        checks.expect(equal, "4096 adjacent inline style combinations");
      }
    }
  }
  foreach (String literal in %(" "
                                "  "
                                " a "
                                "`"
                                "a`b"
                                "a\\"
                                "*|![]&")) {
    for (int marks = 0; marks < 16; marks++) {
      d.load("");
      d.replace(0, 0, literal, literal.len(), false);
      for (int i = 0; i < d.content.length;
        i++) d.content.style[i].marks = marks;
      MdDocument imported = auto MdDocument.new();
      String markdown = d.markdown();
      bool equal = imported.load(markdown) && same_content(d, imported, false);
      if (!equal)
        fprintf(stderr, "Literal %s marks %d: %s -> %s\n", literal, marks,
          markdown, imported.content.text);
      checks.expect(equal, "literal and whitespace style roundtrip");
    }
  }
}

// Serializes a loaded source and checks that the result reloads unchanged.
static void MdChecks.expect_markdown(
  MdChecks &checks, String source, String expected, String message) {
  MdDocument d = auto MdDocument.new();
  MdDocument reloaded = auto MdDocument.new();
  String markdown = d.load(source) ? d.markdown() : "<refused>";
  bool stable = reloaded.load(markdown) && same_content(d, reloaded, true) &&
    reloaded.markdown() == markdown;
  if (markdown != expected || !stable)
    fprintf(stderr, "  %s wrote: %s\n", message, markdown);
  checks.expect(markdown == expected && stable, message);
}

static void MdChecks.check_block_fidelity(MdChecks &checks) {
  static const struct {
    String source, expected, message;
  } cases[] = {
    {"```js\na\n```\n```py\nb\n```\n", NULL, "adjacent fences keep their info"},
    {"```js\na\n```\n```js\nb\n```\n", NULL, "adjacent same-info fences stay apart"},
    {"```code``` text\n\nafter\n", "`code` text\n\nafter\n",
     "backticks in the info string do not open a fence"},
    {"text\n```", "text\n```\n\n```\n", "a fence opened on the last line survives"},
    {"1. a\n   - b\n", NULL, "a child of an ordered item keeps its indent"},
    {"10. a\n    - b\n", NULL, "a wide ordered marker sets the child indent"},
    {"1. a\n   1. b\n      - c\n2. d\n", NULL, "nested ordered lists keep numbers"},
    {"- a\n\n  more\n", NULL, "an indented paragraph stays in its item"},
    {"- a\n  more\n", "- a more\n", "a continuation line joins its item"},
    {"- a\n\t- b\n", "- a\n  - b\n", "tab indentation nests an item"},
    {"- ![i](a.png)\n  - b\n", NULL, "a raw parent keeps its child nested"},
    {"para\n\n    # comment\n    x = 1\n", NULL, "indented code stays raw"},
    {"Title\r\n===\r\n", NULL, "a CRLF setext heading stays raw"},
    {"a\r\n\r\n| t |\r\n\r\nb\r\n", NULL, "CRLF line endings are not mixed"},
    {"a\nb  \nc\n", NULL, "a hard break gains no blank line"},
    {"> - x\n", NULL, "a list inside a quote stays raw"},
    {"> > x\n", NULL, "a nested quote stays raw"},
    {"&copy; 2024\n", NULL, "an unsupported entity keeps its spelling"},
    {"AT&amp;T &amp;copy;\n", NULL, "an escaped entity name stays escaped"},
    {"Hello \n\nnext\n", "Hello\n\nnext\n", "a trailing space is dropped"},
    {"1. a\n2. ![i](x.png)\n   - b\n3. c\n", NULL, "a raw item keeps the list"},
    {"1. a\n\n   more\n", NULL, "a paragraph stays in its ordered item"},
    {"- a\n\n      code\n- b\n", NULL, "code inside an item stays raw"},
    {"- a  \n  b\n", NULL, "a hard break inside an item is kept"},
    {"a\n    b\n", NULL, "an indented continuation line is kept"},
    {"# H\n| a |\n| - |\n", NULL, "a table directly below a heading"},
    {"```\na\n```\n| a |\n", NULL, "a raw line directly below a fence"},
    {"- a\r\n- b\r\n", NULL, "a CRLF list keeps its line endings"},
    {"\t- a\n", NULL, "a tab-indented first line is code"},
    {"  - a\n    - b\n", "- a\n  - b\n", "list indentation is normalized"},
    {"-   a\n>  b\n", "- a\n> b\n", "padding after a marker is dropped"},
    {"0. a\n1. b\n007. c\n", "0. a\n1. b\n7. c\n", "list numbers survive"},
    {"*foo*bar\n", NULL, "intraword emphasis is stable"},
    {"x **foo:**&#98;ar\n", NULL, "guarded emphasis is stable"},
  };
  for (int i = 0; i < sizeof cases / sizeof cases[0]; i++)
    checks.expect_markdown(cases[i].source,
      cases[i].expected ? cases[i].expected : cases[i].source,
      cases[i].message);

  MdDocument d = auto MdDocument.new();
  d.load("para\n\n    # comment\n");
  checks.expect(d.content.style[d.content.length - 1].kind == MD_RAW,
    "an indented heading marker is not a heading");
  d.load("- a\n\t- b\n");
  checks.expect(d.content.style[2].depth == 1, "a tab nests one level");
  d.load("99999999999. a");
  checks.expect(d.content.style[0].kind == MD_PARAGRAPH,
    "an overlong list number is text");
  d.load("```code``` text\n\nafter");
  checks.expect(!strcmp(d.content.text, "code text\nafter") &&
    d.content.style[0].kind == MD_PARAGRAPH,
    "inline code at a line start is not a fence");

  d.load("![i](a.png)\n\nText\n");
  d.replace(11, 11, "x", 1, false);
  checks.expect(!strcmp(d.source.text, "![i](a.png)x\n\nText\n"),
    "an edited raw line keeps the blank line after it");
  d.load("a\r\n\r\nb\r\n");
  d.replace(0, 0, "x", 1, false);
  checks.expect(!strcmp(d.source.text, "xa\r\n\r\nb\r\n"),
    "a formatted edit keeps CRLF line endings");
  d.load("Hello");
  d.replace(5, 5, " ", 1, false);
  checks.expect(!strcmp(d.source.text, "Hello&#32;\n") &&
    !strcmp(d.content.text, "Hello "),
    "a typed trailing space is the only encoded character");

  d.load("- a");
  d.indent(1);
  d.indent(1);
  checks.expect(d.content.style[0].depth <= 1 && d.markdown() == "- a\n",
    "a first item is not indented into a code block");
  d.load("- a\n- b");
  d.select(2, 2);
  for (int i = 0; i < 3; i++) d.indent(1);
  checks.expect(d.content.style[2].depth == 1 &&
    d.markdown() == "- a\n  - b\n",
    "an item nests one level below the item above it");
}

static void MdChecks.check_inline_fidelity(MdChecks &checks) {
  MdDocument d = auto MdDocument.new();
  MdDocument reloaded = auto MdDocument.new();
  d.load("foobar");
  d.select(0, 3);
  d.format(MD_ITALIC);
  checks.expect(d.markdown() == "*foo*bar\n",
    "intraword italic uses asterisks");
  d.load("foo:bar");
  d.select(0, 4);
  d.format(MD_BOLD);
  String markdown = d.markdown();
  checks.expect(markdown == "**foo:**&#98;ar\n" && reloaded.load(markdown) &&
    same_content(d, reloaded, true),
    "bold ending in punctuation before a letter stays bold");
  d.load("foo bar");
  d.select(0, 4);
  d.format(MD_BOLD);
  markdown = d.markdown();
  checks.expect(markdown == "**foo&#32;**&#98;ar\n" &&
    reloaded.load(markdown) && same_content(d, reloaded, true),
    "a styled trailing space leaves the word readable");

  // CommonMark reads these delimiter runs literally.
  foreach (String literal in %("**foo:**bar" "_foo_bar" "foo_bar_" "** foo**"
                                "a * b * c")) {
    d.load(literal);
    bool plain = !strcmp(d.content.text, literal);
    for (int i = 0; i < d.content.length; i++)
      if (d.content.style[i].marks) plain = false;
    checks.expect(plain, "non-flanking delimiters stay literal");
    checks.expect(reloaded.load(d.markdown()) && same_content(d, reloaded, true),
      "literal delimiters round-trip");
  }
  checks.expect(d.load("foo*bar*baz") && !strcmp(d.content.text, "foobarbaz") &&
    d.content.style[3].marks == MD_ITALIC && !d.content.style[6].marks,
    "intraword asterisks are emphasis");
  checks.expect(d.load("*foo * bar*") && !strcmp(d.content.text, "foo * bar") &&
    d.content.style[4].marks == MD_ITALIC,
    "emphasis closes at the first right-flanking run");
}

static String numbered_list(int count) {
  Buffer out = auto Buffer.new();
  for (int i = 1; i <= count; i++) out.printf("%d. item\n", i);
  return out;
}

static String table_rows(int count) {
  Buffer out = auto Buffer.new();
  for (int i = 1; i <= count; i++) out.printf("| row | %d |\n", i);
  return out;
}

static String link_lines(int count) {
  Buffer out = auto Buffer.new();
  for (int i = 1; i <= count; i++) out.printf("[l](https://e.test/%d)\n\n", i);
  return out;
}

static void MdChecks.check_reference_limits(MdChecks &checks) {
  MdDocument d = auto MdDocument.new();
  String list = numbered_list(300);
  checks.expect(d.load(list) && d.markdown() == list &&
    d.content.style[0].kind == MD_ORDERED,
    "an ordered list longer than 255 items loads");
  String table = table_rows(300);
  checks.expect(d.load(table) && d.markdown() == table,
    "a table longer than 255 rows loads");
  checks.expect(d.load(link_lines(400)) && d.markdown().find("/400)") >= 0,
    "more than 255 distinct links load");
  checks.expect(d.load("1. a\n1. b\n1. c\n") && d.markdown() == "1. a\n1. b\n1. c\n",
    "repeated list numbers keep their spelling");
}
