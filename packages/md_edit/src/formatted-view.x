// Formatted layout resolves positions once for paint and input geometry.

static const float MD_FENCE_PAD_X = 16, MD_FENCE_PAD_Y = 12,
  MD_CODE_PAD = 5, MD_SHEAR = 0.2f;

enum { MD_DEPTHS = 32 };
typedef struct MdListColumn {
  int kind, ordinal;
  float width;
} MdListColumn;

typedef struct MdFlow {
  MdEditor editor;
  Ui ui;
  float y, width, unit;
  Symbol previous;
  MdFrame *frame;
  MdListColumn columns[MD_DEPTHS];
} MdFlow;

void MdEditor.layout(MdEditor e, Ui ui, float width) {
  MdDocument d = e.document;
  cui_theme *theme = ui.theme_get();
  if (e.layout.revision == d.revision && e.layout.line_count &&
      fabsf(e.layout.width - width) < 0.5f &&
      e.layout.compact == e.compact && same_type_sizes(e.layout, theme, &e.appearance))
    return;

  MdLayout.reserve(e.layout, d.content.length + 1);
  e.layout.revision = d.revision;
  e.layout.scale = theme.font_scale;
  e.layout.body = theme.text_body;
  e.layout.compact = e.compact;
  MdLayout.set_width(e.layout, width, e.appearance.page_padding_x);
  e.layout.line_count = e.layout.frame_count = 0;
  e.layout.code_boxes.clear();
  measure_types(e, ui);

  MdFlow flow = {.editor = e, .ui = ui, .unit = theme.text_body / 13.0f,
    .y = e.document_top ? e.document_top : e.appearance.page_padding_y,
    .width = e.layout.text_width};
  for (int start = 0;;) {
    int end = md_end(d, start);
    place_block(flow, start, end);
    if (end == d.content.length) break;
    start = end + 1;
  }
  close_frame(flow);
  e.layout.height = flow.y + e.appearance.page_padding_y + e.document_bottom;
}

// Positions need one entry per byte boundary; rows and frames grow on demand.
module void MdLayout.reserve(MdLayout &layout, size_t needed) {
  if (needed <= layout.view_capacity) return;
  size_t capacity = layout.view_capacity ? 2 * layout.view_capacity : 64;
  if (capacity < needed) capacity = needed;
  layout.positions = xrealloc(layout.positions, capacity * sizeof(MdPosition));
  layout.view_capacity = capacity;
}

module void MdLayout.add_line(MdLayout &layout, MdLine line) {
  if (layout.line_count == layout.line_capacity) {
    size_t capacity = layout.line_capacity ? 2 * layout.line_capacity : 64;
    // Every row consumes a byte except the final row; positions cover both.
    if (capacity > layout.view_capacity) capacity = layout.view_capacity;
    layout.lines = xrealloc(layout.lines, capacity * sizeof(MdLine));
    layout.line_capacity = capacity;
  }
  layout.lines[layout.line_count++] = line;
}

static MdFrame *MdLayout.add_frame(MdLayout &layout) {
  if (layout.frame_count == layout.frame_capacity) {
    size_t capacity = layout.frame_capacity ? 2 * layout.frame_capacity : 16;
    layout.frames = xrealloc(layout.frames, capacity * sizeof(MdFrame));
    layout.frame_capacity = capacity;
  }
  return &layout.frames[layout.frame_count++];
}

static bool same_type_sizes(MdLayout &layout, const cui_theme *theme,
                            const MdAppearance *style) {
  float scale = theme.font_scale;
  return layout.scale == scale && layout.body == theme.text_body &&
    layout.fence_type.regular.size == theme.text_sm * scale &&
    layout.heading_types[0].regular.size == md_heading_size(theme, style, 0) * scale &&
    layout.heading_types[1].regular.size == md_heading_size(theme, style, 1) * scale &&
    layout.heading_types[2].regular.size == md_heading_size(theme, style, 2) * scale;
}

static MdFace measure_face(Ui ui, cui_font font, float size) {
  cui_text_metrics m = ui.measure_text(font, size, "Hg", 2);
  return (MdFace){font, size, m.ascent, m.line_height};
}

static float theme_heading_size(const cui_theme *theme, int level) {
  return level == 0 ? theme.heading[2] : level == 1 ? theme.heading[3]
    : level == 2 ? theme.text_lg : theme.text_body;
}

