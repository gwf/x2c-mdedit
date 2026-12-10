/* Shared CUI rich text component. Compiled after CUI's Markdown and textedit
 * units so the component uses their layout, painter and editing primitives. */
#include "cui_richtext.h"

typedef struct { int offset, row; cui_rect rect; } rich_stop;
typedef struct { cui_rich_row pub; int first, count; } rich_row;
typedef struct {
    cui_edit_state edit;
    rich_stop *stops;
    rich_row *rows;
    int stop_count, row_count, capacity, affinity, cursor;
    int drag_unit, drag_start, drag_end;
    float total, width;
    cui_rect area;
    bool ready, reveal, read_only;
} rich_state;
typedef struct {
    md_paint paint;
    rich_state *state;
    int first_row, nrows, first_stop, nstops;
    int anchor, cursor, affinity;
    bool focused;
    cui_rich_style block;
} rich_paint;

static void rich_free(cui_ctx *ui, void *ptr) {
    rich_state *s = ptr;
    cui__free(ui, s->stops); cui__free(ui, s->rows);
}
static rich_state *rich_get(cui_ctx *ui, const char *id) {
    return cui_state(ui, cui_make_id(ui, id) ^ 0x71C4ED17u, sizeof(rich_state));
}
static void rich_capacity(cui_ctx *ui, rich_state *s, int length) {
    if (s->capacity >= length + 2) return;
    int cap = CUI_MAX(length + 2, CUI_MAX(128, s->capacity * 2));
    cui__free(ui, s->stops); cui__free(ui, s->rows);
    s->stops = cui__alloc(ui, sizeof(rich_stop) * (size_t)cap * 4);
    s->rows = cui__alloc(ui, sizeof(rich_row) * (size_t)cap);
    s->capacity = cap;
}
static int rich_stop_at(rich_state *s, int offset, int affinity) {
    int found = -1;
    for (int i = 0; i < s->stop_count; i++) if (s->stops[i].offset == offset) {
        found = i;
        if (s->stops[i].row == affinity) return i;
    }
    return found;
}
static int rich_row_of(rich_state *s, int offset) {
    int k = rich_stop_at(s, offset, s->affinity);
    return k < 0 ? 0 : s->stops[k].row;
}
static int rich_hit_row(rich_state *s, int row, float x) {
    row = CUI_CLAMP(row, 0, s->row_count - 1);
    rich_row *r = &s->rows[row];
    int best = r->first;
    float distance = 1e30f;
    for (int i = r->first; i < r->first + r->count; i++) {
        float d = fabsf(s->stops[i].rect.x - x);
        if (d < distance) { distance = d; best = i; }
    }
    return s->stops[best].offset;
}
static int rich_hit(rich_state *s, float x, float y, int *row) {
    int best = 0; float distance = 1e30f;
    for (int i = 0; i < s->row_count; i++) {
        cui_rect r = s->rows[i].pub.rect;
        float d = y < r.y ? r.y - y : y > r.y + r.h ? y - r.y - r.h : 0;
        if (d < distance) { distance = d; best = i; }
    }
    *row = best;
    return rich_hit_row(s, best, x);
}
static int rich_start(const char *text, int p) { while (p > 0 && text[p - 1] != '\n') p--; return p; }
static int rich_end(const char *text, int length, int p) { while (p < length && text[p] != '\n') p++; return p; }
static void rich_typing(cui_rich_document *d) {
    int p = CUI_MIN(d->anchor, d->cursor);
    if (p > 0 && d->text[p - 1] != '\n') p = cui__utf8_prev(d->text, p);
    d->typing = d->style[p];
}
void cui_rich_editor_select(cui_rich_document *d, int anchor, int cursor) {
    d->anchor = CUI_CLAMP(anchor, 0, d->length);
    d->cursor = CUI_CLAMP(cursor, 0, d->length);
    while (d->anchor > 0 && ((unsigned char)d->text[d->anchor] & 0xc0) == 0x80) d->anchor--;
    while (d->cursor > 0 && ((unsigned char)d->text[d->cursor] & 0xc0) == 0x80) d->cursor--;
    rich_typing(d);
}
void cui_rich_editor_focus(cui_ctx *ui, const char *id) {
    ui->focus = cui_make_id(ui, id);
    rich_get(ui, id)->reveal = true;
    ui->caret_time = ui->time;
}
bool cui_rich_editor_geometry(cui_ctx *ui, const char *id, int offset, cui_rect *rect) {
    rich_state *s = rich_get(ui, id);
    int k = rich_stop_at(s, offset, offset == s->cursor ? s->affinity : -1);
    if (!s->ready || k < 0) return false;
    if (rect) *rect = s->stops[k].rect;
    return true;
}
int cui_rich_editor_row_count(cui_ctx *ui, const char *id) { return rich_get(ui, id)->row_count; }
bool cui_rich_editor_row_at(cui_ctx *ui, const char *id, int index, cui_rich_row *row) {
    rich_state *s = rich_get(ui, id);
    if (!s->ready || index < 0 || index >= s->row_count) return false;
    if (row) *row = s->rows[index].pub;
    return true;
}

