// App-owned navigation. File contents and conditional saves stay in MdFile.
import "x2cui" with Ui, TextField;
import "file_store" with FileStore, FileStoreOptions, FileOp, FileResult;
#include "path.x"
#include "platform.h"
#include "sessions.x"
#include <math.h>
#include <strings.h>
#include <stdio.h>
#include <stdlib.h>

// A browser folder node loads its own namespace through store and operation.
class MdNoteNode struct {
  char *name, *path, *error, *title;
  bool directory, open, loaded, titled;
  MdNoteNode children, next;
  FileStore store;
  FileOp operation;
} *;

MdNoteNode MdNoteNode.new(String name, String path, bool directory) {
  MdNoteNode node = xcalloc(1, sizeof *node);
  node.name = strdup(name);
  node.path = strdup(path);
  node.directory = directory;
  return node;
}

void MdNoteNode.close(MdNoteNode node) {
  while (node) {
    MdNoteNode next = node.next;
    node.children.close();
    node.operation.close(); node.store.close();
    free(node.name); free(node.path); free(node.error); free(node.title);
    xfree(node);
    node = next;
  }
}

#define MD_NOTES_INDENT 16

enum { MD_VIEW_NOTES, MD_VIEW_MODIFIED, MD_VIEW_ARCHIVED, MD_VIEW_TRASH,
  MD_VIEW_PIN_FOLDER, MD_VIEW_PIN_DOCUMENT, MD_VIEW_COUNT };
#define MD_NAV_ROW_HEIGHT 30
#define MD_NAV_PAD 8
#define MD_NAV_TITLE_PAD (MD_NAV_PAD + MD_NOTES_INDENT)
#define MD_COLLECTION_PAD 4
// CUI tree rows leave this much room for the icon and its gutters.
#define MD_NAV_LABEL_PAD 48

typedef struct MdNoteTree {
  MdNoteNode root, title_node;
  FileOp title_operation;
  char *pending_folder, *pending_reveal, *base;
} MdNoteTree;

class MdNotes struct {
  bool open, ios, picker, naming, naming_base, restore_scroll, collections_hidden, can_trash;
  int view, drawn_scroll;
  // Row ids include their view and path or session. Apply clicks after the
  // whole sidebar is drawn so the releasing tap cannot hit a new action.
  cui_id target, requested, document_row, collection_row, fallback_row, reload_target;
  bool target_drawn, follow_document, select_root;
  cui_font open_font;
  float scroll[MD_VIEW_COUNT];
  MdNoteTree library, pinned_folder;
  MdPins pins;
  MdTrash trash;
  char *trash_location, *trash_name;
  char restore_id[33];
  char *pin_document_folder, *pin_document_name;
  int drag_pin;
  char drag_pin_version[33];
  Symbol action;
  float ratio, collection_height_limit;
  TextField folder, new_name;
  char *selected_location, *selected_name, *suggested_name;
  // naming_location is the folder that receives a new note; add_location is a
  // folder's + request for the app to handle after drawing.
  char *naming_location, *add_location;
  bool (*paused_dirty)(void *, const char *, const char *);
  void *paused_user;
  // What the hovered row or control does, shown in the sidebar footer.
  char hint[512];
  cui_rect rect, first_note, header_rect, toggle_control, back_control, forward_control,
    reload_control, open_control, path_control, new_control, name_field,
    first_folder, first_icon, first_add, footer_rect, modified_list,
    modified_last, first_pin, selected_pin, outline_row, bookmark_control, trash_control,
    restore_control, collections_control, pin_grip, section_title, collection_viewport,
    view_controls[MD_VIEW_PIN_FOLDER];
} *;

bool MdNotes.mark_row(MdNotes pane, cui_id id, bool document, bool collection) {
  // The browser can submit several frames without tree rows during Reload.
  // Recover the old target only if it returns before another user selection.
  if (pane.reload_target == id && !pane.requested) pane.requested = id;
  if (document) pane.document_row = id;
  if (collection) pane.collection_row = id;
  if (!pane.fallback_row) pane.fallback_row = id;
  if (pane.target != id || pane.target_drawn) return false;
  pane.target_drawn = true;
  return true;
}

void MdNotes.finish_selection(MdNotes pane, Ui ui) {
  cui_id next = pane.target;
  if (pane.requested) {
    next = pane.requested;
    pane.follow_document = false;
  } else if (!pane.target_drawn || pane.follow_document) {
    next = pane.document_row ? pane.document_row :
      (pane.collection_row ? pane.collection_row : pane.fallback_row);
    if (pane.document_row) pane.follow_document = false;
  }
  if (pane.requested || (pane.tree().root && pane.tree().root.loaded)) pane.reload_target = 0;
  if (next != pane.target) {
    pane.target = next;
    ui.request_redraw();
  }
}

bool MdNotes.browsing_pin(MdNotes pane) => pane.view == MD_VIEW_PIN_FOLDER && pane.pinned_folder.base;

MdNoteTree *MdNotes.tree(MdNotes pane) =>
  pane.browsing_pin() ? &pane.pinned_folder : &pane.library;

static void _close_tree(MdNoteTree &tree) {
  tree.title_operation.close();
  tree.root.close();
  free(tree.pending_folder);
  free(tree.pending_reveal);
  free(tree.base);
  tree = (MdNoteTree){0};
}

void MdNotes.close_pinned_folder(MdNotes pane) {
  _close_tree(pane.pinned_folder);
  pane.scroll[MD_VIEW_PIN_FOLDER] = 0;
}

MdNotes MdNotes.new(void) {
  MdNotes pane = xcalloc(1, sizeof *pane);
  pane.ios = md_phone();
  pane.follow_document = true;
  pane.ratio = 0.26f;
  pane.drawn_scroll = -1;
  pane.pins = MdPins.new();
  pane.trash = MdTrash.new();
  pane.folder = TextField.new(4096);
  pane.new_name = TextField.new(256);
  return pane;
}

