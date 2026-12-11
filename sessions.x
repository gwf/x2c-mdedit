// Session storage owns drafts. MdFile still owns the saved Markdown and its version.
#include "document.x"
#include "session-storage.h"
import "file_store" with FileStore, FileStoreOptions, FileOp, FileVersion, FileResult;
import "md_edit" with MdEditor, MdStyle, MD_SOURCE_CAP;
#include "encoding.x"
#include "digest.x"
#include "json.x"

class MdSession struct {
  MdSession next;
  char id[33], version[33];
  char *location, *name;
  bool dirty, damaged;
} *;

typedef struct MdSessionView {
  unsigned revision;
  int anchor, cursor, source_anchor, source_cursor;
  MdStyle typing;
  bool source;
  float scroll;
} MdSessionView;

MdSession MdSession.new(void) => xcalloc(1, sizeof(struct MdSession));

void MdSession.close(MdSession slot) {
  if (!slot) return;
  free(slot.location);
  free(slot.name);
  xfree(slot);
}

static size_t session_size(const unsigned char *p) =>
  (size_t)p[0] | (size_t)p[1] << 8 | (size_t)p[2] << 16 | (size_t)p[3] << 24;

static void session_put_size(Block out, size_t n) {
  unsigned char bytes[4] = {n, n >> 8, n >> 16, n >> 24};
  out.append(bytes, 4);
}

bool MdSession.describe(MdSession slot, const unsigned char *data, size_t size) {
  if (!data || size < 3 || data[0] > 2) return false;
  if (data[0] == 2) {
    slot.damaged = true;
    return size == 3;
  }
  const char *location = (const char *)data + 1;
  const char *end = memchr(location, 0, size - 1);
  if (!end || end == (const char *)data + size - 1) return false;
  const char *name = end + 1;
  size_t length = size - (name - (const char *)data) - 1;
  if (name[length] || memchr(name, 0, length) || strlen(location) >= 4096 ||
      (bool)*location != (bool)*name || strchr(name, '/') || strchr(name, '\\') ||
      (length && (!strcmp(name, ".") || !strcmp(name, "..") || length >= 4096)) ||
      (*location && !md_browser() && *location != '/') ||
      !String.new(location).is_utf8() || !String.new(name).is_utf8()) return false;
  free(slot.location);
  free(slot.name);
  slot.location = *location ? strdup(location) : NULL;
  slot.name = *name ? strdup(name) : NULL;
  slot.dirty = data[0];
  slot.damaged = false;
  return true;
}

bool MdSession.matches(MdSession slot, const char *location, const char *name) =>
  slot && slot.location && slot.name && location && name &&
  !strcmp(slot.location, location) && !strcmp(slot.name, name);

String session_location(String location) {
  if (!location || md_browser()) return location;
  char *resolved = realpath(location, NULL);
  if (!resolved) return location;
  defer free(resolved);
  return String.new(resolved);
}

MdSession session_catalog(MdSessionOp *operation) {
  size_t left;
  const unsigned char *next = md_session_metadata(operation, &left);
  MdSession first = NULL;
  MdSession *place = &first;
  while (left >= 68) {
    size_t size = session_size(next + 64);
    if (size > left - 68) break;
    MdSession slot = MdSession.new();
    if (slot.describe(next + 68, size)) {
      memcpy(slot.id, next, 32);
      memcpy(slot.version, next + 32, 32);
      *place = slot;
      place = &slot.next;
    } else slot.close();
    next += 68 + size;
    left -= 68 + size;
  }
  return first;
}

MdSessionView session_view(MdEditor editor, float scroll) =>
  (MdSessionView){editor.document.revision, editor.document.anchor,
    editor.document.cursor, editor.document.source.anchor, editor.document.source.cursor,
    editor.document.typing, editor.source_view, scroll};

bool session_same_view(MdSessionView a, MdSessionView b) =>
  a.revision == b.revision && a.anchor == b.anchor && a.cursor == b.cursor &&
  a.source_anchor == b.source_anchor && a.source_cursor == b.source_cursor &&
  a.typing.marks == b.typing.marks && a.typing.kind == b.typing.kind &&
  a.typing.depth == b.typing.depth && a.typing.info == b.typing.info &&
  a.typing.link == b.typing.link &&
  a.source == b.source && a.scroll == b.scroll;

bool session_small(MdEditor editor) =>
  editor.document.history.bytes + (size_t)editor.document.content.length * 8 +
    editor.document.source.length < 1024 * 1024;