module float md_heading_ratio(const cui_theme *theme, const MdAppearance *style,
                             int level) {
  float ratio = style->heading_scale[level];
  if (ratio) return ratio;
  float size = theme_heading_size(theme, level);
  for (int i = 0; i < level; i++) size = fminf(size, theme_heading_size(theme, i));
  return fmaxf(MD_HEADING_MIN, fminf(MD_HEADING_MAX, size / theme.text_body));
}

module float md_heading_size(const cui_theme *theme, const MdAppearance *style,
                             int level) {
  float body = style->body_size ? style->body_size : theme.text_body;
  return body * md_heading_ratio(theme, style, level);
}

module cui_color md_heading_color(MdEditor e, Ui ui, int level) {
  const MdAppearance *style = &e.appearance;
  cui_color choice = style->heading_text[level];
  if (choice.a) return choice;
  return level == 5 ? md_muted_text(e, ui, CUI_COLOR_TEXT_SECONDARY)
    : md_appearance_color(e, ui, style->body_text, CUI_COLOR_FOREGROUND);
}

static void measure_types(MdEditor e, Ui ui) {
  const MdAppearance *style = &e.appearance;
  cui_theme *theme = ui.theme_get();
  float scale = theme.font_scale;
  float body = (style.body_size ? style.body_size : theme.text_body) * scale;
  float spacing = style.line_spacing / MD_DEFAULT_APPEARANCE.line_spacing;
  md_font_faces fonts = md_style_font_faces(ui, &e.fonts, style.font_family);
  e.layout.body_type = (MdType){measure_face(ui, fonts.regular, body),
    measure_face(ui, fonts.strong, body), body * style.line_spacing};
  MdFace mono = measure_face(ui, CUI_FONT_MONO, theme.text_sm * scale);
  e.layout.fence_type = (MdType){mono, mono, mono.size * 1.6f * spacing};
  for (int level = 0; level < 6; level++) {
    MdFace face = measure_face(ui, fonts.strong, md_heading_size(theme, style, level) * scale);
    e.layout.heading_types[level] = (MdType){face, face, face.size * 1.3f * spacing};
  }
}

module const MdType *type_for(MdLayout &layout, MdStyle style) {
  if (style.kind == MD_FENCE) return &layout.fence_type;
  if (MdStyle.is_heading(style)) return &layout.heading_types[style.kind - MD_H1];
  return &layout.body_type;
}

static MdFace face_for(const MdType *type, MdFace code, MdStyle style) {
  if (style.marks & MD_CODE) return code;
  return style.marks & MD_BOLD ? type.bold : type.regular;
}

static Symbol block_group(MdStyle style) {
  if (style.is_list()) return <list>;
  switch (style.kind) {
    case MD_FENCE: return <fence>;
    case MD_QUOTE: return <quote>;
    case MD_RULE: return <rule>;
    default: return <text>;
  }
}

static void place_block(MdFlow &flow, int start, int end) {
  MdDocument d = flow.editor.document;
  MdStyle style = d.content.style[start];
  const MdType *type = type_for(flow.editor.layout, style);
  Symbol group = block_group(style);
  MdStyle previous = d.content.style[start ? start - 1 : 0];
  bool same_fence = group == <fence> && flow.previous == <fence> &&
    style.info == previous.info && style.depth == previous.depth;
  bool same_frame = group == <quote> ? flow.previous == <quote> : same_fence;
  if (!same_frame) close_frame(flow);
  flow.y += gap_above(flow, style, previous, group, same_fence,
    type.line_height);

  MdLine row = {.start = start, .end = end, .kind = style.kind,
    .x = flow.editor.layout.text_left, .y = flow.y, .h = type.line_height};
  float right = row.x + flow.width;
  if (group == <list>) place_list_marker(flow, row, style, type);
  // A paragraph that continues a list item aligns with the item's text.
  bool continued = style.kind == MD_PARAGRAPH && style.depth &&
                   flow.previous == <list>;
  for (int i = 0; continued && i < style.depth && i < MD_DEPTHS; i++)
    row.x += flow.columns[i].width ? flow.columns[i].width : 20 * flow.unit;
  if (group == <quote>) {
    open_frame(flow, MD_QUOTE, 3);
    row.x += 15 * flow.unit;
  }
  if (group == <fence>) {
    open_frame(flow, MD_FENCE, flow.width);
    row.x += MD_FENCE_PAD_X;
    row.y = flow.y;
    right -= MD_FENCE_PAD_X;
  }
  row.x = fminf(row.x, right - 8);
  flow.y = wrap_block(flow, row, right, type);
  if (style.kind == MD_H1) flow.y += 2;
  // The list goes on after the paragraph, so its numbering does too.
  flow.previous = continued ? <list> : group;
}

