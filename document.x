/* One document, conditional saves, and pending application commands. */
import "x2cui" with TextField;
import "md_edit" with MdDocument;
import "file_store" with FileStore, FileStoreOptions, FileOp, FileVersion, FileResult;
#include "path.x"
#include "encoding.x"
#include "platform.h"

class MdFile struct {
  TextField text, directory, path;
  Symbol backend, dialog, pending, phase, exit_response;
  FileStore store, candidate;
  FileVersion version, overwrite;
  FileOp operation, listing;
  char *location, *name, *snapshot, *submitted, *status, *resume_version;
  char *candidate_location, *candidate_name;
  char *note_location, *note_name;
  bool saving_as, replaced, select_on_open, protect_save, replace_on_save;
  // An open or create the app started itself (a sidebar note, a launch file)
  // shows no Open or Save dialog while it reads or writes; errors still show.
  bool staged;
  Symbol status_kind;
  unsigned status_revision, save_revision;
} *;

void MdFile.free(MdFile file) => file.close();

MdFile MdFile.new(size_t capacity, String initial) {
  auto MdFile file = xcalloc(1, sizeof *file);
  file.text = TextField.new(capacity);
  file.directory = TextField.new(4096);
  file.path = TextField.new(4096);
  if (initial) file.text.set(initial);
  file.snapshot = md_copy(file.text.buffer);
  file.backend = Symbol.new(md_storage_backend());
  file.directory.set(md_home_screen() ? "MDEdit.offline.documents.v1" :
    md_browser() ? "MDEdit.documents.v1" : Path.absolute("."));
  MdFile result = file;
  file = NULL;
  return result;
}

void MdFile.close(MdFile file) {
  if (!file) return;
  file.operation.close();
  file.listing.close();
  file.version.close();
  file.overwrite.close();
  file.store.close();
  file.candidate.close();
  md_field_free(file.text);
  md_field_free(file.directory);
  md_field_free(file.path);
  free(file.location); free(file.name); free(file.snapshot);
  free(file.submitted); free(file.status);
  free(file.resume_version);
  free(file.candidate_location); free(file.candidate_name);
  free(file.note_location); free(file.note_name);
  xfree(file);
}

bool MdFile.dirty(MdFile file) => strcmp(file.text.buffer, file.snapshot) != 0;
bool MdFile.busy(MdFile file) => file.operation != NULL || file.phase == <intent>;

void MdFile.remember(MdFile file) { md_set(&file.snapshot, file.text.buffer); }

void MdFile.message(MdFile file, Symbol kind, String text) {
  md_set(&file.status, text);
  file.status_kind = kind;
  file.status_revision++;
}

/** The same commands serve buttons, shortcuts, and native exit requests. */
void MdFile.command(MdFile file, Symbol command) {
  if (file.busy()) {
    if (command == <close> || command == <quit>) file.pending = command;
    return;
  }
  if (file.status_kind != <warning>) file.message(0, NULL);
  if (command == <save>) { file.save(); return; }
  if (command == <save-as>) { file.choose(<save>); return; }
  if (command != <new> && command != <open> && command != <note> && command != <create> &&
      command != <close> && command != <quit>)
    raise %(bad-arg (operation "MDEdit.command") (command $command));
  file.exit_response = 0;
  file.pending = command;
  if (file.dirty()) file.dialog = <unsaved>;
  else file.proceed();
}

void MdFile.cancel(MdFile file) {
  if (file.busy() && (file.phase == <write> || file.phase == <intent>)) return;
  file.operation = file.operation.close();
  file.phase = 0;
  file.select_on_open = false;
  if (file.pending == <close> || file.pending == <quit>) file.exit_response = <cancel>;
  file.pending = 0;
  free(file.note_location); file.note_location = NULL;
  free(file.note_name); file.note_name = NULL;
  file.dialog = 0;
  if (file.status_kind != <warning>) file.message(0, NULL);
  file.overwrite = file.overwrite.close();
  file.listing = file.listing.close();
  file.candidate = file.candidate.close();
}

void MdFile.discard(MdFile file) { file.proceed(); }

void MdFile.choose(MdFile file, Symbol dialog) {
  file.dialog = dialog;
  if (file.name) file.path.set(String.new(file.name));
  else file.path.buffer[0] = 0;
  if (file.location) file.directory.set(String.new(file.location));
  if (file.backend == <browser>) file.browse();
}

void MdFile.browse(MdFile file) {
  if (file.busy()) return;
  file.listing = file.listing.close();
  file.candidate = file.candidate.close();
  md_set(&file.candidate_location, file.directory.buffer);
  file.phase = <directory>;
  file.operation = FileStore.open((FileStoreOptions){file.backend, file.directory.text()});
}