MdSessionOp *session_checkpoint(MdSession slot, MdFile file, MdEditor editor, float scroll) {
  Block metadata = auto Block.new(1);
  Block body = auto Block.new(1);
  const char *location = file.store ? file.store.location : (file.location ? file.location : "");
  const char *name = file.name ? file.name : "";
  const char *token = file.resume_version ? file.resume_version : (file.version ? file.version.token : "");
  unsigned char dirty = file.dirty();
  metadata.append(&dirty, 1);
  metadata.append(location, strlen(location) + 1);
  metadata.append(name, strlen(name) + 1);

  body.append("MDA2", 4);
  size_t saved = strlen(file.snapshot) + 1, version = strlen(token) + 1;
  session_put_size(body, saved);
  session_put_size(body, version);
  session_put_size(body, isfinite(scroll) && scroll > 0 ? fminf(scroll * 16, 1600000000) : 0);
  Block intent = auto Block.new(1);
  if (file.phase == <intent>) {
    const char *target_location = file.saving_as ? file.candidate_location : location;
    const char *target_name = file.saving_as ? file.candidate_name : name;
    FileVersion expected = file.saving_as ? file.overwrite : file.version;
    const char *expected_token = expected ? expected.token : "";
    String digest = String.new(file.submitted).sha256();
    intent.append(target_location, strlen(target_location) + 1);
    intent.append(target_name, strlen(target_name) + 1);
    intent.append(expected_token, strlen(expected_token) + 1);
    intent.append(digest, digest.len() + 1);
  }
  session_put_size(body, intent.len());
  body.append(file.snapshot, saved);
  body.append(token, version);
  if (intent.len()) body.append(intent.bytes, intent.len());
  editor.encode_checkpoint(body);
  return md_session_write(slot.id, slot.version[0] ? slot.version : NULL,
    metadata.bytes, metadata.len(), body.bytes, body.len());
}

static const char *session_field(const char **at, size_t *remaining) {
  const char *value = *at;
  const char *end = memchr(value, 0, *remaining);
  if (!end) return NULL;
  *remaining -= end + 1 - value;
  *at = end + 1;
  return value;
}

bool session_restore(MdSessionOp *op, MdSession slot, MdFile file, MdEditor editor,
  float *scroll) {
  size_t size;
  const unsigned char *body = md_session_body(op, &size);
  if (!body || size < 20 || memcmp(body, "MDA2", 4)) return false;
  size_t saved = session_size(body + 4), version = session_size(body + 8);
  size_t intent = session_size(body + 16);
  if (!saved || saved > MD_SOURCE_CAP || saved > size - 20 ||
      !version || version > 128 || version > size - 20 - saved ||
      intent > size - 20 - saved - version) return false;
  const char *snapshot = (const char *)body + 20;
  const char *token = snapshot + saved;
  if (snapshot[saved - 1] || memchr(snapshot, 0, saved - 1) ||
      token[version - 1] || memchr(token, 0, version - 1)) return false;
  const char *destination = NULL;
  bool known_save = false;
  if (intent) {
    const char *at = token + version;
    size_t remaining = intent;
    const char *target_location = session_field(&at, &remaining);
    destination = session_field(&at, &remaining);
    const char *expected = session_field(&at, &remaining);
    const char *digest = session_field(&at, &remaining);
    if (!target_location || !destination || !expected || !digest || remaining) return false;
    known_save = file.version && slot.matches(target_location, destination) &&
      strcmp(file.version.token, expected) && !strcmp(file.text.text().sha256(), digest);
    if (known_save) {
      snapshot = file.text.text();
      token = file.version.token;
    }
  }
  size_t offset = 20 + saved + version + intent;
  if (!editor.load_checkpoint(body + offset, size - offset, file.text.buffer, file.text.capacity))
    return false;
  *scroll = session_size(body + 12) / 16.0f;
  free(file.snapshot);
  file.snapshot = strdup(snapshot);
  if (slot.name && (!file.version || strcmp(file.version.token, token))) {
    file.resume_version = strdup(token);
    if (!file.name) {
      file.name = strdup(slot.name);
      file.location = strdup(slot.location);
    }
    file.message(<warning>, "The saved file changed. Use Save As to keep this draft.");
  }
  if (destination && !known_save)
    file.message(<warning>, %"A save to “$(String.new(destination))” was interrupted. Check the destination before replacing it.");
  file.dialog = 0;
  return true;
}

// The ordered shortcuts use a separate record and share the checkpoint writer.
typedef struct MdPin { char *location, *name; } MdPin;

class MdPins struct {
  Block items;
  MdSessionOp *op;
  char version[33];
  const char *warning;
  bool loaded, writing;
} *;

