import "x2cui" with App, Ui, Offscreen, TextField;
import "md_edit" with MdEditor, MdEditorOptions, MdEditorResult, MdInput, MD_FRAMED, MD_FULL_BLEED;

typedef struct Host {
  MdEditor editor;
  char markdown[4096], saved_text[4096];
  TextField title;
  bool full_bleed, controls;
  int save_requests;
} Host;

int main(int argc, char **argv) {
  MdEditor editor = auto MdEditor.new();
  TextField title = TextField.new(128);
  defer {
    xfree(title.buffer);
    xfree(title);
  }
  Host host = { .editor = editor, .title = title };
  bool verify = false;
  for (int i = 1; i < argc; i++) {
    if (!strcmp(argv[i], "--check")) verify = true;
    if (!strcmp(argv[i], "--full-bleed")) host.full_bleed = true;
    if (!strcmp(argv[i], "--controls")) host.controls = true;
  }
  if (verify) return check(&host);

  strcpy(host.markdown, "# Notes\n\nEdit this Markdown.");
  strcpy(host.saved_text, host.markdown);
  App app = auto App.open(title: "MDEdit embed demo",
    width: 640, height: 480, min_width: 360, min_height: 440);
  MdInput input = auto attach_input(app.ui());
  while (app.frame()) input.draw(draw, route, &host);
  return 0;
}

// The example has no file store. Keep an in-memory snapshot only.
static void host_save(Host *host) {
  strcpy(host.saved_text, host.markdown);
  host.save_requests++;
}

static void draw(Ui ui, void *context) {
  ui.set_tooltips_enabled(false);
  Host *host = context;
  MdEditorOptions options = {
    .label = "Markdown", .height = host.full_bleed ? -1 : 320,
    .presentation = host.full_bleed ? MD_FULL_BLEED : MD_FRAMED,
    .toolbar = host.controls, .status_bar = host.controls,
    .save_enabled = strcmp(host.markdown, host.saved_text) != 0,
    .ui_theme_control = host.controls
  };
  ui.column (width: fill, height: fill, pad: 16, gap: 12) {
    ui.input("title", host.title, label: "Host title");
    if (host.save_requests)
      ui.text("The host handled Save. This demo keeps text in memory.");
    MdEditorResult result = host.editor.draw(ui, "markdown", host.markdown, sizeof host.markdown, options);
    if (result.file_action == <save>) host_save(host);
    if (result.ui_theme)
      ui.set_theme(result.ui_theme == <dark> ? CUI_THEME_DARK : CUI_THEME_LIGHT);
  }
}

static bool route(Ui ui, void *context, const cui_input_event *event) {
  Host *host = context;
  if (host.editor.event(ui, event)) return true;
  if (ui.window_focused() && !host.editor.dialog_open() &&
      event.kind == CUI_INPUT_KEY && event.down && !ui.input_repeated() &&
      event.key == CUI_KEY_S &&
      (event.mods == CUI_MOD_PRIMARY || event.mods == CUI_MOD_SUPER)) {
    host_save(host);
    return true;
  }
  return false;
}

static void sync_focus(Ui ui, void *context) {
  Host *host = context;
  host.editor.sync_focus(ui);
}

static bool take_reconcile(void *context) {
  Host *host = context;
  return host.editor.take_reconcile_request();
}

static MdInput attach_input(Ui ui) {
  MdInput input = MdInput.new(ui);
  input.after_frame = sync_focus;
  input.needs_reconcile = take_reconcile;
  return input;
}

static void test_frame(Ui ui, MdInput input, Host *host) {
  ui.begin_frame(1.0f / 60);
  input.draw(draw, route, host);
}

static void key(Ui ui, cui_key code, int mods) {
  ui.input_key(code, true, mods);
  ui.input_key(code, false, mods);
}

