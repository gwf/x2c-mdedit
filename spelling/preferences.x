// One pending preference change. Reapply it once if another window saved first.
import "file_store" with FileStore, FileOp, FileVersion, FileResult;
#include "json.x"

enum { MD_WORD_BYTES = 48, MD_PERSONAL_LIMIT = 1024 };
enum { MD_CAPITAL = 1, MD_PUNCTUATION = 2, MD_SPACES = 4 };

static int rule_bit(Symbol action) =>
  action == <capital> ? MD_CAPITAL : action == <punct> ? MD_PUNCTUATION :
  action == <spaces> ? MD_SPACES : 0;

typedef struct MdWord { char text[MD_WORD_BYTES]; } MdWord;
typedef struct MdSpelling {
  FileStore store; // Borrowed from the app.
  FileOp op;
  FileVersion version;
  Block personal;
  bool spelling_off, repeat_off, retried, unreadable;
  int checks;
  Symbol pending;
  MdWord word;
  bool off;
} MdSpelling;

void MdSpelling.close(MdSpelling &s) {
  s.op.close();
  s.version.close();
  if (s.personal) s.personal.free();
}

// Keep the small personal list sorted for lookup while scanning.
static int position(Block list, const char *word) {
  if (!list) return 0;
  const MdWord *words = list.bytes;
  int lo = 0, hi = list.length;
  while (lo < hi) {
    int mid = (lo + hi) / 2;
    if (strcmp(words[mid].text, word) < 0) lo = mid + 1;
    else hi = mid;
  }
  return lo;
}

bool md_word_in(Block list, const char *word) {
  if (!list) return false;
  int i = position(list, word);
  const MdWord *words = list.bytes;
  return i < list.length && !strcmp(words[i].text, word);
}

void md_keep_word(Block list, MdWord word) {
  int i = position(list, word.text);
  if (md_word_in(list, word.text)) return;
  list.push(&word);
  MdWord *words = list.bytes;
  memmove(words + i + 1, words + i, (list.length - i - 1) * sizeof word);
  words[i] = word;
}

static bool decode_words(String json, Block list, MdSpelling &s) {
  try {
    Map root = Json.parse(json).map();
    if (root["version"].int() != 1 || strcmp(root["language"].str(), "en")) return false;
    int spelling = root["spelling"].int(), repeats = root["repeats"].int();
    if ((spelling & ~1) || (repeats & ~1)) return false;
    int checks = root.contains("checks") ? root["checks"].int() : 0;
    if (checks < 0 || checks > (MD_CAPITAL | MD_PUNCTUATION | MD_SPACES)) return false;
    Array words = root["en"].array();
    if (words.len() > MD_PERSONAL_LIMIT) return false;
    for (int i = 0; i < words.len(); i++) {
      String text = words[i].str();
      if (!text.len() || text.len() >= MD_WORD_BYTES ||
          strspn(text, "abcdefghijklmnopqrstuvwxyz") != text.len()) return false;
      MdWord word = {0};
      strcpy(word.text, text);
      md_keep_word(list, word);
    }
    s.checks = checks;
    s.spelling_off = !spelling;
    s.repeat_off = !repeats;
    return true;
  }
  catch %(*): { return false; }
}

static String encode_words(MdSpelling &s) {
  Array list = [];
  if (s.personal) {
    const MdWord *words = s.personal.bytes;
    for (int i = 0; i < s.personal.length; i++) list.push(String.new(words[i].text));
  }
  Map root = {"version": 1, "language": "en", "en": list,
              "spelling": s.spelling_off ? 0 : 1, "repeats": s.repeat_off ? 0 : 1};
  if (s.checks) root["checks"] = s.checks;
  return ((Var)root).json();
}

void MdSpelling.read(MdSpelling &s, FileStore store) {
  s.store = store;
  s.op = store.read("spelling.json", 65536);
}

static void MdSpelling.write(MdSpelling &s) {
  int bit = rule_bit(s.pending);
  if (bit) s.checks = s.off ? s.checks & ~bit : s.checks | bit;
  if (s.pending == <spell>) s.spelling_off = s.off;
  if (s.pending == <repeats>) s.repeat_off = s.off;
  if (s.pending == <learn>) {
    if (!s.personal) s.personal = Block.new(sizeof(MdWord));
    if (s.personal.length >= MD_PERSONAL_LIMIT && !md_word_in(s.personal, s.word.text)) return;
    md_keep_word(s.personal, s.word);
  }
  if (s.pending == <forget> && md_word_in(s.personal, s.word.text)) {
    int i = position(s.personal, s.word.text);
    MdWord *words = s.personal.bytes;
    memmove(words + i, words + i + 1, (s.personal.length - i - 1) * sizeof *words);
    s.personal.pop();
  }
  if (!s.store || s.unreadable) { s.pending = 0; return; }
  String json = encode_words(s);
  s.op = s.version ? s.store.replace("spelling.json", s.version, json, json.len())
                   : s.store.create("spelling.json", json, json.len());
}

void MdSpelling.change(MdSpelling &s, Symbol action, MdWord word) {
  if (s.op) return;
  s.retried = false;
  if (action == <retry>) {
    if (s.pending && s.store) s.read(s.store);
    return;
  }
  if (s.pending) return;
  s.pending = action;
  s.word = word;
  s.off = action == <spell> ? !s.spelling_off : action == <repeats> ? !s.repeat_off :
    (s.checks & rule_bit(action)) != 0;
  s.write();
}

bool MdSpelling.poll(MdSpelling &s) {
  bool changed = false;
  while (s.op && s.op.poll() == <done>) {
    auto FileOp op = s.op;
    s.op = NULL;
    const FileResult *result = op.result();
    if (result.kind == <read>) {
      Block list = Block.new(sizeof(MdWord));
      if (result.status == <not-found>) {
        s.spelling_off = s.repeat_off = false;
        s.checks = 0;
      }
      else if (result.status != <ok> || memchr(result.bytes, 0, result.length) ||
        !decode_words(String.new_len((const char *)result.bytes, result.length),
                      list, s)) {
        list.free();
        s.unreadable = true;
        break;
      }
      s.unreadable = false;
      s.version = s.version.close();
      if (result.version) s.version = result.version.copy();
      if (s.personal) s.personal.free();
      s.personal = list;
      changed = true;
      if (s.pending) s.write();
    } else if (result.status == <ok>) {
      s.version.close();
      s.version = result.version.copy();
      s.pending = 0;
    } else if (result.status == <conflict> && !s.retried) {
      s.retried = true;
      s.read(s.store);
    }
  }
  return changed;
}
