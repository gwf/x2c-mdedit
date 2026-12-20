#include "app.x"
#include "examples-text.h"

void md_document_test_pause(void);
void md_document_test_finish(int result);
void md_session_test_fail_next_write(void);
static int checks, failures;

static void expect(bool condition, const char *label) {
  checks++;
  if (condition) return;
  failures++;
  fprintf(stderr, "Session app FAIL: %s\n", label);
}

static void complete(FileOp operation) {
  for (int i = 0; operation.poll() == <pending> && i < 4000; i++) md_document_test_pause();
  if (operation.poll() != <done> || operation.result().status != <ok>) abort();
}

static void frame(MdApp app, Offscreen screen) {
  screen.begin();
  app.draw(screen.ui());
  screen.end();
}

static void settle(MdApp app, Offscreen screen) {
  for (int i = 0; i < 4000; i++) {
    frame(app, screen);
    if (!app.session_action && !app.session_phase && !app.file.busy() && !app.notes.trash.action) return;
    if (md_browser()) md_document_test_pause();
    else {
      struct timespec delay = {0, 1000000};
      nanosleep(&delay, NULL);
    }
  }
  fprintf(stderr, "%s\n", %"Session app timed out with $(app.session_action) / $(app.session_phase)");
  abort();
}

static const char *const link_source = "[one](https://example.test/original)";

static void edit(MdApp app, Offscreen screen, const char *bytes, int remove) {
  expect(app.editor.document.source_replace(0, remove, bytes, strlen(bytes), false), "edit was accepted");
  frame(app, screen);
}

static void draw_sidebar_frames(MdApp app, Offscreen screen) {
  // The rail reads the host buffer before the editor updates it. Give the
  // scroll region a frame to resolve its new layout before inspecting it.
  for (int i = 0; i < 3; i++) frame(app, screen);
}

static bool modified_rows_fit(MdApp app) {
  cui_rect list = app.notes.modified_list, last = app.notes.modified_last;
  return list.h > 0 && last.h > 0 && last.y >= list.y &&
    last.y + last.h <= list.y + list.h + 1 &&
    last.y + last.h <= app.notes.footer_rect.y + 1;
}

static void choose_view(MdApp app, Offscreen screen, int view);

static void check_tall_modified_section(MdApp app, Offscreen screen) {
  MdSession existing = app.sessions;
  for (int i = 0; i < 24; i++) {
    MdSession slot = MdSession.new();
    snprintf(slot.id, sizeof slot.id, "layout-test-%d", i);
    slot.name = strdup(%"Draft $i");
    slot.dirty = true;
    slot.next = app.sessions;
    app.sessions = slot;
    if (i == 5) {
      draw_sidebar_frames(app, screen);
      expect(app.notes.modified_list.h > 126 && modified_rows_fit(app),
        "a long modified list grows to show every row when there is space");
    }
  }
  draw_sidebar_frames(app, screen);
  Ui ui = screen.ui();
  ui.set_reduced_motion(true);
  float top = app.notes.modified_list.y;
  ui.input_mouse_move(app.notes.rect.x + app.notes.rect.w / 2, top + 100);
  ui.input_scroll(0, -5);
  draw_sidebar_frames(app, screen);
  float scrolled = app.notes.modified_list.y;
  choose_view(app, screen, MD_VIEW_NOTES);
  choose_view(app, screen, MD_VIEW_MODIFIED);
  expect(scrolled < top - 40 && fabsf(app.notes.modified_list.y - scrolled) < 2,
    "Modified retains its scroll position across view switches");
  while (app.sessions != existing) {
    MdSession slot = app.sessions;
    app.sessions = slot.next;
    slot.close();
  }
  draw_sidebar_frames(app, screen);
}

static void click_sidebar(Offscreen screen, cui_rect rect, int button) {
  Ui ui = screen.ui();
  ui.input_mouse_move(rect.x + rect.w / 2, rect.y + rect.h / 2);
  ui.input_mouse_button(button, true);
  ui.input_mouse_button(button, false);
}

static void hover_sidebar(MdApp app, Offscreen screen, cui_rect rect) {
  Ui ui = screen.ui();
  ui.input_mouse_move(rect.x + rect.w / 3, rect.y + rect.h / 2);
  draw_sidebar_frames(app, screen);
}

static void choose_view(MdApp app, Offscreen screen, int view) {
  click_sidebar(screen, app.notes.view_controls[view], CUI_MOUSE_LEFT);
  draw_sidebar_frames(app, screen);
}

static void resize_collection_picker(MdApp app, Offscreen screen, float delta) {
  Ui ui = screen.ui();
  cui_rect picker = app.notes.collection_viewport;
  float x = picker.x + picker.w / 2, y = picker.y + picker.h + MD_COLLECTION_PAD;
  ui.input_mouse_move(x, y);
  frame(app, screen);
  ui.input_mouse_button(CUI_MOUSE_LEFT, true);
  frame(app, screen);
  ui.input_mouse_move(x, y + delta);
  frame(app, screen);
  ui.input_mouse_button(CUI_MOUSE_LEFT, false);
  draw_sidebar_frames(app, screen);
}

static void settle_pins(MdApp app, Offscreen screen) {
  for (int i = 0; i < 4000 && app.notes.pins.op; i++) {
    frame(app, screen);
    if (app.notes.pins.op) {
      if (md_browser()) md_document_test_pause();
      else {
        struct timespec delay = {0, 1000000};
        nanosleep(&delay, NULL);
      }
    }
  }
  expect(!app.notes.pins.op && app.notes.pins.loaded && !app.notes.pins.warning, "pins are ready");
  draw_sidebar_frames(app, screen);
}

