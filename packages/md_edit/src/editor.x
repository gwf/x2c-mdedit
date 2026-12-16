// MdEditor edits Markdown in formatted and source views. The component owns
// its overlay bars and dialogs. The host owns the Markdown buffer and files.

enum { MD_FRAMED, MD_FULL_BLEED };

typedef struct MdPosition {
  float x, y, w, h;
  int line;
} MdPosition;
typedef struct MdLine {
  // There can be at most one code box per visible byte.
  int start, end, ordinal, first_code, code_count;
  float x, y, h, text_right, marker_x;
  unsigned char kind, depth;
} MdLine;
// A fenced code frame or a quotation rail spanning several lines.
typedef struct MdFrame {
  int kind;
  float x, y, w, h;
} MdFrame;
typedef struct MdFace {
  cui_font font;
  float size, ascent, height;
} MdFace;

// Body, heading, and monospace metrics are shared by all rows of that kind.
typedef struct MdType {
  MdFace regular, bold;
  float line_height;
} MdType;

typedef struct MdCodeBox { float left, right; } MdCodeBox;

// The document pane's light or dark colors. The command bar, status bar and
// panels always use the host's CUI theme.
enum { MD_THEME_APP, MD_THEME_LIGHT, MD_THEME_DARK };

typedef struct MdAppearance {
  float body_size;  // Zero follows the active theme.
  float line_spacing, paragraph_spacing;
  int font_family;
  int theme;  // MD_THEME_APP follows the host's CUI theme.
  float heading_scale[6];  // Zero uses the theme's ratio to body text.
  cui_color heading_text[6], heading_background[6];
  cui_color body_text, page_background;
  float page_padding_x, page_padding_y;  // Space between the editor's edges and the text.
} MdAppearance;

enum { MD_PRESET_NAME_SIZE = 96 };
typedef struct MdAppearancePreset {
  int id; // Positive, stable. Zero identifies Default.
  char name[MD_PRESET_NAME_SIZE];
  MdAppearance appearance;
} MdAppearancePreset;

typedef struct MdPresetCatalog {
  const MdAppearancePreset *items;
  int count, selected_id;
  const MdAppearance *default_appearance; // Optional host-editable Default.
} MdPresetCatalog;

enum { MD_PRESET_NONE, MD_PRESET_SELECT, MD_PRESET_SAVE, MD_PRESET_RENAME, MD_PRESET_DELETE,
       MD_PRESET_SAVE_DEFAULT };
typedef struct MdPresetRequest {
  int kind, id; // Save with ID zero creates a preset.
  char name[MD_PRESET_NAME_SIZE];
  MdAppearance appearance;
} MdPresetRequest;

// Menu data is borrowed during draw. Clear is an undoable component action;
// other symbols are returned to the parent without changing the document.
typedef struct MdFileMenuItem {
  Symbol action;
  String label, shortcut;
  const char *icon;
  bool disabled;
} MdFileMenuItem;

typedef struct MdFileMenu {
  const MdFileMenuItem *items;
  int count; // An empty menu hides the tool. NULL options use the Clear menu.
} MdFileMenu;

// The host supplies source ranges. Keep both projections so
// switching views or reflowing text never requires running a checker again.
typedef struct MdReviewMark {
  int start, end, visible, finish, max_end, max_finish;
  Symbol kind;
} MdReviewMark;

typedef struct MdReviewChoice {
  String label;
  Symbol action;
  MdReviewEdit edit; // Only for <apply>. Borrowed during draw.
  String icon; // Optional footer command. The label doubles as hover help.
  bool toggle, selected, footer;
} MdReviewChoice;

typedef struct MdReviewMenu {
  String title, detail;
  int item, count;
  MdReviewChoice choices[8];
  MdReviewChoice selection; // Optional action beside selected prose.
  bool grid, wide;
} MdReviewMenu;

typedef struct MdReview {
  Block marks;
  unsigned revision;
  int current; // One-based. Zero means no active mark.
  bool open, presented, reveal, accept;
  int anchor_at, hovered;
  cui_rect panel, first_choice, trigger;
} MdReview;

// Borrowed for one draw. A detail view replaces the main settings list.
typedef struct MdSettingsSection {
  void (*draw)(Ui, void *);
  void *user;
  bool detail;
} MdSettingsSection;

typedef struct MdEditorOptions {
  String label, hint, error, placeholder;
  int presentation;      // MD_FRAMED (default) or MD_FULL_BLEED
  cui_size width;
  float height;          // total component height: 0 means 320; negative fills
  bool read_only, disabled, compact, toolbar, status_bar;
  bool saved;            // supplied by the host; never inferred by the editor
  const MdPresetCatalog *presets; // optional host-owned catalog, borrowed during draw
  MdSettingsSection settings_section;
  const MdFileMenu *file_menu; // NULL uses the default Clear menu
  bool ui_theme_control; // parent handles result.ui_theme (<light> or <dark>)
  String file_name, status_text; // Optional host text, borrowed during draw.
  bool host_status; // Host supplies even an empty status instead of automatic Saved/Modified.
  bool touch_tools, save_enabled; // Request <save> through file_action beside Copy Markdown.
  bool sidebar_toggle; // Draws a Show sidebar button first in the command bar.
  const MdReviewMenu *review_menu; // Optional review content for this frame.
  const MdReviewEdit *review_edit; // Borrow one approved decision for this draw only.
} MdEditorOptions;

typedef struct MdEditorResult {
  bool changed;          // the buffer changed this frame
  bool refused;          // an edit did not fit in the buffer or the document
  bool focused;
  int cursor, anchor;    // byte offsets in the active view
  int marks;             // Inline marks for typing
  int block;             // block kind at the caret
  const char *link;      // link destination at the caret, or NULL
  bool can_undo, can_redo;
  MdPresetRequest preset;
  Symbol file_action, ui_theme; // One-shot requests; zero means no request.
  bool sidebar_toggled;  // The Show sidebar button was pressed this frame.
  unsigned review_id;
  Symbol review_outcome, review_action, review_kind;
} MdEditorResult;

typedef struct MdPresetPanel {
  const MdPresetCatalog *catalog;
  TextField name;
  MdPresetRequest request;
  int mode, target;
  bool open_panel;
  char error[160];
} MdPresetPanel;

typedef struct MdHeadingTrack {
  cui_rect rect;
  cui_id id;
  float drag_x, drag_ratio;
  int level;
  bool dragging;
} MdHeadingTrack;

module const MdAppearance MD_DEFAULT_APPEARANCE = {
  .line_spacing = 1.45f, .paragraph_spacing = 12,
  .page_padding_x = 16, .page_padding_y = 16
};
module const float MD_HEADING_MIN = 0.8f, MD_HEADING_MAX = 3.0f, MD_PAGE_PADDING_MAX = 96;
static const float MD_SCROLLBAR_SPACE = 12;
// Below this width the formatting tools collapse into one Format menu and
// Find uses a second row.
static const float MD_TOOLBAR_NARROW_WIDTH = 600;

// Command text is borrowed for the duration of a dispatch.
typedef struct MdCommand {
  Symbol kind;
  String text;
  int argument, mods;
  bool repeats;
} MdCommand;
typedef struct MdLinkRequest { void *editor; int anchor,
  cursor; } MdLinkRequest;

// Position, row and frame arrays grow independently. A revision and the theme metrics
// identify the document and view for which the cached geometry is valid.
typedef struct MdLayout {
  MdPosition *positions;
  MdLine *lines;
  MdFrame *frames;
  Block code_boxes;
  MdType body_type, heading_types[6], fence_type;
  int line_count, frame_count;
  size_t view_capacity, line_capacity, frame_capacity;
  float width, height, scale, body;
  float text_left, text_width;
  unsigned revision;
  bool compact;
} MdLayout;

typedef struct MdPointer {
  float preferred_x;
  int caret_row, click_count;
  int pressed_task; // The block start plus one, or zero when no box is pressed.
  unsigned pressed_task_revision;
  bool dragging;
  double last_click, caret_time, drag_time;
  cui_vec2 last_point;
} MdPointer;

enum { MD_FIND_QUERY_CAP = 256, MD_FIND_HEIGHT = 38 };
typedef struct MdFindBar {
  TextField query;
  Block matches; // Sorted start offsets in the active view.
  char searched[MD_FIND_QUERY_CAP];
  unsigned revision;
  int length, origin, current, field_epoch;
  cui_id field_id, case_id, word_id, previous_id, next_id, close_id;
  bool open, source, reveal, match_case, whole_word, filters_changed;
} MdFindBar;

typedef struct MdLinkDialog {
  TextField url;
  bool open, presented;
  void (*request_link)(void *, const MdLinkRequest *);
  void *request_user;
} MdLinkDialog;

// The comparison copy distinguishes a host reload from an editor write.
typedef struct MdBufferSync {
  char *text;
  size_t capacity;
  unsigned revision;
  bool unloaded; // The host text was refused, so the document must not replace it.
} MdBufferSync;

typedef struct MdClipboard {
  MdDocument fragment;
  char *markdown;
  bool whole_document;
} MdClipboard;

typedef struct MdHeading {
  int start, length, level;
} MdHeading;

typedef struct MdEditor {
  MdDocument document;
  Block outline_entries;
  unsigned outline_revision;
  int outline_jump;
  MdLayout layout;
  MdAppearance appearance;
  MdPresetPanel presets;
  md_font_cache fonts;
  MdHeadingTrack heading_track;
  int appearance_section;
  MdPointer pointer;
  MdFindBar find_bar;
  MdReview review;
  bool review_enabled;
  MdLinkDialog link_dialog;
  MdBufferSync buffer;
  MdClipboard clipboard;
  float document_top, document_bottom, toolbar_alpha;
  int toolbar_height;
  bool has_toolbar, has_status, narrow_toolbar, stacked_tools;
  MdSettingsSection settings_section;
  const MdFileMenu *file_menu;
  bool file_menu_open, ui_theme_control, touch_tools, sidebar_toggle, sidebar_toggled;
  Symbol file_action, ui_theme;
  cui_rect rect, viewport, frame_rect;
  bool focus, reveal;
  Ui focus_ui;
  cui_id focus_id;
  bool read_only, disabled, compact, refused;
  bool save_enabled, save_completed;
  double copied_until, saved_until;
  String id, placeholder;
  int mods;
  Symbol (*keymap)(void *, const cui_input_event *, MdCommand *);
  void *keymap_user;
  bool block_menu_open, appearance_open, settings_requested, reconcile;
  AppMenu edit_menu; // Optional host menu for the document canvas.
  cui_rect controls[5], format_control, component_rect;
  bool source_view, auto_hide, toolbar_hidden;
  cui_rect toolbar_rect, view_control, numbered_control,
    save_control, copy_control, find_control, file_control, sidebar_control, undo_control, redo_control, settings_control;
  bool input_owned, suggestion;
  bool owned_keys[CUI_KEY_COUNT];
} *MdEditor;

$cleanup.by(MdEditor, close);


MdEditor MdEditor.new(void) {
  MdEditor e = xcalloc(1, sizeof *e);
  e.document = MdDocument.new();
  e.outline_jump = -1;
  e.appearance = MD_DEFAULT_APPEARANCE;
  e.pointer.preferred_x = -1;
  e.pointer.caret_row = -1;
  e.layout.width = 800;
  e.layout.code_boxes = Block.new(sizeof(MdCodeBox));
  e.link_dialog.url = TextField.new(2048);
  e.find_bar.query = TextField.new(MD_FIND_QUERY_CAP);
  e.find_bar.matches = Block.new(sizeof(int));
  e.presets.name = TextField.new(MD_PRESET_NAME_SIZE);
  return e;
}
void MdEditor.close(MdEditor e) {
  if (!e) return;
  e.ownership(false);
  clear_clipboard(e.clipboard);
  e.document.close();
  if (e.outline_entries) e.outline_entries.free();
  xfree(e.layout.positions);
  xfree(e.layout.lines);
  xfree(e.layout.frames);
  e.layout.code_boxes.free();
  xfree(e.buffer.text);
  xfree(e.link_dialog.url.buffer);
  xfree(e.link_dialog.url);
  xfree(e.find_bar.query.buffer);
  xfree(e.find_bar.query);
  e.find_bar.matches.free();
  if (e.review.marks) e.review.marks.free();
  xfree(e.presets.name.buffer);
  xfree(e.presets.name);
  xfree(e);
}

