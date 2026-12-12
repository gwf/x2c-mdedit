#include "encoding.x"
#include <ctype.h>
#include <stdbool.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

// The editable document stores visible UTF-8 and one style per byte. Byte
// offsets stay stable across the editor, undo records, and clipboard boundary.
enum MdLimits {
  // Documents hold up to 16 MiB of Markdown source.
  MD_CAP = 16 * 1024 * 1024, MD_SOURCE_CAP = MD_CAP,
  MD_HISTORY_BYTES = 128 * 1024 * 1024, MD_LINKS = 4096
};
enum MdMarks { MD_BOLD = 1, MD_ITALIC = 2, MD_CODE = 4, MD_STRIKE = 8 };
// Heading values double as levels. Keep the block kind to one byte because
// visible text and every retained edit store a style for each byte.
enum MdBlocks {
  MD_PARAGRAPH, MD_H1, MD_H2, MD_H3, MD_H4, MD_H5, MD_H6,
  MD_BULLET, MD_ORDERED, MD_QUOTE, MD_FENCE, MD_RULE, MD_TASK, MD_DONE, MD_RAW
};

// The depth is a list level. A fence alternates it so that adjacent fences
// stay apart. A raw line keeps the level of the item that holds it, and a
// high bit when no blank line precedes the line.
// The info names a fence language, a list number that breaks the sequence,
// or the line ending and blank lines after a raw line.
typedef struct MdStyle {
  unsigned char marks, kind, depth;
  unsigned short link, info;
} MdStyle;

// Selections and typing state are independent of exact Markdown spelling.
typedef struct MdUndoState {
  int length, source_length, cursor, anchor, source_cursor, source_anchor;
  MdStyle typing;
} MdUndoState;

// A temporary before-image owns styles, NUL-terminated visible text and source.
typedef struct MdUndoImage {
  char *data;
  MdUndoState state;
} MdUndoImage;

typedef struct MdUndoRange { int at, removed, inserted; } MdUndoRange;

// Payload order: removed/inserted styles, visible bytes, then source bytes.
// History owns the records and payloads; reference IDs stay live on either side.
class MdUndoEdit struct {
  MdUndoEdit previous, next;
  char *data;
  size_t bytes;
  MdUndoRange visible, source;
  MdUndoState before, after;
} *;

MdUndoEdit MdUndoEdit.new(Scope *storage) {
  MdUndoEdit edit = Scope.malloc_in(storage, sizeof *edit);
  memset(edit, 0, sizeof *edit);
  return edit;
}

typedef struct MdContent {
  char *text;
  MdStyle *style;
  int length, capacity;
  char *links[MD_LINKS];
  int link_count;
} MdContent;

// The source bytes and maps are replaced together. Map indices refer to
// visible byte boundaries, including the boundary after the last byte.
typedef struct MdSourceBoundary {
  int start, end;
} MdSourceBoundary;

typedef struct MdSource {
  char *text;
  int length, cursor, anchor, mapped_length;
  MdSourceBoundary *boundaries;
  unsigned char *syntax;
} MdSource;

typedef struct MdHistory {
  MdUndoEdit first, last, current;
  size_t bytes;
  int count, at; // Applied transactions, not a snapshot index.
} MdHistory;

// Only the preceding typing group survives between edits.
typedef struct MdTypingGroup {
  bool active, source;
  int cursor;
  double time;
} MdTypingGroup;

// A failed capacity check records the first bound exceeded by the operation.
typedef struct MdLimit {
  Symbol kind;
  size_t actual, maximum;
} MdLimit;

// A single approved literal correction. Both byte spans are borrowed for the
// call. The target is [start, start + removed) in this revision's source.
typedef struct MdReviewEdit {
  unsigned id, revision;
  int start, removed, inserted;
  const char *expected, *replacement;
} MdReviewEdit;

typedef struct MdDocument {
  Scope storage;  // Retained payloads share the document handle's scope.
  MdContent content;
  MdSource source;
  MdHistory history;
  MdTypingGroup group;
  MdUndoImage edit;
  int cursor, anchor;
  MdStyle typing;
  unsigned revision;
  bool refused;
  MdLimit limit;
} *MdDocument;

$cleanup.by(MdDocument, close);

MdDocument MdDocument.new(void) {
  MdDocument d = xcalloc(1, sizeof *d);
  d.storage = *Scope.top();
  MdDocument.reserve_content(d, 1);
  d.content.text[0] = 0;
  d.content.style[0] = (MdStyle){0};
  return d;
}

module bool MdDocument.refuse_limit(MdDocument d, Symbol kind,
  size_t actual, size_t maximum) {
  if (!d.limit.kind) d.limit = (MdLimit){kind, actual, maximum};
  d.refused = true;
  return false;
}

void MdDocument.close(MdDocument d) {
  if (!d) return;
  MdHistory.clear(d.history);
  MdUndoImage.clear(d.edit);
  MdContent.clear_links(d.content);
  xfree(d.content.text);
  xfree(d.content.style);
  MdSource.release(d.source);
  xfree(d);
}

static void MdSource.release(MdSource &source) {
  xfree(source.text);
  xfree(source.boundaries);
  xfree(source.syntax);
  source = (MdSource){0};
}

bool MdStyle.is_list(MdStyle style) =>
  style.kind == MD_BULLET || style.kind == MD_ORDERED ||
  style.kind == MD_TASK || style.kind == MD_DONE;

module bool MdStyle.is_heading(MdStyle style) =>
  style.kind >= MD_H1 && style.kind <= MD_H6;

// These cursors traverse the mutable byte buffer without interning a String.
int md_next(const char *text, int length, int at) {
  if (at >= length) return length;
  do at++; while (at < length && ((unsigned char) text[at] & 0xc0) == 0x80);
  return at;
}

int md_prev(const char *text, int at) {
  if (at <= 0) return 0;
  do at--; while (at > 0 && ((unsigned char) text[at] & 0xc0) == 0x80);
  return at;
}

int md_start(MdDocument d, int at) {
  while (at > 0 && d.content.text[at - 1] != '\n') at--;
  return at;
}

int md_end(MdDocument d, int at) {
  while (at < d.content.length && d.content.text[at] != '\n') at++;
  return at;
}

static int MdDocument.selection_start(MdDocument d) =>
  d.anchor < d.cursor ? d.anchor : d.cursor;

static int MdDocument.selection_end(MdDocument d) =>
  d.anchor > d.cursor ? d.anchor : d.cursor;

