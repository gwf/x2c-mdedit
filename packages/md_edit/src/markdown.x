// Decode Markdown into the editable document and serialize its visible blocks.

static void append_visible(MdDocument d, const char *text,
                              int length, MdStyle style) {
  if (length < 0) { d.refused = true; return; }
  if (d.content.length + length >= MD_CAP) {
    d.refuse_limit(<visible>, (size_t)d.content.length + length, MD_CAP - 1);
    return;
  }
  MdDocument.reserve_content(d, d.content.length + length + 1);
  memcpy(d.content.text + d.content.length, text, length);
  for (int i = 0; i < length; i++)
    d.content.style[d.content.length + i] = style;
  d.content.length += length;
  d.content.text[d.content.length] = 0;
  d.content.style[d.content.length] = style;
}

// Parser spans retain exact source positions for the two editable views.
static void append_source_span(
  MdDocument d, const char *text, int length, MdStyle style,
  const char *origin, int source_length
) {
  int at = d.content.length;
  append_visible(d, text, length, style);
  if (!d.source.text || d.refused) return;
  int start = origin - d.source.text;
  for (int i = 0; i <= length; i++) {
    int origin_offset = length == source_length ? i :
      i == length ? source_length : 0;
    int source = start + origin_offset;
    d.source.boundaries[at + i].start = source;
    if (i || !at || !length) d.source.boundaries[at + i].end = source;
  }
  memset(d.source.syntax + start, 0, source_length);
}

static bool is_blank(char ch) => ch == ' ' || ch == '\t';

// Columns of leading whitespace. A tab advances to a multiple of four.
static int indent_columns(const char *text, int length, int &bytes) {
  int column = 0;
  for (bytes = 0; bytes < length && is_blank(text[bytes]); bytes++)
    column = text[bytes] == ' ' ? column + 1 : column + 4 - column % 4;
  return column;
}

// Open list items by level: where each one's content starts, and the number
// of an ordered item (zero for the other kinds).
enum { MD_NEST = 9 };

typedef struct MdNestLevel {
  int column, ordinal;
} MdNestLevel;

typedef struct MdNesting {
  MdNestLevel levels[MD_NEST];
  int count;
} MdNesting;

static int nest_column(MdNesting &nest, int depth) =>
  depth ? nest.levels[depth - 1].column : 0;

// The level of a line that starts at this column.
static int nest_depth(MdNesting &nest, int indent) {
  int depth = nest.count;
  while (depth && indent < nest.levels[depth - 1].column) depth--;
  return depth < MD_NEST ? depth : MD_NEST - 1;
}

// Opens an item and returns the number that an ordered predecessor implies.
static int nest_enter(MdNesting &nest, int depth, int column) {
  MdNestLevel *level = &nest.levels[depth];
  int number = nest.count > depth && level.ordinal ? level.ordinal + 1 : 1;
  *level = (MdNestLevel){column, 0};
  nest.count = depth + 1;
  return number;
}

// Width of a list marker and the blank after it, or zero.
static int marker_width(const char *text, int length) {
  int at = 0;
  if (length && strchr("-+*", text[0])) at = 1;
  else {
    while (at < length && at < 9 && isdigit((unsigned char)text[at])) at++;
    if (!at || at == length || (text[at] != '.' && text[at] != ')')) return 0;
    at++;
  }
  return at < length && is_blank(text[at]) ? at + 1 : 0;
}

// A raw line keeps the level it sits at in the low bits of its depth.
enum { MD_RAW_TIGHT = 0x80 };

// A raw line can still be the list item that later lines nest under.
static void nest_raw_item(MdNesting &nest, const char *text, int length) {
  int bytes = 0, indent = indent_columns(text, length, bytes);
  int width = marker_width(text + bytes, length - bytes);
  int depth = nest_depth(nest, indent);
  if (!width || indent - nest_column(nest, depth) >= 4) return;
  nest_enter(nest, depth, indent + width);
  if (isdigit((unsigned char)text[bytes]))
    nest.levels[depth].ordinal = atoi(text + bytes);
}

// Returns zero for an unsupported or malformed entity, leaving it literal.
static int entity_point(const char *source, int length) {
  // Entity candidates are parser spans. Compare the six accepted names
  // without interning arbitrary input that happens to start with '&'.
  static const struct { String name; int point; } named[] = {
    {"&amp;", '&'}, {"&lt;", '<'}, {"&gt;", '>'}, {"&quot;", '"'},
    {"&apos;", '\''}, {"&nbsp;", 160}
  };
  for (size_t i = 0; i < sizeof named / sizeof *named; i++) {
    String name = named[i].name;
    if (name.len() == length && !memcmp(name, source, length))
      return named[i].point;
  }
  if (length < 4 || source[0] != '&' || source[1] != '#' ||
      source[length - 1] != ';')
    return 0;
  int at = 2, base = 10, digits = 0;
  unsigned point = 0;
  if (source[at] == 'x' || source[at] == 'X') {
    base = 16;
    at++;
  }
  while (at < length - 1 && digits < 8) {
    char ch = source[at++];
    int digit = ch >= '0' && ch <= '9' ? ch - '0' :
      base == 16 && ch >= 'a' && ch <= 'f' ? ch - 'a' + 10 :
      base == 16 && ch >= 'A' && ch <= 'F' ? ch - 'A' + 10 : -1;
    if (digit < 0 || digit >= base) return 0;
    point = point * base + digit;
    digits++;
  }
  if (!digits || at != length - 1 || point == 0 || point > 0x10ffff ||
      (point >= 0xd800 && point <= 0xdfff)) return 0;
  return point;
}