// Write edits back to the host's NUL-terminated Markdown buffer.
MdEditorResult MdEditor.draw(MdEditor e, Ui ui, String id, char *buffer,
                             size_t capacity, MdEditorOptions options) {
  MdEditor.configure_frame(e, ui, id, options);
  bool changed = MdEditor.sync_buffer(e, buffer, capacity);
  e.review_enabled = options.review_menu != NULL;
  if (e.review.revision != e.document.revision || e.disabled || !e.review_enabled) {
    if (e.review.revision != e.document.revision) e.clear_review();
    e.review.open = false;
  }
  MdReviewChoice choice = {0};
  Symbol outcome = 0, review_kind = 0;
  if (options.review_edit) {
    outcome = !editor_is_editable(e) || e.buffer.unloaded || e.dialog_open() ||
      e.block_menu_open ? <blocked> : e.document.apply_review(options.review_edit, capacity);
    if (outcome == <applied>) {
      changed = MdEditor.sync_buffer(e, buffer, capacity) || changed;
      e.pointer.preferred_x = e.pointer.caret_row = -1;
    } else if (outcome == <limit>) e.refused = true;
  }

  cui_theme *theme = ui.theme_get();
  float height = options.height ? options.height : 320;
  bool fills = height < 0;
  cui_color edge = ui.color_of(border);
  if (options.error && *options.error) edge = ui.color_of(danger);
  cui_color bg = ui.color_of(surface);
  cui_size width = options.width.kind ? options.width : CUI_FILL;
  ui.id (id) {
    if (options.label && *options.label) ui.text(options.label, font: medium);
    bool framed = options.presentation != MD_FULL_BLEED;
    ui.box (dir: stack, id: "component", width: width,
            height: fills ? CUI_FILL : CUI_PX(height), gap: 0, bg: bg,
            border: framed ? 1 : 0, border_color: edge,
            radius: framed ? theme.radius_control : 0, clip: true) {
      MdEditor.draw_document_frame(e, ui, height);
      if (options.toolbar)
        ui.box (width: fill, height: e.toolbar_height)
          draw_toolbar(e, ui);
      else ui.id ("toolbar") draw_link_popover(e, ui);
      if (e.review.open || e.review.presented)
        draw_review(e, ui, options.review_menu, &choice);
      else if (e.review_enabled)
        draw_selection_action(e, ui, options.review_menu, &choice);
      if (choice.action) review_kind = e.review_mark(e.review.current).kind;
      if (choice.action == <apply> && !options.review_edit) {
        outcome = editor_is_editable(e) && !e.buffer.unloaded ?
          e.document.apply_review(&choice.edit, capacity) : <blocked>;
        if (outcome == <limit>) e.refused = true;
        if (outcome == <applied>) e.changed();
      }
      if (e.document.revision != e.buffer.revision)
        changed = MdEditor.sync_buffer(e, buffer, capacity) || changed;
      if (e.find_bar.open && !options.toolbar) draw_find_bar(e, ui);
      else if (options.status_bar)
        MdEditor.draw_status_overlay(e, ui, options, changed);
      e.frame_rect = ui.get_rect(ui.make_id("frame"));
    }
    bool has_error = options.error && *options.error;
    String message = has_error ? options.error : options.hint;
    if (message && *message)
      ui.text(message, size: theme.text_sm,
              color: has_error ? CUI_COLOR_DANGER : CUI_COLOR_TEXT_SECONDARY,
              line_height: 1.4f);
    e.component_rect = ui.get_rect(ui.make_id("component"));
    e.viewport = ui.get_rect(ui.make_id("document-scroll"));
    // Toolbar commands run after the canvas is submitted.
    if (MdEditor.layout_stale(e)) {
      MdEditor.layout_view(e, ui, e.layout.width);
      ui.request_redraw();
    }
    reveal_caret(e, ui);
    if (e.outline_jump >= 0 && e.viewport.h > 0 && e.layout.line_count) {
      int at = e.outline_jump;
      e.outline_jump = -1;
      if (at <= e.document.content.length) {
        if (e.source_view) at = e.document.source_offset(at, true);
        float toolbar = e.has_toolbar && e.toolbar_alpha > .1f ? e.toolbar_height : 0;
        ui.scroll_to("document-scroll", fmaxf(0, e.layout.positions[at].y - toolbar - 8));
        ui.request_redraw();
      }
    }
    autoscroll_selection(e, ui);
    if (e.focus) ui.request_wakeup(0.5f);
  }

  e.settings_section = (MdSettingsSection){0};
  MdEditorResult result = MdEditor.draw_result(e, changed);
  if (options.review_edit || choice.action) {
    result.review_action = choice.action;
    result.review_kind = review_kind;
    result.review_id = options.review_edit ? options.review_edit->id : e.review.current;
    result.review_outcome = outcome;
  }
  return result;
}

static void MdEditor.configure_frame(MdEditor e, Ui ui, String id,
                            MdEditorOptions options) {
  e.id = id;
  e.focus_ui = ui;
  e.set_access(ui, options);
  e.compact = options.compact;
  e.placeholder = options.placeholder;
  e.has_toolbar = options.toolbar;
  e.has_status = options.status_bar;
  e.settings_section = options.settings_section;
  e.file_menu = options.file_menu;
  e.ui_theme_control = options.ui_theme_control;
  e.sidebar_toggle = options.sidebar_toggle;
  e.touch_tools = options.touch_tools;
  e.save_enabled = options.save_enabled;
  float pane_width = ui.viewport_size().x;
  if (e.rect.w > 0) pane_width = fminf(pane_width, e.rect.w);
  else if (options.width.kind == CUI_SIZE_FIXED) pane_width = fminf(pane_width, options.width.value);
  bool narrow = pane_width < toolbar_min_width(e, ui);
  if (e.narrow_toolbar != narrow) ui.request_redraw();
  e.narrow_toolbar = narrow;
  int toolbar_height = (narrow && e.find_bar.open ? 73 : 42) + (ui.theme_get().control_sm > 30 ? 8 : 0);
  e.stacked_tools = !e.sidebar_toggle && e.file_menu && !e.file_menu->count &&
    pane_width < 96 + ui.theme_get().control_sm * 6;
  if (e.stacked_tools) toolbar_height += ui.theme_get().control_md + 2;
  if (e.toolbar_height != toolbar_height) ui.request_redraw();
  e.toolbar_height = toolbar_height;
  if (e.appearance_open && (!e.has_toolbar || e.source_view || e.disabled)) {
    ui.id (id) ui.id ("toolbar") ui.popover_close("markdown-style");
    e.appearance_open = false;
  }
  if (!e.appearance_open || !ui.window_focused()) e.heading_track.dragging = false;
  configure_presets(e, ui, options.presets);
  float top = e.appearance.page_padding_y + (options.toolbar && !e.auto_hide ? e.toolbar_height : 0);
  if (e.viewport.y - e.rect.y > 1 && e.document_top > 0) top = e.document_top;
  ui.id (id) top = ui.animate(ui.make_id("document-top"), top);
  float bottom = bottom_bar_height(e, true);
  if (top != e.document_top || bottom != e.document_bottom)
    e.layout.revision = 0;
  e.document_top = top;
  e.document_bottom = bottom;
}

static void MdEditor.draw_status_overlay(
  MdEditor e, Ui ui, MdEditorOptions options, bool changed
) {
  float opacity = options.toolbar ? fmaxf(0.001f, e.toolbar_alpha) : 1;
  ui.column (width: fill, height: fill, justify: end) {
    ui.column (width: fill, height: 32, bg: surface, opacity: opacity) {
      if (!options.toolbar || e.toolbar_alpha > 0.01f)
        draw_status_bar(e, ui, options, changed);
    }
  }
}

static void MdEditor.draw_document_frame(MdEditor e, Ui ui, float height) {
  ui.box (id: "frame", width: fill, height: fill, clip: true) {
    cui_rect previous = ui.get_rect(ui.make_id("document-scroll"));
    float view = previous.h > 0 ? previous.h : (height < 0 ? 120 : height - 2);
    float paper = previous.w > 40 ? previous.w : ui.viewport_size().x - 48;
    MdEditor.layout_view(e, ui, paper);

    ui.scroll (id: "document-scroll", width: fill, height: fill) {
      e.focus_id = ui.make_id("paper");
      float canvas_height = fmaxf(view, e.layout.height);
      ui.disabled (e.disabled)
        ui.canvas_input("paper", CUI_FILL, CUI_PX(canvas_height),
                        paint, &e, sizeof e);
      if (e.edit_menu) e.edit_menu.context("document-edit");
    }
  }
}

static bool MdEditor.layout_stale(MdEditor e) =>
  !e.layout.line_count || e.layout.revision != e.document.revision;

static void MdEditor.layout_view(MdEditor e, Ui ui, float width) {
  if (e.source_view) e.source_layout(ui, width);
  else e.layout(ui, width);
}

// Text fills the pane between the side paddings.
module void MdLayout.set_width(MdLayout &layout, float width, float padding) {
  if (width < 300) padding = fminf(padding, 6);
  layout.width = width;
  layout.text_width = fmaxf(8, width - 2 * padding);
  layout.text_left = padding;
}

module void reflow_appearance(MdEditor e, Ui ui) {
  e.layout.revision = 0;
  e.pointer.caret_row = -1;
  e.pointer.preferred_x = -1;
  ui.request_redraw();
}

static MdEditorResult MdEditor.draw_result(MdEditor e, bool changed) {
  MdDocument d = e.document;
  MdEditorResult result = {.changed = changed};
  result.refused = e.refused;
  e.refused = false;
  result.focused = e.focus;
  result.cursor = e.source_view ? d.source.cursor : d.cursor;
  result.anchor = e.source_view ? d.source.anchor : d.anchor;
  result.marks = d.typing.marks;
  result.block = d.content.style[md_start(d, d.cursor)].kind;
  int link = d.cursor < d.content.length ? d.content.style[d.cursor].link
    : d.typing.link;
  result.link = link ? d.content.links[link] : NULL;
  result.can_undo = d.history.at > 0;
  result.can_redo = d.history.at < d.history.count;
  result.preset = e.presets.request;
  e.presets.request.kind = MD_PRESET_NONE;
  result.file_action = e.file_action;
  result.ui_theme = e.ui_theme;
  e.file_action = e.ui_theme = 0;
  result.sidebar_toggled = e.sidebar_toggled;
  e.sidebar_toggled = false;
  return result;
}

void MdEditor.changed(MdEditor e) {
  e.pointer.preferred_x = -1;
  e.pointer.caret_row = -1;
  e.reveal = true;
  e.pointer.caret_time = 0;
}

// ---- Commands. Each acts on the document now and focuses the editor. ----

void MdEditor.select(MdEditor e, int anchor, int cursor) {
  e.document.select(anchor, cursor);
  e.pointer.preferred_x = -1;
  e.pointer.caret_row = -1;
  e.reveal = true;
  e.request_focus();
}

void MdEditor.request_focus(MdEditor e) {
  e.focus = !e.disabled;
  if (e.focus && e.focus_ui && e.focus_id)
    e.focus_ui.request_component_focus(e.focus_id);
  e.reveal = true;
}

// A dialog close can leave one more queued event before the next frame.
void MdEditor.restore_focus(MdEditor e) {
  e.request_focus();
  e.reconcile = true;
}

// Hosts can apply an option change before dispatching their next event.
void MdEditor.set_access(MdEditor e, Ui ui, MdEditorOptions options) {
  e.read_only = options.read_only;
  e.disabled = options.disabled || ui.is_disabled();
  if (!editor_is_editable(e)) e.pointer.pressed_task = 0;
  if (e.disabled || !ui.window_focused()) {
    e.ownership(false);
    e.pointer.dragging = false;
  }
}

bool MdEditor.dialog_open(MdEditor e) =>
  e.link_dialog.open || e.appearance_open || e.file_menu_open || e.review.open;
