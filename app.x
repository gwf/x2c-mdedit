import "x2cui" with App, Ui, Offscreen, TextField, AppExit, AppExitRequest, AppMenu;
import "file_store" with FileStore, FileStoreOptions, FileOp, FileResult, FileVersion;
import "md_edit" with MdEditor, MdEditorOptions, MdEditorResult, MdInput, MdFileMenu,
  MD_SOURCE_CAP, MD_FULL_BLEED, MdAppearance, MdAppearancePreset, MdPresetCatalog,
  MdPresetRequest, MD_PRESET_NAME_SIZE, MD_PRESET_NONE, MD_PRESET_SELECT,
  MD_PRESET_SAVE, MD_PRESET_RENAME, MD_PRESET_DELETE;
#include "path.x"
#include "document.x"
#include "notes-pane.x"
#include "platform.h"
#include "native-diagnostics.h"
#include "style-config.x"
#include "style-storage.h"

// One example note: a path relative to the library and its Markdown text.
typedef struct MdExample { const char *name, *text; } MdExample;
// One file to write while seeding: a folder location, a file name, and bytes.
typedef struct MdSeedJob { char *location, *name, *text; } MdSeedJob;

class MdApp struct {
  MdEditor editor;
  MdNotes notes;
  bool fonts_ready;
  MdEditorResult result;
  MdEditorOptions options;
  MdStyleConfig styles;
  MdPresetCatalog catalog;
  FileStore style_store;
  FileVersion style_version;
  FileOp style_operation;
  MdStyleConfig saving_style;
  bool style_warning;
  unsigned notice_revision;
  double notice_until;
  MdFile file;
  App window;
  AppMenu menu;
  AppExit exit;
  uint64_t exit_id;
  char *published_title;
  // Seeding an empty library with example notes.
  FileStore example_store;
  FileOp example_operation;
  const MdExample *examples;
  const char *const *example_folders;
  int example_count, example_folder_count;
  MdSeedJob *seed_jobs;
  int seed_count, seed_next;
  bool example_open_first, seed_checked;
  // Opens the first example even when the library already has notes.
  bool open_welcome;
} *;

protocol Cleanup(MdApp);
void MdApp.cleanup(MdApp value) { value.close(); }
void MdApp.free(MdApp value) { value.close(); }

MdApp MdApp.new(String markdown) {
  auto MdApp state = xcalloc(1, sizeof *state);
  state.editor = MdEditor.new();
  state.notes = MdNotes.new();
  state.file = MdFile.new(MD_SOURCE_CAP + 1, markdown);
  state.options = (MdEditorOptions){
    .height = -1, .presentation = MD_FULL_BLEED,
    .toolbar = true, .status_bar = true, .ui_theme_control = true,
    .placeholder = "Write Markdown…"
  };
  MdApp result = state;
  state = NULL;
  return result;
}

void MdApp.close(MdApp state) {
  if (!state) return;
  state.editor.close();
  state.notes.close();
  state.example_operation.close();
  state.example_store.close();
  state.free_seed_jobs();
  if (state.styles.items) state.styles.items.free();
  state.style_operation.close();
  state.style_version.close();
  state.style_store.close();
  if (state.saving_style.items) state.saving_style.items.free();
  state.file.close();
  free(state.published_title);
  xfree(state);
}

static void MdApp.publish_styles(MdApp state) {
  state.catalog = (MdPresetCatalog){.items = state.styles.items.bytes,
    .count = state.styles.items.length, .selected_id = state.styles.selected_id,
    .default_appearance = &state.styles.default_appearance};
  state.options.presets = &state.catalog;
}

void MdApp.load_styles(MdApp state, String app_id) {
  state.styles = md_style_config_new();
  state.publish_styles();
  state.style_operation = FileStore.preferences(app_id);
  state.poll_styles();
}

static bool MdApp.restore_styles(MdApp state, String text) {
  MdStyleConfig catalog = md_style_config_new();
  if (!md_style_config_load(text, catalog)) {
    catalog.items.free();
    return false;
  }
  state.styles.items.free();
  state.styles = catalog;
  state.publish_styles();
  return true;
}

// Copy the previous installation's catalog only when the new store is empty.
// A competing window can finish the migration before our conditional create.
static void MdApp.migrate_styles(MdApp state) {
  char *legacy = NULL;
  int status = md_legacy_styles(&legacy);
  defer free(legacy);
  if (!status) return;
  state.style_warning = status < 0 || !state.restore_styles(String.new(legacy));
  if (!state.style_warning)
    state.style_operation = state.style_store.create("styles.json", legacy, strlen(legacy));
}