/* A single splice updates characters and their attributes together. The host
 * owns one transaction history, including commands and multi-block changes. */
static bool rich_replace(cui_ctx *ui, cui_rich_document *d, int a, int b,
                         const char *text, int length, cui_rich_editor_result *out) {
    int kept = 0;
    for (int i = 0; i < length; i++) if (text[i] != '\r') kept++;
    if ((size_t)(d->length - (b - a) + kept) >= d->capacity) { out->refused = true; return false; }
    if (a == b && kept == 0) return false;
    /* Clipboard contents may alias a host buffer; capture them before callbacks. */
    char *copy = cui__frame_strdup(ui, text ? text : "", length);
    int kind = a == b ? 1 : kept == 0 ? 2 : 3;
    if (d->before_edit) d->before_edit(d->user, kind);
    int tail = d->length - b + 1;
    memmove(d->style + a + kept, d->style + b, sizeof(cui_rich_style) * (size_t)tail);
    for (int i = 0; i < kept; i++) d->style[a + i] = d->typing;
    cui__edit_delete(d->text, &d->length, a, b);
    int inserted = cui__edit_insert(d->text, &d->length, d->capacity, a, copy, length);
    d->cursor = d->anchor = a + inserted;
    if (d->length == 0) d->style[0] = d->typing;
    if (d->after_edit) d->after_edit(d->user, a, b - a, inserted);
    out->changed = true;
    return true;
}
static bool rich_replace_selection(cui_ctx *ui, cui_rich_document *d, const char *text, int length, cui_rich_editor_result *out) {
    return rich_replace(ui, d, CUI_MIN(d->anchor, d->cursor), CUI_MAX(d->anchor, d->cursor), text, length, out);
}
static void rich_move(cui_rich_document *d, int p, bool shift) {
    d->cursor = CUI_CLAMP(p, 0, d->length);
    if (!shift) d->anchor = d->cursor;
}

