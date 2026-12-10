// Incremental search follows the active view's bytes. Search highlights do not
// change the editor's selection until the user dismisses Find from its controls.

static const char *find_bytes(MdEditor e) =>
  e.source_view ? e.document.source.text : e.document.content.text;

static int find_lower_bound(Block matches, int at) {
  const int *starts = matches.bytes;
  int first = 0, last = matches.length;
  while (first < last) {
    int middle = first + (last - first) / 2;
    if (starts[middle] < at) first = middle + 1;
    else last = middle;
  }
  return first;
}

module int find_match_start(const MdFindBar *bar) {
  const int *starts = bar->matches.bytes;
  return starts[bar->current];
}

module void open_find(MdEditor e) {
  MdFindBar *bar = &e.find_bar;
  if (!bar->open) {
    bar->open = true;
    bar->query.buffer[0] = 0;
    bar->searched[0] = 0;
    bar->matches.clear();
    bar->current = -1;
    bar->length = 0;
    bar->origin = e.source_view ? e.document.source.cursor : e.document.cursor;
  }
  // CUI autofocus applies on the field's first submission. A new id scopes it
  // to an explicit Find request and lets a pointer click move focus elsewhere.
  bar->field_epoch++;
  e.focus = false;
}

static char find_ascii_lower(unsigned char byte) =>
  byte >= 'A' && byte <= 'Z' ? byte + ('a' - 'A') : byte;

static void collect_find_matches(MdEditor e, const char *query) {
  MdFindBar *bar = &e.find_bar;
  const char *text = find_bytes(e);
  int size = e.source_view ? e.document.source.length : e.document.content.length;
  if (!text || !bar->length || bar->length > size) return;

  char folded_query[MD_FIND_QUERY_CAP];
  char *folded_text = NULL;
  const char *haystack = text;
  if (!bar->match_case) {
    // Fold ASCII only, as the CUI code editor does. Match offsets still point
    // into the original UTF-8 bytes in either view.
    folded_text = xmalloc(size + 1);
    for (int i = 0; i < size; i++) folded_text[i] = find_ascii_lower(text[i]);
    folded_text[size] = 0;
    for (int i = 0; i < bar->length; i++) folded_query[i] = find_ascii_lower(query[i]);
    folded_query[bar->length] = 0;
    haystack = folded_text;
    query = folded_query;
  }
  defer xfree(folded_text);
  const char *next = haystack;
  while ((next = strstr(next, query))) {
    int at = next - haystack, end = at + bar->length;
    if (bar->whole_word &&
        ((at > 0 && word_byte(text[at - 1])) || (end < size && word_byte(text[end])))) {
      next++;
      continue;
    }
    bar->matches.push(&at);
    next += bar->length;
  }
}

module void refresh_find(MdEditor e) {
  MdFindBar *bar = &e.find_bar;
  const char *query = bar->query.buffer;
  bool new_query = strcmp(bar->searched, query) != 0;
  bool new_view = bar->source != e.source_view;
  bool new_filters = bar->filters_changed;
  if (!new_query && !new_view && !new_filters && bar->revision == e.document.revision)
    return;
  bar->filters_changed = false;
  strcpy(bar->searched, query);
  bar->source = e.source_view;
  bar->revision = e.document.revision;
  bar->length = strlen(query);
  bar->matches.clear();
  bar->current = -1;
  collect_find_matches(e, query);
  int count = bar->matches.length;
  if (count) {
    int current = find_lower_bound(bar->matches, bar->origin);
    bar->current = current < count ? current : 0;
  }
  bar->reveal = count && (new_query || new_view || new_filters);
}

module void map_find_origin(MdEditor e, bool source) {
  refresh_find(e);
  int at = e.find_bar.current >= 0 ? find_match_start(&e.find_bar)
    : e.source_view ? e.document.source.cursor : e.document.cursor;
  e.find_bar.origin = source ? e.document.source_offset(at, false)
                             : e.document.visible_offset(at);
}

static void step_find(MdEditor e, int direction) {
  refresh_find(e);
  MdFindBar *bar = &e.find_bar;
  int count = bar->matches.length;
  if (!count) return;
  bar->current = (bar->current + count + direction) % count;
  bar->origin = find_match_start(bar);
  bar->reveal = true;
}

module void close_find(MdEditor e, Ui ui, bool take_match) {
  refresh_find(e);
  MdFindBar *bar = &e.find_bar;
  if (take_match && bar->current >= 0) {
    int start = find_match_start(bar);
    select_document(e, start, start + bar->length);
    e.changed();
  }
  bar->open = bar->reveal = false;
  e.restore_focus();
  ui.request_redraw();
}