static float gap_above(
  MdFlow &flow, MdStyle style, MdStyle previous, Symbol group,
  bool same_fence, float height) {
  if (same_fence || !flow.previous) return 0;
  if (group == <list> && flow.previous == <list>) {
    bool task = style.kind == MD_TASK || style.kind == MD_DONE;
    return (task ? 6 : 4) * flow.unit + (style.depth > previous.depth ? 4 : 0);
  }
  float gap = flow.editor.appearance.paragraph_spacing;
  if (style.kind == MD_H2) gap += 8;
  // The rule itself sits in the middle of a one-line row.
  if (group == <rule> || flow.previous == <rule>)
    gap = fmaxf(0, gap - (height - 1) / 2);
  return gap;
}

static void open_frame(MdFlow &flow, int kind, float width) {
  if (flow.frame) return;
  flow.frame = MdLayout.add_frame(flow.editor.layout);
  *flow.frame = (MdFrame){kind, flow.editor.layout.text_left, flow.y, width, 0};
  if (kind == MD_FENCE) flow.y += MD_FENCE_PAD_Y;
}

static void close_frame(MdFlow &flow) {
  if (!flow.frame) return;
  if (flow.frame.kind == MD_FENCE) flow.y += MD_FENCE_PAD_Y;
  flow.frame.h = flow.y - flow.frame.y;
  flow.frame = NULL;
}

static void place_list_marker(
  MdFlow &flow, MdLine &row, MdStyle style, const MdType *type) {
  int depth = style.depth < MD_DEPTHS ? style.depth : MD_DEPTHS - 1;
  row.depth = style.depth;
  if (flow.previous != <list>) memset(flow.columns, 0, sizeof flow.columns);
  memset(flow.columns + depth + 1, 0,
    (MD_DEPTHS - depth - 1) * sizeof(MdListColumn));
  MdListColumn *column = &flow.columns[depth];
  int kind = style.kind == MD_DONE ? MD_TASK : style.kind;
  if (column.kind != kind)
    *column = list_column(flow, row.start, style, type.regular, kind);
  float marker = row.x;
  for (int i = 0; i < depth; i++)
    marker += flow.columns[i].width ? flow.columns[i].width : 20 * flow.unit;
  row.x = marker + column.width;
  row.marker_x = marker;
  if (kind == MD_ORDERED) {
    row.ordinal = ++column.ordinal;
    row.marker_x = marker + column.width - 7 * flow.unit -
      measure_ordinal(flow.ui, type.regular, row.ordinal);
  }
}

static MdListColumn list_column(
  MdFlow &flow, int start, MdStyle style, MdFace face, int kind) {
  float width = 20 * flow.unit;
  if (kind == MD_TASK) width = fmaxf(width, 26 * fmaxf(1, flow.unit));
  if (kind != MD_ORDERED) return (MdListColumn){kind, 0, width};

  MdDocument d = flow.editor.document;
  int first = style.info ? atoi(d.content.links[style.info]) : 1;
  int last = first;
  for (int at = md_end(d, start); at < d.content.length;) {
    MdStyle next = d.content.style[at + 1];
    if (!next.is_list() || next.depth < style.depth) break;
    if (next.depth == style.depth) {
      if (next.kind != MD_ORDERED) break;
      last++;
    }
    at = md_end(d, at + 1);
  }
  width = fmaxf(width, measure_ordinal(flow.ui, face, last) + 9 * flow.unit);
  return (MdListColumn){kind, first - 1, width};
}

static float measure_ordinal(Ui ui, MdFace face, int ordinal) {
  String label = String.format("%d.", ordinal);
  return ui.measure_text(face.font, face.size, label, label.len()).width;
}