void MdNotes.close(MdNotes pane) {
  if (!pane) return;
  _close_tree(pane.library);
  _close_tree(pane.pinned_folder);
  pane.pins.close();
  pane.trash.close();
  free(pane.trash_location); free(pane.trash_name);
  pane.clear_document_pin();
  xfree(pane.folder.buffer); xfree(pane.folder);
  xfree(pane.new_name.buffer); xfree(pane.new_name);
  free(pane.selected_location); free(pane.selected_name);
  free(pane.suggested_name); free(pane.naming_location); free(pane.add_location);
  xfree(pane);
}

static bool markdown_name(const char *name) {
  const char *extension = strrchr(name, '.');
  return extension && (!strcasecmp(extension, ".md") || !strcasecmp(extension, ".markdown"));
}

static void _append_note(
  MdNoteNode parent, MdNoteNode &last, String name, String path,
  bool directory) {
  MdNoteNode node = MdNoteNode.new(name, path, directory);
  if (last) last.next = node;
  else parent.children = node;
  last = node;
}

static MdNoteNode find_folder(MdNoteNode folder, const char *path) {
  if (!folder || !path) return NULL;
  if (folder.directory && !strcmp(folder.path, path)) return folder;
  for (MdNoteNode node = folder.children; node; node = node.next) {
    MdNoteNode found = node.directory && node.loaded ? find_folder(node, path) : NULL;
    if (found) return found;
  }
  return NULL;
}

static bool folder_has(MdNoteNode folder, const char *name) {
  for (MdNoteNode node = folder ? folder.children : NULL; node; node = node.next)
    if (!strcasecmp(node.name, name)) return true;
  return false;
}

/** Returns "stem.md", or "stem 2.md" and so on when the folder already has that name. */
String MdNotes.unique_name(MdNotes pane, const char *location, String stem) {
  MdNoteNode folder = find_folder(pane.tree().root, location);
  String name = stem + ".md";
  for (int i = 2; folder_has(folder, name); i++) name = %"$stem $i.md";
  return name;
}

/** Adds a note the app just created, keeping the folder sorted. */
void MdNotes.ensure_listed(MdNotes pane, const char *location, const char *name) {
  MdNoteNode folder = find_folder(pane.tree().root, location);
  if (!folder || !folder.loaded || folder.error || !name || folder_has(folder, name)) return;
  String path = md_browser() ? String.new(name) : Path.join(String.new(location), String.new(name));
  MdNoteNode note = MdNoteNode.new(String.new(name), path, false);
  MdNoteNode *place = &folder.children;
  while (*place && (*place).directory) place = &(*place).next;
  while (*place && strcasecmp((*place).name, name) < 0) place = &(*place).next;
  note.next = *place;
  *place = note;
}

/** Shows the inline name field for a new note at the top of `location`, a
    shown folder, or of the top folder when location is NULL. */
void MdNotes.start_naming(MdNotes pane, const char *location) {
  MdNoteTree *tree = pane.tree();
  if (!tree.root || tree.root.error) return;
  MdNoteNode folder = location ? find_folder(tree.root, location) : tree.root;
  if (!folder || folder.error) return;
  if (!folder.open) { folder.open = true; if (!folder.loaded) folder.load(); }
  pane.naming = true;
  pane.new_name.buffer[0] = 0;
  free(pane.naming_location);
  pane.naming_location = strdup(folder.path);
  // The unused default shows as the placeholder, so typing starts a fresh name.
  free(pane.suggested_name);
  pane.suggested_name = strdup(pane.unique_name(folder.path, "Untitled"));
}

/** The typed name, or the suggested default when the field is empty. */
String MdNotes.typed_name(MdNotes pane) {
  String typed = pane.new_name.text().strip();
  return typed.len() || !pane.suggested_name ? typed : String.new(pane.suggested_name);
}

// Enumerate only an expanded folder. A browser folder opens its namespace and
// finishes in MdNoteNode.poll; a native folder does not follow symlinks.
void MdNoteNode.load(MdNoteNode node) {
  if (md_browser()) {
    if (!node.operation) node.operation = FileStore.open((FileStoreOptions){<browser>, node.path});
    return;
  }
  node.loaded = true;
  MdNoteNode last = NULL;
  try {
    List names = Path.list_dir(String.new(node.path));
    // Folders come first, then notes, as in the browser.
    for (int pass = 0; pass < 2; pass++)
      foreach (String name in names) {
        if (name[0] == '.') continue;
        Path path = Path.join(String.new(node.path), name);
        struct stat info;
        if (lstat(path, &info)) continue;
        bool directory = S_ISDIR(info.st_mode);
        if (directory != (pass == 0)) continue;
        if (!directory && (!S_ISREG(info.st_mode) || info.st_nlink != 1 || !markdown_name(name))) continue;
        _append_note(node, last, name, path, directory);
      }
  } catch %(*): { node.error = strdup("Could not read this folder. Use Reload to retry."); }
}

void MdNotes.set_root(MdNotes pane, String location) {
  MdNoteTree *tree = pane.tree();
  tree.title_operation = tree.title_operation.close();
  tree.title_node = NULL;
  tree.root.close();
  if (!md_browser()) location = Path.absolute(location);
  int slash = location.rfind("/");
  String name = !md_browser() ? Path.basename(location)
    : slash < 0 ? "Browser notes" : location[slash + 1:];
  tree.root = MdNoteNode.new(name, location, true);
  tree.root.open = true;
  tree.root.load();
  if (!tree.base) tree.base = strdup(location);
}

static bool md_title_space(char c) => c == ' ' || c == '\t' || c == '\r';

static char *md_title_copy(const char *start, const char *end) {
  while (start < end && md_title_space(*start)) start++;
  while (end > start && md_title_space(end[-1])) end--;
  if (end - start >= 2 && (*start == '"' || *start == '\'') && end[-1] == *start) { start++; end--; }
  return end > start ? strndup(start, end - start) : NULL;
}

