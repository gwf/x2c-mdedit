void MdEditor.clear_review(MdEditor e) {
  if (e.review.marks) e.review.marks.clear();
  e.review.revision = e.document.revision;
  e.review.current = 0;
  e.review.open = e.review.accept = e.review.reveal = false;
}

int MdEditor.review_count(MdEditor e) =>
  e.review.revision == e.document.revision && e.review.marks ? e.review.marks.length : 0;

MdReviewMark MdEditor.review_mark(MdEditor e, int item) {
  const MdReviewMark *marks = e.review.marks ? e.review.marks.bytes : NULL;
  return item > 0 && item <= e.review_count() ? marks[item - 1] : (MdReviewMark){0};
}

static void update_ends(Block list, int first) {
  MdReviewMark *marks = list.bytes;
  for (int i = first; i < list.length; i++) {
    marks[i].max_end = i && marks[i-1].max_end > marks[i].end ? marks[i-1].max_end : marks[i].end;
    marks[i].max_finish = i && marks[i-1].max_finish > marks[i].finish ?
      marks[i-1].max_finish : marks[i].finish;
  }
}

bool MdEditor.add_review(MdEditor e, int start, int end, Symbol kind) {
  MdDocument d = e.document;
  if (!kind || start < 0 || end <= start || end > d.source.length ||
      ((unsigned char)d.source.text[start] & 0xc0) == 0x80 ||
      ((unsigned char)d.source.text[end] & 0xc0) == 0x80) return false;
  int left = d.visible_offset(start), right = d.visible_offset(end);
  if (left == right || d.source_offset(left, false) != start ||
      d.source_offset(right, true) != end) return false;
  if (e.review.revision != d.revision) e.clear_review();
  int i = e.review_count();
  MdReviewMark mark = {start, end, left, right, end, right, kind};
  if (!e.review.marks) e.review.marks = Block.new(sizeof(MdReviewMark));
  e.review.marks.push(&mark);
  MdReviewMark *marks = e.review.marks.bytes;
  while (i && marks[i-1].start > start) {
    marks[i] = marks[i-1];
    i--;
  }
  marks[i] = mark;
  if (e.review.current > i) e.review.current++;
  update_ends(e.review.marks, i);
  return true;
}

void MdEditor.dismiss_review(MdEditor e, int item) {
  int count = e.review_count();
  if (item < 1 || item > count) return;
  MdReviewMark *marks = e.review.marks.bytes;
  memmove(marks + item - 1, marks + item, (count - item) * sizeof *marks);
  e.review.marks.pop();
  update_ends(e.review.marks, item - 1);
  if (e.review.current == item) e.review.current = 0;
  else if (e.review.current > item) e.review.current--;
}

static int mark_start(MdEditor e, MdReviewMark mark) =>
  e.source_view ? mark.start : mark.visible;
static int mark_end(MdEditor e, MdReviewMark mark) =>
  e.source_view ? mark.end : mark.finish;

static int first_intersection(MdEditor e, int at) {
  int low = 0, high = e.review_count();
  const MdReviewMark *marks = e.review.marks.bytes;
  while (low < high) {
    int mid = (low + high) / 2;
    if ((e.source_view ? marks[mid].max_end : marks[mid].max_finish) <= at) low = mid + 1;
    else high = mid;
  }
  return low;
}

module cui_rect range_rect(MdEditor e, cui_rect area, MdLine row, float height, int start, int end) {
  const char *text = e.source_view ? e.document.source.text : e.document.content.text;
  float left = e.layout.positions[start].x;
  MdPosition last = e.layout.positions[md_prev(text, end)];
  return (cui_rect){area.x + left, area.y + row.y + (row.h - height) / 2 - 1,
                    last.x + last.w - left, height + 2};
}

static void squiggle(Ui ui, cui_rect box, cui_color ink) {
  cui_vec2 points[65];
  float x = box.x, end = x + box.w, y = box.y + box.h - 1.5f;
  points[0] = (cui_vec2){x, y};
  while (x < end) {
    int n = 1;
    while (n < 65 && x < end) {
      x = fminf(end, x + 1.5f);
      points[n] = (cui_vec2){x, y + (n % 4 == 1 ? 1 : n % 4 == 3 ? -1 : 0)};
      n++;
    }
    cui_draw_polyline(ui, points, n, 1.15f, ink, false);
    points[0] = points[n - 1];
  }
}

