#include "app.x"
import "md_edit" with MdCommand;

static int checks, failures;

static void expect(bool condition, const char *name) {
  checks++;
  if (condition) return;
  failures++;
  fprintf(stderr, "Footer FAIL: %s\n", name);
}

static void message_timing(void) {
  MdApp state = auto MdApp.new("clean");
  MdFile file = state.file;
  expect(!state.footer_status(10), "clean untitled document is quiet");
  file.name = strdup("fixture.md");
  expect(!state.footer_status(10), "clean named document is quiet");
  file.message(<notice>, "Saved.");
  expect(state.footer_status(10) == "Saved." && state.notice_until == 13,
    "save notice lasts three seconds");
  expect(state.footer_status(12.99) == "Saved.", "notice remains before deadline");
  expect(!state.footer_status(13) && !file.status_kind && !state.notice_until,
    "notice expires and clears its wakeup deadline");
  file.message(<notice>, "Saved.");
  state.footer_status(20);
  file.message(<notice>, "Saved.");
  expect(state.footer_status(22) == "Saved." && state.notice_until == 25,
    "another identical save restarts the notice");
  file.text.set("changed");
  expect(state.footer_status(22.5) == "Modified", "dirty state replaces save acknowledgment");
  state.footer_status(26);
  file.text.set("clean");
  expect(!state.footer_status(26), "returning clean does not resurrect an expired notice");
  file.message(<error>, "Could not open fixture.md.");
  file.dialog = <error>;
  expect(state.footer_status(100) == "Could not open fixture.md.",
    "file error persists with its dialog");
  file.cancel();
  expect(!state.footer_status(100), "Keep editing dismisses the file error");
  file.message(<warning>, "Saved, but storage sync was not confirmed.");
  file.text.set("changed");
  expect(state.footer_status(200) == "Saved, but storage sync was not confirmed.",
    "durability warning stays visible while dirty");
  state.style_warning = true;
  expect(state.footer_status(200) == "Saved, but storage sync was not confirmed.",
    "document durability warning takes priority over style warning");
  state.style_warning = false;
  file.command(<new>);
  expect(file.dialog == <unsaved>, "new document first asks about dirty changes");
  file.cancel();
  expect(state.footer_status(200) == "Saved, but storage sync was not confirmed.",
    "cancelling New retains the active document warning");
  file.command(<new>);
  file.discard();
  expect(!state.footer_status(200), "New removes the previous document warning");
  state.style_warning = true;
  expect(state.footer_status(200).startswith("Styles could not be loaded."),
    "style warning has its own persistent owner");
  file.command(<new>);
  expect(state.footer_status(500).startswith("Styles could not be loaded."),
    "new documents do not clear a style catalog warning");
  state.style_warning = false;
  expect(!state.footer_status(500), "successful style replacement can clear its warning");

  file.backend = <directory>;
  file.directory.set(Path.absolute("."));
  file.browse();
  expect(state.footer_status(500) == "Working...", "pending I/O reports working");
  file.cancel();
  expect(!state.footer_status(500), "cancelled read work restores quiet status");
}

static void draw(MdApp state, Offscreen screen, float elapsed) {
  screen.ui().begin_frame(elapsed);
  state.draw(screen.ui());
  screen.end();
}

static cui_rect footer_rect(Ui ui, const char *name) {
  cui_rect rect = {0};
  ui.id ("notes") rect = ui.get_rect(ui.make_id(name));
  return rect;
}