static void check_pins(MdApp app, Offscreen screen, String folder) {
  MdNotes pane = app.notes;
  settle_pins(app, screen);
  expect(pane.first_note.h > 0 && pane.collections_control.h > 0 && pane.section_title.h > 0 &&
    pane.view_controls[MD_VIEW_NOTES].h > 0 && !pane.first_pin.h,
    "the toolbar and fixed picker rows are available with no pins or drafts");
  for (int i = MD_VIEW_MODIFIED; i <= MD_VIEW_TRASH; i++) {
    expect(pane.view_controls[i].h > 0, "an empty collection still has a row");
    choose_view(app, screen, i);
    expect(pane.view == MD_VIEW_NOTES, "an empty collection is inactive");
  }
  if (!md_browser()) screen.write_png("builds/navigator-base.png");
  expect(pane.target == pane.document_row && pane.bookmark_control.h && !pane.new_control.h,
    "the open note initially owns the only row actions");
  choose_view(app, screen, MD_VIEW_NOTES);
  expect(!pane.bookmark_control.h && pane.new_control.h > 0,
    "the selected Notes row offers creation and has no bookmark button");
  float initial_picker = pane.collection_viewport.h;

  Path external = md_browser() ? folder + "/Reference" : Path.join(Path.dirname(folder), "Reference");
  if (!md_browser()) Path.join(external, "Empty folder").make_dirs();
  auto FileOp opening = FileStore.open((FileStoreOptions){Symbol.new(md_storage_backend()), external});
  complete(opening);
  auto FileStore reference = opening.take_store();
  auto FileOp entry = reference.create("Reference.md", "# Reference", 11);
  complete(entry);
  if (md_browser()) {
    auto FileOp folders = reference.create(".folders", "Empty folder\n", 13);
    complete(folders);
  }
  pane.pins.pin(external, "");
  settle_pins(app, screen);
  expect(fabsf(pane.collection_viewport.h - initial_picker - MD_NAV_ROW_HEIGHT) < 2,
    "the divider moves to keep a newly added pin visible when the picker fits its rows");
  cui_rect note_b = pane.first_note;
  note_b.y += note_b.h;
  hover_sidebar(app, screen, note_b);
  expect(!pane.bookmark_control.h && pane.new_control.h, "hover leaves actions on the selected collection");
  click_sidebar(screen, note_b, CUI_MOUSE_LEFT);
  settle(app, screen);
  draw_sidebar_frames(app, screen);
  expect(!pane.new_control.h && pane.target == pane.document_row &&
    !strcmp(app.file.name, "B.md"), "selecting B opens it and transfers the actions");
  expect(pane.bookmark_control.h > 0 && pane.bookmark_control.x >= note_b.x &&
    pane.bookmark_control.x + pane.bookmark_control.w <= note_b.x + note_b.w + 1,
    "a document row contains its bookmark action within its full width");
  cui_id selected_note = pane.target;
  click_sidebar(screen, pane.reload_control, CUI_MOUSE_LEFT);
  frame(app, screen);
  // The click queues the reload before the next frame replaces the old root.
  for (int i = 0; i < 300 && (pane.tree().pending_folder || !pane.tree().root.loaded); i++) {
    frame(app, screen);
    md_document_test_pause();
  }
  draw_sidebar_frames(app, screen);
  expect(pane.target == selected_note && pane.target == pane.document_row &&
    pane.bookmark_control.h > 0 && !pane.new_control.h,
    "Reload preserves the selected document and its actions");
  click_sidebar(screen, pane.bookmark_control, CUI_MOUSE_LEFT);
  frame(app, screen);
  settle_pins(app, screen);
  pane.pins.pin(folder, "B.md");
  expect(pane.pins.items.length == 2 && pane.pins.has_pin(folder, "B.md") && !pane.pins.op,
    "the bookmark pins B and repeat requests keep a single shortcut");
  expect(pane.view == MD_VIEW_NOTES && pane.first_pin.h > 0 &&
    pane.first_pin.y > pane.view_controls[MD_VIEW_TRASH].y && !app.has_modified(),
    "pin shortcuts are available directly from Notes");
  click_sidebar(screen, pane.first_note, CUI_MOUSE_LEFT);
  settle(app, screen);
  draw_sidebar_frames(app, screen);
  expect(!strcmp(app.file.name, "A.md") && !pane.selected_pin.h && pane.target == pane.document_row,
    "selecting A leaves the duplicate pin unselected");
  float full_picker = pane.collection_viewport.h, first_pin_y = pane.first_pin.y;
  resize_collection_picker(app, screen, -58);
  expect(pane.collection_viewport.h < full_picker - 50 && pane.collection_height_limit > 0,
    "dragging the divider up gives the contents more space");
  Ui rail = screen.ui();
  cui_rect viewport = pane.collection_viewport;
  rail.input_mouse_move(viewport.x + viewport.w / 2, viewport.y + viewport.h / 2);
  rail.input_scroll(0, -6);
  draw_sidebar_frames(app, screen);
  expect(pane.first_pin.y < first_pin_y - 30, "the compact collection picker scrolls to its pins");
  resize_collection_picker(app, screen, 90);
  expect(fabsf(pane.collection_viewport.h - full_picker) < 2 && !pane.collection_height_limit &&
    fabsf(pane.first_pin.y - first_pin_y) < 2, "dragging down to show every row restores automatic sizing");
  click_sidebar(screen, pane.first_pin, CUI_MOUSE_LEFT);
  for (int i = 0; i < 300; i++) {
    frame(app, screen);
    if (pane.pinned_folder.root && pane.pinned_folder.root.loaded && pane.first_note.h > 0) break;
    md_document_test_pause();
  }
  expect(pane.browsing_pin() && pane.pinned_folder.root &&
    !strcmp(pane.pinned_folder.root.path, external) && pane.first_note.h > 0 &&
    pane.first_folder.h > 0 && pane.selected_pin.h > 0 && pane.section_title.h > 0 &&
    !strcmp(pane.library.root.path, folder) && !strcmp(app.file.name, "A.md"),
    "a folder pin opens directly below the picker and keeps the Home tree and editor");
  expect(fabsf(pane.first_pin.x - pane.view_controls[MD_VIEW_NOTES].x) < 1 &&
    fabsf(pane.first_note.x - pane.first_pin.x) < 1 &&
    fabsf(pane.first_folder.x - pane.first_note.x) < 1,
    "picker rows, root-level folders and root-level notes share one alignment");
  float folder_heading_x = pane.section_title.x;
  float file_y = pane.first_note.y;
  MdNoteNode empty = pane.pinned_folder.root.children;
  click_sidebar(screen, pane.first_folder, CUI_MOUSE_LEFT);
  for (int i = 0; i < 300 && !empty.loaded; i++) {
    frame(app, screen);
    md_document_test_pause();
  }
  draw_sidebar_frames(app, screen);
  expect(empty.open && empty.loaded && !empty.children && fabsf(file_y - pane.first_note.y) < 1,
    "opening an empty subfolder adds no child row");
  click_sidebar(screen, pane.first_folder, CUI_MOUSE_LEFT);
  draw_sidebar_frames(app, screen);
  click_sidebar(screen, pane.first_icon, CUI_MOUSE_LEFT);
  draw_sidebar_frames(app, screen);
  expect(!strcmp(pane.pinned_folder.root.path, Path.join(external, "Empty folder")) &&
    fabsf(pane.section_title.x - folder_heading_x) < 1,
    "drilling into a folder keeps the breadcrumb at the folder title inset");
  cui_rect parent = pane.path_control;
  parent.w = 40;
  click_sidebar(screen, parent, CUI_MOUSE_LEFT);
  for (int i = 0; i < 300; i++) {
    frame(app, screen);
    if (!strcmp(pane.pinned_folder.root.path, external) && pane.pinned_folder.root.loaded && pane.first_note.h) break;
    md_document_test_pause();
  }
  expect(!strcmp(pane.pinned_folder.root.path, external) && pane.first_note.h > 0,
    "the leading breadcrumb returns to the pinned folder and loads its contents");
  if (!md_browser()) screen.write_png("builds/navigator-pinned-folder.png");
  choose_view(app, screen, MD_VIEW_NOTES);
  click_sidebar(screen, pane.new_control, CUI_MOUSE_LEFT);
  draw_sidebar_frames(app, screen);
  expect(pane.view == MD_VIEW_NOTES && pane.naming && pane.name_field.h > 0 &&
    !strcmp(pane.naming_location, folder), "the Notes plus starts a note in the base from a pinned folder");
  app.command(<unname>);
  draw_sidebar_frames(app, screen);
  expect(!strcmp(pane.library.root.path, folder) && pane.first_note.h > 0,
    "returning to the base still shows its own file tree");
  click_sidebar(screen, pane.first_pin, CUI_MOUSE_LEFT);
  draw_sidebar_frames(app, screen);
  expect(pane.browsing_pin() && pane.first_note.h > 0, "the folder pin can be revisited directly");
  click_sidebar(screen, pane.collections_control, CUI_MOUSE_LEFT);
  draw_sidebar_frames(app, screen);
  expect(pane.collections_hidden && pane.browsing_pin() && pane.first_note.h > 0 &&
    !pane.first_pin.h && !pane.view_controls[MD_VIEW_NOTES].h,
    "hiding the picker keeps the selected folder and hides every picker row");
  click_sidebar(screen, pane.collections_control, CUI_MOUSE_LEFT);
  draw_sidebar_frames(app, screen);
  choose_view(app, screen, MD_VIEW_NOTES);
  cui_rect first_pin = pane.first_pin, second_pin = first_pin;
  second_pin.y += second_pin.h;
  hover_sidebar(app, screen, second_pin);
  expect(pane.pin_grip.h > 0 && pane.pin_grip.x >= second_pin.x &&
    pane.pin_grip.x + pane.pin_grip.w < second_pin.x + MD_NAV_LABEL_PAD && !pane.trash_control.h,
    "a hovered document pin shows its grip on the left and has no Trash action");
  Ui ui = screen.ui();
  ui.input_mouse_move(pane.pin_grip.x + pane.pin_grip.w / 2, pane.pin_grip.y + pane.pin_grip.h / 2);
  ui.input_mouse_button(CUI_MOUSE_LEFT, true);
  frame(app, screen);
  ui.input_mouse_move(first_pin.x + first_pin.w / 2, first_pin.y + 4);
  frame(app, screen);
  ui.input_mouse_button(CUI_MOUSE_LEFT, false);
  frame(app, screen);
  settle_pins(app, screen);
  const MdPin *reordered = pane.pins.items.bytes;
  expect(!strcmp(reordered[0].name, "B.md") && !reordered[1].name[0],
    "dropping a pin above another changes their order without opening either");
  click_sidebar(screen, pane.first_pin, CUI_MOUSE_LEFT);
  settle(app, screen);
  draw_sidebar_frames(app, screen);
  expect(pane.view == MD_VIEW_PIN_DOCUMENT && app.file.name && !strcmp(app.file.name, "B.md") &&
    pane.selected_pin.h > 0 && !pane.first_note.h && !pane.modified_list.h,
    "the document pin selects itself and replaces the prior collection's contents");
  expect(!pane.outline_row.h && !app.editor.outline().length, "a note with no headings has an empty outline");

  String outline_fixture = "# **First**\n\n" + "Paragraph.\n\n".repeat(64)
    + "## Second\n\n```md\n# Inside a fence\n```\n";
  edit(app, screen, outline_fixture, strlen("B\n"));
  draw_sidebar_frames(app, screen);
  Block rows = app.editor.outline();
  const MdHeading *heading = rows.bytes;
  expect(rows.length == 2 && heading[0].length == 5 && heading[1].level == 1 && pane.outline_row.h > 0,
    "the live outline uses parsed heading text and levels and excludes fenced text");
  expect(fabsf(pane.outline_row.x - folder_heading_x) < 1 &&
    pane.collections_control.x < pane.back_control.x && pane.reload_control.x < pane.toggle_control.x,
    "the first outline heading lines up with the folder title and the sidebar toggles flank navigation");

  click_sidebar(screen, pane.collections_control, CUI_MOUSE_LEFT);
  draw_sidebar_frames(app, screen);
  expect(pane.collections_hidden && pane.view == MD_VIEW_PIN_DOCUMENT &&
    !pane.selected_pin.h && pane.outline_row.h > 0, "hiding the picker leaves the pinned note outline visible");
  if (!md_browser()) screen.write_png("builds/navigator-outline.png");
  int caret = app.editor.document.cursor;
  cui_rect second_heading = pane.outline_row;
  second_heading.y += MD_NAV_ROW_HEIGHT;
  click_sidebar(screen, second_heading, CUI_MOUSE_LEFT);
  draw_sidebar_frames(app, screen);
  expect(app.editor.checkpoint_scroll() > 100 && app.editor.document.cursor == caret,
    "a heading scrolls the rendered document without moving the caret");

  app.editor.set_source_view(true);
  draw_sidebar_frames(app, screen);
  click_sidebar(screen, pane.outline_row, CUI_MOUSE_LEFT);
  draw_sidebar_frames(app, screen);
  expect(app.editor.checkpoint_scroll() < 100 && app.editor.document.cursor == caret,
    "a heading also scrolls the Markdown source view");
  app.editor.set_source_view(false);
  app.editor.document.undo(false);
  draw_sidebar_frames(app, screen);
  expect(pane.view == MD_VIEW_PIN_DOCUMENT && !pane.outline_row.h && !app.editor.outline().length,
    "undo removes the headings from the live outline");
  click_sidebar(screen, pane.collections_control, CUI_MOUSE_LEFT);
  draw_sidebar_frames(app, screen);
  expect(pane.selected_pin.h > 0 && pane.view == MD_VIEW_PIN_DOCUMENT,
    "showing the picker again restores the document's visible selection");
  expect(pane.back_control.w && pane.forward_control.w && pane.reload_control.w,
    "the navigation controls remain visible for a pinned document");
  click_sidebar(screen, pane.reload_control, CUI_MOUSE_LEFT);
  draw_sidebar_frames(app, screen);
  expect(pane.selected_pin.h && !strcmp(app.file.name, "B.md"), "Reload keeps the pinned document selected");
  click_sidebar(screen, pane.back_control, CUI_MOUSE_LEFT);
  settle(app, screen);
  expect(pane.view == MD_VIEW_NOTES && !strcmp(app.file.name, "A.md"),
    "Back returns to the previous document and collection");
  click_sidebar(screen, pane.forward_control, CUI_MOUSE_LEFT);
  settle(app, screen);
  expect(pane.view == MD_VIEW_PIN_DOCUMENT && !strcmp(app.file.name, "B.md"),
    "Forward returns to the pinned document and its outline");
  click_sidebar(screen, pane.back_control, CUI_MOUSE_LEFT);
  settle(app, screen);
  choose_view(app, screen, MD_VIEW_NOTES);
}

