#include "app.x"
import "md_edit" with MdDocument, MD_BOLD;

typedef struct Fixture {
  Ui ui;
  Offscreen screen;
  MdApp app;
  MdInput input;
} *Fixture;

typedef struct TransitionCase {
  String name;
  bool (*run)(Fixture);
} TransitionCase;

int main(void) {
  TransitionCase cases[] = {
    {"ordered", ordered},
    {"modifier-order", modifier_order},
    {"bold-text", bold_text},
    {"text-bold", text_bold},
    {"apply-text", apply_text},
    {"remove-text", remove_text},
    {"escape-text", escape_text},
    {"cold-link-apply-text", cold_link_apply_text},
    {"source-click-text", source_click_text},
    {"source-programmatic-text", source_programmatic_text},
    {"disable-before-input", disable_before_input},
    {"readonly-before-input", readonly_before_input},
    {"blur-text", blur_text},
    {"repeat-left", repeat_left},
    {"escape-down-text", escape_down_text},
    {"save-down-excludes-editor", save_down_excludes_editor},
    {"save-escape-down-text", save_escape_down_text},
  };
  int failures = 0;
  for (int i = 0; i < sizeof cases / sizeof cases[0]; i++) {
    TransitionCase test = cases[i];
    Fixture fixture = make_fixture("abcd");
    defer close_fixture(fixture);
    bool ok = test.run(fixture);
    printf("%s,%s\n", test.name, ok ? "PASS" : "FAIL");
    failures += !ok;
  }
  return failures ? 1 : 0;
}

static void draw(Ui ui, void *state) {
  MdApp app = state;
  app.draw(ui);
}

static bool route(Ui ui, void *state, const cui_input_event *event) {
  MdApp app = state;
  return app.event(ui, event);
}
static void frame(Fixture fixture) {
  fixture.ui.begin_frame(0);
  fixture.input.draw(draw, route, fixture.app);
}
static void key(Fixture fixture, cui_key key, int mods) {
  fixture.ui.input_key(key, true, mods);
  fixture.ui.input_key(key, false, mods);
}
static void click(Fixture fixture, cui_rect rect) {
  if (rect.w <= 0 || rect.h <= 0) {
    fprintf(stderr, "missing target geometry\n");
    abort();
  }
  fixture.ui.input_mouse_move(rect.x + rect.w / 2, rect.y + rect.h / 2);
  fixture.ui.input_mouse_button(CUI_MOUSE_LEFT, true);
  fixture.ui.input_mouse_button(CUI_MOUSE_LEFT, false);
}
// Opens Settings and clicks the Source toggle, the second View toggle.
static void click_source_toggle(Fixture fixture) {
  MdEditor editor = fixture.app.editor;
  click(fixture, editor.settings_control);
  frame(fixture); frame(fixture);
  cui_rect group = editor.view_control;
  int count = editor.ui_theme_control ? 3 : 2;
  click(fixture, (cui_rect){group.x + group.w / count, group.y, group.w / count, group.h});
  frame(fixture);
  if (editor.appearance_open) key(fixture, CUI_KEY_ESCAPE, 0);
}
static Fixture make_fixture(String text) {
  Fixture fixture = xcalloc(1, sizeof *fixture);
  fixture.screen = Offscreen.open(1040, 820);
  fixture.ui = fixture.screen.ui();
  fixture.ui.set_reduced_motion(true);
  fixture.app = MdApp.new(text);
  fixture.input = MdInput.new(fixture.ui);
  fixture.input.needs_reconcile = md_reconcile;
  fixture.input.after_frame = md_sync_owner;
  for (int i = 0; i < 5; i++) frame(fixture);
  fixture.app.editor.select(1, 3);
  frame(fixture);
  return fixture;
}
static void close_fixture(Fixture fixture) {
  fixture.input.close();
  fixture.app.close();
  fixture.screen.close();
  xfree(fixture);
}
static void open_link(Fixture fixture) {
  click(fixture, fixture.app.editor.controls[1]);
  frame(fixture);
  for (int i = 0; i < 3; i++) frame(fixture);
}
static bool same(Fixture fixture,
  const char *text) => !strcmp(fixture.app.editor.document.content.text, text);

static bool ordered(Fixture fixture) {
  MdEditor editor = fixture.app.editor;
  MdDocument document = editor.document;
  editor.select(0, 4);
  frame(fixture);
  fixture.ui.input_text("A");
  key(fixture, CUI_KEY_LEFT, 0);
  fixture.ui.input_text("B");
  frame(fixture);
  return same(fixture, "BA") && document.cursor == 1;
}

static bool modifier_order(Fixture fixture) {
  MdEditor editor = fixture.app.editor;
  MdDocument document = editor.document;
  editor.select(0, 4);
  frame(fixture);
  fixture.ui.input_text("A");
  key(fixture, CUI_KEY_B, CUI_MOD_PRIMARY);
  fixture.ui.input_key(CUI_KEY_NONE, false, 0);
  fixture.ui.input_text("B");
  key(fixture, CUI_KEY_B, CUI_MOD_PRIMARY);
  fixture.ui.input_key(CUI_KEY_NONE, false, 0);
  fixture.ui.input_text("C");
  frame(fixture);
  return same(fixture, "ABC") && !document.content.style[0].marks &&
         (document.content.style[1].marks & MD_BOLD) &&
           !document.content.style[2].marks;
}

static bool bold_text(Fixture fixture) {
  MdEditor editor = fixture.app.editor;
  MdDocument document = editor.document;
  click(fixture, fixture.app.editor.controls[0]);
  fixture.ui.input_text("X");
  frame(fixture);
  return same(fixture, "aXd") && (document.content.style[1].marks & MD_BOLD) &&
         editor.focus;
}