// Private package methods require type-qualified calls with this compiler.
static void MdUndoImage.clear(MdUndoImage &image) {
  xfree(image.data);
  image = (MdUndoImage){0};
}

module inline void _append_undo_edit(MdHistory &history, MdUndoEdit edit) {
  edit.previous = history.last;
  if (edit.previous) edit.previous.next = edit;
  else history.first = edit;
  history.last = edit;
  history.count++;
  history.bytes += edit.bytes;
}

static void MdHistory.remove(MdHistory &history, MdUndoEdit edit) {
  if (edit.previous) edit.previous.next = edit.next;
  else history.first = edit.next;
  if (edit.next) edit.next.previous = edit.previous;
  else history.last = edit.previous;
  history.bytes -= edit.bytes;
  history.count--;
  xfree(edit.data);
  xfree(edit);
}

static void MdHistory.clear(MdHistory &history) {
  while (history.first) MdHistory.remove(history, history.first);
  history = (MdHistory){0};
}

module void MdContent.clear_links(MdContent &content) {
  while (content.link_count) {
    int at = content.link_count--;
    xfree(content.links[at]);
    content.links[at] = NULL;
  }
}

static MdUndoState MdDocument.undo_state(MdDocument d) =>
  (MdUndoState){d.content.length, d.source.length, d.cursor, d.anchor,
    d.source.cursor, d.source.anchor, d.typing};

static MdUndoImage MdDocument.capture(MdDocument d) {
  MdUndoImage image = {.state = MdDocument.undo_state(d)};
  size_t count = d.content.length + 1;
  size_t styles = count * sizeof(MdStyle);
  image.data = Scope.malloc_in(&d.storage, styles + count + d.source.length + 1);
  memcpy(image.data, d.content.style, styles);
  memcpy(image.data + styles, d.content.text, count);
  memcpy(image.data + styles + count, d.source.text ? d.source.text : "",
    d.source.length + 1);
  return image;
}

static bool same_style(MdStyle a, MdStyle b) =>
  a.marks == b.marks && a.kind == b.kind && a.depth == b.depth &&
  a.link == b.link && a.info == b.info;

static MdUndoEdit MdDocument.delta(MdDocument d, MdUndoImage image) {
  const MdStyle *styles = (const MdStyle *)image.data;
  const char *text = image.data + (image.state.length + 1) * sizeof(MdStyle);
  const char *source = text + image.state.length + 1;
  int start = 0, old_end = image.state.length + 1, end = d.content.length + 1;
  while (start < old_end && start < end && text[start] == d.content.text[start] &&
      same_style(styles[start], d.content.style[start])) start++;
  while (old_end > start && end > start && text[old_end - 1] == d.content.text[end - 1] &&
      same_style(styles[old_end - 1], d.content.style[end - 1])) { old_end--; end--; }
  MdUndoEdit edit = MdUndoEdit.new(&d.storage);
  edit.before = image.state;
  edit.after = MdDocument.undo_state(d);
  edit.visible = (MdUndoRange){start, old_end - start, end - start};
  start = 0; old_end = image.state.source_length; end = d.source.length;
  while (start < old_end && start < end && source[start] == d.source.text[start]) start++;
  while (old_end > start && end > start && source[old_end - 1] == d.source.text[end - 1])
    { old_end--; end--; }
  edit.source = (MdUndoRange){start, old_end - start, end - start};
  size_t visible = edit.visible.removed + edit.visible.inserted;
  size_t size = visible * (sizeof(MdStyle) + 1) + edit.source.removed + edit.source.inserted;
  edit.bytes = sizeof *edit + (size ? size : 1);
  edit.data = Scope.malloc_in(&d.storage, size ? size : 1);
  char *out = edit.data;
  memcpy(out, styles + edit.visible.at, edit.visible.removed * sizeof(MdStyle));
  out += edit.visible.removed * sizeof(MdStyle);
  memcpy(out, d.content.style + edit.visible.at, edit.visible.inserted * sizeof(MdStyle));
  out += edit.visible.inserted * sizeof(MdStyle);
  memcpy(out, text + edit.visible.at, edit.visible.removed); out += edit.visible.removed;
  memcpy(out, d.content.text + edit.visible.at, edit.visible.inserted); out += edit.visible.inserted;
  memcpy(out, source + edit.source.at, edit.source.removed); out += edit.source.removed;
  memcpy(out, d.source.text + edit.source.at, edit.source.inserted);
  return edit;
}

// Patch a temporary image as well as the live model, so grouped edits retain
// the first before-state without retaining a full image between keystrokes.
static void MdUndoImage.apply(MdUndoImage &image, MdUndoEdit edit, bool forward,
  Scope *storage) {
  MdUndoState state = forward ? edit.after : edit.before;
  int removed = forward ? edit.visible.removed : edit.visible.inserted;
  int inserted = forward ? edit.visible.inserted : edit.visible.removed;
  int source_removed = forward ? edit.source.removed : edit.source.inserted;
  int source_inserted = forward ? edit.source.inserted : edit.source.removed;
  const char *old_styles = image.data;
  const char *old_text = old_styles + (image.state.length + 1) * sizeof(MdStyle);
  const char *old_source = old_text + image.state.length + 1;
  const char *styles = edit.data + (forward ? edit.visible.removed * sizeof(MdStyle) : 0);
  const char *text = edit.data + (edit.visible.removed + edit.visible.inserted) * sizeof(MdStyle)
    + (forward ? edit.visible.removed : 0);
  const char *source = edit.data + (edit.visible.removed + edit.visible.inserted) *
    (sizeof(MdStyle) + 1) + (forward ? edit.source.removed : 0);
  size_t count = state.length + 1, style_bytes = count * sizeof(MdStyle);
  char *data = Scope.malloc_in(storage, style_bytes + count + state.source_length + 1);
  int at = edit.visible.at, tail = image.state.length + 1 - at - removed;
  memcpy(data, old_styles, at * sizeof(MdStyle));
  memcpy(data + at * sizeof(MdStyle), styles, inserted * sizeof(MdStyle));
  memcpy(data + (at + inserted) * sizeof(MdStyle),
    old_styles + (at + removed) * sizeof(MdStyle), tail * sizeof(MdStyle));
  char *visible = data + style_bytes;
  memcpy(visible, old_text, at);
  memcpy(visible + at, text, inserted);
  memcpy(visible + at + inserted, old_text + at + removed, tail);
  char *markdown = visible + count;
  at = edit.source.at;
  memcpy(markdown, old_source, at);
  memcpy(markdown + at, source, source_inserted);
  memcpy(markdown + at + source_inserted, old_source + at + source_removed,
    image.state.source_length + 1 - at - source_removed);
  MdUndoImage.clear(image);
  image = (MdUndoImage){data, state};
}