static float modified_files_layout(MdApp app, Offscreen screen) {
  MdNotes pane = app.notes;
  expect(pane.first_note.h > 0 && pane.collections_control.h > 0 &&
    pane.view_controls[MD_VIEW_MODIFIED].y < pane.first_note.y,
    "the fixed collection picker sits above the tree");
  click_sidebar(screen, pane.collections_control, CUI_MOUSE_LEFT);
  draw_sidebar_frames(app, screen);
  expect(pane.collections_hidden && !pane.view_controls[MD_VIEW_NOTES].h &&
    pane.collections_control.h > 0 && pane.first_note.h > 0,
    "the toolbar toggle hides the picker without replacing it with a title");
  click_sidebar(screen, pane.collections_control, CUI_MOUSE_LEFT);
  draw_sidebar_frames(app, screen);
  choose_view(app, screen, MD_VIEW_NOTES);
  expect(!pane.path_control.h && pane.new_control.h > 0 && pane.section_title.h > 0 &&
    pane.section_title.y > pane.view_controls[MD_VIEW_NOTES].y && pane.section_title.y < pane.first_note.y &&
    fabsf(pane.new_control.y - pane.view_controls[MD_VIEW_NOTES].y) < 2 &&
    pane.new_control.x > pane.view_controls[MD_VIEW_NOTES].x + pane.view_controls[MD_VIEW_NOTES].w / 2,
    "New Note replaces the duplicate root row and aligns with the Notes picker row");
  edit(app, screen, "", strlen(link_source));
  draw_sidebar_frames(app, screen);
  if (!md_browser()) screen.write_png("builds/navigator-notes.png");
  choose_view(app, screen, MD_VIEW_MODIFIED);
  float one_row = pane.modified_list.h;
  expect(one_row > 0 && modified_rows_fit(app) && app.has_modified() && !pane.first_note.h &&
    pane.section_title.h > 0 && pane.section_title.y < pane.modified_last.y,
    "the first edit reveals Modified and one draft uses its full row");
  if (!md_browser()) screen.write_png("builds/navigator-modified.png");
  choose_view(app, screen, MD_VIEW_NOTES);
  expect(!pane.modified_list.h && app.file.name && !strcmp(app.file.name, "A.md") && app.file.dirty(),
    "switching collections preserves the current note and unsaved changes");
  choose_view(app, screen, MD_VIEW_MODIFIED);
  expect(pane.modified_list.h == one_row, "returning to Modified restores the row");
  return one_row;
}