static bool editor_is_editable(MdEditor e) => !e.read_only && !e.disabled;
void MdEditor.format(MdEditor e, int mark) {
  e.request_focus();
  if (!editor_is_editable(e)) return;
  if (e.source_view) e.source_format(mark);
  else {
    e.document.format(mark);
    e.changed();
  }
}
void MdEditor.block(MdEditor e, int kind) {
  e.request_focus();
  if (!editor_is_editable(e)) return;
  e.document.block(kind);
  e.changed();
}
void MdEditor.set_link(MdEditor e, String url) {
  e.request_focus();
  if (!editor_is_editable(e)) return;
  if (e.source_view) e.source_set_link(url ? url : "");
  else e.document.set_link(url);
  e.changed();
}
void MdEditor.undo(MdEditor e, bool redo) {
  e.request_focus();
  if (!editor_is_editable(e)) return;
  e.document.undo(redo);
  e.changed();
}
// Selects the next match after the caret, wrapping once. Returns false when
// the visible text does not contain query.
bool MdEditor.find(MdEditor e, String query) {
  MdDocument d = e.document;
  if (!query) return false;
  // The buffer and the query are NUL-terminated. Search in byte offsets
  // without turning the entire mutable view into a canonical String.
  const char *bytes = e.source_view ? d.source.text : d.content.text;
  if (!bytes) return false;
  int cursor = e.source_view ? d.source.cursor : d.cursor;
  const char *found = strstr(bytes + cursor, query);
  if (!found) found = strstr(bytes, query);
  if (!found) return false;
  int at = found - bytes, end = at + query.len();
  if (e.source_view) e.source_select(at, end);
  else e.select(at, end);
  return true;
}

// The canvas API copies this handle and invokes a C-compatible callback.
static void paint(Ui ui, cui_rect area, void *user) {
  MdEditor editor = *(MdEditor *)user;
  editor.rect = area;
  if (editor.has_toolbar && editor.narrow_toolbar != (area.w < toolbar_min_width(editor, ui)))
    ui.request_redraw();
  bool resized = fabsf(area.w - editor.layout.width) > 1;
  if (resized || MdEditor.layout_stale(editor)) {
    float width = resized ? area.w : editor.layout.width;
    MdEditor.layout_view(editor, ui, width);
    ui.request_redraw();
  }
  // CUI rounds its clip outward to whole points. Rounding the viewport inward
  // keeps scrolled text from showing above a component at a fractional position.
  cui_rect view = editor.viewport;
  float top = ceilf(view.y), bottom = floorf(view.y + view.h);
  bool clip = bottom > top;
  if (clip) ui.push_clip((cui_rect){view.x, top, view.w, bottom - top});
  paint_page_edges(editor, ui, area);
  if (editor.source_view) editor.source_paint(ui, area);
  else paint_formatted_text(editor, ui, area);
  if (clip) ui.pop_clip();
}

// ---- Hit testing and caret geometry ----

module bool point_in_rect(cui_vec2 p, cui_rect r) {
  return p.x >= r.x && p.y >= r.y && p.x < r.x + r.w && p.y < r.y + r.h;
}
int MdEditor.hit_row(MdEditor e, float y) {
  int row = 0;
  while (row + 1 < e.layout.line_count && y >= e.layout.lines[row + 1].y)
    row++;
  return row;
}
static int hit_formatted_text(MdEditor e, float x, float y) {
  MdDocument d = e.document;
  MdLine line = e.layout.lines[e.hit_row(y)];
  for (int i = line.start; i < line.end; i = md_next(d.content.text,
    d.content.length, i))
    if (x < e.layout.positions[i].x + e.layout.positions[i].w / 2) return i;
  return line.end;
}
module int editor_caret_row(MdEditor e, int at) {
  if (e.pointer.caret_row >= 0 && e.pointer.caret_row < e.layout.line_count) {
    MdLine l = e.layout.lines[e.pointer.caret_row];
    if (at >= l.start && at <= l.end) return e.pointer.caret_row;
  }
  return e.layout.positions[at].line;
}
module MdPosition layout_caret(MdEditor e, int at, int row) {
  MdPosition position = e.layout.positions[at];
  if (row < 0 || row >= e.layout.line_count) return position;
  MdLine line = e.layout.lines[row];
  if (line.end != at) return position;
  return (MdPosition){line.text_right, line.y, position.w, line.h, row};
}

module bool caret_visible(MdEditor e, Ui ui, int anchor, int cursor) {
  if (!e.focus || e.disabled || anchor != cursor) return false;
  double phase = ui.time() - e.pointer.caret_time;
  return phase < 0.5 || 0.5 + 0.5 * cos(phase * 2 * M_PI / 1.06) > 0.35;
}

// CUI's default colors for the mode the host is not showing, indexed by
// cui_token. CUI exposes only the active theme's colors.
static const cui_color MD_CONTENT_COLORS[2][CUI_TOKEN_ACTIVE + 1] = {
  {[CUI_TOKEN_SURFACE] = {255, 255, 255, 255},
   [CUI_TOKEN_SURFACE_MUTED] = {248, 248, 248, 255},
   [CUI_TOKEN_FOREGROUND] = {11, 11, 11, 255},
   [CUI_TOKEN_TEXT_SECONDARY] = {88, 88, 88, 255},
   [CUI_TOKEN_TEXT_MUTED] = {118, 118, 118, 255},
   [CUI_TOKEN_BORDER] = {227, 227, 227, 255},
   [CUI_TOKEN_BORDER_SUBTLE] = {240, 240, 240, 255},
   [CUI_TOKEN_BORDER_STRONG] = {148, 148, 148, 255},
   [CUI_TOKEN_ACCENT] = {53, 53, 53, 255},
   [CUI_TOKEN_ACCENT_SUBTLE] = {53, 53, 53, 26},
   [CUI_TOKEN_CONTROL_ON] = {29, 29, 29, 255},
   [CUI_TOKEN_CONTROL_GLYPH] = {255, 255, 255, 255},
   [CUI_TOKEN_ACTIVE] = {11, 11, 11, 19}},
  {[CUI_TOKEN_SURFACE] = {24, 24, 24, 255},
   [CUI_TOKEN_SURFACE_MUTED] = {36, 36, 36, 255},
   [CUI_TOKEN_FOREGROUND] = {242, 242, 242, 255},
   [CUI_TOKEN_TEXT_SECONDARY] = {180, 180, 180, 255},
   [CUI_TOKEN_TEXT_MUTED] = {140, 140, 140, 255},
   [CUI_TOKEN_BORDER] = {43, 43, 43, 255},
   [CUI_TOKEN_BORDER_SUBTLE] = {34, 34, 34, 255},
   [CUI_TOKEN_BORDER_STRONG] = {103, 103, 103, 255},
   [CUI_TOKEN_ACCENT] = {190, 190, 190, 255},
   [CUI_TOKEN_ACCENT_SUBTLE] = {190, 190, 190, 33},
   [CUI_TOKEN_CONTROL_ON] = {232, 232, 232, 255},
   [CUI_TOKEN_CONTROL_GLYPH] = {20, 20, 20, 255},
   [CUI_TOKEN_ACTIVE] = {242, 242, 242, 19}},
};

enum { MD_TONE_AMBER, MD_TONE_VIOLET, MD_TONE_SKY };
static const cui_color MD_CODE_TONES[2][3] = {
  {{159, 98, 2, 255}, {104, 80, 185, 255}, {19, 109, 158, 255}},
  {{242, 189, 104, 255}, {170, 157, 244, 255}, {124, 196, 240, 255}},
};

// True when the document pane shows a different mode from the host's theme.
module bool md_content_differs(MdEditor e, Ui ui) {
  int theme = e.appearance.theme;
  return theme != MD_THEME_APP &&
    (theme == MD_THEME_DARK) != (cui_get_theme_mode(ui) == CUI_THEME_DARK);
}

// Resolves a theme color for the document pane.
module cui_color md_content_color(MdEditor e, Ui ui, cui_color color) {
  cui_color token = CUI_TOKEN_COLOR(color.r);
  bool known = !memcmp(&color, &token, sizeof color) && color.r <= CUI_TOKEN_ACTIVE;
  if (!known || !md_content_differs(e, ui)) return ui.color_of(color);
  cui_color own = MD_CONTENT_COLORS[e.appearance.theme == MD_THEME_DARK][color.r];
  return own.a ? own : ui.color_of(color);
}

// Colors for strings, keywords and calls in fenced code.
module cui_color md_code_tone(MdEditor e, Ui ui, int tone) {
  if (md_content_differs(e, ui))
    return MD_CODE_TONES[e.appearance.theme == MD_THEME_DARK][tone];
  const cui_theme *theme = ui.theme_get();
  return tone == MD_TONE_AMBER ? theme.tone_amber
    : tone == MD_TONE_VIOLET ? theme.tone_violet : theme.tone_sky;
}

module cui_color md_appearance_color(MdEditor e, Ui ui, cui_color choice,
                                     cui_color theme_color) {
  return choice.a ? choice : md_content_color(e, ui, theme_color);
}

module cui_color md_muted_text(MdEditor e, Ui ui, cui_color theme_color) {
  const MdAppearance *style = &e.appearance;
  if (!style->body_text.a) return md_content_color(e, ui, theme_color);
  cui_color fg = style->body_text;
  cui_color bg = md_appearance_color(e, ui, style->page_background, CUI_COLOR_SURFACE);
  return (cui_color){(3 * fg.r + bg.r) / 4, (3 * fg.g + bg.g) / 4,
                     (3 * fg.b + bg.b) / 4, fg.a};
}

module void paint_caret(MdEditor e, Ui ui, cui_rect area, MdPosition position) {
  cui_rect caret = {area.x + position.x,
    area.y + position.y + (position.h - 16) / 2, 2, 16};
  ui.draw_rect(caret, (cui_corners){0},
    md_appearance_color(e, ui, e.appearance.body_text, CUI_COLOR_FOREGROUND));
}

bool MdEditor.geometry(MdEditor e, Ui ui, int at, cui_rect *out) {
  (void)ui;
  if (at < 0 || at > e.document.content.length ||
    !e.layout.line_count) return false;
  MdPosition p = layout_caret(e, at, at == e.document.cursor
    ? editor_caret_row(e, e.document.cursor) : -1);
  *out = (cui_rect){e.rect.x + p.x, e.rect.y + p.y, fmaxf(1, p.w), p.h};
  return true;
}

// ---- Input ----

// Normalize committed text and paste through the same edit path.
static void insert_text(MdEditor e, String text, bool typing) {
  Pool.open();
  defer Pool.close();
  MdDocument d = e.document;
  String normalized = text.replace("\r\n", "\n").replace("\r", "\n");
  int anchor = e.source_view ? d.source.anchor : d.anchor;
  int cursor = e.source_view ? d.source.cursor : d.cursor;
  int start = anchor < cursor ? anchor : cursor;
  int end = anchor > cursor ? anchor : cursor;
  int length = normalized.len();
  bool changed = e.source_view
    ? d.source_replace(start, end, normalized, length, typing)
    : d.replace_input(start, end, normalized, length, typing, typing);
  if (changed) e.changed();
  else e.refused = true;
}

void MdEditor.scroll_to(MdEditor e, Ui ui, float y) {
  if (!e.id) return;
  ui.id (e.id) ui.scroll_to("document-scroll", fmaxf(0, y));
  ui.request_redraw();
}

float MdEditor.checkpoint_scroll(MdEditor e) {
  return e.viewport.h > 0 ? fmaxf(0, e.viewport.y - e.rect.y) : 0;
}

/** Returns heading spans in the formatted document. The editor owns the block. */
Block MdEditor.outline(MdEditor e) {
  MdDocument d = e.document;
  if (!e.outline_entries) e.outline_entries = Block.new(sizeof(MdHeading));
  else if (e.outline_revision == d.revision) return e.outline_entries;
  e.outline_revision = d.revision;
  e.outline_entries.clear();
  for (int start = 0;;) {
    int end = md_end(d, start);
    MdStyle style = d.content.style[start];
    if (MdStyle.is_heading(style)) {
      MdHeading entry = {start, end - start, style.kind - MD_H1};
      e.outline_entries.push(&entry);
    }
    if (end == d.content.length) break;
    start = end + 1;
  }
  return e.outline_entries;
}