static void MdApp.read_styles(MdApp state, const FileResult *result) {
  if (result.status == <not-found>) { state.migrate_styles(); return; }
  if (result.status != <ok>) { state.style_warning = true; return; }
  state.style_version = result.version.copy();
  state.style_warning = memchr(result.bytes, 0, result.length) ||
    !state.restore_styles(String.new_len((const char *)result.bytes, result.length));
}

static void MdApp.styles_written(MdApp state, const FileResult *result) {
  bool requested = state.saving_style.items != NULL;
  if (result.status == <ok>) {
    state.style_version.close();
    state.style_version = result.version.copy();
    state.style_warning = false;
    if (requested) {
      state.styles.items.free();
      state.styles = state.saving_style;
      state.saving_style.items = NULL;
      state.publish_styles();
      state.editor.finish_preset_request(NULL);
    }
  } else if (requested) {
    state.saving_style.items.free();
    state.saving_style.items = NULL;
    state.editor.finish_preset_request(result.status == <conflict>
      ? "Styles changed in another window. Reload to get the latest catalog."
      : "Could not save styles. Try again.");
  } else if (result.status == <conflict>) {
    state.style_operation = state.style_store.read("styles.json", INT_MAX);
  } else {
    state.file.message(<warning>, "Your previous styles are available, but could not be transferred to preferences.");
  }
}

static void MdApp.poll_styles(MdApp state) {
  while (state.style_operation && state.style_operation.poll() == <done>) {
    auto FileOp operation = state.style_operation;
    state.style_operation = NULL;
    const FileResult *result = operation.result();
    if (result.kind == <open>) {
      if (result.status != <ok>) { state.style_warning = true; return; }
      state.style_store = operation.take_store();
      state.style_operation = state.style_store.read("styles.json", INT_MAX);
    } else if (result.kind == <read>) state.read_styles(result);
    else state.styles_written(result);
  }
}

static void MdApp.handle_style_request(MdApp state, const MdPresetRequest *request) {
  if (state.style_operation || !state.style_store) {
    state.editor.finish_preset_request(state.style_operation
      ? "Styles are busy. Try again." : "Style storage is unavailable.");
    return;
  }
  Pool.open();
  defer Pool.close();
  MdStyleConfig candidate = state.styles;
  candidate.items = Block.new(sizeof(MdAppearancePreset));
  if (state.styles.items.length)
    candidate.items.append(state.styles.items.bytes, state.styles.items.length);
  const char *error = md_style_config_apply(candidate, request);
  if (!error) {
    try {
      String json = md_style_config_json(candidate);
      state.style_operation = state.style_version
        ? state.style_store.replace("styles.json", state.style_version, json, json.len())
        : state.style_store.create("styles.json", json, json.len());
    }
    catch %(*): { error = "Could not save styles. Try again."; }
  }
  if (error) {
    candidate.items.free();
    state.editor.finish_preset_request(error);
    return;
  }
  state.saving_style = candidate;
  state.poll_styles();
}

void MdApp.command(MdApp state, Symbol command) {
  MdNotes pane = state.notes;
  if (command == <notes>) {
    pane.open = !pane.open;
    if (!pane.open) MdApp.stop_naming(state);
    return;
  }
  if (command == <new-note>) {
    if (state.file.busy() || state.file.dialog) return;
    if (!pane.open) pane.open = true;
    if (!pane.root) MdApp.set_notes_root(state);
    pane.start_naming(pane.add_location);
    free(pane.add_location); pane.add_location = NULL;
    if (pane.naming) state.editor.ownership(false);
    return;
  }
  if (command == <unname>) {
    MdApp.stop_naming(state);
    state.editor.restore_focus();
    return;
  }
  if (command == <create>) {
    String name = md_note_name(pane.typed_name());
    if (!name) { state.file.message(<error>, "Note names cannot be empty, start with a dot, or contain a slash."); return; }
    String folder = String.new(pane.naming_location ? pane.naming_location : pane.root.path);
    if (pane.unique_name(folder, md_note_stem(name)) != name) {
      state.file.message(<error>, %"\"$name\" already exists in this folder.");
      return;
    }
    md_native_action("document.new");
    MdApp.stop_naming(state);
    state.file.create_note(folder, name);
    state.poll();
    if (state.file.dialog) state.editor.ownership(false);
    return;
  }
  if (command == <duplicate>) {
    if (!state.file.location || !state.file.name) return;
    String stem = md_note_stem(String.new(state.file.name)) + " copy";
    md_native_action("document.save-as");
    state.file.duplicate(pane.unique_name(state.file.location, stem));
    state.poll();
    return;
  }
  if (command == <new>) md_native_action("document.new");
  else if (command == <open>) md_native_action("document.open");
  else if (command == <save>) md_native_action("document.save");
  else if (command == <save-as>) md_native_action("document.save-as");
  else if (command == <close>) md_native_action("document.close");
  else if (command == <quit>) md_native_action("document.quit");
  if ((command == <close> || command == <quit>) && state.exit)
    state.exit.request(command);
  else state.file.command(command);
  state.poll();
  if (state.file.dialog) state.editor.ownership(false);
}