static void prepare(MdApp app, Offscreen screen, String folder) {
  expect(app.file.name && !strcmp(app.file.name, "A.md"), "initial file opened");
  if (!app.file.name) return;
  app.notes.open = true;
  for (int i = 0; i < 300 && !app.notes.first_note.h; i++) {
    frame(app, screen);
    md_document_test_pause();
  }
  check_pins(app, screen, folder);
  float one_modified_row = modified_files_layout(app, screen);
  app.session_target(<open>, folder, "B.md", NULL);
  settle(app, screen);
  expect(app.file.name && !strcmp(app.file.name, "B.md"), "select B without a save prompt");
  if (!app.file.name) return;
  draw_sidebar_frames(app, screen);
  expect(app.notes.modified_list.h == one_modified_row, "the section includes the paused draft and excludes the clean active file");
  edit(app, screen, "draft ", 0);
  draw_sidebar_frames(app, screen);
  expect(app.notes.modified_list.h > one_modified_row && modified_rows_fit(app),
    "both modified files are shown at their full row heights");
  check_tall_modified_section(app, screen);
  app.session_target(<open>, folder, "A.md", NULL);
  settle(app, screen);
  expect(app.file.name && !strcmp(app.file.name, "A.md") && app.file.dirty() &&
    !strstr(app.file.text.buffer, link_source), "return to A's dirty draft");
  if (md_browser()) {
    char version[33];
    memcpy(version, app.active_session.version, sizeof version);
    edit(app, screen, "uncommitted ", 0);
    md_session_test_fail_next_write();
    app.session_target(<open>, folder, "B.md", NULL);
    settle(app, screen);
    expect(app.file.dialog == <error> && !strcmp(app.file.name, "A.md") &&
      !strcmp(app.file.text.buffer, "uncommitted ") &&
      !strcmp(app.active_session.version, version), "IndexedDB failure leaves the live edit and previous generation");
    app.file.cancel();
    app.editor.document.undo(false);
    frame(app, screen);
  }
  app.editor.document.undo(false);
  frame(app, screen);
  expect(!app.file.dirty() && strstr(app.file.text.buffer, link_source), "Undo restores A's exact saved bytes");
  draw_sidebar_frames(app, screen);
  expect(app.notes.modified_list.h == one_modified_row, "Undo to the saved bytes removes A and leaves B's paused draft");
  app.session_target(<open>, folder, "B.md", NULL);
  settle(app, screen);
  expect(app.file.dirty() && !strcmp(app.file.text.buffer, "draft B\n"),
    "B's pending edit is independent of A");
}