static void rich_input(cui_ctx *ui, cui_id id, rich_state *s, cui_rich_document *d,
                       cui_interact r, bool ro, cui_rich_editor_result *out) {
    bool focused = ui->focus == id;
    out->focused = focused;
    if (!focused) { s->edit.selecting = false; return; }
    ui->edit = &s->edit;
    int old_anchor = d->anchor, old_cursor = d->cursor;
    bool shift = (ui->mods & CUI_MOD_SHIFT) != 0;
    bool primary = (ui->mods & CUI_MOD_PRIMARY) != 0;
#if defined(__APPLE__)
    bool word = (ui->mods & CUI_MOD_ALT) != 0;
    bool line = (ui->mods & CUI_MOD_SUPER) != 0;
#else
    bool word = (ui->mods & CUI_MOD_CTRL) != 0;
    bool line = false;
#endif
    if (s->ready && r.active && (ui->mdown[0] || ui->mpressed[0])) {
        int row;
        int p = rich_hit(s, ui->mx, ui->my, &row);
        if (ui->mpressed[0]) {
            if (ui->click_count >= 3) {
                d->anchor = rich_start(d->text, p); d->cursor = rich_end(d->text, d->length, p);
                s->drag_unit = 3;
            } else if (ui->click_count == 2) {
                d->anchor = cui__edit_word_left(d->text, p + (p < d->length && cui__edit_is_word((unsigned char)d->text[p]) ? 1 : 0));
                d->cursor = cui__edit_word_right(d->text, d->length, p);
                s->drag_unit = 2;
            } else { rich_move(d, p, shift); s->drag_unit = 1; }
            s->drag_start = CUI_MIN(d->anchor, d->cursor); s->drag_end = CUI_MAX(d->anchor, d->cursor);
            s->edit.selecting = true;
        } else if (s->edit.selecting) {
            if (s->drag_unit == 1) d->cursor = p;
            else if (p < s->drag_start) {
                d->anchor = s->drag_end;
                d->cursor = s->drag_unit == 3 ? rich_start(d->text, p) : cui__edit_word_left(d->text, p + (p < d->length && cui__edit_is_word((unsigned char)d->text[p]) ? 1 : 0));
            } else {
                d->anchor = s->drag_start;
                d->cursor = s->drag_unit == 3 ? rich_end(d->text, d->length, p) : cui__edit_word_right(d->text, d->length, p);
            }
            if (ui->my < s->area.y || ui->my > s->area.y + s->area.h) {
                float step = ui->my < s->area.y ? -8 : 8;
                s->edit.scroll_y = CUI_CLAMP(s->edit.scroll_y + step, 0, CUI_MAX(0, s->total - s->area.h));
                ui->animating = true;
            }
        }
        s->affinity = row; s->edit.preferred_x = -1;
    }
    if (!ui->mdown[0]) s->edit.selecting = false;
    bool horizontal = false, vertical = false;
    for (int key = CUI_KEY_LEFT; key <= CUI_KEY_RIGHT; key++) {
        for (int rep = ui->kpressed[key]; rep > 0; rep--) {
            bool left = key == CUI_KEY_LEFT;
            int p = d->cursor;
            if (!shift && d->anchor != p && !word && !line) p = left ? CUI_MIN(p, d->anchor) : CUI_MAX(p, d->anchor);
            else if (line && s->ready) {
                int row = rich_row_of(s, p); p = left ? s->rows[row].pub.start : s->rows[row].pub.end; s->affinity = row;
            } else if (word) p = left ? cui__edit_word_left(d->text, p) : cui__edit_word_right(d->text, d->length, p);
            else p = left ? cui__utf8_prev(d->text, p) : cui__utf8_next(d->text, d->length, p);
            rich_move(d, p, shift); horizontal = true;
            if (!line) s->affinity = -1;
        }
    }
    if (s->ready) for (int key = CUI_KEY_UP; key <= CUI_KEY_DOWN; key++) {
        for (int rep = ui->kpressed[key]; rep > 0; rep--) {
            int cur = rich_stop_at(s, d->cursor, s->affinity);
            if (cur < 0) continue;
            int row = s->stops[cur].row;
            float x = s->edit.preferred_x >= 0 ? s->edit.preferred_x : s->stops[cur].rect.x;
            int target = row + (key == CUI_KEY_UP ? -1 : 1);
            int p = line ? (key == CUI_KEY_UP ? 0 : d->length) : target < 0 ? 0 : target >= s->row_count ? d->length : rich_hit_row(s, target, x);
            if (line) target = key == CUI_KEY_UP ? 0 : s->row_count - 1;
            rich_move(d, p, shift); s->affinity = CUI_CLAMP(target, 0, s->row_count - 1);
            s->edit.preferred_x = x; vertical = true;
        }
    }
    if (ui->kpressed[CUI_KEY_HOME] || ui->kpressed[CUI_KEY_END]) {
        bool home = ui->kpressed[CUI_KEY_HOME] != 0;
        int row = s->ready ? rich_row_of(s, d->cursor) : 0;
        int p = primary || !s->ready ? (home ? 0 : d->length) : (home ? s->rows[row].pub.start : s->rows[row].pub.end);
        rich_move(d, p, shift); s->affinity = primary ? -1 : row; horizontal = true;
    }
    if (s->ready && (ui->kpressed[CUI_KEY_PAGE_UP] || ui->kpressed[CUI_KEY_PAGE_DOWN])) {
        int cur = rich_stop_at(s, d->cursor, s->affinity);
        if (cur >= 0) {
            float x = s->edit.preferred_x >= 0 ? s->edit.preferred_x : s->stops[cur].rect.x;
            float y = s->stops[cur].rect.y + (ui->kpressed[CUI_KEY_PAGE_UP] ? -s->area.h : s->area.h);
            int row, p = rich_hit(s, x, y, &row);
            rich_move(d, p, shift); s->affinity = row; s->edit.preferred_x = x; vertical = true;
        }
    }
    if (primary && ui->kpressed[CUI_KEY_A]) { d->anchor = 0; d->cursor = d->length; horizontal = true; s->affinity = -1; }
    if (horizontal) s->edit.preferred_x = -1;
    if (d->anchor != old_anchor || d->cursor != old_cursor) rich_typing(d);
    int a = CUI_MIN(d->anchor, d->cursor), b = CUI_MAX(d->anchor, d->cursor);
    if (primary && (ui->kpressed[CUI_KEY_C] || ui->kpressed[CUI_KEY_X]) && b > a) {
        if (ui->platform.set_clipboard) ui->platform.set_clipboard(ui->platform.user, cui__frame_strdup(ui, d->text + a, b - a));
        if (!ro && ui->kpressed[CUI_KEY_X]) rich_replace(ui, d, a, b, "", 0, out);
    }
    if (!ro && primary && ui->kpressed[CUI_KEY_V] && ui->platform.get_clipboard) {
        const char *clip = ui->platform.get_clipboard(ui->platform.user);
        if (clip && *clip) rich_replace_selection(ui, d, clip, (int)strlen(clip), out);
    }
    bool undo = primary && ui->kpressed[CUI_KEY_Z] && !shift;
    bool redo = primary && ((ui->kpressed[CUI_KEY_Z] && shift) || ui->kpressed[CUI_KEY_Y]);
    if (!ro && (undo || redo) && d->undo && d->undo(d->user, redo)) out->changed = true;
    if (!ro && !undo && !redo) {
        for (int key = CUI_KEY_BACKSPACE; key <= CUI_KEY_DELETE; key++) for (int rep = ui->kpressed[key]; rep > 0; rep--) {
            if (key == CUI_KEY_BACKSPACE && !word && !line && d->command && d->command(d->user, key, ui->mods)) { out->changed = true; continue; }
            a = CUI_MIN(d->anchor, d->cursor); b = CUI_MAX(d->anchor, d->cursor);
            if (a == b) {
                if (key == CUI_KEY_BACKSPACE) a = word ? cui__edit_word_left(d->text, a) : line ? rich_start(d->text, a) : cui__utf8_prev(d->text, a);
                else b = word ? cui__edit_word_right(d->text, d->length, b) : cui__utf8_next(d->text, d->length, b);
            }
            rich_replace(ui, d, a, b, "", 0, out);
        }
        if (ui->kpressed[CUI_KEY_ENTER] && !primary) {
            if (d->command && d->command(d->user, CUI_KEY_ENTER, ui->mods)) out->changed = true;
            else rich_replace_selection(ui, d, "\n", 1, out);
        }
        if (ui->kpressed[CUI_KEY_TAB] && d->command && d->command(d->user, CUI_KEY_TAB, ui->mods)) {
            out->changed = true; ui->kpressed[CUI_KEY_TAB] = 0;
        }
        if (ui->text_in_len > 0 && !(primary && !(ui->mods & CUI_MOD_ALT))) rich_replace_selection(ui, d, ui->text_in, ui->text_in_len, out);
    }
    if (ui->kpressed[CUI_KEY_ESCAPE]) { if (d->anchor != d->cursor) d->anchor = d->cursor; else ui->focus = 0; }
    out->selection_changed = d->anchor != old_anchor || d->cursor != old_cursor;
    if (out->changed || out->selection_changed || horizontal || vertical) {
        ui->caret_time = ui->time; s->reveal = true;
        if (out->changed) { s->affinity = -1; s->edit.preferred_x = -1; }
    }
    s->cursor = d->cursor;
}

