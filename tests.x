import "x2cui" with Ui;
#include "app.x"
import "md_edit" with MdDocument, MD_BOLD, MD_BULLET, MD_H1, MD_H2,
  MD_PARAGRAPH;

typedef struct ComponentCheck {
  Offscreen screen;
  MdApp app;
  MdInput input;
  int checks, failures;
} ComponentCheck;

static void ComponentCheck.expect(
  ComponentCheck &test, bool condition, String message) {
  test.checks++;
  if (condition) return;
  test.failures++;
  fprintf(stderr, "FAIL: %s\n", message);
}

static void md_draw(Ui ui, void *state) {
  MdApp app = state;
  app.draw(ui);
}

static bool md_route(Ui ui, void *state, const cui_input_event *event) {
  MdApp app = state;
  return app.event(ui, event);
}

static void ComponentCheck.frame(ComponentCheck &test, int count) {
  for (int i = 0; i < count; i++) {
    test.screen.begin();
    test.input.draw(md_draw, md_route, test.app);
    test.screen.end();
  }
}

// Queue both key events before drawing so the dispatcher sees them in order.
static void md_queue_key(Ui ui, cui_key key, int modifiers) {
  ui.input_key(key, true, modifiers);
  ui.input_key(key, false, modifiers);
}

static void ComponentCheck.key(
  ComponentCheck &test, cui_key key, int modifiers) {
  md_queue_key(test.screen.ui(), key, modifiers);
  test.frame(2);
}

static void ComponentCheck.type(ComponentCheck &test, String text) {
  test.screen.ui().input_text(text);
  test.frame(2);
}

static void ComponentCheck.click_rect(ComponentCheck &test, cui_rect rect) {
  test.expect(rect.w > 0 && rect.h > 0, "click target has layout geometry");
  Ui ui = test.screen.ui();
  ui.input_mouse_move(rect.x + rect.w / 2, rect.y + rect.h / 2);
  test.frame(1);
  ui.input_mouse_button(CUI_MOUSE_LEFT, true);
  test.frame(1);
  ui.input_mouse_button(CUI_MOUSE_LEFT, false);
  test.frame(2);
}

static void ComponentCheck.click_at(ComponentCheck &test, int offset) {
  cui_rect rect = {0};
  MdEditor editor = test.app.editor;
  test.expect(
    editor.geometry(test.screen.ui(), offset, &rect), "caret geometry exists");
  rect.w = 0.5f;
  test.click_rect(rect);
}

// CUI borrows the clipboard bytes until the next clipboard call.
static void md_copy_text(void *user, const char *text) {
  Buffer clipboard = user;
  clipboard.clear().write(text);
}

static const char *md_paste_text(void *user) {
  Buffer clipboard = user;
  const char *text = clipboard.str();
  return text ? text : "";
}

static void ComponentCheck.load(ComponentCheck &test, String text) {
  // An empty x2c String is NULL.
  if (text)
    test.app.file.text.set(text);
  else
    test.app.file.text.buffer[0] = 0;
  test.frame(1);
  test.app.editor.select(0, 0);
  test.frame(3);
}