bool MdApp.event(MdApp state, Ui ui, const cui_input_event *event) {
  MdEditor editor = state.editor;
  editor.set_access(ui, state.options);
  if (!ui.window_focused()) return false;
  if (state.notes.naming && event.kind == CUI_INPUT_KEY && event.down &&
      event.key == CUI_KEY_ESCAPE && !event.mods) {
    MdApp.stop_naming(state);
    editor.restore_focus();
    return true;
  }
  if (state.notes.picker || state.notes.naming) return false;
  if (!state.file.dialog && !editor.dialog_open() && event.kind == CUI_INPUT_KEY &&
      event.down && !ui.input_repeated() && event.key == CUI_KEY_B &&
      (event.mods == (CUI_MOD_PRIMARY | CUI_MOD_SHIFT) ||
       event.mods == (CUI_MOD_SUPER | CUI_MOD_SHIFT))) {
    state.command(<notes>); ui.request_redraw(); return true;
  }
  if (!state.file.dialog && editor.event(ui, event)) return true;
  if (event.kind != CUI_INPUT_KEY || !event.down || ui.input_repeated()) return false;
  if (editor.dialog_open()) return false;
  if (state.file.dialog) {
    if (event.key != CUI_KEY_ESCAPE || event.mods) return false;
    state.file.cancel();
    if (!state.file.dialog) editor.restore_focus();
    return true;
  }
  int mods = event.mods & ~CUI_MOD_SHIFT;
  if (mods != CUI_MOD_PRIMARY && mods != CUI_MOD_SUPER) return false;
  if (event.key == CUI_KEY_S) state.command(event.mods & CUI_MOD_SHIFT ? <save-as> : <save>);
  else if (event.mods & CUI_MOD_SHIFT) return false;
  else if (event.key == CUI_KEY_N) state.command(<new-note>);
  else if (event.key == CUI_KEY_O) state.command(<open>);
  else if (event.key == CUI_KEY_W) state.command(<close>);
  else if (event.key == CUI_KEY_Q) state.command(<quit>);
  else return false;
  return true;
}

/** Returns the native notes folder, home/Documents/MDEdit, after creating
    any missing part. Returns NULL when home is unset or the folder cannot be
    made. */
String md_notes_folder(const char *home) {
  if (!home || !*home) return NULL;
  String documents = Path.join(String.new(home), "Documents");
  String folder = Path.join(documents, "MDEdit");
  mkdir(documents, 0777);
  mkdir(folder, 0777);
  return Path.is_dir(folder) ? folder : NULL;
}

/** Joins a library location and a relative folder path. A browser folder is
    its own storage namespace, named by its parent's namespace and "/". */
String md_location_join(String location, String relative) {
  if (!relative || !*relative) return location;
  return md_browser() ? %"$location/$relative" : Path.join(location, relative);
}

static void MdApp.free_seed_jobs(MdApp state) {
  for (int i = 0; i < state.seed_count; i++) {
    free(state.seed_jobs[i].location); free(state.seed_jobs[i].name); free(state.seed_jobs[i].text);
  }
  xfree(state.seed_jobs);
  state.seed_jobs = NULL;
  state.seed_count = state.seed_next = 0;
}

static void MdApp.add_seed_job(MdApp state, String location, String name, String text) {
  state.seed_jobs = xrealloc(state.seed_jobs, (state.seed_count + 1) * sizeof *state.seed_jobs);
  state.seed_jobs[state.seed_count++] = (MdSeedJob){strdup(location), strdup(name), strdup(text)};
}