static void recover(MdApp app, Offscreen screen, String folder, FileStore store) {
  settle_pins(app, screen);
  const MdPin *pins = app.notes.pins.items.bytes;
  expect(app.notes.pins.items.length == 2 && !strcmp(pins[0].name, "B.md") &&
    !pins[1].name[0], "restart preserves the pin order");
  app.notes.open = true;
  draw_sidebar_frames(app, screen);
  cui_rect folder_pin = app.notes.first_pin;
  folder_pin.y += folder_pin.h;
  click_sidebar(screen, folder_pin, CUI_MOUSE_LEFT);
  draw_sidebar_frames(app, screen);
  click_sidebar(screen, app.notes.bookmark_control, CUI_MOUSE_LEFT);
  frame(app, screen);
  settle_pins(app, screen);
  expect(app.notes.pins.items.length == 1 && app.notes.pins.has_pin(folder, "B.md"),
    "unpinning removes only the selected shortcut");
  app.notes.open = true;
  app.notes.view = MD_VIEW_MODIFIED;
  expect(app.file.name && !strcmp(app.file.name, "B.md") &&
    !strcmp(app.file.text.buffer, "draft B\n"), "restart recovers B's draft");
  if (md_browser()) {
    md_session_test_fail_next_write();
    app.command(<save>);
    settle(app, screen);
    expect(app.save_checkpoint_failed && app.file.dialog == <error> && app.file.dirty(),
      "failed save checkpoint exposes the explicit save fallback");
    app.save_without_checkpoint();
    settle(app, screen);
    expect(!app.file.dirty(), "explicit save fallback still saves the document");
  }
  app.command(<save>);
  settle(app, screen);
  expect(!app.file.dirty() && !app.file.dialog, "resumed B saves through conditional file storage");
  draw_sidebar_frames(app, screen);
  expect(!app.notes.modified_list.h && app.notes.view_controls[MD_VIEW_MODIFIED].h > 0 &&
    app.notes.view == MD_VIEW_NOTES, "saving the last draft disables Modified and returns to Notes");
  choose_view(app, screen, MD_VIEW_MODIFIED);
  expect(app.notes.view == MD_VIEW_NOTES, "Modified cannot be selected after the last draft is saved");
  auto FileOp old = store.read("A.md", 4096);
  complete(old);
  auto FileOp external = store.replace("A.md", old.result().version, "Changed elsewhere.\n", 19);
  complete(external);
  app.session_target(<open>, folder, "A.md", NULL);
  settle(app, screen);
  expect(app.file.name && !strcmp(app.file.name, "A.md") && !app.file.dirty() &&
    strstr(app.file.text.buffer, link_source), "restart restored clean A and its saved bytes");
  app.command(<save>);
  expect(app.file.dialog == <conflict>, "restored A detects a newer saved file");
  app.file.cancel();
  app.editor.document.undo(true);
  frame(app, screen);
  expect(app.file.dirty() && !strstr(app.file.text.buffer, link_source), "Redo survived while A was clean");
  app.editor.document.undo(false);
  frame(app, screen);
  app.command(<close>);
  settle(app, screen);
  expect(app.file.name && !strcmp(app.file.name, "B.md"), "closing clean A selects another session");
  auto FileOp a = store.read("A.md", 4096);
  auto FileOp b = store.read("B.md", 4096);
  complete(a); complete(b);
  expect(!strcmp(a.result().bytes, "Changed elsewhere.\n") && !strcmp(b.result().bytes, "draft B\n"),
    "Save updated B and the external edit to A survived");
}

