import "x2cui" with Ui, Offscreen, TextField;
import "md_edit" with MdEditor, MdEditorOptions, MdInput;

typedef struct FocusHost {
  Ui ui;
  MdInput input;
  MdEditor first, second;
  TextField first_field, second_field, popup_text;
  bool hide_second, disable_second, request_after_draw;
} FocusHost;

typedef struct FocusChecks {
  int failures;
} FocusChecks;

int main(void) {
  Offscreen screen = auto Offscreen.open(1040, 820);
  Ui ui = screen.ui();
  ui.set_reduced_motion(true);
  MdEditor first = auto MdEditor.new();
  MdEditor second = auto MdEditor.new();
  TextField first_field = TextField.new(1024);
  defer close_field(first_field);
  first_field.set("first");
  TextField second_field = TextField.new(1024);
  defer close_field(second_field);
  second_field.set("second");
  TextField popup_field = TextField.new(1024);
  defer close_field(popup_field);
  MdInput input = auto MdInput.new(ui);
  input.after_frame = sync_focus;
  input.needs_reconcile = reconcile;
  FocusHost host = {.ui = ui,
    .input = input,
    .first = first,
    .second = second,
    .first_field = first_field,
    .second_field = second_field,
    .popup_text = popup_field};
  FocusChecks checks = {0};
  for (int i = 0; i < 4; i++) host.frame();
  host.first.select(0, 0);
  host.second.select(0, 0);
  host.frame();
  ui.input_text("X");
  host.frame();
  checks.expect("two-editor-last-request",
    !strcmp(host.first.document.content.text, "first") &&
      !strcmp(host.second.document.content.text, "Xsecond") &&
      !ui.component_has_input(host.first.focus_id) &&
      ui.component_has_input(host.second.focus_id));
  host.first.request_focus();
  host.frame();
  host.request_after_draw = true;
  host.frame();
  ui.input_text("Y");
  host.frame();
  checks.expect("request-after-submission",
    !strcmp(host.second.document.content.text, "XYsecond") &&
      !strcmp(host.first.document.content.text, "first"));
  host.first.select(0, 0);
  host.frame();
  ui.popover_open("tools");
  for (int i = 0; i < 3; i++) host.frame();
  ui.input_text("Z");
  host.frame();
  checks.expect(
    "popup-excludes-editor", !strcmp(host.first.document.content.text,
      "first") &&
                               !strcmp(host.popup_text.buffer, "Z"));
  ui.popover_close("tools");
  host.first.request_focus();
  host.frame();
  ui.input_text("Q");
  host.frame();
  checks.expect(
    "popup-close-text", !strcmp(host.first.document.content.text, "Qfirst"));
  host.disable_second = true;
  host.second.request_focus();
  host.frame();
  checks.expect(
    "disabled-target", !ui.component_has_input(host.second.focus_id));
  host.disable_second = false;
  host.hide_second = true;
  host.second.request_focus();
  host.frame();
  host.hide_second = false;
  host.frame();
  checks.expect(
    "absent-request-expires", !ui.component_has_input(host.second.focus_id));
  host.second.request_focus();
  host.frame();
  host.hide_second = true;
  host.frame();
  host.hide_second = false;
  host.frame();
  checks.expect("removed-focus-does-not-return",
    !ui.component_has_input(host.second.focus_id));
  host.first.select(0, 0);
  host.frame();
  ui.input_key(CUI_KEY_SPACE, true, 0);
  ui.input_text(" ");
  ui.input_key(CUI_KEY_SPACE, false, 0);
  ui.input_key(CUI_KEY_ENTER, true, 0);
  ui.input_key(CUI_KEY_ENTER, false, 0);
  host.frame();
  checks.expect("space-enter-editor",
    host.first.document.content.text[0] == ' ' &&
      host.first.document.content.text[1] == '\n');
  host.second.select(0, 0);
  host.frame();
  ui.input_key(CUI_KEY_F, true, CUI_MOD_PRIMARY);
  ui.input_key(CUI_KEY_F, false, 0);
  host.frame();
  ui.input_text("second");
  host.frame();
  checks.expect(
    "two-editor-find-owned", host.second.find_bar.open &&
      !host.first.find_bar.open &&
                               !strcmp(host.second.find_bar.query.buffer,
                                 "second") &&
                               !*host.first.find_bar.query.buffer);
  cui_id second_field = ui.focused_id();
  ui.input_key(CUI_KEY_ESCAPE, true, 0);
  ui.input_key(CUI_KEY_ESCAPE, false, 0);
  host.frame();
  host.first.request_focus();
  host.frame();
  ui.input_key(CUI_KEY_F, true, CUI_MOD_PRIMARY);
  ui.input_key(CUI_KEY_F, false, 0);
  host.frame();
  checks.expect("two-editor-dialog-ids-scoped",
    host.first.find_bar.open && !host.second.find_bar.open &&
      ui.focused_id() != second_field);
  ui.input_key(CUI_KEY_ESCAPE, true, 0);
  ui.input_key(CUI_KEY_ESCAPE, false, 0);
  host.frame();
  ui.input_focus(false);
  ui.input_text("BAD");
  host.frame();
  checks.expect(
    "blur-excludes-editor", strstr(host.first.document.content.text,
      "BAD") == NULL &&
                              !ui.component_has_input(host.first.focus_id));
  canvas_keys(checks);
  builtin_forward_focus(checks);
  return checks.failures ? 1 : 0;
}