/** Uses the chosen directory/name without replacing the live document yet. */
void MdFile.select(MdFile file) {
  if (file.busy() || !file.candidate) return;
  if (!file.path.buffer[0]) { file.message(<error>, "Enter a file name."); return; }
  if (strcmp(file.directory.buffer, file.candidate_location)) {
    file.message(<error>, "Load the changed folder before selecting a file.");
    return;
  }
  md_set(&file.candidate_name, file.path.buffer);
  file.phase = file.dialog == <open> ? <load> : <probe>;
  if (file.phase == <probe>) md_set(&file.submitted, file.text.buffer);
  file.operation = file.candidate.read(file.path.text(), file.text.capacity - 1);
}

/** Explicit confirmation still uses the version just inspected. */
void MdFile.confirm_replace(MdFile file) {
  if (file.busy() || !file.overwrite) return;
  file.write(true);
}

void MdFile.save(MdFile file) {
  if (file.busy()) return;
  if (file.resume_version) {
    file.message(<error>, "The saved file changed. Your draft was kept.");
    file.dialog = <conflict>;
    return;
  }
  if (!file.store) { file.choose(<save>); return; }
  md_set(&file.submitted, file.text.buffer);
  file.saving_as = false;
  file.ready_to_save(true);
}

/** Polls completion on the application thread; never spins or yields itself. */
void MdFile.tick(MdFile file) {
  if (!file.operation) { file.staged = false; return; }
  Pool.open();
  defer Pool.close();
  while (file.operation && file.operation.poll() == <done>) {
    auto FileOp operation = file.operation;
    file.operation = NULL;
    const FileResult *result = operation.result();
    Symbol phase = file.phase;
    file.phase = 0;
    if (phase == <probe> && result.status == <not-found>) { file.write(false); continue; }
    if (result.status != <ok>) { file.failed(result); continue; }
    if (phase == <directory>) {
      file.candidate = operation.take_store();
      if (file.select_on_open) { file.select_on_open = false; file.select(); }
      else { file.phase = <listing>; file.operation = file.candidate.list(); }
    } else if (phase == <listing>) {
      file.listing = operation;
      operation = NULL;
    } else if (phase == <load>) file.loaded(result);
    else if (phase == <probe>) {
      file.overwrite = file.overwrite.close();
      file.overwrite = result.version.copy();
      file.dialog = <replace>;
    } else if (phase == <write>) file.written(result);
    if (!file.busy() && !file.dialog && file.pending) file.resume();
  }
}

/** Stages a picker selection without adopting its identity before the read/save. */
void MdFile.select_location(MdFile file, String location, String name) {
  if (file.busy()) return;
  file.directory.set(location);
  file.path.set(name);
  file.select_on_open = true;
  file.browse();
}

void MdFile.open_initial(MdFile file, String path) {
  file.dialog = <open>;
  file.staged = true;
  if (file.backend == <browser>) file.select_location(file.directory.text(), path);
  else {
    Path absolute = Path.absolute(path);
    file.select_location(absolute.dirname(), absolute.basename());
  }
}

/** A navigation selection follows the same unsaved/save continuation as Open. */
void MdFile.open_note(MdFile file, String location, String name) {
  if (file.busy() || file.dialog) return;
  if (file.location && file.name && !strcmp(file.location, location) &&
      !strcmp(file.name, name)) return;
  md_set(&file.note_location, location);
  md_set(&file.note_name, name);
  file.command(<note>);
}

/** Creates an empty note at location/name and opens it, after resolving unsaved edits. */
void MdFile.create_note(MdFile file, String location, String name) {
  if (file.busy() || file.dialog) return;
  md_set(&file.note_location, location);
  md_set(&file.note_name, name);
  file.command(<create>);
}

String MdFile.title(MdFile file) =>
  %"$(file.name ? String.new(file.name) : "Untitled")$(file.dirty() ? " *" : "") - MDEdit";

static void MdFile.proceed(MdFile file) {
  Symbol command = file.pending;
  file.pending = 0;
  file.dialog = 0;
  if (command == <new>) {
    file.text.buffer[0] = 0;
    file.version = file.version.close();
    file.store = file.store.close();
    free(file.name); file.name = NULL;
    free(file.location); file.location = NULL;
    file.remember();
    file.replaced = true;
    file.message(0, NULL);
  } else if (command == <create>) {
    file.text.buffer[0] = 0;
    file.version = file.version.close();
    file.store = file.store.close();
    free(file.name); file.name = NULL;
    free(file.location); file.location = NULL;
    file.remember();
    file.replaced = true;
    file.message(0, NULL);
    file.dialog = <save>;
    file.staged = true;
    file.select_location(String.new(file.note_location), String.new(file.note_name));
    free(file.note_location); file.note_location = NULL;
    free(file.note_name); file.note_name = NULL;
  } else if (command == <note>) {
    file.dialog = <open>;
    file.staged = true;
    file.select_location(String.new(file.note_location), String.new(file.note_name));
    free(file.note_location); file.note_location = NULL;
    free(file.note_name); file.note_name = NULL;
  } else if (command == <open>) file.choose(<open>);
  else if (command == <close> || command == <quit>) file.exit_response = <accept>;
}

