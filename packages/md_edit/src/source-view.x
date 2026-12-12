// Raw Markdown uses the document's source offsets and the same undo history.

static bool source_word_wraps(Ui ui, MdDocument d, float size, int at,
  float x, float left, float right) {
  float width = 0;
  for (int i = at; i < d.source.length && !isspace(
      (unsigned char) d.source.text[i]);) {
    int next = md_next(d.source.text, d.source.length, i);
    width += cui_measure_text(ui, CUI_FONT_MONO, size, d.source.text + i,
                              next - i).width;
    if (width >= right - left) return false;
    i = next;
  }
  return x + width > right;
}

void MdEditor.source_layout(MdEditor e, Ui ui, float width) {
  MdDocument d = e.document;
  cui_theme *theme = ui.theme_get();
  if (e.layout.revision == d.revision &&
      fabsf(e.layout.width - width) < 0.5f &&
      e.layout.line_count && e.layout.scale == theme.font_scale &&
      e.layout.body == theme.text_body)
    return;
  MdLayout.reserve(e.layout, d.source.length + 1);
  e.layout.revision = d.revision;
  e.layout.scale = theme.font_scale;
  e.layout.body = theme.text_body;
  MdLayout.set_width(e.layout, width, e.appearance.page_padding_x);
  e.layout.line_count = e.layout.frame_count = 0;
  float size = theme.text_sm * theme.font_scale;
  float height = 20 * theme.font_scale;
  float left = e.layout.text_left, right = left + e.layout.text_width;
  float x = left, y = e.document_top ? e.document_top : e.appearance.page_padding_y;
  int start = 0;
  for (int at = 0; at < d.source.length;) {
    int next = md_next(d.source.text, d.source.length, at);
    if (d.source.text[at] == '\n') {
      e.layout.positions[at] = (MdPosition){x, y, 0, height,
        e.layout.line_count};
      MdLayout.add_line(e.layout, (MdLine){
        .start = start, .end = at, .x = left, .y = y, .h = height,
        .text_right = x});
      x = left;
      y += height;
      start = next;
      at = next;
      continue;
    }
    bool tab = d.source.text[at] == '\t';
    int length = tab ? 4 : next - at;
    const char *glyph = tab ? "    " : d.source.text + at;
    float advance = cui_measure_text(ui, CUI_FONT_MONO, size,
                                     glyph, length).width;
    // Break before a word that does not fit; its preceding space hangs.
    char before = at > start ? d.source.text[at - 1] : 0;
    bool space = tab || d.source.text[at] == ' ';
    bool hangs = space && before && before != ' ' && before != '\t';
    if (x > left && !hangs && (x + advance > right ||
        (!space && (before == ' ' || before == '\t') &&
         source_word_wraps(ui, d, size, at, x, left, right)))) {
      MdLayout.add_line(e.layout, (MdLine){
        .start = start, .end = at, .x = left, .y = y, .h = height,
        .text_right = x});
      x = left;
      y += height;
      start = at;
    }
    for (int byte = at; byte < next; byte++)
      e.layout.positions[byte] = (MdPosition){x, y, advance, height,
        e.layout.line_count};
    x += advance;
    at = next;
  }
  e.layout.positions[d.source.length] = (MdPosition){x, y, 0, height,
    e.layout.line_count};
  MdLayout.add_line(e.layout, (MdLine){
    .start = start, .end = d.source.length, .x = left, .y = y, .h = height,
    .text_right = x});
  e.layout.height = y + height + e.appearance.page_padding_y + e.document_bottom;
}

int MdEditor.source_row(MdEditor e) =>
  editor_caret_row(e, e.document.source.cursor);

int MdEditor.source_hit(MdEditor e, float x, float y) {
  MdDocument d = e.document;
  MdLine line = e.layout.lines[e.hit_row(y)];
  for (int at = line.start; at < line.end;) {
    if (x < e.layout.positions[at].x + e.layout.positions[at].w / 2) return at;
    at = md_next(d.source.text, d.source.length, at);
  }
  return line.end;
}