/** Queues a scroll to a heading without moving the caret or changing the document. */
void MdEditor.scroll_to_heading(MdEditor e, int start) {
  e.outline_jump = start;
}

static void clear_clipboard(MdClipboard &clip) {
  clip.fragment.close();
  xfree(clip.markdown);
  clip = (MdClipboard){0};
}

static char *clipboard_markdown(MdEditor e, const char *text, int length) {
  char *copy = Scope.malloc_in(&e.document.storage, length + 1);
  if (length) memcpy(copy, text, length);
  copy[length] = 0;
  return copy;
}

static bool copy_selection(MdEditor e, Ui ui, bool cut) {
  MdDocument d = e.document;
  int anchor = e.source_view ? d.source.anchor : d.anchor;
  int cursor = e.source_view ? d.source.cursor : d.cursor;
  if (anchor == cursor) return false;
  int start = anchor < cursor ? anchor : cursor;
  int end = anchor > cursor ? anchor : cursor;
  MdClipboard selection = {0};
  selection.whole_document = start == 0 &&
    end == (e.source_view ? d.source.length : d.content.length);
  if (e.source_view) {
    selection.markdown = clipboard_markdown(e, d.source.text + start, end - start);
  } else {
    selection.fragment = MdDocument.copy_fragment(d, start, end);
    if (selection.whole_document)
      selection.markdown = clipboard_markdown(e, d.source.text, d.source.length);
    else {
      MdDocument part = selection.fragment;
      bool blocks = memchr(part.content.text, '\n', part.content.length) != NULL;
      Buffer out = auto Buffer.new();
      write_clipboard_markdown(part, out, blocks);
      selection.markdown = clipboard_markdown(e, out.content.bytes, out.len());
    }
  }
  if (cut) {
    if (!cui_cut_clipboard_text(ui, selection.markdown)) {
      clear_clipboard(selection);
      return false;
    }
  } else cui_set_clipboard_text(ui, selection.markdown);
  clear_clipboard(e.clipboard);
  e.clipboard = selection;
  return true;
}

// Some clipboard paths turn typographic quotes into ASCII on paste.
static bool clipboard_text_matches(const char *text, const char *copied) {
  if (!text || !copied) return false;
  while (*text && *copied) {
    if (*text == *copied) {
      text++;
      copied++;
      continue;
    }
    const unsigned char *quote = (const unsigned char *)copied;
    if (quote[0] != 0xe2 || quote[1] != 0x80) return false;
    bool single = quote[2] == 0x98 || quote[2] == 0x99;
    bool double_quote = quote[2] == 0x9c || quote[2] == 0x9d;
    if (!((single && *text == '\'') || (double_quote && *text == '"')))
      return false;
    text++;
    copied += 3;
  }
  return !*text && !*copied;
}

static void paste_clipboard(MdEditor e, Ui ui) {
  const char *text = cui_get_clipboard_text(ui);
  MdClipboard clip = e.clipboard;
  const char *exported = clip.markdown;
  // CUI exposes only text. Use the retained formatting while that text matches.
  if (!clipboard_text_matches(text, exported)) {
    clear_clipboard(e.clipboard);
    clip = (MdClipboard){0};
  }
  if (!text || !*text) return;
  MdDocument d = e.document;
  bool changed;
  if (e.source_view)
    changed = MdDocument.paste_source(d, text, strlen(text), false);
  else if (!clip.fragment && !clip.markdown)
    changed = MdDocument.paste_markdown(d, text, strlen(text),
      strchr(text, '\n') != NULL || strchr(text, '\r') != NULL);
  else if (clip.fragment && !clip.whole_document)
    changed = MdDocument.paste_fragment(d, clip.fragment,
      memchr(clip.fragment.content.text, '\n', clip.fragment.content.length) != NULL);
  else
    changed = MdDocument.paste_markdown(d, clip.markdown, strlen(clip.markdown),
                                        clip.whole_document);
  if (changed) e.changed();
  else e.refused = true;
}
void MdEditor.ownership(MdEditor e, bool eligible) {
  e.focus = eligible;
  if (e.input_owned == eligible) return;
  e.input_owned = eligible;
  if (!eligible) {
    memset(e.owned_keys, 0, sizeof e.owned_keys);
    e.pointer.dragging = false;
    e.suggestion = false;
  }
}

// Call after the UI pass has settled focus.
void MdEditor.sync_focus(MdEditor e, Ui ui) {
  e.ownership(!e.disabled && ui.component_has_input(e.focus_id));
}

// Consume the request for an extra pass before the next queued event.
bool MdEditor.take_reconcile_request(MdEditor e) {
  bool requested = e.reconcile;
  e.reconcile = false;
  return requested;
}

static Symbol resolve_key(MdEditor e, const cui_input_event *event,
                          MdCommand *out) {
  if(event.kind!=CUI_INPUT_KEY || !event.down) return <decline>;
  cui_key key=event.key; int mods=event.mods;
  MdCommand c={.mods=mods};
  bool shift = mods & CUI_MOD_SHIFT;
  int shortcut = mods & ~CUI_MOD_SHIFT;
  if (shortcut == CUI_MOD_CTRL) switch (key) {
    case CUI_KEY_A: case CUI_KEY_E:
      c.kind = <move>;
      c.argument = key == CUI_KEY_A ? CUI_KEY_HOME : CUI_KEY_END;
      c.repeats = true;
      break;
    case CUI_KEY_D: case CUI_KEY_K: case CUI_KEY_BACKSPACE:
      if (!shift) {
        c.kind = key == CUI_KEY_K ? <kill-line> : <delete>;
        c.argument = key == CUI_KEY_D ? CUI_KEY_DELETE : key;
        c.repeats = true;
      }
      break;
    default: break;
  }
  if (!c.kind && (shortcut == CUI_MOD_SUPER || shortcut == CUI_MOD_PRIMARY)) {
    if(key==CUI_KEY_Z) c=(MdCommand){.kind=<undo>,.argument=shift};
    else if(!shift) switch(key) {
      case CUI_KEY_B: c=(MdCommand){.kind=<format>,
        .argument=MD_BOLD}; break;
      case CUI_KEY_I: c=(MdCommand){.kind=<format>,
        .argument=MD_ITALIC}; break;
      case CUI_KEY_A: c.kind=<select-all>; break;
      case CUI_KEY_C: c.kind=<copy>; break;
      case CUI_KEY_X: c.kind=<cut>; break;
      case CUI_KEY_V: c.kind=<paste>; break;
      case CUI_KEY_Y: c=(MdCommand){.kind=<undo>,.argument=1}; break;
      case CUI_KEY_K: c.kind=<link>; break;
      case CUI_KEY_F: c.kind=<find>; break;
      default: break;
    }
  }
  if(!c.kind && (mods==0 || mods==CUI_MOD_SHIFT)) switch(key) {
    case CUI_KEY_ESCAPE:
      if(e.suggestion || (e.source_view
        ? e.document.source.anchor!=e.document.source.cursor
        : e.document.anchor!=e.document.cursor)) c.kind=<escape>;
      break;
    case CUI_KEY_ENTER: c.kind=<newline>; c.repeats=true; break;
    case CUI_KEY_TAB: {
      MdDocument d = e.document;
      int kind = d.content.style[md_start(d, d.cursor)].kind;
      if (((MdStyle){.kind = kind}).is_list()) c=(MdCommand){.kind=<indent>,
        .argument=(mods&CUI_MOD_SHIFT)?-1:1,.repeats=true};
      else if(kind==MD_FENCE) c=(MdCommand){.kind=<tab-text>,
        .repeats=true};
      else return <consume>;
      break;
    }
    case CUI_KEY_BACKSPACE: case CUI_KEY_DELETE:
      c=(MdCommand){.kind=<delete>,.argument=key,.repeats=true}; break;
    default: break;
  }
  int navigation_mask = CUI_MOD_SUPER | CUI_MOD_SHIFT | CUI_MOD_ALT;
  bool navigation_mods = (mods & ~navigation_mask) == 0;
  bool arrow = key == CUI_KEY_LEFT || key == CUI_KEY_RIGHT ||
    key == CUI_KEY_UP || key == CUI_KEY_DOWN;
  if (!c.kind && ((arrow && (navigation_mods || shortcut == CUI_MOD_CTRL)) ||
      (navigation_mods && (key == CUI_KEY_HOME || key == CUI_KEY_END ||
        key == CUI_KEY_PAGE_UP || key == CUI_KEY_PAGE_DOWN))))
    c=(MdCommand){.kind=<move>,.argument=key,.mods=mods,.repeats=true};
  if(!c.kind) return <decline>;
  *out=c; return <command>;
}

module bool word_byte(unsigned char byte) =>
  isalnum(byte) || byte == '_' || byte >= 0x80;

static int move_word(const char *text, int length, int at, bool forward) {
  if (forward) {
    while (at < length && !word_byte(text[at])) at = md_next(text, length, at);
    while (at < length && word_byte(text[at])) at = md_next(text, length, at);
  }
  else {
    while (at > 0 && !word_byte(text[at - 1])) at = md_prev(text, at);
    while (at > 0 && word_byte(text[at - 1])) at = md_prev(text, at);
  }
  return at;
}

static bool paragraph_start(const char *text, int at, bool source) {
  if (text[at - 1] != '\n') return false;
  if (!source) return text[at] != '\n';
  // A source paragraph can span multiple lines before a blank line.
  int previous = at - 1;
  while (previous > 0 && (text[previous - 1] == ' ' ||
    text[previous - 1] == '\t' || text[previous - 1] == '\r')) previous--;
  if (previous && text[previous - 1] != '\n') return false;
  while (text[at] == ' ' || text[at] == '\t') at++;
  return text[at] && text[at] != '\n' && text[at] != '\r';
}

static int move_paragraph(const char *text, int length, int at, int step,
                          bool source) {
  for (at += step; at > 0 && at < length; at += step)
    if (paragraph_start(text, at, source)) return at;
  return step < 0 ? 0 : length;
}

static bool delete_range(MdEditor e, int start, int end) {
  if (start == end) return false;
  MdDocument d = e.document;
  bool changed = e.source_view ? d.source_replace(start, end, "", 0, false)
                              : d.replace(start, end, "", 0, false);
  if (changed) e.changed();
  else e.refused = true;
  return changed;
}

static void delete_text(MdEditor e, cui_key key, int mods) {
  MdDocument d = e.document;
  int anchor = e.source_view ? d.source.anchor : d.anchor;
  int cursor = e.source_view ? d.source.cursor : d.cursor;
  int start = anchor < cursor ? anchor : cursor;
  int end = anchor > cursor ? anchor : cursor;
  const char *text = e.source_view ? d.source.text : d.content.text;
  int length = e.source_view ? d.source.length : d.content.length;
  if (start == end) {
    if (key == CUI_KEY_BACKSPACE && (mods & CUI_MOD_CTRL))
      start = move_word(text, length, cursor, false);
    else if (key == CUI_KEY_BACKSPACE) {
      if (!e.source_view && cursor == md_start(d, cursor)) {
        int kind = d.content.style[cursor].kind;
        if (kind != MD_PARAGRAPH && kind != MD_FENCE && kind != MD_RAW) {
          d.block(MD_PARAGRAPH);
          e.changed();
          return;
        }
      }
      start = md_prev(text, cursor);
    }
    else end = md_next(text, length, cursor);
  }
  delete_range(e, start, end);
}

static void kill_line(MdEditor e, Ui ui) {
  if (!e.layout.line_count) return;
  MdDocument d = e.document;
  int cursor = e.source_view ? d.source.cursor : d.cursor;
  const char *text = e.source_view ? d.source.text : d.content.text;
  int row = editor_caret_row(e, cursor);
  int end = e.layout.lines[row].end;
  if (end == cursor && row + 1 < e.layout.line_count)
    end = text[cursor] == '\n' ? cursor + 1 : e.layout.lines[row + 1].end;
  if (end <= cursor) return;
  Pool.open();
  defer Pool.close();
  String killed = String.new_len(text + cursor, end - cursor);
  if (delete_range(e, cursor, end)) {
    clear_clipboard(e.clipboard);
    ui.set_clipboard_text(killed);
  }
}