static void MdDocument.restore(MdDocument d, MdUndoImage image) {
  size_t count = image.state.length + 1, styles = count * sizeof(MdStyle);
  MdDocument.reserve_content(d, count);
  memcpy(d.content.style, image.data, styles);
  memcpy(d.content.text, image.data + styles, count);
  d.content.length = image.state.length;
  d.cursor = image.state.cursor; d.anchor = image.state.anchor;
  d.typing = image.state.typing;
  MdDocument.restore_source(d, image.data + styles + count);
  d.source.cursor = image.state.source_cursor;
  d.source.anchor = image.state.source_anchor;
}

void MdDocument.undo(MdDocument d, bool redo) {
  MdUndoEdit edit = redo ? (d.history.current ? d.history.current.next : d.history.first)
    : d.history.current;
  if (!edit) return;
  MdUndoImage image = MdDocument.capture(d);
  MdUndoImage.apply(image, edit, redo, &d.storage);
  MdDocument.restore(d, image);
  MdUndoImage.clear(image);
  d.history.current = redo ? edit : edit.previous;
  d.history.at += redo ? 1 : -1;
  d.revision++;
  d.break_group();
}

// Parser tokens borrow a byte span. Compare it without interning every URL.
static int find_link(MdContent &content, const char *url, int length) {
  for (int i = 1; i <= content.link_count; i++) {
    const char *stored = content.links[i];
    if (stored && !strncmp(stored, url, length) && !stored[length]) return i;
  }
  return 0;
}

// Reclaimed slots are empty below the count. Returns zero when none is free.
static int free_link_slot(MdContent &content) {
  int at = 1;
  while (at <= content.link_count && content.links[at]) at++;
  if (at == MD_LINKS) return 0;
  if (at > content.link_count) content.link_count = at;
  return at;
}

static int free_link_slots(MdContent &content) {
  int slots = MD_LINKS - 1 - content.link_count;
  for (int i = 1; i <= content.link_count; i++) slots += !content.links[i];
  return slots;
}

int MdDocument.link(MdDocument d, const char *url, int length) {
  int existing = find_link(d.content, url, length);
  if (existing) return existing;
  int at = free_link_slot(d.content);
  if (!at) {
    d.refuse_limit(<refs>, MD_LINKS, MD_LINKS - 1);
    return 0;
  }
  char *copy = Scope.malloc_in(&d.storage, length + 1);
  memcpy(copy, url, length);
  copy[length] = 0;
  d.content.links[at] = copy;
  return at;
}

static void mark_links(bool *used, const MdStyle *styles, int count) {
  for (int i = 0; i < count; i++) {
    used[styles[i].link] = true;
    used[styles[i].info] = true;
  }
}

// Frees the entries that neither the document nor a retained edit refers to.
// Call it only between edits: an ID that no style holds yet is reclaimed.
static void MdDocument.reclaim_links(MdDocument d) {
  bool used[MD_LINKS] = {0};
  mark_links(used, d.content.style, d.content.length + 1);
  mark_links(used, &d.typing, 1);
  for (MdUndoEdit edit = d.history.first; edit; edit = edit.next) {
    mark_links(used, (const MdStyle *)edit.data,
      edit.visible.removed + edit.visible.inserted);
    mark_links(used, &edit.before.typing, 1);
    mark_links(used, &edit.after.typing, 1);
  }
  for (int i = 1; i <= d.content.link_count; i++) {
    if (used[i]) continue;
    xfree(d.content.links[i]);
    d.content.links[i] = NULL;
  }
  while (d.content.link_count && !d.content.links[d.content.link_count])
    d.content.link_count--;
}

// Reserve the terminator and its style along with the visible bytes.
module void MdDocument.reserve_content(MdDocument d, int needed) {
  if (needed <= d.content.capacity) return;
  int capacity = d.content.capacity ? 2 * d.content.capacity : 64;
  if (capacity < needed) capacity = needed;
  if (capacity > MD_CAP) capacity = MD_CAP;
  if (d.content.text)
    d.content.text = xrealloc(d.content.text, capacity);
  else d.content.text = Scope.malloc_in(&d.storage, capacity);
  size_t style_size = capacity * sizeof(MdStyle);
  if (d.content.style)
    d.content.style = xrealloc(d.content.style, style_size);
  else d.content.style = Scope.malloc_in(&d.storage, style_size);
  d.content.capacity = capacity;
}

bool MdDocument.load(MdDocument d, String source) =>
  load_document_bytes(d, source ? source : "", source.len());

// Host buffers are already borrowed, NUL-terminated bytes.
module bool load_document_bytes(MdDocument d, const char *source,
  size_t size) {
  d.limit = (MdLimit){0};
  if (size >= MD_SOURCE_CAP)
    return d.refuse_limit(<source>, size, MD_SOURCE_CAP - 1);
  MdDocument next = auto MdDocument.new();
  MdSource.copy(next.source, source, size);
  if (!parse_markdown(next)) {
    d.limit = next.limit;
    d.refused = true;
    return false;
  }
  MdHistory.clear(d.history);
  MdUndoImage.clear(d.edit);
  MdContent.clear_links(d.content);
  if (d.storage != next.storage)
    for (int i = 1; i <= next.content.link_count; i++)
      Scope.move(next.content.links[i], &d.storage);
  MdDocument.take_visible(d, next);
  memcpy(d.content.links, next.content.links, sizeof d.content.links);
  d.content.link_count = next.content.link_count;
  next.content.link_count = 0;
  MdDocument.take_source(d, next);
  d.cursor = next.cursor;
  d.anchor = next.anchor;
  d.typing = next.typing;
  d.refused = false;
  d.break_group();
  d.source_from_selection();
  d.revision++;
  return true;
}

bool MdDocument.import_edit(MdDocument d, String source) {
  size_t length = source.len();
  d.limit = (MdLimit){0};
  if (length >= MD_SOURCE_CAP)
    return d.refuse_limit(<source>, length, MD_SOURCE_CAP - 1);
  MdDocument next = auto MdDocument.new();
  MdSource.copy(next.source, source ? source : "", length);
  return MdDocument.apply_source_edit(d, next, 0, false);
}