MdPins MdPins.new(void) {
  MdPins pins = xcalloc(1, sizeof *pins);
  pins.items = Block.new(sizeof(MdPin));
  return pins;
}

static void md_free_pins(Block items) {
  MdPin *rows = items.bytes;
  for (size_t i = 0; i < items.length; i++) {
    free(rows[i].location);
    free(rows[i].name);
  }
  items.free();
}

void MdPins.close(MdPins pins) {
  md_session_close(pins.op);
  md_free_pins(pins.items);
  xfree(pins);
}

static int md_pin_index(Block items, const char *location, const char *name) {
  const MdPin *rows = items.bytes;
  for (int i = 0; i < items.length; i++)
    if (!strcmp(rows[i].location, location) && !strcmp(rows[i].name, name)) return i;
  return -1;
}

static bool md_read_pins(Block items, const unsigned char *bytes, size_t length) {
  if (!bytes || !length || memchr(bytes, 0, length)) return false;
  char *json = strndup((const char *)bytes, length);
  if (!json) return false;
  defer free(json);
  Pool.open();
  defer Pool.close();
  try {
    Map root = Json.parse(String.new(json)).map();
    if (root["version"].int() != 1) return false;
    Array rows = root["pins"].array();
    for (int i = 0; i < rows.len(); i++) {
      Map row = rows[i].map();
      String location = row["location"].str(), name = row["name"].str();
      const char *filename = name ? name : "";
      if (!location.len() || location.len() != strlen(location) ||
          name.len() != strlen(filename) || strchr(filename, '/') ||
          !strcmp(filename, ".") || !strcmp(filename, "..") ||
          md_pin_index(items, location, filename) >= 0) return false;
      MdPin pin = {strdup(location), strdup(filename)};
      items.push(&pin);
    }
    return true;
  }
  catch %(*): { return false; }
}

void MdPins.read_from_store(MdPins pins) {
  pins.op = md_session_read(MD_PINS_KEY);
  if (!pins.op) pins.warning = "Could not load pins.";
}

bool MdPins.tick(MdPins pins) {
  if (!pins.op) return false;
  int status = md_session_status(pins.op);
  if (status == MD_SESSION_PENDING) return false;
  MdSessionOp *op = pins.op;
  pins.op = NULL;
  defer md_session_close(op);
  bool writing = pins.writing;
  pins.writing = false;
  if (status == MD_SESSION_OK) {
    size_t length = 0;
    const unsigned char *bytes = md_session_body(op, &length);
    Block items = Block.new(sizeof(MdPin));
    if (md_read_pins(items, bytes, length)) {
      md_free_pins(pins.items);
      pins.items = items;
      memcpy(pins.version, md_session_version(op), sizeof pins.version);
      pins.loaded = true;
      return true;
    }
    md_free_pins(items);
  } else if (status == MD_SESSION_MISSING && !writing) {
    md_free_pins(pins.items);
    pins.items = Block.new(sizeof(MdPin));
    pins.version[0] = 0;
    pins.loaded = true;
    return true;
  } else if (writing && (status == MD_SESSION_CONFLICT || status == MD_SESSION_UNCERTAIN)) {
    pins.loaded = false;
    pins.warning = status == MD_SESSION_CONFLICT ? "Pins changed in another window. Try again."
      : "Could not confirm the pin change.";
    pins.read_from_store();
    return true;
  }
  pins.warning = writing ? "Could not save the pin change." : "Could not load pins.";
  return true;
}

bool MdPins.editable(MdPins pins) => pins.loaded && !pins.op;

static Map md_pin_json(const MdPin *pin) =>
  {"location": String.new(pin->location), "name": String.new(pin->name)};

static void MdPins.change(MdPins pins, int index, int destination, const MdPin *addition) {
  if (!pins.editable()) return;
  int count = pins.items.length;
  const MdPin *items = pins.items.bytes;
  if (!addition && (index < 0 || index >= count || destination >= count || destination == index)) return;
  Array rows = [];
  for (int i = 0; i < count; i++) {
    if (i == index) continue;
    if (index >= 0 && destination >= 0 && i - (i > index) == destination)
      rows.push(md_pin_json(&items[index]));
    rows.push(md_pin_json(&items[i]));
  }
  if (index >= 0 && destination == count - 1) rows.push(md_pin_json(&items[index]));
  if (addition) rows.push(md_pin_json(addition));
  Map root = {"version": 1, "pins": rows};
  String json = ((Var)root).json();
  pins.op = md_session_write(MD_PINS_KEY, pins.version[0] ? pins.version : NULL,
    "PIN", 3, json, json.len());
  pins.writing = pins.op != NULL;
  pins.warning = pins.op ? NULL : "Could not save the pin change.";
}