module void select_document(MdEditor e, int anchor, int cursor) {
  if (e.source_view) e.document.source_select(anchor, cursor);
  else e.document.select(anchor, cursor);
}

static int hit_text(MdEditor e, float x, float y) =>
  e.source_view ? e.source_hit(x, y) : hit_formatted_text(e, x, y);

static void MdEditor.move_caret(MdEditor e, Ui ui, cui_key key, int mods) {
  if (!e.layout.line_count) return;
  MdDocument d = e.document;
  const char *text = e.source_view ? d.source.text : d.content.text;
  int length = e.source_view ? d.source.length : d.content.length;
  int cursor = e.source_view ? d.source.cursor : d.cursor;
  int anchor = e.source_view ? d.source.anchor : d.anchor;
  int row = editor_caret_row(e, cursor);
  bool shift = mods & CUI_MOD_SHIFT, command = mods & CUI_MOD_SUPER;
  bool control = (mods & ~CUI_MOD_SHIFT) == CUI_MOD_CTRL;
  int lo = anchor < cursor ? anchor : cursor;
  int hi = anchor > cursor ? anchor : cursor;
  int target = cursor, target_row = -1;
  bool vertical = key == CUI_KEY_UP || key == CUI_KEY_DOWN ||
                  key == CUI_KEY_PAGE_UP || key == CUI_KEY_PAGE_DOWN;
  if (control && (key == CUI_KEY_UP || key == CUI_KEY_DOWN))
    target = move_paragraph(text, length, cursor, key == CUI_KEY_UP ? -1 : 1,
                            e.source_view);
  else if (vertical && !command) {
    MdPosition position = layout_caret(e, cursor, row);
    float goal = e.pointer.preferred_x >= 0 ? e.pointer.preferred_x
      : position.x;
    int delta = (key == CUI_KEY_UP || key == CUI_KEY_PAGE_UP) ? -1 : 1;
    int steps = (key == CUI_KEY_PAGE_UP || key == CUI_KEY_PAGE_DOWN)
                    ? (int)fmaxf(1, e.viewport.h / position.h)
                    : 1;
    target_row = row + delta * steps;
    if (target_row < 0) target_row = 0;
    if (target_row >= e.layout.line_count)
      target_row = e.layout.line_count - 1;
    MdLine l = e.layout.lines[target_row];
    target = hit_text(e, goal, l.y + l.h / 2);
    select_document(e, shift ? anchor : target, target);
    e.pointer.caret_row = target_row;
    e.pointer.preferred_x = goal;
    e.reveal = true;
    e.pointer.caret_time = ui.time();
    return;
  }
  else if (command && key == CUI_KEY_UP) target = 0;
  else if (command && key == CUI_KEY_DOWN) target = length;
  else if (key == CUI_KEY_HOME || (command && key == CUI_KEY_LEFT)) {
    target = e.layout.lines[row].start;
    target_row = row;
  }
  else if (key == CUI_KEY_END || (command && key == CUI_KEY_RIGHT)) {
    target = e.layout.lines[row].end;
    target_row = row;
  }
  else if (key == CUI_KEY_LEFT || key == CUI_KEY_RIGHT) {
    bool right = key == CUI_KEY_RIGHT;
    if (control) target = move_word(text, length, cursor, right);
    else if (!shift && lo != hi) target = right ? hi : lo;
    else if (!right && cursor == e.layout.lines[row].start && row > 0 &&
             e.layout.lines[row - 1].end == cursor) {
      target_row = row - 1;
    }
    else if (right && cursor == e.layout.lines[row].end &&
               row + 1 < e.layout.line_count &&
               e.layout.lines[row + 1].start == cursor) {
      target_row = row + 1;
    }
    else
      target = right ? md_next(text, length,
        cursor) : md_prev(text,
        cursor);
    if (mods & CUI_MOD_ALT) {
      if (right) {
        while (target < length &&
          !isspace((unsigned char)text[target]))
          target = md_next(text, length, target);
      }
      else {
        while (target > 0 &&
               !isspace((unsigned char) text[target - 1]))
          target = md_prev(text, target);
      }
    }
  }
  else return;
  select_document(e, shift ? anchor : target, target);
  e.pointer.caret_row = target_row;
  e.pointer.preferred_x = -1;
  e.reveal = true;
  e.pointer.caret_time = ui.time();
}

void MdEditor.command(MdEditor e, Ui ui, MdCommand c) {
  MdDocument d=e.document;
  bool mutates = c.kind in %<insert format undo cut paste newline indent
                            tab-text delete kill-line clear>;
  if(mutates && !editor_is_editable(e)) return;
  switch(c.kind) {
    case <source>: e.set_source_view(!e.source_view); break;
    case <auto-hide>:
      e.auto_hide=!e.auto_hide;
      e.toolbar_hidden=e.auto_hide && !point_in_rect(ui.mouse_pos(),
        e.toolbar_rect);
      e.request_focus(); e.reveal=false; break;
    case <bullet>:
      e.block(d.content.style[md_start(d,d.cursor)].kind==MD_BULLET
        ? MD_PARAGRAPH
        : MD_BULLET); break;
    case <ordered>:
      e.block(d.content.style[md_start(d,d.cursor)].kind==MD_ORDERED
        ? MD_PARAGRAPH
        : MD_ORDERED); break;
    case <task>: {
      int kind=d.content.style[md_start(d,d.cursor)].kind;
      e.block(kind==MD_TASK || kind==MD_DONE ? MD_PARAGRAPH : MD_TASK); break;
    }
    case <clear>:
      if (d.source.length && d.source_replace(0, d.source.length, "", 0, false)) e.changed();
      e.request_focus();
      break;
    case <insert>: insert_text(e, c.text,true); break;
    case <format>: e.format(c.argument); break;
    case <undo>: e.undo(c.argument!=0); break;
    case <select-all>:
      if (e.source_view) e.source_select(0, d.source.length);
      else e.select(0, d.content.length);
      e.reveal = false;
      break;
    case <copy>: copy_selection(e, ui, false); break;
    case <cut>:
      if (copy_selection(e, ui, true)) insert_text(e, "", false);
      break;
    case <paste>: paste_clipboard(e, ui); break;
    case <escape>:
      if (e.source_view) d.source_select(d.source.cursor, d.source.cursor);
      else if (e.suggestion) e.suggestion = false;
      else d.select(d.cursor, d.cursor);
      break;
    case <newline>:
      if (e.source_view) insert_text(e, "\n", false);
      else { d.newline(); e.changed(); }
      break;
    case <indent>: d.indent(c.argument);e.changed();break;
    case <tab-text>: insert_text(e, "    ",false);break;
    case <delete>: delete_text(e, c.argument, c.mods); break;
    case <kill-line>: kill_line(e, ui); break;
    case <move>: MdEditor.move_caret(e, ui, c.argument, c.mods); break;
    case <find>: open_find(e); break;
    case <link>: MdEditor.open_link(e); break;
    default: break;
  }
}

static void MdEditor.open_link(MdEditor e) {
  MdDocument d = e.document;
  if (e.link_dialog.request_link) {
    MdLinkRequest request = {
      .editor = e, .anchor = d.anchor, .cursor = d.cursor};
    e.link_dialog.request_link(e.link_dialog.request_user, &request);
    return;
  }
  int link = d.cursor < d.content.length ? d.content.style[d.cursor].link
    : d.typing.link;
  if (link && d.cursor == d.anchor) {
    int start = d.cursor, end = d.cursor;
    while (start > 0 && d.content.style[start - 1].link == link) start--;
    while (end < d.content.length && d.content.style[end].link == link) end++;
    d.select(start, end);
  }
  if (link) e.link_dialog.url.set(d.content.links[link]);
  else e.link_dialog.url.buffer[0] = 0;
  e.link_dialog.open = true;
  e.focus = false;
}

static void count_document_click(MdEditor e, cui_vec2 point, double now) {
  bool nearby = fabsf(point.x - e.pointer.last_point.x) < 5 &&
                fabsf(point.y - e.pointer.last_point.y) < 5;
  e.pointer.click_count = nearby && now - e.pointer.last_click < 0.4
    ? e.pointer.click_count + 1 : 1;
  e.pointer.last_click = now;
  e.pointer.last_point = point;
}

static float bottom_bar_height(MdEditor e, bool toolbar_shown) {
  if (e.find_bar.open && !e.has_toolbar) return MD_FIND_HEIGHT;
  return e.has_status && (!e.has_toolbar || toolbar_shown) ? 32 : 0;
}

static bool over_editor_bar(MdEditor e, cui_vec2 mouse) {
  bool toolbar_shown = e.toolbar_alpha > 0.1f;
  if (e.has_toolbar && toolbar_shown && point_in_rect(mouse, e.toolbar_rect))
    return true;
  float bottom = bottom_bar_height(e, toolbar_shown);
  return bottom && mouse.y >= e.viewport.y + e.viewport.h - bottom &&
         point_in_rect(mouse, e.viewport);
}

static void paint_page_edges(MdEditor e, Ui ui, cui_rect area) {
  cui_color page = e.appearance.page_background;
  if (!page.a && md_content_differs(e, ui))
    page = md_content_color(e, ui, CUI_COLOR_SURFACE);
  if (page.a) ui.draw_rect(area, (cui_corners){0}, page);
}

static int hit_document(MdEditor e, cui_vec2 mouse) {
  float x = mouse.x - e.rect.x, y = mouse.y - e.rect.y;
  return hit_text(e, x, y);
}

static int task_at(MdEditor e, cui_vec2 mouse) {
  if (e.source_view || !editor_is_editable(e) || e.block_menu_open || e.dialog_open() ||
      MdEditor.layout_stale(e) || !point_in_rect(mouse, e.viewport) ||
      !point_in_rect(mouse, e.rect) || over_editor_bar(e, mouse) ||
      mouse.x >= e.viewport.x + e.viewport.w - MD_SCROLLBAR_SPACE) return 0;
  MdLine row = e.layout.lines[e.hit_row(mouse.y - e.rect.y)];
  if (row.marker_x && (row.kind == MD_TASK || row.kind == MD_DONE) &&
      point_in_rect(mouse, task_box(row, e.rect))) return row.start + 1;
  return 0;
}

static int click_class(unsigned char byte) =>
  isspace(byte) ? 0 : word_byte(byte) ? 1 : 2;

static void click_document(MdEditor e, Ui ui, bool down) {
  if (!down) {
    e.pointer.dragging = false;
    return;
  }
  cui_vec2 mouse = ui.mouse_pos();
  if (!point_in_rect(mouse, e.viewport) || !point_in_rect(mouse, e.rect) ||
      mouse.x >= e.viewport.x + e.viewport.w - MD_SCROLLBAR_SPACE) {
    e.focus = false;
    return;
  }

  MdDocument d = e.document;
  const char *text = e.source_view ? d.source.text : d.content.text;
  int length = e.source_view ? d.source.length : d.content.length;
  int at = hit_document(e, mouse), start = at, end = at;
  double now = ui.time();
  count_document_click(e, mouse, now);
  if (e.pointer.click_count == 2) {
    // Select a word, or a run of punctuation, but not both.
    int kind = at < length ? click_class(text[at]) : 0;
    if (!kind && at > 0) kind = click_class(text[at - 1]);
    while (kind && start > 0 && click_class(text[start - 1]) == kind)
      start = md_prev(text, start);
    while (kind && end < length && click_class(text[end]) == kind)
      end = md_next(text, length, end);
  }
  else if (e.pointer.click_count >= 3) {
    while (start > 0 && text[start - 1] != '\n') start--;
    while (end < length && text[end] != '\n') end++;
  }
  else if (e.mods & CUI_MOD_SHIFT)
    start = e.source_view ? d.source.anchor : d.anchor;

  if (e.source_view) e.source_select(start, end);
  else e.select(start, end);
  e.pointer.dragging = e.pointer.click_count == 1;
  if (e.pointer.dragging) e.pointer.caret_row = e.hit_row(mouse.y - e.rect.y);
  e.pointer.caret_time = e.pointer.drag_time = now;
}