static bool MdDocument.apply_source_edit(
  MdDocument d, MdDocument next, int cursor, bool typing) {
  int map[MD_LINKS] = {0};
  if (!parse_markdown(next)) {
    d.limit = next.limit;
    d.refused = true;
    return false;
  }
  if (!MdDocument.can_merge_links(d, next, map)) return false;
  MdDocument.begin_edit(d);
  MdDocument.merge_links(d, next, map);
  MdDocument.take_visible(d, next);
  MdDocument.take_source(d, next);
  d.source.cursor = d.source.anchor = MdDocument.source_boundary(d, cursor);
  d.cursor = d.anchor = d.visible_offset(d.source.cursor);
  d.typing = d.content.style[d.cursor];
  MdDocument.record_edit(d, typing, true, edit_time());
  return true;
}

static int map_links(MdDocument d, MdDocument next, int *map) {
  int needed = 0;
  for (int i = 1; i <= next.content.link_count; i++) {
    const char *link = next.content.links[i];
    map[i] = link ? find_link(d.content, link, strlen(link)) : 0;
    if (link && !map[i]) needed++;
  }
  return needed;
}

// Check capacity before changing either the current document or the link IDs.
static bool MdDocument.can_merge_links(
  MdDocument d, MdDocument next, int *map) {
  if (map_links(d, next, map) <= free_link_slots(d.content)) return true;
  MdDocument.reclaim_links(d);
  int needed = map_links(d, next, map), free = free_link_slots(d.content);
  if (needed <= free) return true;
  return d.refuse_limit(<refs>, MD_LINKS - 1 - free + needed, MD_LINKS - 1);
}

static void MdDocument.merge_links(MdDocument d, MdDocument next, int *map) {
  for (int i = 1; i <= next.content.link_count; i++) {
    char *link = next.content.links[i];
    if (map[i] || !link) continue;
    if (d.storage != next.storage) Scope.move(link, &d.storage);
    map[i] = free_link_slot(d.content);
    d.content.links[map[i]] = link;
    next.content.links[i] = NULL;
  }
  for (int i = 0; i <= next.content.length; i++) {
    MdStyle *style = &next.content.style[i];
    style.link = map[style.link];
    style.info = map[style.info];
  }
}

static void MdSource.copy(MdSource &source, const char *text, int length) {
  source.text = xmalloc(length + 1);
  if (length) memcpy(source.text, text, length);
  source.text[length] = 0;
  source.length = length;
}

static void MdDocument.take_visible(MdDocument d, MdDocument next) {
  if (d.storage != next.storage) {
    Scope.move(next.content.text, &d.storage);
    Scope.move(next.content.style, &d.storage);
  }
  xfree(d.content.text);
  xfree(d.content.style);
  d.content.text = next.content.text;
  d.content.style = next.content.style;
  d.content.length = next.content.length;
  d.content.capacity = next.content.capacity;
  next.content.text = NULL;
  next.content.style = NULL;
}

// The source view keeps exact input until a formatted edit serializes it.
static void MdDocument.take_source(MdDocument d, MdDocument next) {
  if (d.storage != next.storage) {
    Scope.move(next.source.text, &d.storage);
    Scope.move(next.source.boundaries, &d.storage);
    Scope.move(next.source.syntax, &d.storage);
  }
  MdSource.release(d.source);
  d.source = next.source;
  next.source = (MdSource){0};
}

static void MdDocument.restore_source(MdDocument d, const char *source) {
  MdDocument next = auto MdDocument.new();
  MdSource.copy(next.source, source, strlen(source));
  parse_markdown(next);
  MdDocument.take_source(d, next);
}

static bool MdDocument.refresh_source(MdDocument d) {
  MdDocument work = auto MdDocument.new();
  Buffer markdown = auto Buffer.new();
  write_markdown(d, work, markdown);
  if (markdown.len() >= MD_SOURCE_CAP)
    return d.refuse_limit(<source>, markdown.len(), MD_SOURCE_CAP - 1);
  MdSource.copy(work.source, markdown.content.bytes, markdown.len());
  if (!parse_markdown(work)) { d.limit = work.limit; d.refused = true; return false; }
  MdDocument.take_source(d, work);
  d.source_from_selection();
  return true;
}

int MdDocument.source_offset(MdDocument d, int visible, bool end_affinity) {
  if (!d.source.boundaries) return 0;
  visible = visible < 0 ? 0 : visible > d.content.length ? d.content.length
    : visible;
  // Empty trailing paragraphs can exist in the editor without Markdown bytes.
  if (visible > d.source.mapped_length) return d.source.length;
  MdSourceBoundary boundary = d.source.boundaries[visible];
  return end_affinity ? boundary.end : boundary.start;
}

int MdDocument.visible_offset(MdDocument d, int source) {
  if (!d.source.boundaries) return 0;
  int low = 0, high = d.source.mapped_length < d.content.length
    ? d.source.mapped_length : d.content.length;
  while (low < high) {
    int middle = (low + high + 1) / 2;
    if (d.source.boundaries[middle].end <= source) low = middle;
    else high = middle - 1;
  }
  return MdDocument.visible_boundary(d, low);
}

void MdDocument.source_from_selection(MdDocument d) {
  bool reversed = d.anchor > d.cursor;
  if (d.anchor == d.cursor) {
    int source = d.source_offset(d.cursor, d.cursor > 0);
    d.source.anchor = d.source.cursor = source;
  }
  else {
    d.source.anchor = d.source_offset(d.anchor, reversed);
    d.source.cursor = d.source_offset(d.cursor, !reversed);
  }
}

static int MdDocument.source_boundary(MdDocument d, int at) {
  at = at < 0 ? 0 : at > d.source.length ? d.source.length : at;
  while (at > 0 && at < d.source.length &&
         ((unsigned char) d.source.text[at] & 0xc0) == 0x80) at--;
  return at;
}

void MdDocument.source_select(MdDocument d, int anchor, int cursor) {
  anchor = MdDocument.source_boundary(d, anchor);
  cursor = MdDocument.source_boundary(d, cursor);
  d.select(d.visible_offset(anchor), d.visible_offset(cursor));
  d.source.anchor = anchor;
  d.source.cursor = cursor;
}

bool MdDocument.source_replace(MdDocument d, int start, int end,
                               const char *text, int length, bool typing) {
  return MdDocument.source_replace_with_caret(d, start, end, text, length,
                                             length, typing);
}