void MdPins.pin(MdPins pins, const char *location, const char *name) {
  if (md_pin_index(pins.items, location, name) >= 0) return;
  MdPin addition = {(char *)location, (char *)name};
  pins.change(-1, -1, &addition);
}

void MdPins.move(MdPins pins, int index, int destination) {
  pins.change(index, destination, NULL);
}

bool MdPins.has_pin(MdPins pins, const char *location, const char *name) =>
  md_pin_index(pins.items, location, name) >= 0;

void MdPins.toggle_pin(MdPins pins, const char *location, const char *name) {
  int index = md_pin_index(pins.items, location, name);
  if (index < 0) pins.pin(location, name);
  else pins.move(index, -1);
}

// Each record is durable before its file moves. On restart, only records
// whose hidden file exists appear in Trash.
class MdTrash struct {
  MdSession entries, scan, item;
  MdSessionOp *record;
  FileStore store;
  FileOp operation;
  FileVersion expected;
  Symbol action, phase;
  const char *error;
  bool ready;
} *;

MdTrash MdTrash.new(void) => xcalloc(1, sizeof(struct MdTrash));

static void MdTrash.release_operation(MdTrash trash) {
  md_session_close(trash.record); trash.record = NULL;
  trash.operation = trash.operation.close();
  trash.store = trash.store.close();
  trash.expected = trash.expected.close();
  trash.item.close(); trash.item = NULL;
  trash.action = trash.phase = 0;
}

void MdTrash.close(MdTrash trash) {
  trash.release_operation();
  while (trash.entries) {
    MdSession item = trash.entries;
    trash.entries = item.next;
    item.close();
  }
  while (trash.scan) {
    MdSession item = trash.scan;
    trash.scan = item.next;
    item.close();
  }
  xfree(trash);
}

static String md_trash_name(MdSession item) => String.format(".mdedit-trash-%s", item.id);

bool MdTrash.contains_file(MdTrash trash, const char *location, const char *name) {
  if (!location || !name) return false;
  String canonical = NULL;
  for (MdSession item = trash.entries; item; item = item.next) {
    if (strcmp(item.name, name)) continue;
    if (!strcmp(item.location, location)) return true;
    if (!canonical) canonical = session_location(String.new(location));
    if (!strcmp(item.location, canonical)) return true;
  }
  return false;
}

static void MdTrash.open_folder(MdTrash trash) {
  trash.phase = <directory>;
  trash.operation = FileStore.open((FileStoreOptions){Symbol.new(md_storage_backend()),
    String.new(trash.item.location)});
}

static void MdTrash.next_scan(MdTrash trash) {
  trash.release_operation();
  if (!trash.scan) { trash.ready = true; return; }
  trash.item = trash.scan;
  trash.scan = trash.item.next;
  trash.item.next = NULL;
  trash.action = <scan>;
  trash.open_folder();
}

void MdTrash.load(MdTrash trash) {
  trash.action = <scan>;
  trash.phase = <index>;
  trash.record = md_trash_list();
}

bool MdTrash.start_move(MdTrash trash, String location, String name, FileVersion expected) {
  if (!trash.ready || trash.action || !location || !name || trash.contains_file(location, name)) return false;
  trash.item = MdSession.new();
  if (!md_session_id(trash.item.id)) {
    trash.release_operation();
    trash.error = "Could not allocate a Trash entry.";
    return false;
  }
  trash.item.location = strdup(location);
  trash.item.name = strdup(name);
  trash.expected = expected ? expected.copy() : NULL;
  trash.action = <trash>;
  trash.error = NULL;
  trash.open_folder();
  return true;
}

bool MdTrash.start_restore(MdTrash trash, const char *id) {
  if (!trash.ready || trash.action) return false;
  MdSession entry = trash.entries;
  while (entry && strcmp(entry.id, id)) entry = entry.next;
  if (!entry) return false;
  trash.item = MdSession.new();
  memcpy(trash.item.id, entry.id, sizeof entry.id);
  memcpy(trash.item.version, entry.version, sizeof entry.version);
  trash.item.location = strdup(entry.location);
  trash.item.name = strdup(entry.name);
  trash.action = <restore>;
  trash.error = NULL;
  trash.open_folder();
  return true;
}

static void MdTrash.add_visible_item(MdTrash trash) {
  trash.item.next = trash.entries;
  trash.entries = trash.item;
  trash.item = NULL;
}