/** Returns a note's title: a front matter `title:` or the first `# ` heading.
    Returns NULL when the first 200 lines have neither. */
char *md_note_title(const char *text, size_t length) {
  const char *p = text, *end = text + length;
  bool front = length >= 3 && !strncmp(text, "---", 3);
  for (int line = 0; p < end && line < 200; line++) {
    const char *eol = memchr(p, '\n', end - p);
    if (!eol) eol = end;
    const char *q = p;
    if (front && line > 0) {
      if ((eol - q >= 3 && (!strncmp(q, "---", 3) || !strncmp(q, "...", 3)))) front = false;
      else if (eol - q > 6 && !strncmp(q, "title:", 6)) {
        char *title = md_title_copy(q + 6, eol);
        if (title) return title;
      }
    } else if (!front) {
      for (int i = 0; i < 3 && q < eol && *q == ' '; i++) q++;
      if (q + 1 < eol && q[0] == '#' && (q[1] == ' ' || q[1] == '\t')) {
        const char *close = eol;
        while (close > q + 1 && (md_title_space(close[-1]) || close[-1] == '#')) close--;
        char *title = md_title_copy(q + 1, close);
        if (title) return title;
      }
    }
    p = eol + 1;
  }
  return NULL;
}

static char *md_note_file_title(const char *path) {
  FILE *stream = fopen(path, "rb");
  if (!stream) return NULL;
  char buffer[16384];
  size_t length = fread(buffer, 1, sizeof buffer, stream);
  fclose(stream);
  return md_note_title(buffer, length);
}

// Finds a browser note without a title in a loaded folder, and its folder.
static MdNoteNode untitled_note(MdNoteNode folder, MdNoteNode *owner) {
  if (!folder.loaded || !folder.store) return NULL;
  for (MdNoteNode node = folder.children; node; node = node.next)
    if (!node.directory && !node.titled) { *owner = folder; return node; }
  for (MdNoteNode node = folder.children; node; node = node.next) {
    MdNoteNode found = node.directory ? untitled_note(node, owner) : NULL;
    if (found) return found;
  }
  return NULL;
}

bool MdNoteNode.busy(MdNoteNode node) {
  if (!node) return false;
  if (node.operation) return true;
  for (MdNoteNode child = node.children; child; child = child.next)
    if (child.directory && child.busy()) return true;
  return false;
}

// Advances a browser folder: open, list, then read .folders for subfolders,
// which are listed before the notes.
static void MdNoteNode.poll(MdNoteNode node) {
  for (MdNoteNode child = node.children; child; child = child.next)
    if (child.directory) child.poll();
  if (!node.operation || node.operation.poll() != <done>) return;
  auto FileOp operation = node.operation;
  node.operation = NULL;
  const FileResult *result = operation.result();
  if (result.status != <ok>) {
    node.error = strdup("Could not read browser notes. Use Reload to retry.");
    node.loaded = true;
  } else if (result.kind == <open>) {
    node.store = operation.take_store();
    node.operation = node.store.list();
  } else if (result.kind == <list>) {
    auto Array names = operation.names();
    List sorted = names.list().sort();
    MdNoteNode last = NULL;
    bool folders = false;
    // Browser library entries are Markdown documents even without extensions.
    foreach (String name in sorted) {
      if (!strcmp(name, ".folders")) folders = true;
      if (name[0] != '.') _append_note(node, last, name, name, false);
    }
    if (folders) node.operation = node.store.read(".folders", 65535);
    else node.loaded = true;
  } else {
    List lines = String.new_len(result.bytes, (int)result.length).split("\n").sort();
    MdNoteNode first = NULL, last = NULL;
    foreach (String line in lines) {
      String name = line.strip();
      if (!name.len() || name[0] == '.' || strchr(name, '/')) continue;
      MdNoteNode folder = MdNoteNode.new(name, %"$(node.path)/$name", true);
      if (last) last.next = folder; else first = folder;
      last = folder;
    }
    if (last) { last.next = node.children; node.children = first; }
    node.loaded = true;
  }
}

// Browser note titles are read one at a time after their folder loads.
static void MdNotes.tick_titles(MdNotes pane) {
  MdNoteTree *tree = pane.tree();
  if (tree.title_operation && tree.title_operation.poll() == <done>) {
    auto FileOp operation = tree.title_operation;
    tree.title_operation = NULL;
    const FileResult *result = operation.result();
    if (tree.title_node && result.status == <ok>)
      tree.title_node.title = md_note_title(result.bytes, result.length);
    tree.title_node = NULL;
  }
  if (!md_browser() || tree.title_operation || !tree.root) return;
  MdNoteNode folder = tree.root;
  MdNoteNode node = untitled_note(folder, &folder);
  if (!node) return;
  node.titled = true;
  tree.title_node = node;
  tree.title_operation = folder.store.read(String.new(node.name), 65535);
}

// Runs before widgets are submitted, so refreshing never frees a drawn label.
void MdNotes.tick(MdNotes pane) {
  MdNoteTree *tree = pane.tree();
  if (tree.pending_folder) {
    pane.set_root(String.new(tree.pending_folder));
    free(tree.pending_folder); tree.pending_folder = NULL;
  }
  if (tree.root && md_browser()) tree.root.poll();
  // Going up keeps the former root expanded, so the reader keeps their place.
  if (tree.pending_reveal && tree.root && tree.root.loaded) {
    for (MdNoteNode node = tree.root.children; node; node = node.next)
      if (node.directory && !strcmp(node.path, tree.pending_reveal)) {
        node.open = true;
        if (!node.loaded) node.load();
      }
    free(tree.pending_reveal); tree.pending_reveal = NULL;
  }
  MdNotes.tick_titles(pane);
}