static uint8_t rich_marks(cui_rich_style s) {
    return ((s.marks & CUI_RICH_BOLD) ? MS_STRONG : 0) | ((s.marks & CUI_RICH_ITALIC) ? MS_EM : 0)
        | ((s.marks & CUI_RICH_CODE) ? MS_CODE : 0) | ((s.marks & CUI_RICH_STRIKE) ? MS_STRIKE : 0);
}
static md_font rich_font(md_ctx *c, int kind) {
    if (kind >= CUI_RICH_H1 && kind <= CUI_RICH_H6) {
        cui_theme *t = &c->ui->theme;
        float size = (kind == 1 ? t->heading[1] : kind == 2 ? t->heading[2] : kind == 3 ? t->heading[3] : kind == 4 ? t->text_lg : t->text_body) * c->body / t->text_body;
        cui_font font = size >= 26 ? CUI_FONT_DISPLAY : CUI_FONT_MEDIUM;
        return md_make_font(c, size, font, font, size >= 26 ? 1.2f : 1.35f);
    }
    if (kind == CUI_RICH_FENCE || kind == CUI_RICH_RAW) return md_make_font(c, c->body, CUI_FONT_MONO, CUI_FONT_MONO, 1.6f);
    return md_body(c);
}
static void rich_paint_block(cui_ctx *ui, cui_node *node, void *data) {
    rich_paint *p = data; rich_state *s = p->state;
    bool unshaped = ui->text_unshaped; ui->text_unshaped = true;
    for (int i = p->first_stop; i < p->first_stop + p->nstops; i++) {
        s->stops[i].rect.x += node->rect.x; s->stops[i].rect.y += node->rect.y;
    }
    for (int i = p->first_row; i < p->first_row + p->nrows; i++) {
        rich_row *r = &s->rows[i];
        r->pub.rect.x += node->rect.x; r->pub.rect.y += node->rect.y;
        int a = CUI_MAX(CUI_MIN(p->anchor, p->cursor), r->pub.start);
        int b = CUI_MIN(CUI_MAX(p->anchor, p->cursor), r->pub.end);
        bool newline = CUI_MAX(p->anchor, p->cursor) > r->pub.end;
        if (b > a || (newline && a <= r->pub.end)) {
            int sa = rich_stop_at(s, a, i), sb = rich_stop_at(s, CUI_MAX(a, b), i);
            if (sa >= 0 && sb >= 0) {
                cui_rect rect = s->stops[sa].rect;
                rect.w = CUI_MAX(1.0f, s->stops[sb].rect.x - rect.x + (newline ? 4 : 0));
                cui_draw_rect(ui, rect, CUI_CORNERS(2), cui_alpha(CUI_C(ui, ACCENT), p->focused ? 0.28f : 0.15f));
            }
        }
    }
    md_paint_inline(ui, node, &p->paint);
    if (p->focused && ui->platform.set_text_input_rect) {
        int k = rich_stop_at(s, p->cursor, p->affinity);
        if (k >= p->first_stop && k < p->first_stop + p->nstops)
            ui->platform.set_text_input_rect(ui->platform.user, s->stops[k].rect);
    }
    if (p->focused && p->anchor == p->cursor) {
        int k = rich_stop_at(s, p->cursor, p->affinity);
        if (k >= p->first_stop && k < p->first_stop + p->nstops &&
            (ui->time - ui->caret_time < 0.5 || fmod(ui->time - ui->caret_time, 1.06) < 0.53)) {
            cui_rect rect = s->stops[k].rect; rect.w = 1.5f;
            cui_draw_rect(ui, rect, CUI_CORNERS(0), CUI_C(ui, FOREGROUND));
        }
    }
    s->ready = true;
    ui->text_unshaped = unshaped;
}
static void rich_paint_root(cui_ctx *ui, cui_node *node, void *data) {
    rich_state *s = data; s->area = node->rect;
    if (fabsf(node->rect.w - s->width) > 0.5f) ui->animating = true;
}

