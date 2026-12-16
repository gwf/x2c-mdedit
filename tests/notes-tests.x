#include "app.x"
#include "examples-text.h"

void md_document_test_pause(void);
void md_document_test_cleanup(const char *space);
void md_document_test_finish(int result);
static int checks, failures;

static void expect(bool condition, const char *name) {
  checks++;
  if (condition) return;
  failures++;
  fprintf(stderr, "Notes FAIL: %s\n", name);
}

static void complete(FileOp operation) {
  for (int i = 0; operation.poll() != <done> && i < 10000; i++) md_document_test_pause();
  expect(operation.poll() == <done> && operation.result().status == <ok>, "storage fixture completes");
}

static void frame(MdApp state, Offscreen screen) {
  screen.begin();
  state.draw(screen.ui());
  screen.end();
}

static void click(Ui ui, cui_rect rect) {
  ui.input_mouse_move(rect.x + rect.w / 2, rect.y + rect.h / 2);
  ui.input_mouse_button(CUI_MOUSE_LEFT, true);
  ui.input_mouse_button(CUI_MOUSE_LEFT, false);
}

int main(void) {
  Path location = Path.temp_dir();
  defer { md_document_test_cleanup(location); location.remove_tree(); }
  auto FileOp opening = FileStore.open((FileStoreOptions){Symbol.new(md_storage_backend()), location});
  complete(opening);
  auto FileStore store = opening.take_store();
  auto FileOp a = store.create("a.md", "# First\n", 8); complete(a);
  auto FileOp b = store.create("z.MD", "Second\n", 7); complete(b);
  auto FileOp ignored = store.create(md_browser() ? "zz-untitled" : "ignored.txt", "plain text", 10); complete(ignored);
  auto FileOp long_note = store.create("long".repeat(40) + ".md", "Long name", 9); complete(long_note);
  if (!md_browser()) {
    Path.join(location, "folder").make_dirs();
    Path.join(location, "folder", "nested.md").write_text("Nested\n");
    Path.join(location, "loop").symlink_to(location);
  }
  MdApp state = auto MdApp.new("kept");
  Offscreen screen = auto Offscreen.open(1040, 720);
  Ui ui = screen.ui(); ui.set_reduced_motion(true);
  state.file.directory.set(location);
  frame(state, screen);
  expect(!state.notes.open && state.editor.rect.x == 0, "pane is optional and starts hidden");
  state.notes.set_root(location);
  state.command(<notes>);
  for (int i = 0; i < 10000 && !state.notes.library.root.loaded; i++) {
    frame(state, screen); md_document_test_pause();
  }
  for (int i = 0; i < 4; i++) frame(state, screen);
  expect(state.notes.library.root.loaded && !state.notes.library.root.error, "notes load without opening a file dialog");
  expect(state.notes.first_note.w > 0 && state.editor.rect.x > 180 && state.editor.rect.w > 360,
    "list and editor occupy separate split panes");
  expect(state.notes.toggle_control.w > 0 && state.notes.reload_control.w > 0 &&
    !state.editor.file_control.w && !state.editor.sidebar_control.w,
    "the sidebar header owns file actions; the editor shows no File menu or Show button");
  expect(fabsf(state.notes.header_rect.y - state.editor.toolbar_rect.y) < 1 &&
    fabsf(state.notes.header_rect.h - state.editor.toolbar_rect.h - 1) < 1,
    "rail and editor share one header height and bottom rule");
  expect(fabsf(state.notes.toggle_control.y + state.notes.toggle_control.h / 2 -
    state.editor.undo_control.y - state.editor.undo_control.h / 2) < 1,
    "sidebar and editor tools share the same vertical center");
  cui_rect hide = state.notes.toggle_control;
  cui_rect collections = state.notes.collections_control;
  int notes = 0, folders = 0;
  MdNoteNode directory = NULL;
  for (MdNoteNode node = state.notes.library.root.children; node; node = node.next) {
    if (node.directory) { folders++; directory = node; }
    else { notes++; expect(strcmp(node.name, "ignored.txt") != 0, "non-Markdown files are omitted"); }
  }
  expect(notes == (md_browser() ? 4 : 3) && folders == (md_browser() ? 0 : 1),
    "native filters Markdown files; browser includes extensionless saved notes");
  if (directory) {
    expect(!directory.loaded, "collapsed folders are not enumerated");
    directory.open = true;
    frame(state, screen);
    expect(directory.loaded && directory.children && !strcmp(directory.children.name, "nested.md"),
      "expanding a CUI tree node loads its notes");
    // Folders list first; collapse this one so the first note row is a.md.
    directory.open = false;
    for (int i = 0; i < 4; i++) frame(state, screen);
  }
  click(ui, state.notes.first_note);
  bool quiet = true;
  for (int i = 0; i < 10000 && !state.file.name; i++) {
    frame(state, screen); md_document_test_pause();
    if (state.file.busy() && !state.file.staged) quiet = false;
  }
  expect(quiet, "opening a sidebar note shows no Open dialog while it loads");
  frame(state, screen);
  expect(state.file.name && !strcmp(state.file.name, "a.md") && !strcmp(state.file.text.buffer, "# First\n"),
    "one click opens a note and replaces the editor only after its canvas finishes");
  float before = state.notes.ratio;
  float divider = state.editor.rect.x - 3;
  ui.input_mouse_move(divider, 300); ui.input_mouse_button(CUI_MOUSE_LEFT, true);
  frame(state, screen);
  ui.input_mouse_move(divider + 80, 300); frame(state, screen);
  ui.input_mouse_button(CUI_MOUSE_LEFT, false); frame(state, screen);
  expect(state.notes.ratio > before && state.editor.rect.w >= 360, "standard CUI divider resizes the pane");
  float resized = state.notes.ratio;
  state.command(<notes>); frame(state, screen); frame(state, screen);
  expect(!state.notes.open && state.editor.rect.x == 0 && !state.editor.file_control.w &&
    fabsf(state.editor.sidebar_control.x - collections.x) < 1 && hide.x > collections.x &&
    fabsf(state.editor.sidebar_control.y - hide.y) < 1,
    "Hide is on the right and the editor's Show button is on the left");
  state.command(<notes>);
  for (int i = 0; i < 4; i++) frame(state, screen);
  expect(state.notes.open && state.notes.ratio == resized, "showing the pane retains its resized width");
  expect(state.editor.rect.x + state.editor.rect.w <= 1041 &&
    state.editor.settings_control.x + state.editor.settings_control.w <= 1041,
    "editor and toolbar stay within the resized pane");
  if (!md_browser()) screen.write_png("builds/notes-pane.png");
  click(ui, state.editor.settings_control);
  for (int i = 0; i < 3; i++) frame(state, screen);
  expect(state.editor.view_control.w > 0, "Settings shows the View toggles");
  if (!md_browser()) screen.write_png("builds/settings-menu.png");
  click(ui, state.editor.settings_control);
  for (int i = 0; i < 3; i++) frame(state, screen);
  ui.set_theme(CUI_THEME_DARK);
  for (int i = 0; i < 4; i++) frame(state, screen);
  if (!md_browser()) screen.write_png("builds/notes-pane-dark.png");
  ui.set_viewport(720, 720, 1);
  for (int i = 0; i < 6; i++) frame(state, screen);
  expect(state.editor.toolbar_height == 42 && state.editor.format_control.w > 0 &&
    fabsf(state.notes.header_rect.h - state.editor.toolbar_rect.h - 1) < 1,
    "narrow mode collapses formatting and keeps both headers aligned");
  expect(state.editor.rect.x + state.editor.rect.w <= 721 &&
    state.editor.settings_control.x + state.editor.settings_control.w <= 721,
    "narrow toolbar stays inside the combined window");
  if (!md_browser()) screen.write_png("builds/notes-pane-narrow.png");
  click(ui, state.editor.format_control);
  for (int i = 0; i < 6; i++) frame(state, screen);
  cui_rect format = state.editor.format_control, link = state.editor.controls[1];
  expect(link.w > 0 && link.y > format.y + format.h &&
    link.x + link.w <= state.editor.rect.x + state.editor.rect.w,
    "Format menu shows Link in its tool row");
  if (!md_browser()) screen.write_png("builds/notes-format-menu.png");
  click(ui, link);
  for (int i = 0; i < 6; i++) frame(state, screen);
  if (!md_browser()) screen.write_png("builds/notes-format-link.png");
  expect(state.editor.link_dialog.open && !state.editor.block_menu_open,
    "Link in the Format menu closes the menu and opens the link popover");
  ui.input_key(CUI_KEY_ESCAPE, true, 0);
  ui.input_key(CUI_KEY_ESCAPE, false, 0);
  for (int i = 0; i < 30; i++) frame(state, screen);
  expect(!state.editor.link_dialog.open, "Escape closes the narrow link popover");
  click(ui, state.editor.format_control);
  for (int i = 0; i < 6; i++) frame(state, screen);
  // Heading 2 is the third block item under the tool row.
  click(ui, (cui_rect){format.x + 16, link.y + link.h + 84, 120, 20});
  for (int i = 0; i < 6; i++) frame(state, screen);
  expect(!state.editor.block_menu_open &&
    !strncmp(state.file.text.buffer, "## First", 8),
    "a block type in the Format menu applies and closes the menu");
  click(ui, state.editor.find_control);
  for (int i = 0; i < 6; i++) frame(state, screen);
  cui_rect next = ui.get_rect(state.editor.find_bar.next_id);
  cui_rect field = ui.get_rect(state.editor.find_bar.field_id);
  expect(state.editor.toolbar_height == 73 &&
    fabsf(state.notes.header_rect.h - state.editor.toolbar_rect.h - 1) < 1 &&
    field.w >= 96 && field.w <= 280 && next.w > 0 &&
    next.x + next.w <= state.editor.rect.x + state.editor.rect.w,
    "narrow Find row fits beside the sidebar and keeps headers aligned");
  if (!md_browser()) screen.write_png("builds/notes-find-narrow.png");
  click(ui, state.editor.find_control);
  for (int i = 0; i < 6; i++) frame(state, screen);
  ui.set_viewport(1040, 720, 1);
  for (int i = 0; i < 6; i++) frame(state, screen);
  state.file.text.set("modified before New");
  frame(state, screen);
  expect(state.notes.footer_rect.h > 30 &&
    fabsf(state.notes.footer_rect.y + state.notes.footer_rect.h - ui.viewport_size().y) < 1,
    "the sidebar ends with a footer like the editor's status bar");
  state.command(<new-note>);
  frame(state, screen); frame(state, screen);
  expect(state.notes.naming &&
    !state.notes.new_name.buffer[0] && !strcmp(state.notes.typed_name(), "Untitled.md"),
    "New note starts empty and suggests an unused name");
  cui_input_event escape = {.kind = CUI_INPUT_KEY, .down = true, .key = CUI_KEY_ESCAPE};
  bool handled = state.event(ui, &escape);
  frame(state, screen);
  expect(!state.notes.naming && (handled || !ui.window_focused()),
    "Escape cancels naming");
  if (state.notes.naming) state.command(<unname>);
  state.command(<new-note>);
  state.notes.new_name.set("a");
  state.command(<create>);
  expect(state.notes.naming && !state.file.dialog && state.file.status_kind == <error>,
    "an existing name is refused before any file operation");
  state.notes.new_name.set("fresh");
  state.command(<create>); frame(state, screen);
  expect(state.file.dialog == <unsaved> && !strcmp(state.file.name, "a.md"),
    "creating a note protects unsaved edits");
  state.file.discard();
  for (int i = 0; i < 10000 && (state.file.busy() || !state.file.name); i++) {
    frame(state, screen); md_document_test_pause();
  }
  for (int i = 0; i < 3; i++) frame(state, screen);
  bool listed = false;
  for (MdNoteNode node = state.notes.library.root.children; node; node = node.next)
    if (!strcmp(node.name, "fresh.md")) listed = true;
  expect(state.file.name && !strcmp(state.file.name, "fresh.md") && !state.file.text.buffer[0] &&
    !state.file.dirty() && !state.file.dialog && listed,
    "New note creates an empty note, opens it, and lists it without a dialog");
  char *title = md_note_title("---\nid: 4\ntitle: \"Front\"\n---\n# Heading\n", 37);
  expect(title && !strcmp(title, "Front"), "a front matter title wins"); free(title);
  title = md_note_title("intro\n\n  # Closed heading ##  \n", 30);
  expect(title && !strcmp(title, "Closed heading"), "the first level-one heading is the title"); free(title);
  title = md_note_title("## Section\n#hashtag\n", 20);
  expect(!title, "notes without a level-one heading have no title"); free(title);
  state.file.text.set("# Live title\n");
  for (int i = 0; i < 10000 && md_browser() && (state.notes.library.title_operation || !state.notes.library.root.children.titled); i++) {
    frame(state, screen); md_document_test_pause();
  }
  for (int i = 0; i < 3; i++) frame(state, screen);
  MdNoteNode first = state.notes.library.root.children;
  while (first && first.directory) first = first.next;
  expect(first && first.titled && first.title && !strcmp(first.title, "First"),
    "the tree reads each note's title");
  MdNoteNode copy = NULL;
  for (MdNoteNode node = state.notes.library.root.children; node; node = node.next)
    if (!strcmp(node.name, "fresh.md")) copy = node;
  expect(copy && MdNotes.note_title(state.notes, copy, true, state.file.text.buffer) == "Live title",
    "the open note's title follows unsaved edits");
  MdNoteNode untitled = NULL;
  for (MdNoteNode node = state.notes.library.root.children; node; node = node.next)
    if (!strcmp(node.name, "z.MD")) untitled = node;
  expect(untitled && MdNotes.note_title(state.notes, untitled, false, NULL) == "z",
    "an untitled note shows its file name without the extension");
  expect(state.notes.back_control.w > 0 && state.notes.forward_control.w > 0 &&
    state.notes.collections_control.w > 0 && !state.notes.path_control.w && state.notes.at_base(),
    "the sidebar shows Back, Forward and the collection toggle at the base");
  expect(state.notes.target == state.notes.document_row && state.notes.target_drawn,
    "the new document has the selected row before selecting a folder");
  if (!md_browser()) screen.write_png("builds/notes-titles.png");
  if (!md_browser() && directory) {
    // The first click selects the folder. Only the next click can use its tools.
    cui_rect row = state.notes.first_folder;
    ui.input_mouse_move(row.x + row.w / 2, row.y + row.h / 2);
    frame(state, screen); frame(state, screen);
    expect(!state.notes.first_add.w, "hover does not reveal folder actions");
    click(ui, cui_rect.of(x: row.x + row.w - 20, y: row.y, w: 1, h: row.h));
    frame(state, screen); frame(state, screen); frame(state, screen);
    expect(!state.notes.naming && state.notes.first_add.w > 0 && state.notes.first_add.x > row.x + row.w / 2 &&
      state.notes.target != state.notes.document_row && !strcmp(state.file.name, "fresh.md"),
      "selecting a folder exposes New without creating a note or changing the document");
    ui.input_mouse_move(row.x + row.w / 2, row.y + row.h / 2);
    frame(state, screen); frame(state, screen);
    expect(strstr(state.notes.hint, "“folder”") && (strstr(state.notes.hint, "Open") == state.notes.hint ||
      strstr(state.notes.hint, "Close") == state.notes.hint), "the footer says a row click opens or closes the folder");
    cui_rect icon = state.notes.first_icon;
    expect(icon.w > 0 && icon.x > row.x && icon.x + icon.w < row.x + 64,
      "the folder icon has its own target at the start of the row");
    ui.input_mouse_move(icon.x + icon.w / 2, icon.y + icon.h / 2);
    frame(state, screen); frame(state, screen);
    expect(strstr(state.notes.hint, "Show “folder” at the top") == state.notes.hint,
      "the footer says an icon click shows the folder at the top");
    screen.write_png("builds/notes-folder-hover.png");
    ui.input_mouse_move(row.x + row.w / 2, row.y + row.h / 2);
    frame(state, screen); frame(state, screen);
    click(ui, state.notes.first_add);
    frame(state, screen); frame(state, screen);
    frame(state, screen);
    expect(state.notes.naming && !strcmp(state.notes.naming_location, directory.path) &&
      directory.open && state.notes.name_field.w > 0 &&
      state.notes.name_field.y > row.y,
      "the folder's + names a new note inside that folder");
    screen.write_png("builds/notes-new-inline.png");
    click(ui, state.notes.footer_rect);
    frame(state, screen); frame(state, screen);
    expect(!state.notes.naming, "clicking away from the name field cancels the new note");
    // A click on the row closes the open folder; a click on its icon shows it at the top.
    bool was_open = directory.open;
    click(ui, cui_rect.of(x: row.x + row.w / 2, y: row.y, w: 1, h: row.h));
    frame(state, screen);
    expect(directory.open != was_open, "a row click opens or closes a folder");
    String top = String.new(state.notes.library.root.path);
    String inner = String.new(directory.path);
    cui_rect target = state.notes.first_icon;
    ui.input_mouse_move(target.x + target.w / 2, target.y + target.h / 2);
    frame(state, screen);
    click(ui, target);
    frame(state, screen); frame(state, screen);
    expect(!strcmp(state.notes.library.root.path, inner) && state.visit_at > 0,
      "an icon click shows the folder at the top of the tree");
    Array names = [], places = [];
    state.notes.breadcrumb(names, places);
    expect(names.len() > 2 && !strcmp(names[names.len() - 1], "folder") &&
      !strcmp(places[names.len() - 2], top),
      "the breadcrumb reaches above the starting folder");
    click(ui, state.notes.back_control); frame(state, screen); frame(state, screen);
    expect(!strcmp(state.notes.library.root.path, top) && state.visit_at + 1 < state.visit_count && state.notes.at_base(),
      "Back returns to the previous folder");
    click(ui, state.notes.forward_control); frame(state, screen); frame(state, screen);
    expect(!strcmp(state.notes.library.root.path, inner) && !state.notes.at_base(),
      "Forward returns to the folder");
    if (!md_browser()) screen.write_png("builds/notes-path.png");
    click(ui, state.notes.view_controls[MD_VIEW_NOTES]); frame(state, screen); frame(state, screen);
    expect(!strcmp(state.notes.library.root.path, top) && state.visit_at > 0 && state.visit_at + 1 == state.visit_count,
      "Notes shows the starting folder and records it for Back");
  }
  if (!md_browser()) {
    String former = String.new(state.notes.library.root.path);
    expect(state.notes.can_go_up(), "a folder below home can go up");
    state.notes.go_up(); frame(state, screen); frame(state, screen);
    MdNoteNode revealed = NULL;
    for (MdNoteNode node = state.notes.library.root.children; node; node = node.next)
      if (!strcmp(node.path, former)) revealed = node;
    expect(!strcmp(state.notes.library.root.path, Path.dirname(former)) && revealed && revealed.open && revealed.loaded,
      "Up makes the parent the root and keeps the former root expanded");
    state.notes.reroot(former, NULL); frame(state, screen); frame(state, screen);
    expect(!strcmp(state.notes.library.root.path, former), "a folder can be shown at the top of the tree");
    const char *home = getenv("HOME");
    if (home) {
      state.notes.set_root(String.new(home)); frame(state, screen);
      expect(!state.notes.can_go_up(), "Up stops at the home folder");
    }
  }
  Path empty = Path.join(location, "empty");
  if (!md_browser()) empty.make_dirs();
  state.notes.set_root(empty);
  for (int i = 0; i < 10000 && !state.notes.library.root.loaded; i++) {
    frame(state, screen); md_document_test_pause();
  }
  frame(state, screen); frame(state, screen);
  expect(state.notes.library.root.loaded && !state.notes.library.root.children && !state.notes.library.root.error &&
    !state.notes.first_note.h && !state.notes.first_folder.h && !strcmp(state.file.name, "fresh.md"),
    "an empty folder stays blank and keeps the active document usable");
  state.notes.set_root(md_browser() ? "" : Path.join(location, "missing-folder"));
  for (int i = 0; i < 10000 && !state.notes.library.root.loaded; i++) {
    frame(state, screen); md_document_test_pause();
  }
  frame(state, screen);
  expect(state.notes.library.root.error && !strcmp(state.file.name, "fresh.md") &&
    !state.file.dialog, "listing errors stay in the pane and preserve the document");
  state.options.disabled = true;
  ui.input_mouse_leave();
  for (int i = 0; i < 4; i++) frame(state, screen);
  expect(!ui.needs_redraw(), "settled pane geometry does not cause continuous redraw");
  if (md_browser()) md_document_test_cleanup(empty);

  // An empty library receives the example notes and opens the first one.
  Path seeded = Path.join(location, "seeded");
  if (!md_browser()) seeded.make_dirs();
  MdApp fresh = auto MdApp.new(NULL);
  fresh.file.directory.set(seeded);
  fresh.seed_examples(md_examples, MD_EXAMPLE_COUNT, md_example_folders,
    MD_EXAMPLE_FOLDER_COUNT, true);
  for (int i = 0; i < 20000 && (fresh.examples || fresh.file.busy() || !fresh.file.name); i++) {
    frame(fresh, screen); md_document_test_pause();
  }
  for (int i = 0; i < 4; i++) frame(fresh, screen);
  expect(MD_EXAMPLE_COUNT >= 3 && fresh.file.name && !strcmp(fresh.file.name, "Welcome.md") &&
    !strncmp(fresh.file.text.buffer, "# Welcome", 9) && fresh.notes.open && !fresh.file.dialog,
    "an empty library receives the examples and opens Welcome with the sidebar");
  // The root lists the top folders first, then its own notes.
  int top_folders = 0, root_notes = 0;
  for (int n = 0; n < MD_EXAMPLE_FOLDER_COUNT; n++) top_folders += !strchr(md_example_folders[n], '/');
  for (int n = 0; n < MD_EXAMPLE_COUNT; n++) root_notes += !strchr(md_examples[n].name, '/');
  String listing = "";
  for (MdNoteNode node = fresh.notes.library.root ? fresh.notes.library.root.children : NULL; node; node = node.next)
    listing = listing + (node.directory ? "+" : "") + node.name + "|";
  expect(top_folders >= 3 && MD_EXAMPLE_FOLDER_COUNT > top_folders &&
    !strcmp(listing, "+Archive|+Personal|+Reference|+Work|MDEdit Guide.md|Welcome.md|scratch.md|"),
    %"the sidebar lists the example folders before the root notes: $listing");
  // Expanding nested folders loads their notes and subfolders.
  MdNoteNode work = NULL, archive = NULL;
  for (MdNoteNode node = fresh.notes.library.root.children; node; node = node.next) {
    if (!strcmp(node.name, "Work")) work = node;
    if (!strcmp(node.name, "Archive")) archive = node;
  }
  work.open = archive.open = true;
  work.load(); archive.load();
  for (int i = 0; i < 20000 && (!work.loaded || !archive.loaded); i++) {
    frame(fresh, screen); md_document_test_pause();
  }
  MdNoteNode projects = work.children;
  if (projects) { projects.open = true; projects.load(); }
  for (int i = 0; i < 20000 && projects && !projects.loaded; i++) {
    frame(fresh, screen); md_document_test_pause();
  }
  frame(fresh, screen);
  expect(projects && projects.directory && !strcmp(projects.name, "Projects") &&
    projects.next && !strcmp(projects.next.name, "Meeting Notes.md") && !projects.next.next &&
    projects.children && !strcmp(projects.children.name, "Launch Plan.md") &&
    archive.loaded && !archive.children && !archive.error,
    "nested folders load their notes and an empty folder stays empty");
  // Each example opens from its folder without a refusal or file error.
  for (int n = 0; n < MD_EXAMPLE_COUNT; n++) {
    String path = String.new(md_examples[n].name);
    int slash = path.rfind("/");
    String folder = md_location_join(String.new(seeded), slash < 0 ? "" : path[:slash]);
    String name = slash < 0 ? path : path[slash + 1:];
    fresh.file.open_note(folder, name);
    for (int i = 0; i < 20000 && fresh.file.busy(); i++) { frame(fresh, screen); md_document_test_pause(); }
    frame(fresh, screen);
    expect(!fresh.file.dialog && fresh.file.name && !strcmp(fresh.file.name, name) &&
      !strcmp(fresh.file.text.buffer, md_examples[n].text), md_examples[n].name);
  }
  // Up returns from a nested folder and keeps it expanded.
  fresh.notes.reroot(String.new(projects.path), NULL);
  for (int i = 0; i < 20000 && (fresh.notes.library.pending_folder || !fresh.notes.library.root.loaded); i++) {
    frame(fresh, screen); md_document_test_pause();
  }
  expect(fresh.notes.can_go_up() && !strcmp(fresh.notes.library.root.name, "Projects"),
    "a nested folder can be the root and can go up");
  fresh.notes.go_up();
  for (int i = 0; i < 20000 && (fresh.notes.library.pending_folder || fresh.notes.library.pending_reveal ||
       fresh.notes.library.root.busy()); i++) {
    frame(fresh, screen); md_document_test_pause();
  }
  expect(!strcmp(fresh.notes.library.root.name, "Work") && fresh.notes.library.root.children &&
    fresh.notes.library.root.children.open && fresh.notes.library.root.children.loaded,
    "Up shows the parent folder with the former root expanded");
  frame(fresh, screen);
  if (!md_browser()) screen.write_png("builds/notes-folders.png");
  // A library that already has notes is left alone.
  MdApp existing = auto MdApp.new(NULL);
  existing.file.directory.set(seeded);
  fresh.file.command(<new>);
  frame(fresh, screen);
  existing.seed_examples(md_examples, MD_EXAMPLE_COUNT, md_example_folders,
    MD_EXAMPLE_FOLDER_COUNT, true);
  for (int i = 0; i < 20000 && existing.examples; i++) { frame(existing, screen); md_document_test_pause(); }
  frame(existing, screen);
  expect(!existing.file.name && !existing.notes.open,
    "a library with notes is not seeded again and the editor stays untitled");
  if (md_browser()) {
    md_document_test_cleanup(seeded);
    for (int n = 0; n < MD_EXAMPLE_FOLDER_COUNT; n++)
      md_document_test_cleanup(md_location_join(String.new(seeded), String.new(md_example_folders[n])));
  }

  // The native notes folder is created under the home folder.
  if (!md_browser()) {
    Path home = Path.join(location, "home");
    home.make_dirs();
    String notes = md_notes_folder(home);
    expect(notes && !strcmp(notes, Path.join(home, "Documents", "MDEdit")) &&
      Path.is_dir(notes) && !md_notes_folder(NULL) && !md_notes_folder(""),
      "the native notes folder is home/Documents/MDEdit");
  }
  printf("Notes pane: %d checks, %d failures\n", checks, failures);
  md_document_test_finish(failures != 0);
  return failures != 0;
}