/** The parent folder can become the root, except above the home folder, "/",
    or the browser library. */
bool MdNotes.can_go_up(MdNotes pane) {
  if (!pane.tree().root || pane.tree().pending_folder) return false;
  if (pane.browsing_pin()) return !pane.at_base();
  if (md_browser()) return strchr(pane.tree().root.path, '/') != NULL;
  const char *home = getenv("HOME");
  return strcmp(pane.tree().root.path, "/") && !(home && !strcmp(pane.tree().root.path, home));
}

/** Re-roots the tree at `location` before the next frame draws. The
    folder at `reveal`, if shown there, opens. */
void MdNotes.reroot(MdNotes pane, String location, const char *reveal) {
  MdNoteTree *tree = pane.tree();
  free(tree.pending_folder); free(tree.pending_reveal);
  tree.pending_folder = strdup(location);
  tree.pending_reveal = reveal ? strdup(reveal) : NULL;
}

void MdNotes.go_up(MdNotes pane) {
  if (!pane.can_go_up()) return;
  String path = String.new(pane.tree().root.path);
  pane.reroot(md_browser() ? path[:path.rfind("/")] : Path.dirname(path), pane.tree().root.path);
}

bool MdNotes.at_base(MdNotes pane) =>
  !pane.tree().base || (pane.tree().root && !strcmp(pane.tree().root.path, pane.tree().base));

void MdNotes.go_base(MdNotes pane) {
  if (!pane.at_base()) pane.reroot(String.new(pane.tree().base), NULL);
}

static void MdNotes.select(MdNotes pane, String location, String name) {
  free(pane.selected_location); free(pane.selected_name);
  pane.selected_location = strdup(location);
  pane.selected_name = strdup(name);
}

void MdNotes.clear_document_pin(MdNotes pane) {
  free(pane.pin_document_folder); pane.pin_document_folder = NULL;
  free(pane.pin_document_name); pane.pin_document_name = NULL;
}

static bool active_note(MdNoteNode folder, MdNoteNode note,
  const char *location, const char *name) =>
  location && name && !strcmp(location, folder.path) && !strcmp(name, note.name);

// Hover uses the previous frame's rectangle, so actions can appear before the row.
bool md_hovered(Ui ui, cui_rect rect) {
  cui_vec2 mouse = ui.mouse_pos();
  return !ui.is_disabled() && rect.w > 0 && mouse.x >= rect.x && mouse.x < rect.x + rect.w &&
    mouse.y >= rect.y && mouse.y < rect.y + rect.h;
}

// The default item hover fill looks like a second selection. Keep keyboard
// focus rings and individual button feedback, but only fill the target row.
void md_row_background(Ui ui, bool selected) {
  if (!selected && !cui_focus_visible(ui, ui.last_id()))
    ui.box (width: fill, height: fill, bg: surface) { }
}

void MdNotes.label(MdNotes pane, Ui ui, String label, String icon, bool document,
    bool collection, bool muted, float right, bool dirty) {
  cui_color text_color = muted ? ui.color_of(text_muted) : ui.color_of(foreground);
  cui_color icon_color = collection ? ui.color_of(CUI_COLOR_INFO) : (muted ? text_color : ui.color_of(text_secondary));
  // On narrow rows give the document name and dirty marker priority over
  // the decorative file icon. Folder icons and pin grips remain reachable.
  float width = ui.get_rect(ui.make_id("row-label")).w;
  bool compact = icon == CUI_ICON_FILE_TEXT && right > ui.theme_get().control_sm + 4 &&
    width - right < 92;
  ui.row (id: "row-label", width: fill, height: CUI_PX(ui.theme_get().control_sm),
      pad_left: compact ? 8 : MD_NAV_LABEL_PAD - 22, pad_right: right, align: center, gap: 6) {
    if (!compact) cui_icon(ui, icon, 16, icon_color);
    ui.text(label, width: fill, nowrap: true, font: document ? pane.open_font : CUI_FONT_BODY,
      color: text_color);
    if (dirty) ui.text("•", color: text_color);
  }
}

bool MdNotes.row_tool(MdNotes pane, Ui ui, String icon, String hint, bool selected, bool disabled) {
  bool clicked = ui.icon_button(icon, variant: ghost, size: sm, tooltip: hint, selected: selected,
    disabled: disabled);
  if (md_hovered(ui, ui.last_rect())) pane.set_hint(hint);
  return clicked;
}

static void md_paint_bookmark(Ui ui, cui_rect rect, void *user) {
  cui_color color = *(cui_color *)user;
  float x = rect.x + rect.w / 2, y = rect.y + rect.h / 2;
  ui.draw_rect((cui_rect){x - 4.5f, y - 6, 9, 8.5f}, CUI_CORNERS(1), color);
  cui_vec2 left[] = {{x - 4.5f, y + 1}, {x, y + 1}, {x, y + 3}, {x - 4.5f, y + 6}};
  cui_vec2 right[] = {{x, y + 1}, {x + 4.5f, y + 1}, {x + 4.5f, y + 6}, {x, y + 3}};
  cui_draw_polygon(ui, left, 4, color);
  cui_draw_polygon(ui, right, 4, color);
}

void MdNotes.draw_bookmark(MdNotes pane, Ui ui, const char *location, const char *name) {
  bool pinned = pane.pins.has_pin(location, name);
  bool locked = !pane.pins.editable();
  bool clicked = false;
  if (pinned) {
    cui_color color = locked ? ui.color_of(text_muted) : ui.color_of(foreground);
    ui.box (dir: CUI_STACK, width: ui.theme_get().control_sm, height: ui.theme_get().control_sm) {
      ui.disabled (true) ui.canvas("bookmark-fill", CUI_FILL, CUI_FILL,
        md_paint_bookmark, &color, sizeof color);
      clicked = pane.row_tool(ui, " ", "Unpin", false, locked);
    }
  } else clicked = pane.row_tool(ui, CUI_ICON_BOOKMARK, "Pin", false, locked);
  if (clicked) pane.pins.toggle_pin(location, name);
  pane.bookmark_control = ui.last_rect();
}

