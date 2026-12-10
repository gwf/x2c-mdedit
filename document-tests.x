#include "document.x"

void md_document_test_pause(void);
void md_document_test_cleanup(const char *space);
void md_document_test_finish(int result);
static int checks, failures;

static void expect(bool condition, String name) {
  checks++;
  if (condition) return;
  failures++;
  fprintf(stderr, "Document FAIL: %s\n", name);
}

static void wait_for(MdFile file) {
  for (int i = 0; file.busy() && i < 10000; i++) {
    file.tick();
    if (file.busy()) md_document_test_pause();
  }
  expect(!file.busy(), "operation completes without input");
}

static void destination(MdFile file, String name) {
  wait_for(file);
  if (file.backend == <directory>) file.select_location(file.directory.text(), name);
  else { file.path.set(name); file.select(); }
  wait_for(file);
}

static MdFile document(String location, String initial) {
  MdFile file = MdFile.new(256 * 1024, initial);
  file.directory.set(location);
  return file;
}

static void opened(MdFile file, String name) {
  file.choose(<open>);
  destination(file, name);
}

static void saving_and_commands(String location) {
  MdFile file = auto document(location, NULL);
  expect(!file.dirty(), "empty untitled document is clean");
  file.choose(<open>);
  file.cancel();
  expect(!file.busy() && !file.dialog && !file.text.buffer[0], "pending chooser can be cancelled");
  file.text.set("first");
  file.command(<save>);
  destination(file, "first.md");
  expect(!file.dialog && !file.dirty() && file.version, "Save names an untitled document");
  expect(file.status_kind == <notice> && file.status_revision,
    "confirmed save publishes a transient notice");
  file.text.set("submitted");
  file.save();
  file.text.set("later edit");
  wait_for(file);
  expect(!strcmp(file.snapshot, "submitted") && file.dirty(), "save records only the submitted snapshot");
  file.text.set("submitted");
  expect(!file.dirty(), "returning to saved bytes clears modified state");
  file.text.set("unsaved");
  file.command(<new>);
  expect(file.dialog == <unsaved>, "New checks unsaved work");
  file.cancel();
  expect(!strcmp(file.text.buffer, "unsaved") && file.name, "Cancel retains document and identity");
  file.command(<close>);
  file.cancel();
  expect(file.exit_response == <cancel>, "Cancel refuses close");
  file.exit_response = 0;
  file.command(<close>);
  file.save();
  file.text.set("typed during save");
  wait_for(file);
  expect(file.dialog == <unsaved> && !file.exit_response, "later edits prevent deferred close");
  file.discard();
  expect(file.exit_response == <accept>, "Discard permits deferred close");
  file.exit_response = 0;
  file.command(<new>);
  file.discard();
  expect(!file.name && !file.text.buffer[0] && !file.dirty() && file.replaced,
    "New clears identity and requests fresh history");
  expect(!file.status_kind && !*file.status, "New has no routine footer message");
  opened(file, "first.md");
  expect(!strcmp(file.text.buffer, "unsaved") && !file.dirty(), "Open restores the saved snapshot");
  expect(!file.status_kind && !*file.status, "Open has no routine footer message");
}

static void conflicts_and_save_as(String location) {
  MdFile first = auto document(location, NULL);
  MdFile second = auto document(location, NULL);
  opened(first, "first.md");
  opened(second, "first.md");
  first.text.set("winner");
  first.save();
  wait_for(first);
  second.text.set("other document");
  second.save();
  wait_for(second);
  expect(second.dialog == <conflict> && second.dirty(), "stale Save retains unsaved work");
  second.choose(<save>);
  destination(second, "other.md");
  expect(!second.dialog && !second.dirty() && !strcmp(second.name, "other.md"), "Save As recovers from conflict");
  first.text.set("candidate");
  first.command(<save-as>);
  destination(first, "other.md");
  expect(first.dialog == <replace>, "existing Save As destination requires confirmation");
  second.text.set("changed after confirmation read");
  second.save();
  wait_for(second);
  first.confirm_replace();
  wait_for(first);
  expect(first.dialog == <conflict> && first.dirty(), "confirmation cannot bypass a subsequent conflict");
  first.choose(<save>);
  destination(first, "other.md");
  first.confirm_replace();
  wait_for(first);
  expect(!first.dialog && !strcmp(first.name, "other.md") && !first.dirty(), "confirmed replacement uses a fresh version");
  MdFile verify = auto document(location, NULL);
  opened(verify, "first.md");
  expect(!strcmp(verify.text.buffer, "winner"), "saving another name preserves the first file");
}

