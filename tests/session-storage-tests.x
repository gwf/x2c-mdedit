import "x2cui" with Ui, Offscreen;
import "md_edit" with MdEditor, MdDocument, MdEditorOptions, MdEditorResult,
  MD_SOURCE_CAP, MD_HISTORY_BYTES;
import "file_store" with FileStore, FileStoreOptions, FileVersion, FileOp, FileResult;

void md_document_test_pause(void);
void md_document_test_finish(int result);
uint64_t md_session_test_peak(void);
int md_session_test_browser(void);
void md_session_test_fail_next_write(void);

static const char *const fixture_link = "[link](https://example.test/kept)";
static int checks, failures;
static const size_t max_record = 384 * 1024 * 1024;

static void expect(bool value, const char *check) {
  checks++;
  if (!value) { failures++; fprintf(stderr, "Session storage FAIL: %s\n", check); }
}

static double milliseconds(void) {
  struct timespec time;
  clock_gettime(CLOCK_MONOTONIC, &time);
  return time.tv_sec * 1000.0 + time.tv_nsec / 1000000.0;
}

static const FileResult *complete(FileOp op) {
  double deadline = milliseconds() + 30000;
  while (op.poll() == <pending>) {
    if (milliseconds() >= deadline) {
      fprintf(stderr, "Session storage timed out\n");
      abort();
    }
    md_document_test_pause();
  }
  return op.result();
}

static bool succeeded(FileOp op) {
  const FileResult *result = complete(op);
  if (result.status == <ok>) return true;
  fprintf(stderr, "Session storage operation failed: %s\n", result.diagnostic);
  return false;
}

static FileStore open_store(Symbol backend, String namespace_or_path) {
  auto FileOp op = FileStore.open((FileStoreOptions){backend, namespace_or_path});
  if (!succeeded(op)) abort();
  return op.take_store();
}

static void load_original(FileStore documents, MdEditor editor, String name) {
  auto FileOp read = documents.read(name, MD_SOURCE_CAP);
  if (!succeeded(read)) abort();
  const FileResult *result = read.result();
  if (!editor.document.load(String.new_len(result.bytes, result.length))) abort();
}

static MdEditor restore(FileStore sessions, String name, char *host, size_t capacity) {
  auto FileOp read = sessions.read(name, max_record);
  if (!succeeded(read)) return NULL;
  const FileResult *result = read.result();
  MdEditor editor = MdEditor.new();
  if (editor.load_checkpoint(result.bytes, result.length, host, capacity)) return editor;
  editor.close();
  return NULL;
}

static FileOp checkpoint(FileStore sessions, String name, FileVersion previous, MdEditor editor) {
  Block bytes = auto Block.new(1);
  editor.encode_checkpoint(bytes);
  if (previous) return sessions.replace(name, previous, bytes.bytes, bytes.len());
  return sessions.create(name, bytes.bytes, bytes.len());
}

static FileVersion initial_checkpoint(FileStore sessions, String name, MdEditor editor) {
  auto FileOp write = checkpoint(sessions, name, NULL, editor);
  if (!succeeded(write)) abort();
  return write.result().version.copy();
}

static String baseline(bool a) {
  String body = "ordinary line of text for the switch test\n".repeat(244);
  String heading = a ? String.new(fixture_link) : String.new("# Note B");
  return heading + "\n\n" + body;
}

static void build_history(MdEditor editor) {
  MdDocument d = editor.document;
  for (int i = 0; i < 100; i++) {
    const char *replacement = i % 2 ? "o" : "O";
    int offset = strstr(d.source.text, "line of text") - d.source.text + 5;
    if (!d.source_replace(offset, offset + 1, replacement, 1, false)) abort();
  }
}

static int compare_double(const void *a, const void *b) {
  double left = *(const double *)a, right = *(const double *)b;
  return left < right ? -1 : left > right ? 1 : 0;
}

