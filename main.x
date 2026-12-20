import "x2cui" with App;
#include "app-identity.h"
#include "app.x"
#include "tests.x"
#include "model-tests.x"
#include "source-model-tests.x"
#include "source-view-tests.x"
#include "sample-text.h"
#include "examples-text.h"
void md_mark_test(bool fixture);
int md_native_check(MdApp state);
void md_run_window(MdApp state, App app);
int md_relaunch(void);

int main(int argc, char **argv) {
  int result = run(argc, argv);
  return result ? result : md_relaunch();
}

static int run(int argc, char **argv) {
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
  const char *session = NULL;
  bool resume = !md_browser() && argc == 2 && !strncmp(argv[1], "--resume=", 9);
  if (resume) {
    session = argv[1] + 9;
    argc--;
  }
  if (md_browser() && argc >= 3 && !strcmp(argv[argc - 2], "--session")) {
    session = argv[argc - 1];
    argc -= 2;
  }
  const char *option = argc == 2 ? argv[1] : "";
  bool shot = argc == 3 && !strcmp(argv[1], "--shot");
  bool fixture = !strcmp(option, "--window-check") || shot;
  md_mark_test(fixture || !strcmp(option, "--check"));
  if (!strcmp(option, "--check"))
    return md_model_check() || md_source_model_check() ||
      md_component_check() || md_source_view_check() || md_style_config_check();

  bool explicit_file = argc == 3 && !strcmp(argv[1], "--file");
  const char *filename = explicit_file ? argv[2]
    : argc == 2 && argv[1][0] != '-' ? argv[1] : NULL;
  if ((argc > 1 && !filename && !shot && strcmp(option, "--window-check")) ||
      (filename && !*filename)) {
    fputs("Usage: mdedit [file.md | --file file.md | --welcome | --check | --window-check | --shot image.png]\n", stderr);
    return !strcmp(option, "--help") ? 0 : 2;
  }
  MdApp state = auto MdApp.new(fixture ? md_sample_text : NULL);
  if (!strcmp(option, "--window-check")) return md_native_check(state);
  if (shot)
    return screenshot(state, argv[2]);

  // An empty library starts with the example notes. Without a file, the
  // native app keeps its notes in ~/Documents/MDEdit.
  String folder = md_browser() || filename ? NULL : md_notes_folder(getenv("HOME"));
  if (folder) state.file.directory.set(folder);
  if (md_browser() || folder)
    state.seed_examples(md_examples, MD_EXAMPLE_COUNT, md_example_folders,
      MD_EXAMPLE_FOLDER_COUNT, !filename && !resume);
  state.open_welcome = welcome && !filename;
  state.start_sessions(filename, session);
  state.resume_focus = resume;
  state.load_styles(String.new(APP_ID));
  cui_vec2 minimum = md_window_minimum();
  App app = auto App.open(title: APP_NAME, app_id: APP_ID, width: 1040, height: 820,
    min_width: (int)minimum.x, min_height: (int)minimum.y,
    theme: dark ? CUI_THEME_DARK : CUI_THEME_LIGHT, follow_system_theme: !dark);
  app.set_title_visible(false);
  md_run_window(state, app);
  return 0;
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
