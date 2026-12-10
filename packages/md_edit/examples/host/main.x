import "x2cui" with App, Offscreen, Ui;
import "md_edit" with MdEditor, MdEditorOptions, MdInput, MD_BOLD;

typedef struct Host {
  MdEditor editor;
  char markdown[4096];
} Host;

static void draw(Ui ui, void *context) {
  Host *host = context;
  host.editor.draw(ui, "notes", host.markdown, sizeof host.markdown,
    (MdEditorOptions){.label = "Notes", .height = -1, .toolbar = true, .status_bar = true});
}

static bool route(Ui ui, void *context, const cui_input_event *event) {
  return ((Host *)context)->editor.event(ui, event);
}

static void sync_focus(Ui ui, void *context) {
  ((Host *)context)->editor.sync_focus(ui);
}

static bool reconcile(void *context) {
  return ((Host *)context)->editor.take_reconcile_request();
}

static MdInput attach(Ui ui) {
  MdInput input = MdInput.new(ui);
  input.after_frame = sync_focus;
  input.needs_reconcile = reconcile;
  return input;
}

static void frame(Ui ui, MdInput input, Host *host) {
  ui.begin_frame(1.0f / 60);
  input.draw(draw, route, host);
}

static int check(Host *host) {
  Offscreen screen = auto Offscreen.open(640, 480);
  Ui ui = screen.ui();
  MdInput input = auto attach(ui);
  frame(ui, input, host);
  host.editor.request_focus();
  frame(ui, input, host);

  ui.input_text("A");
  ui.input_key(CUI_KEY_LEFT, true, 0);
  ui.input_key(CUI_KEY_LEFT, false, 0);
  ui.input_text("B");
  frame(ui, input, host);
  host.editor.select(0, 2);
  host.editor.format(MD_BOLD);
  frame(ui, input, host);
  if (strcmp(host.markdown, "**BA**\n")) {
    fprintf(stderr, "Expected bold BA, got: %s\n", host.markdown);
    return 1;
  }
  puts("External Markdown host passed: ordered input and bold Markdown output.");
  return 0;
}

int main(int argc, char **argv) {
  MdEditor editor = auto MdEditor.new();
  Host host = { .editor = editor };
  if (argc == 2 && !strcmp(argv[1], "--check")) return check(&host);

  strcpy(host.markdown, "# Notes\n\nEdit this **Markdown**.");
  App app = auto App.open(title: "Markdown host", width: 760, height: 560,
                          min_width: 360, min_height: 320);
  MdInput input = auto attach(app.ui());
  while (app.frame()) input.draw(draw, route, &host);
  return 0;
}
