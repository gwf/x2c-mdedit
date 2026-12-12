// A provider receives only the returned request. Keep the snapshot, locations,
// and outcome here. All operations, including delivery, run on the app thread.
import "md_edit" with MdDocument, MdEditor;
#include "json.x"

typedef struct MdCoedit {
  unsigned id, revision;
  Symbol status;
  int offset, start, end;
  bool publish, ambiguous;
  char excerpt[4097], instruction[513], question[513], quote[129], alternatives[2][129];
} MdCoedit;

void MdCoedit.retire(MdCoedit &c) {
  c = (MdCoedit){.id = c.id};
}

static bool plain_text(String text, int limit) {
  if (!text || !text.len() || text.len() > limit || strstr(text, "##")) return false;
  for (int i = 0; i < text.len(); i++)
    if ((unsigned char)text[i] < 32 || text[i] == 127) return false;
  return true;
}

// The caller first shows the exact selection and instruction to the writer.
// Source mode can select hidden Markdown. Require a visible prose selection.
String MdCoedit.request(MdCoedit &c, MdEditor e, String instruction) {
  MdDocument d = e.document;
  int start = d.anchor < d.cursor ? d.anchor : d.cursor;
  int end = d.anchor < d.cursor ? d.cursor : d.anchor;
  if (e.source_view || e.disabled || e.dialog_open() || !plain_text(instruction, 512) ||
      end - start > 4096 || !d.prose_run(start, end)) return NULL;
  c.retire();
  c.id++;
  if (!c.id) c.id++;
  c.status = <pending>;
  c.revision = d.revision;
  c.offset = start;
  memcpy(c.excerpt, d.content.text + start, end - start);
  strcpy(c.instruction, instruction);
  Map payload = {"request": (int)c.id, "passage": "p1", "text": String.new(c.excerpt),
                 "instruction": instruction};
  return ((Var)payload).json();
}

void MdCoedit.cancel(MdCoedit &c) {
  if (c.status == <pending> || c.status == <ready>) c.status = <cancelled>;
}

void MdCoedit.check(MdCoedit &c, MdDocument d) {
  if ((c.status == <pending> || c.status == <ready>) && c.revision != d.revision)
    c.status = <stale>;
}

// A single observation can include two alternative phrasings. No position
// supplied by a provider is trusted. A non-unique quote permits advice only.
bool MdCoedit.answer(MdCoedit &c, MdDocument d, unsigned id, String passage, String quote,
                     String question, String first, String second) {
  c.check(d);
  if (c.status != <pending> || c.id != id || !passage || strcmp(passage, "p1")) return false;
  if (!plain_text(quote, 128) || !plain_text(question, 512) ||
      (first && !plain_text(first, 128)) || (second && (!first || !plain_text(second, 128)))) {
    c.status = <invalid>;
    return false;
  }
  strcpy(c.question, question);
  const char *hit = strstr(c.excerpt, quote);
  c.ambiguous = !hit || strstr(hit + 1, quote);
  int at = c.offset, length = strlen(c.excerpt);
  if (!c.ambiguous) {
    at += hit - c.excerpt;
    length = quote.len();
    strcpy(c.quote, quote);
  }
  c.start = d.source_offset(at, false);
  c.end = d.source_offset(at + length, true);
  if (!c.ambiguous && c.end - c.start == length &&
      !memcmp(d.source.text + c.start, quote, length)) {
    if (first) strcpy(c.alternatives[0], first);
    if (second) strcpy(c.alternatives[1], second);
  }
  c.status = <ready>;
  c.publish = true;
  return true;
}