// Exact delimiter lengths keep adjacent strong/emphasis runs distinct.
static int inline_close(const char *source, int length, int at,
                        char delimiter, int count) {
  while (at < length) {
    if (delimiter != '`' && source[at] == '\\') {
      at += 2;
      continue;
    }
    if (delimiter != '`' && source[at] == '`') {
      int ticks = delimiter_count(source, length, at);
      int close = inline_close(source, length, at + ticks, '`', ticks);
      if (close >= 0) {
        at = close + ticks;
        continue;
      }
    }
    if (source[at] == delimiter) {
      int end = at;
      while (end < length && source[end] == delimiter) end++;
      if (end - at == count) return at;
      at = end;
    }
    else at++;
  }
  return -1;
}

// Inline readers borrow byte spans so recursive decoding preserves offsets.
// The bytes outside a span decide whether its first and last delimiters
// can open or close; zero stands for the edge of the block.
typedef struct MdInline {
  const char *text;
  int length, nesting;
  MdStyle style;
  char before, after;
} MdInline;

module bool parse_inline_markdown(MdDocument d, const char *text, int length) {
  read_inline(d, (MdInline){.text = text, .length = length});
  d.typing = d.content.style[0];
  return !d.refused;
}

static void read_inline(MdDocument d, MdInline span) {
  const char *text = span.text;
  if (span.nesting > 32) {
    append_source_span(d, text, span.length, span.style, text, span.length);
    return;
  }
  for (int at = 0; at < span.length;) {
    int end = 0;
    switch (text[at]) {
      case '\\': end = read_escape(d, span, at); break;
      case '`': end = read_code(d, span, at); break;
      case '[': end = read_link(d, span, at); break;
      case '*': case '_': case '~': end = read_marks(d, span, at); break;
      case '&': end = read_entity(d, span, at); break;
    }
    at = end ? end : read_literal(d, span, at);
  }
}

static int read_escape(MdDocument d, MdInline span, int at) {
  const char *next = span.text + at + 1;
  if (at + 1 == span.length || !ispunct((unsigned char)*next)) return 0;
  append_source_span(d, next, 1, span.style, next, 1);
  return at + 2;
}

static int delimiter_count(const char *text, int length, int at) {
  int end = at + 1;
  while (end < length && text[end] == text[at]) end++;
  return end - at;
}

static int read_code(MdDocument d, MdInline span, int at) {
  const char *text = span.text;
  int ticks = delimiter_count(text, span.length, at);
  int start = at + ticks;
  int close = inline_close(text, span.length, start, '`', ticks);
  if (close < 0) return 0;
  int end = close;
  if (end - start >= 2 && text[start] == ' ' && text[end - 1] == ' ') {
    for (int i = start + 1; i < end - 1; i++) {
      if (text[i] == ' ') continue;
      start++;
      end--;
      break;
    }
  }
  span.style.marks |= MD_CODE;
  append_source_span(d, text + start, end - start, span.style,
    text + start, end - start);
  return close + ticks;
}

static int link_end(MdInline span, int at) {
  int depth = 1;
  for (int i = at; i < span.length; i++) {
    char ch = span.text[i];
    if (ch == '\\') i++;
    else if (ch == '(') depth++;
    else if (ch == ')' && !--depth) return i;
  }
  return 0;
}

static int read_link(MdDocument d, MdInline span, int at) {
  const char *text = span.text;
  int close = at + 1;
  for (; close < span.length; close++) {
    if (text[close] == '\\') close++;
    else if (text[close] == ']') break;
  }
  if (close + 1 >= span.length || text[close + 1] != '(') return 0;
  int first = close + 2, end = link_end(span, first);
  if (!end) return 0;

  // URL entries own bytes because undo snapshots retain their IDs.
  int link = 0;
  if (memchr(text + first, '\\', end - first)) {
    Buffer url = auto Buffer.new();
    for (int i = first; i < end; i++) {
      if (text[i] == '\\' && i + 1 < end) i++;
      url.write_char(text[i]);
    }
    link = d.link(url.content.bytes, url.len());
  }
  else link = d.link(text + first, end - first);
  span.style.link = link;
  read_inline(d, (MdInline){text + at + 1, close - at - 1,
    span.nesting + 1, span.style, '[', ']'});
  return end + 1;
}

static bool is_space(char ch) => !ch || isspace((unsigned char)ch);
static bool is_punct(char ch) => ch && ispunct((unsigned char)ch);

