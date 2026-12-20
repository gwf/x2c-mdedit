import "x2cui" with App, Ui, Offscreen, TextField, AppExit, AppExitRequest, AppExitSupport, AppMenu;
import "file_store" with FileStore, FileStoreOptions, FileOp, FileResult, FileVersion;
import "md_edit" with MdEditor, MdEditorOptions, MdEditorResult, MdReviewMenu, MdInput, MdFileMenu, MdSettingsSection, MdHeading,
  MD_SOURCE_CAP, MD_FULL_BLEED, MdAppearance, MdAppearancePreset, MdPresetCatalog,
  MdPresetRequest, MD_PRESET_NAME_SIZE, MD_PRESET_NONE, MD_PRESET_SELECT,
  MD_PRESET_SAVE, MD_PRESET_RENAME, MD_PRESET_DELETE;
#include "packages/md_edit/src/style-fonts.h"
#include "path.x"
#include "document.x"
#include "notes-pane.x"
#include "platform.h"
#include "native-diagnostics.h"
#include "style-config.x"
#include "app-review.x"
#include "sessions.x"
#include "style-storage.h"

// One example note: a path relative to the library and its Markdown text.
typedef struct MdExample { const char *name, *text; } MdExample;
// One file to write while seeding: a folder location, a file name, and bytes.
typedef struct MdSeedJob { char *location, *name, *text; } MdSeedJob;

#define MD_NAV_HISTORY 64
typedef struct MdVisit {
  int view;
  char *root, *pin_base, *location, *name;
  char draft[33];
} MdVisit;

static void _clear_visit(MdVisit &visit) {
  free(visit.root); free(visit.pin_base);
  free(visit.location); free(visit.name);
  visit = (MdVisit){0};
}