void MdEditor.source_paint(MdEditor e, Ui ui, cui_rect area) {
  MdDocument d = e.document;
  cui_theme *theme = ui.theme_get();
  float size = theme.text_sm * theme.font_scale;
  cui_text_metrics metrics = ui.measure_text(CUI_FONT_MONO, size, "Hg", 2);
  int lo = d.source.anchor < d.source.cursor ? d.source.anchor
    : d.source.cursor;
  int hi = d.source.anchor > d.source.cursor ? d.source.anchor
    : d.source.cursor;
  float viewport_bottom = e.viewport.y + e.viewport.h;
  cui_color text = md_appearance_color(e, ui, e.appearance.body_text, CUI_COLOR_FOREGROUND);
  cui_color syntax = md_muted_text(e, ui, CUI_COLOR_TEXT_MUTED);
  for (int row = 0; row < e.layout.line_count; row++) {
    MdLine line = e.layout.lines[row];
    float top = area.y + line.y;
    if (top + line.h < e.viewport.y || top > viewport_bottom) continue;
    if ((e.focus || e.review.open || e.link_dialog.open) && hi > lo) {
      int start = line.start > lo ? line.start : lo;
      int end = line.end < hi ? line.end : hi;
      bool newline = line.end < d.source.length &&
                     d.source.text[line.end] == '\n' &&
                     line.end >= lo && line.end < hi;
      if (end > start || newline) {
        float end_x = line.text_right;
        float left = end > start ? e.layout.positions[start].x : end_x;
        float right = end_x + size / 2;
        if (!newline) {
          MdPosition last = e.layout.positions[md_prev(d.source.text, end)];
          right = last.x + last.w;
        }
        cui_rect selection = {
          area.x + left, top + (line.h - 16) / 2, right - left, 16};
        ui.draw_rect(selection, (cui_corners){2, 2, 2, 2},
                     md_content_color(e, ui, CUI_COLOR_ACCENT_SUBTLE));
      }
    }
    paint_find_matches(e, ui, area, line, 14);
    paint_review(e, ui, area, line, 14);
    float text_y = top + (line.h - metrics.line_height) / 2;
    for (int at = line.start; at < line.end;) {
      int next = md_next(d.source.text, d.source.length, at);
      if (d.source.text[at] != '\t') {
        cui_color color = d.source.syntax[at] ? syntax : text;
        cui_vec2 position = {area.x + e.layout.positions[at].x, text_y};
        cui_draw_text(ui, CUI_FONT_MONO, size, position, color,
                      d.source.text + at, next - at);
      }
      at = next;
    }
  }
  if (caret_visible(e, ui, lo, hi))
    paint_caret(e, ui, area, layout_caret(e, d.source.cursor, e.source_row()));
}

void MdEditor.source_select(MdEditor e, int anchor, int cursor) {
  e.document.source_select(anchor, cursor);
  e.changed();
  e.request_focus();
}

// Adds or removes delimiters around a selection inside one line, leaving the
// rest of the source as typed. Returns false for a selection it cannot wrap.
static bool source_format_selection(MdEditor e, const char *delimiter,
  int marker) {
  MdDocument d = e.document;
  const char *text = d.source.text;
  int start = d.source.anchor < d.source.cursor ? d.source.anchor
    : d.source.cursor;
  int end = d.source.anchor + d.source.cursor - start, length = end - start;
  if (memchr(text + start, '\n', length)) return false;
  int stars = 0;
  while (start - stars > 0 && text[start - stars - 1] == '*') stars++;
  bool outside = start >= marker && end + marker <= d.source.length &&
    !memcmp(text + start - marker, delimiter, marker) &&
    !memcmp(text + end, delimiter, marker) &&
    (delimiter[0] != '*' || marker == 2 || stars % 2);
  bool inside = !outside && length > 2 * marker &&
    !memcmp(text + start, delimiter, marker) &&
    !memcmp(text + end - marker, delimiter, marker);
  Buffer next = auto Buffer.new();
  int from = start, to = end, selected = start;
  if (outside) {
    from -= marker;
    to += marker;
    selected = from;
  }
  if (!outside && !inside) {
    for (int i = 0; i < marker; i++) next.write_char(delimiter[i]);
    selected = start + marker;
  }
  int body = inside ? start + marker : start;
  int body_end = inside ? end - marker : end;
  for (int i = body; i < body_end; i++) next.write_char(text[i]);
  if (!outside && !inside)
    for (int i = 0; i < marker; i++) next.write_char(delimiter[i]);
  bool backward = d.source.cursor < d.source.anchor;
  if (d.source_replace(from, to, next.content.bytes, next.len(), false)) {
    int last = selected + body_end - body;
    d.source_select(backward ? last : selected, backward ? selected : last);
    e.changed();
  }
  else e.refused = true;
  return true;
}