// CommonMark flanking. A run delimits the text on its inside when that text
// is not space, and punctuation there has space or punctuation outside. An
// underscore also may not sit inside a word.
static bool flanks(char inside, char outside) =>
  !is_space(inside) &&
  (!is_punct(inside) || is_space(outside) || is_punct(outside));

static bool delimits(char marker, char inside, char outside) =>
  flanks(inside, outside) &&
  (marker != '_' || !flanks(outside, inside) || is_punct(outside));

static int read_marks(MdDocument d, MdInline span, int at) {
  const char *text = span.text;
  char marker = text[at];
  int count = delimiter_count(text, span.length, at);
  if (count > 3 || (marker == '~' && count != 2)) return 0;
  int start = at + count;
  if (start == span.length ||
      !delimits(marker, text[start], at ? text[at - 1] : span.before))
    return 0;
  int close = start;
  for (;;) {
    close = inline_close(text, span.length, close, marker, count);
    if (close < 0) return 0;
    int end = close + count;
    if (delimits(marker, text[close - 1],
        end < span.length ? text[end] : span.after)) break;
    close = end;
  }
  span.style.marks |= marker == '~' ? MD_STRIKE :
    count == 1 ? MD_ITALIC : count == 2 ? MD_BOLD : MD_BOLD | MD_ITALIC;
  read_inline(d, (MdInline){text + start, close - start,
    span.nesting + 1, span.style, marker, marker});
  return close + count;
}

static int read_entity(MdDocument d, MdInline span, int at) {
  const char *text = span.text;
  int end = at + 1;
  while (end < span.length && end - at < 16 && text[end] != ';') end++;
  if (end == span.length || text[end] != ';') return 0;
  int point = entity_point(text + at, end - at + 1);
  if (!point) return 0;
  String decoded = String.from_code_point(point);
  append_source_span(d, decoded, decoded.len(), span.style,
    text + at, end - at + 1);
  return end + 1;
}

static int read_literal(MdDocument d, MdInline span, int at) {
  int end = at + 1;
  // Keep the original capacity boundary even for a literal run.
  int limit = at + MD_CAP - 1 - d.content.length;
  while (end < span.length && end < limit &&
      !strchr("\\`[*_~&", span.text[end])) end++;
  const char *bytes = span.text + at;
  append_source_span(d, bytes, end - at, span.style, bytes, end - at);
  return end;
}

static int block_parse(const char *source, int length, int &offset,
                       int &content) {
  int start = 0;
  while (start < length && is_blank(source[start])) start++;
  int kind = MD_PARAGRAPH, at = start, hashes = 0;
  while (at < length && source[at] == '#') { hashes++; at++; }
  if (hashes >= 1 && hashes <= 6 && (at == length || source[at] == ' ')) {
    while (at < length && source[at] == ' ') at++;
    int end = length;
    while (end > at && source[end - 1] == ' ') end--;
    int tail = end;
    while (tail > at && source[tail - 1] == '#') tail--;
    if (tail < end && tail > at && source[tail - 1] == ' ') {
      end = tail;
      while (end > at && source[end - 1] == ' ') end--;
    }
    offset = at;
    content = end - at;
    return hashes;
  }
  at = start;
  int marks = 0;
  char rule = start < length ? source[start] : 0;
  if (rule == '*' || rule == '-' || rule == '_') {
    while (at < length && (source[at] == rule || source[at] == ' ')) {
      if (source[at] == rule) marks++;
      at++;
    }
    if (at == length && marks >= 3) {
      offset = length;
      content = 0;
      return MD_RULE;
    }
  }
  at = start;
  int marker = marker_width(source + start, length - start);
  if (at < length && source[at] == '>') {
    kind = MD_QUOTE;
    at++;
    if (at < length && source[at] == ' ') at++;
  }
  else if (marker) {
    kind = isdigit((unsigned char)source[at]) ? MD_ORDERED : MD_BULLET;
    at += marker;
  }
  if (kind != MD_PARAGRAPH) {
    // Up to three more spaces are padding; four start indented code.
    int text = at;
    while (text < length && text - at < 4 && source[text] == ' ') text++;
    if (text - at < 4) at = text;
  }
  if (kind == MD_BULLET && at + 2 < length &&
      source[at] == '[' && source[at + 2] == ']' &&
      (source[at + 1] == ' ' || source[at + 1] == 'x' ||
       source[at + 1] == 'X') &&
      (at + 3 == length || source[at + 3] == ' ')) {
    kind = source[at + 1] == ' ' ? MD_TASK : MD_DONE;
    at += 3;
    if (at < length) at++;
  }
  offset = at;
  content = length - at;
  return kind;
}