static void save_as_intent(MdApp app, Offscreen screen, String folder) {
  expect(app.active_session && app.file.name && !strcmp(app.file.name, "B.md"),
    "Save As starts from recovered B");
  if (!app.active_session) return;
  edit(app, screen, "submitted ", 0);
  app.file.choose(<save>);
  for (int i = 0; app.file.busy() && i < 4000; i++) {
    app.file.tick();
    md_document_test_pause();
  }
  app.file.select_location(folder, "Copy.md");
  for (int i = 0; app.file.phase != <intent> && app.file.busy() && i < 4000; i++) {
    app.file.tick();
    md_document_test_pause();
  }
  expect(app.file.phase == <intent>, "Save As waits for a durable pending submission");
  if (app.file.phase != <intent>) return;
  expect(app.editor.document.source_replace(0, 0, "later ", 6, false),
    "another edit arrives after Save As captured the submission");
  app.editor.checkpoint_boundary(app.file.text.buffer, app.file.text.capacity);
  MdSessionOp *op = session_checkpoint(app.active_session, app.file, app.editor, 0);
  defer md_session_close(op);
  for (int i = 0; md_session_status(op) == MD_SESSION_PENDING && i < 4000; i++) {
    if (md_browser()) md_document_test_pause();
    else {
      struct timespec delay = {0, 1000000};
      nanosleep(&delay, NULL);
    }
  }
  expect(md_session_status(op) == MD_SESSION_OK, "the pending Save As and newer draft committed");
  if (md_session_status(op) != MD_SESSION_OK) return;
  app.file.submit_save();
  complete(app.file.operation);
  // End before the app consumes the result or checkpoints the new identity.
}

static void recover_intent(MdApp app, FileStore store) {
  expect(app.file.name && !strcmp(app.file.name, "B.md") &&
    !strcmp(app.file.text.buffer, "later submitted draft B\n") && app.file.dirty(),
    "interrupted Save As retains the later draft under its original identity");
  expect(app.file.status && strstr(app.file.status, "Copy.md"), "recovery identifies the possible destination");
  auto FileOp copy = store.read("Copy.md", 4096);
  complete(copy);
  expect(!strcmp(copy.result().bytes, "submitted draft B\n"), "the actual Save As wrote only the submitted text");
}

// Exercise the native path without a window delegate or an installed update.
static void restart_draft(MdApp app, Offscreen screen) {
  app.file.dialog = <error>;
  app.request_restart(screen.ui());
  frame(app, screen);
  expect(app.restart == <cancel> && app.file.dirty(), "a blocked quit cancels restart");
  app.file.cancel();
  app.editor.select(1, 4);
  app.request_restart(screen.ui());
  settle(app, screen);
  expect(app.restart == <accept>, "restart waits for the new draft checkpoint");
  if (!app.active_session) return;
  auto MdApp resumed = MdApp.new(NULL);
  resumed.start_sessions(NULL, app.active_session.id);
  resumed.resume_focus = true;
  auto Offscreen next = Offscreen.open(840, 620);
  settle(resumed, next);
  frame(resumed, next);
  expect(next.ui().component_has_input(resumed.editor.focus_id), "resumed paper receives typing");
  expect(resumed.active_session && !strcmp(resumed.active_session.id, app.active_session.id) &&
    resumed.file.dirty() && !strcmp(resumed.file.text.buffer, "Untitled draft"),
    "restart resumes the requested draft");
  expect(resumed.editor.document.anchor == 1 && resumed.editor.document.cursor == 4,
    "restart restores the selection");
}

static void untitled(MdApp app, Offscreen screen, String folder) {
  app.command(<new>);
  settle(app, screen);
  expect(!app.file.name && !app.file.text.buffer[0], "New starts a separate blank session");
  edit(app, screen, "Untitled draft", 0);
  if (!md_browser()) restart_draft(app, screen);
  app.proof.toggle_auto(screen.ui().time() + 3600);
  expect(app.proof.automatic == !md_browser(), "only native notes allow automatic review");
  app.session_target(<open>, folder, "B.md", NULL);
  settle(app, screen);
  expect(!app.proof.automatic && !app.proof.auto_due && !app.proof.coedit.job,
    "switching notes ends automatic review");
  MdSession draft = NULL;
  for (MdSession slot = app.sessions; slot; slot = slot.next)
    if (!slot.name && slot.dirty) { draft = slot; break; }
  expect(draft != NULL, "the open session list retains the untitled draft");
  if (!draft) return;
  app.session_target(<open>, NULL, NULL, draft);
  settle(app, screen);
  expect(!app.file.name && app.file.dirty() && !strcmp(app.file.text.buffer, "Untitled draft"),
    "the untitled draft resumes with its text");
  app.command(<save>);
  settle(app, screen);
  app.file.select_location(folder, "Newly named.md");
  settle(app, screen);
  expect(app.active_session == draft && app.file.name && !strcmp(app.file.name, "Newly named.md") &&
    !app.file.dirty(), "first Save As retains the untitled session identity");
}