static float wrap_block(
  MdFlow &flow, MdLine row, float right, const MdType *type) {
  MdEditor e = flow.editor;
  MdDocument d = e.document;
  int end = row.end;
  float x = row.x, code_left = 0;
  bool in_code = false;
  row.text_right = x;
  row.first_code = e.layout.code_boxes.length;
  for (int at = row.start; at < end;) {
    int next = md_next(d.content.text, d.content.length, at);
    float width = glyph_width(flow, type, at, next);
    // The first space after a word hangs past the edge instead of wrapping.
    char byte = d.content.text[at];
    bool hangs = (byte == ' ' || byte == '\t') && at > row.start &&
                 d.content.text[at - 1] != ' ' && d.content.text[at - 1] != '\t';
    if (x > row.x && !hangs && (x + width > right ||
        word_wraps(flow, row, type, at, x, right))) {
      if (in_code) add_code_box(e.layout, row, code_left, row.text_right);
      end_row(e.layout, row, at);
      x = code_left = row.x;
    }
    bool code = inline_code(d, at);
    if (code && !in_code) {
      code_left = x;
      x += MD_CODE_PAD;
    }
    for (int byte = at; byte < next; byte++)
      e.layout.positions[byte] = (MdPosition){x, row.y, width, row.h,
        e.layout.line_count};
    x += width;
    row.text_right = x;
    in_code = code && next < end && inline_code(d, next);
    if (code && !in_code) {
      x += MD_CODE_PAD;
      add_code_box(e.layout, row, code_left, x);
    }
    at = next;
  }
  e.layout.positions[end] =
    (MdPosition){x, row.y, 8, row.h, e.layout.line_count};
  end_row(e.layout, row, end);
  return row.y;
}

static void end_row(MdLayout &layout, MdLine &row, int end) {
  MdLine finished = row;
  finished.end = end;
  MdLayout.add_line(layout, finished);
  row.start = end;
  row.y += row.h;
  row.marker_x = 0;
  row.first_code = layout.code_boxes.length;
  row.code_count = 0;
}

static bool inline_code(MdDocument d, int at) {
  MdStyle style = d.content.style[at];
  return (style.marks & MD_CODE) && style.kind != MD_FENCE;
}

static void add_code_box(
  MdLayout &layout, MdLine &row, float left, float right) {
  MdCodeBox box = {left, right};
  layout.code_boxes.push(&box);
  row.code_count++;
}

static float glyph_width(MdFlow &flow, const MdType *type, int at, int next) {
  MdDocument d = flow.editor.document;
  MdFace face = face_for(type, flow.editor.layout.fence_type.regular,
    d.content.style[at]);
  // CUI measures borrowed UTF-8 bytes and doesn't require a String copy.
  if (d.content.text[at] == '\t')
    return 4 * flow.ui.measure_text(face.font, face.size, " ", 1).width;
  return cui_measure_text(flow.ui, face.font, face.size,
    d.content.text + at, next - at).width;
}

static bool word_wraps(
  MdFlow &flow, MdLine row, const MdType *type, int at, float x, float right) {
  MdDocument d = flow.editor.document;
  if (d.content.text[at - 1] != ' ' && d.content.text[at - 1] != '\t')
    return false;
  float width = 0;
  for (int i = at; i < row.end && d.content.text[i] != ' ' &&
      d.content.text[i] != '\t';) {
    int next = md_next(d.content.text, d.content.length, i);
    width += glyph_width(flow, type, i, next);
    i = next;
  }
  return width < right - row.x && x + width > right;
}

static cui_rect shifted(cui_rect r, cui_rect origin) {
  r.x += origin.x;
  r.y += origin.y;
  return r;
}
static void paint_block_frames(MdEditor e, Ui ui, cui_rect area) {
  float r = ui.theme_get().radius_control;
  cui_color outline = md_content_color(e, ui, CUI_COLOR_BORDER_SUBTLE);
  float viewport_bottom = e.viewport.y + e.viewport.h;
  for (int k = 0; k < e.layout.frame_count; k++) {
    MdFrame f = e.layout.frames[k];
    cui_rect box = shifted((cui_rect){f.x, f.y, f.w, f.h}, area);
    if (box.y + box.h < e.viewport.y || box.y > viewport_bottom) continue;
    if (f.kind == MD_QUOTE) {
      ui.draw_rect(box, (cui_corners){2, 2, 2, 2}, md_content_color(e, ui, CUI_COLOR_BORDER_STRONG));
      continue;
    }
    ui.draw_rect_border(box, (cui_corners){r, r, r, r},
      md_content_color(e, ui, CUI_COLOR_SURFACE_MUTED), outline, 1);
  }
}