// Structures outside the editable subset stay visible as exact literal source.
static bool raw_line(const char *source, int length) {
  if (length >= 2 && source[length - 1] == ' ' && source[length - 2] == ' ')
    return true;
  int slashes = 0;
  for (int i = length - 1; i >= 0 && source[i] == '\\'; i--) slashes++;
  if (slashes % 2) return true;
  if (length && (source[0] == '=' || source[0] == '-')) {
    int at = 0;
    while (at < length && source[at] == source[0]) at++;
    if (at == length) return true;
  }
  for (int at = 0; at < length; at++) {
    if (source[at] == '\\') { at++; continue; }
    if (source[at] == '`') {
      int ticks = delimiter_count(source, length, at);
      int close = inline_close(source, length, at + ticks, '`', ticks);
      if (close >= 0) { at = close + ticks - 1; continue; }
    }
    if (source[at] == '|' || source[at] == '<' ||
        (source[at] == '!' && at + 1 < length && source[at + 1] == '['))
      return true;
    if (source[at] == ']' && at + 1 < length &&
        (source[at + 1] == ':' || source[at + 1] == '['))
      return true;
    if (source[at] == '&' && unknown_entity(source + at, length - at))
      return true;
    // The style record has no place to retain a link title.
    if (source[at] == ']' && at + 1 < length && source[at + 1] == '(')
      for (int i = at + 2; i < length && source[i] != ')'; i++)
        if (source[i] == '"' || source[i] == '\'') return true;
  }
  return false;
}

// An entity that would decode elsewhere has no literal spelling here.
static bool unknown_entity(const char *source, int length) {
  int end = 1;
  if (end < length && source[end] == '#') end++;
  int name = end;
  while (end < length && end < 34 && isalnum((unsigned char)source[end])) end++;
  return end > name && end < length && source[end] == ';' &&
    !entity_point(source, end + 1);
}

// A quoted line that starts another block cannot be one editable paragraph.
static bool quote_holds_block(const char *text, int length) {
  int bytes = 0, offset = 0, content = 0;
  if (indent_columns(text, length, bytes) >= 4) return true;
  return block_parse(text, length, offset, content) != MD_PARAGRAPH ||
    fence_markers(text + bytes, length - bytes) >= 3;
}

static const char *line_end(const char *line) {
  const char *end = strchr(line, '\n');
  return end ? end : line + strlen(line);
}

static bool setext_underline(const char *line) {
  int length = line_end(line) - line;
  if (length && line[length - 1] == '\r') length--;
  if (!length || (line[0] != '=' && line[0] != '-')) return false;
  int at = 0;
  while (at < length && line[at] == line[0]) at++;
  return at == length;
}

typedef struct MdSourceLine {
  const char *text, *end, *following;
} MdSourceLine;

static MdStyle classify_block(MdReader &reader, MdSourceLine line,
                              int &length, int &offset, bool lazy) {
  MdDocument d = reader.document;
  MdStyle style = {0};
  int bytes = 0, indent = indent_columns(line.text, length, bytes);
  int depth = nest_depth(reader.nest, indent), full = length;
  int base = nest_column(reader.nest, depth);
  // Four columns past the enclosing item is code whatever the text says.
  bool raw = indent - base >= 4;
  if (!raw) {
    int content = 0;
    style.kind = block_parse(line.text, length, offset, content);
    length = offset + content;
    raw = (raw_line(line.text, length) && style.kind != MD_RULE) ||
      setext_underline(line.following) ||
      (style.kind == MD_QUOTE && quote_holds_block(line.text + offset, content));
  }
  if (raw) {
    nest_raw_item(reader.nest, line.text, full);
    // The text keeps only the indent past its level, which the writer
    // restores for wherever that level then starts.
    for (offset = 0; offset < base && line.text[offset] == ' ';) offset++;
    if (offset < base) offset = depth = 0;
    length = full;
    const char *raw_end = line.following;
    while (*raw_end == '\n' || (*raw_end == '\r' && raw_end[1] == '\n'))
      raw_end += *raw_end == '\r' ? 2 : 1;
    return (MdStyle){.kind = MD_RAW,
      .depth = depth | (reader.blank ? 0 : MD_RAW_TIGHT),
      .info = d.link(line.text + full, raw_end - line.text - full)};
  }
  // CommonMark drops the blanks that end a line.
  while (length > offset && is_blank(line.text[length - 1])) length--;
  if (style.is_list()) {
    int width = marker_width(line.text + bytes, full - bytes);
    int number = nest_enter(reader.nest, depth, indent + width);
    style.depth = depth;
    if (style.kind == MD_ORDERED) {
      int ordinal = atoi(line.text + bytes);
      reader.nest.levels[depth].ordinal = ordinal;
      if (ordinal != number) style.info = d.link(line.text + bytes, width - 2);
    }
  }
  else if (style.kind != MD_PARAGRAPH) reader.nest.count = 0;
  else if (!lazy) reader.nest.count = style.depth = depth;
  return style;
}

static void append_block(MdDocument d, const char *line, int length,
                         int offset, MdStyle style) {
  if (style.kind == MD_RULE) {
    append_source_span(d, " ", 1, style, line, length);
    return;
  }
  const char *content = line + offset;
  int count = length - offset;
  if (style.kind == MD_FENCE || style.kind == MD_RAW || !count) {
    append_source_span(d, content, count, style, content, count);
    return;
  }
  read_inline(d, (MdInline){content, count, 0, style});
}

