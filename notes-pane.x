// App-owned navigation. File contents and conditional saves stay in MdFile.
import "x2cui" with Ui, TextField;
import "file_store" with FileStore, FileStoreOptions, FileOp, FileResult;
#include "path.x"
#include "platform.h"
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

#define MD_NOTES_HISTORY 64
#define MD_NOTES_INDENT 16

class MdNotes struct {
  bool open, picker, naming;
  Symbol action;
  float ratio;
  MdNoteNode root, title_node;
  FileOp title_operation;
  TextField folder, new_name;
  char *pending_folder, *pending_reveal, *selected_location, *selected_name, *suggested_name;
  // naming_location is the folder that receives a new note; add_location is a
  // folder's + request for the app to handle after drawing.
  char *naming_location, *add_location, *home;
  // What the hovered row or control does, shown in the sidebar footer.
  char hint[512];
  // Folders shown at the top of the tree, for Back and Forward.
  char *history[MD_NOTES_HISTORY];
  int history_count, history_at;
  cui_rect rect, first_note, header_rect, toggle_control, back_control, forward_control,
    reload_control, home_control, open_control, path_control, new_control, name_field,
    first_folder, first_icon, first_add, footer_rect;
} *;

MdNotes MdNotes.new(void) {
  MdNotes pane = xcalloc(1, sizeof *pane);
  pane.ratio = 0.26f;
  pane.folder = TextField.new(4096);
  pane.new_name = TextField.new(256);
  return pane;
}

void MdNotes.close(MdNotes pane) {
  if (!pane) return;
  pane.title_operation.close(); pane.root.close();
  xfree(pane.folder.buffer); xfree(pane.folder);
  xfree(pane.new_name.buffer); xfree(pane.new_name);
  free(pane.pending_folder); free(pane.pending_reveal); free(pane.selected_location); free(pane.selected_name);
  free(pane.suggested_name); free(pane.naming_location); free(pane.add_location);
  free(pane.home);
  for (int i = 0; i < pane.history_count; i++) free(pane.history[i]);
  xfree(pane);
}

static bool markdown_name(const char *name) {
  const char *extension = strrchr(name, '.');
  return extension && (!strcasecmp(extension, ".md") || !strcasecmp(extension, ".markdown"));
}

static void append_note(MdNoteNode parent, MdNoteNode *last,
  String name, String path, bool directory) {
  MdNoteNode node = MdNoteNode.new(name, path, directory);
  if (*last) (*last).next = node;
  else parent.children = node;
  *last = node;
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
  MdNoteNode folder = find_folder(pane.root, location);
  String name = stem + ".md";
  for (int i = 2; folder_has(folder, name); i++) name = %"$stem $i.md";
  return name;
}

/** Adds a note the app just created or duplicated, keeping the folder sorted. */
void MdNotes.ensure_listed(MdNotes pane, const char *location, const char *name) {
  MdNoteNode folder = find_folder(pane.root, location);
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
  if (!pane.root || pane.root.error) return;
  MdNoteNode folder = location ? find_folder(pane.root, location) : pane.root;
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

void MdNoteNode.load(MdNoteNode node);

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
        append_note(node, &last, name, path, directory);
      }
  } catch %(*): { node.error = strdup("Could not read this folder. Use Reload to retry."); }
}

/** Records `location` as the newest history entry and drops forward entries. */
void MdNotes.remember(MdNotes pane, const char *location) {
  if (pane.history_count && !strcmp(pane.history[pane.history_at], location)) return;
  for (int i = pane.history_at + 1; i < pane.history_count; i++) free(pane.history[i]);
  pane.history_count = pane.history_count ? pane.history_at + 1 : 0;
  if (pane.history_count == MD_NOTES_HISTORY) {
    free(pane.history[0]);
    memmove(pane.history, pane.history + 1, (MD_NOTES_HISTORY - 1) * sizeof *pane.history);
    pane.history_count--;
  }
  pane.history[pane.history_count] = strdup(location);
  pane.history_at = pane.history_count++;
}