void MdNotes.draw_trash_button(MdNotes pane, Ui ui, const char *location, const char *name) {
  if (!pane.can_trash || !pane.trash.ready || pane.trash.error || !location || !name || !*name) return;
  if (pane.row_tool(ui, CUI_ICON_TRASH_2, "Move note to Trash", false, pane.trash.action != 0)) {
    free(pane.trash_location); free(pane.trash_name);
    pane.trash_location = strdup(location);
    pane.trash_name = strdup(name);
    pane.action = <trash-note>;
  }
  pane.trash_control = ui.last_rect();
}

int MdNotes.visible_pin_count(MdNotes pane) {
  const MdPin *items = pane.pins.items.bytes;
  int count = 0;
  for (int i = 0; i < pane.pins.items.length; i++)
    if (!pane.trash.contains_file(items[i].location, items[i].name)) count++;
  return count;
}

bool MdNotes.draw_pins(MdNotes pane, Ui ui, cui_rect viewport,
  const char *location, const char *name, bool dirty) {
  MdPins pins = pane.pins;
  const MdPin *items = pins.items.bytes;
  bool clicked_pin = false;
  bool locked = !pins.editable() || ui.is_disabled();
  if (locked || strcmp(pane.drag_pin_version, pins.version) || ui.key_pressed(CUI_KEY_ESCAPE))
    pane.drag_pin = 0;
  int drop_at = -1;
  cui_vec2 mouse = ui.mouse_pos();
  bool down = ui.mouse_down(CUI_MOUSE_LEFT);
  bool reorderable = pane.visible_pin_count() > 1;
  bool in_picker = md_hovered(ui, viewport);
  pane.pin_grip = (cui_rect){0};
  for (int i = 0; i < pins.items.length; i++) {
    const MdPin *pin = &items[i];
    if (pane.trash.contains_file(pin->location, pin->name)) continue;
    bool folder = !pin->name[0];
    bool current = !folder && location && name &&
      !strcmp(location, pin->location) && !strcmp(name, pin->name);
    bool modified = !folder && (current ? dirty : (pane.paused_dirty &&
      pane.paused_dirty(pane.paused_user, pin->location, pin->name)));
    String path = String.new(pin->location);
    String label = folder ? md_folder_label(path) : String.new(pin->name);
    bool collection = folder ? pane.browsing_pin() && !strcmp(path, pane.pinned_folder.base)
      : pane.view == MD_VIEW_PIN_DOCUMENT && pane.pin_document_name && pane.pin_document_folder &&
        !strcmp(pin->name, pane.pin_document_name) && !strcmp(pin->location, pane.pin_document_folder);
    ui.id (path)
    ui.id (folder ? "folder-pin" : "file-pin")
    ui.id (folder ? "-" : String.new(pin->name)) {
      cui_id id = ui.make_id("pin-row");
      bool selected = pane.mark_row(id, false, collection);
      cui_rect rect = ui.get_rect(id);
      bool hovered = in_picker && md_hovered(ui, rect);
      bool drop_here = hovered && pane.drag_pin && i != pane.drag_pin - 1;
      bool after = mouse.y >= rect.y + rect.h / 2;
      if (drop_here) drop_at = i + after - (i >= pane.drag_pin);
      if (hovered) pane.set_hint(path);
      ui.box (id: "pin-row", width: fill)
      ui.item (row, selected: selected) {
        md_row_background(ui, selected);
        pane.label(ui, label, folder ? CUI_ICON_FOLDER : CUI_ICON_FILE_TEXT,
          current, collection, false, selected ? ui.theme_get().control_sm + 4 : 8, modified);
        if (!pane.first_pin.h) pane.first_pin = rect;
        if (selected) pane.selected_pin = rect;
        if (row.clicked && !pane.drag_pin) {
          pane.requested = id;
          if (folder) {
            if (!pane.pinned_folder.base || strcmp(path, pane.pinned_folder.base)) {
              pane.close_pinned_folder();
              pane.pinned_folder.base = strdup(path);
              pane.view = MD_VIEW_PIN_FOLDER;
              pane.reroot(path, NULL);
            } else {
              pane.view = MD_VIEW_PIN_FOLDER;
              pane.go_base();
            }
          } else {
            pane.clear_document_pin();
            pane.pin_document_folder = strdup(pin->location);
            pane.pin_document_name = strdup(pin->name);
            pane.view = MD_VIEW_PIN_DOCUMENT;
            MdNotes.select(pane, path, String.new(pin->name));
          }
          clicked_pin = true;
          ui.request_redraw();
        }
        if (drop_here)
          ui.column (width: fill, height: fill, justify: after ? CUI_JUSTIFY_END : CUI_JUSTIFY_START)
            ui.box (width: fill, height: 2, bg: accent) { }
        if ((selected || reorderable) && !pane.drag_pin) {
          ui.row (width: fill, height: fill, align: center, pad_right: 4) {
            if (reorderable) {
              ui.icon_button(CUI_ICON_GRIP_VERTICAL, variant: ghost, size: sm,
                tooltip: "Drag to reorder", width: 24, disabled: locked);
              cui_rect grip = ui.last_rect();
              if (hovered || !pane.pin_grip.w) pane.pin_grip = grip;
              if (!locked && md_hovered(ui, grip)) {
                pane.set_hint("Drag to reorder");
                ui.set_cursor(CUI_CURSOR_HAND);
                if (down && ui.mouse_clicked(CUI_MOUSE_LEFT)) {
                  pane.drag_pin = i + 1;
                  memcpy(pane.drag_pin_version, pins.version, sizeof pane.drag_pin_version);
                }
              }
            }
            ui.spacer();
            if (selected) pane.draw_bookmark(ui, pin->location, pin->name);
          }
        }
      }
    }
  }
  if (pane.drag_pin) {
    ui.set_cursor(CUI_CURSOR_HAND);
    if (!down) {
      if (drop_at >= 0) pins.move(pane.drag_pin - 1, drop_at);
      pane.drag_pin = 0;
    }
    ui.request_redraw();
  }
  if (pins.warning) pane.set_hint(String.new(pins.warning));
  return clicked_pin;
}