static void FocusChecks.expect(FocusChecks &checks, String name, bool ok) {
  printf("%s,%s\n", name, ok ? "PASS" : "FAIL");
  checks.failures += !ok;
}

static void draw(Ui ui, void *data) {
  FocusHost *host = data;
  ui.column (width: fill, height: fill, gap: 12) {
    host.first.draw(ui, "first", host.first_field.buffer,
      host.first_field.capacity, (MdEditorOptions){.height = 200});
    if (!host.hide_second)
      host.second.draw(ui, "second", host.second_field.buffer,
        host.second_field.capacity,
        (MdEditorOptions){.height = 200, .disabled = host.disable_second});
    ui.button("Tools");
    ui.popover ("tools", width: 300)
      ui.input("popup-text", host.popup_text, autofocus: true);
  }
  if (host.request_after_draw) {
    host.second.request_focus();
    host.request_after_draw = false;
  }
}
static bool route(Ui ui, void *data, const cui_input_event *event) {
  FocusHost *host = data;
  return host.first.event(ui, event) ||
         (!host.hide_second && host.second.event(ui, event));
}
static void sync_focus(Ui ui, void *data) {
  FocusHost *host = data;
  host.first.sync_focus(ui);
  if (host.hide_second)
    host.second.ownership(false);
  else
    host.second.sync_focus(ui);
}

static bool reconcile(void *data) {
  FocusHost *host = data;
  bool first = host.first.take_reconcile_request();
  bool second = host.second.take_reconcile_request();
  return first || second;
}

static void FocusHost.frame(FocusHost &host) {
  host.ui.begin_frame(0);
  host.input.draw(draw, route, &host);
}

static void canvas_keys(FocusChecks &checks) {
  for (int text = 0; text < 2; text++) {
    Offscreen screen = auto Offscreen.open(200, 100);
    Ui ui = screen.ui();
    cui_canvas_opts opts = { .focusable = true, .component_input = text != 0 };
    ui.begin_frame(0);
    cui_canvas_ex(ui, "canvas", CUI_FILL, CUI_FILL, NULL, NULL, 0, &opts);
    ui.end_frame();
    ui.input_key(CUI_KEY_TAB, true, 0);
    ui.begin_frame(0);
    cui_canvas_ex(ui, "canvas", CUI_FILL, CUI_FILL, NULL, NULL, 0, &opts);
    ui.end_frame();
    ui.input_key(CUI_KEY_TAB, false, 0);
    checks.expect(text ? "text-canvas-tab" : "button-canvas-tab",
      cui_focus_visible(ui, ui.make_id("canvas")));
    cui_key keys[] = {CUI_KEY_SPACE, CUI_KEY_ENTER};
    for (int k = 0; k < 2; k++) {
      ui.input_key(keys[k], true, 0);
      ui.begin_frame(0);
      cui_canvas_result r =
        cui_canvas_ex(ui, "canvas", CUI_FILL, CUI_FILL, NULL, NULL, 0, &opts);
      ui.end_frame();
      checks.expect(text ? (k ? "text-enter-no-click" : "text-space-no-click")
                         : (k ? "button-enter-click" : "button-space-click"),
        r.clicked == !text);
      ui.input_key(keys[k], false, 0);
    }
  }
}
static void builtin_forward_focus(FocusChecks &checks) {
  Offscreen screen = auto Offscreen.open(300, 100);
  Ui ui = screen.ui();
  char text[64] = "original";
  ui.begin_frame(0);
  cui_inline_edit_ex(ui, "edit", text, sizeof text, NULL);
  ui.end_frame();
  ui.input_key(CUI_KEY_TAB, true, 0);
  ui.begin_frame(0);
  cui_inline_edit_ex(ui, "edit", text, sizeof text, NULL);
  ui.end_frame();
  ui.input_key(CUI_KEY_TAB, false, 0);
  ui.input_key(CUI_KEY_ENTER, true, 0);
  ui.begin_frame(0);
  cui_inline_edit_ex(ui, "edit", text, sizeof text, NULL);
  ui.end_frame();
  ui.input_key(CUI_KEY_ENTER, false, 0);
  ui.input_text("replacement");
  ui.begin_frame(0);
  cui_inline_edit_ex(ui, "edit", text, sizeof text, NULL);
  ui.end_frame();
  checks.expect("builtin-inline-forward-focus", !strcmp(text, "replacement"));
}
static void close_field(TextField field) {
  xfree(field.buffer);
  xfree(field);
}