void MdEditor.source_format(MdEditor e, int mark) {
  MdDocument d = e.document;
  String delimiter = mark == MD_BOLD ? "**" : mark == MD_ITALIC ? "*"
                        : mark == MD_CODE ? "`" : "~~";
  int marker_length = delimiter.len(), raw = d.source.cursor;
  if (d.source.anchor != d.source.cursor) {
    if (!source_format_selection(e, delimiter, marker_length)) {
      d.format(mark);
      e.changed();
    }
    return;
  }
  if (raw >= marker_length && raw + marker_length <= d.source.length &&
      !memcmp(d.source.text + raw - marker_length, delimiter, marker_length) &&
      !memcmp(d.source.text + raw, delimiter, marker_length)) {
    if (d.source_replace(raw - marker_length, raw + marker_length, "",
                         0, false)) e.changed();
    else e.refused = true;
    return;
  }
  int cursor = d.cursor;
  if (d.typing.marks & mark) {
    int start = cursor, end = cursor;
    while (start > 0 && d.content.text[start - 1] != '\n' &&
           (d.content.style[start - 1].marks & mark)) start--;
    while (end < d.content.length && d.content.text[end] != '\n' &&
           (d.content.style[end].marks & mark)) end++;
    MdDocument.format_range(d, start, end, mark);
    e.changed();
    return;
  }
  String pair = %"$delimiter$delimiter";
  int at = d.source.cursor;
  if (MdDocument.source_replace_with_caret(d, at, at, pair, pair.len(),
                                           marker_length, false))
    e.changed();
  else e.refused = true;
}

void MdEditor.source_set_link(MdEditor e, String url) {
  MdDocument d = e.document;
  if (d.source.anchor != d.source.cursor) {
    int start = d.source.anchor < d.source.cursor ? d.source.anchor
      : d.source.cursor;
    int end = d.source.anchor + d.source.cursor - start;
    bool plain = url && !memchr(d.source.text + start, '\n', end - start) &&
                 !memchr(d.source.text + start, '[', end - start) &&
                 !memchr(d.source.text + start, ']', end - start);
    if (!plain) {
      d.set_link(url);
      e.changed();
      return;
    }
    Buffer linked = auto Buffer.new();
    linked.write_char('[');
    for (int i = start; i < end; i++) linked.write_char(d.source.text[i]);
    write_link_destination(linked, url);
    if (d.source_replace(start, end, linked.content.bytes, linked.len(),
                         false)) {
      d.source_select(start + 1, end + 1);
      e.changed();
    }
    else e.refused = true;
    return;
  }
  int cursor = d.cursor;
  int link = cursor < d.content.length ? d.content.style[cursor].link
    : d.typing.link;
  if (link) {
    int start = cursor, end = cursor;
    while (start > 0 && d.content.style[start - 1].link == link) start--;
    while (end < d.content.length && d.content.style[end].link == link) end++;
    d.select(start, end);
    d.set_link(url);
    d.select(cursor, cursor);
    e.changed();
    return;
  }
  if (!url) return;
  Buffer syntax = auto Buffer.new();
  syntax.write_char('[');
  write_link_destination(syntax, url);
  int at = d.source.cursor;
  if (d.source_replace(at, at, syntax.content.bytes, syntax.len(), false)) {
    d.source_select(at + 1, at + 1);
    e.changed();
  }
  else e.refused = true;
}
