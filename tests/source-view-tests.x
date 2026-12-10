import "x2cui" with Ui, Offscreen, TextField;
import "md_edit" with MdEditor, MdEditorOptions, MdDocument, MdCommand,
  MD_BOLD, MD_CAP, MD_ITALIC, MD_SOURCE_CAP;

typedef struct SourceViewCheck {
  Offscreen screen;
  MdEditor editor;
  TextField text;
  cui_size width;
  int checks, failures;
} SourceViewCheck;

static void SourceViewCheck.expect(
  SourceViewCheck &test, bool condition, String name) {
  test.checks++;
  if (condition) return;
  test.failures++;
  fprintf(stderr, "Source view FAIL: %s\n", name);
}

static void SourceViewCheck.frame(SourceViewCheck &test) {
  Ui ui = test.screen.ui();
  test.screen.begin();
  test.editor.draw(ui, "source-editor", test.text.buffer, test.text.capacity,
    (MdEditorOptions){.width = test.width, .height = -1,
                       .toolbar = true, .status_bar = true});
  test.screen.end();
  test.editor.sync_focus(ui);
}

static void SourceViewCheck.command(SourceViewCheck &test, MdCommand command) {
  test.editor.command(test.screen.ui(), command);
  test.frame();
}

int md_source_view_check(void) {
  Offscreen screen = auto Offscreen.open(820, 620);
  MdEditor editor = auto MdEditor.new();
  TextField text = TextField.new(MD_SOURCE_CAP);
  defer xfree(text);
  defer xfree(text.buffer);
  SourceViewCheck test = {.screen = screen, .editor = editor, .text = text};
  const char *original = "## A heading\n\nHello **bold** and *italic*.\n";
  text.set(original);
  for (int i = 0; i < 3; i++) test.frame();
  MdDocument d = editor.document;
  int visible = strstr(d.content.text, "bold") - d.content.text;
  editor.select(visible, visible + 4);
  editor.set_source_view(true);
  test.frame();
  test.expect(
    !strcmp(d.source.text, original), "switch preserves exact original source");
  test.expect(d.source.cursor - d.source.anchor == 4 &&
                !strncmp(d.source.text + d.source.anchor, "bold", 4),
    "formatted selection maps to source content");
  editor.set_source_view(false);
  test.frame();
  test.expect(d.anchor == visible && d.cursor == visible + 4,
    "selection returns to formatted text");
  editor.set_source_view(true);
  test.frame();
  test.command((MdCommand){.kind = <insert>, .text = "new"});
  test.expect(
    strstr(text.buffer, "**new**") != NULL && strstr(d.content.text,
      "new") != NULL,
    "raw edit updates same host buffer and formatted document");
  test.command((MdCommand){.kind = <undo>});
  test.expect(
    !strcmp(d.source.text, original), "source undo restores exact spelling");
  test.command((MdCommand){.kind = <undo>, .argument = 1});
  test.expect(
    strstr(d.source.text, "**new**") != NULL, "source redo restores edit");

  int new_at = strstr(d.source.text, "new") - d.source.text;
  editor.source_select(new_at, new_at + 3);
  test.command((MdCommand){.kind = <format>, .argument = MD_ITALIC});
  int formatted_new = strstr(d.content.text, "new") - d.content.text;
  test.expect((d.content.style[formatted_new].marks & (MD_BOLD | MD_ITALIC)) ==
                (MD_BOLD | MD_ITALIC),
    "format command operates on source selection");
  editor.set_source_view(false);
  test.frame();
  test.command((MdCommand){.kind = <undo>});
  test.expect((d.content.style[formatted_new].marks & MD_ITALIC) == 0 &&
                strstr(d.source.text, "**new**"),
    "formatted undo crosses source edit history");

  editor.set_source_view(true);
  test.frame();
  editor.source_select(d.source.length, d.source.length);
  test.command(
    (MdCommand){.kind = <insert>, .text = "\xc3\xa9\xe4\xb8\xad"});
  test.command(
    (MdCommand){.kind = <delete>, .argument = CUI_KEY_BACKSPACE});
  test.expect(d.source.length >= 2 &&
                !strcmp(d.source.text + d.source.length - 2, "\xc3\xa9"),
    "source backspace removes one UTF8 codepoint");
  test.command((MdCommand){.kind = <newline>});
  test.expect(
    d.source.text[d.source.length - 1] == '\n',
      "source enter inserts raw newline");

  text.set("plain");
  test.frame();
  editor.source_select(0, 5);
  test.command((MdCommand){.kind = <format>, .argument = MD_BOLD});
  test.expect(strstr(d.source.text, "**plain**") != NULL,
    "source Bold inserts Markdown syntax");
  test.expect(d.source.syntax[0] && d.source.syntax[1] && !d.source.syntax[2],
    "source syntax and content have distinct paint roles");
  test.expect(editor.layout.positions[0].x == 16 &&
                editor.layout.positions[0].y == editor.document_top,
    "source starts at the side padding and keeps top padding");
  float source_line = 20 * screen.ui().theme_get().font_scale;
  test.expect(fabsf(editor.layout.lines[0].h - source_line) < 0.1f,
    "source line height follows specification");

  text.buffer[0] = 0;
  test.frame();
  editor.source_select(0, 0);
  test.command((MdCommand){.kind = <format>, .argument = MD_BOLD});
  test.expect(!strcmp(d.source.text, "****") && d.source.cursor == 2,
    "source Bold at caret inserts paired delimiters");
  test.command((MdCommand){.kind = <undo>});
  test.expect(!*d.source.text && d.source.cursor == 0,
    "undo source Bold removes delimiter pair");
  test.command((MdCommand){.kind = <undo>, .argument = 1});
  test.expect(!strcmp(d.source.text, "****") && d.source.cursor == 2,
    "redo source Bold puts caret inside the delimiter pair");
  test.command((MdCommand){.kind = <format>, .argument = MD_BOLD});
  test.expect(!*d.source.text, "source Bold removes empty paired delimiters");
  test.command((MdCommand){.kind = <format>, .argument = MD_BOLD});
  test.command((MdCommand){.kind = <insert>, .text = "bold"});
  test.expect(!strcmp(d.source.text, "**bold**") &&
    (d.content.style[0].marks & MD_BOLD),
    "typing inside inserted delimiters produces bold text");
  editor.source_select(3, 3);
  test.command((MdCommand){.kind = <format>, .argument = MD_BOLD});
  test.expect(
    !(d.content.style[0].marks & MD_BOLD) && strstr(d.source.text,
      "bold") != NULL,
    "source Bold at marked caret removes current mark");
  int unformatted_caret = d.source.cursor;
  test.command((MdCommand){.kind = <undo>});
  test.expect(!strcmp(d.source.text, "**bold**") && d.source.anchor == 3 &&
    d.source.cursor == 3, "undo source Bold restores the original caret");
  test.command((MdCommand){.kind = <undo>, .argument = 1});
  test.expect(!d.content.style[0].marks && d.source.anchor == unformatted_caret &&
    d.source.cursor == unformatted_caret, "redo source Bold keeps the caret collapsed");
  text.buffer[0] = 0;
  test.frame();
  editor.source_select(0, 0);
  editor.set_link("https://example.test");
  test.frame();
  test.expect(
    !strcmp(d.source.text, "[](https://example.test)") && d.source.cursor == 1,
    "source link at caret inserts syntax with label caret");
  test.command((MdCommand){.kind = <insert>, .text = "label"});
  test.expect(d.content.style[0].link != 0 && !strcmp(d.content.text, "label"),
    "source link label remains editable");
  editor.source_select(3, 3);
  editor.set_link("https://changed.test");
  test.frame();
  test.expect(strstr(d.source.text, "https://changed.test") != NULL &&
                !strcmp(d.content.text, "label"),
    "source link under caret updates destination");
  editor.set_link("");
  test.frame();
  test.expect(!d.content.style[0].link && !strcmp(d.content.text, "label"),
    "source remove link preserves label");

  char long_line[1024];
  memset(long_line, 'a', sizeof long_line - 1);
  long_line[sizeof long_line - 1] = 0;
  text.set(long_line);
  test.frame();
  test.frame();
  test.expect(editor.layout.line_count > 1 &&
    editor.layout.lines[0].end < d.source.length,
    "source wraps long lines");
  float left_edge = editor.layout.lines[0].x;
  float right_edge = editor.rect.w - 16;
  float advance = editor.layout.positions[0].w;
  float row_end = editor.layout.lines[0].text_right;
  test.expect(left_edge == 16 &&
    row_end <= right_edge &&
    row_end + advance > right_edge,
    "wide source pane wraps at the right padding");
  int end = editor.layout.lines[0].end;
  editor.source_select(end, end);
  editor.pointer.caret_row = 0;
  test.command((MdCommand){.kind = <move>, .argument = CUI_KEY_RIGHT});
  test.expect(d.source.cursor == end && editor.source_row() == 1,
    "source Right crosses wrap affinity without skipping text");
  test.command((MdCommand){.kind = <move>, .argument = CUI_KEY_LEFT});
  test.expect(d.source.cursor == end && editor.source_row() == 0,
    "source Left returns upstream wrap affinity");

  test.width = CUI_PX(400);
  test.frame();
  test.frame();
  test.frame();
  right_edge = editor.layout.width - 16;
  row_end = editor.layout.lines[0].text_right;
  test.expect(editor.layout.width <= 400 && editor.layout.lines[0].x == 16 &&
    editor.layout.lines[0].end < end &&
    row_end <= right_edge && row_end + advance > right_edge &&
    !strcmp(d.source.text, long_line),
    "narrow source pane reflows without changing Markdown bytes");
  test.expect(editor.narrow_toolbar && editor.format_control.w > 0 &&
    fabsf(editor.format_control.y + editor.format_control.h / 2 -
      editor.copy_control.y - editor.copy_control.h / 2) < 1 && editor.toolbar_height == 42 &&
    editor.settings_control.x + editor.settings_control.w <= editor.rect.x + editor.rect.w,
    "narrow toolbar collapses formatting into one Format menu");
  test.width = (cui_size){0};
  test.frame();
  test.frame();
  test.frame();
  test.expect(!editor.narrow_toolbar && editor.format_control.w == 0 &&
    editor.copy_control.y == editor.numbered_control.y,
    "toolbar shows every formatting tool when the pane widens");

  char *escaped = xcalloc(80001, 1);
  defer xfree(escaped);
  for (int at = 0; at < 80000; at += 2) {
    escaped[at] = '\\';
    escaped[at + 1] = '*';
  }
  text.set(escaped);
  test.frame();
  test.expect(d.source.length == 80000 && d.content.length == 40000 &&
                editor.layout.positions[80000].line > 0,
    "source geometry supports raw bytes beyond visible capacity");

  // Soft wraps fall between words, and no wrapped row starts with the space.
  test.width = CUI_PX(400);
  text.set("Several ordinary words that must wrap between words and never "
           "inside one of them when the source pane is narrow.");
  for (int i = 0; i < 3; i++) test.frame();
  bool word_rows = editor.layout.line_count > 2;
  for (int i = 1; i < editor.layout.line_count; i++) {
    int row = editor.layout.lines[i].start;
    if (d.source.text[row] == ' ' || d.source.text[row - 1] != ' ')
      word_rows = false;
  }
  test.expect(word_rows, "source rows break after a space, not inside a word");
  test.width = (cui_size){0};

  // Formatting a source selection changes only that selection.
  const char *raw = "Setext\n======\n\n*   odd   spacing\n__keep__ plain word\n";
  text.set(raw);
  for (int i = 0; i < 3; i++) test.frame();
  int plain = strstr(d.source.text, "plain") - d.source.text;
  editor.source_select(plain, plain + 5);
  editor.format(MD_BOLD);
  test.frame();
  test.expect(!strcmp(d.source.text,
      "Setext\n======\n\n*   odd   spacing\n__keep__ **plain** word\n") &&
      d.source.anchor == plain + 2 && d.source.cursor == plain + 7,
    "source bold wraps the selection and keeps other spelling");
  editor.format(MD_BOLD);
  test.frame();
  test.expect(!strcmp(d.source.text, raw) && d.source.anchor == plain &&
                d.source.cursor == plain + 5,
    "source bold on a wrapped selection restores the original bytes");
  int word = strstr(d.source.text, "word") - d.source.text;
  editor.source_select(word, word + 4);
  editor.set_link("https://example.com");
  test.frame();
  test.expect(!strcmp(d.source.text, "Setext\n======\n\n*   odd   spacing\n"
      "__keep__ plain [word](https://example.com)\n"),
    "source link wraps the selection and keeps other spelling");

  printf("Source view: %d checks, %d failures\n", test.checks, test.failures);
  return test.failures ? 1 : 0;
}