module void paint_review(MdEditor e, Ui ui, cui_rect area, MdLine row, float height) {
  int count = e.review_count();
  if (!count || row.start >= row.end) return;
  const MdReviewMark *marks = e.review.marks.bytes;
  for (int i = first_intersection(e, row.start); i < count; i++) {
    int start = mark_start(e, marks[i]), end = mark_end(e, marks[i]);
    if (start >= row.end) break;
    if (end <= row.start) continue;
    cui_rect box = range_rect(e, area, row, height, start < row.start ? row.start : start,
                              end > row.end ? row.end : end);
    cui_color ink = md_content_color(e, ui, marks[i].kind == <spelling> ?
      CUI_COLOR_DANGER : CUI_COLOR_ACCENT);
    if (e.review.open && e.review.current == i + 1)
      ui.draw_rect(box, (cui_corners){3,3,3,3}, cui_alpha(ink, 0.13f));
    squiggle(ui, box, cui_alpha(ink, 0.85f));
  }
}

static void open_review(MdEditor e, int direction) {
  int count = e.review_count();
  if (!count) e.review.current = 0;
  else if (e.review.open && e.review.current)
    e.review.current = 1 + (e.review.current - 1 + direction + count) % count;
  else {
    int at = e.source_view ? e.document.source.cursor : e.document.cursor;
    int i = first_intersection(e, at);
    if (direction < 0 && (i == count || mark_start(e, e.review_mark(i + 1)) >= at)) i--;
    e.review.current = 1 + (i + count) % count;
  }
  e.review.hovered = 0;
  e.review.anchor_at = -1;
  e.review.open = e.review.reveal = true;
}

module bool review_key(MdEditor e, Ui ui, const cui_input_event *event) {
  if (event.kind != CUI_INPUT_KEY || !event.down) return false;
  if (event.key == CUI_KEY_F7 && !(event.mods & ~CUI_MOD_SHIFT)) {
    open_review(e, event.mods ? -1 : 1);
    ui.request_redraw();
    return true;
  }
  if (!e.review.open || event.mods) return false;
  if (event.key == CUI_KEY_ESCAPE) {
    e.review.open = false;
  } else if (event.key == CUI_KEY_ENTER && e.review.current) e.review.accept = true;
  else return false;
  ui.request_redraw();
  return true;
}

module bool review_hit(MdEditor e, cui_vec2 mouse) {
  MdDocument d = e.document;
  if (e.source_view ? d.source.anchor != d.source.cursor : d.anchor != d.cursor) return false;
  int count = e.review_count();
  if (!count || e.layout.revision != e.document.revision || !e.layout.line_count ||
      !point_in_rect(mouse, e.viewport)) return false;
  MdLine row = e.layout.lines[e.hit_row(mouse.y - e.rect.y)];
  float height = e.source_view ? 14 : type_for(e.layout, (MdStyle){.kind=row.kind}).regular.height;
  const MdReviewMark *marks = e.review.marks.bytes;
  for (int i = first_intersection(e, row.start); i < count && row.start < row.end; i++) {
    int start = mark_start(e, marks[i]), end = mark_end(e, marks[i]);
    if (start >= row.end) break;
    if (end <= row.start) continue;
    cui_rect box = range_rect(e, e.rect, row, height, start < row.start ? row.start : start,
                              end > row.end ? row.end : end);
    if (point_in_rect(mouse, box)) {
      e.review.anchor_at = start < row.start ? row.start : start;
      e.review.current = i + 1;
      e.review.open = true;
      return true;
    }
  }
  return false;
}

module int review_target(MdEditor e) {
  int item = e.review.current;
  return e.review.reveal && item && item <= e.review_count() ?
    mark_start(e, e.review_mark(item)) : -1;
}

// CUI places a popover relative to the preceding component. Give the clicked
// line fragment its own anchor in the editor stack, independent of the toolbar.
static void review_anchor(MdEditor e, Ui ui) {
  MdReviewMark mark = e.review_mark(e.review.current);
  int at = e.source_view ? e.document.source.cursor : e.document.cursor;
  if (mark.kind) {
    at = e.review.anchor_at;
    if (at < mark_start(e, mark) || at >= mark_end(e, mark)) at = mark_start(e, mark);
  }
  MdPosition pos = e.layout.positions[at];
  float x = fmaxf(0, e.rect.x + pos.x - e.viewport.x - 12);
  float y = fmaxf(0, e.rect.y + pos.y - e.viewport.y);
  ui.box (width: fill, height: fill, pad_left: x, pad_top: y) {
    ui.canvas("review-anchor", CUI_PX(1), CUI_PX(pos.h), NULL, NULL, 0);
  }
}