int md_component_check(void) {
  Buffer clipboard = auto Buffer.new();
  MdApp app = auto MdApp.new(
    "# Notebook\n\nHello **bold** and *italic*.\n\n- One\n- Two\n");
  MdEditor editor = app.editor;
  MdDocument document = editor.document;
  Offscreen screen = auto Offscreen.open(1040, 820);
  Ui ui = screen.ui();
  cui_platform_iface platform = {.user = clipboard,
    .set_clipboard = md_copy_text,
    .get_clipboard = md_paste_text};
  ui.set_platform(platform);
  MdInput input = auto MdInput.new(ui);
  input.needs_reconcile = md_reconcile;
  input.after_frame = md_sync_owner;
  ComponentCheck test = {.screen = screen, .app = app, .input = input};
  test.frame(5);
  int at = String.new(document.content.text).find("Hello");
  test.click_at(at);
  test.expect(document.cursor == at && document.anchor == at && editor.focus,
    "pointer places caret and focuses editor");
  test.type("é中🙂");
  test.expect(String.new(document.content.text + at).startswith("é中🙂Hello"),
    "committed UTF-8 insertion");
  test.key(CUI_KEY_BACKSPACE, 0);
  test.key(CUI_KEY_BACKSPACE, 0);
  test.key(CUI_KEY_BACKSPACE, 0);
  test.expect(String.new(document.content.text + at).startswith("Hello"),
    "UTF-8 deletion keeps neighboring text");

  // The actual toolbar must preserve the range and return typing focus.
  at = String.new(document.content.text).find("Hello");
  editor.select(at, at + 5);
  test.frame(2);
  test.click_rect(app.editor.controls[0]);
  test.expect(document.anchor == at && document.cursor == at + 5,
    "Bold toolbar preserves selection");
  test.expect((document.content.style[at].marks & MD_BOLD) != 0,
    "Bold toolbar changes selected attributes");
  test.type("Welcome");
  test.expect(String.new(document.content.text + at).startswith("Welcome") &&
                (document.content.style[at].marks & MD_BOLD),
    "typing after toolbar replaces selected text with formatting");
  test.key(CUI_KEY_Z, CUI_MOD_PRIMARY);
  test.expect(String.new(document.content.text + at).startswith("Hello") &&
                (document.content.style[at].marks & MD_BOLD),
    "Undo replacement restores text and attributes");
  test.key(CUI_KEY_Z, CUI_MOD_PRIMARY);
  test.expect(String.new(document.content.text + at).startswith("Hello") &&
                !(document.content.style[at].marks & MD_BOLD),
    "Undo toolbar formatting restores attributes");
  test.key(CUI_KEY_Z, CUI_MOD_PRIMARY | CUI_MOD_SHIFT);
  test.expect((document.content.style[at].marks & MD_BOLD) != 0,
    "Redo restores toolbar formatting");
  editor.select(at + 5, at);
  test.frame(2);
  test.key(CUI_KEY_X, CUI_MOD_PRIMARY);
  test.expect(clipboard.str() == "**Hello**",
    "Cut copies reversed selection as Markdown");
  test.expect(!String.new(document.content.text + at).startswith("Hello"),
    "Cut deletes selected text");
  test.key(CUI_KEY_Z, CUI_MOD_PRIMARY);
  test.expect(String.new(document.content.text + at).startswith("Hello"),
    "Undo cut restores text");
  editor.select(document.content.length, document.content.length);
  test.frame(2);
  test.key(CUI_KEY_V, CUI_MOD_PRIMARY);
  test.expect(String.new(document.content.text + document.content.length - 5)
    == "Hello",
    "Paste inserts clipboard contents");

  // All events below enter the hook before any frame dispatches them.
  test.load("");
  String navigation = "abcdefghij\n\nx\nabcdefghij";
  document.replace(0, 0, navigation, navigation.len(), false);
  editor.select(5, 5);
  test.frame(2);
  test.key(CUI_KEY_DOWN, 0);
  test.expect(document.cursor == 11, "column 5 Down visits empty paragraph");
  test.key(CUI_KEY_DOWN, 0);
  test.expect(
    document.cursor == 13, "column 5 Down clamps on short paragraph");
  test.key(CUI_KEY_DOWN, 0);
  if (document.cursor != 19)
    fprintf(stderr, "Navigation actual: cursor=%d anchor=%d goal=%f text=%s\n",
      document.cursor, document.anchor, editor.pointer.preferred_x,
        document.content.text);
  test.expect(document.cursor == 19,
    "Down restores column 5 after blank and short paragraphs");
  for (int i = 0; i < 3; i++) {
    md_queue_key(ui, CUI_KEY_UP, 0);
  }
  test.frame(2);
  test.expect(
    document.cursor == 5, "same-batch repeated Up restores column 5");
  for (int i = 0; i < 3; i++) {
    md_queue_key(ui, CUI_KEY_DOWN, CUI_MOD_SHIFT);
  }
  test.frame(2);
  test.expect(document.anchor == 5 && document.cursor == 19,
    "same-batch Shift Down preserves anchor and column 5");
  for (int i = 0; i < 3; i++) {
    md_queue_key(ui, CUI_KEY_UP, CUI_MOD_SHIFT);
  }
  test.frame(2);
  test.expect(document.anchor == 5 && document.cursor == 5,
    "same-batch Shift Up collapses to original anchor");
  for (int i = 0; i < 3; i++) {
    md_queue_key(ui, CUI_KEY_DOWN, 0);
  }
  test.frame(2);
  test.expect(document.cursor == 19 && document.anchor == 19,
    "same-batch repeated Down retains column 5");
  test.load("");
  editor.select(0, 0);
  ui.input_text("a");
  md_queue_key(ui, CUI_KEY_LEFT, 0);
  ui.input_text("b");
  test.frame(2);
  if (String.new(document.content.text) != "ba")
    fprintf(stderr, "Ordered text actual: %s cursor=%d anchor=%d\n",
      document.content.text, document.cursor, document.anchor);
  test.expect(String.new(document.content.text) == "ba",
    "same-batch text Left text preserves native delivery order");
  test.load("abc");
  editor.select(0, 3);
  test.frame(2);
  cui_rect bold = app.editor.controls[0];
  ui.input_mouse_move(bold.x + bold.w / 2, bold.y + bold.h / 2);
  ui.input_mouse_button(CUI_MOUSE_LEFT, true);
  ui.input_mouse_button(CUI_MOUSE_LEFT, false);
  ui.input_text("Z");
  test.frame(2);
  test.expect(
    String.new(document.content.text) == "Z" &&
      (document.content.style[0].marks & MD_BOLD),
    "same-batch toolbar click then text uses selected formatting");
  test.load("one\n\ntwo\n\nthree");
  editor.select(1, 9);
  test.frame(2);
  test.key(CUI_KEY_C, CUI_MOD_PRIMARY);
  test.expect(clipboard.str() == "ne\n\ntwo\n\nt\n",
    "cross-paragraph selection copies portable Markdown");

  // Heading continuation and undo.
  test.load("# Title");
  editor.select(document.content.length, document.content.length);
  test.frame(2);
  test.key(CUI_KEY_ENTER, 0);
  test.type("Body");
  test.expect(String.new(document.content.text) == "Title\nBody",
    "Enter splits heading into editable body paragraph");
  test.expect(
    document.content.style[0].kind == MD_H1 &&
      document.content.style[6].kind == MD_PARAGRAPH,
    "heading split preserves heading and creates body style");
  test.key(CUI_KEY_Z, CUI_MOD_PRIMARY);
  test.key(CUI_KEY_Z, CUI_MOD_PRIMARY);
  test.expect(
    String.new(document.content.text) == "Title" &&
      document.content.style[0].kind == MD_H1,
    "Undo heading split restores original block");

  // List continuation, exit, and indentation.
  test.load("- AlphaBeta");
  editor.select(5, 5);
  test.frame(2);
  test.key(CUI_KEY_ENTER, 0);
  test.expect(String.new(document.content.text) == "Alpha\nBeta",
    "Enter splits list item at caret");
  test.expect(
    document.content.style[0].kind == MD_BULLET &&
      document.content.style[6].kind == MD_BULLET,
    "split item retains list style");
  editor.select(document.content.length, document.content.length);
  test.frame(2);
  test.key(CUI_KEY_ENTER, 0);
  test.expect(document.content.style[document.cursor].kind == MD_BULLET,
    "Enter at list end creates item");
  test.key(CUI_KEY_ENTER, 0);
  test.expect(document.content.style[document.cursor].kind == MD_PARAGRAPH,
    "Enter on empty item exits list");
  test.key(CUI_KEY_Z, CUI_MOD_PRIMARY);
  test.expect(document.content.style[document.cursor].kind == MD_BULLET,
    "Undo list exit restores empty item");
  test.load("- First\n- Second");
  editor.select(0, 6);
  test.frame(2);
  test.key(CUI_KEY_TAB, 0);
  if (document.content.style[0].depth != 1 ||
    document.content.style[6].depth != 0) {
    fprintf(stderr,
      "indent state: first=%d second=%d anchor=%d cursor=%d focus=%d\n",
      document.content.style[0].depth, document.content.style[6].depth,
        document.anchor,
      document.cursor, editor.focus);
  }
  test.expect(document.content.style[0].depth == 1 &&
    document.content.style[6].depth == 0,
    "Tab excludes item whose start is selection endpoint");
  test.key(CUI_KEY_Z, CUI_MOD_PRIMARY);
  test.expect(document.content.style[0].depth == 0 &&
    document.content.style[6].depth == 0,
    "Undo indentation restores depths");
  editor.select(6, 6);
  test.frame(2);
  test.key(CUI_KEY_BACKSPACE, 0);
  test.expect(String.new(document.content.text) == "First\nSecond" &&
                document.content.style[6].kind == MD_PARAGRAPH,
    "Backspace at list start removes list style first");
  test.key(CUI_KEY_BACKSPACE, 0);
  test.expect(String.new(document.content.text) == "FirstSecond" &&
                document.content.style[0].kind == MD_BULLET,
    "second Backspace merges into preceding block");

  // Link popover input ownership and return selection.
  test.load("Select these words");
  editor.select(0, 6);
  test.frame(2);
  test.click_rect(app.editor.controls[1]);
  test.expect(app.editor.link_dialog.open, "Link toolbar opens popover");
  String before = String.new(document.content.text);
  ui.input_key(CUI_KEY_NONE, false, 0);
  test.type("https://example.com");
  test.expect(before == String.new(document.content.text) &&
                strstr(editor.link_dialog.url.buffer, "https://example.com"),
    "link address receives input without changing document");
  test.key(CUI_KEY_ESCAPE, 0);
  test.expect(!app.editor.link_dialog.open, "Escape closes link popover");
  test.type("Chosen");
  test.expect(String.new(document.content.text) == "Chosen these words",
    "popover cancellation restores selection and typing focus");
  editor.select(0, 6);
  test.frame(30);
  test.click_rect(app.editor.controls[1]);
  test.expect(
    app.editor.link_dialog.open, "second Link popover opens after close animation");
  md_queue_key(ui, CUI_KEY_ESCAPE, 0);
  ui.input_text("Picked");
  test.frame(2);
  if (app.editor.link_dialog.open ||
      String.new(document.content.text) != "Picked these words") {
    fprintf(stderr,
      "Escape batch state: open=%d focus=%d text=%s anchor=%d cursor=%d\n",
      app.editor.link_dialog.open, editor.focus, document.content.text,
        document.anchor,
      document.cursor);
  }
  test.expect(
    !app.editor.link_dialog.open && String.new(document.content.text)
      == "Picked these words",
    "same-batch Escape then typing restores editor ownership");

  // Reflow and caret affinity at soft wraps.
  test.load(
    "A long paragraph with enough words to wrap across several visual rows. "
    "A second sentence adds enough content to test reflow after the viewport "
    "becomes smaller.");
  editor.select(7, 20);
  test.frame(2);
  int old_anchor = document.anchor, old_cursor = document.cursor;
  ui.set_viewport(720, 820, 1);
  test.frame(5);
  test.expect(document.anchor == old_anchor && document.cursor == old_cursor,
    "resize preserves selection offsets");
  editor.select(7, 7);
  test.frame(2);
  cui_rect first = {0}, next = {0};
  test.expect(editor.geometry(ui, 7, &first),
    "pre-navigation caret geometry after resize");
  test.key(CUI_KEY_DOWN, 0);
  test.expect(editor.geometry(ui, document.cursor, &next) && next.y > first.y,
    "Down follows reflowed visual row");
  test.key(CUI_KEY_UP, 0);
  test.expect(
    document.cursor == 7, "Up returns to same position after reflow");
  bool word_rows = editor.layout.line_count > 1;
  for (int i = 1; i < editor.layout.line_count; i++)
    if (document.content.text[editor.layout.lines[i].start] == ' ')
      word_rows = false;
  test.expect(word_rows, "wrapped rows do not start with a space");
  editor.select(0, 0);
  test.frame(2);
  int row_end = editor.layout.lines[0].end;
  cui_rect row_start = {0}, row_end_rect = {0};
  editor.geometry(ui, 0, &row_start);
  test.key(CUI_KEY_END, 0);
  editor.geometry(ui, document.cursor, &row_end_rect);
  test.expect(
    document.cursor == row_end && fabsf(row_end_rect.y - row_start.y) < 1,
    "End keeps upstream affinity at wrapped row boundary");
  test.key(CUI_KEY_RIGHT, 0);
  cui_rect downstream = {0};
  editor.geometry(ui, document.cursor, &downstream);
  test.expect(document.cursor == row_end && downstream.y > row_end_rect.y,
    "Right crosses wrap affinity without skipping a character");
  test.key(CUI_KEY_LEFT, 0);
  editor.geometry(ui, document.cursor, &row_end_rect);
  test.expect(
    document.cursor == row_end && fabsf(row_end_rect.y - row_start.y) < 1,
    "Left restores upstream wrap affinity");
  ui.input_mouse_move(row_end_rect.x, row_end_rect.y + row_end_rect.h / 2);
  ui.input_mouse_button(CUI_MOUSE_LEFT, true);
  ui.input_mouse_button(CUI_MOUSE_LEFT, false);
  test.frame(2);
  cui_rect clicked_wrap = {0};
  editor.geometry(ui, document.cursor, &clicked_wrap);
  test.expect(
    document.cursor == row_end && fabsf(clicked_wrap.y - row_start.y) < 1,
    "pointer click at wrapped row end preserves upstream affinity");

  test.check_code_wrap();

  // Wheel scrolling and sustained drag autoscroll.
  Buffer large = auto Buffer.new();
  for (int i = 0; i < 100; i++) {
    large.write(
      "Paragraph %d has enough text to occupy the document.\n\n".format(i));
  }
  test.load(large);
  editor.select(0, 0);
  test.frame(3);
  float paper_y = editor.rect.y;
  ui.input_mouse_move(editor.viewport.x + 80, editor.viewport.y + 80);
  ui.input_scroll(0, -8);
  test.frame(4);
  test.expect(editor.rect.y < paper_y - 1,
    "wheel scroll displaces actual canvas rectangle");
  test.expect(document.cursor == 0 && document.anchor == 0,
    "wheel scrolling preserves selection");
  ui.input_mouse_move(editor.viewport.x + 60, editor.viewport.y + 60);
  ui.input_mouse_button(CUI_MOUSE_LEFT, true);
  test.frame(2);
  ui.input_mouse_move(
    editor.viewport.x + 80, editor.viewport.y + editor.viewport.h + 40);
  test.frame(2);
  float drag_y = editor.rect.y;
  int drag_cursor = document.cursor;
  test.frame(20);
  test.expect(editor.rect.y < drag_y - 1 && document.cursor > drag_cursor,
    "stationary outside drag continues scrolling and extending selection");
  ui.input_mouse_button(CUI_MOUSE_LEFT, false);
  test.frame(30);
  float released_y = editor.rect.y;
  test.frame(10);
  if (editor.pointer.dragging || fabsf(editor.rect.y - released_y) >= 1) {
    fprintf(stderr, "Release state: dragging=%d before=%f after=%f\n",
      editor.pointer.dragging, released_y, editor.rect.y);
  }
  test.expect(!editor.pointer.dragging && fabsf(editor.rect.y - released_y) < 1,
    "released drag stops autoscroll");
  // The buffer contract: edits are written back; host changes are reloaded.
  test.load("Hello");
  editor.select(5, 5);
  test.frame(1);
  test.type(" world");
  test.expect(String.new(app.file.text.buffer).startswith("Hello world"),
    "typing writes Markdown back to the host buffer");
  editor.select(0, 5);
  test.frame(1);
  test.key(CUI_KEY_B, CUI_MOD_PRIMARY);
  test.expect(String.new(app.file.text.buffer).startswith("**Hello** world"),
    "formatting writes Markdown back to the host buffer");
  test.expect(app.result.can_undo && (app.result.marks & MD_BOLD),
    "result reports undo state and typing marks");
  app.file.text.set("## Replaced by host");
  test.frame(2);
  test.expect(String.new(document.content.text) == "Replaced by host" &&
                document.content.style[0].kind == MD_H2,
    "host buffer change reloads the document");
  test.expect(app.result.block == MD_H2, "result reports block at caret");

  // An edit that does not fit the buffer is refused and undone.
  size_t capacity = app.file.text.capacity;
  test.load("abc");
  app.file.text.capacity = strlen(app.file.text.buffer) + 2;
  editor.select(3, 3);
  test.frame(1);
  ui.input_text("defghij");
  test.frame(1);
  test.expect(app.result.refused, "result reports refused edit");
  test.frame(1);
  test.expect(String.new(document.content.text) == "abc" &&
                String.new(app.file.text.buffer).startswith("abc") &&
                !String.new(app.file.text.buffer).startswith("abcd"),
    "refused edit leaves document and buffer unchanged");
  // A refusal at the end of a typing burst keeps the bytes already written.
  test.load("abc");
  // The written text ends with a newline: "abcde\n" fits and "abcdef\n" does not.
  app.file.text.capacity = strlen("abcde\n") + 1;
  editor.select(3, 3);
  test.frame(1);
  ui.input_text("d");
  test.frame(1);
  ui.input_text("e");
  test.frame(1);
  ui.input_text("f");
  test.frame(2);
  test.expect(String.new(document.content.text) == "abcde" &&
                String.new(app.file.text.buffer) == "abcde\n" &&
                document.cursor == 5,
    "refused burst keeps the typed text that fit");
  ui.input_text("g");
  test.frame(2);
  test.expect(String.new(document.content.text) == "abcde" &&
                String.new(app.file.text.buffer) == "abcde\n",
    "edit after a refused burst does not shorten the buffer");
  test.key(CUI_KEY_Z, CUI_MOD_PRIMARY);
  test.frame(1);
  test.expect(String.new(document.content.text) == "abc" &&
                String.new(app.file.text.buffer).startswith("abc") &&
                !String.new(app.file.text.buffer).startswith("abcd"),
    "undo after a refused burst removes the burst");
  app.file.text.capacity = capacity;

  // A host text the document refuses is never overwritten.
  test.load("Earlier file");
  enum { TOO_LONG = MD_SOURCE_CAP };
  memset(app.file.text.buffer, 'a', TOO_LONG);
  app.file.text.buffer[TOO_LONG] = 0;
  test.frame(1);
  test.expect(app.result.refused && document.content.length == 0,
    "refused host text reports refusal and shows no earlier document");
  editor.select(0, 0);
  test.frame(1);
  ui.input_text("x");
  test.frame(2);
  test.expect(strlen(app.file.text.buffer) == TOO_LONG &&
                app.file.text.buffer[0] == 'a' && document.content.length == 0,
    "edit after a refused load leaves the host text unchanged");
  app.file.text.set("Loads again");
  test.frame(2);
  ui.input_text("Z");
  test.frame(2);
  test.expect(String.new(app.file.text.buffer).startswith("ZLoads again"),
    "a loadable host text restores editing");
  app.file.text.capacity = capacity;

  // Read-only keeps selection and copy; disabled takes no input.
  test.load("Fixed text");
  app.options.read_only = true;
  editor.select(0, 5);
  test.frame(1);
  test.type("Changed");
  test.key(CUI_KEY_B, CUI_MOD_PRIMARY);
  test.expect(String.new(document.content.text) == "Fixed text" &&
                !(document.content.style[0].marks & MD_BOLD),
    "read-only refuses typing and formatting");
  test.key(CUI_KEY_C, CUI_MOD_PRIMARY);
  test.expect(clipboard.str() == "Fixed", "read-only allows copy");
  app.options.read_only = false;
  app.options.disabled = true;
  test.frame(1);
  test.click_at(2);
  test.expect(!editor.focus && !app.result.focused,
    "disabled editor does not take focus");
  test.type("x");
  test.expect(String.new(document.content.text) == "Fixed text",
    "disabled editor refuses typing");
  app.options.disabled = false;
  test.frame(1);
  test.expect(
    editor.find("text") && document.anchor == 6 && document.cursor == 10,
    "find selects the next match");
  test.expect(!editor.find("missing"), "find reports no match");
  test.expect(
    editor.find("text") && document.anchor == 6 && document.cursor == 10,
    "find wraps from the end of the document");
  test.frame(2);

  app.options.presets = &app.catalog;
  test.click_rect(editor.settings_control);
  test.frame(6);
  cui_rect custom = {0};
  // Resolve the real item in CUI's popup ID scope.
  ui.id ("notes") ui.id ("toolbar") {
    ui.push_id_int((int)(ui.make_id("Settings") ^ 0x3E40u));
    custom = ui.get_rect(ui.make_id("Custom…"));
    ui.pop_id();
  }
  int previous_mode = editor.presets.mode;
  test.click_rect(custom);
  test.expect(editor.presets.mode != previous_mode && editor.presets.name.empty(),
    "Settings Custom opens with an empty style name");
  test.key(CUI_KEY_ESCAPE, 0);
  test.frame(4);
  screen.write_png("builds/editing-check.png");
  printf("Markdown component event checks: %d checks, %d failures\n",
    test.checks, test.failures);
  return test.failures ? 1 : 0;
}

static void ComponentCheck.check_code_wrap(ComponentCheck &test) {
  String body = "two longer words ".repeat(60);
  test.load(%"`$(body.strip())`");
  MdEditor editor = test.app.editor;
  MdDocument d = editor.document;
  int rows = editor.layout.line_count;
  bool at_word_boundaries = rows > 3;
  for (int i = 0; i < rows - 1; i++) {
    int end = editor.layout.lines[i].end;
    at_word_boundaries &= end > 0 &&
      (d.content.text[end] == ' ' || d.content.text[end - 1] == ' ');
  }
  test.expect(at_word_boundaries, "inline code wraps by words on each row");
}