static void invalid_files_and_cancel(String location) {
  MdFile file = auto document(location, "keep this");
  file.choose(<open>);
  if (file.backend == <directory>) file.browse();
  wait_for(file);
  const unsigned char invalid[] = {0xff, 0};
  FileOp bad = auto file.candidate.create("invalid.md", invalid, 1);
  while (bad.poll() == <pending>) md_document_test_pause();
  expect(bad.result().status == <ok>, "invalid UTF-8 fixture created");
  destination(file, "invalid.md");
  expect(!strcmp(file.text.buffer, "keep this") && file.dialog == <error>, "invalid UTF-8 does not replace the buffer");
  const char nul[] = {'a', 0, 'b'};
  FileOp binary = auto file.candidate.create("binary.md", nul, sizeof nul);
  while (binary.poll() == <pending>) md_document_test_pause();
  opened(file, "binary.md");
  expect(!strcmp(file.text.buffer, "keep this"), "embedded NUL does not replace the buffer");
  opened(file, "missing.md");
  expect(!strcmp(file.text.buffer, "keep this"), "failed Open retains the buffer");
  MdFile tiny = auto MdFile.new(8, "kept");
  tiny.directory.set(location);
  opened(tiny, "other.md");
  expect(!strcmp(tiny.text.buffer, "kept") && tiny.dialog == <error>, "oversize Open retains the buffer");
  expect(strstr(tiny.status, "other.md") && strstr(tiny.status, "7-byte read limit"),
    "read-limit failure names the file and exact read bound");
  file.cancel();
  file.text.set("dirty");
  file.command(<new>);
  file.save();
  wait_for(file);
  file.cancel();
  expect(!file.pending && !strcmp(file.text.buffer, "dirty"), "cancelled Save As stops pending New");
  file.command(<quit>);
  file.save();
  wait_for(file);
  if (file.backend == <directory>) file.select_location(file.directory.text(), "../invalid.md");
  else { file.path.set("../invalid.md"); file.select(); }
  wait_for(file);
  expect(file.exit_response == <cancel> && file.dirty(), "save failure refuses pending Quit");
}

static void startup_document(String location) {
  MdFile file = auto document(location, NULL);
  // An explicit file argument does not require a successful directory listing.
  if (file.backend == <directory>) Path.join(location, "unsupported\\name.md").write_text("fixture");
  file.open_initial(file.backend == <browser> ? "first.md" : Path.join(location, "first.md"));
  wait_for(file);
  expect(file.name && !strcmp(file.name, "first.md") && !file.dirty(),
    "startup argument retains the requested file identity");
  expect(!strcmp(file.text.buffer, "winner"), "startup argument opens the requested contents");
  MdFile missing = auto document(location, NULL);
  missing.open_initial(missing.backend == <browser> ? "missing.md" : Path.join(location, "absent/missing.md"));
  wait_for(missing);
  expect(!missing.select_on_open && !missing.text.buffer[0] && missing.dialog == <error>,
    "failed startup stops automatic opening and retains the blank document");
}