module bool MdDocument.source_replace_with_caret(MdDocument d, int start,
  int end, const char *text, int length, int caret_offset, bool typing) {
  d.limit = (MdLimit){0};
  if (start < 0 || end < start || end > d.source.length || length < 0 ||
      MdDocument.source_boundary(d, start) != start ||
      MdDocument.source_boundary(d, end) != end) {
    d.refused = true;
    return false;
  }
  size_t needed = d.source.length - (end - start) + (size_t)length;
  if (needed >= MD_SOURCE_CAP)
    return d.refuse_limit(<source>, needed, MD_SOURCE_CAP - 1);
  MdDocument next = auto MdDocument.new();
  stage_source(d, next, start, end, text, length);
  return MdDocument.apply_source_edit(d, next, start + caret_offset, typing);
}

static void stage_source(MdDocument d, MdDocument next, int start, int end,
                         const char *text, int length) {
  const char *previous = d.source.text ? d.source.text : "";
  int tail = d.source.length - end;
  char *source = next.source.text = xmalloc(start + length + tail + 1);
  memcpy(source, previous, start);
  if (length) memcpy(source + start, text, length);
  memcpy(source + start + length, previous + end, tail + 1);
  next.source.length = strlen(source);
}

void MdDocument.break_group(MdDocument d) { d.group.active = false; }

// Capture once: a formatted edit can invoke another mutator internally.
static void MdDocument.begin_edit(MdDocument d) {
  d.refused = false;
  d.limit = (MdLimit){0};
  if (!d.edit.data) d.edit = MdDocument.capture(d);
}

static bool MdDocument.continues_typing(MdDocument d, bool source, double now) {
  if (!d.group.active || d.group.source != source || now - d.group.time >= 1.0 ||
      !d.history.current || d.history.current != d.history.last) return false;
  MdUndoState before = d.edit.state;
  int cursor = source ? before.source_cursor : before.cursor;
  int anchor = source ? before.source_anchor : before.anchor;
  return cursor == anchor && cursor == d.group.cursor;
}

static double edit_time(void) {
  struct timespec clock;
  timespec_get(&clock, TIME_UTC);
  return clock.tv_sec + clock.tv_nsec / 1000000000.0;
}

static void MdDocument.record_edit(MdDocument d, bool typing, bool source, double now) {
  bool group = typing && MdDocument.continues_typing(d, source, now);
  bool discarded = d.history.last != d.history.current;
  if (group) MdUndoImage.apply(d.edit, d.history.last, false, &d.storage);
  MdUndoEdit edit = MdDocument.delta(d, d.edit);
  MdUndoImage.clear(d.edit);
  while (d.history.last && d.history.last != d.history.current)
    MdHistory.remove(d.history, d.history.last);
  if (group) {
    d.history.current = d.history.last.previous;
    MdHistory.remove(d.history, d.history.last);
    d.history.at--;
  }
  while (d.history.bytes + edit.bytes > MD_HISTORY_BYTES && d.history.first) {
    discarded = true;
    if (d.history.current == d.history.first) d.history.current = NULL;
    MdHistory.remove(d.history, d.history.first);
    d.history.at--;
  }
  _append_undo_edit(d.history, edit);
  d.history.current = edit;
  d.history.at++;
  if (discarded) MdDocument.reclaim_links(d);
  d.revision++;
  d.group = (MdTypingGroup){typing, source,
    source ? d.source.cursor : d.cursor, now};
}

static bool MdDocument.finish_edit(MdDocument d, bool typing) {
  double now = edit_time();
  if (!MdDocument.refresh_source(d)) {
    MdDocument.restore(d, d.edit);
    MdUndoImage.clear(d.edit);
    return false;
  }
  MdDocument.record_edit(d, typing, false, now);
  return true;
}

static int MdDocument.visible_boundary(MdDocument d, int at) {
  at = at < 0 ? 0 : at > d.content.length ? d.content.length : at;
  while (at > 0 && at < d.content.length &&
         ((unsigned char) d.content.text[at] & 0xc0) == 0x80) at--;
  return at;
}

void MdDocument.select(MdDocument d, int anchor, int cursor) {
  d.break_group();
  d.anchor = MdDocument.visible_boundary(d, anchor);
  d.cursor = MdDocument.visible_boundary(d, cursor);
  d.typing = MdDocument.selection_style(d);
  d.source_from_selection();
}

static MdStyle MdDocument.selection_style(MdDocument d) {
  int at = MdDocument.selection_start(d);
  if (d.anchor == d.cursor && at > 0 && d.content.text[at - 1] != '\n')
    at = md_prev(d.content.text, at);
  return d.content.style[at];
}

static void MdStyle.adopt_block(MdStyle &style, MdStyle block) {
  style.kind = block.kind;
  style.depth = block.depth;
  style.info = block.info;
}

static void MdStyle.set_block(MdStyle &style, int kind) {
  // Only a list level carries over to the new kind.
  if (style.kind == MD_FENCE || style.kind == MD_RAW) style.depth = 0;
  style.kind = kind;
  style.info = 0;
  if (!style.is_list()) style.depth = 0;
}

static void MdDocument.repair_blocks(
  MdDocument d, int start, int inserted, MdStyle before) {
  int split = -1;
  for (int i = start; i < start + inserted; i++) {
    if (d.content.text[i] == '\n') { split = i; break; }
  }
  if (split >= 0 && MdStyle.is_heading(before)) {
    int end = md_end(d, start + inserted);
    for (int i = split + 1; i <= end; i++)
      MdStyle.set_block(d.content.style[i], MD_PARAGRAPH);
    MdStyle.set_block(d.typing, MD_PARAGRAPH);
  }
  if (split >= 0 && before.kind == MD_DONE) {
    int end = md_end(d, start + inserted);
    for (int i = split + 1; i <= end; i++) d.content.style[i].kind = MD_TASK;
    d.typing.kind = MD_TASK;
  }
  MdDocument.normalize_blocks(d);
  MdStyle.adopt_block(d.typing, d.content.style[d.cursor]);
}

static void MdDocument.normalize_blocks(MdDocument d) {
  // Each surviving paragraph owns the block attributes of all its bytes.
  for (int at = 0; at <= d.content.length;) {
    int end = md_end(d, at);
    MdStyle block = d.content.style[at];
    for (int i = at; i <= end; i++)
      MdStyle.adopt_block(d.content.style[i], block);
    if (end == d.content.length) break;
    at = end + 1;
  }
}