/** Adds the example notes and folders when the document library is empty.
    When open_first is set and the editor still holds a clean untitled
    document, the first example opens and the sidebar shows the library. */
void MdApp.seed_examples(MdApp state, const MdExample *examples, int count,
                         const char *const *folders, int folder_count, bool open_first) {
  state.free_seed_jobs();
  state.examples = examples;
  state.example_count = count;
  state.example_folders = folders;
  state.example_folder_count = folder_count;
  state.example_open_first = open_first;
  state.seed_checked = false;
  state.example_operation = FileStore.open(
    (FileStoreOptions){state.file.backend, state.file.directory.text()});
}

static void MdApp.finish_examples(MdApp state) {
  state.example_store = state.example_store.close();
  state.examples = NULL;
  state.free_seed_jobs();
}

// A library counts as empty when it has no visible entries and, in the
// browser, no folder list.
static bool MdApp.library_empty(MdApp state, Array names) {
  foreach (String name in names)
    if (name[0] != '.' || !strcmp(name, ".folders")) return false;
  if (md_browser()) return true;
  bool empty = true;
  try {
    foreach (String name in Path.list_dir(state.file.directory.text()))
      if (name[0] != '.') empty = false;
  } catch %(*): { empty = false; }
  return empty;
}

// Native folders are created now; browser folders are recorded in .folders.
static bool MdApp.plan_seed(MdApp state) {
  String root = state.file.directory.text();
  bool made = true;
  if (!md_browser()) try {
    for (int i = 0; i < state.example_folder_count; i++)
      Path.join(root, String.new(state.example_folders[i])).make_dirs();
  } catch %(*): { made = false; }
  if (!made) return false;
  for (int i = 0; i < state.example_count; i++) {
    String path = String.new(state.examples[i].name);
    int slash = path.rfind("/");
    String folder = slash < 0 ? "" : path[:slash];
    state.add_seed_job(md_location_join(root, folder), slash < 0 ? path : path[slash + 1:],
      String.new(state.examples[i].text));
  }
  if (!md_browser()) return true;
  for (int parent = -1; parent < state.example_folder_count; parent++) {
    String prefix = parent < 0 ? "" : String.new(state.example_folders[parent]);
    String children = "";
    for (int i = 0; i < state.example_folder_count; i++) {
      String folder = String.new(state.example_folders[i]);
      int slash = folder.rfind("/");
      String above = slash < 0 ? "" : folder[:slash];
      if (!strcmp(above, prefix)) children = children + folder[slash + 1:] + "\n";
    }
    if (children.len()) state.add_seed_job(md_location_join(root, prefix), ".folders", children);
  }
  return true;
}

static void MdApp.tick_examples(MdApp state) {
  if (!state.example_operation || state.example_operation.poll() != <done>) return;
  Pool.open();
  defer Pool.close();
  auto FileOp operation = state.example_operation;
  state.example_operation = NULL;
  const FileResult *result = operation.result();
  if (result.status != <ok>) { state.finish_examples(); return; }
  if (result.kind == <open>) {
    state.example_store = operation.take_store();
    if (!state.seed_checked) { state.example_operation = state.example_store.list(); return; }
    MdSeedJob *job = &state.seed_jobs[state.seed_next];
    state.example_operation = state.example_store.create(String.new(job->name),
      job->text, strlen(job->text));
    return;
  }
  if (!state.seed_checked) {
    auto Array names = operation.names();
    if (!state.library_empty(names) || !state.plan_seed()) {
      const char *first = state.examples[0].name;
      bool show = state.open_welcome && state.example_open_first;
      bool present = false;
      foreach (String name in names) if (!strcmp(name, first)) present = true;
      state.finish_examples();
      if (show && present) state.show_first_example(first);
      return;
    }
    state.seed_checked = true;
  } else state.seed_next++;
  state.example_store = state.example_store.close();
  if (state.seed_next < state.seed_count) {
    state.example_operation = FileStore.open((FileStoreOptions){state.file.backend,
      String.new(state.seed_jobs[state.seed_next].location)});
    return;
  }
  const char *first = state.examples[0].name;
  bool open_first = state.example_open_first;
  state.finish_examples();
  if (open_first) state.show_first_example(first);
  else state.show_library();
}

static void MdApp.show_library(MdApp state) {
  state.notes.open = true;
  if (state.notes.root) {
    free(state.notes.pending_folder);
    state.notes.pending_folder = strdup(state.notes.root.path);
  }
}