module cui_rect task_box(MdLine row, cui_rect area) =>
  (cui_rect){area.x + row.marker_x, area.y + row.y + (row.h - 16) / 2, 16, 16};

static void paint_marker(MdEditor e, Ui ui, MdLine row, MdFace face, cui_rect area) {
  float top = area.y + row.y, left = area.x + row.marker_x;
  cui_color color = md_muted_text(e, ui, CUI_COLOR_TEXT_SECONDARY);
  if (row.kind == MD_ORDERED) {
    cui_vec2 at = {left, top + (row.h - face.height) / 2};
    String label = String.format("%d.", row.ordinal);
    ui.draw_text(face.font, face.size, at, color, label, label.len());
    return;
  }
  if (row.kind == MD_BULLET) {
    float unit = ui.theme_get().text_body / 13.0f, radius = 2.75f * unit;
    cui_vec2 center = {left + 6 * unit, top + row.h / 2};
    if (!row.depth) ui.draw_circle(center, 2.5f * unit, color);
    else ui.draw_rect_border((cui_rect){center.x - radius, center.y - radius,
      radius * 2, radius * 2}, (cui_corners){radius, radius, radius, radius},
      CUI_TRANSPARENT, color, 1);
    return;
  }
  bool done = row.kind == MD_DONE;
  cui_rect box = task_box(row, area);
  cui_color on = md_content_color(e, ui, CUI_TOKEN_COLOR(CUI_TOKEN_CONTROL_ON));
  ui.draw_rect_border(box, (cui_corners){5, 5, 5, 5},
    done ? on : md_content_color(e, ui, CUI_COLOR_SURFACE),
    done ? on : md_content_color(e, ui, CUI_COLOR_BORDER_STRONG), 1);
  if (done) ui.draw_icon(CUI_ICON_CHECK, box, 12,
    md_content_color(e, ui, CUI_TOKEN_COLOR(CUI_TOKEN_CONTROL_GLYPH)));
}

// A small lexical tint for fenced code, not a language parser. Unclassified
// tokens keep the foreground; strings and comments shield their contents.
// The scanner sees arbitrary identifiers. Compare the borrowed token
// without converting each identifier to a String or Symbol.
static bool md_code_keyword(const char *text, int length) {
  static const char *words[] = {"if", "else", "for", "while", "return",
    "break", "continue",
    "switch", "case", "default", "const", "let", "var", "function", "class",
      "struct",
    "enum", "typedef", "static", "import", "export", "from", "def", "in", "as",
      "try",
    "catch", "throw", "new", "async", "await", "fn", "pub", "use", "match",
      "void"};
  for (size_t k = 0; k < sizeof words / sizeof *words; k++)
    if (strlen(words[k]) == (size_t)length && !memcmp(text, words[k],
      length)) return true;
  return false;
}

static cui_color _code_token(MdEditor e, Ui ui, int start, int &end) {
  MdDocument d = e.document;
  int at = start + 1;
  char c = d.content.text[start];
  cui_color color = md_content_color(e, ui, CUI_COLOR_FOREGROUND);
  if (c == '"' || c == '\'' || c == '`') {
    while (at < d.content.length && d.content.style[at].kind == MD_FENCE &&
      d.content.text[at] != '\n') {
      if (d.content.text[at++] == c) break;
      if (d.content.text[at - 1] == '\\' && at < d.content.length &&
        d.content.text[at] != '\n') at++;
    }
    color = md_code_tone(e, ui, MD_TONE_AMBER);
  }
  else if (c == '#' ||
             (c == '/' && (d.content.text[at] == '/' ||
               d.content.text[at] == '*'))) {
    bool block = c == '/' && d.content.text[at] == '*';
    if (block) at++;
    while (at < d.content.length && d.content.style[at].kind == MD_FENCE) {
      if (block && d.content.text[at] == '*' &&
        d.content.text[at + 1] == '/') {
        at += 2; break; }
      if (!block && d.content.text[at] == '\n') break;
      at++;
    }
  }
  else if (isalpha((unsigned char)c) || c == '_') {
    while (at < d.content.length &&
           (isalnum((unsigned char) d.content.text[at]) ||
             d.content.text[at] == '_')) at++;
    if (md_code_keyword(d.content.text + start, at - start))
      color = md_code_tone(e, ui, MD_TONE_VIOLET);
    else {
      int next = at;
      while (d.content.text[next] == ' ' ||
        d.content.text[next] == '\t') next++;
      if (d.content.text[next] == '(') color = md_code_tone(e, ui, MD_TONE_SKY);
    }
  }
  end = at;
  return color;
}

