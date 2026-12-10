/* Bounded stress checks use generated documents, never a user's file. */
import "x2cui" with App, Offscreen, Ui, TextField;
import "md_edit" with MdDocument, MdEditor, MdEditorOptions, MdCommand,
  MD_CAP, MD_SOURCE_CAP;
#include "app.x"
#include <time.h>
#include <unistd.h>

static int checks, failures;
static App window;
static Offscreen offscreen;

static void expect(bool condition, const char *name) {
  checks++;
  if (condition) return;
  failures++;
  fprintf(stderr, "STRESS FAIL: %s\n", name);
}

static String corpus(const char *kind, int minimum) {
  Buffer out = auto Buffer.new();
  if (!strcmp(kind, "links")) {
    for (int i = 0; i < minimum; i++) out.write(%"[x](https://example.test/$i) ");
  } else {
    String part = !strcmp(kind, "long") ? "abcdefghijklmno"
      : !strcmp(kind, "lines") ? "a\n\n"
      : !strcmp(kind, "unicode") ? "caf\xc3\xa9 \xe4\xb8\xad \xf0\x9f\x99\x82 **bold** and _italic_.\n\n"
      : !strcmp(kind, "markup") ? "[](#x) **x** _y_ `z` ~~a~~\n\n"
      : "# Heading\n\nA **bold** and _italic_ paragraph with [link](https://example.test).\n\n- first\n  - nested\n- second\n\n";
    while (out.len() < minimum) out.write(part);
  }
  return String.new_len(out.content.bytes, out.len());
}

static Ui begin_frame(void) {
  if (window) { window.frame(); return window.ui(); }
  offscreen.begin();
  return offscreen.ui();
}

static void draw(MdEditor editor, TextField text) {
  Ui ui = begin_frame();
  editor.draw(ui, "stress-editor", text.buffer, text.capacity,
    (MdEditorOptions){.height = -1, .toolbar = true, .status_bar = true});
  if (!window) offscreen.end();
}

static const char *get_clipboard(void *user) => user;

static void rejected_paste(MdEditor editor, TextField text) {
  MdDocument d = editor.document;
  String before = String.new(d.source.text);
  int history = d.history.count, at = d.history.at;
  bool source = editor.source_view;
  if (source) editor.source_select(d.source.length, d.source.length);
  else editor.select(d.content.length, d.content.length);
  String excess = "x".repeat(MD_SOURCE_CAP);
  Ui ui = window ? window.ui() : offscreen.ui();
  cui_platform_iface platform = {.user = (void *)(const char *)excess,
    .get_clipboard = get_clipboard};
  ui.set_platform(platform);
  editor.command(ui, (MdCommand){.kind = <paste>});
  expect(d.refused && !strcmp(d.source.text, before), "oversized paste keeps source");
  expect(d.history.count == history && d.history.at == at,
    "oversized paste keeps history");
  expect(!strcmp(ui.get_clipboard_text(), excess), "refused paste keeps clipboard");
  cui_platform_iface empty = {0};
  ui.set_platform(empty);
}

static void editor_views(MdFile file) {
  MdEditor editor = auto MdEditor.new();
  for (int view = 0; view < 2; view++) {
    editor.set_source_view(view != 0);
    for (int i = 0; i < 3; i++) draw(editor, file.text);
    expect(editor.layout.line_count > 0, "accepted file lays out in both views");
    editor.scroll_to(window ? window.ui() : offscreen.ui(), editor.layout.height);
    for (int i = 0; i < 2; i++) draw(editor, file.text);
    expect(!strcmp(editor.document.source.text, file.text.buffer),
      "scrolling retains exact source");
    rejected_paste(editor, file.text);
  }
  // App.frame paints the preceding frame's borrowed canvas before disposal.
  if (window) window.frame();
}

static void check_case(String source, bool accepted, const char *name, const char *original_path) {
  printf("CASE,%s,%d,%d\n", name, source.len(), accepted);
  fflush(stdout);
  MdDocument document = auto MdDocument.new();
  document.load("sentinel");
  document.select(1, 3);
  int history = document.history.count, at = document.history.at;
  unsigned revision = document.revision;
  bool loaded = document.load(source);
  expect(loaded == accepted, "model accepts only documents inside existing limits");
  if (!loaded) {
    expect(!strcmp(document.source.text, "sentinel") && document.anchor == 1 &&
      document.cursor == 3, "rejected load retains text and selection");
    expect(document.history.count == history && document.history.at == at &&
      document.revision == revision, "rejected load retains history and revision");
  } else {
    int end = document.source.length;
    bool edited = document.source_replace(end, end, "x", 1, false);
    if (edited) {
      document.undo(false);
      expect(!strcmp(document.source.text, source), "large edit undo restores exact source");
      document.undo(true);
      expect(document.source.length == end + 1, "large edit redo restores insertion");
      document.undo(false);
    } else expect(!strcmp(document.source.text, source), "capacity refusal keeps source");
  }

  const char *path = original_path ? original_path : "builds/stress-probe/input.md";
  FILE *output = original_path ? NULL : fopen(path, "wb");
  if (!original_path) {
    expect(output != NULL, "stress fixture file opens");
    if (!output) return;
    size_t written = fwrite(source, 1, source.len(), output);
    fclose(output);
    expect(written == source.len(), "stress fixture file writes completely");
  }
  MdFile file = auto MdFile.new(MD_SOURCE_CAP, "sentinel");
  file.open_initial(Path.absolute(path));
  for (int i = 0; file.busy() && i < 10000; i++) {
    file.tick();
    if (file.busy()) {
      struct timespec pause = {0, 1000000};
      nanosleep(&pause, NULL);
    }
  }
  expect(!file.busy(), "async FileStore open completes");
  if (accepted) {
    expect(!file.dialog && file.name && file.version && !file.dirty() &&
      !strcmp(file.text.buffer, source), "async open adopts exact accepted file");
    if (!file.dialog) editor_views(file);
  } else expect(file.dialog == <error> && !file.name &&
    !strcmp(file.text.buffer, "sentinel"), "async open refusal keeps current document");
  if (!original_path) unlink(path);
}

