#include "app.x"
import "md_edit" with MdCommand, MdDocument, MdLine, MdPosition, MdLinkRequest, MD_BOLD, MD_BULLET,
  MD_DONE, MD_FRAMED, MD_H1, MD_H2, MD_ITALIC, MD_ORDERED, MD_PARAGRAPH, MD_TASK;

typedef struct Fixture {
  Ui ui;
  Offscreen screen;
  MdApp app;
  MdInput input;
  char clipboard[1024];
  int clipboard_writes;
} *Fixture;
typedef struct DispatchChecks {
  int count, failures;
} DispatchChecks;
int main(void) {
  DispatchChecks checks = {0};
  spelling_quality(checks);
  writing_rules(checks);
  review_case(checks);
  review_pointer_case(checks);
  coedit_case(checks);
  inline_review_case(checks);
  review_lifecycle(checks);
  block_menu_case(checks);
  component_options(checks);
  incremental_find_case(checks);
  find_filters_case(checks);
  file_and_settings_menu_case(checks);
  new_then_text_case(checks);
  appearance_panel_case(checks);
  page_edge_case(checks);
  task_checkbox_case(checks);
  auto_hide_cases(checks);
  numbered_icon_case(checks);
  copy_and_scrolled_hide_cases(checks);
  toolbar_undo_after_paste(checks);
  formatted_clipboard_round_trip(checks);
  clipboard_across_views(checks);
  portable_clipboard_cases(checks);
  external_clipboard_cases(checks);
  clipboard_quote_conversion(checks);
  empty_clipboard_preserves_selection(checks);
  empty_copy_preserves_clipboard(checks);
  saved_state_case(checks);
  editor_cases(checks);
  keyboard_cases(checks);
  format_shortcut_history(checks);
  wrapped_line_keys(checks);
  host_cases(checks);
  state_cases(checks);
  held_default_case(checks);
  printf("TOTAL,%d,%d\n", checks.count, checks.failures);
  return checks.failures ? 1 : 0;
}

static void DispatchChecks.expect(
  DispatchChecks &checks, String name, bool ok) {
  checks.count++;
  printf("%s,%s\n", name, ok ? "PASS" : "FAIL");
  checks.failures += !ok;
}
static void draw(Ui ui, void *data) {
  MdApp app = data;
  app.draw(ui);
}