static int wait_session(MdSessionOp *op) {
  for (int i = 0; md_session_status(op) == MD_SESSION_PENDING && i < 15000; i++) {
    if (md_browser()) md_document_test_pause();
    else {
      struct timespec delay = {0, 1000000};
      nanosleep(&delay, NULL);
    }
  }
  return md_session_status(op);
}

static void production_storage(void) {
  char id[33], version[33];
  if (!md_session_id(id)) abort();
  const unsigned char metadata[] = {0, 0, 0};
  const size_t size = 189 * 1024 * 1024;
  unsigned char *large = xmalloc(size);
  {
    memset(large, 0x58, size);
    large[size - 1] = 0x59;
    MdSessionOp *write = md_session_write(id, NULL, metadata, sizeof metadata, large, size);
    xfree(large);
    defer md_session_close(write);
    bool wrote = wait_session(write) == MD_SESSION_OK;
    expect(wrote, "production backend commits a checkpoint above Chrome's single-value limit");
    if (!wrote) return;
    memcpy(version, md_session_version(write), 33);
  }
  if (md_browser()) {
    md_session_test_fail_next_write();
    MdSessionOp *failed = md_session_write(id, version, metadata, sizeof metadata, "new", 3);
    defer md_session_close(failed);
    expect(wait_session(failed) == MD_SESSION_ERROR, "a transaction abort rejects the full replacement");
  }
  {
    MdSessionOp *read = md_session_read(id);
    defer md_session_close(read);
    bool ready = wait_session(read) == MD_SESSION_OK;
    size_t actual = 0;
    const unsigned char *body = ready ? md_session_body(read, &actual) : NULL;
    expect(body && actual == size && body[0] == 0x58 && body[actual - 1] == 0x59 &&
      !strcmp(md_session_version(read), version), "the previously committed generation remains intact");
  }
  MdSessionOp *first = md_session_write(id, version, metadata, sizeof metadata, "first", 5);
  defer md_session_close(first);
  MdSessionOp *second = md_session_write(id, version, metadata, sizeof metadata, "second", 6);
  defer md_session_close(second);
  int a = wait_session(first), b = wait_session(second);
  expect((a == MD_SESSION_OK && b == MD_SESSION_CONFLICT) ||
    (b == MD_SESSION_OK && a == MD_SESSION_CONFLICT), "exactly one writer can replace the observed version");
  const char *winner = a == MD_SESSION_OK ? md_session_version(first) : md_session_version(second);
  MdSessionOp *remove = md_session_remove(id, winner);
  defer md_session_close(remove);
  expect(wait_session(remove) == MD_SESSION_OK, "remove deletes the winning generation");
}

static const char *const trash_fixture = "0 Trash.md";

static void trash_note(MdApp app, Offscreen screen, String folder, FileStore store) {
  app.notes.open = true;
  for (int i = 0; i < 300 && !app.notes.first_note.h; i++) {
    frame(app, screen);
    md_document_test_pause();
  }
  expect(app.file.name && !strcmp(app.file.name, trash_fixture), "the Trash fixture opened");
  edit(app, screen, "draft ", 0);
  click_sidebar(screen, app.notes.first_note, CUI_MOUSE_LEFT);
  draw_sidebar_frames(app, screen);
  expect(app.notes.trash_control.h > 0, "the document row reveals a Trash button");
  click_sidebar(screen, app.notes.trash_control, CUI_MOUSE_LEFT);
  settle(app, screen);
  draw_sidebar_frames(app, screen);
  expect(app.notes.trash.contains_file(folder, trash_fixture) && !app.file.dialog &&
    (!app.file.name || strcmp(app.file.name, trash_fixture)),
    "moving a dirty note to Trash needs no confirmation and hides its draft from Modified");
  app.session_target(<open>, folder, String.new(trash_fixture), NULL);
  expect(!app.session_action, "a trashed draft cannot reopen through its former path");
  auto FileOp missing = store.read(String.new(trash_fixture), 64);
  while (missing.poll() == <pending>) md_document_test_pause();
  expect(missing.result().status == <not-found>, "Trash removed the original filename");
}

static void restore_note(MdApp app, Offscreen screen, String folder, FileStore store) {
  expect(app.notes.trash.contains_file(folder, trash_fixture) &&
    (!app.file.name || strcmp(app.file.name, trash_fixture)), "restart lists the Trash entry without opening its draft");
  app.notes.open = true;
  draw_sidebar_frames(app, screen);
  choose_view(app, screen, MD_VIEW_TRASH);
  hover_sidebar(app, screen, app.notes.first_note);
  expect(!app.notes.restore_control.h, "hovering a Trash entry cannot reveal Restore");
  click_sidebar(screen, app.notes.first_note, CUI_MOUSE_LEFT);
  draw_sidebar_frames(app, screen);
  expect(app.notes.view == MD_VIEW_TRASH && app.notes.restore_control.h > 0,
    "Trash presents an explicit Restore button");
  auto FileOp occupied = store.create(String.new(trash_fixture), "replacement", 11);
  complete(occupied);
  click_sidebar(screen, app.notes.restore_control, CUI_MOUSE_LEFT);
  settle(app, screen);
  expect(app.notes.trash.contains_file(folder, trash_fixture) && app.file.status_kind == <error>,
    "restore refuses to overwrite an occupied filename");
  auto FileOp collision = store.read(String.new(trash_fixture), 64);
  complete(collision);
  expect(collision.result().length == 11 && !memcmp(collision.result().bytes, "replacement", 11),
    "the file occupying the original name is untouched");
  auto FileOp move = store.move(String.new(trash_fixture), collision.result().version, ".collision-fixture");
  complete(move);
  draw_sidebar_frames(app, screen);
  click_sidebar(screen, app.notes.restore_control, CUI_MOUSE_LEFT);
  settle(app, screen);
  expect(!app.notes.trash.contains_file(folder, trash_fixture), "restore removes the entry from Trash");
  auto FileOp restored = store.read(String.new(trash_fixture), 64);
  complete(restored);
  expect(restored.result().length == 6 && !memcmp(restored.result().bytes, "saved\n", 6),
    "restore returns the original saved Markdown");
  app.session_target(<open>, folder, String.new(trash_fixture), NULL);
  settle(app, screen);
  expect(app.file.dirty() && !app.file.resume_version && !strcmp(app.file.text.buffer, "draft saved\n"),
    "the restored note still owns the unsaved draft");
  app.editor.document.undo(false);
  frame(app, screen);
  expect(!app.file.dirty() && !strcmp(app.file.text.buffer, "saved\n"), "the restored draft retains its undo checkpoint");
}