static int check(Host *host) {
  MdEditor editor = host.editor;
  Offscreen screen = auto Offscreen.open(640, 480);
  Ui ui = screen.ui();
  ui.set_reduced_motion(true);
  MdInput input = auto attach_input(ui);
  test_frame(ui, input, host);
  editor.request_focus();
  test_frame(ui, input, host);

  ui.input_text("A");
  key(ui, CUI_KEY_LEFT, 0);
  ui.input_text("B");
  test_frame(ui, input, host);
  if (strcmp(host.markdown, "BA\n")) {
    fprintf(stderr, "Ordered input failed: %s\n", host.markdown);
    return 1;
  }

  key(ui, CUI_KEY_F, CUI_MOD_PRIMARY);
  test_frame(ui, input, host);
  if (!editor.find_bar.open) {
    fprintf(stderr, "Find did not open\n");
    return 1;
  }
  // Queue text before key-up so key-up cannot supply an intervening UI pass.
  ui.input_key(CUI_KEY_ESCAPE, true, 0);
  ui.input_text("C");
  ui.input_key(CUI_KEY_ESCAPE, false, 0);
  test_frame(ui, input, host);
  if (strcmp(host.markdown, "BCA\n") || editor.find_bar.open || !editor.focus) {
    fprintf(stderr, "Find did not return input to the editor: %s\n",
            host.markdown);
    return 1;
  }

  key(ui, CUI_KEY_TAB, 0);
  key(ui, CUI_KEY_TAB, CUI_MOD_SHIFT);
  ui.input_text("T");
  test_frame(ui, input, host);
  if (*host.title.buffer || strcmp(host.markdown, "BCTA\n") || !editor.focus) {
    fprintf(stderr, "Tab did not keep input in the Markdown editor\n");
    return 1;
  }
  key(ui, CUI_KEY_S, CUI_MOD_PRIMARY);
  test_frame(ui, input, host);
  if (host.save_requests != 1 || strcmp(host.markdown, "BCTA\n")) {
    fputs("Save did not reach the containing host\n", stderr);
    return 1;
  }
  key(ui, CUI_KEY_S, CUI_MOD_SUPER);
  test_frame(ui, input, host);
  if (host.save_requests != 2) {
    fputs("Command-S did not reach the containing host\n", stderr);
    return 1;
  }
  host.controls = true;
  test_frame(ui, input, host);
  test_frame(ui, input, host);
  if (editor.save_enabled || !editor.save_control.w) return 1;
  ui.input_text("D");
  test_frame(ui, input, host);
  test_frame(ui, input, host);
  cui_rect save = editor.save_control;
  if (!editor.save_enabled) return 1;
  ui.input_mouse_move(save.x + save.w / 2, save.y + save.h / 2);
  ui.input_mouse_button(CUI_MOUSE_LEFT, true);
  ui.input_mouse_button(CUI_MOUSE_LEFT, false);
  test_frame(ui, input, host);
  test_frame(ui, input, host);
  if (host.save_requests != 3 || editor.save_enabled || editor.saved_until ||
      strcmp(host.saved_text, host.markdown)) return 1;
  cui_rect file = editor.file_control;
  ui.input_mouse_move(file.x + file.w / 2, file.y + file.h / 2);
  ui.input_mouse_button(CUI_MOUSE_LEFT, true);
  ui.input_mouse_button(CUI_MOUSE_LEFT, false);
  test_frame(ui, input, host);
  cui_rect clear = {0}, close = {0};
  ui.id ("markdown") ui.id ("toolbar") {
    ui.push_id_int((int)(ui.make_id("File") ^ 0x3E40u));
    clear = ui.get_rect(ui.make_id("Clear"));
    close = ui.get_rect(ui.make_id("Close"));
    ui.pop_id();
  }
  if (!clear.w || close.w) {
    fputs("Default embed menu must offer Clear without Close\n", stderr);
    return 1;
  }
  ui.input_mouse_move(clear.x + clear.w / 2, clear.y + clear.h / 2);
  ui.input_mouse_button(CUI_MOUSE_LEFT, true);
  ui.input_mouse_button(CUI_MOUSE_LEFT, false);
  test_frame(ui, input, host);
  test_frame(ui, input, host);
  if (*host.markdown) { fputs("Clear did not empty the embed\n", stderr); return 1; }
  key(ui, CUI_KEY_Z, CUI_MOD_PRIMARY);
  test_frame(ui, input, host);
  if (strcmp(host.markdown, host.saved_text)) {
    fputs("Clear could not be undone\n", stderr);
    return 1;
  }
  puts("Embed demo passed: ordered input, Find reconciliation, "
       "Tab keeps editor focus, host Save command, default Clear menu and Undo.");
  return 0;
}