/** The label a note row shows: the live title of the open note, the file's
    title, or the file name without its extension. */
String MdNotes.note_title(MdNotes pane, MdNoteNode node, bool active, const char *text) {
  char *title = NULL;
  if (active && text) title = md_note_title(text, strlen(text));
  else {
    if (!node.titled && !md_browser()) {
      node.titled = true;
      node.title = md_note_file_title(node.path);
    }
    if (node.title) return String.new(node.title);
  }
  if (title) { String copy = String.new(title); free(title); return copy; }
  const char *dot = strrchr(node.name, '.');
  return dot && dot != node.name && markdown_name(node.name)
    ? String.new_len(node.name, (int)(dot - node.name)) : String.new(node.name);
}

// A quiet row inside a folder: loading, empty, or unavailable.
static void md_status_row(Ui ui, int depth, String label, const char *icon) {
  ui.box (width: fill, pad_left: depth * MD_NOTES_INDENT)
  ui.disabled (true)
  ui.tree (label, NULL, leaf: true, icon: icon) { }
}

void MdNotes.set_hint(MdNotes pane, String hint) {
  snprintf(pane.hint, sizeof pane.hint, "%s", hint);
}

// The icon's left edge inside a tree row, measured from the row's own edge.
#define MD_FOLDER_ICON_X 23
#define MD_FOLDER_ICON 22

typedef struct MdFolderIcon { bool hovered, open, muted; } MdFolderIcon;

static cui_vec2 md_icon_point(cui_rect area, float x, float y) {
  float scale = 16.0f / 24;
  return (cui_vec2){area.x + (area.w - 16) / 2 + x * scale, area.y + (area.h - 16) / 2 + y * scale};
}

static cui_rect md_icon_rect(cui_rect area, float x0, float y0, float x1, float y1) {
  cui_vec2 a = md_icon_point(area, x0, y0), b = md_icon_point(area, x1, y1);
  return cui_rect.of(x: a.x, y: a.y, w: b.x - a.x, h: b.y - a.y);
}

// A hovered folder icon fills in: a click there shows the folder at the top.
static void md_paint_folder(Ui ui, cui_rect area, void *user) {
  MdFolderIcon *icon = user;
  if (!icon.hovered) return;
  cui_color color = icon.muted ? ui.color_of(text_muted) : ui.color_of(foreground);
  cui_vec2 tab[] = {md_icon_point(area, 2, 3), md_icon_point(area, 9, 3),
                    md_icon_point(area, 11.5f, 6), md_icon_point(area, 2, 6)};
  cui_draw_polygon(ui, tab, 4, color);
  if (!icon.open) {
    ui.draw_rect(md_icon_rect(area, 2, 5, 22, 20.5f), CUI_CORNERS(1.5f), color);
    return;
  }
  ui.draw_rect(md_icon_rect(area, 2, 5, 18, 20.5f), CUI_CORNERS(1.5f), color);
  cui_vec2 front[] = {md_icon_point(area, 7.5f, 10), md_icon_point(area, 22.5f, 10),
                      md_icon_point(area, 20, 20.5f), md_icon_point(area, 2.5f, 20.5f)};
  cui_draw_polygon(ui, front, 4, color);
}

// The open or closed folder icon shows the state. A click on the row opens or
// closes the folder; a click on the icon shows the folder at the top of the
// tree. A selected row shows a + button that starts a new note in the folder.
static void MdNotes.folder_row(MdNotes pane, Ui ui, MdNoteNode node, int depth) {
  bool open = node.open, add = false, top = false;
  String name = String.new(node.name);
  bool empty = node.open && node.loaded && !node.error && !node.children;
  ui.box (width: fill, pad_left: depth * MD_NOTES_INDENT) {
    cui_rect rect = ui.get_rect(ui.make_id("row"));
    bool hovered = md_hovered(ui, rect);
    cui_id id = ui.make_id("folder-target");
    bool tools = pane.mark_row(id, false, false);
    if (hovered) pane.set_hint((node.open ? "Close “" : "Open “") + name + "”");
    ui.box (id: "row", width: fill)
    ui.item (row, selected: tools) {
      if (row.clicked) { pane.requested = id; open = !open; }
      if (!ui.is_disabled() && cui_focus_visible(ui, ui.last_id())) {
        if (ui.key_pressed(CUI_KEY_RIGHT)) { pane.requested = id; open = true; }
        if (ui.key_pressed(CUI_KEY_LEFT)) { pane.requested = id; open = false; }
      }
      md_row_background(ui, tools);
      pane.label(ui, name, node.open ? CUI_ICON_FOLDER_OPEN : CUI_ICON_FOLDER,
        false, false, empty, tools ? 2 * ui.theme_get().control_sm + 4 : 8, false);
      if (!pane.first_folder.w) pane.first_folder = rect;
      ui.row (width: fill, height: fill, align: center, pad_left: MD_FOLDER_ICON_X) {
        MdFolderIcon icon = {md_hovered(ui, ui.get_rect(ui.make_id("icon"))), node.open, empty};
        if (icon.hovered) pane.set_hint("Show “" + name + "” at the top");
        top = ui.canvas("icon", CUI_PX(MD_FOLDER_ICON), CUI_PX(MD_FOLDER_ICON),
                        md_paint_folder, &icon, sizeof icon).clicked;
        if (!pane.first_icon.w) pane.first_icon = ui.last_rect();
      }
      if (tools)
        ui.row (width: fill, height: fill, justify: CUI_JUSTIFY_END, align: center, pad_right: 4) {
          pane.draw_bookmark(ui, node.path, "");
          add = pane.row_tool(ui, CUI_ICON_PLUS, "New note in “" + name + "”", false, false);
          if (!pane.first_add.w) pane.first_add = ui.last_rect();
        }
    }
  }
  if (add) {
    free(pane.add_location);
    pane.add_location = strdup(node.path);
    pane.action = <new-note>;
  } else if (top) {
    pane.select_root = true;
    pane.reroot(String.new(node.path), NULL);
  } else if (node.open != open) {
    node.open = open;
    if (open && !node.loaded) node.load();
    ui.request_redraw();
  }
}