static void finish_preferences(MdSpelling &s) {
  for (int i = 0; i < 4000 && s.op; i++) {
    s.poll();
    if (s.op) md_document_test_pause();
  }
  expect(!s.op && !s.pending, "spelling preferences settled");
}

static void spelling_preferences(FileStore store, bool preparing) {
  MdSpelling a = {0}, b = {0};
  defer a.close();
  defer b.close();
  a.read(store);
  finish_preferences(a);
  if (preparing) {
    b.read(store);
    finish_preferences(b);
    a.change(<learn>, (MdWord){"graylingville"});
    finish_preferences(a);
    b.change(<learn>, (MdWord){"quilltown"});
    finish_preferences(b);
    expect(md_word_in(b.personal, "graylingville") && md_word_in(b.personal, "quilltown"),
      "concurrent personal dictionary additions survive");
    expect(!b.checks, "old settings leave optional checks off");
    b.change(<capital>, (MdWord){0});
    finish_preferences(b);
    b.change(<spaces>, (MdWord){0});
    finish_preferences(b);
    b.change(<spell>, (MdWord){0});
    finish_preferences(b);
  } else {
    expect(a.checks == (MD_CAPITAL | MD_SPACES), "optional checks survive restart");
    expect(a.spelling_off && md_word_in(a.personal, "graylingville") &&
      md_word_in(a.personal, "quilltown"), "reopen personal dictionary and spelling toggle");
    a.change(<forget>, (MdWord){"quilltown"});
    finish_preferences(a);
    b.read(store);
    finish_preferences(b);
    expect(md_word_in(b.personal, "graylingville") && !md_word_in(b.personal, "quilltown"),
      "remove one personal word");
    auto FileOp bad = store.replace("spelling.json", b.version, "{}", 2);
    complete(bad);
    b.read(store);
    finish_preferences(b);
    expect(b.unreadable && md_word_in(b.personal, "graylingville"),
      "bad preferences preserve last working dictionary");
  }
}

int main(int argc, char **argv) {
  Pool.open();
  defer Pool.close();
  if (argc != (md_browser() ? 2 : 3)) return 2;
  String phase = String.new(argv[1]);
  if (phase == "store") {
    production_storage();
    printf("Session backend: %d checks, %d failures\n", checks, failures);
    md_document_test_finish(failures != 0);
    return failures != 0;
  }
  String folder = md_browser() ? "MDEdit.documents.integration" : session_location(String.new(argv[2]));
  auto FileOp opening = FileStore.open((FileStoreOptions){Symbol.new(md_storage_backend()), folder});
  complete(opening);
  auto FileStore store = opening.take_store();
  if (phase == "prepare") {
    auto FileOp a = store.create("A.md", link_source, strlen(link_source));
    auto FileOp b = store.create("B.md", "B\n", 2);
    complete(a); complete(b);
    if (md_browser()) {
      auto FileOp folders = store.create(".folders", "Archive\nReference\n", 18);
      complete(folders);
    } else {
      Path.join(folder, "Archive").make_dirs();
      Path.join(folder, "Reference").make_dirs();
    }
  }
  if (phase == "trash") {
    auto FileOp fixture = store.create(String.new(trash_fixture), "saved\n", 6);
    complete(fixture);
  }
  MdApp app = auto MdApp.new(NULL);
  app.file.directory.set(folder);
  String name = phase == "prepare" ? "A.md" : phase == "trash" ? String.new(trash_fixture) : "B.md";
  String path = phase == "restore-trash" ? NULL : md_browser() ? name : folder + "/" + name;
  app.start_sessions(path, NULL);
  Offscreen screen = auto Offscreen.open(840, 620);
  screen.ui().set_reduced_motion(true);
  settle(app, screen);
  if (phase == "prepare") prepare(app, screen, folder);
  else if (phase == "recover") recover(app, screen, folder, store);
  else if (phase == "save-as") save_as_intent(app, screen, folder);
  else if (phase == "recover-intent") recover_intent(app, store);
  else if (phase == "untitled") untitled(app, screen, folder);
  else if (phase == "trash") trash_note(app, screen, folder, store);
  else if (phase == "restore-trash") restore_note(app, screen, folder, store);
  else return 2;
  if (phase == "prepare" || phase == "recover") spelling_preferences(store, phase == "prepare");
  printf("Session app: %d checks, %d failures\n", checks, failures);
  md_document_test_finish(failures != 0);
  return failures != 0;
}
