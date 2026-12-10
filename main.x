import "x2cui" with AppExit, AppExitSupport, AppMenu;
#include "app-identity.h"
#include "app.x"
#include "tests.x"
#include "model-tests.x"
#include "source-model-tests.x"
#include "source-view-tests.x"
#include "sample-text.h"
#include "examples-text.h"
int md_native_check(MdApp state);

int main(int argc, char **argv) {
  if (argc == 2 && !strcmp(argv[1], "--version")) {
    printf("%s %s\n", APP_NAME, APP_VERSION);
    return 0;
  }
  // The browser reports its theme because CUI cannot read that preference.
  bool dark = argc > 1 && !strcmp(argv[argc - 1], "--dark") &&
    !(argc == 3 && !strcmp(argv[1], "--file"));
  if (dark) argc--;
  // --welcome opens Welcome.md on every launch, not only after seeding.
  bool welcome = argc > 1 && !strcmp(argv[argc - 1], "--welcome") &&
    !(argc == 3 && !strcmp(argv[1], "--file"));
  if (welcome) argc--;
  const char *option = argc == 2 ? argv[1] : "";
  if (!strcmp(option, "--check"))
    return md_model_check() || md_source_model_check() ||
      md_component_check() || md_source_view_check() || md_style_config_check();

  bool explicit_file = argc == 3 && !strcmp(argv[1], "--file");
  bool shot = argc == 3 && !strcmp(argv[1], "--shot");
  const char *filename = explicit_file ? argv[2]
    : argc == 2 && argv[1][0] != '-' ? argv[1] : NULL;
  if ((argc > 1 && !filename && !shot && strcmp(option, "--window-check")) ||
      (filename && !*filename)) {
    fputs("Usage: mdedit [file.md | --file file.md | --welcome | --check | --window-check | --shot image.png]\n", stderr);
    return !strcmp(option, "--help") ? 0 : 2;
  }
  bool fixture = !strcmp(option, "--window-check") || shot;
  MdApp state = auto MdApp.new(fixture ? md_sample_text : NULL);
  if (!strcmp(option, "--window-check")) return md_native_check(state);
  if (shot)
    return screenshot(state, argv[2]);

  if (filename) state.file.open_initial(String.new(filename));
  // An empty library starts with the example notes. Without a file, the
  // native app keeps its notes in ~/Documents/MDEdit.
  String folder = md_browser() || filename ? NULL : md_notes_folder(getenv("HOME"));
  if (folder) state.file.directory.set(folder);
  if (md_browser() || folder)
    state.seed_examples(md_examples, MD_EXAMPLE_COUNT, md_example_folders,
      MD_EXAMPLE_FOLDER_COUNT, !filename);
  state.open_welcome = welcome && !filename;
  state.load_styles(APP_ID);
  cui_vec2 minimum = md_window_minimum();
  App app = auto App.open(title: APP_NAME, app_id: APP_ID, width: 1040, height: 820,
    min_width: (int)minimum.x, min_height: (int)minimum.y,
    theme: dark ? CUI_THEME_DARK : CUI_THEME_LIGHT, follow_system_theme: !dark);
  app.set_title_visible(false);
  state.window = app;
  auto AppMenu menu = AppMenu.open(app, String.new(APP_NAME), String.new(APP_VERSION), true);
  // Control-A is the editor's start-of-line binding. Its standard Edit
  // commands use Super; built-in fields retain their platform bindings.
  menu.custom_modifier(CUI_MOD_SUPER);
  state.menu = menu;
  // x2cui handles deferred close and quit on macOS and in browsers. Other
  // native hosts close the window directly, without an unsaved-changes prompt.
  AppExitSupport exit_support = app.exit_support();
  auto AppExit exit = exit_support.window_close || exit_support.unsaved_notification
    ? AppExit.new(app) : NULL;
  state.exit = exit;
  MdInput input = auto MdInput.new(app.ui());
  input.needs_reconcile = md_reconcile;
  input.after_frame = md_sync_owner;
  while (menu.frame()) input.draw(draw, route, state);
  state.menu = NULL;
  state.exit = NULL;
  state.window = NULL;
  return 0;
}

static bool route(Ui ui, void *user, const cui_input_event *event) {
  MdApp state = user;
  return state.event(ui, event);
}

static void draw(Ui ui, void *user) {
  MdApp state = user;
  state.draw(ui);
}

static int screenshot(MdApp state, const char *path) {
  Offscreen screen = auto Offscreen.open(1040, 820);
  for (int i = 0; i < 8; i++) {
    screen.begin();
    state.draw(screen.ui());
    screen.end();
  }
  screen.write_png(path);
  return 0;
}