typedef struct MdFence {
  const char *opening, *body;
  int count, info;
  char marker;
  bool has_lines, alternate;
} MdFence;

static int fence_markers(const char *text, int length) {
  if (!length || (text[0] != '`' && text[0] != '~')) return 0;
  int count = 1;
  while (count < length && text[count] == text[0]) count++;
  return count;
}

static bool closes_fence(MdFence fence, const char *text, int length,
                         int count) {
  if (!fence.count || count < fence.count || text[0] != fence.marker)
    return false;
  while (count < length && text[count] == ' ') count++;
  return count == length;
}

// The info string of a backtick fence cannot contain a backtick.
static bool opens_fence(const char *text, int length, int count) =>
  count >= 3 && (text[0] != '`' || !memchr(text + count, '`', length - count));

static MdStyle fence_style(MdFence fence) =>
  (MdStyle){.kind = MD_FENCE, .depth = fence.alternate, .info = fence.info};

typedef struct MdReader {
  MdDocument document;
  MdFence fence;
  MdNesting nest;
  MdStyle previous;
  bool blank, have_block;
} MdReader;

// Source bytes are already owned by the staging document. Its visible
// buffers and link table may have been used to check serialized inline text.
module bool parse_markdown(MdDocument d) {
  MdContent.clear_links(d.content);
  d.content.length = 0;
  d.content.text[0] = 0;
  d.refused = false;
  d.limit = (MdLimit){0};
  d.source.boundaries = xcalloc(d.source.length + 2, sizeof(MdSourceBoundary));
  d.source.syntax = xmalloc(d.source.length + 1);
  memset(d.source.syntax, 1, d.source.length + 1);

  MdReader reader = {.document = d, .blank = true};
  for (const char *line = d.source.text; *line;) {
    const char *end = line_end(line);
    const char *following = *end ? end + 1 : end;
    read_line(reader, (MdSourceLine){line, end, following});
    line = following;
  }
  if (reader.fence.count) finish_fence(reader);
  d.source.mapped_length = d.content.length;
  d.content.style[d.content.length] = reader.previous;
  d.typing = d.content.style[0];
  return !d.refused;
}

static void read_line(MdReader &reader, MdSourceLine line) {
  MdDocument d = reader.document;
  int length = line.end - line.text;
  if (length && line.text[length - 1] == '\r') length--;
  int offset = 0, indent = indent_columns(line.text, length, offset);

  const char *marker = line.text + offset;
  int count = fence_markers(marker, length - offset);
  if (closes_fence(reader.fence, marker, length - offset, count)) {
    finish_fence(reader);
    return;
  }
  int depth = nest_depth(reader.nest, indent);
  if (!reader.fence.count && opens_fence(marker, length - offset, count) &&
      indent - nest_column(reader.nest, depth) < 4) {
    reader.fence = (MdFence){.opening = line.text, .body = line.following,
      .count = count, .marker = *marker,
      .info = d.link(marker + count, length - offset - count),
      .alternate = reader.previous.kind == MD_FENCE && !reader.previous.depth};
    reader.nest.count = 0;
    return;
  }
  if (!reader.fence.count && offset == length) {
    reader.blank = true;
    return;
  }

  MdStyle style = fence_style(reader.fence);
  bool join = false;
  if (reader.fence.count) {
    offset = 0;
    reader.fence.has_lines = true;
  }
  else {
    // A plain line directly below a paragraph or a list item continues it.
    bool lazy = !reader.blank && d.content.length &&
      d.content.text[d.content.length - 1] != '\n' &&
      (reader.previous.kind == MD_PARAGRAPH || reader.previous.is_list());
    style = classify_block(reader, line, length, offset, lazy);
    join = lazy && style.kind == MD_PARAGRAPH;
    if (join) style = reader.previous;
  }
  if (reader.have_block)
    append_source_span(d, join ? " " : "\n", 1, reader.previous,
      line.text - 1, 1);
  append_block(d, line.text, length, offset, style);
  reader.previous = style;
  reader.have_block = true;
  reader.blank = false;
}

static void finish_fence(MdReader &reader) {
  MdDocument d = reader.document;
  MdFence fence = reader.fence;
  if (!fence.has_lines) {
    if (reader.have_block)
      append_source_span(d, "\n", 1, reader.previous, fence.opening - 1, 1);
    reader.previous = fence_style(fence);
    append_source_span(d, "", 0, reader.previous, fence.body, 0);
    reader.have_block = true;
  }
  reader.fence.count = 0;
  reader.blank = false;
}

// Buffer owns construction storage; exported Markdown is a canonical String.
static void write_mark_transition(Buffer out, int old, int next, char italic) {
  static const int marks[] = {MD_BOLD, MD_ITALIC, MD_STRIKE};
  const char spellings[3][3] = {"**", {italic}, "~~"};
  int first = 0;
  while (first < 3 && !((old ^ next) & marks[first])) first++;
  for (int i = 2; i >= first; i--)
    if (old & marks[i]) out.write(spellings[i]);
  for (int i = first; i < 3; i++)
    if (next & marks[i]) out.write(spellings[i]);
}