static void MdNotes.note_row(MdNotes pane, Ui ui, MdNoteNode folder, MdNoteNode node,
  int depth, String label, bool active, bool dirty) {
  ui.box (width: fill, pad_left: depth * MD_NOTES_INDENT) {
    cui_rect rect = ui.get_rect(ui.make_id("note"));
    bool hovered = md_hovered(ui, rect);
    cui_id id = ui.make_id("note-target");
    bool tools = pane.mark_row(id, active, false);
    if (hovered && !active) pane.set_hint("Open “" + label + "”");
    ui.box (id: "note", width: fill)
    ui.item (row, selected: tools) {
      md_row_background(ui, tools);
      pane.label(ui, label, CUI_ICON_FILE_TEXT,
        active, false, false, tools ? 2 * ui.theme_get().control_sm + 4 : 8, dirty);
      if (!pane.first_note.w) pane.first_note = rect;
      if (row.clicked) {
        pane.requested = id;
        if (!active) MdNotes.select(pane, String.new(folder.path), String.new(node.name));
      }
      if (tools)
        ui.row (width: fill, height: fill, justify: end, align: center, pad_right: 4) {
          pane.draw_bookmark(ui, folder.path, node.name);
          pane.draw_trash_button(ui, folder.path, node.name);
        }
    }
  }
}

// The new note's name field sits where its row will appear, among the notes.
// Enter creates the note; Esc or clicking elsewhere cancels.
static void MdNotes.name_row(MdNotes pane, Ui ui, int depth) {
  ui.box (id: "new-note-row", width: fill, pad_left: depth * MD_NOTES_INDENT + 16,
          pad_top: 2, pad_bottom: 2) {
    int flags = ui.input("new-note", pane.new_name, icon: CUI_ICON_FILE_TEXT, size: sm,
      placeholder: pane.suggested_name ? String.new(pane.suggested_name) : "Note name",
      autofocus: true, width: fill);
    if (flags & CUI_SUBMITTED) pane.action = <create>;
    else if (flags & CUI_BLURRED) pane.action = <dismiss>;
  }
  pane.name_field = ui.last_rect();
  pane.set_hint("Enter creates the note · Esc cancels");
}

// Returns true when the folder has nothing to list.
static bool MdNotes.folder_problem(MdNotes pane, Ui ui, MdNoteNode folder, int depth) {
  bool top = folder == pane.tree().root;
  if (folder.error) {
    if (top) ui.text(String.new(folder.error));
    else md_status_row(ui, depth, "Folder unavailable", CUI_ICON_TRIANGLE_ALERT);
    return true;
  }
  return !folder.loaded || !folder.children;
}

static void MdNotes.draw_tree(MdNotes pane, Ui ui, MdNoteNode folder, int depth,
  const char *location, const char *name, bool dirty, const char *text) {
  bool naming = pane.naming && pane.naming_location && !strcmp(pane.naming_location, folder.path);
  if (naming && folder.loaded && !folder.error && !folder.children) {
    MdNotes.name_row(pane, ui, depth);
    return;
  }
  if (MdNotes.folder_problem(pane, ui, folder, depth)) return;
  bool placed = !naming;
  for (MdNoteNode node = folder.children; node; node = node.next) {
    if (!placed && !node.directory) { MdNotes.name_row(pane, ui, depth); placed = true; }
    ui.id (String.new(node.path)) {
      if (node.directory) {
        MdNotes.folder_row(pane, ui, node, depth);
        // Browser folders load asynchronously, so visible ones load before
        // they open; opening one then shows its notes at once.
        if ((node.open || md_browser()) && !node.loaded) node.load();
        if (node.open)
          MdNotes.draw_tree(pane, ui, node, depth + 1, location, name, dirty, text);
      } else {
        bool active = active_note(folder, node, location, name);
        bool row_dirty = active ? dirty :
          pane.paused_dirty && pane.paused_dirty(pane.paused_user, folder.path, node.name);
        MdNotes.note_row(pane, ui, folder, node, depth,
          MdNotes.note_title(pane, node, active, text), active, row_dirty);
      }
    }
  }
  if (!placed) MdNotes.name_row(pane, ui, depth);
}

// Breadcrumb segments for the top folder: names and the folder each opens.
// Native paths start at ~ inside the user's home folder, else at /. Browser
// notes start at "Notes", the top of the browser's storage.
static bool md_inside(const char *path, const char *base) {
  size_t length = base ? strlen(base) : 0;
  return length && !strncmp(path, base, length) &&
    (base[length - 1] == '/' || !path[length] || path[length] == '/');
}

static String md_folder_label(String path) {
  if (md_browser() && !strchr(path, '/')) return "Notes";
  String name = Path.basename(path);
  return name.len() ? name : path;
}