static void MdFile.resume(MdFile file) {
  if (file.dirty()) file.dialog = <unsaved>;
  else file.proceed();
}

static void MdFile.write(MdFile file, bool replace) {
  file.saving_as = true;
  file.ready_to_save(replace);
}

static void MdFile.ready_to_save(MdFile file, bool replace) {
  file.replace_on_save = replace;
  file.dialog = 0;
  if (file.protect_save) file.phase = <intent>;
  else file.submit_save();
}

void MdFile.submit_save(MdFile file) {
  file.phase = <write>;
  if (!file.saving_as)
    file.operation = file.store.replace(String.new(file.name), file.version,
      file.submitted, strlen(file.submitted));
  else if (file.replace_on_save)
    file.operation = file.candidate.replace(String.new(file.candidate_name), file.overwrite,
      file.submitted, strlen(file.submitted));
  else file.operation = file.candidate.create(String.new(file.candidate_name), file.submitted,
    strlen(file.submitted));
}

static void MdFile.loaded(MdFile file, const FileResult *result) {
  bool has_nul = memchr(result.bytes, 0, result.length) != NULL;
  String markdown = has_nul ? NULL :
    String.new_len(result.bytes, (int)result.length);
  if (has_nul || !markdown.is_utf8()) {
    file.message(<error>, "This file is not NUL-free UTF-8 Markdown. The document was kept.");
    file.dialog = <error>;
    return;
  }
  MdDocument document = auto MdDocument.new();
  if (!document.load(markdown)) {
    String reason = "the editor cannot represent this document";
    if (document.limit.kind == <visible>)
      reason = %"visible text requires at least $(document.limit.actual) UTF-8 bytes; limit $(document.limit.maximum)";
    else if (document.limit.kind == <source>)
      reason = %"source requires $(document.limit.actual) UTF-8 bytes; limit $(document.limit.maximum)";
    else if (document.limit.kind == <refs>)
      reason = %"link/formatting references require at least $(document.limit.actual) entries; limit $(document.limit.maximum)";
    file.message(<error>, %"Cannot open \"$(String.new(file.candidate_name))\" ($(result.length) source bytes): $reason. Current document kept.");
    file.dialog = <error>;
    return;
  }
  // Allocate the replacement owners before releasing the current identity.
  auto FileVersion version = result.version.copy();
  char *snapshot = md_copy(result.bytes);
  defer free(snapshot);
  file.adopt(version);
  version = NULL;
  memcpy(file.text.buffer, result.bytes, result.length);
  file.text.buffer[result.length] = 0;
  free(file.snapshot); file.snapshot = snapshot;
  snapshot = NULL;
  file.replaced = true;
  file.dialog = 0;
  file.message(0, NULL);
}

static void MdFile.written(MdFile file, const FileResult *result) {
  auto FileVersion version = result.version.copy();
  if (file.saving_as) file.adopt(version);
  else {
    file.version = file.version.close();
    file.version = version;
  }
  version = NULL;
  free(file.snapshot);
  file.snapshot = file.submitted;
  file.submitted = NULL;
  free(file.resume_version); file.resume_version = NULL;
  file.save_revision++;
  file.dialog = 0;
  file.overwrite = file.overwrite.close();
  if (file.backend == <browser>) file.message(<notice>, "Saved in this browser.");
  else if (result.durability == <synced>) file.message(<notice>, "Saved.");
  else file.message(<warning>, %"Saved, but storage sync was not confirmed. $(String.new(result.diagnostic))");
}

static void MdFile.adopt(MdFile file, FileVersion version) {
  char *location = md_copy(file.candidate_location);
  defer free(location);
  char *name = md_copy(file.candidate_name);
  defer free(name);
  file.store = file.store.close();
  file.store = file.candidate;
  file.candidate = NULL;
  file.version = file.version.close();
  file.version = version;
  free(file.location); file.location = location;
  free(file.name); file.name = name;
  location = name = NULL;
}

static void MdFile.failed(MdFile file, const FileResult *result) {
  file.select_on_open = false;
  if (result.status == <large>)
    file.message(<error>, %"Cannot read \"$(String.new(file.candidate_name))\": source exceeds the $(file.text.capacity - 1)-byte read limit. Current document kept.");
  else file.message(<error>, result.status == <conflict>
    ? "The file changed in another instance. Your document was kept."
    : %"Could not complete the file operation. $(String.new(result.diagnostic))");
  if (file.pending == <close> || file.pending == <quit>) file.exit_response = <cancel>;
  file.pending = 0;
  if (result.status == <conflict>) file.dialog = <conflict>;
  else file.dialog = <error>;
}

static char *md_copy(const char *text) {
  char *copy = strdup(text ? text : "");
  if (!copy) raise %(alloc-fail (operation "MDEdit.copy"));
  return copy;
}

static void md_set(char **place, const char *text) {
  char *copy = md_copy(text);
  free(*place);
  *place = copy;
}

static void md_field_free(TextField field) {
  if (!field) return;
  xfree(field.buffer);
  xfree(field);
}