bool MdDocument.replace(MdDocument d, int start, int end,
                               const char *text, int length, bool typing) {
  return d.replace_input(start, end, text, length, typing, false);
}
bool MdDocument.replace_input(MdDocument d, int start, int end,
                              const char *text, int length, bool typing,
                              bool prefixes) {
  if (!MdDocument.can_replace(d, start, end, length)) return false;
  MdStyle before = d.typing;
  MdStyle style = start != end ? d.content.style[start] : d.typing;
  MdDocument.splice(d, start, end, text, length);
  for (int i = start; i < start + length; i++) d.content.style[i] = style;
  d.typing = style;
  MdDocument.repair_blocks(d, start, length, before);
  if (prefixes && d.prefix()) typing = false;
  return MdDocument.finish_edit(d, typing);
}

static bool MdDocument.can_replace(MdDocument d, int start, int end, int length) {
  d.limit = (MdLimit){0};
  if (start < 0 || end < start || end > d.content.length || length < 0 ||
      (start < d.content.length &&
       ((unsigned char) d.content.text[start] & 0xc0) == 0x80) ||
      (end < d.content.length && ((unsigned char) d.content.text[end] & 0xc0)
        == 0x80)) {
    d.refused = true;
    return false;
  }
  size_t needed = d.content.length - (end - start) + (size_t)length;
  if (needed >= MD_CAP)
    return d.refuse_limit(<visible>, needed, MD_CAP - 1);
  return true;
}

static void MdDocument.splice(MdDocument d, int start, int end,
                              const char *text, int length) {
  MdDocument.reserve_content(d, d.content.length - (end - start) + length + 1);
  MdDocument.begin_edit(d);
  memmove(d.content.text + start + length, d.content.text + end,
    d.content.length - end + 1);
  memmove(d.content.style + start + length, d.content.style + end,
          (d.content.length - end + 1) * sizeof(MdStyle));
  memcpy(d.content.text + start, text, length);
  d.content.length += length - (end - start);
  d.cursor = d.anchor = start + length;
}

// A source range can contain markers or represent fewer visible bytes (an
// escape or entity). A literal correction must identify the same run in both.
static bool review_run(MdDocument d, int start, int length, int at) {
  int end = at + length;
  if (end > d.source.mapped_length || end > d.content.length || d.visible_offset(start) != at ||
      d.source_offset(at, false) != start || d.source_offset(end, true) != start + length ||
      d.visible_offset(start + length) != end ||
      memcmp(d.source.text + start, d.content.text + at, length) ||
      memchr(d.source.syntax + start, 1, length)) return false;
  MdStyle style = d.content.style[at];
  if ((style.marks & MD_CODE) || style.kind == MD_FENCE ||
      style.kind == MD_RULE || style.kind == MD_RAW) return false;
  for (int i = at; i < end; i++)
    if (d.content.text[i] == '\n' || !same_style(style, d.content.style[i])) return false;
  return true;
}

// Parsing a local change can reinterpret text elsewhere. Compare the whole
// mapped result against a single visible splice, using the live reference IDs.
static bool review_matches(MdDocument d, MdDocument next, int at, int removed, int inserted) {
  int mapped = d.source.mapped_length, delta = inserted - removed;
  if (mapped > d.content.length || next.content.length != mapped + delta) return false;
  // Empty trailing paragraphs have no source. Leave them in the live model.
  for (int i = mapped; i < d.content.length; i++)
    if (d.content.text[i] != '\n') return false;
  if (memcmp(d.content.text, next.content.text, at) ||
      memcmp(d.content.text + at + removed, next.content.text + at + inserted,
             mapped - at - removed)) return false;
  int map[MD_LINKS] = {0};
  if (map_links(d, next, map)) return false;
  for (int i = 0; i < next.content.length; i++) {
    int old = i < at ? i : i < at + inserted ? at : i - delta;
    MdStyle style = next.content.style[i];
    style.link = map[style.link];
    style.info = map[style.info];
    if (!same_style(style, d.content.style[old])) return false;
  }
  return true;
}

// Return true if the correction consumed the selection or the caret.
static bool adjust_review_selection(int &anchor, int &cursor, int start, int end, int delta) {
  if (anchor >= end && cursor >= end) {
    anchor += delta;
    cursor += delta;
    return false;
  }
  if (anchor <= start && cursor <= start && (anchor != start || cursor != start))
    return false;
  anchor = cursor = end + delta;
  return true;
}

module Symbol MdDocument.apply_review(MdDocument d, const MdReviewEdit *edit, size_t capacity) {
  if (edit.revision != d.revision) return <stale>;
  int start = edit.start, removed = edit.removed, inserted = edit.inserted;
  if (!edit.id || !edit.expected || (inserted && !edit.replacement) ||
      start < 0 || removed <= 0 || inserted < 0 || start > d.source.length ||
      removed > d.source.length - start) return <invalid>;
  int end = start + removed;
  if (MdDocument.source_boundary(d, start) != start ||
      MdDocument.source_boundary(d, end) != end) return <invalid>;
  if (memcmp(d.source.text + start, edit.expected, removed)) return <stale>;
  d.limit = (MdLimit){0};
  size_t size = d.source.length - removed + (size_t)inserted;
  size_t bound = capacity < MD_SOURCE_CAP ? capacity : MD_SOURCE_CAP;
  if (size >= bound) {
    d.refuse_limit(<source>, size, bound ? bound - 1 : 0);
    return <limit>;
  }
  int at = d.visible_offset(start), delta = inserted - removed;
  if (!review_run(d, start, removed, at)) return <formatting>;
  if (!MdDocument.can_replace(d, at, at + removed, inserted)) return <limit>;
  // Each changed byte can retain its style, visible byte, and source byte.
  size_t bytes = sizeof *d.history.first + (removed + inserted) * (sizeof(MdStyle) + 2);
  if (bytes > MD_HISTORY_BYTES) {
    d.refuse_limit(<history>, bytes, MD_HISTORY_BYTES);
    return <limit>;
  }
  if (inserted == removed && !memcmp(edit.expected, edit.replacement, inserted)) return <invalid>;
  MdDocument next = auto MdDocument.new();
  stage_source(d, next, start, end, edit.replacement, inserted);
  if (next.source.length != size) return <invalid>;
  const unsigned char *bytes_in = (const unsigned char *)next.source.text;
  for (int i = start; i < start + inserted;) {
    int length = scan_utf8_length(bytes_in + i);
    if (length < 0 || length > start + inserted - i) return <invalid>;
    i += length;
  }
  if (!parse_markdown(next)) {
    d.limit = next.limit;
    d.refused = true;
    return <limit>;
  }
  if ((inserted && !review_run(next, start, inserted, at)) ||
      !review_matches(d, next, at, removed, inserted)) return <formatting>;