module void write_link_destination(Buffer out, const char *url) {
  out.write("](");
  for (const char *at = url; *at; at++) {
    if (strchr("()\\", *at)) out.write_char('\\');
    out.write_char(*at);
  }
  out.write_char(')');
}

static void write_inline_code(MdDocument d, Buffer out,
                                  int start, int end) {
  int ticks = 1, run = 0;
  bool nonspace = false;
  for (int i = start; i < end; i++) {
    run = d.content.text[i] == '`' ? run + 1 : 0;
    if (run >= ticks) ticks = run + 1;
    if (d.content.text[i] != ' ') nonspace = true;
  }
  bool pad = d.content.text[start] == '`' || d.content.text[end - 1] == '`' ||
    (nonspace && d.content.text[start] == ' ' &&
      d.content.text[end - 1] == ' ');
  out.write_repeat('`', ticks);
  if (pad) out.write_char(' ');
  out.write_len(d.content.text + start, end - start);
  if (pad) out.write_char(' ');
  out.write_repeat('`', ticks);
}

// A numeric entity is text that no Markdown rule reads as syntax or space.
static void write_entity(Buffer out, const char *bytes, int length) {
  unsigned char lead = bytes[0];
  if (lead >= 0x80 && (lead < 0xc0 || length < 2 || length > 4)) {
    out.write_len(bytes, length);
    return;
  }
  unsigned point = length == 1 ? lead : lead & (0xff >> (length + 1));
  for (int i = 1; i < length; i++) point = point << 6 | (bytes[i] & 0x3f);
  out.printf("&#%u;", point);
}

// The head and tail flags write the first and last character as entities.
static void write_literal(
  MdDocument d, Buffer out, int start, int end, int block_start,
  bool head, bool tail) {
  const char *text = d.content.text;
  int first = head ? md_next(text, end, start) : start;
  int last = tail && first < end ? md_prev(text, end) : end;
  if (last < first) last = first;
  if (head) write_entity(out, text + start, first - start);
  int plain = first;
  for (int i = first; i < last; i++) {
    char ch = text[i];
    if (ch != '&' && !needs_escape(text, i, block_start)) continue;
    out.write_len(text + plain, i - plain);
    if (ch == '&') out.write("&amp;");
    else out.write_char('\\').write_char(ch);
    plain = i + 1;
  }
  out.write_len(text + plain, last - plain);
  if (last < end) write_entity(out, text + last, end - last);
}

static bool needs_escape(const char *text, int at, int start) {
  char ch = text[at];
  if (strchr("\\*_~`[]<>#|!", ch)) return true;
  if (at == start) return strchr("-+", ch) != NULL;
  if (ch != '.' && ch != ')') return false;
  int digit = start;
  while (digit < at && isdigit((unsigned char)text[digit])) digit++;
  return digit == at;
}

typedef struct MdInlineWriter {
  MdDocument document;
  Buffer out;
  int start, end, marks, link;
  char italic;
} MdInlineWriter;

static void change_inline(MdInlineWriter &writer, MdStyle style) {
  Buffer out = writer.out;
  if (style.link != writer.link) {
    write_mark_transition(out, writer.marks, 0, writer.italic);
    if (writer.link)
      write_link_destination(out, writer.document.content.links[writer.link]);
    writer.marks = 0;
    writer.link = style.link;
    if (writer.link) out.write_char('[');
  }
  int marks = style.marks & ~MD_CODE;
  write_mark_transition(out, writer.marks, marks, writer.italic);
  writer.marks = marks;
}

enum { MD_SEEN_LINK = 0x100 };

// A guard writes characters next to delimiters as entities, so that every
// delimiter run has punctuation on both sides: level one guards the plain
// text beside a styled run, level two the styled text as well. Returns the
// marks in use, with MD_SEEN_LINK for a link.
static int write_inline(
  MdDocument d, Buffer out, int start, int end, char italic, int guard) {
  MdInlineWriter writer = {.document = d, .out = out, .start = start,
    .end = end, .italic = italic};
  const char *text = d.content.text;
  int seen = 0;
  for (int at = start; at < end;) {
    MdStyle style = d.content.style[at];
    int next = inline_run_end(d, at, end, style);
    bool styled = style.marks || style.link;
    seen |= style.marks | (style.link ? MD_SEEN_LINK : 0);
    int first = at, last = next;
    // Without a guard, spaces at the edge of a run move outside its marks.
    if (!guard && !(style.marks & MD_CODE)) {
      while (first < last && isspace((unsigned char)text[first])) first++;
      while (last > first && isspace((unsigned char)text[last - 1])) last--;
    }
    write_inline_space(writer, at, first);
    if (first < last) {
      change_inline(writer, style);
      if (style.marks & MD_CODE) write_inline_code(d, out, first, last);
      else {
        // Space cannot be the inside of a delimiter and is dropped at the
        // ends of the block; elsewhere it is the outside a delimiter needs.
        bool head = isspace((unsigned char)text[first]);
        bool tail = isspace((unsigned char)text[last - 1]);
        if (styled || at > start)
          head = styled ? head || guard > 1 : guard && !head;
        if (styled || next < end)
          tail = styled ? tail || guard > 1 : guard && !tail;
        write_literal(d, out, first, last, start, head, tail);
      }
    }
    write_inline_space(writer, last, next);
    at = next;
  }
  change_inline(writer, (MdStyle){0});
  return seen;
}