class MdApp struct {
  MdEditor editor;
  MdNotes notes;
  MdVisit visits[MD_NAV_HISTORY];
  int visit_count, visit_at, pending_visit;
  bool fonts_ready;
  MdEditorResult result;
  MdEditorOptions options;
  MdProof proof;
  bool writing_settings;
  TextField word_filter;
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
  void *native; // Borrowed NativeApp while running a native window.
  AppExit exit;
  uint64_t exit_id;
  bool resume_focus;
  Symbol restart; // <pending>, <accept> or <cancel> for an update quit.
  char *published_title;
  char published_session[33];
  bool sessions_enabled, close_note, checkpoint_failed, checkpointing_save, checkpoint_forked;
  bool session_wait_frame, save_checkpoint_failed;
  MdSession sessions, active_session, target_session;
  MdSessionOp *session_op;
  Symbol session_phase, session_action, queued_exit;
  char *target_location, *target_name, *startup_file, *startup_session;
  MdFile staged_file;
  MdEditor staged_editor;
  MdSessionView checkpoint_view, observed_view, submitted_view;
  unsigned checkpoint_save, submitted_save;
  float session_scroll, restore_scroll;
  double checkpoint_due, checkpoint_first;
  bool touch;
  int control_size;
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

void MdApp.free(MdApp state) => state.close();

MdApp MdApp.new(String markdown) {
  auto MdApp state = xcalloc(1, sizeof *state);
  state.touch = md_touch();
  if (state.touch) state.control_size = md_control_size(0);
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
  if (state.proof.ignored) state.proof.ignored.free();
  for (int i = 0; i < state.visit_count; i++) _clear_visit(state.visits[i]);
  state.example_operation.close();
  state.example_store.close();
  state.free_seed_jobs();
  if (state.styles.items) state.styles.items.free();
  state.proof.coedit.retire();
  state.proof.settings.close();
  if (state.word_filter) { xfree(state.word_filter.buffer); xfree(state.word_filter); }
  state.style_operation.close();
  state.style_version.close();
  state.style_store.close();
  if (state.saving_style.items) state.saving_style.items.free();
  state.file.close();
  md_session_close(state.session_op);
  state.staged_file.close();
  state.staged_editor.close();
  while (state.sessions) {
    MdSession slot = state.sessions;
    state.sessions = slot.next;
    slot.close();
  }
  free(state.target_location); free(state.target_name); free(state.startup_file);
  free(state.startup_session);
  free(state.published_title);
  xfree(state);
}

void MdApp.detach_exit(MdApp state) {
  if (state.restart == <pending>) state.restart = <cancel>;
  state.exit = state.exit.close();
  state.exit_id = 0;
  state.queued_exit = 0;
  if (state.session_action == <exit>) state.session_action = 0;
}

void MdApp.request_restart(MdApp state, Ui ui) {
  state.restart = <pending>;
  if (state.exit) state.exit.request(<quit>);
  else {
    // Linux has no AppExit attachment. Use the same document decision.
    state.queued_exit = <quit>;
    ui.request_redraw();
  }
}

static void MdApp.answer_exit(MdApp state, Symbol response) {
  if (state.exit && !state.exit.respond(state.exit_id, response)) return;
  if (state.restart == <pending>) state.restart = response;
}

void MdApp.refresh_exit(MdApp state) {
  AppExitSupport support = state.window.exit_support();
  if (state.exit && !support.window_close && !support.unsaved_notification) {
    state.detach_exit();
    support = state.window.exit_support();
  }
  if (!state.exit && (support.window_close || support.unsaved_notification))
    state.exit = AppExit.new(state.window);
}

void MdApp.run(MdApp state, App app, AppMenu menu, void (*draw)(Ui, void *),
               bool (*route)(Ui, void *, const cui_input_event *)) {
  // Control-A is the editor's start-of-line binding. Built-in fields keep
  // their platform shortcuts and the editor's Edit commands use Super.
  menu.custom_modifier(CUI_MOD_SUPER);
  state.window = app;
  state.menu = menu;
  state.refresh_exit();
  defer { state.menu = NULL; state.detach_exit(); state.window = NULL; }
  MdInput input = auto MdInput.new(app.ui());
  input.needs_reconcile = md_reconcile;
  input.after_frame = md_sync_owner;
  while (state.frame()) input.draw(draw, route, state);
}

bool MdApp.frame(MdApp state) {
  if (state.restart == <accept>) return false;
  if (!md_macos()) return state.menu.frame();
  state.refresh_exit();
  try {
    return state.menu.frame();
  }
  catch %(bad-state (operation "AppExit") (reason "exit delegate ownership lost")): {
    // Cocoa replaced the optional exit delegate while waiting for this frame.
    state.refresh_exit();
    return true;
  }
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
      state.proof.settings.read(state.style_store);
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
  if (state.sessions_enabled && state.session_action) return;
  if (command == <notes>) {
    pane.open = !pane.open;
    if (!pane.open) {
      pane.drag_pin = 0;
      pane.drawn_scroll = -1;
      MdApp.stop_naming(state);
    }
    return;
  }
  if (command == <new-note> || command == <new-base>) {
    if (state.file.busy() || state.file.dialog) return;
    if (!pane.open) pane.open = true;
    if (command == <new-base> || !pane.browsing_pin()) pane.view = MD_VIEW_NOTES;
    if (!pane.tree().root) MdApp.set_notes_root(state);
    if (command == <new-base> && !pane.at_base()) {
      MdApp.stop_naming(state);
      pane.go_base();
      pane.naming_base = true;
      return;
    }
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
    String folder = String.new(pane.naming_location ? pane.naming_location : pane.tree().root.path);
    if (pane.unique_name(folder, md_note_stem(name)) != name) {
      state.file.message(<error>, %"\"$name\" already exists in this folder.");
      return;
    }
    md_native_action("document.new");
    MdApp.stop_naming(state);
    if (state.sessions_enabled) state.session_target(<create>, folder, name, NULL);
    else state.file.create_note(folder, name);
    state.poll();
    if (state.file.dialog) state.editor.ownership(false);
    return;
  }
  if (command == <new>) md_native_action("document.new");
  else if (command == <open>) md_native_action("document.open");
  else if (command == <save>) md_native_action("document.save");
  else if (command == <save-as>) md_native_action("document.save-as");
  else if (command == <close>) md_native_action("document.close");
  else if (command == <quit>) md_native_action("document.quit");
  if (state.sessions_enabled && (command == <save> || command == <save-as> || command == <close>))
    state.editor.checkpoint_boundary(state.file.text.buffer, state.file.text.capacity);
  if (state.sessions_enabled && command == <new>)
    state.session_target(<new>, NULL, NULL, NULL);
  else if (state.sessions_enabled && command == <open>) {
    if (!state.file.busy() && !state.file.dialog) state.file.choose(<open>);
  } else if (state.sessions_enabled && command == <close>) {
    if (state.file.busy() || state.file.dialog) return;
    if (state.file.dirty()) {
      state.close_note = true;
      state.file.dialog = <unsaved>;
    } else state.session_target(<remove>, NULL, NULL, NULL);
  } else if ((command == <close> || command == <quit>) && state.exit)
    state.exit.request(command);
  else state.file.command(command);
  state.poll();
  if (state.file.dialog) state.editor.ownership(false);
}

bool MdApp.event(MdApp state, Ui ui, const cui_input_event *event) {
  MdEditor editor = state.editor;
  editor.set_access(ui, state.options);
  if (event.kind == CUI_INPUT_FOCUS && !event.focused) state.notes.drag_pin = 0;
  if (!ui.window_focused()) return false;
  if (state.session_action) return true;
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
    state.close_note = false;
    state.save_checkpoint_failed = false;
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
      if (above == prefix) children = children + folder[slash + 1:] + "\n";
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
  if (!state.notes.ios) state.notes.open = true;
  if (state.notes.library.root) {
    free(state.notes.library.pending_folder);
    state.notes.library.pending_folder = strdup(state.notes.library.root.path);
  }
}

// Opens a top-level example in a clean untitled editor and shows the library.
static void MdApp.show_first_example(MdApp state, const char *first) {
  if (!strchr(first, '/') && !state.file.name && !state.file.dirty() && !state.file.busy() &&
      !state.session_action) {
    if (state.sessions_enabled)
      state.session_target(state.open_welcome ? <fresh> : <open>,
        state.file.directory.text(), String.new(first), NULL);
    else state.file.open_note(state.file.directory.text(), String.new(first));
  }
  state.show_library();
}

void MdApp.poll(MdApp state) {
  bool modal = state.file.dialog != 0;
  state.poll_styles();
  if (state.proof.settings.poll()) state.proof.started = false;
  if (state.session_phase != <catalog> && !state.session_action) state.tick_examples();
  unsigned saved = state.file.save_revision;
  state.file.tick();
  if (saved != state.file.save_revision) state.editor.save_completed = true;
  MdApp.poll_trash(state);
  if (state.sessions_enabled && (state.session_phase != <catalog> || state.notes.trash.ready))
    state.poll_sessions();
  if (state.close_note && !state.file.busy() && !state.file.dialog && !state.session_action) {
    state.close_note = false;
    if (state.file.dirty()) {
      state.close_note = true;
      state.file.dialog = <unsaved>;
    } else state.session_target(<remove>, NULL, NULL, NULL);
  }
  if (modal && !state.file.dialog) state.editor.restore_focus();
  if (!state.exit && state.restart != <pending>) return;
  AppExitRequest request;
  if (state.exit && state.exit.pending(&request) && request.id != state.exit_id) {
    state.exit_id = request.id;
    if (state.sessions_enabled) state.queued_exit = request.kind;
    else state.file.command(request.kind);
    if (state.file.dialog) state.editor.ownership(false);
  }
  if (state.queued_exit && !state.session_action && !state.file.busy() &&
      state.session_phase != <catalog>) {
    Symbol kind = state.queued_exit;
    state.queued_exit = 0;
    if (!state.sessions_enabled) state.file.command(kind);
    else if (state.file.dialog) state.answer_exit(<cancel>);
    else state.session_target(<exit>, NULL, NULL, NULL);
  }
  if (state.file.exit_response) {
    state.answer_exit(state.file.exit_response);
    state.file.exit_response = 0;
  }
  if (state.exit) state.exit.set_unsaved(state.exit_pending_changes());
}

void MdApp.start_sessions(MdApp state, const char *filename, const char *session) {
  state.sessions_enabled = true;
  state.startup_file = filename ? strdup(filename) : NULL;
  state.startup_session = session ? strdup(session) : NULL;
  state.session_phase = <catalog>;
  state.session_op = md_session_list();
  state.notes.pins.read_from_store();
  state.notes.trash.load();
}

static MdSession MdApp.find_session(MdApp state, const char *location, const char *name) {
  if (state.notes.trash.contains_file(location, name)) return NULL;
  for (MdSession slot = state.sessions; slot; slot = slot.next)
    if (slot.matches(location, name)) return slot;
  return NULL;
}

static bool md_paused_dirty(void *data, const char *location, const char *name) {
  MdApp state = data;
  MdSession slot = MdApp.find_session(state, location, name);
  if (!slot && !md_browser())
    for (MdSession known = state.sessions; known; known = known.next)
      if (known.dirty && known.name && !strcmp(known.name, name)) {
        slot = MdApp.find_session(state, session_location(String.new(location)), name);
        break;
      }
  return slot && slot.dirty;
}

static void MdApp.select_file(MdApp state) {
  MdFile file = state.file;
  if (state.sessions_enabled && file.dialog == <open> && !file.busy() && file.path.buffer[0]) {
    String location = file.directory.text(), name = file.path.text();
    file.cancel();
    state.session_target(<open>, location, name, NULL);
  } else file.select();
}

void MdApp.session_target(MdApp state, Symbol action, String location, String name, MdSession slot) {
  if (state.session_action || state.session_phase == <catalog> || state.file.busy()) return;
  location = session_location(location);
  if (action == <open> && !slot) {
    const char *current_location = state.file.store ? state.file.store.location : state.file.location;
    if (current_location && state.file.name && location && name &&
        !strcmp(current_location, location) && !strcmp(state.file.name, name)) return;
    slot = MdApp.find_session(state, location, name);
  }
  if (action == <open> && state.notes.trash.contains_file(slot ? slot.location : location,
      slot ? slot.name : name)) {
    state.file.message(<notice>, "That note is in Trash.");
    return;
  }
  if (slot && slot == state.active_session) return;
  if (slot && slot.damaged) {
    state.file.message(<error>, "This draft's checkpoint is unreadable.");
    state.file.dialog = <error>;
    return;
  }
  free(state.target_location); state.target_location = location ? strdup(location) : NULL;
  free(state.target_name); state.target_name = name ? strdup(name) : NULL;
  state.target_session = slot;
  state.session_action = action;
  state.session_wait_frame = true;
  state.checkpoint_failed = false;
  state.checkpoint_forked = false;
  state.editor.ownership(false);
}

static bool MdApp.session_needs_checkpoint(MdApp state) {
  if (!state.active_session)
    return state.file.name || state.file.dirty() || state.editor.document.history.count;
  return !state.active_session.version[0] ||
    !session_same_view(state.checkpoint_view, session_view(state.editor, state.session_scroll)) ||
    state.checkpoint_save != state.file.save_revision;
}

static bool MdApp.exit_pending_changes(MdApp state) {
  if (state.saving_style.items) return true;
  if (!state.sessions_enabled)
    return state.file.dirty() || state.file.phase == <write> || state.file.phase == <probe>;
  return state.file.busy() ||
    state.session_phase == <checkpoint> || state.session_needs_checkpoint();
}

static void MdApp.session_error(MdApp state, const char *message) {
  state.pending_visit = 0;
  md_session_close(state.session_op); state.session_op = NULL;
  state.staged_file.close(); state.staged_file = NULL;
  state.staged_editor.close(); state.staged_editor = NULL;
  state.session_phase = 0;
  state.target_session = NULL;
  if (state.session_action == <exit>)
    state.answer_exit(<cancel>);
  bool switching = state.session_action != 0;
  state.session_action = 0;
  state.checkpoint_failed = true;
  if (state.file.phase == <intent>) {
    state.file.phase = 0;
    state.file.dialog = <error>;
    state.save_checkpoint_failed = true;
    switching = true;
  }
  if (!switching && md_browser())
    state.file.message(<draft-warn>, "Draft unsaved");
  else state.file.message(switching ? <error> : <warning>, String.new(message));
  if (switching) state.file.dialog = <error>;
  state.editor.restore_focus();
}

void MdApp.save_without_checkpoint(MdApp state) {
  if (!state.save_checkpoint_failed || state.file.busy()) return;
  state.save_checkpoint_failed = false;
  // Skip only the failed pre-save checkpoint. The web editor reopens
  // the session, so let the normal post-save checkpoint record the new file.
  if (md_browser()) state.checkpoint_failed = false;
  state.file.dialog = 0;
  state.file.submit_save();
}

static void MdApp.write_checkpoint(MdApp state, bool boundary) {
  if (boundary)
    state.editor.checkpoint_boundary(state.file.text.buffer, state.file.text.capacity);
  if (!state.active_session) {
    MdSession slot = MdSession.new();
    if (!md_session_id(slot.id)) {
      slot.close();
      MdApp.session_error(state, "Could not identify this editing session. Your draft was kept.");
      return;
    }
    slot.next = state.sessions;
    state.sessions = state.active_session = slot;
  }
  state.session_phase = <checkpoint>;
  state.checkpointing_save = state.file.phase == <intent>;
  state.submitted_view = session_view(state.editor, state.session_scroll);
  state.submitted_save = state.file.save_revision;
  try {
    state.session_op = session_checkpoint(state.active_session, state.file, state.editor, state.session_scroll);
  } catch %(*): { state.session_op = NULL; }
  state.checkpoint_due = state.checkpoint_first = 0;
}

static void MdApp.open_staged_file(MdApp state, String location, String name) {
  MdFile file = state.staged_file;
  if (location && name) file.open_note(location, name);
}

static void MdApp.stage_target(MdApp state) {
  if (state.target_session) {
    state.session_phase = <reading>;
    state.session_op = md_session_read(state.target_session.id);
    return;
  }
  String location = String.new(state.target_location), name = String.new(state.target_name);
  Symbol action = state.session_action;
  state.staged_file = MdFile.new(state.file.text.capacity, NULL);
  state.staged_file.directory.set(state.file.directory.text());
  state.session_phase = <load-file>;
  if (action == <create>) state.staged_file.create_note(location, name);
  else if (action == <open> || action == <fresh>) {
    MdApp.open_staged_file(state, location, name);
  }
}

static void MdApp.after_remove(MdApp state) {
  MdSession slot = state.active_session;
  if (slot) {
    MdSession *at = &state.sessions;
    while (*at && *at != slot) at = &(*at).next;
    if (*at) *at = slot.next;
    state.active_session = NULL;
    slot.close();
  }
  state.target_session = NULL;
  for (MdSession slot = state.sessions; slot; slot = slot.next) {
    if (state.notes.trash.contains_file(slot.location, slot.name)) continue;
    state.target_session = slot;
    break;
  }
  MdApp.stage_target(state);
}

static bool MdApp.current_file_is(MdApp state, const char *location, const char *name) {
  const char *current = state.file.store ? state.file.store.location : state.file.location;
  return current && state.file.name && location && name &&
    !strcmp(current, location) && !strcmp(state.file.name, name);
}

static void MdApp.reload_notes(MdApp state) {
  MdNotes pane = state.notes;
  MdNoteTree *trees[] = {&pane.library, &pane.pinned_folder};
  for (int i = 0; i < 2; i++) {
    MdNoteTree *tree = trees[i];
    if (tree.root) {
      free(tree.pending_folder);
      tree.pending_folder = strdup(tree.root.path);
    }
  }
}

static void MdApp.poll_trash(MdApp state) {
  MdTrash trash = state.notes.trash;
  Symbol result = trash.tick();
  if (!result) return;
  if (result == <failed>) {
    if (state.session_phase == <trash-op>) MdApp.session_error(state, trash.error);
    else state.file.message(<error>, String.new(trash.error));
    trash.error = NULL;
    return;
  }
  MdApp.reload_notes(state);
  if (result == <restored>) {
    state.file.message(<notice>, "Note restored.");
    return;
  }
  if (MdApp.current_file_is(state, state.target_location, state.target_name)) {
    MdApp.stage_target(state);
    state.staged_file.message(<notice>, "Note moved to Trash.");
  } else {
    state.session_phase = state.session_action = 0;
    state.editor.restore_focus();
    state.file.message(<notice>, "Note moved to Trash.");
  }
}

static void MdApp.begin_session_action(MdApp state) {
  Symbol action = state.session_action;
  if (!action || state.session_wait_frame || state.file.busy()) return;
  if (action == <remove>) {
    if (!state.active_session || !state.active_session.version[0]) MdApp.after_remove(state);
    else {
      state.session_phase = <removing>;
      state.session_op = md_session_remove(state.active_session.id, state.active_session.version);
    }
    return;
  }
  if (state.session_needs_checkpoint()) {
    MdApp.write_checkpoint(state, true);
    return;
  }
  if (action == <trash>) {
    bool current = MdApp.current_file_is(state, state.target_location, state.target_name);
    FileVersion expected = current ? state.file.version : NULL;
    MdTrash trash = state.notes.trash;
    if (trash.start_move(String.new(state.target_location), String.new(state.target_name), expected))
      state.session_phase = <trash-op>;
    else MdApp.session_error(state, trash.error ? trash.error : "Could not move that note to Trash.");
    return;
  }
  if (action == <exit>) {
    state.session_action = 0;
    state.answer_exit(<accept>);
  } else MdApp.stage_target(state);
}

static void MdApp.finish_catalog(MdApp state, int status) {
  if (status == MD_SESSION_OK) {
    state.sessions = session_catalog(state.session_op);
    state.notes.paused_dirty = md_paused_dirty;
    state.notes.paused_user = state;
    state.notes.can_trash = true;
    state.file.protect_save = true;
    if (state.sessions && !state.notes.ios) state.notes.open = true;
  } else {
    state.sessions_enabled = false;
    state.file.message(<warning>, state.touch ? "Draft storage unavailable" :
      "Session storage is unavailable. Save changes before switching notes.");
  }
  md_session_close(state.session_op); state.session_op = NULL;
  state.session_phase = 0;
  if (state.startup_session) {
    for (MdSession slot = state.sessions; slot; slot = slot.next) {
      if (slot.damaged || state.notes.trash.contains_file(slot.location, slot.name) ||
          strcmp(slot.id, state.startup_session) ||
          (state.startup_file && (!slot.name || strcmp(slot.name, state.startup_file)))) continue;
      state.session_target(<open>, NULL, NULL, slot);
      break;
    }
    // An explicit desktop resume must never select an unrelated dirty draft.
    bool resume = !md_browser() && !state.startup_file;
    free(state.startup_session); state.startup_session = NULL;
    if (resume) return;
    if (state.session_action) {
      free(state.startup_file); state.startup_file = NULL;
      return;
    }
  }
  if (state.startup_file) {
    String name = String.new(state.startup_file);
    if (state.sessions_enabled) {
      if (md_browser())
        state.session_target(<open>, state.file.directory.text(), name, NULL);
      else {
        Path path = Path.absolute(name);
        state.session_target(<open>, path.dirname(), path.basename(), NULL);
      }
    } else state.file.open_initial(name);
    free(state.startup_file); state.startup_file = NULL;
  } else if (state.sessions && !state.open_welcome) {
    MdSession chosen = NULL;
    for (MdSession slot = state.sessions; slot; slot = slot.next) {
      if (slot.damaged || state.notes.trash.contains_file(slot.location, slot.name)) continue;
      if (!chosen || slot.dirty) chosen = slot;
      if (slot.dirty) break;
    }
    if (chosen) state.session_target(<open>, NULL, NULL, chosen);
  }
}

static void MdApp.poll_sessions(MdApp state) {
  Symbol phase = state.session_phase;
  if (phase == <ready> || phase == <trash-op>) return;
  if (!phase) {
    if (state.file.phase == <intent>) MdApp.write_checkpoint(state, false);
    else MdApp.begin_session_action(state);
    return;
  }
  if (phase == <load-file> || phase == <original>) {
    MdFile file = state.staged_file;
    file.tick();
    if (file.busy()) return;
    MdEditor editor = MdEditor.new();
    state.staged_editor = editor;
    if (phase == <original>) {
      bool restored = false;
      try {
        restored = session_restore(state.session_op, state.target_session, file, editor,
          &state.restore_scroll);
      } catch %(*): { restored = false; }
      md_session_close(state.session_op); state.session_op = NULL;
      if (!restored) {
        MdApp.session_error(state, "Could not restore that note's checkpoint. Your current note was kept.");
        return;
      }
    } else if (file.dialog) {
      const char *status = file.status && *file.status ? file.status : "Could not open that note.";
      String message = String.new(status);
      MdApp.session_error(state, message);
      return;
    }
    state.session_phase = <ready>;
    return;
  }
  int status = md_session_status(state.session_op);
  if (status == MD_SESSION_PENDING) return;
  if (phase == <catalog>) { MdApp.finish_catalog(state, status); return; }
  if (status == MD_SESSION_CONFLICT && phase == <checkpoint> && !state.checkpoint_forked) {
    md_session_close(state.session_op); state.session_op = NULL;
    state.active_session = NULL;
    state.checkpoint_forked = true;
    MdApp.write_checkpoint(state, state.session_action != 0);
    return;
  }
  if (status != MD_SESSION_OK) {
    if (status == MD_SESSION_UNCERTAIN && phase == <checkpoint>)
      memcpy(state.active_session.version, md_session_version(state.session_op), 33);
    MdApp.session_error(state, status == MD_SESSION_CONFLICT ?
      "This draft changed in another window. Your current note was kept." :
      "Could not store or read the editing session. Your current note was kept.");
    return;
  }
  if (phase == <reading>) {
    MdSession slot = state.target_session;
    size_t size;
    const unsigned char *metadata = md_session_metadata(state.session_op, &size);
    if (!slot.describe(metadata, size)) {
      MdApp.session_error(state, "The session record is unreadable. Your current note was kept.");
      return;
    }
    memcpy(slot.version, md_session_version(state.session_op), 33);
    state.staged_file = MdFile.new(state.file.text.capacity, NULL);
    state.staged_file.directory.set(state.file.directory.text());
    MdApp.open_staged_file(state, String.new(slot.location), String.new(slot.name));
    state.session_phase = <original>;
    return;
  }
  if (phase == <checkpoint>) {
    MdSession slot = state.active_session;
    memcpy(slot.version, md_session_version(state.session_op), 33);
    const char *location = state.file.store ? state.file.store.location : state.file.location;
    free(slot.location); slot.location = location ? strdup(location) : NULL;
    free(slot.name); slot.name = state.file.name ? strdup(state.file.name) : NULL;
    slot.dirty = state.file.dirty();
    state.checkpoint_view = state.submitted_view;
    state.checkpoint_save = state.submitted_save;
    if (state.file.status_kind == <draft-warn>) state.file.message(0, NULL);
    state.checkpoint_forked = false;
    if (state.checkpointing_save && state.file.phase == <intent>) state.file.submit_save();
  }
  md_session_close(state.session_op); state.session_op = NULL;
  state.session_phase = 0;
  if (phase == <removing>) MdApp.after_remove(state);
  else MdApp.begin_session_action(state);
}

static void MdApp.install_session(MdApp state) {
  if (state.session_phase != <ready>) return;
  if (state.visit_count && !state.file.name && state.active_session && !state.active_session.name)
    memcpy(state.visits[state.visit_at].draft, state.active_session.id, 33);
  state.file.close();
  state.editor.close();
  state.file = state.staged_file; state.staged_file = NULL;
  // A draft can predate a successful save when checkpoint storage failed.
  // Surface the existing Save As path before the draft looks like the file.
  if (md_browser() && state.file.resume_version && state.file.version)
    state.file.dialog = <conflict>;
  state.file.protect_save = true;
  state.proof.reset();
  state.editor = state.staged_editor; state.staged_editor = NULL;
  state.active_session = state.target_session; state.target_session = NULL;
  state.file.replaced = false;
  state.notice_revision = state.file.status_revision;
  state.notice_until = 0;
  state.open_welcome = false;
  state.session_scroll = state.restore_scroll;
  state.checkpoint_view = state.observed_view = session_view(state.editor, state.session_scroll);
  state.checkpoint_save = state.file.save_revision;
  state.checkpoint_due = state.checkpoint_first = 0;
  state.session_phase = state.session_action = 0;
  if (!md_home_screen()) state.editor.request_focus();
}

static void MdApp.schedule_checkpoint(MdApp state, Ui ui, double now) {
  state.session_scroll = state.editor.checkpoint_scroll();
  MdSessionView view = session_view(state.editor, state.session_scroll);
  if (!session_same_view(view, state.observed_view)) {
    state.observed_view = view;
    state.checkpoint_failed = false;
    state.checkpoint_due = now + .35;
    if (!state.checkpoint_first) state.checkpoint_first = now;
  }
  if (state.session_wait_frame) {
    state.session_wait_frame = false;
    ui.request_redraw();
  }
  if (state.session_phase || state.session_action) { ui.request_wakeup(.02); return; }
  if (state.file.busy() || state.file.dialog || state.checkpoint_failed ||
      !state.session_needs_checkpoint() ||
      (!session_small(state.editor) && state.checkpoint_save == state.file.save_revision)) return;
  double due = state.checkpoint_due;
  if (state.checkpoint_first) due = fmin(due, state.checkpoint_first + 2);
  if (now < due) ui.request_wakeup(due - now);
  else {
    MdApp.write_checkpoint(state, false);
    ui.request_wakeup(.02);
  }
}

bool MdApp.has_modified(MdApp state) {
  if (state.file.dirty()) return true;
  for (MdSession slot = state.sessions; slot; slot = slot.next)
    if (slot != state.active_session && slot.dirty &&
        !state.notes.trash.contains_file(slot.location, slot.name)) return true;
  return false;
}

static void MdApp.draw_modified_files(MdApp state, Ui ui, bool disabled) {
  bool active_dirty = state.file.dirty();
  state.notes.modified_last = (cui_rect){0};
  ui.disabled (disabled)
  ui.column (id: "modified-file-list", width: fill, pad: MD_NAV_PAD, gap: 0) {
    MdNotes pane = state.notes;
    if (active_dirty && !state.active_session) {
      String label = String.new(state.file.name ? state.file.name : "Untitled");
      cui_id id = ui.make_id("current-draft");
      bool selected = pane.mark_row(id, true, false);
      ui.item (row, selected: selected) {
        md_row_background(ui, selected);
        pane.label(ui, label, CUI_ICON_FILE_TEXT, true, false, false, selected ? ui.theme_get().control_sm + 4 : 8, true);
        if (row.clicked) pane.requested = id;
        if (selected) ui.row (width: fill, height: fill, justify: end, align: center, pad_right: 4)
          if (pane.row_tool(ui, CUI_ICON_X, "Close note", false, false)) state.command(<close>);
      }
      state.notes.modified_last = ui.last_rect();
    }
    for (MdSession slot = state.sessions; slot; slot = slot.next) {
      bool active = slot == state.active_session;
      if (!(active ? active_dirty : slot.dirty) ||
          state.notes.trash.contains_file(slot.location, slot.name)) continue;
      const char *name = active ? state.file.name : slot.name;
      const char *location = active ? state.file.location : slot.location;
      String label = String.new(slot.damaged ? "Unreadable draft" : (name ? name : "Untitled"));
      ui.id (String.new(slot.id)) {
        cui_id id = ui.make_id("modified-row");
        cui_rect rect = ui.get_rect(id);
        bool hovered = md_hovered(ui, rect);
        bool tools = pane.mark_row(id, active, false);
        if (location && hovered) pane.set_hint(String.new(location));
        ui.box (id: "modified-row", width: fill)
        ui.item (row, selected: tools) {
          md_row_background(ui, tools);
          pane.label(ui, label, CUI_ICON_FILE_TEXT, active,
            false, false, tools ? ((name && location ? 2 : 0) + active) * ui.theme_get().control_sm + 4 : 8, true);
          pane.modified_last = rect;
          if (row.clicked) {
            pane.requested = id;
            if (!active) state.session_target(<open>, NULL, NULL, slot);
          }
          if (tools)
            ui.row (width: fill, height: fill, justify: end, align: center, pad_right: 4) {
              if (name && location) {
                pane.draw_bookmark(ui, location, name);
                pane.draw_trash_button(ui, location, name);
              }
              if (active && pane.row_tool(ui, CUI_ICON_X, "Close note", false, false))
                state.command(<close>);
            }
        }
      }
    }
  }
  state.notes.modified_list = ui.get_rect(ui.make_id("modified-file-list"));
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
  state.notes.naming_base = false;
  if (!state.notes.naming) return;
  state.notes.naming = false;
  if (state.file.status_kind == <error> && !state.file.dialog) state.file.message(0, NULL);
}

static bool md_same_location(const char *left, const char *right) =>
  left == right || (left && right && !strcmp(left, right));

static void MdApp.record_visit(MdApp state) {
  if (state.pending_visit || state.session_action || state.session_phase == <catalog> ||
      state.file.busy() || state.file.dialog) return;
  MdNotes pane = state.notes;
  MdNoteTree *tree = pane.tree();
  const char *root = tree.pending_folder ? tree.pending_folder : tree.root ? tree.root.path : NULL;
  const char *pin_base = pane.browsing_pin() ? tree.base
    : pane.view == MD_VIEW_PIN_DOCUMENT ? pane.pin_document_folder : NULL;
  const char *location = state.file.name ? (state.file.store ? state.file.store.location : state.file.location) : NULL;
  const char *draft = !state.file.name && state.active_session ? state.active_session.id : "";
  if (state.visit_count) {
    MdVisit *current = &state.visits[state.visit_at];
    if (current->view == pane.view && (!current->root || md_same_location(current->root, root)) &&
        md_same_location(current->pin_base, pin_base) && md_same_location(current->location, location) &&
        md_same_location(current->name, state.file.name)) {
      if (root && !current->root) current->root = strdup(root);
      if (*draft) memcpy(current->draft, draft, 33);
      return;
    }
    for (int i = state.visit_at + 1; i < state.visit_count; i++)
      _clear_visit(state.visits[i]);
    state.visit_count = state.visit_at + 1;
  }
  if (state.visit_count == MD_NAV_HISTORY) {
    _clear_visit(state.visits[0]);
    memmove(state.visits, state.visits + 1, (MD_NAV_HISTORY - 1) * sizeof(MdVisit));
    state.visit_count--;
  }
  state.visit_at = state.visit_count++;
  MdVisit *visit = &state.visits[state.visit_at];
  *visit = (MdVisit){.view = pane.view, .root = root ? strdup(root) : NULL,
    .pin_base = pin_base ? strdup(pin_base) : NULL, .location = location ? strdup(location) : NULL,
    .name = state.file.name ? strdup(state.file.name) : NULL};
  if (*draft) memcpy(visit.draft, draft, 33);
}

static int MdApp.visit_in_direction(MdApp state, int direction) {
  for (int i = state.visit_at + direction; i >= 0 && i < state.visit_count; i += direction) {
    MdVisit *visit = &state.visits[i];
    if (!state.notes.trash.contains_file(visit.location, visit.name)) return i;
  }
  return -1;
}

static void MdApp.finish_visit(MdApp state) {
  if (!state.pending_visit || state.session_action || state.file.busy() || state.file.dialog) return;
  int index = state.pending_visit - 1;
  state.pending_visit = 0;
  MdVisit *visit = &state.visits[index];
  if (visit.name ? !MdApp.current_file_is(state, visit.location, visit.name) : state.file.name != NULL)
    return;
  state.visit_at = index;
  MdNotes pane = state.notes;
  if ((visit.pin_base && pane.pins.loaded && !pane.pins.has_pin(visit.pin_base,
        visit.view == MD_VIEW_PIN_DOCUMENT ? visit.name : "")) ||
      (visit.view == MD_VIEW_MODIFIED && !state.has_modified())) {
    free(visit.pin_base); visit.pin_base = NULL;
    visit.view = MD_VIEW_NOTES;
  }
  pane.clear_document_pin();
  pane.view = visit.view;
  pane.follow_document = true;
  pane.target = 0;
  if (visit.view == MD_VIEW_PIN_DOCUMENT && visit.pin_base && visit.name) {
    pane.pin_document_folder = strdup(visit.pin_base);
    pane.pin_document_name = strdup(visit.name);
  } else if (visit.view == MD_VIEW_PIN_FOLDER && visit.pin_base &&
      !md_same_location(pane.pinned_folder.base, visit.pin_base)) {
    pane.close_pinned_folder();
    pane.pinned_folder.base = strdup(visit.pin_base);
  }
  MdNoteTree *tree = pane.tree();
  if (visit.root && (!tree.root || strcmp(tree.root.path, visit.root)))
    pane.reroot(String.new(visit.root), NULL);
}

static void MdApp.step_visit(MdApp state, int direction) {
  int index = state.visit_in_direction(direction);
  if (index < 0) return;
  MdApp.stop_naming(state);
  state.pending_visit = index + 1;
  MdVisit *visit = &state.visits[index];
  MdSession draft = NULL;
  if (!visit.name && visit.draft[0])
    for (MdSession slot = state.sessions; slot; slot = slot.next)
      if (!slot.name && !strcmp(slot.id, visit.draft)) { draft = slot; break; }
  if (state.sessions_enabled) {
    if (visit.name || draft)
      state.session_target(<open>, String.new(visit.location), String.new(visit.name), draft);
    else if (state.file.name || state.active_session)
      state.session_target(<new>, NULL, NULL, NULL);
  } else if (visit.name && !MdApp.current_file_is(state, visit.location, visit.name))
    state.file.open_note(String.new(visit.location), String.new(visit.name));
  else if (!visit.name && state.file.name) state.file.command(<new>);
  state.finish_visit();
}

// The web editor starts at the document toolbar. Keep the clipboard,
// contextual Edit commands and Settings shortcut without drawing a menu bar.
static bool MdApp.settings_requested(MdApp state, Ui ui) {
  AppMenu menu = state.menu;
  if (!menu) return false;
  if (!md_browser()) return menu.draw();
  if (!menu.context_open) {
    menu.available = x2cui_menu_available(menu);
    menu.available_target = ui.focused_id();
  }
  menu.context_open = false;
  bool requested = menu.settings;
  menu.settings = false;
  return requested || ui.shortcut(CUI_MOD_PRIMARY, CUI_KEY_COMMA);
}

void MdApp.draw(MdApp state, Ui ui) {
  if (state.touch) {
    // Keep document metrics independent of the size of touch targets.
    cui_theme *theme = ui.theme_get();
    // The embedded guide can be narrower than the phone. Reserve space for
    // Save, seven tools, gaps and padding even before the first edit.
    float fit = fmaxf(26, floorf((ui.viewport_size().x - 82) / 7));
    theme.control_sm = fminf(state.control_size, fit);
    theme.control_md = fminf(state.control_size == 40 ? 42 : state.control_size == 26 ? 32 : 36, fit + 2);
  }
  state.poll();
  bool opening = state.session_phase == <ready>;
  state.install_session();
  state.finish_visit();
  if (state.settings_requested(ui) && !state.file.dialog && !state.notes.picker)
    state.editor.open_settings();
  // The preceding canvas must finish before its editor is released.
  bool replaced = state.file.replaced;
  if (replaced) {
    MdEditor replacement = MdEditor.new();
    state.editor.close();
    state.proof.reset();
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
  if (opening || replaced) {
    state.notes.follow_document = true;
    state.notes.reload_target = 0;
  }
  bool navigation = state.notes.open;
  if (navigation && !state.notes.library.root) MdApp.set_notes_root(state);
  state.notes.tick();
  if (state.notes.naming_base && state.notes.view == MD_VIEW_NOTES && state.notes.at_base()) {
    state.notes.naming_base = false;
    state.command(<new-note>);
  }
  if (state.notes.pins.tick()) ui.request_redraw();
  if (state.notes.pins.op || state.notes.trash.action) ui.request_wakeup(0.02);
  if (state.notes.tree().root && !state.file.busy() && state.file.location)
    state.notes.ensure_listed(state.file.location, state.file.name);
  if (state.notes.naming) state.editor.ownership(false);
  if (navigation) {
    float available = fmaxf(0, ui.viewport_size().x - 1);
    float min_rail = 180, min_editor = 560;
    if (state.touch || state.notes.ios) {
      // Leave room to drag the divider even on a narrow screen.
      min_editor = fminf(144, fmaxf(0, available - 170));
      // On phones keep all five touch targets and reclaim the gaps for text.
      bool tight = md_browser() && available < 480;
      float tools = 5 * ui.theme_get().control_sm;
      min_rail = fminf(tight ? fmaxf(160, tools + 10) : fmaxf(180, tools + 20),
                       fmaxf(0, available - min_editor - 16));
    } else if (available < min_rail + min_editor) {
      min_rail = available * 180 / 740;
      min_editor = available - min_rail;
    }
    ui.split_begin("notes-split", state.notes.ratio,
      (cui_split_opts){.min_first = min_rail, .min_second = min_editor,
        .width = CUI_FILL, .height = CUI_FILL});
    float rail_width = fmaxf(min_rail, fminf(available - min_editor, available * state.notes.ratio));
    // Mark the divider even when there is no pointer to hover over it.
    ui.row (width: fill, height: fill, gap: 0) {
      MdApp.draw_navigation(state, ui, rail_width - 4);
      ui.column (width: 4, height: fill, bg: surface, justify: center) {
        ui.box (width: 4, height: 32, radius: 2, bg: text_muted) { }
      }
    }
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
  if (action == <trash-note>) {
    if (state.sessions_enabled && !state.notes.trash.action)
      state.session_target(<trash>, String.new(state.notes.trash_location),
        String.new(state.notes.trash_name), NULL);
    free(state.notes.trash_location); state.notes.trash_location = NULL;
    free(state.notes.trash_name); state.notes.trash_name = NULL;
  } else if (action == <restore>) {
    state.notes.trash.start_restore(state.notes.restore_id);
  } else if (action == <folder>) state.notes.picker = true;
  else if (action == <hide>) state.command(<notes>);
  else if (action == <back>) state.step_visit(-1);
  else if (action == <forward>) state.step_visit(1);
  else if (action == <dismiss>) MdApp.stop_naming(state);
  else if (action == <refresh>) {
    state.notes.reload_target = state.notes.target;
    state.reload_notes();
  }
  else if (action) state.command(action);
  if (action) ui.request_redraw();
  if (state.notes.selected_name) {
    md_native_action("document.open");
    if (state.sessions_enabled)
      state.session_target(<open>, String.new(state.notes.selected_location), String.new(state.notes.selected_name), NULL);
    else state.file.open_note(String.new(state.notes.selected_location), String.new(state.notes.selected_name));
    state.poll();
    if (state.file.dialog) state.editor.ownership(false);
    free(state.notes.selected_location); state.notes.selected_location = NULL;
    free(state.notes.selected_name); state.notes.selected_name = NULL;
    ui.request_redraw();
  }
  if (navigation != state.notes.open) ui.request_redraw();
  // The resumed editor gets its paper focus ID during the first layout.
  if (replaced || (opening && md_home_screen()) || (state.resume_focus && !state.session_phase &&
      !state.session_action && !state.file.busy())) {
    state.editor.request_focus();
    state.resume_focus = false;
  }
  cui_rect file_field = state.draw_file_dialog(ui);
  state.notes.draw_picker(ui);
  state.record_visit();
  if (state.file.replaced || state.result.changed) ui.request_redraw();
  if (state.file.busy() || state.example_operation || state.style_operation || state.proof.settings.op) ui.request_wakeup(0.02);
  if (state.sessions_enabled) state.schedule_checkpoint(ui, now);
  if (state.window) {
    state.publish_title();
    if (md_browser()) {
      bool editing = !state.editor.dialog_open()
        && !state.menu.presenting() && !state.session_action;
      cui_rect paper = state.editor.viewport;
      paper.y += state.editor.toolbar_height;
      paper.h -= state.editor.toolbar_height + 32;
      if (state.file.dialog) md_mobile_frame(ui, file_field, 0, (cui_rect){0});
      else if (state.notes.naming) md_mobile_frame(ui, state.notes.name_field, 0, (cui_rect){0});
      else {
        cui_rect picker = state.notes.collection_viewport;
        float divider = navigation && picker.h > 0 ? picker.y + picker.h + MD_COLLECTION_PAD : 0;
        cui_rect grips = state.notes.pin_grip;
        grips.y = fmaxf(picker.y, state.notes.first_pin.y);
        grips.h = divider ? fmaxf(0, picker.y + picker.h - grips.y) : 0;
        md_mobile_frame(ui, editing ? paper : (cui_rect){0}, divider, grips);
      }
    }
  }
  if (state.exit) state.exit.set_unsaved(state.exit_pending_changes());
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
  if (state.session_action) return "Switching notes…";
  if (file.dialog == <error> || file.dialog == <conflict> || file.status_kind == <error>)
    return String.new(file.status);
  if (file.status_kind == <warning> || file.status_kind == <draft-warn>) return String.new(file.status);
  if (md_browser() && !state.touch && file.dirty() && (!state.sessions_enabled ||
      (state.session_needs_checkpoint() && !session_small(state.editor)))) return "Save manually";
  if (state.style_warning)
    return "Styles could not be loaded. Saving a style replaces the unreadable catalog.";
  if (state.proof.automatic && state.proof.coedit.mode == <inspect>) {
    if (state.proof.coedit.job) return "Reviewing locally…";
    if (state.proof.coedit.status == <offline>) return "Ollama unavailable";
  }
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

static bool MdApp.pinned_document_open(MdApp state) {
  MdNotes pane = state.notes;
  MdFile file = state.file;
  const char *folder = file.store ? file.store.location : file.location;
  if (!folder || !file.name || !pane.pin_document_folder || !pane.pin_document_name ||
      strcmp(file.name, pane.pin_document_name)) return false;
  if (!strcmp(folder, pane.pin_document_folder)) return true;
  return !strcmp(folder, session_location(String.new(pane.pin_document_folder)));
}

static void MdApp.draw_rail_sections(MdApp state, Ui ui, float toolbar_height, bool modified, bool disabled) {
  MdNotes pane = state.notes;
  if (pane.collections_hidden) {
    state.draw_collections(ui, modified, disabled);
    state.draw_sidebar_body(ui, disabled);
    return;
  }
  float total = ui.viewport_size().y - toolbar_height - 32;
  float available = fmaxf(2, total - 1);
  float contents = (MD_VIEW_PIN_FOLDER + pane.visible_pin_count()) * ui.theme_get().control_sm + 2 * MD_COLLECTION_PAD;
  float min_picker = fminf(ui.theme_get().control_sm + 2 * MD_COLLECTION_PAD, available / 2);
  float min_body = fmaxf(fminf(96, available / 2), available - contents);
  float full = available - min_body;

  // Zero means the picker follows its content as rows are added or removed.
  if (pane.collection_height_limit >= contents - 1) pane.collection_height_limit = 0;
  float height = pane.collection_height_limit > 0 ? fminf(full, pane.collection_height_limit) : full;
  float ratio = fmaxf(min_picker, height) / available;
  float before = ratio;
  ui.split_begin("collection-split", ratio, (cui_split_opts){.vertical = true,
    .min_first = min_picker, .min_second = min_body, .width = CUI_FILL, .height = CUI_FILL});
  if (ratio != before) {
    float dragged = fminf(full, fmaxf(min_picker, ratio * total));
    pane.collection_height_limit = dragged >= full - MD_COLLECTION_PAD ? 0 : dragged;
  }
  state.draw_collections(ui, modified, disabled);
  ui.split_next();
  state.draw_sidebar_body(ui, disabled);
  ui.split_end();
}

// Put the sidebar toggle under the opening tap on touch-primary devices.
static void md_rail_toggle(Ui ui, MdNotes pane, bool sidebar) {
  if (sidebar) {
    if (md_app_tool(ui, CUI_ICON_PANEL_LEFT, "Hide sidebar", false, false)) pane.action = <hide>;
    pane.toggle_control = ui.last_rect();
  } else {
    if (md_app_tool(ui, CUI_ICON_MENU, "Show or hide collections", !pane.collections_hidden, false)) {
      pane.collections_hidden = !pane.collections_hidden;
      ui.request_redraw();
    }
    pane.collections_control = ui.last_rect();
  }
}

// The sidebar header shares the editor command bar's height and bottom rule. Its footer
// matches the editor's status bar and names what the hovered control does.
static void MdApp.draw_navigation(MdApp state, Ui ui, float width) {
  MdNotes pane = state.notes;
  float height = state.editor.toolbar_height ? state.editor.toolbar_height : 42;
  if (state.editor.stacked_tools) height = ui.theme_get().control_sm > 30 ? 50 : 42;
  // A note the sidebar is opening shows no dialog, so the sidebar stays undimmed.
  bool busy = state.file.busy() && !state.file.staged;
  bool disabled = (state.file.dialog && !state.file.staged) || pane.picker ||
    state.editor.dialog_open() || state.session_action != 0 ||
    (pane.trash.ready && pane.trash.action != 0);
  bool modified = state.has_modified();
  if (pane.pinned_folder.base && pane.pins.loaded &&
      !pane.pins.has_pin(pane.pinned_folder.base, "")) {
    if (pane.browsing_pin()) pane.view = MD_VIEW_NOTES;
    pane.close_pinned_folder();
  }
  if (pane.view == MD_VIEW_PIN_DOCUMENT &&
      (pane.trash.contains_file(pane.pin_document_folder, pane.pin_document_name) ||
        (pane.pins.loaded && !pane.pins.has_pin(pane.pin_document_folder, pane.pin_document_name)) ||
        (!state.session_action && !state.file.busy() && !state.pinned_document_open()))) {
    pane.clear_document_pin();
    pane.view = MD_VIEW_NOTES;
  }
  if (pane.view == MD_VIEW_MODIFIED && !modified) pane.view = MD_VIEW_NOTES;
  pane.hint[0] = 0;
  pane.requested = pane.document_row = pane.collection_row = pane.fallback_row = 0;
  pane.target_drawn = false;
  pane.open_font = md_style_font_faces(ui, &state.editor.fonts, md_style_font_index("public-sans")).strong;
  pane.path_control = pane.new_control = pane.bookmark_control =
    pane.trash_control = pane.restore_control = (cui_rect){0};
  ui.id ("notes-rail")
  ui.column (width: fill, height: fill, gap: 0, bg: surface,
      max_width: width) {
    bool tight = state.touch && md_browser() && width < 5 * ui.theme_get().control_sm + 16;
    ui.column (id: "rail-toolbar", width: fill, height: height, bg: surface, gap: 0) {
      ui.disabled (disabled)
      ui.row (width: fill, height: height > 50 ? 36 : height - 1,
          pad_left: tight ? 3 : 6, pad_right: tight ? 3 : 6, gap: tight ? 0 : 2) {
        md_rail_toggle(ui, pane, state.touch);
        if (md_app_tool(ui, CUI_ICON_ARROW_LEFT, "Back", false, state.visit_in_direction(-1) < 0))
          pane.action = <back>;
        pane.back_control = ui.last_rect();
        if (md_app_tool(ui, CUI_ICON_ARROW_RIGHT, "Forward", false, state.visit_in_direction(1) < 0))
          pane.action = <forward>;
        pane.forward_control = ui.last_rect();
        if (md_app_tool(ui, CUI_ICON_REFRESH_CW, "Reload notes", false, !pane.library.root))
          pane.action = <refresh>;
        pane.reload_control = ui.last_rect();
        ui.spacer();
        pane.open_control = (cui_rect){0};
        if (!md_browser() && pane.view == MD_VIEW_NOTES) {
          if (md_app_tool(ui, CUI_ICON_FOLDER_OPEN, "Open folder…", false, false)) pane.action = <folder>;
          pane.open_control = ui.last_rect();
        }
        md_rail_toggle(ui, pane, !state.touch);
      }
      if (height > 42) ui.spacer();
      ui.box (width: fill, height: 1, bg: border_subtle) { }
    }
    pane.header_rect = ui.get_rect(ui.make_id("rail-toolbar"));
    MdApp.draw_rail_sections(state, ui, height, modified, disabled || busy);
    pane.finish_selection(ui);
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

static void MdApp.draw_collections(MdApp state, Ui ui, bool modified, bool disabled) {
  MdNotes pane = state.notes;
  pane.first_pin = (cui_rect){0};
  pane.selected_pin = (cui_rect){0};
  pane.collection_viewport = (cui_rect){0};
  memset(pane.view_controls, 0, sizeof pane.view_controls);
  if (pane.collections_hidden) { pane.drag_pin = 0; return; }
  String labels[] = {"Notes", "Modified", "Archived", "Trash"};
  String icons[] = {CUI_ICON_HOUSE, CUI_ICON_PENCIL, CUI_ICON_ARCHIVE, CUI_ICON_TRASH_2};
  bool enabled[] = {true, modified, false, pane.trash.entries != NULL};
  ui.box (width: fill, height: fill, pad_y: MD_COLLECTION_PAD) {
    cui_rect viewport = ui.get_rect(ui.make_id("collection-picker"));
    pane.collection_viewport = viewport;
    ui.scroll (id: "collection-picker", width: fill, height: fill) {
      ui.column (width: fill, pad_left: MD_NAV_PAD, pad_right: MD_NAV_PAD, gap: 0) {
        for (int i = 0; i < MD_VIEW_PIN_FOLDER; i++) {
          bool inactive = disabled || !enabled[i];
          ui.id (labels[i])
          ui.disabled (inactive) {
            cui_rect rect = ui.get_rect(ui.make_id("collection-row"));
            cui_id id = ui.make_id("collection-target");
            bool selected = pane.mark_row(id, false, pane.view == i);
            ui.box (id: "collection-row", width: fill, opacity: inactive ? .48f : 1)
            ui.item (row, selected: selected) {
              md_row_background(ui, selected);
              pane.label(ui, labels[i], icons[i], false, pane.view == i, false,
                selected && i == MD_VIEW_NOTES ? ui.theme_get().control_sm + 4 : 8, false);
              if (row.clicked) {
                if (pane.view != i) MdApp.stop_naming(state);
                pane.requested = id;
                pane.view = i;
                if (i == MD_VIEW_NOTES) {
                  if (!pane.at_base()) MdApp.stop_naming(state);
                  pane.go_base();
                }
                ui.request_redraw();
              }
              pane.view_controls[i] = rect;
              if (i == MD_VIEW_NOTES && selected)
                ui.row (width: fill, height: fill, justify: end, align: center, pad_right: 4) {
                  bool unavailable = !pane.library.root || (pane.at_base() &&
                    pane.view == MD_VIEW_NOTES && pane.library.root.error);
                  pane.new_control = pane.draw_new_note(ui, <new-base>, "New note in Notes", unavailable);
                }
            }
          }
        }
        ui.disabled (disabled)
          if (pane.draw_pins(ui, viewport,
              state.file.location, state.file.name, state.file.dirty()))
            MdApp.stop_naming(state);
      }
    }
  }
}

static void MdApp.draw_outline(MdApp state, Ui ui, bool disabled) {
  MdNotes pane = state.notes;
  ui.disabled (disabled) {
    if (!state.pinned_document_open() || !state.editor.buffer.text) {
      ui.box (width: fill, pad_left: MD_NAV_TITLE_PAD, pad_top: MD_NAV_PAD) ui.muted("Opening note…");
    } else {
      Block outline = state.editor.outline();
      if (!outline.length) {
        ui.box (width: fill, pad_left: MD_NAV_TITLE_PAD, pad_top: MD_NAV_PAD) ui.muted("No headings");
      } else {
        const MdHeading *entries = outline.bytes;
        const char *text = state.editor.document.content.text;
        int first = 0, last = 0;
        ui.id (String.new(pane.pin_document_folder))
        ui.id (String.new(pane.pin_document_name)) {
          cui_virtual_list_begin(ui, "document-outline", outline.length, ui.theme_get().control_sm, CUI_FILL, &first, &last);
          for (int i = first; i < last; i++) {
            MdHeading entry = entries[i];
            String title = entry.length ? String.new_len(text + entry.start, entry.length) : "Untitled heading";
            ui.id (%"heading-$i")
            ui.box (width: fill, height: CUI_PX(ui.theme_get().control_sm),
                pad_left: MD_NAV_PAD, pad_right: MD_NAV_PAD, clip: true) {
              cui_id id = ui.make_id("heading-target");
              bool selected = pane.mark_row(id, false, false);
              ui.item (row, selected: selected) {
                md_row_background(ui, selected);
                ui.row (width: fill, height: CUI_PX(ui.theme_get().control_sm),
                    pad_left: MD_NOTES_INDENT * (1 + entry.level), pad_right: 8, align: center)
                  ui.box (id: "outline-row", width: fill)
                    ui.text(title, width: fill, nowrap: true, color: text_muted);
                if (row.clicked) { pane.requested = id; state.editor.scroll_to_heading(entry.start); }
              }
              if (!i) pane.outline_row = ui.get_rect(ui.make_id("outline-row"));
            }
          }
          cui_virtual_list_end(ui);
        }
      }
    }
  }
}

static void MdApp.draw_trash(MdApp state, Ui ui, bool disabled) {
  MdNotes pane = state.notes;
  ui.disabled (disabled)
  ui.column (width: fill, pad: MD_NAV_PAD, gap: 0) {
    if (!pane.trash.entries) ui.muted("Trash is empty.");
    for (MdSession item = pane.trash.entries; item; item = item.next) {
      ui.id (String.new(item.id)) {
        cui_id id = ui.make_id("trash-row");
        cui_rect rect = ui.get_rect(id);
        bool hovered = md_hovered(ui, rect);
        bool tools = pane.mark_row(id, false, false);
        if (hovered) pane.set_hint(String.new(item.location));
        ui.box (id: "trash-row", width: fill)
        ui.item (row, selected: tools) {
          md_row_background(ui, tools);
          if (row.clicked) pane.requested = id;
          pane.label(ui, String.new(item.name), CUI_ICON_FILE_TEXT,
            false, false, false, tools ? ui.theme_get().control_sm + 4 : 8, false);
          pane.first_note = rect;
          if (tools) ui.row (width: fill, height: fill, justify: end, align: center, pad_right: 4) {
            if (pane.row_tool(ui, CUI_ICON_ROTATE_CCW, "Restore note", false, false)) {
              memcpy(pane.restore_id, item.id, sizeof pane.restore_id);
              pane.action = <restore>;
            }
            pane.restore_control = ui.last_rect();
          }
        }
      }
    }
  }
}

static void MdApp.draw_sidebar_body(MdApp state, Ui ui, bool disabled) {
  MdNotes pane = state.notes;
  int view = pane.view;
  bool folder = view == MD_VIEW_NOTES || pane.browsing_pin();
  pane.modified_list = (cui_rect){0};
  pane.section_title = (cui_rect){0};
  pane.first_note = pane.outline_row = (cui_rect){0};
  if (view == MD_VIEW_PIN_DOCUMENT) {
    pane.drawn_scroll = view;
    state.draw_outline(ui, disabled);
    return;
  }
  String region = view == MD_VIEW_NOTES ? "sidebar-notes"
    : view == MD_VIEW_MODIFIED ? "sidebar-modified"
    : view == MD_VIEW_TRASH ? "sidebar-trash" : "sidebar-pinned-folder";
  int scroll = view;
  ui.column (width: fill, height: fill, gap: 0) {
    if (folder && (view != MD_VIEW_NOTES || !pane.at_base()))
      pane.draw_breadcrumb(ui, disabled);
    else if (view == MD_VIEW_NOTES && pane.collections_hidden) {
      cui_id id = ui.make_id("notes-header");
      bool selected = pane.mark_row(id, false, true);
      ui.box (id: "section-title", width: fill, height: 34, pad_x: MD_NAV_PAD)
      ui.item (row, selected: selected) {
        md_row_background(ui, selected);
        pane.label(ui, "Notes", CUI_ICON_HOUSE, false, true, false, ui.theme_get().control_sm + 4, false);
        if (row.clicked) pane.requested = id;
        if (selected) ui.row (width: fill, height: fill, justify: end, align: center, pad_right: 4)
          pane.new_control = pane.draw_new_note(ui, <new-base>, "New note in Notes", !pane.library.root || pane.library.root.error);
      }
      pane.section_title = ui.get_rect(ui.make_id("section-title"));
    } else if (view == MD_VIEW_NOTES || view == MD_VIEW_MODIFIED) {
      cui_theme *theme = ui.theme_get();
      ui.row (width: fill, height: 34, pad_left: MD_NAV_TITLE_PAD, pad_right: MD_NAV_PAD, align: center)
        ui.box (id: "section-title", width: fill)
          ui.text(view == MD_VIEW_NOTES ? "Notes" : "Modified", font: medium, size: theme.text_sm);
      pane.section_title = ui.get_rect(ui.make_id("section-title"));
    }
    bool continuing = pane.drawn_scroll == scroll;
    bool restore = continuing && pane.restore_scroll;
    if (restore) ui.scroll_to(region, pane.scroll[scroll]);
    cui_rect viewport = ui.get_rect(ui.make_id(region));
    ui.scroll (id: region, width: fill, height: fill) {
      cui_rect content = ui.get_rect(ui.make_id("sidebar-content"));
      if (continuing && !restore && viewport.h && content.h)
        pane.scroll[scroll] = fmaxf(0, viewport.y - content.y);
      ui.column (id: "sidebar-content", width: fill, gap: 0) {
        if (folder)
          pane.draw_body(ui, state.file.location, state.file.name, state.file.dirty(),
            state.file.text.buffer, disabled);
        else if (view == MD_VIEW_TRASH) state.draw_trash(ui, disabled);
        else state.draw_modified_files(ui, disabled);
      }
    }
    // CUI measures the new viewport at the end of its first frame.
    pane.drawn_scroll = scroll;
    pane.restore_scroll = !continuing;
    if (pane.restore_scroll) ui.request_redraw();
  }
}

static void writing_section(Ui ui, void *data) {
  MdApp state = data;
  MdProof *p = &state.proof;
  if (!state.writing_settings) {
    if (state.touch) {
      ui.menu_label("Control size");
      // Reserve the large layout through this row. Shrinking the toolbar,
      // View and size buttons must not slide Writing checks under the tap.
      float side = ui.theme_get().control_sm;
      float reserve = 2 * (40 - side) + (side <= 30 ? 8 : 0);
      ui.row (width: fill, gap: 4, pad_top: reserve, pad_bottom: 6) {
        int sizes[] = {26, 30, 40};
        String labels[] = {"Small", "Default", "Large"};
        for (int i = 0; i < 3; i++) {
          if (ui.button(labels[i], size: sm, variant: ghost, width: fill,
              selected: state.control_size == sizes[i])) {
            state.control_size = md_control_size(sizes[i]);
            ui.request_redraw();
          }
        }
      }
    }
    if (!md_browser() && ui.menu_item("Auto-review this note with Ollama", icon: sparkles, checked: p.automatic)) {
      state.proof.toggle_auto(ui.time());
      ui.request_redraw();
    }
    if (ui.button("Writing checks", icon_right: chevron_right, width: fill, variant: ghost, size: sm)) {
      state.writing_settings = true;
      if (!state.word_filter) state.word_filter = TextField.new(MD_WORD_BYTES);
      state.word_filter.set("");
      ui.request_redraw();
    }
    return;
  }

  if (ui.button("Writing checks", icon: chevron_left, variant: ghost, size: sm)) {
    state.writing_settings = false;
    ui.request_redraw();
  }
  MdSpelling *s = &p.settings;
  bool busy = s.op || s.pending;
  Symbol action = 0;
  MdWord word = {0};
  ui.column (width: fill, pad_x: 8, gap: 6) {
    bool spelling = !s.spelling_off, repeats = !s.repeat_off;
    bool caps = s.checks & MD_CAPITAL, punctuation = s.checks & MD_PUNCTUATION;
    bool spaces = s.checks & MD_SPACES;
    ui.disabled (busy) {
      if (ui.checkbox("English spelling", spelling)) action = <spell>;
      if (ui.checkbox("Repeated words", repeats)) action = <repeats>;
      if (ui.checkbox("Capitalization", caps)) action = <capital>;
      if (ui.checkbox("Repeated punctuation", punctuation)) action = <punct>;
      if (ui.checkbox("Extra spaces", spaces)) action = <spaces>;
    }
    ui.separator();
    ui.text("Personal dictionary", size: ui.theme_get().text_sm, font: medium);
    if (s.pending && !s.op) {
      if (ui.button("Unsaved preferences · Retry", variant: ghost, size: sm)) action = <retry>;
    } else if (s.unreadable || !s.store)
      ui.text("Preferences unavailable", color: text_secondary);
    else if (!s.personal || !s.personal.length)
      ui.text("Add words from a spelling suggestion.", width: fill, color: text_secondary,
              size: ui.theme_get().text_sm);
    else {
      ui.input("filter-words", state.word_filter, width: fill, clearable: true, size: sm,
               placeholder: "Filter words");
      const char *filter = state.word_filter.buffer;
      MdWord lower = lower_word(filter, strlen(filter));
      ui.scroll (id: "personal-words", width: fill, height: 112, gap: 1) {
        const MdWord *words = s.personal.bytes;
        int shown = 0;
        for (int i = 0; i < s.personal.length; i++) {
          if (!strstr(words[i].text, lower.text)) continue;
          shown++;
          ui.id (String.new(words[i].text)) ui.row (width: fill, align: center) {
            ui.text(String.new(words[i].text), width: fill, nowrap: true);
            if (ui.button("Remove", size: sm, variant: ghost, disabled: busy)) {
              action = <forget>;
              word = words[i];
            }
          }
        }
        if (!shown) ui.text("No matching words", color: text_secondary);
      }
    }
  }
  if (action) {
    state.proof.settings.change(action, word);
    p.started = false;
    ui.request_redraw();
  }
}

static void MdApp.draw_notes(MdApp state, Ui ui) {
  TextField markdown = state.file.text;
  // File commands live in the sidebar, so the editor shows no File menu.
  MdFileMenu menu = {NULL, 0};
  state.options.file_menu = &menu;
  state.options.touch_tools = state.touch;
  state.options.save_enabled = state.file.dirty() && !state.file.busy();
  if (!state.editor.appearance_open) state.writing_settings = false;
  state.options.settings_section = (MdSettingsSection){writing_section, state, state.writing_settings};
  state.options.sidebar_toggle = !state.notes.open;
  bool disabled = state.options.disabled;
  state.options.disabled = disabled || state.session_action != 0;
  bool settings_open = state.editor.appearance_open;
  unsigned revision = state.editor.document.revision;
  state.proof.tick(state.editor, ui, ui.time(), state.options.disabled);
  MdReviewMenu review = state.proof.menu(state.editor);
  state.options.review_menu = &review;
  state.editor.edit_menu = state.menu;
  state.result = state.editor.draw(ui, "notes", markdown.buffer,
                                   markdown.capacity, state.options);
  state.options.review_menu = NULL;
  state.proof.finish(state.editor, ui, state.result);
  if (state.notes.view == MD_VIEW_PIN_DOCUMENT && revision != state.editor.document.revision)
    ui.request_redraw();
  if (state.restore_scroll > 0) {
    state.editor.scroll_to(ui, state.restore_scroll);
    state.restore_scroll = 0;
  }
  state.options.file_menu = NULL;
  state.options.settings_section = (MdSettingsSection){0};
  state.options.disabled = disabled;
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

static void MdApp.file_error_actions(MdApp state, Ui ui) {
  MdFile file = state.file;
  bool conflict = file.dialog == <conflict>;
  if (ui.button("Keep editing")) {
    state.close_note = false;
    state.save_checkpoint_failed = false;
    file.cancel();
  }
  if (conflict && ui.button("Save As")) file.choose(<save>);
  if (state.save_checkpoint_failed && ui.button("Save without recovery checkpoint"))
    state.save_without_checkpoint();
}

static cui_rect MdApp.draw_file_dialog(MdApp state, Ui ui) {
  MdFile file = state.file;
  cui_rect field = {0};
  Symbol dialog = file.dialog;
  if (!md_browser()) {
    state.draw_native_picker(ui);
    if (dialog == <open> || dialog == <save>) return field;
  }
  if (!dialog) return field;
  if ((dialog == <open> || dialog == <save>) && file.staged && file.busy()) return field;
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
        field = ui.last_rect();
        if (flags & CUI_SUBMITTED) state.select_file();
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
          state.select_file();
      }
    }
  } else if (dialog == <unsaved>) {
    ui.dialog ("Unsaved changes", open, width: 480) {
      ui.text("Save this document before continuing?");
      ui.dialog_footer () {
        if (ui.button("Cancel")) { state.close_note = false; file.cancel(); }
        if (ui.button("Discard")) {
          if (state.close_note) {
            state.close_note = false;
            file.cancel();
            state.session_target(<remove>, NULL, NULL, NULL);
          } else file.discard();
        }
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
      if (dialog == <conflict> && !file.resume_version) ui.text("Your document was kept. Use Save As to choose a destination.");
      if (state.notes.ios && state.save_checkpoint_failed) {
        ui.row (width: fill, wrap: true, gap: 8, justify: end) state.file_error_actions(ui);
      } else ui.dialog_footer () state.file_error_actions(ui);
    }
  }
  if (!open) {
    state.close_note = false;
    state.save_checkpoint_failed = false;
    file.cancel();
  }
  if (!file.dialog) state.editor.restore_focus();
  return field;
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
      if (kind == <open> && state.sessions_enabled) {
        file.cancel();
        state.session_target(<open>, path.dirname(), path.basename(), NULL);
      } else file.select_location(path.dirname(), path.basename());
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
  MdSession slot = state.active_session;
  const char *id = slot && slot.version[0] ? slot.id : "";
  if (state.published_title && !strcmp(state.published_title, title) &&
      !strcmp(state.published_session, id)) return;
  char *copy = strdup(title);
  if (!copy) raise %(alloc-fail (operation "MDEdit.title"));
  free(state.published_title);
  state.published_title = copy;
  strcpy(state.published_session, id);
  state.window.set_title(title);
  md_document_route(state.file.name, *id ? id : NULL);
}