// Opens a top-level example in a clean untitled editor and shows the library.
static void MdApp.show_first_example(MdApp state, const char *first) {
  if (!strchr(first, '/') && !state.file.name && !state.file.dirty() && !state.file.busy())
    state.file.open_note(state.file.directory.text(), String.new(first));
  state.show_library();
}

void MdApp.poll(MdApp state) {
  bool modal = state.file.dialog != 0;
  state.poll_styles();
  state.tick_examples();
  state.file.tick();
  if (modal && !state.file.dialog) state.editor.restore_focus();
  if (!state.exit) return;
  AppExitRequest request;
  if (state.exit.pending(&request) && request.id != state.exit_id) {
    state.exit_id = request.id;
    state.file.command(request.kind);
    if (state.file.dialog) state.editor.ownership(false);
  }
  if (state.file.exit_response) {
    state.exit.respond(state.exit_id, state.file.exit_response);
    state.file.exit_response = 0;
  }
  state.exit.set_unsaved(state.saving_style.items || state.file.dirty() || state.file.phase == <write> ||
    state.file.phase == <probe>);
}

// Names typed in the pane gain a Markdown extension when they have none.
static String md_note_name(String typed) {
  String name = typed.strip();
  if (!name.len() || name[0] == '.' || strchr(name, '/')) return NULL;
  const char *dot = strrchr(name, '.');
  if (dot && (!strcasecmp(dot, ".md") || !strcasecmp(dot, ".markdown"))) return name;
  return name + ".md";
}

static String md_note_stem(String name) {
  const char *dot = strrchr(name, '.');
  return dot && dot != name ? String.new_len(name, (int)(dot - name)) : name;
}

static void MdApp.set_notes_root(MdApp state) {
  state.notes.set_root(state.file.location ? String.new(state.file.location)
    : state.file.directory.text());
}

static void MdApp.stop_naming(MdApp state) {
  if (!state.notes.naming) return;
  state.notes.naming = false;
  if (state.file.status_kind == <error> && !state.file.dialog) state.file.message(0, NULL);
}

void MdApp.draw(MdApp state, Ui ui) {
  state.poll();
  if (state.menu && state.menu.draw() && !state.file.dialog && !state.notes.picker)
    state.editor.open_settings();
  // The preceding canvas must finish before its editor is released.
  bool replaced = state.file.replaced;
  if (replaced) {
    MdEditor replacement = MdEditor.new();
    state.editor.close();
    state.editor = replacement;
    state.file.replaced = false;
  }
  ui.set_tooltips_enabled(false);
  if (!state.fonts_ready) {
    md_load_fallback_fonts(ui);
    state.fonts_ready = true;
  }
  double now = ui.time();
  state.options.saved = state.file.name && !state.file.dirty();
  state.options.host_status = true;
  state.options.file_name = state.file.name ? String.new(state.file.name) : "Untitled";
  state.options.status_text = state.footer_status(now);
  if (state.notice_until > now) ui.request_wakeup(state.notice_until - now);
  bool navigation = state.notes.open;
  if (navigation && !state.notes.root) MdApp.set_notes_root(state);
  state.notes.tick();
  if (state.notes.root && !state.file.busy() && state.file.location)
    state.notes.ensure_listed(state.file.location, state.file.name);
  if (state.notes.naming) state.editor.ownership(false);
  if (navigation) {
    float available = fmaxf(0, ui.viewport_size().x - 1);
    float min_rail = 180, min_editor = 560;
    if (available < min_rail + min_editor) {
      min_rail = available * 180 / 740;
      min_editor = available - min_rail;
    }
    ui.split_begin("notes-split", state.notes.ratio,
      (cui_split_opts){.min_first = min_rail, .min_second = min_editor,
        .width = CUI_FILL, .height = CUI_FILL});
    float rail_width = fmaxf(min_rail, fminf(available - min_editor, available * state.notes.ratio));
    MdApp.draw_navigation(state, ui, rail_width);
    ui.split_next();
    // Fixed host width prevents the editor's previous footer width from
    // becoming the split's intrinsic minimum during resizing.
    state.options.width = CUI_PX(available - rail_width);
    state.draw_notes(ui);
    ui.split_end();
  } else {
    state.options.width = CUI_FILL;
    state.draw_notes(ui);
  }
  float editor_width = navigation ? state.options.width.value : ui.viewport_size().x;
  if (fabsf(state.editor.rect.w - editor_width) > 0.5f) ui.request_redraw();
  Symbol action = state.notes.action;
  state.notes.action = 0;
  if (action == <folder>) state.notes.picker = true;
  else if (action == <hide>) state.command(<notes>);
  else if (action == <back>) state.notes.go_back();
  else if (action == <forward>) state.notes.go_forward();
  else if (action == <home>) state.notes.go_home();
  else if (action == <dismiss>) MdApp.stop_naming(state);
  else if (action == <refresh>) {
    free(state.notes.pending_folder);
    state.notes.pending_folder = strdup(state.notes.root.path);
  } else if (action) state.command(action);
  if (action) ui.request_redraw();
  if (state.notes.selected_name) {
    md_native_action("document.open");
    state.file.open_note(String.new(state.notes.selected_location), String.new(state.notes.selected_name));
    state.poll();
    if (state.file.dialog) state.editor.ownership(false);
    free(state.notes.selected_location); state.notes.selected_location = NULL;
    free(state.notes.selected_name); state.notes.selected_name = NULL;
    ui.request_redraw();
  }
  if (navigation != state.notes.open) ui.request_redraw();
  if (replaced) state.editor.request_focus();
  state.draw_file_dialog(ui);
  state.notes.draw_picker(ui);
  if (state.file.replaced || state.result.changed) ui.request_redraw();
  if (state.file.busy() || state.example_operation || state.style_operation) ui.request_wakeup(0.02);
  if (state.window) state.publish_title();
  if (state.exit) state.exit.set_unsaved(state.saving_style.items || state.file.dirty() || state.file.phase == <write> ||
    state.file.phase == <probe>);
}