module bool find_event(MdEditor e, Ui ui, const cui_input_event *event) {
  MdFindBar *bar = &e.find_bar;
  cui_id focus = ui.focused_id();
  bool field = focus && focus == bar->field_id;
  bool in_bar = focus && (field || focus == bar->case_id || focus == bar->word_id ||
    focus == bar->previous_id || focus == bar->next_id || focus == bar->close_id);
  if (!in_bar && !e.input_owned) return false;
  if (event.kind == CUI_INPUT_TEXT)
    return in_bar && shortcut_text(ui, event.text);
  if (event.kind != CUI_INPUT_KEY || !event.down) return false;
  int mods = event.mods & ~CUI_MOD_SHIFT;
  bool shifted = event.mods & CUI_MOD_SHIFT;
  if (!event.mods && event.key == CUI_KEY_ESCAPE) {
    close_find(e, ui, in_bar);
    return true;
  }
  bool primary = mods == CUI_MOD_PRIMARY || mods == CUI_MOD_SUPER;
  if ((field && !mods && event.key == CUI_KEY_ENTER) ||
      (primary && event.key == CUI_KEY_G)) {
    step_find(e, shifted ? -1 : 1);
    return true;
  }
  if (in_bar && primary && !shifted && event.key == CUI_KEY_F) {
    if (field) step_find(e, 1);
    else open_find(e);
    return true;
  }
  return false;
}

// A host without a toolbar gets Find as a bar at the bottom.
module void draw_find_bar(MdEditor e, Ui ui) {
  ui.column (width: fill, height: fill, justify: end) {
    ui.column (width: fill, height: MD_FIND_HEIGHT, bg: surface, gap: 0) {
      ui.box (width: fill, height: 1, bg: border_subtle) { }
      ui.row (width: CUI_PX(fminf(e.layout.width, 500)), height: MD_FIND_HEIGHT - 1,
              pad_left: 8, pad_right: 8, gap: 3, align: center)
        draw_find_controls(e, ui, true);
    }
  }
}

static const float MD_FIND_FIELD_MIN = 96, MD_FIND_FIELD_MAX = 280;

// The query field and its controls, for the toolbar row or the bottom bar.
module void draw_find_controls(MdEditor e, Ui ui, bool close_button) {
  MdFindBar *bar = &e.find_bar;
  cui_theme *theme = ui.theme_get();
  ui.id ("find") {
    // The field fills a narrow row but stops at a readable width.
    cui_push_id_int(ui, bar->field_epoch);
    ui.box (width: fill, max_width: MD_FIND_FIELD_MAX, min_width: MD_FIND_FIELD_MIN)
      ui.input("query", bar->query, width: fill, size: sm, placeholder: "Find",
               autofocus: true, disabled: e.disabled);
    bar->field_id = ui.last_id();
    cui_pop_id(ui);

    bool match_case = ui.button("Aa", variant: ghost, size: sm,
      tooltip: "Match case", selected: bar->match_case, disabled: e.disabled);
    bar->case_id = ui.last_id();
    bool whole_word = ui.button("Word", variant: ghost, size: sm,
      tooltip: "Whole word", selected: bar->whole_word, disabled: e.disabled);
    bar->word_id = ui.last_id();
    if (match_case || whole_word) {
      if (bar->current >= 0) bar->origin = find_match_start(bar);
      if (match_case) bar->match_case = !bar->match_case;
      if (whole_word) bar->whole_word = !bar->whole_word;
      bar->filters_changed = true;
    }
    refresh_find(e);
    int count = bar->matches.length;
    bool inactive = e.disabled || !count;
    bool previous = md_tool(ui, CUI_ICON_CHEVRON_UP, "Previous match", false, inactive);
    bar->previous_id = ui.last_id();
    bool next = md_tool(ui, CUI_ICON_CHEVRON_DOWN, "Next match", false, inactive);
    bar->next_id = ui.last_id();
    // The count follows the arrows, so its width never moves them.
    if (bar->length) {
      String label = String.format("%d/%d", count ? bar->current + 1 : 0, count);
      float size = theme.text_sm * theme.font_scale;
      float width = fmaxf(ui.measure_text(CUI_FONT_MONO, size, "999/999", -1).width,
                          ui.measure_text(CUI_FONT_MONO, size, label, -1).width);
      ui.box (width: CUI_PX(ceilf(width) + 2))
        ui.text(label, width: fill, font: mono, size: theme.text_sm,
                color: text_secondary, nowrap: true);
    }
    bool close = close_button &&
      md_tool(ui, CUI_ICON_X, "Close Find", false, e.disabled);
    bar->close_id = close_button ? ui.last_id() : 0;
    if (previous || next) step_find(e, previous ? -1 : 1);
    if (close) close_find(e, ui, true);
  }
}

module void paint_find_matches(MdEditor e, Ui ui, cui_rect area, MdLine row, float height) {
  MdFindBar *bar = &e.find_bar;
  if (!bar->open || !bar->matches.length || row.start >= row.end) return;
  const char *text = find_bytes(e);
  const int *starts = bar->matches.bytes;
  int first = find_lower_bound(bar->matches, row.start - bar->length + 1);
  cui_color accent = md_content_color(e, ui, CUI_COLOR_ACCENT);
  for (int i = first; i < bar->matches.length && starts[i] < row.end; i++) {
    int start = starts[i] > row.start ? starts[i] : row.start;
    int end = starts[i] + bar->length < row.end ? starts[i] + bar->length : row.end;
    float left = e.layout.positions[start].x;
    MdPosition last = e.layout.positions[md_prev(text, end)];
    cui_rect mark = {area.x + left, area.y + row.y + (row.h - height) / 2 - 1,
      last.x + last.w - left, height + 2};
    ui.draw_rect(mark, (cui_corners){2, 2, 2, 2},
                 cui_alpha(accent, i == bar->current ? 0.48f : 0.23f));
  }
}