void MdNotes.set_root(MdNotes pane, String location) {
  pane.title_operation = pane.title_operation.close();
  pane.title_node = NULL;
  pane.root.close();
  if (!md_browser()) location = Path.absolute(location);
  int slash = location.rfind("/");
  String name = !md_browser() ? Path.basename(location)
    : slash < 0 ? "Browser notes" : location[slash + 1:];
  pane.root = MdNoteNode.new(name, location, true);
  pane.root.open = true;
  pane.root.load();
  if (!pane.home) pane.home = strdup(location);
  if (!pane.history_count) pane.remember(location);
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
      if (name[0] != '.') append_note(node, &last, name, name, false);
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
  if (pane.title_operation && pane.title_operation.poll() == <done>) {
    auto FileOp operation = pane.title_operation;
    pane.title_operation = NULL;
    const FileResult *result = operation.result();
    if (pane.title_node && result.status == <ok>)
      pane.title_node.title = md_note_title(result.bytes, result.length);
    pane.title_node = NULL;
  }
  if (!md_browser() || pane.title_operation || !pane.root) return;
  MdNoteNode folder = pane.root;
  MdNoteNode node = untitled_note(folder, &folder);
  if (!node) return;
  node.titled = true;
  pane.title_node = node;
  pane.title_operation = folder.store.read(String.new(node.name), 65535);
}

// Runs before widgets are submitted, so refreshing never frees a drawn label.
void MdNotes.tick(MdNotes pane) {
  if (pane.pending_folder) {
    pane.set_root(String.new(pane.pending_folder));
    free(pane.pending_folder); pane.pending_folder = NULL;
  }
  if (pane.root && md_browser()) pane.root.poll();
  // Going up keeps the former root expanded, so the reader keeps their place.
  if (pane.pending_reveal && pane.root && pane.root.loaded) {
    for (MdNoteNode node = pane.root.children; node; node = node.next)
      if (node.directory && !strcmp(node.path, pane.pending_reveal)) {
        node.open = true;
        if (!node.loaded) node.load();
      }
    free(pane.pending_reveal); pane.pending_reveal = NULL;
  }
  MdNotes.tick_titles(pane);
}

/** The parent folder can become the root, except above the home folder, "/",
    or the browser library. */
bool MdNotes.can_go_up(MdNotes pane) {
  if (!pane.root || pane.pending_folder) return false;
  if (md_browser()) return strchr(pane.root.path, '/') != NULL;
  const char *home = getenv("HOME");
  return strcmp(pane.root.path, "/") && !(home && !strcmp(pane.root.path, home));
}

/** Re-roots the tree at `location` before the next frame draws. The
    folder at `reveal`, if shown there, opens. History is unchanged. */
void MdNotes.reroot(MdNotes pane, String location, const char *reveal) {
  free(pane.pending_folder); free(pane.pending_reveal);
  pane.pending_folder = strdup(location);
  pane.pending_reveal = reveal ? strdup(reveal) : NULL;
}

/** Shows `location` at the top of the tree and records it for Back. */
void MdNotes.navigate(MdNotes pane, String location, const char *reveal) {
  pane.reroot(location, reveal);
  pane.remember(location);
}

void MdNotes.go_up(MdNotes pane) {
  if (!pane.can_go_up()) return;
  String path = String.new(pane.root.path);
  pane.navigate(md_browser() ? path[:path.rfind("/")] : Path.dirname(path), pane.root.path);
}

bool MdNotes.can_go_back(MdNotes pane) => pane.history_at > 0;
bool MdNotes.can_go_forward(MdNotes pane) => pane.history_at + 1 < pane.history_count;
bool MdNotes.at_home(MdNotes pane) =>
  !pane.home || (pane.root && !strcmp(pane.root.path, pane.home));

void MdNotes.go_back(MdNotes pane) {
  if (!pane.can_go_back()) return;
  pane.history_at--;
  pane.reroot(String.new(pane.history[pane.history_at]), NULL);
}

void MdNotes.go_forward(MdNotes pane) {
  if (!pane.can_go_forward()) return;
  pane.history_at++;
  pane.reroot(String.new(pane.history[pane.history_at]), NULL);
}

void MdNotes.go_home(MdNotes pane) {
  if (!pane.at_home()) pane.navigate(String.new(pane.home), NULL);
}

static void MdNotes.select(MdNotes pane, String location, String name) {
  free(pane.selected_location); free(pane.selected_name);
  pane.selected_location = strdup(location);
  pane.selected_name = strdup(name);
}