void MdNotes.breadcrumb(MdNotes pane, Array names, Array locations) {
  String path = String.new(pane.tree().root.path);
  String base = "/", label = "/";
  const char *home = getenv("HOME");
  if (pane.browsing_pin()) {
    base = String.new(pane.pinned_folder.base);
    label = md_folder_label(base);
  } else if (md_browser()) {
    int slash = path.find("/");
    base = slash < 0 ? path : path[:slash];
    label = "Notes";
  } else if (md_inside(path, home) && strcmp(home, "/")) {
    base = String.new(home);
    label = "~";
  }
  names.push(label);
  locations.push(base);
  String at = base;
  String rest = path.len() > base.len() ? path[base.len():] : "";
  foreach (String part in rest.split("/")) {
    if (!part.len()) continue;
    at = !strcmp(at, "/") ? "/" + part : at + "/" + part;
    names.push(part);
    locations.push(at);
  }
}

// The breadcrumb names the top folder and each folder above it; a click on a
// segment shows that folder at the top. When the segments do not fit, the
// first one stays and "…" stands for the hidden ones, opening the nearest.
// The + at the end starts a new note in the top folder.
static void MdNotes.draw_path(MdNotes pane, Ui ui) {
  MdNoteTree *tree = pane.tree();
  Array names = [], locations = [];
  pane.breadcrumb(names, locations);
  int count = names.len();
  cui_theme *theme = ui.theme_get();
  float size = theme.text_sm * theme.font_scale;
  cui_rect area = ui.get_rect(ui.make_id("crumbs"));
  float room = area.w > 0 ? area.w : 1e9f, used = 0;
  float widths[count];
  for (int i = 0; i < count; i++) {
    String name = names[i];
    widths[i] = ui.measure_text(CUI_FONT_MEDIUM, size, name, name.len()).width + 12;
    used += widths[i];
  }
  int keep = count;   // segments shown at the end
  if (used > room && count > 2) {
    float ellipsis = ui.measure_text(CUI_FONT_MEDIUM, size, "…", strlen("…")).width + 12;
    used = widths[0] + ellipsis + widths[count - 1];
    keep = 1;
    while (keep + 1 < count - 1 && used + widths[count - keep - 1] <= room)
      used += widths[count - 1 - keep++];
  }
  Array shown = [], targets = [];
  shown.push(names[0]); targets.push(locations[0]);
  if (keep < count - 1) { shown.push("…"); targets.push(locations[count - keep - 1]); }
  for (int i = count - keep; i < count; i++) {
    if (i == 0) continue;
    shown.push(names[i]); targets.push(locations[i]);
  }
  bool crumbs = md_hovered(ui, area);
  cui_id target = ui.make_id("root-folder");
  if (pane.select_root) { pane.requested = target; pane.select_root = false; }
  bool selected = pane.mark_row(target, false, false);
  ui.row (id: "path", width: fill, height: 34, pad_left: MD_NAV_TITLE_PAD, pad_right: MD_NAV_PAD,
      gap: 2, align: center) {
    ui.row (id: "crumbs", width: fill, clip: true, gap: 4, align: center) {
      for (int i = 0; i < shown.len(); i++) {
        if (i > 0 && strcmp(shown[i - 1].str(), "/")) ui.muted("/");
        String label = shown[i];
        bool current = i + 1 == shown.len();
        ui.id (%"path-part-$i") {
          if (current) {
            ui.box (width: fill) ui.item (root, selected: selected) {
              md_row_background(ui, selected);
              ui.text(label, font: medium, size: theme.text_sm, width: fill, nowrap: true);
              if (root.clicked) pane.requested = target;
            }
          }
          else {
            // Keep the first segment on the section-title inset, including when it is a link.
            float width = ceilf(ui.measure_text(CUI_FONT_MEDIUM, size, label, label.len()).width);
            ui.box (width: CUI_PX(width))
            ui.item (parent) {
              md_row_background(ui, false);
              ui.row (width: fill, height: 26, align: center)
                ui.text(label, font: medium, size: theme.text_sm, color: text_secondary);
              if (parent.clicked) { pane.requested = target; pane.reroot(targets[i], NULL); }
            }
          }
        }
      }
    }
    pane.path_control = area;
    if (selected) {
      pane.draw_bookmark(ui, tree.root.path, "");
      pane.draw_new_note(ui, <new-note>, "New note in this folder", tree.root.error != NULL);
    }
  }
  if (crumbs && count > 1) pane.set_hint("Show a parent folder");
}

cui_rect MdNotes.draw_new_note(MdNotes pane, Ui ui, Symbol action, String hint, bool disabled) {
  if (pane.row_tool(ui, CUI_ICON_PLUS, hint, false, disabled)) pane.action = action;
  return ui.last_rect();
}

void MdNotes.draw_breadcrumb(MdNotes pane, Ui ui, bool disabled) {
  ui.disabled (disabled)
    if (pane.tree().root) {
      MdNotes.draw_path(pane, ui);
      pane.section_title = pane.path_control;
    }
}

void MdNotes.draw_body(MdNotes pane, Ui ui, const char *location, const char *name,
  bool dirty, const char *text, bool disabled) {
  MdNoteTree *tree = pane.tree();
  pane.first_note = (cui_rect){0};
  pane.first_folder = (cui_rect){0};
  pane.first_add = (cui_rect){0};
  pane.first_icon = (cui_rect){0};
  pane.name_field = (cui_rect){0};
  ui.disabled (disabled)
  ui.column (width: fill, pad: MD_NAV_PAD, gap: 0) {
    if (tree.root && tree.root.open) MdNotes.draw_tree(pane, ui, tree.root, 0, location, name, dirty, text);
  }
  if (tree.root.busy() || tree.title_operation || tree.pending_folder) ui.request_wakeup(0.02);
}

void MdNotes.draw_picker(MdNotes pane, Ui ui) {
  if (md_browser()) return;
  if (ui.file_picker("notes-folder", pane.picker, pane.folder,
      folders: true, title: "Choose notes folder", start: pane.tree().root ? String.new(pane.tree().root.path) : ".")) {
    pane.reroot(String.new(pane.folder.buffer), NULL);
    ui.request_redraw();
  }
}