static void MdEditor.extend_drag(MdEditor e, cui_vec2 mouse) {
  MdDocument d = e.document;
  int at = hit_document(e, mouse);
  select_document(e, e.source_view ? d.source.anchor : d.anchor, at);
  e.pointer.caret_row = e.hit_row(mouse.y - e.rect.y);
  e.pointer.preferred_x = -1;
  e.reveal = false;
}

// Runs before CUI replays an unconsumed event to its built-in controls.
bool MdEditor.event(MdEditor e, Ui ui, const cui_input_event *event) {
  if (e.disabled || !ui.window_focused()) {
    e.ownership(false);
    e.pointer.pressed_task = 0;
    return false;
  }
  if (event.kind == CUI_INPUT_MOUSE_MOVE)
    e.toolbar_hidden = !point_in_rect(event.position, e.toolbar_rect);
  else if (event.kind == CUI_INPUT_MOUSE_LEAVE) {
    e.toolbar_hidden = true;
    e.pointer.pressed_task = 0;
  }
  if (e.pointer.pressed_task && event.kind == CUI_INPUT_MOUSE_BUTTON &&
      event.button == CUI_MOUSE_LEFT && !event.down) {
    int pressed = e.pointer.pressed_task;
    e.pointer.pressed_task = 0;
    if (e.document.revision == e.pointer.pressed_task_revision &&
        pressed == task_at(e, ui.mouse_pos())) {
      MdDocument.toggle_task(e.document, pressed - 1);
      e.restore_focus();
      e.reveal = false;
    }
    return true;
  }
  if (e.appearance_open) return heading_track_event(e, ui, event);
  if (e.block_menu_open || e.file_menu_open) return false;
  if (e.edit_menu && e.edit_menu.presenting() && event.kind == CUI_INPUT_MOUSE_BUTTON)
    return false;
  if (e.review_enabled && !e.review.open && event.kind == CUI_INPUT_MOUSE_BUTTON &&
      !e.pointer.dragging && point_in_rect(ui.mouse_pos(), e.review.trigger)) return false;
  if (e.review_enabled && !e.link_dialog.open && !e.find_bar.open &&
      (e.review.open || e.input_owned) && review_key(e, ui, event)) return true;
  if (e.review.open) {
    // A second click can select text or open another mark in one gesture.
    bool paper = event.kind == CUI_INPUT_MOUSE_BUTTON && event.down &&
      event.button == CUI_MOUSE_LEFT && point_in_rect(ui.mouse_pos(), e.viewport) &&
      !over_editor_bar(e, ui.mouse_pos()) && !point_in_rect(ui.mouse_pos(), e.review.panel);
    // F7 preserves the old selection. Only a pointer click places a new caret.
    bool editing = e.review.anchor_at >= 0 && (event.kind == CUI_INPUT_TEXT ||
      (event.kind == CUI_INPUT_KEY && event.down &&
       (event.key == CUI_KEY_BACKSPACE || event.key == CUI_KEY_DELETE)));
    if (!paper && !editing && event.kind != CUI_INPUT_SCROLL) return false;
    e.review.open = false;
    if (editing) return dispatch_editor_command(e, ui, event);
  }
  if (e.dialog_open()) return MdEditor.dialog_event(e, event);

  e.sync_focus(ui);
  if (e.find_bar.open && find_event(e, ui, event)) return true;
  if (event.kind == CUI_INPUT_KEY) e.mods = event.mods;
  if (event.kind == CUI_INPUT_FOCUS && !event.focused) {
    e.pointer.dragging = false;
    return false;
  }
  if (event.kind == CUI_INPUT_MOUSE_BUTTON) {
    // A drag can end over a bar, which otherwise keeps the event.
    bool released = event.button == CUI_MOUSE_LEFT && !event.down && e.pointer.dragging;
    if (released) e.pointer.dragging = false;
    if (over_editor_bar(e, ui.mouse_pos())) return false;
    if (event.button == CUI_MOUSE_LEFT) {
      // Let the paper handle the press and any drag before opening a correction.
      if (released && e.review_enabled && !e.find_bar.open && !(e.mods & CUI_MOD_SHIFT) &&
          review_hit(e, ui.mouse_pos())) ui.request_redraw();
      if (event.down && !e.pointer.dragging) {
        int task = task_at(e, ui.mouse_pos());
        if (task) {
          e.pointer.pressed_task = task;
          e.pointer.pressed_task_revision = e.document.revision;
          return true;
        }
      }
      if (!e.source_view || e.layout.line_count)
        click_document(e, ui, event.down);
      return false;
    }
    if (e.source_view) return false;
  }
  if (event.kind == CUI_INPUT_MOUSE_MOVE) {
    if (e.pointer.dragging && (!e.source_view || e.layout.line_count))
      MdEditor.drag_to(e, ui, event.position);
    if (e.source_view || e.pointer.dragging) return false;
  }
  if (!e.input_owned || !MdEditor.track_key(e, ui, event)) return false;
  return dispatch_editor_command(e, ui, event);
}

static bool MdEditor.dialog_event(MdEditor e, const cui_input_event *event) {
  if (event.kind != CUI_INPUT_KEY || !event.down ||
      event.key != CUI_KEY_ESCAPE || event.mods) return false;
  e.link_dialog.open = false;
  e.restore_focus();
  return true;
}

static void MdEditor.drag_to(MdEditor e, Ui ui, cui_vec2 mouse) {
  MdEditor.extend_drag(e, mouse);
  float offset = e.viewport.y - e.rect.y;
  if (mouse.y < e.viewport.y) e.scroll_to(ui, offset - 28);
  if (mouse.y > e.viewport.y + e.viewport.h) e.scroll_to(ui, offset + 28);
}

// A release belongs to the component only if its press belonged here too.
static bool MdEditor.track_key(
  MdEditor e, Ui ui, const cui_input_event *event) {
  if (event.kind != CUI_INPUT_KEY || event.key <= 0 ||
      event.key >= CUI_KEY_COUNT) return true;
  bool pressed_here = e.owned_keys[event.key];
  e.owned_keys[event.key] = event.down &&
    (pressed_here || !ui.input_repeated());
  return event.down || pressed_here;
}

// An editor shortcut can arrive as a key event followed by its ASCII text.
module bool shortcut_text(Ui ui, const char *text) {
  int mods = ui.key_mods();
  if (!(mods & (CUI_MOD_CTRL | CUI_MOD_SUPER)) || (mods & CUI_MOD_ALT) ||
      !text[0] || text[1]) return false;
  int letter = tolower((unsigned char)text[0]);
  if ((mods & CUI_MOD_CTRL) && letter <= 26) letter += 'a' - 1;
  return letter >= 'a' && letter <= 'z' &&
    ui.key_down(CUI_KEY_A + letter - 'a');
}

static bool dispatch_editor_command(MdEditor e, Ui ui,
                                    const cui_input_event *event) {
  MdCommand command = {0};
  Symbol mapped = e.keymap ? e.keymap(e.keymap_user, event, &command)
    : <default>;
  if (mapped == <default> && event.kind == CUI_INPUT_TEXT) {
    if (shortcut_text(ui, event.text)) return true;
    // CUI owns the input bytes. The canonical copy lasts for this dispatch.
    Pool.open();
    defer Pool.close();
    e.command(ui, (MdCommand){.kind = <insert>, .text = String.new(event.text),
                              .repeats = true});
    return true;
  }
  if (mapped == <default>) mapped = resolve_key(e, event, &command);
  if (mapped == <consume>) return true;
  if (mapped != <command>) return false;
  bool repeat = event.kind == CUI_INPUT_KEY && event.down &&
                ui.input_repeated();
  if (!repeat || command.repeats) e.command(ui, command);
  return true;
}

// ---- Buffer synchronization ----

void MdEditor.checkpoint_boundary(MdEditor editor, char *host, size_t capacity) {
  editor.document.break_group();
  MdEditor.sync_buffer(editor, host, capacity);
}

static void remember_buffer(MdEditor e, const char *markdown,
  size_t length) {
  if (length + 1 > e.buffer.capacity) {
    e.buffer.capacity = length + 1;
    e.buffer.text = xrealloc(e.buffer.text, e.buffer.capacity);
  }
  memcpy(e.buffer.text, markdown, length + 1);
  e.buffer.revision = e.document.revision;
}
// A buffer the host changed replaces the document. Otherwise a document the
// user changed is written to the buffer. Returns true when the buffer changed.
static bool MdEditor.sync_buffer(MdEditor e, char *buffer, size_t capacity) {
  MdDocument d = e.document;
  if (!e.buffer.text || strcmp(e.buffer.text, buffer)) {
    size_t size = strlen(buffer);
    // A refused text stays in the host buffer. Show an empty document rather
    // than the previous one, and refuse edits until the host text loads.
    e.buffer.unloaded = !load_document_bytes(d, buffer, size);
    if (e.buffer.unloaded) {
      e.refused = true;
      load_document_bytes(d, "", 0);
    }
    // A host reload must not move keyboard focus to the editor.
    d.select(0, 0);
    e.changed();
    e.focus = false;
    remember_buffer(e, buffer, size);
    return false;
  }
  if (d.revision == e.buffer.revision) return false;
  if (e.buffer.unloaded) {
    if (d.source.length) d.undo(false);
    e.refused = true;
    e.buffer.revision = d.revision;
    e.changed();
    return false;
  }
  const char *text = d.source.text ? d.source.text : "";
  size_t length = d.source.length;
  if (length + 1 > capacity) {
    // One undo step can hold a typing burst whose earlier bytes the buffer
    // already has. Return to the buffer's text, not to the start of the burst.
    const char *kept = e.buffer.text;
    int caret = 0;
    while (kept[caret] && kept[caret] == text[caret]) caret++;
    d.undo(false);
    if (strcmp(d.source.text ? d.source.text : "", kept))
      d.source_replace_with_caret(0, d.source.length, kept, strlen(kept),
                                  caret, false);
    e.refused = true;
    e.changed();
    text = d.source.text ? d.source.text : "";
    length = d.source.length;
    if (length + 1 > capacity) {
      e.buffer.revision = d.revision;
      return false;
    }
  }
  if (!strcmp(text, e.buffer.text)) {
    e.buffer.revision = d.revision;
    return false;
  }
  memcpy(buffer, text, length + 1);
  remember_buffer(e, text, length);
  return true;
}

void MdEditor.set_source_view(MdEditor e, bool source) {
  if (e.source_view == source) return;
  MdDocument d = e.document;
  if (e.find_bar.open) map_find_origin(e, source);
  if (source) d.source_from_selection();
  else d.source_select(d.source.anchor, d.source.cursor);
  e.source_view = source;
  // The toolbar drew the Find controls before this switch.
  if (e.find_bar.open) refresh_find(e);
  e.pointer.pressed_task = 0;
  e.layout.revision = e.layout.line_count = 0;
  e.changed();
  e.request_focus();
}

// ---- Drawing ----

static float tool_glyph(Ui ui) => roundf(ui.theme_get().control_sm * 14 / 30);

static bool glyph_button(Ui ui, String icon, String name, bool on, bool disabled, bool success) {
  bool clicked = false;
  float side = ui.theme_get().control_sm;
  cui_color color = ui.color_of(foreground);
  if (success) color = ui.color_of(CUI_COLOR_SUCCESS);
  else if (disabled || ui.is_disabled()) color.a = (unsigned char)(color.a * .45f);
  ui.id (name) ui.box (dir: stack, width: side, height: side) {
    ui.box (width: fill, height: fill, align: center, justify: center)
      cui_icon(ui, icon, tool_glyph(ui), color);
    clicked = ui.icon_button(" ", variant: ghost, size: sm, tooltip: name,
      selected: on, disabled: disabled);
  }
  return clicked;
}

module bool md_tool(Ui ui, String icon, String name, bool on, bool disabled) {
  if (ui.theme_get().control_sm != 30)
    return glyph_button(ui, icon, name, on, disabled, false);
  return ui.icon_button(icon, variant: ghost, size: sm, tooltip: name,
                         selected: on, disabled: disabled);
}