static void MdTrash.remove_visible_item(MdTrash trash) {
  MdSession *at = &trash.entries;
  while (*at && strcmp((*at).id, trash.item.id)) at = &(*at).next;
  if (!*at) return;
  MdSession entry = *at;
  *at = entry.next;
  entry.close();
}

static void MdTrash.move_file(MdTrash trash) {
  String name = String.new(trash.item.name), hidden = md_trash_name(trash.item);
  bool erasing = trash.action == <trash>;
  trash.phase = <move>;
  trash.operation = trash.store.move(erasing ? name : hidden, trash.expected, erasing ? hidden : name);
}

static void MdTrash.log_new_item(MdTrash trash) {
  unsigned char clean = 0;
  auto Block metadata = Block.new(1);
  metadata.append(&clean, 1);
  const char *location = trash.item.location, *name = trash.item.name;
  metadata.append(location, strlen(location) + 1);
  metadata.append(name, strlen(name) + 1);
  trash.phase = <log>;
  trash.record = md_trash_add(trash.item.id, metadata.bytes, metadata.len());
}

static Symbol MdTrash.fail_move(MdTrash trash, const char *message) {
  trash.error = message;
  trash.release_operation();
  return <failed>;
}

/** Returns a completed mutation to the app once. Catalog validation can span frames. */
Symbol MdTrash.tick(MdTrash trash) {
  if (!trash.action) return 0;
  if (trash.phase == <index> || trash.phase == <log> || trash.phase == <cleanup>) {
    int status = md_session_status(trash.record);
    if (status == MD_SESSION_PENDING) return 0;
    if (trash.phase == <index>) {
      if (status == MD_SESSION_OK) trash.scan = session_catalog(trash.record);
      else if (status != MD_SESSION_MISSING) trash.error = "Could not load Trash.";
      trash.next_scan();
      return 0;
    }
    if (trash.phase == <cleanup>) {
      // A stale record is harmless: startup verifies the hidden file before listing it.
      trash.release_operation();
      return <restored>;
    }
    if (status != MD_SESSION_OK)
      return trash.fail_move("Could not record the original location. The note was kept.");
    memcpy(trash.item.version, md_session_version(trash.record), sizeof trash.item.version);
    md_session_close(trash.record); trash.record = NULL;
    trash.move_file();
    return 0;
  }
  if (trash.operation.poll() != <done>) return 0;
  auto FileOp operation = trash.operation;
  trash.operation = NULL;
  const FileResult *result = operation.result();
  Symbol status = result.status;
  if (trash.action == <scan>) {
    if (trash.phase == <directory> && status == <ok>) {
      trash.store = operation.take_store();
      trash.operation = trash.store.read(md_trash_name(trash.item), 0);
      trash.phase = <check>;
    } else {
      if (trash.phase == <check> && (status == <ok> || status == <large>)) trash.add_visible_item();
      trash.next_scan();
    }
    return 0;
  }
  if (status != <ok>) {
    if (status == <uncertain>)
      return trash.fail_move("Could not confirm the move. The Trash recovery record was kept.");
    if (trash.action == <trash> && trash.phase == <move>)
      md_session_close(md_trash_remove(trash.item.id, trash.item.version));
    if (status == <conflict> && trash.action == <restore>)
      return trash.fail_move("Could not restore the note. The original name might already be in use.");
    return trash.fail_move(trash.action == <trash> ?
      "Could not move the note to Trash. The note was kept." : "Could not restore the note from Trash.");
  }
  if (trash.phase == <directory>) {
    trash.store = operation.take_store();
    if (trash.expected) trash.log_new_item();
    else {
      String name = trash.action == <trash> ? String.new(trash.item.name) : md_trash_name(trash.item);
      trash.operation = trash.store.read(name, MD_SOURCE_CAP - 1);
      trash.phase = <read>;
    }
  } else if (trash.phase == <read>) {
    trash.expected = result.version.copy();
    if (trash.action == <trash>) trash.log_new_item();
    else trash.move_file();
  } else if (trash.phase == <move>) {
    if (trash.action == <restore>) {
      trash.remove_visible_item();
      // Keep the recovery record if a crash could roll back the rename.
      if (result.durability != <synced>) {
        trash.release_operation();
        return <restored>;
      }
      trash.record = md_trash_remove(trash.item.id, trash.item.version);
      trash.phase = <cleanup>;
    } else {
      trash.add_visible_item();
      trash.release_operation();
      return <trashed>;
    }
  }
  return 0;
}