// Time is supplied by Ui during drawing and explicitly by focused checks.
String MdApp.footer_status(MdApp state, double now) {
  MdFile file = state.file;
  if (state.notice_revision != file.status_revision) {
    state.notice_revision = file.status_revision;
    state.notice_until = file.status_kind == <notice> ? now + 3 : 0;
  }
  if (file.status_kind == <notice> && now >= state.notice_until) {
    file.message(0, NULL);
    state.notice_revision = file.status_revision;
    state.notice_until = 0;
  }
  if (file.busy()) return "Working...";
  if (file.dialog == <error> || file.dialog == <conflict> || file.status_kind == <error>)
    return String.new(file.status);
  if (file.status_kind == <warning>) return String.new(file.status);
  if (state.style_warning)
    return "Styles could not be loaded. Saving a style replaces the unreadable catalog.";
  if (file.dirty()) return "Modified";
  if (file.status_kind == <notice> && now < state.notice_until)
    return String.new(file.status);
  return "";
}

bool md_reconcile(void *data) {
  MdApp state = data;
  return state.file.replaced || state.editor.take_reconcile_request();
}

void md_sync_owner(Ui ui, void *data) {
  MdApp state = data;
  state.editor.sync_focus(ui);
  if (state.menu) {
    bool selection = state.result.cursor != state.result.anchor;
    bool writable = !state.options.read_only && !state.file.dialog && !state.notes.naming;
    state.menu.target(state.editor.focus_id);
    state.menu.enable(<undo>, writable && state.result.can_undo);
    state.menu.enable(<redo>, writable && state.result.can_redo);
    state.menu.enable(<cut>, writable && selection);
    state.menu.enable(<copy>, selection);
    state.menu.enable(<paste>, writable);
    state.menu.enable(<select-all>, state.file.text.buffer[0] != 0);
  }
}

// Matches the editor command bar's quiet icon tools.
static bool md_app_tool(Ui ui, String icon, String name, bool on, bool disabled) =>
  ui.icon_button(icon, variant: ghost, size: sm, tooltip: name,
                 selected: on, disabled: disabled);