static void md_numbered_icon(Ui ui, cui_rect r, void *data) {
  cui_color color = *(cui_color *)data;
  float size = tool_glyph(ui), scale = size / 14;
  float x = r.x + (r.w - size) / 2, y = r.y + (r.h - size) / 2;
  ui.push_clip((cui_rect){x+5*scale,y,9*scale,size});
  ui.draw_icon(CUI_ICON_LIST,r,size,color);
  ui.pop_clip();
  const char *numbers[]={"1","2","3"};
  for(int i=0;i<3;i++)
    ui.draw_text(CUI_FONT_MONO,5*scale,(cui_vec2){x,y+(.5f+i*3.5f)*scale},color,numbers[i],1);
}

static void md_letter_icon(Ui ui, cui_rect r, void *data, bool bold) {
  cui_color color = *(cui_color *)data;
  float size = tool_glyph(ui);
  cui_font font = bold ? CUI_FONT_MEDIUM : CUI_FONT_BODY;
  const char *letter = bold ? "B" : "S";
  float width = ui.measure_text(font,size,letter,1).width;
  cui_vec2 at = {r.x+(r.w-width)/2,r.y+(r.h-size*18/14)/2};
  ui.draw_text(font,size,at,color,letter,1);
  if (bold) {
    at.x += .4f;
    ui.draw_text(font,size,at,color,letter,1);
  } else {
    float x = r.x+r.w/2, y = r.y+r.h/2;
    ui.draw_line((cui_vec2){x-size*.43f,y},(cui_vec2){x+size*.43f,y},size/16,color);
  }
}

static void md_bold_icon(Ui ui, cui_rect r, void *data) { md_letter_icon(ui,r,data,true); }
static void md_strike_icon(Ui ui, cui_rect r, void *data) { md_letter_icon(ui,r,data,false); }

static bool md_painted_tool(Ui ui, String name, bool selected,
  cui_paint_fn paint_icon) {
  bool clicked=false;
  cui_color color=ui.color_of(foreground);
  if(ui.is_disabled()) color.a=(unsigned char)(color.a*0.45f);
  ui.id(name) ui.box(dir:stack,width:ui.theme_get().control_sm,height:ui.theme_get().control_sm) {
    // The standard button sits above its decorative glyph and owns input.
    ui.push_disabled(true);
    ui.canvas("glyph",CUI_FILL,CUI_FILL,paint_icon,&color,sizeof color);
    ui.pop_disabled();
    clicked=ui.icon_button(" ", variant: ghost, size: sm, tooltip: name, selected: selected);
  }
  return clicked;
}

static bool draw_copy_tool(MdEditor e, Ui ui) {
  bool recent = ui.time() < e.copied_until;
  bool clicked = glyph_button(ui, recent ? CUI_ICON_CHECK : CUI_ICON_COPY,
    "Copy Markdown", false, !e.document.source.length, recent);
  if (recent) ui.request_wakeup(e.copied_until - ui.time());
  if (!clicked) return false;
  clear_clipboard(e.clipboard);
  e.clipboard.markdown = clipboard_markdown(e, e.document.source.text, e.document.source.length);
  e.clipboard.whole_document = true;
  cui_set_clipboard_text(ui, e.clipboard.markdown);
  e.copied_until = ui.time() + 1.6;
  ui.request_redraw();
  return true;
}

static void md_tool_divider(Ui ui) {
  ui.box(width:13,height:18,align:center) {
    ui.box(width:1,height:18,bg:border) { }
  }
}

// Trims the typed address and adds https:// when it names no scheme or path.
static String link_address(const char *text) {
  while (isspace((unsigned char) *text)) text++;
  size_t length = strlen(text), scheme = 0;
  while (length && isspace((unsigned char) text[length - 1])) length--;
  if (!length) return String.new("");
  while (isalnum((unsigned char) text[scheme]) || text[scheme] == '+' ||
         text[scheme] == '-') scheme++;
  bool complete = (scheme && text[scheme] == ':' &&
                   !isdigit((unsigned char) text[scheme + 1])) ||
                  strchr("#/.?", text[0]);
  char address[2064];
  snprintf(address, sizeof address, "%s%.*s", complete ? "" : "https://",
           (int) length, text);
  return String.new(address);
}

static void draw_link_popover(MdEditor e, Ui ui) {
  if(e.link_dialog.open && !e.link_dialog.presented)
    ui.popover_open("link-popover");
  if(!e.link_dialog.open && e.link_dialog.presented)
    ui.popover_close("link-popover");
  bool visible=false, close=false;
  ui.popover("link-popover",width:340,pad:6,gap:4) {
    visible=true;
    ui.row(width:fill,gap:4) {
      int flags=ui.input("address",e.link_dialog.url,size:sm,width:fill,
        placeholder:"https://",autofocus:true);
      if(md_tool(ui,CUI_ICON_TRASH_2,"Remove link",false,false)) {
        e.set_link(""); close=true;
      }
      e.controls[4]=ui.last_rect();
      if(ui.button("Apply",variant:primary,size:sm) || (flags&CUI_SUBMITTED)) {
        e.set_link(link_address(e.link_dialog.url.buffer)); close=true;
      }
      e.controls[2]=ui.last_rect();
    }
  }
  if(close) { ui.popover_close("link-popover"); visible=false; }
  if(!visible && (e.link_dialog.presented || close)) {
    e.link_dialog.open = false;
    e.restore_focus();
  }
  e.link_dialog.presented=visible;
}

static inline bool _draw_block_items(
  MdEditor e, Ui ui, int block, bool include_lists) {
  static const struct { int kind; String label; bool list; } blocks[] = {
    {MD_PARAGRAPH, "Text"}, {MD_H1, "Heading 1"}, {MD_H2, "Heading 2"},
    {MD_H3, "Heading 3"}, {MD_H4, "Heading 4"}, {MD_H5, "Heading 5"},
    {MD_H6, "Heading 6"}, {MD_BULLET, "Bullet list", true},
    {MD_ORDERED, "Numbered list", true}, {MD_TASK, "Checklist", true},
    {MD_QUOTE, "Quote"}, {MD_FENCE, "Code block"}, {MD_RULE, "Divider"},
  };
  bool selected = false;
  int columns = e.touch_tools ? 2 : 1;
  ui.row (width: fill, gap: 4, align: CUI_ALIGN_START) {
    for (int col = 0; col < columns; col++) {
      ui.column (width: fill, gap: 2) {
        int item = 0;
        for (size_t i = 0; i < sizeof blocks / sizeof *blocks; i++) {
          if (!include_lists && blocks[i].list) continue;
          if (item++ / (include_lists ? 7 : 5) != col && columns > 1) continue;
          if (!ui.menu_item(blocks[i].label, checked: block == blocks[i].kind)) continue;
          e.block(blocks[i].kind);
          selected = true;
        }
      }
    }
  }
  return selected;
}

static void draw_block_menu(MdEditor e, Ui ui, int block) {
  bool selected = false;
  e.block_menu_open = false;
  ui.menu ("Block type", icon: type, icon_only: true, variant: ghost,
           width: e.touch_tools ? 288 : 176) {
    e.block_menu_open = true;
    selected = _draw_block_items(e, ui, block, true);
  }
  if (!e.block_menu_open) {
    e.controls[3] = ui.last_rect();
    ui.flyout_mark();
  }
  if (selected) {
    e.block_menu_open = false;
    e.restore_focus();
  }
}

static inline void _draw_mark_tools(
  MdEditor e, Ui ui, int marks, bool track_bold) {
  if (md_painted_tool(ui, "Bold", marks & MD_BOLD, md_bold_icon))
    e.command(ui, (MdCommand){.kind = <format>, .argument = MD_BOLD});
  if (track_bold) e.controls[0] = ui.last_rect();
  if (md_tool(ui, CUI_ICON_ITALIC, "Italic", marks & MD_ITALIC, false))
    e.command(ui, (MdCommand){.kind = <format>, .argument = MD_ITALIC});
  if (md_painted_tool(ui, "Strikethrough", marks & MD_STRIKE, md_strike_icon))
    e.command(ui, (MdCommand){.kind = <format>, .argument = MD_STRIKE});
  if (md_tool(ui, CUI_ICON_CODE, "Inline code", marks & MD_CODE, false))
    e.command(ui, (MdCommand){.kind = <format>, .argument = MD_CODE});
}

static void draw_formatting_tools(MdEditor e, Ui ui) {
  MdDocument d = e.document;
  int block = d.content.style[md_start(d, d.cursor)].kind;
  draw_block_menu(e, ui, block);
  int marks = d.typing.marks;
  md_tool_divider(ui);
  _draw_mark_tools(e, ui, marks, true);
  int link = d.cursor < d.content.length ? d.content.style[d.cursor].link
    : d.typing.link;
  if (md_tool(ui, CUI_ICON_LINK, "Link", link || e.link_dialog.open, false))
    e.command(ui, (MdCommand){.kind = <link>});
  e.controls[1] = ui.last_rect();
  draw_link_popover(e, ui);
  md_tool_divider(ui);
  if (md_tool(ui, CUI_ICON_LIST, "Bulleted list", block == MD_BULLET, false))
    e.command(ui, (MdCommand){.kind = <bullet>});
  if (md_painted_tool(ui, "Numbered list", block == MD_ORDERED,
                      md_numbered_icon))
    e.command(ui, (MdCommand){.kind = <ordered>});
  e.numbered_control = ui.last_rect();
  bool task = block == MD_TASK || block == MD_DONE;
  if (md_tool(ui, CUI_ICON_LIST_CHECKS, "Task list", task, false))
    e.command(ui, (MdCommand){.kind = <task>});
}

// A narrow toolbar offers every formatting command from one menu: a row of
// mark, link, and list tools, then the block types.
static void draw_format_menu(MdEditor e, Ui ui) {
  MdDocument d = e.document;
  int block = d.content.style[md_start(d, d.cursor)].kind;
  int marks = d.typing.marks;
  int linked = d.cursor < d.content.length ? d.content.style[d.cursor].link
    : d.typing.link;
  bool selected = false, close_menu = false;
  // A popover, not a menu, so the Link tool can close it before its own
  // popover opens.
  bool open = cui_popover_is_open(ui, "format-menu");
  if (ui.icon_button(CUI_ICON_TYPE, variant: ghost, tooltip: "Format",
                     selected: open))
    ui.popover_toggle("format-menu");
  e.format_control = e.controls[3] = ui.last_rect();
  ui.flyout_mark();
  e.block_menu_open = false;
  float side = ui.theme_get().control_sm;
  float menu_width = fminf(ui.viewport_size().x - 16, fmaxf(288, side * 8 + 50));
  bool two_rows = menu_width < side * 8 + 50;
  ui.popover ("format-menu", width: menu_width, pad: 6, gap: 2) {
    e.block_menu_open = true;
    if (two_rows) {
      ui.row (width: fill, pad_x: 4, gap: 2, align: center)
        _draw_mark_tools(e, ui, marks, false);
    }
    ui.row (width: fill, pad_x: 4, gap: 2, align: center) {
      if (!two_rows) _draw_mark_tools(e, ui, marks, false);
      if (md_tool(ui, CUI_ICON_LINK, "Link", linked != 0, false)) {
        e.command(ui, (MdCommand){.kind = <link>});
        close_menu = true;
      }
      e.controls[1] = ui.last_rect();
      md_tool_divider(ui);
      if (md_tool(ui, CUI_ICON_LIST, "Bulleted list", block == MD_BULLET, false))
        e.command(ui, (MdCommand){.kind = <bullet>});
      if (md_painted_tool(ui, "Numbered list", block == MD_ORDERED, md_numbered_icon))
        e.command(ui, (MdCommand){.kind = <ordered>});
      bool task = block == MD_TASK || block == MD_DONE;
      if (md_tool(ui, CUI_ICON_LIST_CHECKS, "Task list", task, false))
        e.command(ui, (MdCommand){.kind = <task>});
    }
    ui.menu_separator();
    selected = _draw_block_items(e, ui, block, false);
    close_menu |= selected;
  }
  if (close_menu) {
    ui.popover_close("format-menu");
    e.block_menu_open = false;
  }
  draw_link_popover(e, ui);
  if (selected) {
    e.block_menu_open = false;
    e.restore_focus();
  }
}