static void app_frame(MdApp state) {
  Ui ui = begin_frame();
  state.draw(ui);
  if (window) ui.end_frame(); else offscreen.end();
}

static void app_open_cases(int argc, char **argv) {
  MdApp state = auto MdApp.new("sentinel");
  for (int i = 0; i < 3; i++) app_frame(state);
  Ui ui = begin_frame();
  state.draw(ui);
  MdEditor submitted = state.editor;
  state.command(<new>);
  expect(state.editor == submitted, "New retains editor until submitted canvas finishes");
  if (window) ui.end_frame(); else offscreen.end();
  app_frame(state);
  expect(state.editor != submitted && !state.editor.document.source.length,
    "next draw resets document and editor history");

  for (int argument = 2; argument < argc; argument++) {
    FILE *input = fopen(argv[argument], "rb");
    if (!input) { expect(false, "app fixture file opens"); continue; }
    fseek(input, 0, SEEK_END);
    long length = ftell(input);
    rewind(input);
    char *bytes = xmalloc(length + 1);
    size_t count = fread(bytes, 1, length, input);
    fclose(input);
    bytes[count] = 0;
    String source = String.new_len(bytes, count);
    xfree(bytes);
    MdDocument oracle = auto MdDocument.new();
    bool accepted = source.len() < MD_SOURCE_CAP && oracle.load(source);
    String before = String.new(state.editor.document.source.text);
    state.file.open_initial(String.new(argv[argument]));
    for (int i = 0; state.file.busy() && i < 1000; i++) app_frame(state);
    app_frame(state);
    printf("APP-OPEN,%s,%ld,%d\n", argv[argument], length, accepted);
    fflush(stdout);
    expect(!state.file.busy(), "live app async Open completes");
    expect(accepted ? !state.file.dialog && !strcmp(state.editor.document.source.text, source)
                    : state.file.dialog == <error> && !strcmp(state.editor.document.source.text, before),
      "live app adopts accepted file or retains previous document on refusal");
    state.file.cancel();
    state.editor.set_source_view(argument % 2);
    app_frame(state);
    app_frame(state);
  }
}

int main(int argc, char **argv) {
  Pool.open();
  defer Pool.close();
  bool native = argc > 1 && !strcmp(argv[1], "--native");
  if (native) window = App.open(title: "MDEditor stress fixture", width: 820,
    height: 620, hidden: true, continuous: true);
  else offscreen = Offscreen.open(820, 620);
  defer { if (window) window.close(); else offscreen.close(); }

  for (int argument = 2; argument < argc; argument++) {
    FILE *input = fopen(argv[argument], "rb");
    expect(input != NULL, "repository Markdown fixture opens");
    if (!input) continue;
    fseek(input, 0, SEEK_END);
    long length = ftell(input);
    rewind(input);
    char *bytes = xmalloc(length + 1);
    size_t count = fread(bytes, 1, length, input);
    fclose(input);
    bytes[count] = 0;
    expect(count == length, "repository Markdown fixture reads completely");
    String source = String.new_len(bytes, count);
    xfree(bytes);
    MdDocument oracle = auto MdDocument.new();
    bool accepted = source.len() < MD_SOURCE_CAP && oracle.load(source);
    check_case(source, accepted, argv[argument], argv[argument]);
  }
  app_open_cases(argc, argv);
  static const char *kinds[] = {"long", "lines", "unicode", "markup", "realistic"};
  static const int sizes[] = {8192, 32768, 65535, 131072, 262144};
  for (int kind = 0; kind < 5; kind++)
    for (int size = 0; size < 5; size++) {
      String text = corpus(kinds[kind], sizes[size]);
      bool accepted = size < 3 || (kind == 3 && size == 3);
      check_case(text, accepted, kinds[kind], NULL);
    }
  check_case("x".repeat(MD_CAP - 1), true, "visible-limit-minus-one", NULL);
  check_case("x".repeat(MD_CAP), false, "visible-limit", NULL);
  check_case("\n".repeat(MD_SOURCE_CAP - 1), true, "source-limit-minus-one", NULL);
  check_case("\n".repeat(MD_SOURCE_CAP), false, "source-limit", NULL);
  check_case(corpus("links", 4095), true, "link-limit-minus-one", NULL);
  check_case(corpus("links", 4096), false, "link-limit", NULL);
  printf("Stress: %d checks, %d failures (%s rendering)\n", checks, failures,
    native ? "native GL" : "offscreen");
  return failures ? 1 : 0;
}