  // No more refusals. Use the selections captured by splice and keep
  // independent visible state that reparsing alone would discard.
  MdStyle style = d.content.style[at];
  MdDocument.splice(d, at, at + removed, next.source.text + start, inserted);
  for (int i = at; i < at + inserted; i++) d.content.style[i] = style;
  MdDocument.take_source(d, next);
  d.anchor = d.edit.state.anchor;
  d.cursor = d.edit.state.cursor;
  d.source.anchor = d.edit.state.source_anchor;
  d.source.cursor = d.edit.state.source_cursor;
  if (adjust_review_selection(d.anchor, d.cursor, at, at + removed, delta))
    d.typing = MdDocument.selection_style(d);
  adjust_review_selection(d.source.anchor, d.source.cursor, start, end, delta);
  MdDocument.record_edit(d, false, true, edit_time());
  return <applied>;
}

static int copy_reference(MdDocument to, MdDocument from, int link, int *map) {
  if (link && !map[link]) {
    const char *value = from.content.links[link];
    map[link] = to.link(value, strlen(value));
  }
  return map[link];
}

static void copy_styles(MdDocument to, int target, MdDocument from,
                        int start, int length, int *map) {
  for (int i = 0; i < length; i++) {
    MdStyle style = from.content.style[start + i];
    style.link = copy_reference(to, from, style.link, map);
    style.info = copy_reference(to, from, style.info, map);
    to.content.style[target + i] = style;
  }
}

// Retain just the selected bytes and the references those styles use.
module MdDocument MdDocument.copy_fragment(MdDocument d, int start, int end) {
  MdDocument part = MdDocument.new();
  if (part.storage != d.storage) {
    Scope.move(part, &d.storage);
    Scope.move(part.content.text, &d.storage);
    Scope.move(part.content.style, &d.storage);
    part.storage = d.storage;
  }
  int length = part.content.length = end - start;
  MdDocument.reserve_content(part, length + 1);
  memcpy(part.content.text, d.content.text + start, length);
  part.content.text[length] = 0;
  int map[MD_LINKS] = {0};
  copy_styles(part, 0, d, start, length + (end == d.content.length), map);
  if (end < d.content.length)
    part.content.style[length] =
      !length || part.content.text[length - 1] == '\n'
      ? (MdStyle){0} : part.content.style[length - 1];
  return part;
}

module bool MdDocument.paste_fragment(MdDocument d, MdDocument part, bool blocks) {
  int start = MdDocument.selection_start(d), end = MdDocument.selection_end(d);
  int length = part.content.length;
  bool left_break = blocks && start > 0 && d.content.text[start - 1] != '\n';
  bool right_break = blocks && end < d.content.length && d.content.text[end] != '\n';
  int inserted = length + left_break + right_break;
  int map[MD_LINKS] = {0};
  if (!MdDocument.can_replace(d, start, end, inserted) ||
      !MdDocument.can_merge_links(d, part, map)) {
    d.refused = true;
    return false;
  }
  // Inline paste at the start of a nonempty block keeps that block's style.
  bool shares_suffix = !blocks && end < d.content.length &&
    d.content.text[end] != '\n' && !memchr(part.content.text, '\n', length);
  MdStyle suffix = d.content.style[end];
  bool copy_end_style = end == d.content.length ||
    (blocks && (right_break || d.content.text[end] == '\n'));
  const char *text = part.content.text;
  Buffer separated = auto (Buffer)NULL;
  if (left_break || right_break) {
    separated = Buffer.new();
    if (left_break) separated.newline();
    separated.write_len(text, length);
    if (right_break) separated.newline();
    text = separated.content.bytes;
  }
  MdDocument.splice(d, start, end, text, inserted);
  if (left_break) d.content.style[start] = (MdStyle){0};
  copy_styles(d, start + left_break, part, 0, length + copy_end_style, map);
  if (shares_suffix) MdStyle.adopt_block(d.content.style[start], suffix);
  MdDocument.normalize_blocks(d);
  d.anchor = d.cursor = start + left_break + length;
  d.typing = MdDocument.selection_style(d);
  return MdDocument.finish_edit(d, false);
}

module bool MdDocument.paste_markdown(MdDocument d, const char *text, int length,
                                      bool blocks) {
  d.limit = (MdLimit){0};
  if (length < 0) { d.refused = true; return false; }
  if (length >= MD_SOURCE_CAP)
    return d.refuse_limit(<source>, length, MD_SOURCE_CAP - 1);
  if (!MdDocument.selection_start(d) && MdDocument.selection_end(d) == d.content.length)
    return d.source_replace(0, d.source.length, text, length, false);

  MdDocument part = auto MdDocument.new();
  MdSource.copy(part.source, text, length);
  if (!parse_markdown(part)) {
    d.limit = part.limit;
    d.refused = true;
    return false;
  }
  bool paragraph = part.content.style[0].kind == MD_PARAGRAPH;
  if (!blocks && paragraph && length &&
      (text[0] == ' ' || text[0] == '\t' || text[length - 1] == ' ' || text[length - 1] == '\t')) {
    MdDocument inline_part = auto MdDocument.new();
    if (parse_inline_markdown(inline_part, text, length))
      return MdDocument.paste_fragment(d, inline_part, false);
    d.refused = true;
    return false;
  }
  return MdDocument.paste_fragment(d, part, blocks || !paragraph);
}

// Count newlines on either edge of a source span, including CRLF endings.
static int edge_newlines(const char *text, int length, bool trailing) {
  int count = 0;
  for (int i = 0; i < length && count < 2; i++) {
    char byte = text[trailing ? length - 1 - i : i];
    if (byte == '\n') count++;
    else if (byte != '\r') break;
  }
  return count;
}