static bool route(Ui ui, void *data, const cui_input_event *event) {
  MdApp app = data;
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
static void click(Fixture fixture, cui_rect r) {
  fixture.ui.input_mouse_move(r.x + r.w / 2, r.y + r.h / 2);
  fixture.ui.input_mouse_button(CUI_MOUSE_LEFT, true);
  fixture.ui.input_mouse_button(CUI_MOUSE_LEFT, false);
}
// Opens Settings and clicks one View toggle: 0 Pinned, 1 Source, 2 Dark.
static void toggle_view(Fixture fixture, int item) {
  MdEditor editor = fixture.app.editor;
  click(fixture, editor.settings_control);
  frame(fixture); frame(fixture);
  cui_rect group = editor.view_control;
  int count = editor.ui_theme_control ? 3 : 2;
  click(fixture, (cui_rect){group.x + group.w * item / count, group.y, group.w / count, group.h});
  frame(fixture);
  if (editor.appearance_open) key(fixture, CUI_KEY_ESCAPE, 0);
  frame(fixture);
}
static void set_clipboard(void *user, const char *text) {
  Fixture fixture = user;
  fixture.clipboard_writes++;
  snprintf(fixture.clipboard, sizeof fixture.clipboard, "%s", text);
}

static const char *get_clipboard(void *user) {
  Fixture fixture = user;
  return fixture.clipboard;
}

static Fixture make_fixture(const char *text) {
  Fixture fixture = xcalloc(1, sizeof *fixture);
  fixture.screen = Offscreen.open(1040, 820);
  fixture.ui = fixture.screen.ui();
  fixture.ui.set_reduced_motion(true);
  memcpy(fixture.clipboard, "* ", sizeof "* ");
  fixture.ui.set_platform((cui_platform_iface){.user = fixture,
    .get_clipboard = get_clipboard,
    .set_clipboard = set_clipboard});
  fixture.app = MdApp.new(text);
  fixture.input = MdInput.new(fixture.ui);
  fixture.input.needs_reconcile = md_reconcile;
  fixture.input.after_frame = md_sync_owner;
  for (int i = 0; i < 5; i++) frame(fixture);
  fixture.app.editor.select(0, fixture.app.editor.document.content.length);
  frame(fixture);
  return fixture;
}
static void close_fixture(Fixture fixture) {
  fixture.input.close();
  fixture.app.close();
  fixture.screen.close();
  xfree(fixture);
}
typedef struct Mapping {
  Symbol mode, kind;
  cui_key key;
  int arg;
  bool release, text;
} Mapping;
static Symbol override(void *data, const cui_input_event *event,
  MdCommand *out) {
  Mapping *m = data;
  if (m.text ? event.kind != CUI_INPUT_TEXT
             : (event.kind != CUI_INPUT_KEY || event.key != m.key ||
                 event.down == m.release))
    return <default>;
  *out = (MdCommand){.kind = m.kind, .argument = m.arg};
  return m.mode;
}
typedef struct LinkLog {
  int calls;
  MdLinkRequest request;
  void (*next)(void *, const MdLinkRequest *);
  void *user;
} LinkLog;
static void record_link(void *data, const MdLinkRequest *request) {
  LinkLog *log = data;
  log.calls++;
  log.request = *request;
  if (log.next) log.next(log.user, request);
}
static void editor_cases(DispatchChecks &checks) {
  Fixture fixture = make_fixture("abcd");
  MdEditor editor = fixture.app.editor;
  key(fixture, CUI_KEY_B, CUI_MOD_PRIMARY);
  frame(fixture);
  checks.expect("key-command", (editor.document.content.style[0].marks & MD_BOLD));
  click(fixture, fixture.app.editor.controls[0]);
  frame(fixture);
  checks.expect(
    "toolbar-same-command", !(editor.document.content.style[0].marks & MD_BOLD));
  editor.command(
    fixture.ui, (MdCommand){.kind = <format>, .argument = MD_BOLD});
  frame(fixture);
  checks.expect(
    "programmatic-same-command", (editor.document.content.style[0].marks & MD_BOLD));
  close_fixture(fixture);

  foreach (Symbol mode in %(<command> <consume> <decline>)) {
    fixture = make_fixture("abcd");
    editor = fixture.app.editor;
    Mapping mapping = {
      .mode = mode, .key = CUI_KEY_B, .kind = <format>, .arg = MD_ITALIC};
    editor.keymap = override;
    editor.keymap_user = &mapping;
    if (mode != <command>) mapping.key = CUI_KEY_S;
    key(fixture, mapping.key, CUI_MOD_PRIMARY);
    frame(fixture);
    if (mode == <command>)
      checks.expect("override-replaces-default",
        (editor.document.content.style[0].marks & MD_ITALIC) &&
          !(editor.document.content.style[0].marks & MD_BOLD));
    if (mode == <consume>)
      checks.expect("override-consumes",
        !editor.document.content.style[0].marks && !fixture.app.file.dialog);
    if (mode == <decline>)
      checks.expect("override-declines",
        !editor.document.content.style[0].marks && (fixture.app.file.dialog in %<save error>));
    close_fixture(fixture);
  }
  fixture = make_fixture("abcd");
  key(fixture, CUI_KEY_S, CUI_MOD_PRIMARY);
  frame(fixture);
  checks.expect("application-save-fallback", (fixture.app.file.dialog in %<save error>));
  close_fixture(fixture);
  fixture = make_fixture("abcd");
  editor = fixture.app.editor;
  editor.link_dialog.request_link = NULL;
  fixture.ui.input_key(CUI_KEY_K, true, CUI_MOD_SUPER);
  frame(fixture);
  checks.expect("default-link-popover-consumes",
    fixture.app.editor.link_dialog.open &&
      !fixture.ui.key_action_down(CUI_KEY_K));
  close_fixture(fixture);
  fixture = make_fixture("abcd");
  editor = fixture.app.editor;
  key(fixture, CUI_KEY_B, CUI_MOD_PRIMARY | CUI_MOD_ALT);
  frame(fixture);
  checks.expect("exact-modifier-match", !editor.document.content.style[0].marks);
  close_fixture(fixture);
  fixture = make_fixture("abcd");
  editor = fixture.app.editor;
  editor.select(1, 3);
  frame(fixture);
  LinkLog log = {.next = editor.link_dialog.request_link,
    .user = editor.link_dialog.request_user};
  editor.link_dialog.request_link = record_link;
  editor.link_dialog.request_user = &log;
  fixture.ui.input_key(CUI_KEY_K, true, CUI_MOD_SUPER);
  fixture.ui.input_key(CUI_KEY_K, true, CUI_MOD_SUPER);
  fixture.ui.input_key(CUI_KEY_K, false, CUI_MOD_SUPER);
  frame(fixture);
  checks.expect("typed-host-request-once",
    log.calls == 1 && !fixture.app.editor.link_dialog.open &&
      log.request.editor == editor && log.request.anchor == 1 &&
      log.request.cursor == 3);
  editor.link_dialog.request_link = NULL;
  key(fixture, CUI_KEY_K, CUI_MOD_SUPER);
  frame(fixture);
  key(fixture, CUI_KEY_S, CUI_MOD_PRIMARY);
  frame(fixture);
  checks.expect("modal-blocks-background-shortcut", !fixture.app.file.dialog);
  close_fixture(fixture);

  fixture = make_fixture("");
  editor = fixture.app.editor;
  fixture.ui.input_text("*");
  frame(fixture);
  fixture.ui.input_text(" ");
  frame(fixture);
  checks.expect("typed-prefix",
    editor.document.content.length == 0 && editor.document.cursor == 0 &&
      editor.document.content.style[0].kind == MD_BULLET &&
      strstr(fixture.app.file.text.buffer, "-") != NULL);
  key(fixture, CUI_KEY_Z, CUI_MOD_PRIMARY);
  frame(fixture);
  checks.expect(
    "prefix-undo", !strcmp(editor.document.content.text, "*") &&
                     editor.document.content.style[0].kind == MD_PARAGRAPH);
  key(fixture, CUI_KEY_Z, CUI_MOD_PRIMARY | CUI_MOD_SHIFT);
  frame(fixture);
  checks.expect("prefix-redo",
    editor.document.content.length == 0 &&
      editor.document.content.style[0].kind == MD_BULLET);
  close_fixture(fixture);
  fixture = make_fixture("");
  editor = fixture.app.editor;
  key(fixture, CUI_KEY_V, CUI_MOD_PRIMARY);
  frame(fixture);
  checks.expect(
    "paste-interprets-markdown-prefix", !editor.document.content.length &&
                          editor.document.content.style[0].kind == MD_BULLET);
  close_fixture(fixture);
  fixture = make_fixture("");
  editor = fixture.app.editor;
  fixture.ui.input_text("* ");
  frame(fixture);
  fixture.ui.input_text("\xc3\xa9\xe4\xb8\xad\xf0\x9f\x99\x82");
  frame(fixture);
  checks.expect("multi-codepoint-and-unicode",
    !strcmp(editor.document.content.text, "\xc3\xa9\xe4\xb8\xad\xf0\x9f\x99\x82") &&
      editor.document.content.style[0].kind == MD_BULLET);
  close_fixture(fixture);
  fixture = make_fixture("abcd");
  editor = fixture.app.editor;
  Mapping textmap = {.mode = <command>,
    .kind = <move>,
    .arg = CUI_KEY_RIGHT,
    .text = true};
  editor.select(0, 0);
  frame(fixture);
  editor.keymap = override;
  editor.keymap_user = &textmap;
  fixture.ui.input_text("j");
  frame(fixture);
  checks.expect("text-map-programmatic-command",
    !strcmp(editor.document.content.text, "abcd") &&
      editor.document.cursor == 1);
  close_fixture(fixture);

  fixture = make_fixture("abcd");
  editor = fixture.app.editor;
  fixture.app.options.read_only = true;
  key(fixture, CUI_KEY_B, CUI_MOD_PRIMARY);
  fixture.ui.input_text("X");
  key(fixture, CUI_KEY_BACKSPACE, 0);
  key(fixture, CUI_KEY_V, CUI_MOD_PRIMARY);
  frame(fixture);
  checks.expect("readonly-blocks-mutation",
    !strcmp(editor.document.content.text, "abcd") &&
      !editor.document.content.style[0].marks &&
      !fixture.app.file.dialog);
  key(fixture, CUI_KEY_C, CUI_MOD_PRIMARY);
  frame(fixture);
  checks.expect("readonly-copy", !strcmp(fixture.clipboard, "abcd"));
  key(fixture, CUI_KEY_RIGHT, 0);
  frame(fixture);
  checks.expect("readonly-navigation",
    editor.document.cursor == 4 && editor.document.anchor == 4);
  close_fixture(fixture);
  fixture = make_fixture("abcd");
  editor = fixture.app.editor;
  fixture.ui.input_key(CUI_KEY_B, true, CUI_MOD_PRIMARY);
  fixture.ui.input_key(CUI_KEY_B, true, CUI_MOD_PRIMARY);
  fixture.ui.input_key(CUI_KEY_B, false, CUI_MOD_PRIMARY);
  frame(fixture);
  checks.expect(
    "toggle-does-not-repeat", (editor.document.content.style[0].marks & MD_BOLD));
  editor.select(4, 4);
  frame(fixture);
  fixture.ui.input_key(CUI_KEY_LEFT, true, 0);
  fixture.ui.input_key(CUI_KEY_LEFT, true, 0);
  fixture.ui.input_key(CUI_KEY_LEFT, false, 0);
  frame(fixture);
  checks.expect("navigation-repeats", editor.document.cursor == 2);
  close_fixture(fixture);
  fixture = make_fixture("abcd");
  editor = fixture.app.editor;
  fixture.ui.input_focus(false);
  key(fixture, CUI_KEY_B, CUI_MOD_PRIMARY);
  key(fixture, CUI_KEY_S, CUI_MOD_PRIMARY);
  fixture.ui.input_text("BAD");
  frame(fixture);
  checks.expect("inactive-window-no-actions",
    !editor.document.content.style[0].marks && !fixture.app.file.dialog &&
      !strcmp(editor.document.content.text, "abcd"));
  close_fixture(fixture);
  fixture = make_fixture("- item");
  editor = fixture.app.editor;
  editor.select(0, 0);
  frame(fixture);
  key(fixture, CUI_KEY_TAB, 0);
  frame(fixture);
  checks.expect(
    "list-tab-indent", editor.document.content.style[0].depth == 1 &&
                         fixture.ui.component_has_input(editor.focus_id));
  key(fixture, CUI_KEY_TAB, CUI_MOD_SHIFT);
  frame(fixture);
  checks.expect("list-shift-tab-outdent", editor.document.content.style[0].depth == 0);
  key(fixture, CUI_KEY_Z, CUI_MOD_SUPER);
  frame(fixture);
  checks.expect("undo-list-outdent", editor.document.content.style[0].depth == 1);
  key(fixture, CUI_KEY_Z, CUI_MOD_SUPER | CUI_MOD_SHIFT);
  frame(fixture);
  checks.expect("redo-list-outdent", editor.document.content.style[0].depth == 0);
  close_fixture(fixture);
  fixture = make_fixture("```\ncode\n```");
  editor = fixture.app.editor;
  editor.select(0, 0);
  frame(fixture);
  key(fixture, CUI_KEY_TAB, 0);
  frame(fixture);
  checks.expect(
    "code-block-tab-text", !strncmp(editor.document.content.text, "    code",
      8) &&
                             fixture.ui.component_has_input(editor.focus_id));
  key(fixture, CUI_KEY_Z, CUI_MOD_SUPER);
  frame(fixture);
  checks.expect("undo-code-tab", !strcmp(editor.document.content.text, "code"));
  key(fixture, CUI_KEY_Z, CUI_MOD_SUPER | CUI_MOD_SHIFT);
  frame(fixture);
  checks.expect("redo-code-tab", !strcmp(editor.document.content.text, "    code"));
  close_fixture(fixture);
}

typedef struct Host {
  MdEditor first_editor, second_editor;
  TextField first, second;
  bool modal, builtin;
  int escape_fallback, app_shortcuts;
  Ui ui;
  MdInput input;
  Offscreen screen;
} *Host;
static void host_body(Host host, Ui ui) {
  if (host.builtin)
    ui.code_editor("code", host.first, height: 200);
  else
    host.first_editor.draw(ui, "a", host.first.buffer, host.first.capacity,
      (MdEditorOptions){.height = 200});
  host.second_editor.draw(ui, "b", host.second.buffer, host.second.capacity,
    (MdEditorOptions){.height = 200});
}
static void host_draw(Ui ui, void *data) {
  Host host = data;
  if (host.modal) {
    ui.button("Outside");
    ui.dialog ("Host", host.modal, width: 700) host_body(host, ui);
  } else
    ui.column (width: fill, height: fill) host_body(host, ui);
}
static bool host_route(Ui ui, void *data, const cui_input_event *event) {
  Host host = data;
  if (!ui.window_focused()) {
    host.first_editor.ownership(false);
    host.second_editor.ownership(false);
    return false;
  }
  if (!host.builtin && host.first_editor.event(ui, event)) return true;
  if (host.second_editor.event(ui, event)) return true;
  if (event.kind != CUI_INPUT_KEY || !event.down || ui.input_repeated())
    return false;
  if (event.key == CUI_KEY_ESCAPE) {
    host.escape_fallback++;
    host.modal = false;
    return true;
  }
  if (host.modal || event.key != CUI_KEY_S || event.mods != CUI_MOD_PRIMARY)
    return false;
  host.app_shortcuts++;
  return true;
}
static void host_sync(Ui ui, void *data) {
  Host host = data;
  if (host.builtin)
    host.first_editor.ownership(false);
  else
    host.first_editor.sync_focus(ui);
  host.second_editor.sync_focus(ui);
}
static void host_frame(Host host) {
  host.ui.begin_frame(0);
  host.input.draw(host_draw, host_route, host);
}
static Host make_host(bool modal, bool builtin) {
  Host host = xcalloc(1, sizeof *host);
  host.first_editor = MdEditor.new();
  host.second_editor = MdEditor.new();
  host.first = TextField.new(4096);
  host.second = TextField.new(4096);
  host.first.set("first");
  host.second.set("second");
  host.modal = modal;
  host.builtin = builtin;
  host.screen = Offscreen.open(1040, 820);
  host.ui = host.screen.ui();
  host.ui.set_reduced_motion(true);
  host.input = MdInput.new(host.ui);
  host.input.after_frame = host_sync;
  for (int i = 0; i < 5; i++) host_frame(host);
  if (!builtin) {
    host.first_editor.select(0, 0);
    host_frame(host);
  }
  return host;
}
static void host_key(Host host, cui_key key, int mods) {
  host.ui.input_key(key, true, mods);
  host.ui.input_key(key, false, mods);
  host_frame(host);
}
static void close_host(Host host) {
  host.input.close();
  host.first_editor.close();
  host.second_editor.close();
  xfree(host.first.buffer);
  xfree(host.first);
  xfree(host.second.buffer);
  xfree(host.second);
  host.screen.close();
  xfree(host);
}
static void host_cases(DispatchChecks &checks) {
  Host host = make_host(false, false);
  host_key(host, CUI_KEY_TAB, 0);
  checks.expect("paragraph-tab-keeps-editor-focus",
    host.ui.component_has_input(host.first_editor.focus_id));
  host_key(host, CUI_KEY_TAB, CUI_MOD_SHIFT);
  checks.expect("paragraph-shift-tab-keeps-editor-focus",
    host.ui.component_has_input(host.first_editor.focus_id));
  Mapping release = {.mode = <command>,
    .key = CUI_KEY_F5,
    .kind = <format>,
    .arg = MD_BOLD,
    .release = true};
  host.first_editor.keymap = host.second_editor.keymap = override;
  host.first_editor.keymap_user = host.second_editor.keymap_user = &release;
  host.ui.input_key(CUI_KEY_F5, true, 0);
  host_frame(host);
  host.second_editor.request_focus();
  host_frame(host);
  host.ui.input_key(CUI_KEY_F5, false, 0);
  host_frame(host);
  checks.expect("focus-transfer-cancels-release",
    !(host.first_editor.document.typing.marks & MD_BOLD) &&
      !(host.second_editor.document.typing.marks & MD_BOLD) &&
      !host.ui.key_down(CUI_KEY_F5));
  checks.expect(
    "focus-loss-notified", !host.first_editor.input_owned &&
                             !host.first_editor.owned_keys[CUI_KEY_F5]);
  host.ui.input_key(CUI_KEY_F5, true, 0);
  host_frame(host);
  host.first_editor.request_focus();
  host_frame(host);
  host.second_editor.request_focus();
  host_frame(host);
  host.ui.input_key(CUI_KEY_F5, false, 0);
  host_frame(host);
  checks.expect("empty-submission-focus-roundtrip",
    !(host.first_editor.document.typing.marks & MD_BOLD) &&
      !(host.second_editor.document.typing.marks & MD_BOLD));
  host.first_editor.request_focus();
  host_frame(host);
  host.ui.input_key(CUI_KEY_F5, true, 0);
  host_frame(host);
  host.second_editor.request_focus();
  host_frame(host);
  host.ui.input_key(CUI_KEY_F5, true, 0);
  host_frame(host);
  host.ui.input_key(CUI_KEY_F5, false, 0);
  host_frame(host);
  checks.expect("repeat-after-transfer-does-not-arm-release",
    !(host.first_editor.document.typing.marks & MD_BOLD) &&
      !(host.second_editor.document.typing.marks & MD_BOLD));
  host.ui.input_key(CUI_KEY_F5, true, 0);
  host.ui.input_key(CUI_KEY_F5, false, 0);
  host_frame(host);
  checks.expect("owned-release-binding",
    host.second_editor.document.typing.marks & MD_BOLD);
  Mapping bmap = {.mode = <command>,
    .key = CUI_KEY_B,
    .kind = <format>,
    .arg = MD_ITALIC};
  host.second_editor.keymap_user = &bmap;
  host_key(host, CUI_KEY_B, CUI_MOD_PRIMARY);
  checks.expect(
    "new-owner-map", host.second_editor.document.typing.marks & MD_ITALIC);
  close_host(host);
  host = make_host(true, false);
  host.first_editor.suggestion = true;
  host_key(host, CUI_KEY_ESCAPE, 0);
  checks.expect("suggestion-escape-first",
    !host.first_editor.suggestion && host.modal && !host.escape_fallback);
  host_key(host, CUI_KEY_ESCAPE, 0);
  checks.expect(
    "second-escape-host", !host.modal && host.escape_fallback == 1);
  close_host(host);
  host = make_host(true, false);
  host_key(host, CUI_KEY_TAB, 0);
  checks.expect("modal-editor-tab-keeps-focus",
    host.ui.component_has_input(host.first_editor.focus_id));
  host_key(host, CUI_KEY_TAB, CUI_MOD_SHIFT);
  checks.expect("modal-editor-shift-tab-keeps-focus",
    host.ui.component_has_input(host.first_editor.focus_id));
  host_key(host, CUI_KEY_S, CUI_MOD_PRIMARY);
  checks.expect("modal-fallback-confined", !host.app_shortcuts);
  close_host(host);
  host = make_host(false, true);
  host_key(host, CUI_KEY_TAB, 0);
  cui_id owner = host.ui.focused_id();
  host_key(host, CUI_KEY_TAB, 0);
  checks.expect("builtin-code-editor-tab",
    host.ui.focused_id() == owner && strcmp(host.first.buffer, "first") != 0);
  close_host(host);
}
static bool state_route(Ui ui, void *data, const cui_input_event *event) {
  (void)ui;
  bool *consume_all = data;
  return *consume_all || !event.down;
}
// Exercise CUI's physical and actionable key state beneath the input queue.
static void state_cases(DispatchChecks &checks) {
  Offscreen screen = auto Offscreen.open(200, 100);
  Ui ui = screen.ui();
  bool all = false;
  cui_input_event e = {.kind = CUI_INPUT_KEY,
    .key = CUI_KEY_F5,
    .down = true,
    .mods = CUI_MOD_SHIFT};
  ui.begin_frame(0);
  cui_dispatch_input(ui, &e, state_route, &all);
  ui.end_frame();
  checks.expect("unhandled-down-state", ui.key_down(CUI_KEY_F5));
  e.down = false;
  e.mods = 0;
  ui.begin_frame(0);
  cui_dispatch_input(ui, &e, state_route, &all);
  ui.end_frame();
  checks.expect(
    "handled-up-clears-state", !ui.key_down(CUI_KEY_F5) && ui.key_mods() == 0);
  all = true;
  e.key = CUI_KEY_SPACE;
  e.down = true;
  ui.begin_frame(0);
  cui_dispatch_input(ui, &e, state_route, &all);
  ui.end_frame();
  checks.expect("consumption-separates-held-actions",
    ui.key_down(CUI_KEY_SPACE) && !ui.key_action_down(CUI_KEY_SPACE));
  e.key = CUI_KEY_NONE;
  e.down = false;
  e.mods = CUI_MOD_ALT;
  ui.begin_frame(0);
  cui_dispatch_input(ui, &e, state_route, &all);
  ui.end_frame();
  checks.expect("modifier-only-state", ui.key_mods() == CUI_MOD_ALT);
  e = (cui_input_event){.kind = CUI_INPUT_FOCUS, .focused = false};
  ui.begin_frame(0);
  cui_dispatch_input(ui, &e, state_route, &all);
  ui.end_frame();
  checks.expect("blur-clears-held-state", !ui.key_down(CUI_KEY_SPACE));
}
// Raw dispatch leaves NULL routes in place for the default-action cases.
static void held_default_case(DispatchChecks &checks) {
  for (int consumed = 0; consumed < 3; consumed++) {
    Offscreen screen = auto Offscreen.open(200, 100);
    Ui ui = screen.ui();
    ui.set_reduced_motion(true);
    cui_hold_opts opts = {.duration = 0.1f};
    ui.begin_frame(0);
    cui_hold_button_ex(ui, "Hold", &opts);
    ui.end_frame();
    ui.input_key(CUI_KEY_TAB, true, 0);
    ui.begin_frame(0);
    cui_hold_button_ex(ui, "Hold", &opts);
    ui.end_frame();
    ui.input_key(CUI_KEY_TAB, false, 0);
    if (consumed == 2) {
      cui_input_event blur = {.kind = CUI_INPUT_FOCUS, .focused = false};
      ui.begin_frame(0);
      cui_dispatch_input(ui, &blur, NULL, NULL);
      cui_hold_button_ex(ui, "Hold", &opts);
      ui.end_frame();
    }
    cui_input_event event = {
      .kind = CUI_INPUT_KEY, .key = CUI_KEY_SPACE, .down = true};
    bool all = consumed == 1;
    int fired = 0;
    ui.begin_frame(0);
    cui_dispatch_input(ui, &event, state_route, &all);
    fired += cui_hold_button_ex(ui, "Hold", &opts);
    ui.end_frame();
    for (int i = 0; i < 20; i++) {
      ui.begin_frame(0.02f);
      fired += cui_hold_button_ex(ui, "Hold", &opts);
      ui.end_frame();
    }
    checks.expect(consumed == 2 ? "inactive-hold-does-not-fire"
                                : (consumed ? "consumed-hold-does-not-fire"
                                            : "unhandled-hold-fires"),
      consumed ? fired == 0 : fired == 1);
    if (consumed == 2) {
      checks.expect("inactive-physical-not-actionable",
        ui.key_down(CUI_KEY_SPACE) && !ui.key_action_down(CUI_KEY_SPACE));
      cui_input_event focus = {.kind = CUI_INPUT_FOCUS, .focused = true};
      ui.begin_frame(0.02f);
      cui_dispatch_input(ui, &focus, NULL, NULL);
      fired += cui_hold_button_ex(ui, "Hold", &opts);
      ui.end_frame();
      checks.expect("reactivation-does-not-arm-held-key",
        fired == 0 && !ui.key_action_down(CUI_KEY_SPACE));
      event.down = false;
      ui.begin_frame(0);
      cui_dispatch_input(ui, &event, NULL, NULL);
      cui_hold_button_ex(ui, "Hold", &opts);
      ui.end_frame();
      checks.expect("inactive-release-clears-state",
        !ui.key_down(CUI_KEY_SPACE) && !ui.key_action_down(CUI_KEY_SPACE));
      event.down = true;
      ui.begin_frame(0);
      cui_dispatch_input(ui, &event, NULL, NULL);
      fired += cui_hold_button_ex(ui, "Hold", &opts);
      ui.end_frame();
      for (int i = 0; i < 20; i++) {
        ui.begin_frame(0.02f);
        fired += cui_hold_button_ex(ui, "Hold", &opts);
        ui.end_frame();
      }
      checks.expect("fresh-press-after-reactivation", fired == 1);
    }
  }
}
static void keyboard_cases(DispatchChecks &checks) {
  for (int source = 0; source <= 1; source++) {
    Fixture fixture = make_fixture("one, café\nsoft break\n\nfinal words");
    MdEditor e = fixture.app.editor;
    MdDocument d = e.document;
    e.set_source_view(source);
    if (source) e.source_select(0, 0);
    else e.select(0, 0);
    frame(fixture);

    key(fixture, CUI_KEY_RIGHT, CUI_MOD_CTRL);
    frame(fixture);
    checks.expect("control-right-to-word-end", fixture.app.result.cursor == 3);
    key(fixture, CUI_KEY_RIGHT, CUI_MOD_CTRL | CUI_MOD_SHIFT);
    frame(fixture);
    checks.expect("control-shift-right-skips-punctuation-and-selects-utf8",
      fixture.app.result.cursor == 10 && fixture.app.result.anchor == 3);
    key(fixture, CUI_KEY_LEFT, CUI_MOD_CTRL);
    frame(fixture);
    checks.expect("control-left-to-word-start",
      fixture.app.result.cursor == 5 && fixture.app.result.anchor == 5);

    key(fixture, CUI_KEY_DOWN, CUI_MOD_CTRL | CUI_MOD_SHIFT);
    frame(fixture);
    const char *text = source ? d.source.text : d.content.text;
    int next_paragraph = strstr(text, "final") - text;
    checks.expect("control-shift-down-to-next-paragraph",
      fixture.app.result.cursor == next_paragraph && fixture.app.result.anchor == 5);
    key(fixture, CUI_KEY_UP, CUI_MOD_CTRL | CUI_MOD_SHIFT);
    frame(fixture);
    checks.expect("control-shift-up-across-anchor",
      fixture.app.result.cursor == 0 && fixture.app.result.anchor == 5);
    key(fixture, CUI_KEY_E, CUI_MOD_CTRL);
    frame(fixture);
    int line_end = strchr(text, '\n') - text;
    checks.expect("control-e-to-line-end",
      fixture.app.result.cursor == line_end && fixture.app.result.anchor == line_end);
    key(fixture, CUI_KEY_A, CUI_MOD_CTRL | CUI_MOD_SHIFT);
    frame(fixture);
    checks.expect("control-shift-a-selects-to-line-start",
      fixture.app.result.cursor == 0 && fixture.app.result.anchor == line_end);

    if (source) e.source_select(8, 8);
    else e.select(8, 8);
    key(fixture, CUI_KEY_D, CUI_MOD_CTRL);
    frame(fixture);
    text = source ? d.source.text : d.content.text;
    checks.expect("control-d-deletes-one-utf8-character",
      !strncmp(text, "one, caf", 8) && text[8] == (source ? '\n' : ' '));
    key(fixture, CUI_KEY_Z, CUI_MOD_SUPER);
    frame(fixture);
    checks.expect("undo-control-d-restores-utf8-character",
      !strncmp(source ? d.source.text : d.content.text, "one, café", 10));
    key(fixture, CUI_KEY_Z, CUI_MOD_SUPER | CUI_MOD_SHIFT);
    key(fixture, CUI_KEY_BACKSPACE, CUI_MOD_CTRL);
    frame(fixture);
    text = source ? d.source.text : d.content.text;
    checks.expect("control-backspace-deletes-one-word",
      fixture.app.result.cursor == 5 && text[5] == (source ? '\n' : ' ') &&
      !strcmp(fixture.clipboard, "* "));
    key(fixture, CUI_KEY_Z, CUI_MOD_SUPER);
    frame(fixture);
    checks.expect("undo-control-backspace-restores-word",
      !strncmp(source ? d.source.text : d.content.text, "one, caf", 8) &&
        fixture.app.result.cursor == 8);
    key(fixture, CUI_KEY_Z, CUI_MOD_SUPER | CUI_MOD_SHIFT);

    key(fixture, CUI_KEY_K, CUI_MOD_CTRL);
    frame(fixture);
    checks.expect("control-k-cuts-line-tail-or-newline",
      !strcmp(fixture.clipboard, source ? "\n" : " soft break") &&
      fixture.app.result.cursor == 5 && !e.dialog_open());
    key(fixture, CUI_KEY_Z, CUI_MOD_SUPER);
    frame(fixture);
    text = source ? d.source.text : d.content.text;
    checks.expect("control-k-undo-restores-text-and-caret",
      text[5] == (source ? '\n' : ' ') && fixture.app.result.cursor == 5);

    int length = strlen(text);
    key(fixture, CUI_KEY_A, CUI_MOD_SUPER);
    key(fixture, CUI_KEY_C, CUI_MOD_SUPER);
    frame(fixture);
    checks.expect("command-a-and-c-select-and-copy",
      fixture.app.result.cursor == length && fixture.app.result.anchor == 0 &&
      !strcmp(fixture.clipboard, d.source.text));
    key(fixture, CUI_KEY_X, CUI_MOD_SUPER);
    frame(fixture);
    checks.expect("command-x-cuts-selection",
      !(source ? d.source.length : d.content.length));
    key(fixture, CUI_KEY_V, CUI_MOD_SUPER);
    frame(fixture);
    checks.expect("command-v-pastes-clipboard",
      !strcmp(fixture.clipboard, d.source.text));
    close_fixture(fixture);
  }
}

static void format_shortcut_history(DispatchChecks &checks) {
  for (int source = 0; source <= 1; source++) {
    Fixture fixture = make_fixture("abcd");
    MdEditor editor = fixture.app.editor;
    MdDocument d = editor.document;
    editor.set_source_view(source);
    if (source) editor.source_select(3, 1);
    else editor.select(3, 1);
    frame(fixture);

    fixture.ui.input_key(CUI_KEY_B, true, CUI_MOD_SUPER);
    fixture.ui.input_text("b");
    fixture.ui.input_key(CUI_KEY_B, false, CUI_MOD_SUPER);
    fixture.ui.input_key(CUI_KEY_I, true, CUI_MOD_SUPER);
    fixture.ui.input_text("i");
    fixture.ui.input_key(CUI_KEY_I, false, CUI_MOD_SUPER);
    fixture.ui.input_key(CUI_KEY_NONE, false, 0);
    frame(fixture);
    checks.expect("format-shortcuts-preserve-text-and-selection",
      !strcmp(d.content.text, "abcd") &&
      d.content.style[1].marks == (MD_BOLD | MD_ITALIC) &&
      d.cursor == 1 && d.anchor == 3 && d.history.at == 2);
    key(fixture, CUI_KEY_Z, CUI_MOD_SUPER);
    frame(fixture);
    checks.expect("command-z-undoes-italic-only",
      !strcmp(d.content.text, "abcd") && d.content.style[1].marks == MD_BOLD &&
      d.cursor == 1 && d.anchor == 3);
    key(fixture, CUI_KEY_Z, CUI_MOD_SUPER | CUI_MOD_SHIFT);
    frame(fixture);
    checks.expect("command-shift-z-redoes-italic",
      !strcmp(d.content.text, "abcd") &&
        d.content.style[1].marks == (MD_BOLD | MD_ITALIC));

    if (source) editor.source_select(0, 0);
    else editor.select(0, 0);
    frame(fixture);
    key(fixture, CUI_KEY_TAB, 0);
    key(fixture, CUI_KEY_TAB, CUI_MOD_SHIFT);
    frame(fixture);
    checks.expect("tab-on-ordinary-text-makes-no-history-entry",
      editor.input_owned && !strcmp(d.content.text, "abcd") && d.history.at == 2);
    fixture.ui.input_key(CUI_KEY_NONE, false, CUI_MOD_ALT);
    fixture.ui.input_text("é");
    fixture.ui.input_key(CUI_KEY_NONE, false, 0);
    frame(fixture);
    checks.expect("option-text-commits-after-shortcuts", !strcmp(d.content.text, "éabcd"));
    close_fixture(fixture);
  }
}

static void wrapped_line_keys(DispatchChecks &checks) {
  Buffer text = auto Buffer.new();
  for (int i = 0; i < 100; i++) text.write("wrapped words ");
  for (int source = 0; source <= 1; source++) {
    Fixture fixture = make_fixture(text.str());
    MdEditor e = fixture.app.editor;
    e.set_source_view(source);
    if (source) e.source_select(1, 1);
    else e.select(1, 1);
    frame(fixture);
    int end = e.layout.lines[0].end;
    int next_end = e.layout.lines[1].end;
    key(fixture, CUI_KEY_E, CUI_MOD_CTRL | CUI_MOD_SHIFT);
    frame(fixture);
    checks.expect("control-shift-e-stops-at-soft-wrap",
      end > 1 && next_end > end && fixture.app.result.cursor == end &&
      fixture.app.result.anchor == 1 && e.pointer.caret_row == 0);
    key(fixture, CUI_KEY_E, CUI_MOD_CTRL);
    key(fixture, CUI_KEY_K, CUI_MOD_CTRL);
    frame(fixture);
    checks.expect("control-k-at-soft-wrap-cuts-next-visual-line",
      strlen(fixture.clipboard) == next_end - end && fixture.app.result.cursor == end);
    close_fixture(fixture);
  }
}

static cui_rect menu_control(Fixture fixture, String menu, String item, int index) {
  Ui ui = fixture.ui;
  cui_rect rect = {0};
  ui.id ("notes") ui.id ("toolbar") {
    // CUI namespaces standard menu items with its menu popup ID.
    ui.push_id_int((int)(ui.make_id(menu) ^ 0x3E40u));
    if (index >= 0) ui.push_id_int(index);
    rect = ui.get_rect(ui.make_id(item));
    if (index >= 0) ui.pop_id();
    ui.pop_id();
  }
  return rect;
}

static void file_and_settings_menu_case(DispatchChecks &checks) {
  Fixture fixture = make_fixture("Keep this document");
  defer close_fixture(fixture);
  MdEditor editor = fixture.app.editor;
  checks.expect("sidebar-undo-redo-find-order",
    !editor.file_control.w && editor.sidebar_control.w > 0 &&
    editor.sidebar_control.x < editor.undo_control.x &&
    editor.undo_control.x < editor.redo_control.x && editor.redo_control.x < editor.find_control.x);
  fixture.app.file.text.set("Unsaved host edit");
  frame(fixture);
  fixture.app.command(<new>);
  frame(fixture);
  checks.expect("new-uses-unsaved-command", fixture.app.file.dialog == <unsaved> &&
    !strcmp(fixture.app.file.text.buffer, "Unsaved host edit"));
  fixture.app.file.cancel();
  frame(fixture);
  frame(fixture);
  editor.appearance.theme = MD_THEME_LIGHT;
  unsigned revision = editor.document.revision;
  click(fixture, editor.settings_control);
  frame(fixture); frame(fixture);
  cui_rect view = editor.view_control;
  checks.expect("settings-has-view-toggles", view.w > 0 && editor.appearance_open);
  if (view.w > 0) click(fixture, (cui_rect){view.x + 2 * view.w / 3, view.y, view.w / 3, view.h});
  frame(fixture);
  checks.expect("ui-theme-leaves-markdown-theme-and-content-alone",
    cui_get_theme_mode(fixture.ui) == CUI_THEME_DARK && editor.appearance.theme == MD_THEME_LIGHT &&
    editor.document.revision == revision && !strcmp(fixture.app.file.text.buffer, "Unsaved host edit"));
  frame(fixture);
  checks.expect("ui-theme-request-is-one-shot", !fixture.app.result.ui_theme);
}

static void new_then_text_case(DispatchChecks &checks) {
  Fixture fixture = make_fixture("sentinel");
  defer close_fixture(fixture);
  fixture.app.command(<new>);
  frame(fixture);
  fixture.ui.input_text("Z");
  frame(fixture);
  checks.expect("new-then-text-edits-new-document",
    !strcmp(fixture.app.editor.document.content.text, "Z") &&
    !strcmp(fixture.app.file.text.buffer, fixture.app.editor.document.source.text));
}

static cui_rect appearance_control(Fixture fixture, String name) {
  cui_rect control = {0};
  fixture.ui.id ("notes") fixture.ui.id ("toolbar") {
    fixture.ui.push_id_int((int)fixture.ui.make_id("markdown-style"));
    control = fixture.ui.get_rect(fixture.ui.make_id(name));
    fixture.ui.pop_id();
  }
  return control;
}

static void appearance_panel_case(DispatchChecks &checks) {
  Fixture fixture = make_fixture("A paragraph with **bold text**.\n\n# Heading");
  defer close_fixture(fixture);
  MdEditor editor = fixture.app.editor;
  MdDocument document = editor.document;
  unsigned revision = document.revision;
  checks.expect("formatted-text-fills-width-inside-padding",
    editor.layout.lines[0].x == 16 &&
    fabsf(editor.layout.text_width + 32 - editor.rect.w) < 1);
  Ui ui = fixture.ui;
  float width = editor.layout.text_width;
  float heading_size = editor.layout.heading_types[0].regular.size;
  cui_rect tool = editor.settings_control;
  checks.expect("markdown-style-tool-in-toolbar", tool.w > 0);
  if (tool.w <= 0) return;
  click(fixture, tool);
  frame(fixture);
  frame(fixture);
  cui_rect custom = menu_control(fixture, "Settings", "Custom…", -1);
  checks.expect("settings-offers-custom-markdown-theme", custom.w > 0);
  if (custom.w > 0) click(fixture, custom);
  frame(fixture);
  frame(fixture);
  checks.expect("markdown-style-popover-opens", editor.appearance_open);
  // The Theme choices are App, Light and Dark. They color the document pane.
  cui_rect theme = appearance_control(fixture, "Theme");
  cui_theme_mode app_theme = cui_get_theme_mode(ui);
  if (theme.w > 0) {
    click(fixture, (cui_rect){theme.x + 2 * theme.w / 3, theme.y, theme.w / 3, theme.h});
    frame(fixture);
  }
  checks.expect("style-panel-darkens-only-the-document",
    theme.w > 0 && editor.appearance.theme == MD_THEME_DARK &&
    cui_get_theme_mode(ui) == app_theme && document.revision == revision);
  if (theme.w > 0) {
    click(fixture, (cui_rect){theme.x, theme.y, theme.w / 3, theme.h});
    frame(fixture);
  }
  checks.expect("style-panel-returns-document-to-app-theme",
    editor.appearance.theme == MD_THEME_APP && cui_get_theme_mode(ui) == app_theme);
  cui_rect body_slider = appearance_control(fixture, "Body text size");
  checks.expect("markdown-style-has-body-slider-and-default-width",
    body_slider.w > 0 && appearance_control(fixture, "Text width").w == 0 &&
    fabsf(width + 32 - editor.rect.w) < 1);
  if (body_slider.w <= 0) return;
  // The slider's measured rectangle includes its label above the track.
  body_slider.y += body_slider.h / 2;
  body_slider.h /= 2;
  click(fixture, body_slider);
  key(fixture, CUI_KEY_LEFT, 0);
  frame(fixture);
  checks.expect("style-slider-reflows-without-editing-markdown",
    editor.appearance.body_size > 13 && document.revision == revision &&
    document.history.at == 0 && document.anchor == 0 &&
    document.cursor == document.content.length);
  checks.expect("default-heading-size-scales-with-body",
    editor.layout.heading_types[0].regular.size > heading_size);

  cui_rect font = appearance_control(fixture, "Font family");
  if (font.w > 0) {
    font.y += font.h / 2;
    font.h /= 2;
    click(fixture, font);
    key(fixture, CUI_KEY_HOME, 0);
    for (int i = 0; i < 3; i++) key(fixture, CUI_KEY_RIGHT, 0);
    frame(fixture);
  }
  checks.expect("horizontal-font-scrubber-loads-faces-and-remeasures",
    editor.appearance.font_family == 3 && editor.layout.body_type.regular.font > CUI_FONT_ICONS &&
    editor.layout.heading_types[0].regular.font > CUI_FONT_ICONS &&
    editor.layout.fence_type.regular.font == CUI_FONT_MONO);
  bool all_faces_loaded = true;
  for (int family = 4; family < 24; family++) {
    cui_font previous = editor.layout.body_type.regular.font;
    key(fixture, CUI_KEY_RIGHT, 0);
    frame(fixture);
    all_faces_loaded &= editor.appearance.font_family == family &&
      editor.layout.body_type.regular.font > CUI_FONT_ICONS &&
      editor.layout.body_type.regular.font != previous &&
      editor.layout.heading_types[0].regular.font > CUI_FONT_ICONS;
  }
  checks.expect("font-scrubber-loads-all-21-extra-families", all_faces_loaded);

  cui_rect section = appearance_control(fixture, "Style section");
  if (section.w > 0) {
    click(fixture, (cui_rect){section.x + section.w / 3, section.y,
      section.w / 3, section.h});
    frame(fixture);
  }
  cui_rect track = editor.heading_track.rect;
  if (track.w > 0) {
    float ratio = editor.layout.heading_types[0].regular.size / editor.layout.body_type.regular.size;
    float x = track.x + 18 + (track.w - 36) * (ratio - 0.8f) / 2.2f;
    ui.input_mouse_move(x, track.y + 11);
    ui.input_mouse_button(CUI_MOUSE_LEFT, true);
    ui.input_mouse_move(x, track.y + 11);
    ui.input_mouse_button(CUI_MOUSE_LEFT, false);
    frame(fixture);
    checks.expect("heading-click-selects-without-rounding-size",
      editor.heading_track.level == 0 && editor.appearance.heading_scale[0] == 0);
    ui.input_mouse_button(CUI_MOUSE_LEFT, true);
    ui.input_mouse_move(x - track.w, track.y + 11);
    ui.input_mouse_button(CUI_MOUSE_LEFT, false);
    frame(fixture);
  }
  checks.expect("heading-track-clamps-at-neighbor",
    track.w > 0 && editor.appearance.heading_scale[0] > 0 &&
    editor.appearance.heading_scale[0] == editor.appearance.heading_scale[1] &&
    editor.layout.heading_types[0].regular.size == editor.layout.heading_types[1].regular.size);
  key(fixture, CUI_KEY_END, 0);
  frame(fixture);
  checks.expect("heading-track-adjusts-with-keyboard",
    editor.appearance.heading_scale[0] == 3 && editor.appearance.heading_scale[1] < 3);

  if (section.w > 0) {
    click(fixture, (cui_rect){section.x + 2 * section.w / 3, section.y,
      section.w / 3, section.h});
    frame(fixture);
  }
  editor.appearance.body_text = CUI_RGB(0x253C73);
  editor.appearance.page_background = CUI_RGB(0xF1E7CF);
  editor.appearance.page_padding_y = 40;
  frame(fixture);
  cui_rect auto_page = {0};
  ui.id ("notes") ui.id ("toolbar") {
    ui.push_id_int((int)ui.make_id("markdown-style"));
    ui.id ("Page background") auto_page = ui.get_rect(ui.make_id("Auto"));
    ui.pop_id();
  }
  if (auto_page.w > 0) click(fixture, auto_page);
  frame(fixture);
  checks.expect("page-color-auto-only-resets-its-own-color",
    auto_page.w > 0 && !editor.appearance.page_background.a &&
    editor.appearance.body_text.a && editor.appearance.page_padding_y == 40 &&
    editor.layout.text_width == width && document.revision == revision);

  cui_rect reset = appearance_control(fixture, "Reset to defaults");
  if (reset.w > 0) click(fixture, reset);
  frame(fixture);
  checks.expect("markdown-style-reset-restores-typography-and-keeps-width",
    reset.w > 0 && editor.appearance.body_size == 0 &&
    editor.layout.body_type.regular.font == CUI_FONT_BODY &&
    editor.appearance.heading_scale[0] == 0 && editor.appearance.heading_text[0].a == 0 &&
    !editor.appearance.body_text.a && !editor.appearance.page_background.a &&
    editor.appearance.page_padding_y == 16 &&
    editor.layout.heading_types[0].regular.size == heading_size &&
    editor.layout.text_width == width && document.revision == revision);
  key(fixture, CUI_KEY_ESCAPE, 0);
  fixture.ui.input_text("XYZ");
  frame(fixture);
  checks.expect("style-popover-escape-returns-input-to-document",
    !editor.appearance_open && !strcmp(document.content.text, "XYZ"));
  cui_rect second_letter;
  bool has_geometry = editor.geometry(fixture.ui, 1, &second_letter);
  if (has_geometry) {
    second_letter.w /= 2;
    click(fixture, second_letter);
    frame(fixture);
  }
  checks.expect("click-in-centered-column-moves-caret-to-letter",
    has_geometry && document.cursor == 1 && document.anchor == 1);
}

static void page_edge_case(DispatchChecks &checks) {
  Fixture fixture = make_fixture("A paragraph with **bold text**.");
  defer close_fixture(fixture);
  MdEditor editor = fixture.app.editor;
  MdDocument document = editor.document;
  unsigned revision = document.revision;
  Ui ui = fixture.ui;
  float width = editor.layout.text_width;
  float y = editor.viewport.y + 90;
  float x = editor.rect.x + editor.layout.text_left - 14;
  ui.input_mouse_move(x, y);
  frame(fixture);
  checks.expect("page-edge-has-no-resize-cursor",
    cui_get_cursor(ui) != CUI_CURSOR_RESIZE_EW);
  ui.input_mouse_button(CUI_MOUSE_LEFT, true);
  ui.input_mouse_move(x + 45, y);
  frame(fixture);
  ui.input_mouse_button(CUI_MOUSE_LEFT, false);
  frame(fixture);
  checks.expect("dragging-a-page-edge-keeps-the-text-width",
    editor.layout.text_width == width && document.revision == revision &&
    cui_get_cursor(ui) != CUI_CURSOR_RESIZE_EW);
}

static void task_checkbox_case(DispatchChecks &checks) {
  Fixture fixture = make_fixture("- [ ] **First**\n  - [x] Nested\n- [ ] Last\n");
  defer close_fixture(fixture);
  MdEditor editor = fixture.app.editor;
  MdDocument document = editor.document;
  editor.select(0, 3);
  frame(fixture);
  MdLine first = editor.layout.lines[0], nested = editor.layout.lines[1];
  cui_rect first_box = {editor.rect.x + first.marker_x, editor.rect.y + first.y,
    16, first.h};
  cui_rect nested_box = {editor.rect.x + nested.marker_x, editor.rect.y + nested.y,
    16, nested.h};
  click(fixture, nested_box);
  frame(fixture);
  checks.expect("task-checkbox-updates-only-clicked-item",
    !strcmp(fixture.app.file.text.buffer, "- [ ] **First**\n  - [ ] Nested\n- [ ] Last\n") &&
    document.content.style[nested.start].kind == MD_TASK &&
    document.anchor == 0 && document.cursor == 3);
  key(fixture, CUI_KEY_Z, CUI_MOD_PRIMARY);
  frame(fixture);
  checks.expect("task-checkbox-undo-restores-check-and-selection",
    document.content.style[nested.start].kind == MD_DONE &&
    document.anchor == 0 && document.cursor == 3);
  key(fixture, CUI_KEY_Z, CUI_MOD_PRIMARY | CUI_MOD_SHIFT);
  frame(fixture);
  checks.expect("task-checkbox-redo-restores-toggle",
    document.content.style[nested.start].kind == MD_TASK && document.history.at == 1);
  click(fixture, first_box);
  frame(fixture);
  checks.expect("task-checkbox-marks-an-empty-box-checked",
    !strcmp(fixture.app.file.text.buffer, "- [x] **First**\n  - [ ] Nested\n- [ ] Last\n") &&
    document.history.at == 2 && document.content.style[0].marks == MD_BOLD);

  Ui ui = fixture.ui;
  ui.input_mouse_move(first_box.x + 8, first_box.y + first_box.h / 2);
  ui.input_mouse_button(CUI_MOUSE_LEFT, true);
  ui.input_mouse_move(nested_box.x + 8, nested_box.y + nested_box.h / 2);
  ui.input_mouse_button(CUI_MOUSE_LEFT, false);
  frame(fixture);
  checks.expect("task-checkbox-cancels-when-released-over-a-different-item",
    document.history.at == 2 && document.content.style[0].kind == MD_DONE);

  fixture.app.options.read_only = true;
  frame(fixture);
  click(fixture, first_box);
  frame(fixture);
  checks.expect("task-checkbox-respects-read-only",
    document.history.at == 2 && document.content.style[0].kind == MD_DONE);
}

static void block_menu_case(DispatchChecks &checks) {
  Fixture fixture = make_fixture("abcd");
  MdEditor editor = fixture.app.editor;
  editor.select(1, 3);
  frame(fixture);
  click(fixture, editor.controls[3]);
  frame(fixture);
  cui_rect heading = {0};
  fixture.ui.id ("notes") fixture.ui.id ("toolbar") {
    cui_id popup = (fixture.ui.make_id("Block type") ^ 0x3E40u);
    fixture.ui.push_id_int((int)popup);
    heading = fixture.ui.get_rect(fixture.ui.make_id("Heading 2"));
    fixture.ui.pop_id();
  }
  checks.expect("block-menu-opens", heading.w > 0);
  click(fixture, heading);
  fixture.ui.input_text("X");
  frame(fixture);
  checks.expect("block-menu-heading-and-next-input",
    editor.document.content.style[0].kind == MD_H2 &&
      !strcmp(editor.document.content.text, "aXd") &&
      strstr(fixture.app.file.text.buffer, "## aXd") && editor.input_owned);
  close_fixture(fixture);
  fixture = make_fixture("abcd");
  editor = fixture.app.editor;
  click(fixture, editor.controls[3]);
  frame(fixture);
  key(fixture, CUI_KEY_ESCAPE, 0);
  frame(fixture);
  key(fixture, CUI_KEY_DOWN, 0);
  frame(fixture);
  checks.expect("block-menu-keyboard-open", editor.block_menu_open);
  key(fixture, CUI_KEY_DOWN, 0);
  frame(fixture);
  key(fixture, CUI_KEY_DOWN, 0);
  frame(fixture);
  key(fixture, CUI_KEY_ENTER, 0);
  frame(fixture);
  checks.expect("block-menu-keyboard-choose",
    editor.document.content.style[0].kind == MD_H2 &&
      !editor.block_menu_open &&
      editor.input_owned);
  close_fixture(fixture);
}
static void incremental_find_case(DispatchChecks &checks) {
  Fixture fixture = make_fixture("**alpha** and [alpha](https://example.test/hidden-alpha)\n\nalpha ends.\n");
  MdEditor editor = fixture.app.editor;
  editor.select(6, 6);
  frame(fixture);
  unsigned revision = editor.document.revision;

  key(fixture, CUI_KEY_F, CUI_MOD_PRIMARY);
  fixture.ui.input_key(CUI_KEY_NONE, false, 0);
  fixture.ui.input_text("al");
  fixture.ui.input_text("pha");
  frame(fixture);
  checks.expect("find-typing-selects-next-from-caret",
    editor.find_bar.open && editor.find_bar.matches.length == 3 &&
    editor.find_bar.current == 1 && editor.document.cursor == 6 &&
    fixture.ui.focused_id() == editor.find_bar.field_id);

  key(fixture, CUI_KEY_ENTER, 0);
  frame(fixture);
  checks.expect("find-enter-stays-open", editor.find_bar.open && editor.find_bar.current == 2);
  key(fixture, CUI_KEY_ENTER, 0);
  frame(fixture);
  checks.expect("find-next-wraps", editor.find_bar.current == 0);
  key(fixture, CUI_KEY_ENTER, CUI_MOD_SHIFT);
  frame(fixture);
  checks.expect("find-previous-wraps", editor.find_bar.current == 2);

  frame(fixture);
  click(fixture, fixture.ui.get_rect(editor.find_bar.next_id));
  frame(fixture);
  checks.expect("find-next-button", editor.find_bar.open && editor.find_bar.current == 0);
  click(fixture, fixture.ui.get_rect(editor.find_bar.previous_id));
  frame(fixture);
  checks.expect("find-previous-button", editor.find_bar.open && editor.find_bar.current == 2);

  toggle_view(fixture, 1);
  frame(fixture);
  checks.expect("find-query-persists-in-source",
    editor.source_view && editor.find_bar.open && editor.find_bar.matches.length == 4 &&
    editor.find_bar.current == 3 && !strcmp(editor.find_bar.query.buffer, "alpha"));

  key(fixture, CUI_KEY_F, CUI_MOD_PRIMARY);
  key(fixture, CUI_KEY_G, CUI_MOD_PRIMARY);
  frame(fixture);
  checks.expect("find-refocus-and-next-shortcut",
    fixture.ui.focused_id() == editor.find_bar.field_id && editor.find_bar.current == 0);

  key(fixture, CUI_KEY_ESCAPE, 0);
  frame(fixture);
  checks.expect("find-escape-returns-to-source-match",
    !editor.find_bar.open && editor.input_owned && editor.document.source.anchor == 2 &&
    editor.document.source.cursor == 7 && editor.document.revision == revision);

  key(fixture, CUI_KEY_F, CUI_MOD_PRIMARY);
  fixture.ui.input_key(CUI_KEY_NONE, false, 0);
  fixture.ui.input_text("missing");
  frame(fixture);
  checks.expect("find-reopens-and-reports-no-match",
    editor.find_bar.open && editor.find_bar.current == -1 &&
    !editor.find_bar.matches.length && !strcmp(editor.find_bar.query.buffer, "missing"));
  key(fixture, CUI_KEY_ESCAPE, 0);
  frame(fixture);
  checks.expect("find-no-match-keeps-selection",
    !editor.find_bar.open && editor.input_owned && editor.document.source.anchor == 2 &&
    editor.document.source.cursor == 7 && !fixture.app.result.changed);

  key(fixture, CUI_KEY_F, CUI_MOD_PRIMARY);
  fixture.ui.input_key(CUI_KEY_NONE, false, 0);
  fixture.ui.input_text("missing");
  frame(fixture);
  click(fixture, (cui_rect){editor.rect.x + editor.layout.text_left,
    editor.rect.y + editor.layout.lines[0].y, 2, 16});
  fixture.ui.input_text("missing ");
  frame(fixture);
  checks.expect("find-updates-after-edit-without-taking-document-focus",
    editor.find_bar.open && editor.input_owned && editor.find_bar.matches.length == 1 &&
    strstr(editor.document.source.text, "missing "));

  // The Find tool closes Find as well as opening it.
  frame(fixture);
  cui_rect find_field = fixture.ui.get_rect(editor.find_bar.field_id);
  checks.expect("find-field-follows-find-tool",
    find_field.x >= editor.find_control.x + editor.find_control.w &&
    fabsf(find_field.y + find_field.h / 2 -
          (editor.find_control.y + editor.find_control.h / 2)) < 2);
  click(fixture, editor.find_control);
  frame(fixture);
  checks.expect("find-tool-closes-find", !editor.find_bar.open);
  frame(fixture);
  click(fixture, editor.find_control);
  frame(fixture);
  frame(fixture);
  checks.expect("find-tool-reopens-find", editor.find_bar.open &&
    fixture.ui.focused_id() == editor.find_bar.field_id);
  close_fixture(fixture);
}

static void find_filters_case(DispatchChecks &checks) {
  Fixture fixture = make_fixture("Alpha alpha alphabet ALPHA\n");
  MdEditor editor = fixture.app.editor;
  editor.select(0, 0);
  frame(fixture);
  key(fixture, CUI_KEY_F, CUI_MOD_PRIMARY);
  fixture.ui.input_key(CUI_KEY_NONE, false, 0);
  frame(fixture);
  frame(fixture);
  cui_rect empty_field = fixture.ui.get_rect(editor.find_bar.field_id);
  cui_rect empty_next = fixture.ui.get_rect(editor.find_bar.next_id);

  fixture.ui.input_text("alpha");
  frame(fixture);
  frame(fixture);
  cui_rect match_field = fixture.ui.get_rect(editor.find_bar.field_id);
  cui_rect match_next = fixture.ui.get_rect(editor.find_bar.next_id);
  checks.expect("find-ignores-ascii-case-by-default", editor.find_bar.matches.length == 4);

  click(fixture, fixture.ui.get_rect(editor.find_bar.case_id));
  frame(fixture);
  checks.expect("find-match-case", editor.find_bar.match_case && editor.find_bar.matches.length == 2);
  click(fixture, fixture.ui.get_rect(editor.find_bar.word_id));
  frame(fixture);
  checks.expect("find-case-and-whole-word", editor.find_bar.whole_word && editor.find_bar.matches.length == 1);
  click(fixture, fixture.ui.get_rect(editor.find_bar.case_id));
  frame(fixture);
  checks.expect("find-whole-word-ignores-case", !editor.find_bar.match_case && editor.find_bar.matches.length == 3);

  click(fixture, fixture.ui.get_rect(editor.find_bar.field_id));
  key(fixture, CUI_KEY_A, CUI_MOD_PRIMARY);
  fixture.ui.input_key(CUI_KEY_NONE, false, 0);
  fixture.ui.input_text("missing");
  frame(fixture);
  frame(fixture);
  cui_rect missing_field = fixture.ui.get_rect(editor.find_bar.field_id);
  cui_rect missing_next = fixture.ui.get_rect(editor.find_bar.next_id);
  checks.expect("find-count-does-not-move-controls",
    !editor.find_bar.matches.length && !strcmp(editor.find_bar.query.buffer, "missing") &&
    empty_field.w > 0 && empty_next.w > 0 &&
    fabsf(match_field.w - empty_field.w) < 1 && fabsf(missing_field.w - empty_field.w) < 1 &&
    fabsf(match_next.x - empty_next.x) < 1 && fabsf(missing_next.x - empty_next.x) < 1);
  close_fixture(fixture);
}

static void component_options(DispatchChecks &checks) {
  MdEditorOptions defaults = {0};
  checks.expect(
    "editing-bars-default-off", !defaults.toolbar && !defaults.status_bar);
  Fixture fixture = make_fixture("abcd");
  MdEditor editor = fixture.app.editor;
  fixture.app.options.height = 320;
  float plain = 0;
  String names[] = {"plain-total-height", "toolbar-total-height",
    "status-total-height", "both-total-height"};
  for (int mode = 0; mode < 4; mode++) {
    fixture.app.options.toolbar = (mode & 1) != 0;
    fixture.app.options.status_bar = (mode & 2) != 0;
    for (int i = 0; i < 4; i++) frame(fixture);
    if (!mode) plain = editor.frame_rect.h;
    checks.expect(names[mode], fabsf(editor.component_rect.h - 320) < 1 &&
                                 fabsf(editor.frame_rect.h - plain) < 1);
  }
  fixture.app.options.presentation = MD_FULL_BLEED;
  for (int i = 0; i < 4; i++) frame(fixture);
  checks.expect("full-bleed-scroll-fills-component",
    fabsf(editor.viewport.y - editor.component_rect.y) < 1 &&
      fabsf(editor.viewport.h - editor.component_rect.h) < 1);
  fixture.app.options.presentation = MD_FRAMED;
  for (int i = 0; i < 4; i++) frame(fixture);
  checks.expect("framed-scroll-spans-bars",
    fabsf(editor.viewport.h - editor.component_rect.h) < 1);
  key(fixture, CUI_KEY_F, CUI_MOD_PRIMARY);
  frame(fixture);
  checks.expect(
    "component-owns-find", editor.find_bar.open && !fixture.app.file.dialog);
  key(fixture, CUI_KEY_ESCAPE, 0);
  frame(fixture);
  checks.expect(
    "find-close-restores-editor", !editor.find_bar.open &&
      editor.input_owned);
  fixture.app.options.read_only = true;
  frame(fixture);
  click(fixture, editor.controls[0]);
  frame(fixture);
  checks.expect(
    "readonly-toolbar-no-mutation", !editor.document.content.style[0].marks);
  editor.request_focus();
  frame(fixture);
  key(fixture, CUI_KEY_F, CUI_MOD_PRIMARY);
  frame(fixture);
  checks.expect("readonly-find-available", editor.find_bar.open);
  key(fixture, CUI_KEY_ESCAPE, 0);
  frame(fixture);
  fixture.app.options.disabled = true;
  frame(fixture);
  click(fixture, editor.controls[0]);
  frame(fixture);
  checks.expect(
    "disabled-toolbar-no-mutation", !editor.document.content.style[0].marks);
  close_fixture(fixture);
}
static void auto_hide_cases(DispatchChecks &checks) {
  Fixture fixture = make_fixture("abcd");
  MdEditor editor = fixture.app.editor;
  editor.auto_hide = true;
  frame(fixture);
  float document_y = editor.viewport.y, document_height = editor.viewport.h;
  fixture.ui.input_mouse_move(
    editor.toolbar_rect.x + 3, editor.toolbar_rect.y + 3);
  frame(fixture);
  fixture.ui.input_mouse_move(editor.viewport.x + 80, editor.viewport.y + 80);
  frame(fixture);
  fixture.ui.input_text("X");
  frame(fixture);
  checks.expect("auto-hide-pointer-exit-reserves-toolbar",
    editor.toolbar_hidden && !strcmp(editor.document.content.text, "X") &&
      fabsf(editor.viewport.y - document_y) < 1 &&
      fabsf(editor.viewport.h - document_height) < 1 &&
      editor.toolbar_rect.h > 0);
  editor.select(0, 1);
  frame(fixture);
  fixture.ui.input_mouse_move(editor.viewport.x + 80, editor.viewport.y + 80);
  frame(fixture);
  checks.expect("auto-hide-selection-and-document-motion-stay-hidden",
    editor.toolbar_hidden);
  fixture.ui.input_mouse_move(
    editor.toolbar_rect.x + 3, editor.toolbar_rect.y + 3);
  frame(fixture);
  checks.expect("auto-hide-toolbar-entry-reveals",
    !editor.toolbar_hidden && fabsf(editor.viewport.y - document_y) < 1 &&
      fabsf(editor.viewport.h - document_height) < 1);
  fixture.ui.input_text("Y");
  frame(fixture);
  checks.expect(
    "auto-hide-typing-under-toolbar-keeps-visible", !editor.toolbar_hidden);
  fixture.ui.input_mouse_leave();
  frame(fixture);
  checks.expect("auto-hide-canvas-exit-hides", editor.toolbar_hidden);
  fixture.ui.input_mouse_move(
    editor.toolbar_rect.x + 3, editor.toolbar_rect.y + 3);
  frame(fixture);
  click(fixture, editor.controls[3]);
  frame(fixture);
  fixture.ui.input_mouse_move(editor.viewport.x + 80, editor.viewport.y + 80);
  frame(fixture);
  checks.expect(
    "auto-hide-open-menu-survives-pointer-exit", editor.block_menu_open);
  key(fixture, CUI_KEY_ESCAPE, 0);
  frame(fixture);
  frame(fixture);
  checks.expect("auto-hide-menu-close-keeps-outside-hidden",
    !editor.block_menu_open && editor.toolbar_hidden);
  fixture.ui.input_mouse_move(
    editor.toolbar_rect.x + 3, editor.toolbar_rect.y + 3);
  frame(fixture);
  toggle_view(fixture, 0);
  frame(fixture);
  fixture.ui.input_mouse_move(editor.viewport.x + 80, editor.viewport.y + 80);
  frame(fixture);
  checks.expect("auto-hide-can-disable-after-reveal", !editor.auto_hide);
  close_fixture(fixture);
}
static void numbered_icon_case(DispatchChecks &checks) {
  Fixture fixture = make_fixture("abcd");
  MdEditor editor = fixture.app.editor;
  click(fixture, editor.numbered_control);
  frame(fixture);
  checks.expect("numbered-icon-click",
    editor.document.content.style[0].kind == MD_ORDERED && editor.input_owned);
  click(fixture, editor.numbered_control);
  frame(fixture);
  checks.expect(
    "numbered-icon-toggle-off", editor.document.content.style[0].kind
      == MD_PARAGRAPH);
  close_fixture(fixture);
}

static void toolbar_undo_after_paste(DispatchChecks &checks) {
  for (int source = 0; source < 2; source++) {
    Fixture fixture = make_fixture("abcd");
    defer close_fixture(fixture);
    MdEditor editor = fixture.app.editor;
    editor.select(4, 4);
    editor.set_source_view(source);
    frame(fixture);
    strcpy(fixture.clipboard, " pasted text");
    key(fixture, CUI_KEY_V, CUI_MOD_PRIMARY);
    frame(fixture);
    checks.expect(source ? "source-paste-before-toolbar-undo"
                          : "formatted-paste-before-toolbar-undo",
      !strcmp(editor.document.content.text, "abcd pasted text"));

    cui_rect undo = editor.undo_control;
    click(fixture, undo);
    frame(fixture);
    checks.expect(source ? "source-toolbar-undo-after-paste"
                          : "formatted-toolbar-undo-after-paste",
      !strcmp(editor.document.content.text, "abcd") &&
      editor.layout.revision == editor.document.revision);
  }
}

static void empty_copy_preserves_clipboard(DispatchChecks &checks) {
  Fixture fixture = make_fixture("");
  defer close_fixture(fixture);
  strcpy(fixture.clipboard, "keep this clipboard");
  key(fixture, CUI_KEY_C, CUI_MOD_SUPER);
  key(fixture, CUI_KEY_X, CUI_MOD_SUPER);
  click(fixture, fixture.app.editor.copy_control);
  frame(fixture);
  checks.expect("empty-copy-cut-and-toolbar-preserve-clipboard",
    !strcmp(fixture.clipboard, "keep this clipboard") && !fixture.clipboard_writes);
}

static void empty_clipboard_preserves_selection(DispatchChecks &checks) {
  Fixture fixture = make_fixture("abcd");
  defer close_fixture(fixture);
  MdDocument d = fixture.app.editor.document;
  fixture.clipboard[0] = 0;
  key(fixture, CUI_KEY_V, CUI_MOD_PRIMARY);
  frame(fixture);
  checks.expect("empty-paste-preserves-selection",
    !strcmp(d.content.text, "abcd") && d.anchor == 0 && d.cursor == 4);
}

static void formatted_clipboard_round_trip(DispatchChecks &checks) {
  const char *markdown = "# Heading\n\n**bold** and _italic_\n\n"
    "- [x] [café](https://example.test)\n";
  Fixture fixture = make_fixture(markdown);
  MdEditor editor = fixture.app.editor;
  MdDocument d = editor.document;
  key(fixture, CUI_KEY_A, CUI_MOD_SUPER);
  key(fixture, CUI_KEY_X, CUI_MOD_SUPER);
  key(fixture, CUI_KEY_V, CUI_MOD_SUPER);
  frame(fixture);
  int linked = 24;
  checks.expect("cut-all-paste-preserves-blocks-inline-styles-and-links",
    !strcmp(d.content.text, "Heading\nbold and italic\ncafé") &&
    !strcmp(fixture.clipboard, markdown) && d.content.style[0].kind == MD_H1 &&
    d.content.style[8].marks == MD_BOLD && d.content.style[17].marks == MD_ITALIC &&
    d.content.style[linked].kind == MD_DONE && d.content.style[linked].link &&
    !strcmp(d.content.links[d.content.style[linked].link], "https://example.test"));
  key(fixture, CUI_KEY_Z, CUI_MOD_SUPER);
  frame(fixture);
  checks.expect("one-undo-removes-formatted-paste", !d.content.length);
  key(fixture, CUI_KEY_Z, CUI_MOD_SUPER | CUI_MOD_SHIFT);
  frame(fixture);
  checks.expect("redo-restores-formatted-paste", d.content.style[8].marks == MD_BOLD);

  editor.select(12, 8);
  frame(fixture);
  key(fixture, CUI_KEY_C, CUI_MOD_SUPER);
  frame(fixture);
  editor.select(0, 0);
  key(fixture, CUI_KEY_V, CUI_MOD_SUPER);
  frame(fixture);
  checks.expect("inline-formatted-paste-keeps-destination-heading",
    !strncmp(d.content.text, "boldHeading", 11) &&
    d.content.style[0].marks == MD_BOLD && !d.content.style[4].marks &&
    d.content.style[0].kind == MD_H1);
  close_fixture(fixture);

  fixture = make_fixture(markdown);
  defer close_fixture(fixture);
  editor = fixture.app.editor;
  d = editor.document;
  click(fixture, editor.copy_control);
  frame(fixture);
  key(fixture, CUI_KEY_A, CUI_MOD_SUPER);
  key(fixture, CUI_KEY_V, CUI_MOD_SUPER);
  frame(fixture);
  checks.expect("toolbar-markdown-paste-renders-and-preserves-exact-source",
    !strcmp(fixture.clipboard, markdown) && !strcmp(d.source.text, markdown) &&
    !strcmp(d.content.text, "Heading\nbold and italic\ncafé") &&
    d.content.style[0].kind == MD_H1 && d.content.style[8].marks == MD_BOLD);
  int end = d.content.length;
  editor.select(end, end);
  key(fixture, CUI_KEY_V, CUI_MOD_SUPER);
  frame(fixture);
  checks.expect("toolbar-markdown-append-keeps-the-new-heading",
    d.content.text[end] == '\n' && !strcmp(d.content.text + end + 1,
      "Heading\nbold and italic\ncafé") && d.content.style[end + 1].kind == MD_H1);
  key(fixture, CUI_KEY_Z, CUI_MOD_SUPER);
  frame(fixture);
  checks.expect("one-undo-removes-appended-document-and-separator",
    d.content.length == end && !strcmp(d.source.text, markdown));
  editor.select(3, 3);
  key(fixture, CUI_KEY_V, CUI_MOD_SUPER);
  frame(fixture);
  checks.expect("toolbar-markdown-paste-splits-the-surrounding-block",
    !strcmp(d.content.text, "Hea\nHeading\nbold and italic\ncafé\nding\nbold and italic\ncafé") &&
    d.content.style[4].kind == MD_H1 && d.content.style[12].marks == MD_BOLD);
  strcpy(fixture.clipboard, "**external**");
  key(fixture, CUI_KEY_A, CUI_MOD_SUPER);
  key(fixture, CUI_KEY_V, CUI_MOD_SUPER);
  frame(fixture);
  checks.expect("external-markdown-renders-without-escaping-delimiters",
    !strcmp(d.content.text, "external") && d.content.style[0].marks == MD_BOLD);
}

static void clipboard_across_views(DispatchChecks &checks) {
  const char *markdown = "##  Heading ##\r\n\r\n**bold** then";
  Fixture fixture = make_fixture(markdown);
  defer close_fixture(fixture);
  MdEditor editor = fixture.app.editor;
  MdDocument d = editor.document;
  key(fixture, CUI_KEY_A, CUI_MOD_SUPER);
  key(fixture, CUI_KEY_X, CUI_MOD_SUPER);
  frame(fixture);
  editor.set_source_view(true);
  frame(fixture);
  key(fixture, CUI_KEY_A, CUI_MOD_SUPER);
  key(fixture, CUI_KEY_V, CUI_MOD_SUPER);
  frame(fixture);
  checks.expect("formatted-cut-all-pastes-exact-markdown-in-source-view",
    !strcmp(d.source.text, markdown) && d.content.style[8].marks == MD_BOLD);

  click(fixture, editor.copy_control);
  frame(fixture);
  editor.source_select(d.source.length, d.source.length);
  key(fixture, CUI_KEY_V, CUI_MOD_SUPER);
  frame(fixture);
  int length = strlen(markdown);
  checks.expect("source-toolbar-paste-inserts-exact-clipboard-bytes",
    d.source.length == 2 * length && !strncmp(d.source.text, markdown, length) &&
    !strcmp(d.source.text + length, markdown));
  key(fixture, CUI_KEY_Z, CUI_MOD_SUPER);
  frame(fixture);

  editor.set_source_view(false);
  editor.select(8, 12);
  frame(fixture);
  key(fixture, CUI_KEY_C, CUI_MOD_SUPER);
  frame(fixture);
  editor.set_source_view(true);
  editor.source_select(d.source.length, d.source.length);
  frame(fixture);
  key(fixture, CUI_KEY_V, CUI_MOD_SUPER);
  frame(fixture);
  checks.expect("formatted-inline-copy-pastes-markdown-without-extra-lines",
    !strcmp(fixture.clipboard, "**bold**") &&
    !strcmp(d.source.text, "##  Heading ##\r\n\r\n**bold** then**bold**"));
}

static void portable_clipboard_cases(DispatchChecks &checks) {
  const char *markdown = "# Heading\n\n**bold** and _italic_\n\n- item\n";
  for (int source = 0; source < 2; source++)
    for (int target = 0; target < 2; target++)
      for (int action = 0; action < 3; action++) {
        Fixture sender = make_fixture(markdown);
        Fixture receiver = make_fixture("seed");
        MdEditor from = sender.app.editor, to = receiver.app.editor;
        from.set_source_view(source);
        to.set_source_view(target);
        frame(sender);
        frame(receiver);
        key(sender, CUI_KEY_A, CUI_MOD_SUPER);
        if (action == 2) click(sender, from.copy_control);
        else key(sender, action ? CUI_KEY_X : CUI_KEY_C, CUI_MOD_SUPER);
        frame(sender);
        checks.expect("portable-copy-exports-markdown", !strcmp(sender.clipboard, markdown));
        snprintf(receiver.clipboard, sizeof receiver.clipboard, "%s", sender.clipboard);
        close_fixture(sender);
        key(receiver, CUI_KEY_A, CUI_MOD_SUPER);
        key(receiver, CUI_KEY_V, CUI_MOD_SUPER);
        frame(receiver);
        MdDocument d = to.document;
        checks.expect("portable-paste-preserves-markdown-and-formatting",
          !strcmp(d.source.text, markdown) && d.content.style[0].kind == MD_H1 &&
          d.content.style[8].marks == MD_BOLD);
        key(receiver, CUI_KEY_Z, CUI_MOD_SUPER);
        frame(receiver);
        checks.expect("portable-paste-is-one-undo", !strcmp(d.source.text, "seed"));
        key(receiver, CUI_KEY_Z, CUI_MOD_SUPER | CUI_MOD_SHIFT);
        frame(receiver);
        checks.expect("portable-paste-redo-restores-markdown", !strcmp(d.source.text, markdown));
        key(receiver, CUI_KEY_A, CUI_MOD_SUPER);
        key(receiver, CUI_KEY_V, CUI_MOD_SUPER);
        frame(receiver);
        checks.expect("repeated-paste-neither-clears-nor-rewrites-clipboard",
          !strcmp(receiver.clipboard, markdown) && !receiver.clipboard_writes &&
          !strcmp(d.source.text, markdown));
        close_fixture(receiver);
      }
  for (int source = 0; source < 2; source++) {
    Fixture fixture = make_fixture("alpha **bold** omega");
    MdEditor editor = fixture.app.editor;
    editor.set_source_view(source);
    if (source) editor.source_select(14, 6);
    else editor.select(10, 6);
    frame(fixture);
    key(fixture, CUI_KEY_C, CUI_MOD_SUPER);
    frame(fixture);
    checks.expect("partial-reversed-copy-exports-inline-markdown",
      !strcmp(fixture.clipboard, "**bold**"));
    close_fixture(fixture);
  }
}

static void external_clipboard_cases(DispatchChecks &checks) {
  static const struct { const char *source, *visible; } cases[] = {
    {"**bold**", "bold"}, {"\\*literal\\*", "*literal*"},
    {"# caf\xc3\xa9\r\n\r\n**\xe4\xb8\xad\xf0\x9f\x99\x82**", "caf\xc3\xa9\n\xe4\xb8\xad\xf0\x9f\x99\x82"},
    {"| a | b |\n| --- | --- |\n| 1 | 2 |\n", NULL},
    {"```\n**literal**\n```\n", "**literal**"}
  };
  for (int view = 0; view < 2; view++)
    for (int i = 0; i < sizeof cases / sizeof *cases; i++) {
      Fixture fixture = make_fixture("seed");
      MdEditor editor = fixture.app.editor;
      editor.set_source_view(view);
      frame(fixture);
      strcpy(fixture.clipboard, cases[i].source);
      key(fixture, CUI_KEY_A, CUI_MOD_SUPER);
      key(fixture, CUI_KEY_V, CUI_MOD_SUPER);
      frame(fixture);
      checks.expect("external-clipboard-source-is-exact-in-both-views",
        !strcmp(editor.document.source.text, cases[i].source));
      checks.expect("external-clipboard-markdown-renders-without-double-escaping",
        !cases[i].visible || !strcmp(editor.document.content.text, cases[i].visible));
      checks.expect("external-paste-preserves-clipboard", !fixture.clipboard_writes &&
        !strcmp(fixture.clipboard, cases[i].source));
      close_fixture(fixture);
    }
  Fixture fixture = make_fixture("AB");
  defer close_fixture(fixture);
  fixture.app.editor.select(1, 1);
  strcpy(fixture.clipboard, " **bold** ");
  key(fixture, CUI_KEY_V, CUI_MOD_SUPER);
  frame(fixture);
  checks.expect("inline-markdown-paste-preserves-surrounding-spaces",
    !strcmp(fixture.app.editor.document.content.text, "A bold B") &&
    fixture.app.editor.document.content.style[2].marks == MD_BOLD);
}

static void clipboard_quote_conversion(DispatchChecks &checks) {
  Fixture fixture = make_fixture("# Heading\n\n**“quoted”** and _‘one’_");
  defer close_fixture(fixture);
  MdDocument d = fixture.app.editor.document;
  key(fixture, CUI_KEY_A, CUI_MOD_SUPER);
  key(fixture, CUI_KEY_X, CUI_MOD_SUPER);
  frame(fixture);
  checks.expect("cut-exports-original-typographic-quotes",
    !strcmp(fixture.clipboard, "# Heading\n\n**“quoted”** and _‘one’_"));
  strcpy(fixture.clipboard, "# Heading\n\n**\"quoted\"** and _'one'_");
  key(fixture, CUI_KEY_V, CUI_MOD_SUPER);
  frame(fixture);
  checks.expect("paste-recovers-formatting-after-clipboard-straightens-quotes",
    !strcmp(d.content.text, "Heading\n“quoted” and ‘one’") &&
    d.content.style[0].kind == MD_H1 && d.content.style[8].marks == MD_BOLD &&
    d.content.style[sizeof("Heading\n“quoted” and ") - 1].marks == MD_ITALIC);

  key(fixture, CUI_KEY_A, CUI_MOD_SUPER);
  key(fixture, CUI_KEY_X, CUI_MOD_SUPER);
  frame(fixture);
  strcpy(fixture.clipboard, "# Heading\n\n**\"quoted\"** and _'two'_");
  key(fixture, CUI_KEY_V, CUI_MOD_SUPER);
  frame(fixture);
  checks.expect("changed-clipboard-markdown-parses-after-quote-conversion",
    !strcmp(d.content.text, "Heading\n\"quoted\" and 'two'") &&
    d.content.style[0].kind == MD_H1 && d.content.style[8].marks == MD_BOLD);
}

static void copy_and_scrolled_hide_cases(DispatchChecks &checks) {
  Fixture fixture =
    make_fixture("# Title\n\n**bold** and [link](https://example.com)\n");
  MdEditor editor = fixture.app.editor;
  editor.select(0, 1);
  frame(fixture);
  click(fixture, editor.copy_control);
  frame(fixture);
  checks.expect("copy-toolbar-entire-markdown",
    !strcmp(fixture.clipboard, editor.document.source.text));
  checks.expect("copy-toolbar-small-with-feedback",
    fabsf(editor.copy_control.w - 30) < 1 &&
      fabsf(editor.copy_control.h - 30) < 1 &&
      editor.copied_until > fixture.ui.time());
  editor.set_source_view(true);
  frame(fixture);
  fixture.clipboard[0] = 0;
  click(fixture, editor.copy_control);
  frame(fixture);
  checks.expect("copy-toolbar-source-view",
    !strcmp(fixture.clipboard, editor.document.source.text));
  close_fixture(fixture);
  Buffer text = auto Buffer.new();
  for (int i = 0; i < 80; i++) text.write("A paragraph to scroll.\n\n");
  fixture = make_fixture(text.str());
  editor = fixture.app.editor;
  editor.scroll_to(fixture.ui, 250);
  for (int i = 0; i < 5; i++) frame(fixture);
  float origin = editor.rect.y, inset = editor.document_top;
  checks.expect("hide-scroll-fixture-away-from-top",
    editor.viewport.y - editor.rect.y > 100);
  toggle_view(fixture, 0);
  for (int i = 0; i < 5; i++) frame(fixture);
  checks.expect("hide-scrolled-preserves-position",
    fabsf(editor.rect.y - origin) < 1 && editor.document_top == inset);
  toggle_view(fixture, 0);
  for (int i = 0; i < 5; i++) frame(fixture);
  checks.expect("show-scrolled-preserves-position",
    fabsf(editor.rect.y - origin) < 1 && editor.document_top == inset);
  editor.scroll_to(fixture.ui, 0);
  for (int i = 0; i < 5; i++) frame(fixture);
  toggle_view(fixture, 0);
  for (int i = 0; i < 5; i++) frame(fixture);
  checks.expect("hide-at-top-removes-clearance", editor.document_top == 16);
  close_fixture(fixture);
}
static void saved_state_case(DispatchChecks &checks) {
  Fixture fixture = make_fixture("abcd");
  frame(fixture);
  checks.expect("untitled-does-not-claim-persistent-save", !fixture.app.options.saved);
  fixture.app.file.name = strdup("fixture.md");
  fixture.app.file.remember();
  frame(fixture);
  checks.expect("saved-state-supplied-by-app", fixture.app.options.saved);
  fixture.ui.input_text("X");
  frame(fixture);
  frame(fixture);
  checks.expect("edit-clears-app-saved-state",
    fixture.app.file.dirty() && !fixture.app.options.saved);
  key(fixture, CUI_KEY_Z, CUI_MOD_PRIMARY);
  frame(fixture);
  frame(fixture);
  checks.expect("undo-to-saved-clears-modified",
    !fixture.app.file.dirty() && fixture.app.options.saved);
  fixture.app.command(<new>);
  frame(fixture);
  checks.expect("new-document-has-fresh-history",
    !fixture.app.file.text.buffer[0] && !fixture.app.file.dirty() &&
    !fixture.app.editor.document.history.at);
  close_fixture(fixture);
}

static void spelling_quality(DispatchChecks &checks) {
  const char *valid[] = {
    "metadata", "runtime", "codebase", "autocomplete", "tooltip", "browser", "markdown",
    "checkbox", "offline", "mdedit", "wasm", "friday", "gray", "grey", "colour", "color",
    "organize", "organise", "dictionary", "suggestions", "language", "spelling", "receive"
  };
  for (int i = 0; i < sizeof valid / sizeof *valid; i++)
    checks.expect(String.new(valid[i]), md_english_contains(valid[i]));
  const char *cases[][2] = {
    {"teh","the"}, {"recieve","receive"}, {"freind","friend"}, {"adress","address"},
    {"necesary","necessary"}, {"definitly","definitely"}, {"seperate","separate"},
    {"tomorow","tomorrow"}, {"writen","written"}, {"sendng","sending"}, {"chagnes","changes"},
    {"sugestions","suggestions"}, {"dictionry","dictionary"}, {"broswer","browser"},
    {"speling","spelling"}, {"untill","until"}, {"wierd","weird"}, {"mispell","misspell"},
    {"langauge","language"}, {"acomodate","accommodate"}, {"neccessery","necessary"},
    {"enviroment","environment"}, {"reccomend","recommend"}, {"comunicate","communicate"},
    {"imediatly","immediately"}, {"occured","occurred"}, {"tommorow","tomorrow"},
    {"sucessfull","successful"}, {"independant","independent"}, {"proffesional","professional"},
    {"recieved","received"}, {"availible","available"}, {"fuction","function"},
    {"thabk","thank"}, {"gpod","good"}, {"mssage","message"}, {"wrld","world"},
    {"quikc","quick"}, {"mesage","message"}, {"autocomplte","autocomplete"},
    {"metadta","metadata"}, {"toltipp","tooltip"}, {"spelk","spell"}, {"wrold","world"},
    {"definately","definitely"}, {"tge","the"}, {"acommodte","accommodate"}
  };
  const char *out[3];
  for (int i = 0; i < sizeof cases / sizeof *cases; i++) {
    const char *typo = cases[i][0];
    int n = md_english_suggest(typo, out);
    checks.expect(String.new(typo), !md_english_contains(typo) && n > 0 && n <= 3 &&
      !strcmp(out[0], cases[i][1]));
  }
  checks.expect("no-distant-guesses", !md_english_suggest("zzyxxwq", out));
}

static void writing_rules(DispatchChecks &checks) {
  Fixture fixture = make_fixture("hello  world!!\n\n`code  sample!!`\n\nWait...\n\nhttps://example.com/path??");
  defer close_fixture(fixture);
  MdEditor e = fixture.app.editor;
  MdProof *p = &fixture.app.proof;
  p.due = 0;
  frame(fixture);
  checks.expect("writing-opt-in", !e.review_count());
  p.settings.spelling_off = p.settings.repeat_off = true;
  p.settings.checks = MD_CAPITAL | MD_PUNCTUATION | MD_SPACES;
  p.started = false;
  frame(fixture);
  e.select(0,0);
  Symbol kinds[] = {<capital>, <spaces>, <punct>};
  for (int i = 0; i < 3; i++) {
    p.due = 0;
    frame(fixture);
    checks.expect("writing-prose", e.review_count() == 3-i && e.review_mark(1).kind == kinds[i]);
    key(fixture, CUI_KEY_F7, 0);
    key(fixture, CUI_KEY_ENTER, 0);
    frame(fixture);
  }
  checks.expect("writing-replace", !strncmp(fixture.app.file.text.buffer, "Hello world!", 12));
  key(fixture, CUI_KEY_Z, CUI_MOD_PRIMARY);
  frame(fixture);
  checks.expect("writing-undo", !strncmp(fixture.app.file.text.buffer, "Hello world!!", 13));
}

static void review_case(DispatchChecks &checks) {
  Fixture fixture = make_fixture("Read the the **guide** and recieve [teh](https://exampel.org) answer by Friday.\n\n"
    "`speling` https://speling.com sólo café don’t TEST x2c\n\n```\nspeling\n```");
  defer close_fixture(fixture);
  MdEditor e = fixture.app.editor;
  e.select(0, 0);
  fixture.app.proof.due = 0;
  frame(fixture);
  checks.expect("review-only-prose", e.review_count() == 3 && e.review_mark(1).kind == <repeat> &&
    e.review_mark(2).kind == <spelling> && e.review_mark(3).kind == <spelling>);
  key(fixture, CUI_KEY_F7, 0);
  frame(fixture); frame(fixture);
  checks.expect("review-open-without-selection-change",
    e.review.current == 1 && e.review.open && e.review.presented && !e.document.cursor);
  key(fixture, CUI_KEY_F7, 0);
  frame(fixture); frame(fixture);
  if (!md_browser()) {
    fixture.screen.begin();
    fixture.app.draw(fixture.ui);
    fixture.screen.end();
    fixture.screen.write_png("builds/review.png");
  }
  checks.expect("review-ranked-choices", e.review.current == 2 && fixture.app.proof.suggestions &&
    !strcmp(fixture.app.proof.alternatives[0].text, "receive"));
  key(fixture, CUI_KEY_F7, CUI_MOD_SHIFT);
  key(fixture, CUI_KEY_ENTER, 0);
  frame(fixture);
  checks.expect("review-accept", !strncmp(fixture.app.file.text.buffer, "Read the **guide**", 18)
    && !e.review_count() && !e.review.open);
  key(fixture, CUI_KEY_Z, CUI_MOD_PRIMARY);
  frame(fixture);
  checks.expect("review-undo", !strncmp(fixture.app.file.text.buffer, "Read the the ", 13));
  e.set_source_view(true);
  fixture.app.proof.due = 0;
  frame(fixture); frame(fixture);
  MdReviewMark typo = e.review_mark(3);
  float x = e.layout.positions[typo.start].x;
  MdLine row = e.layout.lines[0];
  click(fixture, (cui_rect){e.rect.x + x + 2, e.rect.y + row.y + row.h/2 + 6, 1, 1});
  frame(fixture); frame(fixture); frame(fixture);
  checks.expect("review-source-click", e.review.open && e.review.current == 3 &&
    !strcmp(fixture.app.proof.alternatives[0].text, "the"));
  click(fixture, e.review.first_choice);
  frame(fixture);
  checks.expect("review-correct-link-label", strstr(fixture.app.file.text.buffer, "[the](https://exampel.org)") != NULL);
  key(fixture, CUI_KEY_F7, 0);
  key(fixture, CUI_KEY_ESCAPE, 0);
  frame(fixture);
  checks.expect("review-escape", !e.review.open && e.focus);
}

static void review_pointer_case(DispatchChecks &checks) {
  Fixture fixture = make_fixture("Please recieve the the report.");
  defer close_fixture(fixture);
  MdEditor e = fixture.app.editor;
  fixture.app.proof.due = 0;
  frame(fixture);
  MdPosition typo = e.layout.positions[e.review_mark(1).visible];
  MdPosition repeat = e.layout.positions[e.review_mark(2).visible];
  float y = e.rect.y + typo.y + typo.h/2;
  float x = e.rect.x + typo.x;
  fixture.ui.input_mouse_move(x + 2, y);
  fixture.ui.input_mouse_button(CUI_MOUSE_LEFT, true);
  fixture.ui.input_mouse_move(x + 30, y);
  fixture.ui.input_mouse_button(CUI_MOUSE_LEFT, false);
  frame(fixture);
  checks.expect("review-drag-selects", !e.review.open && e.document.cursor != e.document.anchor);
  click(fixture, (cui_rect){x + 14, y, 1, 1});
  frame(fixture); frame(fixture); frame(fixture);
  cui_rect panel = e.review.panel;
  checks.expect("review-click-word", e.review.open && e.review.current == 1 &&
    panel.x <= x && panel.x + 20 > x && panel.y > y && panel.y < y + 30);
  click(fixture, (cui_rect){e.rect.x + repeat.x + 5, y, 1, 1});
  frame(fixture); frame(fixture); frame(fixture);
  checks.expect("review-switch-word", e.review.open && e.review.current == 2 &&
    e.review.panel.x > panel.x);
  panel = e.review.panel;
  unsigned revision = e.document.revision;
  click(fixture, (cui_rect){panel.x + 24, panel.y + panel.h - 21, 1, 1});
  frame(fixture); frame(fixture);
  checks.expect("review-ignore-button", !e.review.open && e.review_count() == 1 &&
    e.document.revision == revision && e.review_mark(1).kind == <spelling>);
  click(fixture, (cui_rect){x + 14, y, 1, 1});
  frame(fixture); frame(fixture);
  fixture.ui.input_text("x");
  frame(fixture);
  checks.expect("review-resume-edit", !e.review.open && strstr(fixture.app.file.text.buffer, "x"));
}

static void coedit_case(DispatchChecks &checks) {
  Pool.open();
  defer Pool.close();
  Fixture fixture = make_fixture("Ship [this](private) soon. More soon.");
  defer close_fixture(fixture);
  MdEditor e = fixture.app.editor;
  MdDocument d = e.document;
  MdCoedit *c = &fixture.app.proof.coedit;
  checks.expect("coedit-idle", !c.status);
  e.select(0, 15);
  String payload = fixture.app.proof.coedit.request(e, "What is missing?");
  Map expected = {"request": 1, "passage": "p1", "text": "Ship this soon.", "instruction": "What is missing?"};
  checks.expect("coedit-exact-request", payload && !strcmp(payload, ((Var)expected).json()));
  unsigned first = c.id;
  fixture.app.proof.coedit.request(e, "Review again");
  checks.expect("coedit-superseded", !fixture.app.proof.coedit.answer(d, first, "p1", "soon", "When?", NULL, NULL));
  checks.expect("coedit-question", fixture.app.proof.coedit.answer(d, c.id, "p1", "soon", "When?", NULL, NULL));
  frame(fixture);
  key(fixture, CUI_KEY_F7, 0);
  key(fixture, CUI_KEY_ENTER, 0);
  frame(fixture);
  checks.expect("coedit-question-only", e.review.open && !d.history.at && e.review_mark(1).kind == <coedit>);
  key(fixture, CUI_KEY_ESCAPE, 0);
  frame(fixture);
  fixture.app.proof.coedit.request(e, "Friday is confirmed");
  e.select(21, 25);
  checks.expect("coedit-alternatives", fixture.app.proof.coedit.answer(d, c.id, "p1", "soon",
    "Give a date.", "on Friday", "this Friday"));
  fixture.ui.set_theme(CUI_THEME_DARK);
  fixture.ui.set_viewport(470, 520, 1);
  frame(fixture); frame(fixture);
  key(fixture, CUI_KEY_F7, 0);
  frame(fixture); frame(fixture);
  checks.expect("review-narrow", e.review.open && e.settings_control.x + e.settings_control.w <= 470 &&
    e.review.first_choice.x >= 0 && e.review.first_choice.x + e.review.first_choice.w <= 470);
  if (!md_browser()) {
    fixture.screen.begin();
    fixture.app.draw(fixture.ui);
    fixture.screen.end();
    fixture.screen.write_png("builds/coedit.png");
  }
  key(fixture, CUI_KEY_ENTER, 0);
  frame(fixture);
  checks.expect("coedit-original-target", c.status == <accepted> &&
    !strcmp(fixture.app.file.text.buffer, "Ship [this](private) on Friday. More soon."));
  key(fixture, CUI_KEY_Z, CUI_MOD_PRIMARY);
  frame(fixture);
  checks.expect("coedit-undo", !strcmp(fixture.app.file.text.buffer, "Ship [this](private) soon. More soon."));
  e.select(0, d.content.length);
  fixture.app.proof.coedit.request(e, "Review dates");
  checks.expect("coedit-ambiguous", fixture.app.proof.coedit.answer(d, c.id, "p1", "soon",
    "Give a date.", "on Friday", NULL) && c.ambiguous && !*c.alternatives[0]);
  fixture.app.proof.coedit.cancel();
  fixture.app.proof.coedit.request(e, "Review dates");
  fixture.app.proof.coedit.cancel();
  checks.expect("coedit-cancel", !fixture.app.proof.coedit.answer(d, c.id, "p1", "Ship", "Why?", NULL, NULL));
  fixture.app.proof.coedit.request(e, "Review dates");
  fixture.ui.input_text("Now");
  frame(fixture);
  checks.expect("coedit-stale", !fixture.app.proof.coedit.answer(d, c.id, "p1", "Ship", "Why?", NULL, NULL)
    && c.status == <stale>);
  e.select(0, d.content.length);
  fixture.app.proof.coedit.request(e, "Review");
  unsigned last = c.id;
  fixture.app.file.replaced = true;
  frame(fixture);
  checks.expect("coedit-replaced", !c.status && !*c.excerpt &&
    !fixture.app.proof.coedit.answer(fixture.app.editor.document, last, "p1", "Now", "Why?", NULL, NULL));
}

// Exercise the inline workflow with deterministic replies, without a model.
static String local_reply(Map value) {
  Map response = {"done": Json.bool(1), "done_reason": "stop",
                  "message": {"content": ((Var)value).json()}};
  return ((Var)response).json();
}

static void inline_review_case(DispatchChecks &checks) {
  Pool.open();
  defer Pool.close();
  Fixture fixture = make_fixture("We are in the process of reviewing the draft.");
  defer close_fixture(fixture);
  MdEditor e = fixture.app.editor;
  MdDocument d = e.document;
  MdCoedit *c = &fixture.app.proof.coedit;
  e.select(3, 34);
  frame(fixture); frame(fixture);
  if (md_browser()) {
    MdReviewMenu web = fixture.app.proof.menu(e);
    checks.expect("web-no-rewrite", !web.selection.action && !e.review.trigger.w);
    fixture.app.proof.toggle_auto(fixture.ui.time());
    checks.expect("web-no-auto-review", !fixture.app.proof.automatic && !fixture.app.proof.auto_due);
    checks.expect("web-no-model-request", !fixture.app.proof.coedit.begin(e, <shorter>, 3, 34) &&
      !c.job && !c.id && !*c.excerpt);
    return;
  }
  checks.expect("rewrite-selection-button", e.review.trigger.w > 0 && !c.job && !c.id);
  click(fixture, e.review.trigger);
  frame(fixture); frame(fixture);
  MdReviewMenu menu = fixture.app.proof.menu(e);
  checks.expect("rewrite-six-local-choices", e.review.open && menu.grid && menu.count == 6 &&
    !c.id && !fixture.app.proof.automatic);
  key(fixture, CUI_KEY_ESCAPE, 0);
  frame(fixture); frame(fixture);
  checks.expect("rewrite-escape", !e.review.open && !c.id && d.anchor == 3 && d.cursor == 34);
  fixture.app.proof.coedit.request(e, "Shorter");
  c.mode = <shorter>;
  Map body = Json.parse(fixture.app.proof.coedit.message()).map();
  Array messages = body["messages"].array();
  checks.expect("rewrite-only-selection", messages.len() == 2 &&
    messages[1].map()["content"].str() == "are in the process of reviewing");
  String reply = local_reply({"alternatives": ["are reviewing", "are reviewing"]});
  checks.expect("rewrite-rejected-input", !fixture.app.proof.coedit.receive(d, c.id, "bad") &&
    !fixture.app.proof.coedit.receive(d, c.id, local_reply({"alternatives": [123]})) &&
    !fixture.app.proof.coedit.receive(d, c.id + 1, reply));
  c.mode = <longer>;
  checks.expect("rewrite-respects-length", fixture.app.proof.coedit.receive(d, c.id, reply) &&
    c.status == <unchanged> && !c.publish);
  fixture.app.proof.coedit.request(e, "Shorter");
  c.mode = <shorter>;
  fixture.app.proof.rewrite = <waiting>;
  e.review.open = true;
  checks.expect("rewrite-distinct", fixture.app.proof.coedit.receive(d, c.id, reply) &&
    !*c.alternatives[1]);
  frame(fixture); frame(fixture);
  checks.expect("rewrite-ready", e.review.open && e.review_mark(e.review.current).kind == <coedit>);
  key(fixture, CUI_KEY_ENTER, 0);
  frame(fixture);
  checks.expect("rewrite-accepted", !strcmp(d.source.text, "We are reviewing the draft.") &&
    c.status == <accepted>);
  key(fixture, CUI_KEY_Z, CUI_MOD_PRIMARY);
  frame(fixture);
  checks.expect("rewrite-undo", !strcmp(d.source.text, "We are in the process of reviewing the draft."));
  e.select(0, d.content.length);
  fixture.app.proof.coedit.request(e, "Inspect");
  c.mode = <inspect>;
  checks.expect("rewrite-unmatched-quote", !fixture.app.proof.coedit.receive(d, c.id,
    local_reply({"quote": "unrelated", "alternatives": ["unwanted"]})));
  checks.expect("rewrite-phrase", fixture.app.proof.coedit.receive(d, c.id,
    local_reply({"quote": "We are in the process of reviewing the draft.",
                 "alternatives": ["We are reviewing the draft."]})) &&
    !strcmp(c.quote, "in the process of reviewing") && !strcmp(c.alternatives[0], "reviewing"));
  frame(fixture);
  checks.expect("rewrite-no-focus-change", !e.review.open && e.review_mark(1).kind == <coedit>);
  fixture.app.proof.finish(e, fixture.ui, (MdEditorResult){.review_id = 1, .review_action = <dismiss>});
  frame(fixture);
  checks.expect("rewrite-dismissed", c.status == <dismissed> && !e.review_count() && !d.history.at);
}

static void review_lifecycle(DispatchChecks &checks) {
  Fixture fixture = make_fixture("teh guide");
  defer close_fixture(fixture);
  MdEditor e = fixture.app.editor;
  e.select(3, 3);
  key(fixture, CUI_KEY_F7, 0);
  key(fixture, CUI_KEY_ENTER, 0);
  fixture.ui.input_text("!");
  frame(fixture);
  // Typing in formatted view escapes the exclamation mark in Markdown.
  checks.expect("review-before-queued-typing", !strcmp(fixture.app.file.text.buffer, "the\\! guide\n"));
  fixture.app.file.remember();
  e.select(0, 0);
  fixture.ui.input_text("misspeling ");
  frame(fixture);
  key(fixture, CUI_KEY_F7, 0);
  key(fixture, CUI_KEY_ENTER, 0);
  key(fixture, CUI_KEY_Z, CUI_MOD_PRIMARY);
  frame(fixture);
  checks.expect("review-before-queued-undo", !strcmp(fixture.app.file.text.buffer, "misspeling the\\! guide\n"));
  fixture.app.proof.due = 0;
  frame(fixture);
  unsigned revision = e.document.revision;
  fixture.app.proof.finish(e, fixture.ui, (MdEditorResult){.review_action = <dismiss>, .review_id = 1});
  frame(fixture);
  checks.expect("review-dismiss-preserves-text", !e.review_count() && e.document.revision == revision);
  e.select(0, 0);
  fixture.ui.input_text("misspeling ");
  frame(fixture);
  fixture.app.proof.due = 0;
  frame(fixture);
  fixture.app.proof.finish(e, fixture.ui, (MdEditorResult){.review_action = <ignore>, .review_id = 1});
  frame(fixture);
  fixture.app.proof.due = 0;
  frame(fixture);
  checks.expect("review-ignore-keeps-repetition", e.review_count() == 1 && e.review_mark(1).kind == <repeat>);
  fixture.app.file.replaced = true;
  frame(fixture); frame(fixture);
  fixture.app.proof.due = 0;
  frame(fixture);
  checks.expect("review-note-scope", fixture.app.editor.review_count() == 2);
}
