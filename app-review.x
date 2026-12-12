// App-only English checking. The component retains marks and applies edits.
import "x2cui" with Ui;
import "md_edit" with MdDocument, MdEditor, MdReviewMenu, MdReviewMark,
  MdReviewChoice, MdReviewEdit, MdEditorResult, MD_CODE, MD_FENCE, MD_RAW, MD_RULE;
#include "spelling/english.h"
#include <ctype.h>

#include "spelling/preferences.x"
#include "coedit.x"

enum { MD_REVIEW_LIMIT = 512 };

typedef struct MdProof {
  unsigned revision;
  int at, origin, limit, previous, previous_length;
  MdWord known[128];
  double due;
  bool started, skipping;
  MdSpelling settings;
  MdCoedit coedit;
  int refused;
  unsigned published;
  Block ignored;
  int suggested_at, suggestions;
  MdWord alternatives[3];
  int ranks[3];
  String notice;
} MdProof;

void MdProof.reset(MdProof &p) {
  if (p.ignored) p.ignored.clear();
  memset(p.known, 0, sizeof p.known);
  p.coedit.retire();
  p.started = false;
  p.notice = NULL;
  p.published = 0;
}

static bool english_letter(unsigned char ch) =>
  (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z');

static MdWord lower_word(const char *text, int length) {
  MdWord word = {0};
  if (length >= MD_WORD_BYTES) return word;
  for (int i = 0; i < length; i++) word.text[i] = tolower((unsigned char)text[i]);
  return word;
}

static bool known_word(MdProof &p, MdWord word) {
  unsigned hash = 0;
  for (int i = 0; word.text[i]; i++) hash = 31 * hash + word.text[i];
  MdWord *entry = &p.known[hash % 128];
  if (!strcmp(entry.text, word.text)) return true;
  if (md_english_level(word.text)) { *entry = word; return true; }
  return md_word_in(p.ignored, word.text) || md_word_in(p.settings.personal, word.text);
}

static void check_word(MdProof &p, MdEditor e, int at, int length) {
  MdDocument d = e.document;
  const char *text = d.content.text;
  int start = d.source_offset(at, false);
  int end = d.source_offset(at + length, true);
  if (end - start != length || memcmp(text + at, d.source.text + start, length)) return;
  bool duplicate = !p.settings.repeat_off && p.previous_length == length &&
    p.previous + length + 1 == at && text[at-1] == ' ' &&
    !memcmp(text + p.previous, text + at, length) &&
    start == d.source_offset(p.previous + length, true) + 1 && d.source.text[start-1] == ' ';
  if (duplicate) e.add_review(start, end, <repeat>);
  else if (!p.settings.spelling_off && md_english_available() && length >= 2) {
    bool caps = false;
    for (int i = 1; i < length; i++) caps |= isupper((unsigned char)text[at+i]) != 0;
    if (!caps && !known_word(p, lower_word(text + at, length)))
      e.add_review(start, end, <spelling>);
  }
  p.previous = at;
  p.previous_length = length;
}

// Bound each pass, even inside a long URL or an unbroken identifier. Scan
// whitespace-delimited spans first so that a bare address is skipped whole.
static void scan_words(MdProof &p, MdEditor e) {
  MdDocument d = e.document;
  const char *text = d.content.text;
  int size = p.limit;
  int stop = p.at + 4096;
  while (p.at < size && p.at < stop && e.review_count() < MD_REVIEW_LIMIT) {
    if (isspace((unsigned char)text[p.at])) { p.at++; p.skipping = false; continue; }
    int start = p.at;
    bool skip = p.skipping;
    while (p.at < size && !isspace((unsigned char)text[p.at]) && p.at - start < 256) {
      unsigned char ch = text[p.at++];
      if (ch == '/' || ch == '@' || ch == '_' || ch == '\\') skip = true;
      if (ch == '.' && p.at < size && english_letter(text[p.at])) skip = true;
    }
    p.skipping = p.at < size && !isspace((unsigned char)text[p.at]);
    if (skip || p.skipping) continue;
    for (int i = start; i < p.at;) {
      if (!english_letter(text[i])) { i++; continue; }
      int first = i;
      while (i < p.at && english_letter(text[i])) i++;
      int length = i - first;
      if (length >= MD_WORD_BYTES || !d.prose_run(first, i)) continue;
      // Check English only. Leave Unicode words, contractions and identifiers alone.
      if ((first > start && (isdigit((unsigned char)text[first-1]) || text[first-1] == '\'' ||
            (unsigned char)text[first-1] >= 128)) ||
          (i < p.at && (isdigit((unsigned char)text[i]) || text[i] == '\'' ||
            (unsigned char)text[i] >= 128))) continue;
      check_word(p, e, first, length);
      if (e.review_count() >= MD_REVIEW_LIMIT) break;
    }
  }
}

// Start at the visible paragraph, then wrap to the beginning once. Limit
// the backward search too, including for a multi-megabyte unbroken line.
static int visible_start(MdEditor e) {
  if (e.layout.revision != e.document.revision || !e.layout.line_count) return 0;
  int low = 0, high = e.layout.line_count;
  while (low + 1 < high) {
    int mid = (low + high) / 2;
    if (e.layout.lines[mid].y <= e.viewport.y - e.rect.y) low = mid;
    else high = mid;
  }
  int at = e.layout.lines[low].start;
  if (e.source_view) at = e.document.visible_offset(at);
  for (int i = at; i > 0 && i > at - 4096; i--)
    if (e.document.content.text[i-1] == '\n') return i;
  return 0;
}

void MdProof.tick(MdProof &p, MdEditor e, Ui ui, double now) {
  p.coedit.check(e.document);
  if (p.published && (p.coedit.id != p.published || p.coedit.status != <ready>)) {
    for (int i = 1; i <= e.review_count(); i++)
      if (e.review_mark(i).kind == <coedit>) {
        if (e.review.current == i) e.review.open = false;
        e.dismiss_review(i);
        break;
      }
    p.published = 0;
  }
  if (!p.started || p.revision != e.document.revision) {
    p.started = true;
    p.revision = e.document.revision;
    p.at = p.origin = p.previous_length = 0;
    p.limit = e.document.content.length;
    p.suggested_at = -1;
    p.skipping = false;
    p.notice = NULL;
    p.due = now + 0.25;
    e.clear_review();
    p.coedit.publish = p.coedit.status == <ready>;
  }
  if (p.coedit.publish && !e.review.open && p.coedit.status == <ready>) {
    if (!e.add_review(p.coedit.start, p.coedit.end, <coedit>)) p.coedit.status = <invalid>;
    p.published = p.coedit.id;
    p.coedit.publish = false;
  }
  if ((p.settings.spelling_off && p.settings.repeat_off) || p.at == p.limit ||
      e.review_count() >= MD_REVIEW_LIMIT || (e.review.open && e.review_count())) return;
  if (!e.review.open && now < p.due) { ui.request_wakeup(p.due - now); return; }
  if (p.due) {
    p.due = 0;
    p.at = p.origin = visible_start(e);
  }
  scan_words(p, e);
  if (e.review.open && e.review_count()) e.review.current = 1;
  if (p.at == p.limit && p.origin) {
    p.limit = p.origin;
    p.origin = p.at = p.previous_length = 0;
    p.skipping = false;
  }
  if (p.at < p.limit) ui.request_wakeup(0.01);
}

// Rank only on inspection. Prefer a transposition to a substitution of
// similar rank, and keep at most three distinct candidates.
static void consider(MdProof &p, MdWord candidate, int cost) {
  int level = md_english_level(candidate.text);
  if (!level) return;
  int rank = level + cost, i = 0;
  for (int j = 0; j < p.suggestions; j++)
    if (!strcmp(p.alternatives[j].text, candidate.text)) return;
  while (i < p.suggestions && p.ranks[i] <= rank) i++;
  if (i == 3) return;
  if (p.suggestions < 3) p.suggestions++;
  for (int j = p.suggestions - 1; j > i; j--) {
    p.ranks[j] = p.ranks[j-1];
    p.alternatives[j] = p.alternatives[j-1];
  }
  p.ranks[i] = rank;
  p.alternatives[i] = candidate;
}

static void suggest(MdProof &p, const char *text, int length) {
  MdWord original = lower_word(text, length);
  p.suggestions = 0;
  for (int i = 0; i <= length; i++) {
    MdWord candidate = original;
    if (i + 1 < length) {
      candidate.text[i] = original.text[i+1];
      candidate.text[i+1] = original.text[i];
      consider(p, candidate, 0);
    }
    if (i < length) {
      candidate = original;
      memmove(candidate.text + i, original.text + i + 1, length - i);
      consider(p, candidate, 6);
      candidate = original;
      for (char c = 'a'; c <= 'z'; c++) {
        candidate.text[i] = c;
        consider(p, candidate, 10);
      }
    }
    if (length + 1 < MD_WORD_BYTES) {
      candidate = original;
      memmove(candidate.text + i + 1, original.text + i, length - i + 1);
      for (char c = 'a'; c <= 'z'; c++) {
        candidate.text[i] = c;
        consider(p, candidate, 6);
      }
    }
  }
  if (isupper((unsigned char)*text))
    for (int i = 0; i < p.suggestions; i++)
      p.alternatives[i].text[0] = toupper(p.alternatives[i].text[0]);
}

static void offer(MdReviewMenu &menu, MdDocument d, int start, int end,
                  String label, const char *replacement) {
  MdReviewEdit edit = {.id = menu.item, .revision = d.revision, .start = start,
    .expected = d.source.text + start, .removed = end - start,
    .replacement = replacement, .inserted = strlen(replacement)};
  menu.choices[menu.count++] = (MdReviewChoice){label, <apply>, edit};
}

static MdWord personal_at_caret(MdSpelling &s, MdDocument d) {
  int start = d.cursor, end = d.cursor;
  const char *text = d.content.text;
  while (start && end - start < MD_WORD_BYTES && english_letter(text[start-1])) start--;
  while (end < d.content.length && end - start < MD_WORD_BYTES && english_letter(text[end])) end++;
  MdWord word = lower_word(text + start, end - start);
  return md_word_in(s.personal, word.text) ? word : (MdWord){0};
}

MdReviewMenu MdProof.menu(MdProof &p, MdEditor e) {
  MdReviewMenu menu = {.item = e.review.current};
  if (!e.review.open) return menu;
  MdReviewMark mark = e.review_mark(menu.item);
  MdDocument d = e.document;
  if (mark.kind == <coedit>) {
    MdCoedit *c = &p.coedit;
    menu.title = c.ambiguous ? "Review · select a shorter passage" : String.new(c.quote);
    menu.detail = p.notice && p.refused == menu.item ? p.notice : String.new(c.question);
    if (c.status == <ready> && !(p.notice && p.refused == menu.item))
      for (int i = 0; i < 2 && *c.alternatives[i]; i++)
        offer(menu, d, mark.start, mark.end, String.new(c.alternatives[i]), c.alternatives[i]);
    menu.choices[menu.count++] = (MdReviewChoice){"Dismiss", <dismiss>};
    return menu;
  }
  if (mark.kind) {
    const char *text = d.source.text + mark.start;
    int length = mark.end - mark.start;
    bool repeat = mark.kind == <repeat>;
    menu.title = repeat ? "Repeated word" : "Spelling";
    if (p.notice && p.refused == menu.item) menu.detail = p.notice;
    else if (repeat) offer(menu, d, mark.start - 1, mark.end, "Remove duplicate", "");
    else {
      if (length >= MD_WORD_BYTES) return menu;
      if (p.suggested_at != mark.start) {
        suggest(p, text, length);
        p.suggested_at = mark.start;
      }
      for (int i = 0; i < p.suggestions; i++) {
        const char *word = p.alternatives[i].text;
        offer(menu, d, mark.start, mark.end, String.new(word), word);
      }
      if (!p.suggestions) menu.detail = "No close match";
    }
    menu.choices[menu.count++] = (MdReviewChoice){"Ignore once", <dismiss>, .icon = CUI_ICON_EYE_OFF};
    if (!repeat) menu.choices[menu.count++] = (MdReviewChoice){
      "Ignore in this note", <ignore>, .icon = CUI_ICON_FILE_TEXT};
  } else menu.title = p.at < p.limit && !(p.settings.spelling_off && p.settings.repeat_off)
    ? "Checking…" : "No suggestions";
  MdSpelling *s = &p.settings;
  if (s.op) return menu;
  if (s.pending) {
    menu.choices[menu.count++] = (MdReviewChoice){"Unsaved preferences · Retry", <retry>};
    return menu;
  }
  if (s.unreadable || !s.store) {
    if (!menu.detail) menu.detail = "Preferences unavailable. Changes last until you quit.";
  } else {
    MdWord word = personal_at_caret(p.settings, d);
    if (*word.text) menu.choices[menu.count++] = (MdReviewChoice){
      String.format("Forget %s", word.text), <forget>, .icon = mark.kind ? CUI_ICON_MINUS : NULL};
    else if (mark.kind == <spelling> && (!s.personal || s.personal.length < MD_PERSONAL_LIMIT))
      menu.choices[menu.count++] = (MdReviewChoice){"Add to dictionary", <learn>, .icon = CUI_ICON_PLUS_CIRCLE};
  }
  if (!md_english_available()) menu.detail = "English dictionary unavailable";
  else menu.choices[menu.count++] = (MdReviewChoice){
    p.settings.spelling_off ? "Check English spelling" : "Turn spelling off", <spell>,
    .icon = mark.kind ? CUI_ICON_TYPE : NULL, .toggle = true, .selected = !s.spelling_off};
  menu.choices[menu.count++] = (MdReviewChoice){
    p.settings.repeat_off ? "Check repeated words" : "Turn repetition check off", <repeats>,
    .icon = mark.kind ? CUI_ICON_REPEAT : NULL, .toggle = true, .selected = !s.repeat_off};
  return menu;
}

void MdProof.finish(MdProof &p, MdEditor e, Ui ui, MdEditorResult result) {
  if (!result.review_action) return;
  p.notice = NULL;
  MdReviewMark mark = e.review_mark(result.review_id);
  switch (result.review_action) {
    case <dismiss>:
      if (mark.kind == <coedit>) p.coedit.status = <dismissed>;
      e.dismiss_review(result.review_id);
      break;
    case <spell>: case <repeats>: case <retry>: case <learn>: case <forget>: {
      MdWord word = {0};
      if (result.review_action == <learn>) {
        if (mark.kind != <spelling>) break;
        word = lower_word(e.document.source.text + mark.start, mark.end - mark.start);
      } else if (result.review_action == <forget>) word = personal_at_caret(p.settings, e.document);
      p.settings.change(result.review_action, word);
      p.started = false;
      break;
    }
    case <ignore>: {
      if (mark.kind != <spelling>) break;
      MdWord word = lower_word(e.document.source.text + mark.start, mark.end - mark.start);
      if (!p.ignored) p.ignored = Block.new(sizeof(MdWord));
      md_keep_word(p.ignored, word);
      p.started = false;
      break;
    }
    case <apply>:
      if (result.review_outcome == <applied> && result.review_kind == <coedit>)
        p.coedit.status = <accepted>;
      if (result.review_outcome != <applied> && mark.kind) {
        p.refused = result.review_id;
        p.notice = result.review_outcome == <limit> ? "The change does not fit." :
          "Edit this passage manually to preserve formatting.";
        e.review.open = true;
      }
      break;
    default: break;
  }
  ui.request_redraw();
}