cui_rich_editor_result cui_rich_editor_ex(cui_ctx *ui, const char *id_str, cui_rich_document *d, const cui_rich_editor_opts *opts) {
    cui_rich_editor_result result; memset(&result, 0, sizeof result);
    cui_rich_editor_opts defaults; memset(&defaults, 0, sizeof defaults);
    if (!opts) opts = &defaults;
    if (!d || !d->text || !d->style || d->capacity < 1) return result;
    if (!id_str) id_str = "rich_editor";
    cui_id id = cui_make_id(ui, id_str);
    rich_state *s = rich_get(ui, id_str);
    if (!s->edit.init) {
        s->edit.init = true; s->edit.preferred_x = -1; s->affinity = -1;
        cui__state_set_dtor(ui, id ^ 0x71C4ED17u, rich_free);
    }
    d->length = (int)strlen(d->text);
    d->anchor = CUI_CLAMP(d->anchor, 0, d->length); d->cursor = CUI_CLAMP(d->cursor, 0, d->length);
    cui_interact interact = cui__interact(ui, id, CUI_IF_FOCUSABLE | CUI_IF_TEXT | CUI_IF_DRAG);
    if (interact.hovered) cui__set_cursor(ui, CUI_CURSOR_TEXT);
    cui_scroll_state *scroll = cui_state(ui, id, sizeof(cui_scroll_state));
    float original_scroll = scroll->y;
    s->edit.scroll_y = scroll->y;
    s->read_only = opts->read_only || cui_is_disabled(ui);
    rich_input(ui, id, s, d, interact, s->read_only, &result);
    if (s->ready && s->reveal) {
        int k = rich_stop_at(s, d->cursor, s->affinity);
        if (k >= 0) {
            cui_rect cr = s->stops[k].rect;
            if (cr.y < s->area.y + 8) s->edit.scroll_y -= s->area.y + 8 - cr.y;
            if (cr.y + cr.h > s->area.y + s->area.h - 8) s->edit.scroll_y += cr.y + cr.h - s->area.y - s->area.h + 8;
            if (ui->platform.set_text_input_rect) ui->platform.set_text_input_rect(ui->platform.user, cr);
        }
        s->reveal = result.changed;
    }
    s->edit.scroll_y = CUI_CLAMP(s->edit.scroll_y, 0, CUI_MAX(0, s->total - s->area.h));
    if (fabsf(s->edit.scroll_y - original_scroll) > 0.01f) {
        scroll->y = scroll->ty = s->edit.scroll_y;
        scroll->last_activity = ui->time;
    }
    if (s->reveal || result.changed) ui->animating = true;
    rich_capacity(ui, s, d->length);
    bool unshaped = ui->text_unshaped; ui->text_unshaped = true;
    float W = opts->width.kind == CUI_SIZE_FIXED ? opts->width.value : s->area.w > 0 ? s->area.w : CUI_MIN(ui->vw, 640);
    s->width = W; s->stop_count = s->row_count = 0;
    cui_scroll_opts viewport; memset(&viewport, 0, sizeof viewport);
    viewport.id = id_str; viewport.width = opts->width.kind ? opts->width : CUI_FILL;
    viewport.height = opts->height < 0 ? CUI_FILL : CUI_PX(opts->height > 0 ? opts->height : 320);
    viewport.pad = 18;
    cui_scroll_begin(ui, &viewport);
    int root = cui__current(ui);
    cui_node *rn = &ui->nodes[root];
    rn->min_h = 40; rn->paint = rich_paint_root; rn->paint_data = s;
    cui__mark_interactive(ui, root, CUI_IF_FOCUSABLE | CUI_IF_TEXT | CUI_IF_DRAG);
    md_ctx context; memset(&context, 0, sizeof context);
    context.ui = ui; context.body = opts->size > 0 ? opts->size : ui->theme.text_body; context.u = context.body / 13;
    float total = 36; int ordinal = 0, previous = -1;
    for (int start = 0; start <= d->length;) {
        int end = rich_end(d->text, d->length, start);
        cui_rich_style style = d->style[start];
        bool list = style.kind == CUI_RICH_BULLET || style.kind == CUI_RICH_ORDERED || style.kind == CUI_RICH_TASK || style.kind == CUI_RICH_DONE;
        float gap = start == 0 ? 0 : style.kind == CUI_RICH_FENCE && previous == CUI_RICH_FENCE ? 0 : list ? 4 * context.u : 12 * context.u;
        if (start > 0 && style.kind >= 1 && style.kind <= 6) gap = (style.kind <= 2 ? 24 : 18) * context.u;
        if (gap) { cui__leaf(ui, 0, CUI_PX(1), CUI_PX(gap)); total += gap; }
        md_font font = rich_font(&context, style.kind);
        bool task = style.kind == CUI_RICH_TASK || style.kind == CUI_RICH_DONE;
        float inset = list ? ((task ? 30 : 18) + 20 * style.depth) * context.u : style.kind == CUI_RICH_QUOTE ? 14 * context.u : 0;
        int rownode = cui__node_new(ui, 0); ui->nodes[rownode].dir = CUI_ROW; ui->nodes[rownode].w = CUI_FILL;
        cui__open(ui, rownode);
        if (inset > 0) {
            int marker = cui__leaf(ui, 0, CUI_PX(inset), CUI_PX(font.lh));
            md_mark_paint *mp = cui__frame_alloc(ui, sizeof *mp); memset(mp, 0, sizeof *mp);
            mp->f = font; mp->c = CUI_C(ui, TEXT_SECONDARY); mp->depth = style.depth;
            if (style.kind == CUI_RICH_ORDERED) { ordinal = previous == CUI_RICH_ORDERED ? ordinal + 1 : 1; mp->kind = 1; mp->num = cui__frame_printf(ui, "%d.", ordinal); }
            if (task) {
                cui__open(ui, marker);
                cui_push_id(ui, id_str);
                bool checked = style.kind == CUI_RICH_DONE;
                cui_check_opts check_opts; memset(&check_opts, 0, sizeof check_opts);
                check_opts.disabled = opts->read_only;
                if (cui_checkbox_ex(ui, cui__frame_printf(ui, "##task_%d", start), &checked, &check_opts)) {
                    if (d->before_edit) d->before_edit(d->user, 3);
                    for (int at = start; at <= end; at++) d->style[at].kind = checked ? CUI_RICH_DONE : CUI_RICH_TASK;
                    if (d->after_edit) d->after_edit(d->user, start, 0, 0);
                    style = d->style[start]; result.changed = true;
                    ui->focus = id; result.focused = true;
                }
                cui_pop_id(ui); cui__close(ui);
            } else if (style.kind == CUI_RICH_QUOTE) {
                cui_color *color = cui__frame_alloc(ui, sizeof *color); *color = CUI_C(ui, BORDER_STRONG);
                ui->nodes[marker].paint = md_paint_rail; ui->nodes[marker].paint_data = color;
            } else { ui->nodes[marker].paint = md_paint_marker; ui->nodes[marker].paint_data = mp; }
        }
        md_inline in; memset(&in, 0, sizeof in);
        in.runs = cui__frame_alloc(ui, sizeof(md_run) * (size_t)(end - start + 1));
        int max_link = 0;
        for (int at = start; at < end;) {
            int next = cui__utf8_next(d->text, end, at);
            while (next < end && d->style[next].marks == d->style[at].marks && d->style[next].link == d->style[at].link) next = cui__utf8_next(d->text, end, next);
            md_run *run = &in.runs[in.nruns++];
            run->p = d->text + at; run->len = next - at; run->style = rich_marks(d->style[at]); run->link = d->style[at].link ? d->style[at].link : -1;
            max_link = CUI_MAX(max_link, run->link + 1); at = next;
        }
        md_lay layout; md_layout_ex(ui, &in, &font, CUI_MAX(24, W - 36 - inset), CUI_TEXT_LEFT, &layout, true);
        int first_row = s->row_count, first_stop = s->stop_count;
        for (int line_index = 0; line_index < layout.lines; line_index++) {
            rich_row *row = &s->rows[s->row_count]; memset(row, 0, sizeof *row);
            row->first = s->stop_count; row->pub.start = end; row->pub.end = start;
            row->pub.rect = (cui_rect){0, line_index * font.lh, 0, font.lh};
            for (int q = 0; q < layout.n; q++) {
                md_seg *seg = &layout.seg[q]; if (seg->line != line_index) continue;
                int offset = (int)(seg->p - d->text);
                row->pub.start = CUI_MIN(row->pub.start, offset); row->pub.end = CUI_MAX(row->pub.end, offset + seg->len);
                row->pub.rect.w = CUI_MAX(row->pub.rect.w, seg->x + seg->w);
                for (int p = 0;;) {
                    float x = seg->x + (seg->lead ? font.pad : 0) + cui__text_width(ui, md_font_of(&font, seg->style), md_size_of(&font, seg->style), seg->p, p, false);
                    s->stops[s->stop_count++] = (rich_stop){offset + p, s->row_count, {x, line_index * font.lh, 1.5f, font.lh}};
                    if (p >= seg->len) break;
                    p = cui__utf8_next(seg->p, seg->len, p);
                }
            }
            if (s->stop_count == row->first) {
                row->pub.start = row->pub.end = start;
                s->stops[s->stop_count++] = (rich_stop){start, s->row_count, {0, line_index * font.lh, 1.5f, font.lh}};
            }
            row->count = s->stop_count - row->first; s->row_count++;
        }
        float height = layout.lines * font.lh;
        int leaf = cui__leaf(ui, 0, CUI_FILL, CUI_PX(height));
        rich_paint *p = cui__frame_alloc(ui, sizeof *p); memset(p, 0, sizeof *p);
        p->paint.seg = layout.seg; p->paint.n = layout.n; p->paint.f = font;
        p->paint.fg = style.kind == CUI_RICH_QUOTE || style.kind == CUI_RICH_DONE ? CUI_C(ui, TEXT_SECONDARY) : CUI_C(ui, FOREGROUND);
        p->paint.link_c = CUI_C(ui, ACCENT_STRONG); p->paint.code_bg = CUI_C(ui, ACTIVE);
        float *hover = cui__frame_alloc(ui, sizeof(float) * (size_t)(max_link * 2 + 2)); memset(hover, 0, sizeof(float) * (size_t)(max_link * 2 + 2));
        p->paint.hover = hover; p->paint.focus = hover + max_link + 1;
        p->state = s; p->first_row = first_row; p->nrows = s->row_count - first_row;
        p->first_stop = first_stop; p->nstops = s->stop_count - first_stop;
        p->anchor = d->anchor; p->cursor = d->cursor; p->affinity = s->affinity; p->focused = result.focused; p->block = style;
        ui->nodes[leaf].paint = rich_paint_block; ui->nodes[leaf].paint_data = p;
        if (style.kind == CUI_RICH_FENCE || style.kind == CUI_RICH_RAW) ui->nodes[leaf].bg = CUI_C(ui, ACTIVE);
        if (style.kind == CUI_RICH_RULE) { ui->nodes[leaf].border = 1; ui->nodes[leaf].border_color = CUI_C(ui, BORDER); }
        cui__close(ui); total += height; previous = style.kind;
        if (end == d->length) break;
        start = end + 1;
    }
    cui_scroll_end(ui);
    s->total = total; s->cursor = d->cursor;
    result.rect = s->area; result.height = total;
    ui->text_unshaped = unshaped; ui->last_id = id;
    return result;
}