// The sidebar header shares the editor command bar's height and bottom rule,
// and its Hide button sits where the editor's Show button appears. Its footer
// matches the editor's status bar and names what the hovered control does.
static void MdApp.draw_navigation(MdApp state, Ui ui, float width) {
  MdNotes pane = state.notes;
  float height = state.editor.toolbar_height ? state.editor.toolbar_height : 42;
  // A note the sidebar is opening shows no dialog, so the sidebar stays undimmed.
  bool busy = state.file.busy() && !state.file.staged;
  bool disabled = (state.file.dialog && !state.file.staged) || pane.picker ||
    state.editor.dialog_open();
  ui.id ("notes-rail")
  ui.column (width: fill, height: fill, gap: 0, bg: surface,
      max_width: width) {
    ui.column (id: "rail-toolbar", width: fill, height: height, bg: surface, gap: 0) {
      ui.disabled (disabled)
      ui.row (width: fill, height: height > 42 ? 36 : 41, pad_left: 6, pad_right: 6, gap: 2) {
        if (md_app_tool(ui, CUI_ICON_PANEL_LEFT, "Hide sidebar", false, false)) pane.action = <hide>;
        pane.toggle_control = ui.last_rect();
        if (md_app_tool(ui, CUI_ICON_ARROW_LEFT, "Back", false, !pane.can_go_back()))
          pane.action = <back>;
        pane.back_control = ui.last_rect();
        if (md_app_tool(ui, CUI_ICON_ARROW_RIGHT, "Forward", false, !pane.can_go_forward()))
          pane.action = <forward>;
        pane.forward_control = ui.last_rect();
        if (md_app_tool(ui, CUI_ICON_REFRESH_CW, "Reload notes", false, !pane.root))
          pane.action = <refresh>;
        pane.reload_control = ui.last_rect();
        ui.spacer();
        if (!md_browser()) {
          if (md_app_tool(ui, CUI_ICON_FOLDER_OPEN, "Open folder…", false, false)) pane.action = <folder>;
          pane.open_control = ui.last_rect();
        }
        if (md_app_tool(ui, CUI_ICON_HOUSE, "Home folder", false, pane.at_home()))
          pane.action = <home>;
        pane.home_control = ui.last_rect();
      }
      if (height > 42) ui.spacer();
      ui.box (width: fill, height: 1, bg: border_subtle) { }
    }
    pane.header_rect = ui.get_rect(ui.make_id("rail-toolbar"));
    pane.draw_body(ui, state.file.location, state.file.name, state.file.dirty(),
      state.file.text.buffer, disabled || busy);
    String hint = String.new(pane.hint);
    if (!hint.len()) {
      cui_rect rail = ui.get_rect(ui.make_id("rail-toolbar"));
      cui_vec2 mouse = ui.mouse_pos();
      if (mouse.x >= rail.x && mouse.x < rail.x + rail.w && mouse.y >= rail.y && mouse.y < rail.y + rail.h)
        hint = ui.hover_hint();
    }
    cui_theme *theme = ui.theme_get();
    ui.box (width: fill, height: 1, bg: border_subtle) { }
    ui.row (id: "rail-status", width: fill, height: 31, pad_left: 16, pad_right: 16) {
      ui.text(hint, width: fill, nowrap: true, align: center,
              size: theme.text_sm, color: text_muted);
    }
    pane.footer_rect = ui.get_rect(ui.make_id("rail-status"));
  }
  pane.rect = ui.last_rect();
}

static void MdApp.draw_notes(MdApp state, Ui ui) {
  TextField markdown = state.file.text;
  // File commands live in the sidebar, so the editor shows no File menu.
  MdFileMenu menu = {NULL, 0};
  state.options.file_menu = &menu;
  state.options.sidebar_toggle = !state.notes.open;
  bool settings_open = state.editor.appearance_open;
  state.editor.edit_menu = state.menu;
  state.result = state.editor.draw(ui, "notes", markdown.buffer,
                                   markdown.capacity, state.options);
  state.options.file_menu = NULL;
  if (settings_open != state.editor.appearance_open)
    md_native_action(state.editor.appearance_open ? "settings.open" : "settings.close");
  if (state.result.file_action) state.command(state.result.file_action);
  if (state.result.sidebar_toggled) state.command(<notes>);
  if (state.result.ui_theme) {
    md_native_action(state.result.ui_theme == <dark> ? "theme.dark" : "theme.light");
    if (state.window) state.window.follow_system_theme(false);
    ui.set_theme(state.result.ui_theme == <dark> ? CUI_THEME_DARK : CUI_THEME_LIGHT);
  }
  if (state.result.preset.kind != MD_PRESET_NONE) {
    int kind = state.result.preset.kind;
    md_native_action(kind == MD_PRESET_SELECT ? "style.select"
      : kind == MD_PRESET_SAVE ? "style.save"
      : kind == MD_PRESET_RENAME ? "style.rename" : "style.delete");
    MdApp.handle_style_request(state, &state.result.preset);
  }
}