static int inline_run_end(MdDocument d, int at, int end, MdStyle style) {
  int next = at + 1;
  while (next < end && d.content.style[next].marks == style.marks &&
      d.content.style[next].link == style.link) next++;
  return next;
}

static void write_inline_space(MdInlineWriter &writer, int start, int end) {
  if (start == end) return;
  change_inline(writer, (MdStyle){0});
  write_literal(writer.document, writer.out, start, end, writer.start,
    start == writer.start, end == writer.end);
}

static bool inline_matches(
  MdDocument d, MdDocument check, int start, int end,
  const char *source, int length
) {
  MdContent.clear_links(check.content);
  check.content.length = 0;
  check.refused = false;
  read_inline(check, (MdInline){.text = source, .length = length});
  if (check.content.length != end - start ||
      memcmp(check.content.text, d.content.text + start, end - start))
    return false;
  for (int i = 0; i < check.content.length; i++) {
    MdStyle expected = d.content.style[start + i],
      actual = check.content.style[i];
    if (expected.marks != actual.marks || (!!expected.link) != (!!actual.link))
      return false;
    if (expected.link && strcmp(d.content.links[expected.link],
        check.content.links[actual.link]))
      return false;
  }
  return true;
}

static void write_block_prefix(MdDocument d, Buffer out, MdStyle style,
                               MdNesting &nest) {
  if (MdStyle.is_heading(style))
    out.write_repeat('#', style.kind).write_char(' ');
  if (style.kind == MD_QUOTE) out.write("> ");
  if (!style.is_list() && style.kind != MD_PARAGRAPH) {
    nest.count = 0;
    return;
  }
  // A block nests no deeper than the items written above it allow, and
  // starts at the column where its parent's text starts.
  int depth = style.depth < nest.count ? style.depth : nest.count;
  if (depth == MD_NEST) depth--;
  int indent = nest_column(nest, depth);
  out.write_repeat(' ', indent);
  if (style.kind == MD_PARAGRAPH) {
    nest.count = depth;
    return;
  }
  int ordinal = nest_enter(nest, depth, indent + 2);
  if (style.kind != MD_ORDERED) out.write("- ");
  else {
    if (style.info) ordinal = atoi(d.content.links[style.info]);
    size_t marker = out.len();
    out.printf("%d. ", ordinal);
    nest.levels[depth] =
      (MdNestLevel){indent + (int)(out.len() - marker), ordinal};
  }
  if (style.kind == MD_TASK) out.write("[ ] ");
  if (style.kind == MD_DONE) out.write("[x] ");
}

String MdDocument.markdown(MdDocument d) {
  MdDocument work = auto MdDocument.new();
  Buffer out = auto Buffer.new();
  write_markdown(d, work, out);
  return out;
}

module void write_clipboard_markdown(MdDocument part, Buffer out, bool blocks) {
  MdDocument work = auto MdDocument.new();
  if (blocks) write_markdown(part, work, out);
  else write_roundtrip(part, work, out, 0, part.content.length);
}

static bool needs_blank_line(MdDocument d, MdStyle previous, MdStyle next,
                              bool empty) {
  // A raw line retains its line ending and the blank lines after it, and
  // records whether a blank line preceded it.
  if (previous.kind == MD_RAW)
    return next.kind != MD_RAW &&
      !(previous.info && *d.content.links[previous.info]);
  if (next.kind == MD_RAW) return !(next.depth & MD_RAW_TIGHT);
  // A line of dashes can be read as an underline for the preceding line.
  if (next.kind == MD_RULE) return previous.kind != MD_FENCE;
  if (next.kind == MD_QUOTE) return previous.kind == MD_QUOTE;
  bool follows_prose = previous.kind == MD_PARAGRAPH || previous.kind == MD_QUOTE;
  bool follows_list = previous.is_list();
  if (next.kind == MD_PARAGRAPH) return follows_prose || follows_list;
  if (!next.is_list() || (!follows_prose && !follows_list)) return false;
  bool ordered = next.kind == MD_ORDERED;
  if (follows_list && ordered == (previous.kind == MD_ORDERED)) return false;
  // Empty items and ordered lists starting at a number other than one cannot
  // interrupt prose. Indented markers can also continue the preceding line.
  bool empty_item = empty && (ordered || next.kind == MD_BULLET);
  return empty_item || (follows_prose && next.depth) ||
    (ordered && next.info && atoi(d.content.links[next.info]) != 1);
}