static void review_header(MdEditor e, Ui ui, const MdReviewMenu *menu) {
  MdReview *r = &e.review;
  int count = e.review_count();
  bool hint = r.hovered > 0 && r.hovered <= menu.count && r.hovered <= 8;
  String title = hint ? menu.choices[r.hovered-1].label : menu.title;
  ui.row (width: fill, align: center, pad_left: 10, gap: 1) {
    ui.text(title, width: fill, font: medium, color: text_secondary,
            size: ui.theme_get().text_sm, nowrap: true);
    if (count > 1 && !hint) {
      if (md_tool(ui, CUI_ICON_CHEVRON_UP, "Previous suggestion", false, false))
        open_review(e, -1);
      if (md_tool(ui, CUI_ICON_CHEVRON_DOWN, "Next suggestion", false, false))
        open_review(e, 1);
    }
    if (md_tool(ui, CUI_ICON_X, "Close review", false, false)) r.open = false;
  }
}

static void review_choices(MdEditor e, Ui ui, const MdReviewMenu *menu, MdReviewChoice *choice) {
  MdReview *r = &e.review;
  bool icons = false;
  int hovered = 0;
  if (menu.detail) ui.box (width: fill, pad_left: 10, pad_right: 10, pad_bottom: 6) {
    ui.text(menu.detail, width: fill, color: text_secondary, size: ui.theme_get().text_sm);
  }
  for (int i = 0; i < menu.count && i < 8; i++) {
    const MdReviewChoice *option = &menu.choices[i];
    if (option.icon) { icons = true; continue; }
    bool apply = option.action == <apply>;
    if (i && !apply && menu.choices[i-1].action == <apply>) ui.separator();
    cui_push_id_int(ui, i);
    bool pressed = ui.menu_item(option.label, shortcut: !i && apply ? "Enter" : NULL,
      font: !i && apply ? CUI_FONT_MEDIUM : CUI_FONT_BODY, disabled: apply && e.read_only);
    if (!i) r.first_choice = ui.get_rect(ui.make_id(option.label));
    cui_pop_id(ui);
    if (pressed || (!i && r.accept && apply && !e.read_only)) *choice = *option;
  }
  if (icons) {
    ui.separator();
    ui.row (width: fill, align: center, pad_top: 3, pad_left: 3, pad_right: 3, gap: 4) {
      for (int i = 0; i < menu.count && i < 8; i++) {
        const MdReviewChoice *option = &menu.choices[i];
        if (!option.icon) continue;
        if (option.toggle && i && !menu.choices[i-1].toggle) {
          ui.spacer();
          ui.box (width: 1, height: 16, bg: border) { }
          ui.spacer();
        }
        cui_push_id_int(ui, i);
        if (md_tool(ui, option.icon, option.label, option.selected, false)) *choice = *option;
        if (ui.last_hovered()) hovered = i + 1;
        cui_pop_id(ui);
      }
    }
  }
  if (r.hovered != hovered) {
    r.hovered = hovered;
    ui.request_redraw();
  }
}

module void draw_review(MdEditor e, Ui ui, const MdReviewMenu *menu, MdReviewChoice *choice) {
  MdReview *r = &e.review;
  if (!r.open || !menu) {
    ui.popover_close("review-menu");
  } else {
    review_anchor(e, ui);
    if (!r.presented) ui.popover_open("review-menu");
    ui.popover ("review-menu", placement: bottom_start, width: 220, pad: 6, gap: 2) {
      if (menu.title && menu.item == r.current) {
        review_header(e, ui, menu);
        if (menu.item == r.current) review_choices(e, ui, menu, choice);
        else ui.request_redraw();
      }
    }
    r.panel = ui.get_rect(ui.make_id("review-menu"));
    r.open = r.open && !choice.action && cui_popover_is_open(ui, "review-menu");
    if (!r.open) ui.popover_close("review-menu");
  }
  if (!r.open) {
    r.hovered = 0;
    if (!e.disabled) e.restore_focus();
  }
  r.accept = false;
  r.presented = r.open;
}

// A caller can tokenize in the visible text without learning Markdown syntax.
bool MdDocument.prose_run(MdDocument d, int start, int end) {
  if (start < 0 || start >= end || end > d.content.length) return false;
  for (int i = start; i < end; i++) {
    MdStyle style = d.content.style[i];
    if (style.kind == MD_RAW || style.kind == MD_FENCE || style.kind == MD_RULE ||
        (style.marks & MD_CODE) || d.content.text[i] == '\n') return false;
  }
  return true;
}