static bool active_note(MdNoteNode folder, MdNoteNode note,
  const char *location, const char *name) =>
  location && name && !strcmp(location, folder.path) && !strcmp(name, note.name);

// Hover uses the previous frame's rectangle, so actions can appear before the row.
static bool md_hovered(Ui ui, cui_rect rect) {
  cui_vec2 mouse = ui.mouse_pos();
  return !ui.is_disabled() && rect.w > 0 && mouse.x >= rect.x && mouse.x < rect.x + rect.w &&
    mouse.y >= rect.y && mouse.y < rect.y + rect.h;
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

static void MdNotes.set_hint(MdNotes pane, String hint) {
  snprintf(pane.hint, sizeof pane.hint, "%s", hint);
}

// The icon's left edge inside a tree row, measured from the row's own edge.
#define MD_FOLDER_ICON_X 23
#define MD_FOLDER_ICON 22

typedef struct MdFolderIcon { bool hovered, open; } MdFolderIcon;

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
  cui_color color = ui.color_of(foreground);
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
// tree. A hovered row shows a + button that starts a new note in the folder.
static void MdNotes.folder_row(MdNotes pane, Ui ui, MdNoteNode node, int depth) {
  bool hovered = md_hovered(ui, ui.get_rect(ui.make_id("row")));
  bool adding = md_hovered(ui, ui.get_rect(ui.make_id("add")));
  MdFolderIcon icon = {md_hovered(ui, ui.get_rect(ui.make_id("icon"))), node.open};
  bool clicked = false, add = false, top = false;
  ui.box (id: "row", dir: CUI_STACK, width: fill) {
    ui.box (width: fill, pad_left: depth * MD_NOTES_INDENT) {
      ui.tree (String.new(node.name), NULL, leaf: true,
               icon: node.open ? CUI_ICON_FOLDER_OPEN : CUI_ICON_FOLDER) { }
      clicked = ui.tree_clicked();
      if (!pane.first_folder.w) pane.first_folder = ui.last_rect();
    }
    ui.row (width: fill, height: fill, align: center,
            pad_left: depth * MD_NOTES_INDENT + MD_FOLDER_ICON_X) {
      top = ui.canvas("icon", CUI_PX(MD_FOLDER_ICON), CUI_PX(MD_FOLDER_ICON),
                      md_paint_folder, &icon, sizeof icon).clicked;
      if (!pane.first_icon.w) pane.first_icon = ui.last_rect();
    }
    if (hovered)
      ui.row (width: fill, height: fill, justify: CUI_JUSTIFY_END, align: center, pad_right: 4) {
        ui.box (id: "add") add = ui.icon_button(CUI_ICON_PLUS, variant: ghost, size: sm);
        if (!pane.first_add.w) pane.first_add = ui.last_rect();
      }
  }
  String name = String.new(node.name);
  if (icon.hovered) pane.set_hint("Show “" + name + "” at the top");
  else if (adding) pane.set_hint("New note in “" + name + "”");
  else if (hovered) pane.set_hint((node.open ? "Close “" : "Open “") + name + "”");
  if (add) {
    free(pane.add_location);
    pane.add_location = strdup(node.path);
    pane.action = <new-note>;
  } else if (top) {
    pane.navigate(String.new(node.path), NULL);
  } else if (clicked) {
    node.open = !node.open;
    if (node.open && !node.loaded) node.load();
  }
}

static void MdNotes.note_row(MdNotes pane, Ui ui, MdNoteNode folder, MdNoteNode node,
  int depth, String label, bool active, bool dirty) {
  bool hovered = md_hovered(ui, ui.get_rect(ui.make_id("note")));
  if (hovered && !active) pane.set_hint("Open “" + label + "”");
  if (active && dirty) label = label + "  •";
  bool clicked = false;
  ui.box (id: "note", width: fill, pad_left: depth * MD_NOTES_INDENT) {
    ui.tree (label, NULL, leaf: true, icon: CUI_ICON_FILE_TEXT, selected: active) { }
    clicked = ui.tree_clicked();
    if (!pane.first_note.w) pane.first_note = ui.last_rect();
  }
  ui.context_menu ("note-menu") {
    if (ui.menu_item("Open", icon: CUI_ICON_FILE_TEXT, disabled: active)) clicked = true;
    if (ui.menu_item("Duplicate", icon: CUI_ICON_COPY, disabled: !active))
      pane.action = <duplicate>;
  }
  if (clicked) MdNotes.select(pane, String.new(folder.path), String.new(node.name));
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
  bool top = folder == pane.root;
  if (folder.error) {
    if (top) ui.text(String.new(folder.error));
    else md_status_row(ui, depth, "Folder unavailable", CUI_ICON_TRIANGLE_ALERT);
    return true;
  }
  // A folder draws nothing until it loads: a loading row would only flash.
  if (!folder.loaded) return true;
  if (folder.children) return false;
  if (top) ui.muted(md_browser() ? "No saved Markdown notes yet." : "No Markdown notes in this folder.");
  else md_status_row(ui, depth, "Empty folder", CUI_ICON_MINUS);
  return true;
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
        MdNotes.note_row(pane, ui, folder, node, depth,
          MdNotes.note_title(pane, node, active, text), active, dirty);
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
  return length && !strncmp(path, base, length) && (!path[length] || path[length] == '/');
}

void MdNotes.breadcrumb(MdNotes pane, Array names, Array locations) {
  String path = String.new(pane.root.path);
  String base = "/", label = "/";
  const char *home = getenv("HOME");
  if (md_browser()) {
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
  Array names = [], locations = [];
  pane.breadcrumb(names, locations);
  int count = names.len();
  cui_theme *theme = ui.theme_get();
  float size = theme.text_body * theme.font_scale;
  cui_rect area = ui.get_rect(ui.make_id("crumbs"));
  float room = area.w > 0 ? area.w : 1e9f, used = 0;
  float widths[count];
  for (int i = 0; i < count; i++) {
    String name = names[i];
    widths[i] = ui.measure_text(CUI_FONT_BODY, size, name, name.len()).width + 22;
    used += widths[i];
  }
  int keep = count;   // segments shown at the end
  if (used > room && count > 2) {
    float ellipsis = ui.measure_text(CUI_FONT_BODY, size, "…", strlen("…")).width + 22;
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
  bool crumbs = md_hovered(ui, ui.get_rect(ui.make_id("crumbs")));
  bool adding = md_hovered(ui, ui.get_rect(ui.make_id("path-add")));
  ui.row (width: fill, pad_left: 12, pad_right: 6, pad_top: 6, pad_bottom: 2, gap: 2, align: center) {
    int clicked = -1;
    ui.box (id: "crumbs", width: fill, clip: true) clicked = ui.breadcrumb(shown);
    pane.path_control = ui.last_rect();
    if (clicked >= 0 && clicked + 1 < shown.len()) pane.navigate(targets[clicked], NULL);
    ui.box (id: "path-add")
      if (ui.icon_button(CUI_ICON_PLUS, variant: ghost, size: sm,
                         disabled: !pane.root || pane.root.error))
        pane.action = <new-note>;
    pane.new_control = ui.last_rect();
  }
  String top = names[count - 1];
  if (adding) pane.set_hint("New note in “" + top + "”");
  else if (crumbs && count > 1) pane.set_hint("Show a parent folder");
}

void MdNotes.draw_body(MdNotes pane, Ui ui, const char *location, const char *name,
  bool dirty, const char *text, bool disabled) {
  pane.first_note = (cui_rect){0};
  pane.first_folder = (cui_rect){0};
  pane.first_add = (cui_rect){0};
  pane.first_icon = (cui_rect){0};
  pane.name_field = (cui_rect){0};
  pane.hint[0] = 0;
  ui.disabled (disabled)
  ui.column (width: fill, height: fill, gap: 0) {
    if (pane.root) MdNotes.draw_path(pane, ui);
    ui.scroll (id: "note-navigation", width: fill, height: fill, pad: 8) {
      if (pane.root)
        MdNotes.draw_tree(pane, ui, pane.root, 0, location, name, dirty, text);
    }
  }
  if (pane.root.busy() || pane.title_operation || pane.pending_folder) ui.request_wakeup(0.02);
}

void MdNotes.draw_picker(MdNotes pane, Ui ui) {
  if (md_browser()) return;
  if (ui.file_picker("notes-folder", pane.picker, pane.folder,
      folders: true, title: "Choose notes folder", start: pane.root ? String.new(pane.root.path) : ".")) {
    pane.navigate(String.new(pane.folder.buffer), NULL);
    ui.request_redraw();
  }
}