static void trim_raw_trailing_blank_lines(Buffer out) {
  const char *text = out.content.bytes;
  size_t end = out.len();
  while (end && text[end - 1] == '\n') {
    size_t line_end = end - 1;
    if (line_end && text[line_end - 1] == '\r') line_end--;
    if (!line_end || text[line_end - 1] != '\n') break;
    end = line_end;
  }
  if (end < out.len()) out.unwrite(out.len() - end);
}

// A document that arrived with CRLF line endings keeps them.
static bool uses_crlf(MdDocument d) {
  const char *end = d.source.text ? strchr(d.source.text, '\n') : NULL;
  return end && end > d.source.text && end[-1] == '\r';
}

static void write_crlf(Buffer out) {
  size_t length = out.len();
  char *text = xmemdup(out.content.bytes, length);
  out.clear();
  for (size_t i = 0; i < length; i++) {
    if (text[i] == '\n' && (!i || text[i - 1] != '\r')) out.write_char('\r');
    out.write_char(text[i]);
  }
  xfree(text);
}

module void write_markdown(MdDocument d, MdDocument work, Buffer out) {
  MdNesting nest = {0};
  MdStyle previous = {0};
  for (int start = 0; start <= d.content.length;) {
    MdStyle style = d.content.style[start];
    int end = md_end(d, start);
    if (style.kind == MD_PARAGRAPH && start == end) {
      nest.count = 0;
      start = end + 1;
      continue;
    }
    size_t written = out.len();
    if (written) {
      const char *bytes = out.content.bytes;
      if (bytes[written - 1] != '\n') out.newline();
      if (needs_blank_line(d, previous, style, start == end)) out.newline();
    }
    previous = style;
    if (style.kind == MD_FENCE) {
      start = write_fence(d, out, start, style);
      nest.count = 0;
      continue;
    }
    if (style.kind == MD_RAW) write_raw(d, out, start, end, nest);
    else {
      write_block_prefix(d, out, style, nest);
      if (style.kind == MD_RULE) out.write("---");
      else write_roundtrip(d, work, out, start, end);
      out.newline();
    }
    start = end + 1;
  }
  if (previous.kind == MD_RAW) trim_raw_trailing_blank_lines(out);
  if (uses_crlf(d)) write_crlf(out);
}

// Adjacent fences differ in info or in the alternating depth.
static bool continues_fence(MdStyle style, MdStyle fence) =>
  style.kind == MD_FENCE && style.info == fence.info &&
  style.depth == fence.depth;

static int write_fence(MdDocument d, Buffer out, int start, MdStyle fence) {
  int count = 3, run = 0;
  const char *text = d.content.text;
  for (int i = start; i < d.content.length &&
      d.content.style[i].kind == MD_FENCE; i++) {
    run = text[i] == '`' ? run + 1 : 0;
    if (run >= count) count = run + 1;
  }
  out.write_repeat('`', count);
  if (fence.info) out.write(d.content.links[fence.info]);
  out.newline();
  int at = start;
  do {
    int end = md_end(d, at);
    out.write_len(text + at, end - at).newline();
    at = end + 1;
  } while (at <= d.content.length && continues_fence(d.content.style[at], fence));
  out.write_repeat('`', count).newline();
  return at;
}

static void write_raw(MdDocument d, Buffer out, int start, int end,
                      MdNesting &nest) {
  MdStyle style = d.content.style[start];
  int depth = style.depth & ~MD_RAW_TIGHT, bytes = 0;
  if (depth > nest.count) depth = nest.count;
  size_t at = out.len();
  // The reader strips the indent of the level it finds the line at, so
  // write the line at a level where the reader finds that same level.
  for (;; depth++) {
    out.write_repeat(' ', nest_column(nest, depth));
    out.write_len(d.content.text + start, end - start);
    const char *line = (const char *)out.content.bytes + at;
    int indent = indent_columns(line, out.len() - at, bytes);
    if (depth >= nest.count || nest_depth(nest, indent) == depth) break;
    out.unwrite(out.len() - at);
  }
  nest_raw_item(nest, (const char *)out.content.bytes + at, out.len() - at);
  if (style.info) out.write(d.content.links[style.info]);
  else out.newline();
}

// Spellings from most to least readable. One is kept when the parser reads
// the same styles back; the last guards every delimiter and always does.
static void write_roundtrip(
  MdDocument d, MdDocument check, Buffer out, int start, int end) {
  static const struct { char italic; int guard; } spellings[] = {
    {'_', 0}, {'*', 0}, {'_', 1}, {'_', 2}
  };
  size_t before = out.len();
  for (int i = 0; i < 4; i++) {
    int seen = write_inline(d, out, start, end, spellings[i].italic,
      spellings[i].guard);
    int length = out.len() - before;
    if (!seen || i == 3 || inline_matches(d, check, start, end,
        (const char *)out.content.bytes + before, length)) return;
    out.unwrite(length);
    if (!i && !(seen & MD_ITALIC)) i++;
  }
}