static void rendering_and_hover(void) {
  MdApp state = auto MdApp.new("A **bold** document.");
  state.file.name = strdup("fixture.md");
  Offscreen screen = auto Offscreen.open(1040, 600);
  Ui ui = screen.ui();
  ui.set_reduced_motion(true);
  for (int i = 0; i < 6; i++) draw(state, screen, 1.0f / 60);
  expect(state.options.saved && state.options.host_status && !state.options.status_text,
    "app overrides automatic Saved with a quiet clean footer");
  cui_rect left = footer_rect(ui, "footer-left");
  cui_rect middle = footer_rect(ui, "footer-status");
  cui_rect right = footer_rect(ui, "footer-totals");
  expect(left.w > 0 && middle.w > 0 && right.w > 0, "all footer regions have layout");

  state.file.message(<notice>, "Saved.");
  draw(state, screen, 0.1f);
  cui_rect bold = state.editor.controls[0];
  ui.input_mouse_move(bold.x + bold.w / 2, bold.y + bold.h / 2);
  draw(state, screen, 0.1f);
  draw(state, screen, 0.1f);
  expect(ui.hover_hint() == "Bold" && state.options.status_text == "Saved.",
    "hover help overrides rendering without replacing the saved notice");
  expect(footer_rect(ui, "footer-left").x == left.x &&
    footer_rect(ui, "footer-status").x == middle.x &&
    footer_rect(ui, "footer-totals").x == right.x,
    "hover help does not move footer regions");
  ui.input_mouse_move(500, 300);
  draw(state, screen, 0.1f);
  draw(state, screen, 0.1f);
  expect(!ui.hover_hint() && state.options.status_text == "Saved.",
    "leaving a toolbar control restores the unexpired notice");
  draw(state, screen, 3.1f);
  expect(!state.options.status_text && !state.notice_until,
    "rendered notice expires without user input");
  state.file.message(<notice>, "Saved.");
  draw(state, screen, 0.1f);
  ui.input_mouse_move(bold.x + bold.w / 2, bold.y + bold.h / 2);
  draw(state, screen, 0.1f);
  draw(state, screen, 3.1f);
  expect(ui.hover_hint() == "Bold" && !state.options.status_text && !state.notice_until,
    "a held hover does not extend the save notice");
  ui.input_mouse_move(500, 300);
  draw(state, screen, 0.1f);
  draw(state, screen, 0.1f);
  expect(!ui.hover_hint() && !state.options.status_text,
    "leaving a held hover restores the expired quiet baseline");
  state.options.disabled = true;
  for (int i = 0; i < 3; i++) draw(state, screen, 0.1f);
  expect(ui.next_wakeup() < 0, "expired notice leaves no permanent wakeup");

  MdEditorOptions options = state.options;
  options.host_status = false;
  ui.begin_frame(0.1f);
  state.editor.draw(ui, "notes", state.file.text.buffer, state.file.text.capacity, options);
  screen.end();
  int automatic = ui.get_draw_data().vertex_count;
  options.host_status = true;
  ui.begin_frame(0.1f);
  state.editor.draw(ui, "notes", state.file.text.buffer, state.file.text.capacity, options);
  screen.end();
  expect(ui.get_draw_data().vertex_count < automatic,
    "host_status suppresses Saved without changing the default embed behavior");
}

static void edit_redraw_is_one_shot(void) {
  MdApp state = auto MdApp.new("clean");
  state.file.name = strdup("fixture.md");
  Offscreen screen = auto Offscreen.open(1040, 600);
  Ui ui = screen.ui();
  ui.set_reduced_motion(true);
  for (int i = 0; i < 6; i++) draw(state, screen, 0.1f);
  state.editor.select(5, 5);
  state.editor.command(ui, (MdCommand){.kind = <insert>, .text = "X"});
  draw(state, screen, 0.1f);
  expect(state.file.dirty() && state.result.changed && ui.needs_redraw(),
    "buffer synchronization requests the dirty-status redraw");
  draw(state, screen, 0.1f);
  expect(state.options.status_text == "Modified" && !state.result.changed,
    "the following draw shows Modified without repeating the edit");
  state.options.disabled = true;
  draw(state, screen, 1.0f);
  draw(state, screen, 0.1f);
  expect(ui.next_wakeup() < 0, "dirty-status refresh does not create a permanent wakeup");
}

int main(void) {
  message_timing();
  rendering_and_hover();
  edit_redraw_is_one_shot();
  printf("Footer status: %d checks, %d failures\n", checks, failures);
  return failures ? 1 : 0;
}
