// App-only English checking. The component retains marks and applies edits.
import "x2cui" with Ui;
import "md_edit" with MdDocument, MdEditor, MdReviewMenu, MdReviewMark,
  MdReviewChoice, MdReviewEdit, MdEditorResult, MD_CODE, MD_FENCE, MD_RAW, MD_RULE;
#include "platform.h"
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
  Symbol rewrite;
  bool automatic;
  double auto_due;
  int refused;
  unsigned published;
  Block ignored;
  int suggested_at, suggestions;
  MdWord alternatives[3];
  String notice;
} MdProof;

void MdProof.reset(MdProof &p) {
  if (p.ignored) p.ignored.clear();
  memset(p.known, 0, sizeof p.known);
  p.coedit.retire();
  p.rewrite = 0;
  p.automatic = false;
  p.auto_due = 0;
  p.started = false;
  p.notice = NULL;
  p.published = 0;
}

static bool english_letter(unsigned char ch) =>
  (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z');

MdWord lower_word(const char *text, int length) {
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
  if (md_english_contains(word.text)) { *entry = word; return true; }
  return md_word_in(p.ignored, word.text) || md_word_in(p.settings.personal, word.text);
}

// Mark only literal prose. Markdown separators, indentation and hard breaks
// must never become spacing or punctuation fixes.
static void check_run(MdEditor e, int at, int end, Symbol kind) {
  MdDocument d = e.document;
  int left = d.source_offset(at, false), right = d.source_offset(end, true);
  if (right - left == end - at && d.prose_run(at, end) &&
      !memcmp(d.content.text + at, d.source.text + left, end - at))
    e.add_review(left, right, kind);
}

static bool needs_capital(const char *text, int at, int length) {
  if (length < 2) return false;
  for (int i = at; i < at + length; i++)
    if (text[i] < 'a' || text[i] > 'z') return false;
  if (!at || text[at-1] == '\n') return true;
  int i = at;
  while (i && text[i-1] == ' ') i--;
  return i < at && i && strchr(".!?", text[i-1]);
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
  else if (length >= 2 && md_english_available() &&
           (!p.settings.spelling_off || (p.settings.checks & MD_CAPITAL))) {
    bool caps = false;
    for (int i = 1; i < length; i++) caps |= isupper((unsigned char)text[at+i]) != 0;
    if (!caps && !known_word(p, lower_word(text + at, length))) {
      if (!p.settings.spelling_off) e.add_review(start, end, <spelling>);
    } else if ((p.settings.checks & MD_CAPITAL) && needs_capital(text, at, length))
      e.add_review(start, end, <capital>);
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
    if (isspace((unsigned char)text[p.at])) {
      int first = p.at++;
      p.skipping = false;
      if ((p.settings.checks & MD_SPACES) && text[first] == ' ' && first &&
          !isspace((unsigned char)text[first-1])) {
        while (p.at < size && text[p.at] == ' ' && p.at - first < 16) p.at++;
        if (p.at - first > 1 && p.at < size && !isspace((unsigned char)text[p.at]) &&
            d.prose_run(first-1, p.at+1)) check_run(e, first, p.at, <spaces>);
      }
      continue;
    }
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
      if ((p.settings.checks & MD_PUNCTUATION) && strchr("!?,;.", text[i])) {
        int first = i++;
        while (i < p.at && text[i] == text[first]) i++;
        if (i - first > 1 && (text[first] != '.' || i - first == 2)) {
          check_run(e, first, i, <punct>);
          if (e.review_count() >= MD_REVIEW_LIMIT) break;
        }
        continue;
      }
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

void MdProof.toggle_auto(MdProof &p, double now) {
  if (md_browser()) return;
  p.automatic = !p.automatic;
  p.auto_due = p.automatic ? now + 1.2 : 0;
  if (!p.automatic && p.coedit.mode == <inspect>) p.coedit.cancel();
}

// One paragraph, only after opting in for this note. No partial paragraphs
// and no review of source, code, or the contents of another note.
static void auto_review(MdProof &p, MdEditor e, Ui ui, double now) {
  if (!p.automatic || !p.auto_due || p.rewrite || p.coedit.job || e.dialog_open() ||
      e.source_view || e.disabled || e.read_only || e.find_bar.open || !ui.window_focused()) return;
  if (now < p.auto_due) { ui.request_wakeup(p.auto_due - now); return; }
  p.auto_due = 0;
  MdDocument d = e.document;
  int at = d.cursor, end = at;
  while (at && d.content.text[at-1] != '\n' && end - at <= 4096) at--;
  while (end < d.content.length && d.content.text[end] != '\n' && end - at <= 4096) end++;
  if (end - at >= 12 && end - at <= 4096)
    p.coedit.begin(e, <inspect>, at, end);
}

static void publish_review(MdProof &p, MdEditor e) {
  MdCoedit *c = &p.coedit;
  if (!c.publish || c.status != <ready> || (e.review.open && !p.rewrite)) return;
  c.publish = false;
  if (!e.add_review(c.start, c.end, <coedit>)) { c.status = <invalid>; return; }
  p.published = c.id;
  if (!p.rewrite) return;
  for (int i = 1; i <= e.review_count(); i++)
    if (e.review_mark(i).kind == <coedit>) {
      e.review.current = i;
      e.review.reveal = true;
      p.rewrite = 0;
      break;
    }
}

void MdProof.tick(MdProof &p, MdEditor e, Ui ui, double now, bool disabled) {
  if (p.rewrite && (!e.review.open || e.review.current || p.revision != e.document.revision)) {
    p.rewrite = 0;
    p.coedit.cancel();
  }
  if (p.automatic && p.revision != e.document.revision) p.auto_due = now + 1.2;
  if (!disabled) auto_review(p, e, ui, now);
  p.coedit.poll(e.document);
  if (p.coedit.job) ui.request_wakeup(0.04);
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
  publish_review(p, e);
  if (p.rewrite) return;
  if ((p.settings.spelling_off && p.settings.repeat_off && !p.settings.checks) || p.at == p.limit ||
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

// Rank only on inspection. The host keeps copies for case restoration.
static void suggest(MdProof &p, const char *text, int length) {
  MdWord original = lower_word(text, length);
  const char *out[3];
  p.suggestions = md_english_suggest(original.text, out);
  for (int i = 0; i < p.suggestions; i++) {
    p.alternatives[i] = lower_word(out[i], strlen(out[i]));
    if (isupper((unsigned char)*text))
      p.alternatives[i].text[0] = toupper(p.alternatives[i].text[0]);
  }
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
  MdDocument d = e.document;
  if (!e.review.open) {
    if (md_browser()) return menu;
    int start = d.anchor < d.cursor ? d.anchor : d.cursor;
    int end = d.anchor < d.cursor ? d.cursor : d.anchor;
    if (!e.source_view && end > start && end - start <= 256 && d.prose_run(start, end) &&
        d.source_offset(end, true) - d.source_offset(start, false) == end - start)
      menu.selection = (MdReviewChoice){"Rewrite", <rewrite>, .icon = CUI_ICON_SPARKLES};
    return menu;
  }
  MdReviewMark mark = e.review_mark(menu.item);
  if (p.rewrite) {
    menu.wide = true;
    if (p.rewrite == <choose>) {
      menu.title = "Rewrite selection";
      menu.detail = "Ollama · gemma3:4b · Local";
      menu.grid = true;
      menu.choices[menu.count++] = (MdReviewChoice){"Shorter", <shorter>};
      menu.choices[menu.count++] = (MdReviewChoice){"Longer", <longer>};
      menu.choices[menu.count++] = (MdReviewChoice){"Simpler", <simpler>};
      menu.choices[menu.count++] = (MdReviewChoice){"Technical", <technical>};
      menu.choices[menu.count++] = (MdReviewChoice){"Elegant", <elegant>};
      menu.choices[menu.count++] = (MdReviewChoice){"Dry", <dry>};
    } else {
      MdCoedit *c = &p.coedit;
      menu.title = c.job ? "Rewriting locally…" : "Rewrite";
      if (c.job) menu.choices[menu.count++] = (MdReviewChoice){"Stop", <stop>, .footer = true};
      else {
        menu.detail = c.status == <offline> ? "Cannot reach Ollama. Check that gemma3:4b is running locally." :
          c.status == <unchanged> ? "No matching rewrite. Try another style." :
          "Could not match a suggestion to this text. Try a shorter selection.";
        menu.choices[menu.count++] = (MdReviewChoice){"Try again", <again>, .icon = CUI_ICON_REFRESH_CW, .footer = true};
      }
    }
    return menu;
  }
  if (mark.kind == <coedit>) {
    MdCoedit *c = &p.coedit;
    menu.title = c.ambiguous ? "Review · select a shorter passage" : String.new(c.quote);
    menu.detail = p.notice && p.refused == menu.item ? p.notice : String.new(c.question);
    if (c.status == <ready> && !(p.notice && p.refused == menu.item))
      for (int i = 0; i < 2 && *c.alternatives[i]; i++)
        offer(menu, d, mark.start, mark.end, String.new(c.alternatives[i]), c.alternatives[i]);
    if (c.mode) {
      menu.wide = true;
      menu.title = c.mode == <inspect> ? "Suggested rewrite" : "Rewrite selection";
      if (!p.notice || p.refused != menu.item) menu.detail = NULL;
      menu.choices[menu.count++] = (MdReviewChoice){"Try again", <again>, .icon = CUI_ICON_REFRESH_CW, .footer = true};
    }
    menu.choices[menu.count++] = (MdReviewChoice){"Dismiss", <dismiss>, .footer = c.mode != 0};
    return menu;
  }
  if (mark.kind) {
    const char *text = d.source.text + mark.start;
    int length = mark.end - mark.start;
    if (mark.kind in %<capital punct spaces>) {
      bool capital = mark.kind == <capital>, spaces = mark.kind == <spaces>;
      menu.title = capital ? "Capitalization" : spaces ? "Extra spaces" : "Repeated punctuation";
      if (p.notice && p.refused == menu.item) menu.detail = p.notice;
      else {
        MdWord replacement = lower_word(text, capital ? length : 1);
        if (capital) replacement.text[0] = toupper(*text);
        String fix = String.new(replacement.text);
        offer(menu, d, mark.start, mark.end, capital ? fix :
          spaces ? "Use one space" : "Keep one mark", fix);
      }
      menu.choices[menu.count++] = (MdReviewChoice){"Ignore once", <dismiss>, .icon = CUI_ICON_EYE_OFF};
      return menu;
    }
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
  } else menu.title = p.at < p.limit && !(p.settings.spelling_off && p.settings.repeat_off && !p.settings.checks)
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
    case <rewrite>:
      if (md_browser()) break;
      p.auto_due = 0;
      p.coedit.cancel();
      p.rewrite = <choose>;
      e.review.current = 0;
      e.review.anchor_at = -1;
      e.review.open = true;
      break;
    case <stop>:
      p.coedit.cancel();
      p.rewrite = 0;
      break;
    case <shorter>: case <longer>: case <simpler>: case <technical>:
    case <elegant>: case <dry>: case <again>: {
      MdDocument d = e.document;
      MdCoedit *c = &p.coedit;
      bool again = result.review_action == <again>;
      int start = again ? c.offset : d.anchor < d.cursor ? d.anchor : d.cursor;
      int end = again ? c.offset + strlen(c.excerpt) : d.anchor < d.cursor ? d.cursor : d.anchor;
      Symbol mode = again ? c.mode : result.review_action;
      if (again && c.revision != d.revision) break;
      if (!p.coedit.begin(e, mode, start, end) && c.status != <offline>) break;
      p.rewrite = <waiting>;
      e.review.current = 0;
      e.review.anchor_at = -1;
      e.review.open = true;
      break;
    }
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
