#include "app.x"

bool md_clipboard_begin(void);
bool md_clipboard_owned(void);
bool md_clipboard_own(const char *expected);
bool md_clipboard_unchanged(const char *expected);
bool md_clipboard_end(void);
void md_clipboard_key(void *window, char key);
void md_clipboard_report(int descriptor);
int md_clipboard_copy_process(const char *binary, const char *mode);

typedef struct ClipboardCheck {
  MdApp state;
  App window;
  MdInput input;
} ClipboardCheck;

static const char *clipboard_markdown = "# Heading\n\n**bold** and _caf\xc3\xa9 \xe4\xb8\xad \xf0\x9f\x99\x82_\n\n- [x] [link](https://example.test)\n";

int main(int argc, char **argv) {
  MdApp state = auto MdApp.new("");
  App window = auto App.open(title: "Native clipboard verification",
    width: 1040, height: 820, hidden: true, continuous: true);
  MdInput input = auto MdInput.new(window.ui());
  input.after_frame = md_sync_owner;
  input.needs_reconcile = md_reconcile;
  ClipboardCheck check = {state, window, input};
  check.frames(5);
  if (argc > 1) {
    int result = check.copy(argv[1]);
    if (argc == 3) md_clipboard_report(atoi(argv[2]));
    return result;
  }

  if (!md_clipboard_begin()) {
    fprintf(stderr, "FAIL: could not preserve every existing clipboard format\n");
    return 1;
  }
  defer md_clipboard_end();
  int failed = md_clipboard_copy_process(argv[0], "--copy-failure");
  if (failed != 1 || !md_clipboard_unchanged(clipboard_markdown) ||
      !md_clipboard_end() || !md_clipboard_begin()) {
    fprintf(stderr, "FAIL: failed copier cleanup did not restore the clipboard\n");
    return 1;
  }
  int result = check.matrix(argv[0]);
  if (!md_clipboard_end()) {
    fprintf(stderr, "FAIL: could not restore existing clipboard formats\n");
    return 1;
  }
  return result;
}

static int ClipboardCheck.copy(ClipboardCheck &check, const char *mode) {
  bool source = strstr(mode, "source") != NULL;
  bool cut = !strncmp(mode, "--cut", 5);
  MdEditor editor = check.state.editor;
  check.state.file.text.set(String.new(clipboard_markdown));
  check.frames(2);
  editor.set_source_view(source);
  check.frames(2);
  MdDocument document = editor.document;
  if (source) editor.source_select(0, document.source.length);
  else editor.select(0, document.content.length);
  check.frames(2);

  if (!strcmp(mode, "--copy-toolbar")) {
    cui_rect rect = editor.copy_control;
    Ui ui = check.window.ui();
    ui.input_mouse_move(rect.x + rect.w / 2, rect.y + rect.h / 2);
    check.frames(1);
    ui.input_mouse_button(CUI_MOUSE_LEFT, true);
    check.frames(1);
    ui.input_mouse_button(CUI_MOUSE_LEFT, false);
  } else md_clipboard_key(cui_app_native_window(check.window), cut ? 'x' : 'c');
  check.frames(2);
  bool owned = md_clipboard_own(clipboard_markdown);
  if (cut && (source ? document.source.length : document.content.length)) {
    fprintf(stderr, "FAIL: Cut did not remove the selected document\n");
    return 1;
  }
  if (!strcmp(mode, "--copy-failure")) return 1;
  return owned ? 0 : 1;
}

static int ClipboardCheck.matrix(ClipboardCheck &check, const char *binary) {
  static const char *modes[] = {
    "--copy-toolbar", "--copy-source", "--copy-selection",
    "--cut-source", "--cut-selection"
  };
  for (int mode = 0; mode < 5; mode++) for (int source = 0; source < 2; source++) {
    if (!md_clipboard_owned()) {
      fprintf(stderr, "FAIL: external clipboard change; stopping clipboard checks\n");
      return 1;
    }
    int copied = md_clipboard_copy_process(binary, modes[mode]);
    bool owned = md_clipboard_unchanged(clipboard_markdown);
    if (copied || !owned) return 1;
    if (!check.paste(modes[mode], source)) return 1;
  }
  return 0;
}

static bool ClipboardCheck.paste(ClipboardCheck &check, const char *mode, bool source) {
  check.state.file.text.set("");
  check.frames(2);
  MdEditor editor = check.state.editor;
  editor.set_source_view(source);
  check.frames(2);
  if (source) editor.source_select(0, 0);
  else editor.select(0, 0);
  check.frames(2);

  void *native = cui_app_native_window(check.window);
  md_clipboard_key(native, 'v');
  check.frames(1);
  MdDocument document = editor.document;
  bool exact = !strcmp(document.source.text, clipboard_markdown);
  bool preserved = md_clipboard_unchanged(clipboard_markdown);
  int first_length = document.source.length;
  md_clipboard_key(native, 'v');
  check.frames(1);
  bool repeated = document.source.length > first_length &&
    md_clipboard_unchanged(clipboard_markdown);
  int second_length = document.source.length;
  editor.set_source_view(!source);
  check.frames(2);
  md_clipboard_key(native, 'v');
  check.frames(1);
  bool after_toggle = document.source.length > second_length &&
    md_clipboard_unchanged(clipboard_markdown);
  bool escaped = strstr(document.source.text, "\\#") || strstr(document.source.text, "\\*");
  if (!exact || !preserved || !repeated || !after_toggle || escaped) {
    fprintf(stderr, "FAIL: %s -> %s: exact=%d clipboard=%d repeat=%d toggle=%d escaped=%d\n",
      mode, source ? "source" : "formatted", exact, preserved, repeated, after_toggle, escaped);
    return false;
  }
  printf("PASS: %s -> %s; exact Markdown, repeated Paste before/after view switch, clipboard unchanged\n",
    mode, source ? "source" : "formatted");
  return true;
}

static void ClipboardCheck.frames(ClipboardCheck &check, int count) {
  for (int frame = 0; frame < count; frame++) {
    if (!check.window.frame()) abort();
    check.input.draw(draw, route, check.state);
  }
}

static void draw(Ui ui, void *context) {
  MdApp state = context;
  state.draw(ui);
}

static bool route(Ui ui, void *context, const cui_input_event *event) {
  MdApp state = context;
  return state.event(ui, event);
}