static void capacity_diagnostics(String location) {
  MdFile file = auto document(location, "kept");
  char *text = xmalloc(262145);
  defer xfree(text);
  memset(text, 'x', 65536); text[65536] = 0;
  auto FileOp directory = FileStore.open((FileStoreOptions){file.backend, location});
  for (int i = 0; directory.poll() != <done> && i < 10000; i++) md_document_test_pause();
  auto FileStore store = directory.take_store();
  auto FileOp operation = store.create("large-visible.md", text, 65536);
  for (int i = 0; operation.poll() != <done> && i < 10000; i++) md_document_test_pause();
  MdFile large = auto document(location, NULL);
  opened(large, "large-visible.md");
  expect(large.dialog != <error> && strlen(large.text.buffer) == 65536,
    "a 64 KiB document opens");
  memset(text, 'x', 262144); text[262144] = 0;
  operation = store.create("large-source.md", text, 262144);
  for (int i = 0; operation.poll() != <done> && i < 10000; i++) md_document_test_pause();
  file.cancel(); opened(file, "large-source.md");
  expect(strstr(file.status, "large-source.md") && strstr(file.status, "262143-byte read limit"),
    "source limit is distinct from visible limit");
  size_t length = 0;
  for (int i = 0; i < 4096; i++)
    length += snprintf(text + length, 262145 - length, "[x](https://example.test/%d) ", i);
  operation = store.create("many-links.md", text, length);
  for (int i = 0; operation.poll() != <done> && i < 10000; i++) md_document_test_pause();
  file.cancel(); opened(file, "many-links.md");
  expect(strstr(file.status, "link/formatting references") && strstr(file.status, "4095"),
    "reference exhaustion is distinct from byte limits");
  expect(!strcmp(file.text.buffer, "kept") && !file.replaced && !file.name,
    "all capacity failures preserve content and file identity");
}

static void note_navigation(String location) {
  MdFile file = auto document(location, NULL);
  opened(file, "first.md");
  file.text.set("navigation edit");
  file.open_note(location, "other.md");
  expect(file.pending == <note> && file.dialog == <unsaved>, "note click asks about unsaved edits");
  file.cancel();
  expect(!strcmp(file.name, "first.md") && !strcmp(file.text.buffer, "navigation edit") &&
    !file.note_name && !file.note_location, "Cancel retains the active note and clears the queued destination");
  file.open_note(location, "other.md");
  file.save();
  wait_for(file);
  expect(!file.dialog && !strcmp(file.name, "other.md") && !file.dirty(),
    "Save finishes before the selected note opens");
  file.text.set("discard this");
  file.open_note(location, "first.md");
  file.discard();
  wait_for(file);
  expect(!strcmp(file.name, "first.md") && !strcmp(file.text.buffer, "navigation edit"),
    "Discard opens the selected note without saving the abandoned edits");
  file.replaced = false;
  file.open_note(location, "first.md");
  expect(!file.busy() && !file.dialog && !file.replaced, "clicking the active note preserves its editor and history");
  file.open_note(location, "missing.md");
  wait_for(file);
  expect(file.dialog == <error> && !strcmp(file.name, "first.md") &&
    !strcmp(file.text.buffer, "navigation edit"), "failed note Open preserves the active document");

  MdFile untitled = auto document(location, NULL);
  untitled.text.set("save untitled before navigation");
  untitled.open_note(location, "other.md");
  untitled.save();
  destination(untitled, "navigation-save.md");
  expect(!untitled.dialog && !strcmp(untitled.name, "other.md"),
    "Save As retains the note destination separately from the save destination");
}

int main(void) {
  Path location = Path.temp_dir();
  defer { md_document_test_cleanup(location); location.remove_tree(); }
  saving_and_commands(location);
  conflicts_and_save_as(location);
  invalid_files_and_cancel(location);
  startup_document(location);
  capacity_diagnostics(location);
  note_navigation(location);
  printf("Document commands: %d checks, %d failures\n", checks, failures);
  md_document_test_finish(failures != 0);
  return failures != 0;
}