static void MdApp.draw_file_dialog(MdApp state, Ui ui) {
  MdFile file = state.file;
  Symbol dialog = file.dialog;
  if (!md_browser()) {
    state.draw_native_picker(ui);
    if (dialog == <open> || dialog == <save>) return;
  }
  if (!dialog) return;
  if ((dialog == <open> || dialog == <save>) && file.staged && file.busy()) return;
  bool open = true;
  if (dialog == <open> || dialog == <save>) {
    ui.dialog (dialog == <open> ? "Open Markdown" : "Save Markdown", open, width: 560) {
      ui.text("Documents in this browser, for this site.");
      bool empty = false;
      if (!file.busy() && file.listing && dialog == <open>) auto {
        Array names = file.listing.names();
        empty = true;
        // Names that start with a dot, such as .folders, are library metadata.
        foreach (String name, names) if (name[0] != '.') empty = false;
      }
      if (file.busy()) ui.text("Loading saved documents...");
      else if (empty) {
        ui.empty_state("No saved documents yet", icon: file_text,
          description: "Documents saved in this browser for this site will appear here.");
      } else {
        ui.scroll (id: "files", width: fill, height: 140) {
          if (file.listing) auto {
            Array names = file.listing.names();
            foreach (String name, names) {
              if (name[0] == '.') continue;
              ui.push_id(name);
              if (ui.list_item(name, icon: file_text, selected: !strcmp(file.path.buffer, name)))
                file.path.set(name);
              ui.pop_id();
            }
          }
        }
        int flags = ui.input("file", file.path, label: "File name", autofocus: true,
          clearable: true);
        if (flags & CUI_SUBMITTED) file.select();
      }
      if (file.status && *file.status) ui.text(String.new(file.status));
      ui.dialog_footer () {
        if (ui.button("Cancel")) file.cancel();
        if (empty) {
          if (ui.button("New document", variant: primary)) {
            file.cancel();
            state.command(<new>);
          }
        } else if (!file.busy() && ui.button(dialog == <open> ? "Open" : "Save", variant: primary))
          file.select();
      }
    }
  } else if (dialog == <unsaved>) {
    ui.dialog ("Unsaved changes", open, width: 480) {
      ui.text("Save this document before continuing?");
      ui.dialog_footer () {
        if (ui.button("Cancel")) file.cancel();
        if (ui.button("Discard")) file.discard();
        if (ui.button("Save", variant: primary)) file.save();
      }
    }
  } else if (dialog == <replace>) {
    ui.dialog ("Replace this file?", open, width: 480) {
      ui.text("The selected file already exists. Replace the version just read?");
      ui.dialog_footer () {
        if (ui.button("Cancel")) file.cancel();
        if (ui.button("Replace", variant: primary)) file.confirm_replace();
      }
    }
  } else {
    ui.dialog (dialog == <conflict> ? "File changed" : "File operation failed", open, width: 520) {
      ui.text(String.new(file.status));
      if (dialog == <conflict>) ui.text("Your document was kept. Use Save As to choose a destination.");
      ui.dialog_footer () {
        if (ui.button("Keep editing")) file.cancel();
        if (dialog == <conflict> && ui.button("Save As")) file.choose(<save>);
      }
    }
  }
  if (!open) file.cancel();
  if (!file.dialog) state.editor.restore_focus();
}

static void MdApp.draw_native_picker(MdApp state, Ui ui) {
  MdFile file = state.file;
  foreach (Symbol kind, %<open save>) {
    bool requested = file.dialog == kind && !file.busy();
    bool open = requested;
    bool selected = ui.file_picker(kind == <open> ? "open-document" : "save-document",
      open, file.path, title: kind == <open> ? "Open Markdown" : "Save Markdown",
      save: kind == <save>, start: file.directory.text(), name: file.path.text());
    if (selected) {
      Path path = Path.absolute(file.path.text());
      file.select_location(path.dirname(), path.basename());
    } else if (requested && !open) {
      file.cancel();
      state.editor.restore_focus();
    }
  }
}

static void MdApp.publish_title(MdApp state) {
  Pool.open();
  defer Pool.close();
  String title = state.file.title();
  if (state.published_title && !strcmp(state.published_title, title)) return;
  char *copy = strdup(title);
  if (!copy) raise %(alloc-fail (operation "MDEdit.title"));
  free(state.published_title);
  state.published_title = copy;
  state.window.set_title(title);
  md_document_route(state.file.name);
}