static void ordinary_switches(FileStore sessions, FileStore documents) {
  enum { switches = 60, capacity = 16 * 1024 };
  char host[capacity] = {0};
  Offscreen screen = auto Offscreen.open(640, 480);
  double samples[switches];
  double baseline_samples[switches];
  for (int i = 0; i < switches; i++) {
    String name = i % 2 ? "A.md" : "B.md";
    double start = milliseconds();
    MdEditor opened = auto MdEditor.new();
    load_original(documents, opened, name);
    strcpy(host, opened.document.source.text);
    screen.begin();
    opened.draw(screen.ui(), "baseline", host, sizeof host, (MdEditorOptions){0});
    screen.end();
    baseline_samples[i] = milliseconds() - start;
  }
  MdEditor active = restore(sessions, "A", host, sizeof host);
  if (!active) abort();
  for (int i = 0; i < switches; i++) {
    String current = i % 2 ? "B" : "A";
    String target = i % 2 ? "A" : "B";
    double start = milliseconds();
    auto FileOp old = sessions.read(current, max_record);
    if (!succeeded(old)) abort();
    auto FileOp write = checkpoint(sessions, current, old.result().version, active);
    if (!succeeded(write)) abort();
    MdEditor next = restore(sessions, target, host, sizeof host);
    if (!next) abort();
    active.close();
    active = next;
    screen.begin();
    MdEditorResult view = active.draw(screen.ui(), "switch", host, sizeof host, (MdEditorOptions){0});
    screen.end();
    samples[i] = milliseconds() - start;
    if (!view.can_undo) abort();
  }
  active.close();
  qsort(samples, switches, sizeof(double), compare_double);
  qsort(baseline_samples, switches, sizeof(double), compare_double);
  printf("60 opens, 10 KiB notes: median %.1f ms, p95 %.1f ms\n",
    baseline_samples[29], baseline_samples[56]);
  printf("60 checkpoint switches, 10 KiB notes, 101 edits: median %.1f ms, p95 %.1f ms\n",
    samples[29], samples[56]);
}

static void prepare(FileStore sessions, FileStore documents) {
  String original_a = baseline(true), original_b = baseline(false);
  auto FileOp create_a = documents.create("A.md", original_a, original_a.len());
  auto FileOp create_b = documents.create("B.md", original_b, original_b.len());
  if (!succeeded(create_a) || !succeeded(create_b)) abort();

  {
    MdEditor a = auto MdEditor.new();
    load_original(documents, a, "A.md");
    build_history(a);
    expect(a.document.source_replace(0, strlen(fixture_link), "", 0, false), "A accepts link deletion");
    auto FileVersion observed = initial_checkpoint(sessions, "A", a);
    expect(a.document.source_replace(0, 0, "pending ", 8, false), "A accepts a later edit");
    if (md_session_test_browser()) md_session_test_fail_next_write();
    // A duplicate create is a real rejected native write. The browser
    // injects a quota error at put() during a conditional replacement.
    auto FileOp rejected = checkpoint(sessions, "A", md_session_test_browser() ? observed : NULL, a);
    expect(complete(rejected).status == (md_session_test_browser() ? <quota> : <conflict>),
      "storage rejects the checkpoint");
    expect(!strncmp(a.document.source.text, "pending ", 8), "A keeps its accepted edit on failure");
    a.document.undo(false);
    expect(!strstr(a.document.source.text, "pending "), "A remains editable after failure");
  }
  {
    MdEditor b = auto MdEditor.new();
    load_original(documents, b, "B.md");
    build_history(b);
    expect(b.document.source_replace(0, 0, "B draft\n", 8, false), "B accepts a separate edit");
    auto FileVersion committed = initial_checkpoint(sessions, "B", b);
  }
  // Validate the failed write before the timing loop rewrites checkpoints.
  char kept[16384];
  MdEditor a = auto restore(sessions, "A", kept, sizeof kept);
  expect(a && !strstr(kept, "pending ") && !strstr(kept, fixture_link), "A's last committed state remains readable");
  ordinary_switches(sessions, documents);
}

static void recover(FileStore sessions, FileStore documents) {
  char a_text[16384], b_text[16384];
  MdEditor a = auto restore(sessions, "A", a_text, sizeof a_text);
  MdEditor b = auto restore(sessions, "B", b_text, sizeof b_text);
  expect(a && b, "fresh process or page restores both notes");
  if (!a || !b) return;
  expect(!strstr(a_text, fixture_link) && !strstr(a_text, "pending ") &&
    !strncmp(b_text, "B draft\n", 8), "drafts have separate text");
  a.document.undo(false);
  expect(strstr(a.document.source.text, fixture_link) && !strncmp(b.document.source.text, "B draft\n", 8),
    "undo restores A's exact link and leaves B's draft intact");
  a.document.undo(true);
  expect(!strstr(a.document.source.text, fixture_link), "redo deletes the link again");
  auto FileOp a_original = documents.read("A.md", MD_SOURCE_CAP);
  auto FileOp b_original = documents.read("B.md", MD_SOURCE_CAP);
  expect(succeeded(a_original) && !strcmp(a_original.result().bytes, baseline(true)) &&
    succeeded(b_original) && !strcmp(b_original.result().bytes, baseline(false)),
    "checkpointing left both saved files intact");
  auto FileOp saved = documents.replace("B.md", b_original.result().version, b_text, strlen(b_text));
  expect(succeeded(saved), "B saves through the normal conditional write");
  auto FileOp after = documents.read("B.md", MD_SOURCE_CAP);
  expect(succeeded(after) && !strcmp(after.result().bytes, b_text), "B's draft is now the saved file");
}