cui_rich_editor_result cui_rich_editor_action(cui_ctx *ui, const char *id, cui_rich_document *d, int action) {
    cui_rich_editor_result result; memset(&result, 0, sizeof result);
    rich_state *s = rich_get(ui, id);
    int a = CUI_MIN(d->anchor, d->cursor), b = CUI_MAX(d->anchor, d->cursor);
    if ((action == CUI_RICH_COPY || action == CUI_RICH_CUT) && b > a) {
        if (ui->platform.set_clipboard)
            ui->platform.set_clipboard(ui->platform.user, cui__frame_strdup(ui, d->text + a, b - a));
        if (action == CUI_RICH_CUT && !s->read_only) rich_replace(ui, d, a, b, "", 0, &result);
    } else if (action == CUI_RICH_PASTE && !s->read_only && ui->platform.get_clipboard) {
        const char *clip = ui->platform.get_clipboard(ui->platform.user);
        if (clip && *clip) rich_replace_selection(ui, d, clip, (int)strlen(clip), &result);
    } else if (action == CUI_RICH_SELECT_ALL) {
        d->anchor = 0; d->cursor = d->length; result.selection_changed = true;
        rich_typing(d);
    } else if ((action == CUI_RICH_UNDO || action == CUI_RICH_REDO) && !s->read_only && d->undo) {
        result.changed = d->undo(d->user, action == CUI_RICH_REDO);
    }
    if (result.changed) result.selection_changed = true;
    s->cursor = d->cursor; s->affinity = -1; s->edit.preferred_x = -1;
    cui_rich_editor_focus(ui, id); result.focused = true;
    result.rect = s->area; result.height = s->total;
    return result;
}