typedef struct MdCodeTint { int end; cui_color color; } MdCodeTint;

module void paint_formatted_text(MdEditor e, Ui ui, cui_rect area) {
  paint_block_frames(e, ui, area);
  if (!e.document.content.length && e.placeholder)
    paint_placeholder(e, ui, area);

  MdCodeTint code = {.color = md_content_color(e, ui, CUI_COLOR_FOREGROUND)};
  float bottom = e.viewport.y + e.viewport.h;
  for (int i = 0; i < e.layout.line_count; i++) {
    MdLine row = e.layout.lines[i];
    float top = area.y + row.y;
    // A comment can begin above the viewport and continue into this row.
    if (row.kind == MD_FENCE) {
      if (!i || e.layout.lines[i - 1].kind != MD_FENCE) code.end = row.start;
      advance_tint(code, e, ui, row.start);
    }
    if (top + row.h < e.viewport.y || top > bottom) continue;
    paint_row(e, ui, area, row, code);
  }
  MdDocument d = e.document;
  if (caret_visible(e, ui, d.anchor, d.cursor))
    paint_caret(e, ui, area, layout_caret(e, d.cursor, e.pointer.caret_row));
}

static void paint_placeholder(MdEditor e, Ui ui, cui_rect area) {
  const MdType *type = type_for(e.layout, e.document.content.style[0]);
  MdFace face = type.regular;
  MdLine row = e.layout.lines[0];
  cui_vec2 at = {area.x + row.x, area.y + row.y + (row.h - face.height) / 2};
  ui.draw_text(
    face.font, face.size, at, md_muted_text(e, ui, CUI_COLOR_TEXT_MUTED),
    e.placeholder, -1);
}

static void advance_tint(MdCodeTint &code, MdEditor e, Ui ui, int at) {
  MdDocument d = e.document;
  while (code.end <= at && code.end < d.content.length)
    code.color = _code_token(e, ui, code.end, code.end);
}

static void paint_row(
  MdEditor e, Ui ui, cui_rect area, MdLine row, MdCodeTint &code) {
  const MdType *type = type_for(e.layout, (MdStyle){.kind = row.kind});
  float top = area.y + row.y;
  if (row.kind >= MD_H1 && row.kind <= MD_H6) {
    cui_color background = e.appearance.heading_background[row.kind - MD_H1];
    if (background.a) ui.draw_rect((cui_rect){area.x + e.layout.text_left - 4,
      top, e.layout.text_width + 8, row.h}, (cui_corners){0}, background);
  }
  if (row.kind == MD_RULE) {
    cui_rect rule = {area.x + e.layout.text_left, top + row.h / 2,
      e.layout.text_width, 1};
    ui.draw_rect(rule, (cui_corners){0}, md_content_color(e, ui, CUI_COLOR_BORDER));
  }
  if (row.marker_x) paint_marker(e, ui, row, type.regular, area);
  if (row.code_count) paint_code_boxes(e, e.layout, ui, area, row);
  if (e.focus || e.read_only || e.review.open || e.link_dialog.open || e.appearance_open)
    paint_selection(e, ui, area, row, type.regular.height);
  paint_find_matches(e, ui, area, row, type.regular.height);
  paint_review(e, ui, area, row, type.regular.height);
  paint_glyphs(e, ui, area, row, type, code);
}

static void paint_code_boxes(
  MdEditor e, MdLayout &layout, Ui ui, cui_rect area, MdLine row) {
  float height = layout.fence_type.regular.size + 2;
  float y = area.y + row.y + (row.h - height) / 2;
  cui_color color = md_content_color(e, ui, CUI_TOKEN_COLOR(CUI_TOKEN_ACTIVE));
  const MdCodeBox *boxes = layout.code_boxes.bytes;
  for (int i = row.first_code; i < row.first_code + row.code_count; i++) {
    MdCodeBox box = boxes[i];
    cui_rect rect = {area.x + box.left, y, box.right - box.left, height};
    ui.draw_rect(rect, (cui_corners){6, 6, 6, 6}, color);
  }
}