module bool MdDocument.paste_source(MdDocument d, const char *text, int length,
                                    bool blocks) {
  int start = d.source.anchor < d.source.cursor ? d.source.anchor : d.source.cursor;
  int end = d.source.anchor > d.source.cursor ? d.source.anchor : d.source.cursor;
  if (!blocks || (!start && end == d.source.length))
    return d.source_replace(start, end, text, length, false);

  // A pasted document needs blank lines between it and the surrounding text.
  int before = start ? 2 - edge_newlines(d.source.text, start, true) -
    edge_newlines(text, length, false) : 0;
  int after = end < d.source.length ? 2 - edge_newlines(text, length, true) -
    edge_newlines(d.source.text + end, d.source.length - end, false) : 0;
  if (before <= 0 && after <= 0)
    return d.source_replace(start, end, text, length, false);
  Buffer separated = auto Buffer.new();
  if (before > 0) separated.write_repeat('\n', before);
  separated.write_len(text, length);
  int caret = separated.len();
  if (after > 0) separated.write_repeat('\n', after);
  return MdDocument.source_replace_with_caret(d, start, end,
    separated.content.bytes, separated.len(), caret, false);
}

bool MdDocument.newline(MdDocument d) {
  int start = MdDocument.selection_start(d), end = MdDocument.selection_end(d);
  int block_start = md_start(d, start), block_end = md_end(d, start);
  MdStyle style = d.content.style[block_start];
  if (start == end && block_start == block_end &&
      (style.is_list() || style.kind == MD_QUOTE)) {
    MdDocument.begin_edit(d);
    MdStyle.set_block(d.content.style[block_start], MD_PARAGRAPH);
    d.typing = d.content.style[block_start];
    MdDocument.finish_edit(d, false);
    return true;
  }
  return d.replace(start, end, "\n", 1, false);
}

void MdDocument.format(MdDocument d, int mark) {
  MdDocument.format_range(d, MdDocument.selection_start(d),
                          MdDocument.selection_end(d), mark);
}

module void MdDocument.format_range(MdDocument d, int start, int end, int mark) {
  MdDocument.begin_edit(d);
  if (start == end) {
    d.typing.marks ^= mark;
    MdDocument.finish_edit(d, false);
    return;
  }
  bool all = true;
  for (int i = start; i < end; i++) {
    if (d.content.text[i] == '\n' || (d.content.style[i].marks & mark))
      continue;
    all = false;
    break;
  }
  for (int i = start; i < end; i++) {
    if (d.content.text[i] == '\n') continue;
    if (all) d.content.style[i].marks &= ~mark;
    else d.content.style[i].marks |= mark;
  }
  if (d.anchor == d.cursor) d.select(d.cursor, d.cursor);
  else d.typing = d.content.style[start];
  MdDocument.finish_edit(d, false);
}

void MdDocument.block(MdDocument d, int kind) {
  int start = MdDocument.selection_start(d), end = MdDocument.selection_end(d);
  MdDocument.begin_edit(d);
  start = md_start(d, start);
  if (end > start && d.content.text[end - 1] == '\n') end--;
  end = md_end(d, end);
  for (int i = start; i <= end; i++)
    MdStyle.set_block(d.content.style[i], kind);
  d.typing = d.content.style[d.cursor];
  MdDocument.finish_edit(d, false);
}

module void MdDocument.toggle_task(MdDocument d, int start) {
  int kind = d.content.style[start].kind == MD_DONE ? MD_TASK : MD_DONE;
  int end = md_end(d, start);
  MdDocument.begin_edit(d);
  for (int at = start; at <= end; at++) d.content.style[at].kind = kind;
  int selection = MdDocument.selection_start(d);
  if (selection >= start && selection <= end) d.typing.kind = kind;
  MdDocument.finish_edit(d, false);
}

void MdDocument.set_link(MdDocument d, String url) {
  int start = MdDocument.selection_start(d), end = MdDocument.selection_end(d);
  d.refused = false;
  int link = url ? d.link(url, url.len()) : 0;
  if (d.refused) {
    MdDocument.reclaim_links(d);
    d.refused = false;
    link = d.link(url, url.len());
  }
  if (d.refused) return;
  MdDocument.begin_edit(d);
  if (start == end) d.typing.link = link;
  else {
    for (int i = start; i < end; i++)
      if (d.content.text[i] != '\n') d.content.style[i].link = link;
  }
  MdDocument.finish_edit(d, false);
}

// Markdown block shortcuts apply only when a prefix has just been typed.
bool MdDocument.prefix(MdDocument d) {
  if (d.cursor != d.anchor || d.cursor == 0 ||
    d.content.text[d.cursor - 1] != ' ')
    return false;
  int start = md_start(d, d.cursor), length = d.cursor - start;
  if (d.content.style[start].kind != MD_PARAGRAPH || length > 8) return false;
  int kind = MD_PARAGRAPH;
  if (length == 2 && strchr("-*+", d.content.text[start])) kind = MD_BULLET;
  else if (length == 2 && d.content.text[start] == '>') kind = MD_QUOTE;
  else if (length == 3 && d.content.text[start] == '1' &&
    d.content.text[start + 1] == '.')
    kind = MD_ORDERED;
  else {
    int count = 0;
    while (count < length && d.content.text[start + count] == '#') count++;
    if (count >= 1 && count <= 6 && count == length - 1) kind = count;
  }
  if (!kind) return false;
  memmove(d.content.text + start, d.content.text + d.cursor,
    d.content.length - d.cursor + 1);
  memmove(d.content.style + start, d.content.style + d.cursor,
          (d.content.length - d.cursor + 1) * sizeof(MdStyle));
  d.content.length -= length;
  d.cursor = d.anchor = start;
  int end = md_end(d, start);
  for (int i = start; i <= end; i++) d.content.style[i].kind = kind;
  d.typing.kind = kind;
  return true;
}

void MdDocument.indent(MdDocument d, int delta) {
  int start = MdDocument.selection_start(d), end = MdDocument.selection_end(d);
  start = md_start(d, start);
  if (end > start && d.content.text[end - 1] == '\n') end--;
  end = md_end(d, end);
  bool changed = false;
  for (int at = start; at <= end; at = md_end(d, at) + 1) {
    MdStyle style = d.content.style[at];
    if (!style.is_list()) continue;
    // Markdown nests an item at most one level below the item above it.
    MdStyle above = d.content.style[at ? at - 1 : 0];
    int limit = at && above.is_list() ? above.depth + 1 : 1;
    if (limit > 8) limit = 8;
    if (limit < style.depth) limit = style.depth;
    int depth = style.depth + delta;
    depth = depth < 0 ? 0 : depth > limit ? limit : depth;
    if (depth == style.depth) continue;
    if (!changed) MdDocument.begin_edit(d);
    changed = true;
    for (int i = at; i <= md_end(d, at); i++) d.content.style[i].depth = depth;
  }
  if (!changed) return;
  d.typing.depth = d.content.style[d.cursor].depth;
  MdDocument.finish_edit(d, false);
}