static void large_history(MdEditor editor, char first, char second) {
  MdDocument d = editor.document;
  char text[60001];
  text[60000] = 0;
  memset(text, first, 60000);
  d.load(String.new(text));
  for (int i = 0; i < 112; i++) {
    memset(text, i % 2 ? first : second, 60000);
    if (!d.replace(0, d.content.length, text, 60000, false)) abort();
  }
}

static void stress(FileStore sessions) {
  {
    MdEditor b = auto MdEditor.new();
    large_history(b, 'b', 'B');
    auto FileVersion committed = initial_checkpoint(sessions, "large-B", b);
  }
  MdEditor a = auto MdEditor.new();
  large_history(a, 'a', 'A');
  size_t a_history = a.document.history.bytes;
  double start = milliseconds();
  auto FileVersion committed = initial_checkpoint(sessions, "large-A", a);
  double write_ms = milliseconds() - start;
  char host[60032];
  start = milliseconds();
  MdEditor b = auto restore(sessions, "large-B", host, sizeof host);
  double restore_ms = milliseconds() - start;
  expect(b && a.document.content.text[0] == 'a' && b.document.content.text[0] == 'b',
    "B restores while A and its undo history remain live");
  if (!b) return;
  printf("Large switch, %zu + %zu history bytes: capture and commit %.1f ms, read and decode %.1f ms\n",
    a_history, b.document.history.bytes, write_ms, restore_ms);
  printf("%s at overlap: %llu bytes\n", md_session_test_browser() ? "Wasm heap capacity" : "Peak native RSS",
    (unsigned long long)md_session_test_peak());
}

enum { chunk_size = 16 * 1024 * 1024, oversize_length = 7 * 1024 * 1024 };

static bool commit_chunks(FileStore sessions, int generation, Block encoded) {
  // This fixture publishes immutable chunks first. The small root record
  // changes only when the complete generation is available.
  auto FileOp current = sessions.read("oversize-root", 128);
  const FileResult *existing = complete(current);
  if (existing.status != <ok> && existing.status != <not-found>) return false;
  const char *bytes = encoded.bytes;
  size_t remaining = encoded.len();
  for (int i = 0; remaining; i++) {
    size_t amount = remaining < chunk_size ? remaining : chunk_size;
    auto FileOp put = sessions.create(%"oversize-$(generation)-$i", bytes, amount);
    if (complete(put).status != <ok>) return false;
    bytes += amount;
    remaining -= amount;
  }
  String manifest = %"$generation $(encoded.len())";
  if (existing.status == <not-found>) {
    auto FileOp root = sessions.create("oversize-root", manifest, manifest.len());
    return succeeded(root);
  }
  auto FileOp root = sessions.replace("oversize-root", existing.version, manifest, manifest.len());
  return succeeded(root);
}

static MdEditor restore_chunks(FileStore sessions, char *host, size_t capacity) {
  auto FileOp root = sessions.read("oversize-root", 128);
  if (!succeeded(root)) return NULL;
  int generation = 0;
  size_t length = 0;
  if (sscanf(root.result().bytes, "%d %zu", &generation, &length) != 2 ||
      generation < 1 || !length || length > max_record) return NULL;
  char *record = xmalloc(length);
  defer xfree(record);
  for (size_t offset = 0; offset < length; ) {
    int i = offset / chunk_size;
    size_t amount = length - offset < chunk_size ? length - offset : chunk_size;
    auto FileOp piece = sessions.read(%"oversize-$(generation)-$i", chunk_size);
    if (!succeeded(piece) || piece.result().length != amount) return NULL;
    memcpy(record + offset, piece.result().bytes, amount);
    offset += amount;
  }
  MdEditor editor = MdEditor.new();
  if (editor.load_checkpoint(record, length, host, capacity)) return editor;
  editor.close();
  return NULL;
}