static void paint_selection(
  MdEditor e, Ui ui, cui_rect area, MdLine row, float height) {
  MdDocument d = e.document;
  int lo = d.anchor < d.cursor ? d.anchor : d.cursor;
  int hi = d.anchor > d.cursor ? d.anchor : d.cursor;
  if (lo == hi) return;
  int start = row.start > lo ? row.start : lo;
  int end = row.end < hi ? row.end : hi;
  bool newline = row.end < d.content.length &&
    d.content.text[row.end] == '\n' && row.end >= lo && row.end < hi;
  if (end <= start && !newline) return;
  float left = e.layout.positions[end > start ? start : row.end].x;
  float right = e.layout.positions[row.end].x + 8;
  if (!newline) {
    MdPosition last = e.layout.positions[md_prev(d.content.text, end)];
    right = last.x + last.w;
  }
  cui_rect rect = {area.x + left, area.y + row.y + (row.h - height) / 2 - 1,
    right - left, height + 2};
  ui.draw_rect(rect, (cui_corners){2, 2, 2, 2}, md_content_color(e, ui, CUI_COLOR_ACCENT_SUBTLE));
}

static void paint_glyphs(
  MdEditor e, Ui ui, cui_rect area, MdLine row, const MdType *type,
  MdCodeTint &code) {
  MdDocument d = e.document;
  cui_color fg = md_appearance_color(e, ui, e.appearance.body_text, CUI_COLOR_FOREGROUND);
  bool muted = row.kind == MD_QUOTE || row.kind == MD_DONE;
  cui_color text = muted ? md_muted_text(e, ui, CUI_COLOR_TEXT_SECONDARY) : fg;
  cui_color heading_color = {0};
  if (row.kind >= MD_H1 && row.kind <= MD_H6) {
    int level = row.kind - MD_H1;
    heading_color = e.appearance.heading_text[level];
    text = md_heading_color(e, ui, level);
  }
  float baseline = area.y + row.y + (row.h - type.regular.height) / 2 +
    type.regular.ascent;
  float thickness = fmaxf(1, type.regular.size / 13);
  for (int at = row.start; at < row.end;) {
    int next = md_next(d.content.text, d.content.length, at);
    MdStyle style = d.content.style[at];
    cui_color color = style.link && !heading_color.a ? fg : text;
    if (row.kind == MD_FENCE) {
      advance_tint(code, e, ui, at);
      color = code.color;
    }
    MdPosition position = e.layout.positions[at];
    float x = area.x + position.x;
    if (d.content.text[at] != '\t') {
      MdFace face = face_for(type, e.layout.fence_type.regular, style);
      const char *bytes = d.content.text + at;
      cui_vec2 origin = {x, baseline - face.ascent};
      if (style.marks & MD_ITALIC)
        cui_draw_text_slanted(ui, face.font, face.size, origin, color,
          bytes, next - at, MD_SHEAR);
      else cui_draw_text(ui, face.font, face.size, origin, color,
        bytes, next - at);
      // CUI bundles a single weight for Geist and Geist Mono.
      if (e.appearance.font_family > 0 && e.appearance.font_family < MD_FONT_BUILTINS &&
          row.kind != MD_FENCE &&
          (style.marks & (MD_BOLD | MD_CODE)) == MD_BOLD) {
        origin.x += 0.5f;
        float shear = style.marks & MD_ITALIC ? MD_SHEAR : 0;
        cui_draw_text_slanted(ui, face.font, face.size, origin, color,
          bytes, next - at, shear);
      }
    }
    if (style.marks & MD_STRIKE)
      ui.draw_rect((cui_rect){x, baseline - type.regular.size * 0.3f,
        position.w, thickness}, (cui_corners){0}, color);
    if (style.link)
      ui.draw_rect((cui_rect){x, baseline + 3, position.w, thickness},
        (cui_corners){0}, md_content_color(e, ui, CUI_COLOR_BORDER_STRONG));
    at = next;
  }
}
