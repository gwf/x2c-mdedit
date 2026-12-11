import "x2cui" with AppMenu;
#include "app.x"
#include "cocoa-input-test.h"
import "md_edit" with MdDocument;

// Native-window testing requires the public C app/window and screenshot APIs;
// the installed package has no corresponding App methods.
int md_native_check(MdApp state) {
  App app = auto App.open(title: "mdedit native verification",
    width: 1040, height: 820, hidden: true, continuous: true);
  auto AppMenu menu = AppMenu.open(app, "MDEdit", "test", true);
  menu.custom_modifier(CUI_MOD_SUPER);
  state.menu = menu;
  state.window = app;
  state.refresh_exit();
  defer { state.menu = NULL; state.detach_exit(); state.window = NULL; }
  Ui ui = app.ui();
  ui.set_reduced_motion(true);
  MdInput input = auto MdInput.new(ui);
  input.needs_reconcile = md_reconcile;
  input.after_frame = md_sync_owner;
  hidden_frames(input, state, 6);
  if (!state.exit) return 1;
  void *window = cui_app_native_window(app);
  md_native_set_window_delegate(window, false);
  hidden_frames(input, state, 1);
  if (state.exit) return 1;
  md_native_set_window_delegate(window, true);
  hidden_frames(input, state, 1);
  if (!state.exit) return 1;

  MdEditor editor = state.editor;
  MdDocument document = editor.document;
  document.load("");
  editor.select(0, 0);
  hidden_frames(input, state, 2);
  md_native_commit(window, "A");
  md_native_left(window, true);
  md_native_left(window, false);
  md_native_commit(window, "B");
  hidden_frames(input, state, 1);
  if (strcmp(document.content.text, "BA")) {
    fprintf(stderr, "native ordered typing failed: %s\n",
      document.content.text);
    return 1;
  }

  document.load("");
  String rows = "abcdefghij\n\nxy\nabcdefghij";
  document.replace(0, 0, rows, rows.len(), false);
  editor.select(4, 4);
  hidden_frames(input, state, 2);
  const int cocoa_down_arrow = 125;
  for (int i = 0; i < 3; i++) {
    md_native_key(window, true, cocoa_down_arrow, "\xef\x9c\x81");
    md_native_key(window, false, cocoa_down_arrow, "\xef\x9c\x81");
  }
  hidden_frames(input, state, 1);
  if (document.cursor != 19) {
    fprintf(stderr, "native column goal failed: %d\n", document.cursor);
    return 1;
  }

  Buffer text = auto Buffer.new();
  for (int i = 0; i < 80; i++)
    text.write("A paragraph for native scroll verification.\n\n");
  String contents = text;
  document.load(contents);
  editor.select(0, 0);
  hidden_frames(input, state, 5);
  float before = editor.rect.y;
  ui.input_mouse_move(editor.viewport.x + 100, editor.viewport.y + 100);
  ui.input_scroll(0, -6);
  hidden_frames(input, state, 4);
  if (editor.rect.y >= before - 20) {
    fprintf(
      stderr, "native scroll failed: %.1f -> %.1f\n", before, editor.rect.y);
    return 1;
  }

  const cui_draw_data *data = ui.get_draw_data();
  int width = data.width_px, height = data.height_px;
  Bytes pixels = auto Bytes.new(1).append(NULL, (size_t)width * height * 4);
  if (!cui_app_screenshot(app, pixels, width, height) ||
      !cui_write_png(
        "builds/native-public-editor.png", pixels, width, height, width * 4))
    return 1;
  // Keep the save fixture under builds/.
  unlink("builds/save-check.md");
  MdFile file = state.file;
  file.choose(<open>);
  hidden_frames(input, state, 8);
  if (file.busy() || file.dialog != <open>) return 1;
  if (!cui_app_screenshot(app, pixels, width, height) ||
      !cui_write_png("builds/native-cui-picker.png", pixels, width, height, width * 4)) return 1;
  ui.input_key(CUI_KEY_ESCAPE, true, 0);
  ui.input_key(CUI_KEY_ESCAPE, false, 0);
  hidden_frames(input, state, 2);
  if (file.dialog || !editor.focus) return 1;
  file.command(<save-as>);
  file.tick();
  file.directory.set(Path.absolute("builds"));
  file.browse();
  file.tick();
  file.path.set("save-check.md");
  file.select();
  file.tick();
  Path saved_path = "builds/save-check.md";
  String expected = String.new(document.source.text);
  if (file.dialog || saved_path.read_text() != expected) return 1;
  hidden_frames(input, state, 1);
  if (strcmp(md_native_window_title(cui_app_native_window(app)), "save-check.md - MDEdit")) return 1;
  file.command(<save-as>);
  file.tick();
  file.directory.set(Path.absolute("builds/missing-save-directory"));
  file.browse();
  file.tick();
  if (file.dialog != <error> || !file.status || !*file.status) return 1;
  file.cancel();
  file.text.set("unsaved native text");
  hidden_frames(input, state, 2);
  md_native_request_close(cui_app_native_window(app));
  hidden_frames(input, state, 2);
  if (file.dialog != <unsaved>) return 1;
  file.cancel();
  hidden_frames(input, state, 2);
  if (state.exit.decision.kind || !file.dirty()) return 1;

  saved_path.write_text("external writer");
  md_native_request_close(cui_app_native_window(app));
  hidden_frames(input, state, 2);
  file.save();
  hidden_frames(input, state, 2);
  if (state.exit.decision.kind || file.dialog != <conflict> || !file.dirty() ||
      saved_path.read_text() != "external writer") return 1;
  file.cancel();
  file.command(<new>);
  file.discard();
  hidden_frames(input, state, 2);
  file.directory.set(Path.absolute("builds"));
  file.text.set("save before native quit");
  hidden_frames(input, state, 2);
  md_native_request_quit();
  hidden_frames(input, state, 2);
  if (file.dialog != <unsaved>) return 1;
  file.save();
  file.tick();
  file.directory.set(Path.absolute("builds"));
  file.browse(); file.tick();
  unlink("builds/close-check.md");
  file.path.set("close-check.md");
  file.select(); file.tick();
  hidden_frames(input, state, 1);
  if (state.frame() || Path.read_text("builds/close-check.md") != "save before native quit") return 1;
  puts("Native verification passed: Cocoa text/key ordering, "
       "column-five navigation, scrolling, renderer screenshot, "
       "CUI file picker and Cancel focus, safe saves, exit hook recovery, native close cancellation/conflict, save before native quit.");
  return 0;
}

// Adapt the host methods to the dispatcher's callback interface.
static bool route(Ui ui, void *user, const cui_input_event *event) {
  MdApp state = user;
  return state.event(ui, event);
}

static void draw(Ui ui, void *user) {
  MdApp state = user;
  state.draw(ui);
}

static void hidden_frames(MdInput input, MdApp state, int count) {
  for (int i = 0; i < count; i++) {
    if (!state.frame()) abort();
    input.draw(draw, route, state);
  }
}