static bool text_bold(Fixture fixture) {
  MdEditor editor = fixture.app.editor;
  MdDocument document = editor.document;
  fixture.ui.input_text("X");
  click(fixture, fixture.app.editor.controls[0]);
  frame(fixture);
  return same(fixture, "aXd") && editor.focus && document.cursor == 2;
}

static bool apply_text(Fixture fixture) {
  MdEditor editor = fixture.app.editor;
  MdDocument document = editor.document;
  open_link(fixture);
  key(fixture, CUI_KEY_A, CUI_MOD_PRIMARY);
  fixture.ui.input_key(CUI_KEY_NONE, false, 0);
  fixture.ui.input_text("https://example.test");
  click(fixture, fixture.app.editor.controls[2]);
  fixture.ui.input_text("X");
  frame(fixture);
  return same(fixture, "aXd") && !fixture.app.editor.link_dialog.open &&
         editor.focus && document.content.style[1].link;
}

static bool remove_text(Fixture fixture) {
  MdEditor editor = fixture.app.editor;
  MdDocument document = editor.document;
  editor.set_link("https://example.test");
  frame(fixture);
  open_link(fixture);
  click(fixture, fixture.app.editor.controls[4]);
  fixture.ui.input_text("X");
  frame(fixture);
  return same(fixture, "aXd") && !fixture.app.editor.link_dialog.open &&
         editor.focus && !document.content.style[1].link;
}

static bool escape_text(Fixture fixture) {
  MdEditor editor = fixture.app.editor;
  open_link(fixture);
  key(fixture, CUI_KEY_ESCAPE, 0);
  fixture.ui.input_text("X");
  frame(fixture);
  return same(fixture, "aXd") && !fixture.app.editor.link_dialog.open &&
    editor.focus;
}

static bool cold_link_apply_text(Fixture fixture) {
  MdEditor editor = fixture.app.editor;
  MdDocument document = editor.document;
  cui_rect apply;
  {
    Fixture guide = make_fixture("abcd");
    defer close_fixture(guide);
    open_link(guide);
    apply = guide.app.editor.controls[2];
  }
  click(fixture, fixture.app.editor.controls[1]);
  key(fixture, CUI_KEY_A, CUI_MOD_PRIMARY);
  fixture.ui.input_key(CUI_KEY_NONE, false, 0);
  fixture.ui.input_text("https://example.test");
  click(fixture, apply);
  fixture.ui.input_text("X");
  frame(fixture);
  return same(fixture, "aXd") && !fixture.app.editor.link_dialog.open &&
         editor.focus && document.content.style[1].link;
}

static bool source_click_text(Fixture fixture) {
  MdEditor editor = fixture.app.editor;
  click_source_toggle(fixture);
  fixture.ui.input_text("X");
  frame(fixture);
  return same(fixture, "aXd") && editor.source_view && editor.focus;
}

static bool source_programmatic_text(Fixture fixture) {
  MdEditor editor = fixture.app.editor;
  editor.set_source_view(true);
  frame(fixture);
  fixture.ui.input_text("X");
  frame(fixture);
  return same(fixture, "aXd") && editor.source_view && editor.focus;
}

static bool disable_before_input(Fixture fixture) {
  MdEditor editor = fixture.app.editor;
  fixture.app.options.disabled = true;
  fixture.ui.input_text("X");
  frame(fixture);
  return same(fixture, "abcd") && !editor.focus;
}

static bool readonly_before_input(Fixture fixture) {
  fixture.app.options.read_only = true;
  fixture.ui.input_text("X");
  frame(fixture);
  return same(fixture, "abcd");
}

static bool blur_text(Fixture fixture) {
  fixture.ui.input_focus(false);
  fixture.ui.input_text("X");
  frame(fixture);
  return same(fixture, "abcd");
}

static bool repeat_left(Fixture fixture) {
  MdEditor editor = fixture.app.editor;
  editor.select(4, 4);
  frame(fixture);
  fixture.ui.input_key(CUI_KEY_LEFT, true, 0);
  fixture.ui.input_key(CUI_KEY_LEFT, true, 0);
  fixture.ui.input_key(CUI_KEY_LEFT, false, 0);
  fixture.ui.input_text("X");
  frame(fixture);
  return same(fixture, "abXcd");
}

static bool escape_down_text(Fixture fixture) {
  MdEditor editor = fixture.app.editor;
  open_link(fixture);
  fixture.ui.input_key(CUI_KEY_ESCAPE, true, 0);
  fixture.ui.input_text("X");
  frame(fixture);
  return same(fixture, "aXd") && !fixture.app.editor.link_dialog.open &&
    editor.focus;
}

static bool save_down_excludes_editor(Fixture fixture) {
  Ui ui = fixture.ui;
  ui.input_key(CUI_KEY_S, true, CUI_MOD_PRIMARY);
  ui.input_text("file.md");
  ui.input_key(CUI_KEY_S, false, CUI_MOD_PRIMARY);
  frame(fixture);
  return (fixture.app.file.dialog in %<save error>) && !fixture.app.editor.focus &&
    same(fixture, "abcd");
}

static bool save_escape_down_text(Fixture fixture) {
  key(fixture, CUI_KEY_S, CUI_MOD_PRIMARY);
  frame(fixture);
  if (!(fixture.app.file.dialog in %<save error>)) return false;
  Ui ui = fixture.ui;
  ui.input_key(CUI_KEY_ESCAPE, true, 0);
  ui.input_text("X");
  ui.input_key(CUI_KEY_ESCAPE, false, 0);
  frame(fixture);
  return !(fixture.app.file.dialog in %<save error>) && fixture.app.editor.focus &&
    same(fixture, "aXd");
}