static void draw_file_menu(MdEditor e, Ui ui) {
  bool was_open = e.file_menu_open;
  e.file_menu_open = false;
  const MdFileMenu *config = e.file_menu;
  if (config && !config->count) { e.file_control = (cui_rect){0}; return; }
  ui.disabled (e.disabled)
  ui.menu ("File", icon: file_text, icon_only: true, variant: ghost,
           placement: bottom_start, width: 218) {
    e.file_menu_open = true;
    if (!config) {
      if (ui.menu_item("Clear", icon: file, disabled: e.read_only))
        e.command(ui, (MdCommand){.kind = <clear>});
    } else for (int i = 0; i < config->count; i++) {
      const MdFileMenuItem *item = config->items + i;
      ui.push_id_int(i);
      bool clear = item->action == <clear>;
      if (ui.menu_item(item->label, icon: item->icon, shortcut: item->shortcut,
          disabled: item->disabled || (clear && e.read_only))) {
        if (clear) e.command(ui, (MdCommand){.kind = <clear>});
        else e.file_action = item->action;
      }
      ui.pop_id();
    }
  }
  if (!e.file_menu_open) {
    e.file_control = ui.last_rect();
    ui.flyout_mark();
  }
  if (was_open && !e.file_menu_open) e.restore_focus();
}

// The host draws the open sidebar's own Hide button at this same position.
static void draw_sidebar_tool(MdEditor e, Ui ui) {
  if (!e.sidebar_toggle) { e.sidebar_control = (cui_rect){0}; return; }
  if (md_tool(ui, CUI_ICON_PANEL_LEFT, "Show sidebar", false, false))
    e.sidebar_toggled = true;
  e.sidebar_control = ui.last_rect();
}

static void draw_history_tools(MdEditor e, Ui ui) {
  MdDocument d = e.document;
  if (md_tool(ui, CUI_ICON_UNDO_2, "Undo", false, d.history.at <= 0))
    e.command(ui, (MdCommand){.kind = <undo>});
  e.undo_control = ui.last_rect();
  bool redo_unavailable = d.history.at >= d.history.count;
  if (md_tool(ui, CUI_ICON_REDO_2, "Redo", false, redo_unavailable))
    e.command(ui, (MdCommand){.kind = <undo>, .argument = 1});
  e.redo_control = ui.last_rect();
}

// The Find tool opens and closes the query field in the toolbar.
static void draw_find_tool(MdEditor e, Ui ui) {
  bool open = e.find_bar.open;
  if (md_tool(ui, CUI_ICON_SEARCH, "Find", open, e.disabled)) {
    if (open) close_find(e, ui, true);
    else open_find(e);
  }
  e.find_control = ui.last_rect();
}

static void draw_find_row(MdEditor e, Ui ui, cui_size width) {
  ui.row (width: width, height: fill, gap: 3, align: center)
    draw_find_controls(e, ui, false);
}

static void draw_view_tools(MdEditor e, Ui ui) {
  if (e.save_completed) {
    e.saved_until = ui.time() + 1.6;
    e.save_completed = false;
  }
  if (e.save_enabled) e.saved_until = 0;
  bool recent = ui.time() < e.saved_until;
  if (glyph_button(ui, recent ? CUI_ICON_CHECK : CUI_ICON_SAVE, "Save",
      false, !e.save_enabled || e.disabled || e.read_only, recent)) e.file_action = <save>;
  if (recent) ui.request_wakeup(e.saved_until - ui.time());
  e.save_control = ui.last_rect();
  if (draw_copy_tool(e, ui)) {
    e.request_focus();
    e.reveal = false;
  }
  e.copy_control = ui.last_rect();
  draw_appearance_tool(e, ui);
}

static float toolbar_min_width(MdEditor e, Ui ui) =>
  MD_TOOLBAR_NARROW_WIDTH + ui.theme_get().control_sm + 2 +
    15 * fmaxf(0, ui.theme_get().control_sm - 30);

static void draw_toolbar(MdEditor e, Ui ui) {
  bool hidden = e.auto_hide && e.toolbar_hidden && !e.find_bar.open &&
                !e.block_menu_open && !e.link_dialog.open && !e.appearance_open && !e.file_menu_open;
  bool find = e.find_bar.open;
  e.toolbar_alpha = ui.animate(ui.make_id("toolbar-opacity"), hidden ? 0 : 1);
  ui.column (width: fill, height: e.toolbar_height, bg: surface,
             opacity: fmaxf(0.001f, e.toolbar_alpha)) {
    ui.id ("toolbar") ui.column (id: "toolbar-strip", width: fill,
                                 height: e.toolbar_height - 1, gap: 0) {
      if (!hidden || e.toolbar_alpha > 0.01f) {
        bool narrow = e.narrow_toolbar;
        bool inline_find = find && !narrow;
        bool large = ui.theme_get().control_sm > 30;
        bool tight = narrow && (e.stacked_tools || large || ui.viewport_size().x < 342);
        ui.row (width: fill, height: (find && narrow ? 36 : 41) + (large ? 8 : 0),
                pad_left: 6, pad_right: tight ? 6 : 18, gap: 2) {
          draw_sidebar_tool(e, ui);
          draw_file_menu(e, ui);
          draw_history_tools(e, ui);
          draw_find_tool(e, ui);
          if (inline_find) draw_find_row(e, ui, CUI_FILL);
          else {
            if (!tight) md_tool_divider(ui);
            e.format_control = (cui_rect){0};
            ui.disabled (e.disabled || e.read_only) {
              if (narrow) draw_format_menu(e, ui);
              else draw_formatting_tools(e, ui);
            }
            ui.spacer();
          }
          if (!e.stacked_tools) {
            if (!narrow || (!tight && !e.touch_tools)) md_tool_divider(ui);
            draw_view_tools(e, ui);
          }
        }
        if (e.stacked_tools) {
          ui.row (width: fill, height: ui.theme_get().control_md + 2, gap: 2, align: center) {
            ui.spacer();
            draw_view_tools(e, ui);
          }
        }
        if (find && narrow)
          ui.row (width: fill, height: 36, pad_left: 6, pad_right: 18, gap: 2)
            draw_find_row(e, ui, CUI_FILL);
      }
    }
    if (hidden) ui.id ("toolbar") draw_link_popover(e, ui);
    ui.id ("toolbar")
      e.toolbar_rect = ui.get_rect(ui.make_id("toolbar-strip"));
    ui.box (width: fill, height: 1, bg: border_subtle) { }
  }
}

static void draw_status_bar(MdEditor e, Ui ui, MdEditorOptions options, bool changed) {
  MdDocument d = e.document;
  const char *text = e.source_view ? d.source.text : d.content.text;
  int length = e.source_view ? d.source.length : d.content.length;
  int cursor = e.source_view ? d.source.cursor : d.cursor;
  int lines = 1, words = 0, characters = 0, line = 1, column = 1;
  bool word = false;
  for (int at = 0; at < length; at = md_next(text, length, at)) {
    characters++;
    bool next = !isspace((unsigned char)text[at]);
    if (next && !word) words++;
    word = next;
    if (text[at] == '\n') {
      lines++;
      if (at < cursor) { line++; column = 1; }
    } else if (at < cursor) column++;
  }
  String status = options.status_text;
  if (!options.host_status) {
    if (changed && options.saved) status = "Modified";
    else if (!status && options.saved) status = "Saved";
  }
  // Hints are quieter than status and come only from the editor's own controls.
  String hint = ui.hover_hint();
  cui_vec2 mouse = ui.mouse_pos();
  bool inside = mouse.x >= e.rect.x && mouse.x < e.rect.x + e.rect.w &&
    mouse.y >= e.rect.y && mouse.y < e.rect.y + e.rect.h;
  bool hinted = hint && hint.len() && inside;
  if (hinted) status = hint;
  cui_theme *theme = ui.theme_get();
  float region = fmaxf(0, (e.rect.w - 48) / 3);
  ui.box (width: fill, height: 1, bg: border_subtle) { }
  // A narrow pane has room for one line. Give save feedback priority.
  if (e.rect.w < 340) {
    ui.row (id: "editor-status", width: fill, height: 31, pad_left: 6, pad_right: 6) {
      if (status && status.len()) {
        ui.text(status, width: fill, nowrap: true, size: theme.text_sm, color: text_secondary);
      } else {
        ui.text(String.format("Ln %d, Col %d", line, column), width: fill, nowrap: true,
          size: theme.text_sm, color: text_secondary);
        ui.text(String.format("%d words", words), width: fill, nowrap: true, align: right,
          size: theme.text_sm, color: text_secondary);
      }
    }
    return;
  }
  ui.row (id: "editor-status", width: fill, height: 31,
          pad_left: 16, pad_right: 16, gap: 8) {
    ui.row (id: "footer-left", width: region, gap: 8, clip: true) {
      String caret = String.format("Ln %d, Col %d", line, column);
      float size = theme.text_sm * theme.font_scale;
      float caret_width = ui.measure_text(CUI_FONT_BODY, size, caret, caret.len()).width;
      if (options.file_name) {
        float name_width = ui.measure_text(CUI_FONT_BODY, size,
          options.file_name, options.file_name.len()).width;
        ui.text(options.file_name, size: theme.text_sm, color: text_secondary,
                width: fmaxf(0, fminf(name_width, region - caret_width - 8)), nowrap: true);
      }
      ui.text(caret,
              size: theme.text_sm, color: text_secondary, tabular: true);
    }
    ui.box (id: "footer-status", width: region, clip: true) {
      ui.text(status, width: fill, nowrap: true, align: center,
              size: theme.text_sm, color: hinted ? text_muted : text_secondary);
    }
    ui.box (id: "footer-totals", width: region, clip: true) {
      String totals = e.rect.w < 1000
        ? String.format("%d L / %d W / %d C", lines, words, characters)
        : String.format("%d lines / %d words / %d chars", lines, words, characters);
      ui.text(totals, width: fill, nowrap: true, align: right,
              size: theme.text_sm, color: text_secondary, tabular: true);
    }
  }
}

static void reveal_caret(MdEditor e, Ui ui) {
  bool find = e.find_bar.open && e.find_bar.reveal;
  int review = review_target(e);
  if ((!e.reveal && !find && review < 0) || e.viewport.h <= 0 || !e.layout.line_count) return;
  MdDocument d = e.document;
  int at = review >= 0 ? review : find ? find_match_start(&e.find_bar)
                : e.source_view ? d.source.cursor : d.cursor;
  MdPosition pos = review >= 0 || find ? e.layout.positions[at]
                        : layout_caret(e, at, editor_caret_row(e, at));
  float top = e.rect.y + pos.y;
  float offset = e.viewport.y - e.rect.y;
  bool toolbar_shown = e.toolbar_alpha > 0.1f;
  float safe_top = e.viewport.y + (e.has_toolbar && toolbar_shown ? e.toolbar_height : 0);
  float safe_bottom = e.viewport.y + e.viewport.h - bottom_bar_height(e, toolbar_shown);
  if (top < safe_top)
    ui.scroll_to("document-scroll", fmaxf(0, offset + top - safe_top - 10));
  else if (top + pos.h > safe_bottom)
    ui.scroll_to("document-scroll", offset + top + pos.h - safe_bottom + 10);
  e.review.reveal = e.reveal = e.find_bar.reveal = false;
}

// A stationary pointer outside the viewport continues extending selection.
static void autoscroll_selection(MdEditor e, Ui ui) {
  if (!e.pointer.dragging || e.viewport.h <= 0) return;
  cui_vec2 mouse = ui.mouse_pos();
  double now = ui.time();
  float elapsed = fminf(0.05f, fmaxf(0, (float) (now - e.pointer.drag_time)));
  e.pointer.drag_time = now;
  float bottom = e.viewport.y + e.viewport.h;
  float outside = mouse.y < e.viewport.y ? mouse.y - e.viewport.y
                : mouse.y > bottom ? mouse.y - bottom : 0;
  if (!outside) return;
  float speed = fminf(900, 120 + fabsf(outside) * 8) * (outside < 0 ? -1 : 1);
  float offset = e.viewport.y - e.rect.y + speed * elapsed;
  if (e.source_view) e.scroll_to(ui, offset);
  else ui.scroll_to("document-scroll", fmaxf(0, offset));
  MdEditor.extend_drag(e, mouse);
  ui.request_wakeup(1.0f / 60);
}