static void oversize(FileStore sessions) {
  const int length = oversize_length;
  char *text = xmalloc(length + 1);
  defer xfree(text);
  text[length] = 0;
  size_t retained;
  double start;
  bool browser = md_session_test_browser();
  {
    MdEditor a = auto MdEditor.new();
    memset(text, 'a', length);
    if (!a.document.load(String.new(text))) abort();
    memset(text, 'b', length);
    if (!a.document.source_replace(0, length, text, length, false)) abort();
    retained = a.document.history.bytes;
    expect(a.document.history.count == 1 && retained > MD_HISTORY_BYTES,
      "one permitted transaction exceeds the nominal history budget");
    if (browser) {
      Block encoded = auto Block.new(1);
      a.encode_checkpoint(encoded);
      auto FileOp original = sessions.create("oversize", encoded.bytes, encoded.len());
      const FileResult *result = complete(original);
      if (result.status != <ok>)
        printf("Single-value checkpoint (%zu bytes) rejected: %s\n", encoded.len(), result.diagnostic);
      expect(a.document.history.bytes == retained && a.document.source.text[0] == 'b',
        "the original editor remains usable after the attempted single-value write");
      start = milliseconds();
      expect(commit_chunks(sessions, 1, encoded), "all chunks commit before publishing the root");
      printf("Chunked commit: %zu bytes in %.1f ms\n", encoded.len(), milliseconds() - start);
      // Stage a prefix of another generation, then simulate an interrupted write.
      auto FileOp staged = sessions.create("oversize-2-0", encoded.bytes, chunk_size);
      expect(succeeded(staged), "an interrupted writer can leave a staged chunk");
      md_session_test_fail_next_write();
      const char *bytes = encoded.bytes;
      auto FileOp stopped = sessions.create("oversize-2-1", bytes + chunk_size, chunk_size);
      expect(complete(stopped).status == <quota>, "the next chunk fails before root publication");
      auto FileOp root = sessions.read("oversize-root", 128);
      expect(succeeded(root) && !strncmp(root.result().bytes, "1 ", 2),
        "a partial generation leaves the previous root committed");
    } else {
      start = milliseconds();
      auto FileVersion committed = initial_checkpoint(sessions, "oversize", a);
      printf("Oversize transaction, %zu history bytes: capture and commit %.1f ms\n",
        retained, milliseconds() - start);
    }
  }
  if (browser) return;
  start = milliseconds();
  MdEditor restored = auto restore(sessions, "oversize", text, length + 1);
  expect(restored && restored.document.history.bytes == retained && text[0] == 'b',
    "the oversize transaction reopens from committed storage");
  if (!restored) return;
  printf("Oversize read and decode %.1f ms, %s %llu bytes\n", milliseconds() - start,
    md_session_test_browser() ? "Wasm heap capacity" : "peak native RSS",
    (unsigned long long)md_session_test_peak());
  restored.document.undo(false);
  expect(restored.document.source.text[0] == 'a' && restored.document.history.at == 0,
    "undo restores the large original");
}

static void recover_oversize(FileStore sessions) {
  size_t capacity = oversize_length + 1;
  char *host = xmalloc(capacity);
  defer xfree(host);
  double start = milliseconds();
  MdEditor restored = auto restore_chunks(sessions, host, capacity);
  expect(restored && restored.document.source.length == oversize_length &&
    restored.document.history.count == 1 && restored.document.history.bytes > MD_HISTORY_BYTES &&
    host[0] == 'b', "page reload opens the complete checkpoint despite the interrupted writer");
  if (!restored) return;
  printf("Chunked read and decode %.1f ms, Wasm heap capacity %llu bytes\n",
    milliseconds() - start, (unsigned long long)md_session_test_peak());
  restored.document.undo(false);
  expect(restored.document.source.text[0] == 'a' && restored.document.history.at == 0,
    "undo restores the original after reloading the chunked checkpoint");
}

int main(int argc, char **argv) {
  Pool.open();
  defer Pool.close();
  bool browser = md_session_test_browser();
  if (argc != (browser ? 2 : 4)) return 2;
  Symbol backend = browser ? <browser> : <directory>;
  String phase = String.new(argv[1]);
  auto FileStore sessions = open_store(backend, browser ? "MDEdit.sessions.spike" : String.new(argv[2]));
  if (phase == "stress") stress(sessions);
  else if (phase == "oversize") oversize(sessions);
  else if (phase == "recover-oversize") recover_oversize(sessions);
  else {
    auto FileStore documents = open_store(backend, browser ? "MDEdit.documents.spike" : String.new(argv[3]));
    if (phase == "prepare") prepare(sessions, documents);
    else if (phase == "recover") recover(sessions, documents);
    else return 2;
  }
  printf("Session storage: %d checks, %d failures\n", checks, failures);
  md_document_test_finish(failures != 0);
  return failures != 0;
}
