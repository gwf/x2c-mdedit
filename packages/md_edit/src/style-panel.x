static const float MD_TRACK_INSET = 18, MD_TRACK_MIDDLE = 64;
enum { MD_STYLE_TEXT, MD_STYLE_HEADINGS, MD_STYLE_PAGE };
enum { MD_STYLE_MENU, MD_STYLE_EDIT, MD_STYLE_EDIT_DEFAULT, MD_STYLE_RENAME, MD_STYLE_DELETE };

MdAppearance MdAppearance.defaults(void) => MD_DEFAULT_APPEARANCE;
const char *MdAppearance.font_key(MdAppearance appearance) => md_style_font_key(appearance.font_family);
int MdAppearance.font_from_key(const char *key) => md_style_font_index(key);

static const MdAppearancePreset *find_preset(const MdPresetCatalog *catalog, int id) {
  for (int i = 0; i < catalog->count; i++)
    if (catalog->items[i].id == id) return catalog->items + i;
  return NULL;
}

static bool previewing_draft(MdEditor e) {
  return e.presets.mode == MD_STYLE_EDIT || e.presets.mode == MD_STYLE_EDIT_DEFAULT;
}

static const MdAppearance *default_style(const MdPresetCatalog *catalog) {
  return catalog && catalog->default_appearance ? catalog->default_appearance : &MD_DEFAULT_APPEARANCE;
}

static void apply_selected_preset(MdEditor e, Ui ui) {
  const MdPresetCatalog *catalog = e.presets.catalog;
  if (!catalog) return;
  const MdAppearancePreset *preset = find_preset(catalog, catalog->selected_id);
  const MdAppearance *appearance = preset ? &preset->appearance : default_style(catalog);
  bool changed = memcmp(&e.appearance, appearance, sizeof e.appearance) != 0;
  if (changed) e.appearance = *appearance;
  if (changed) reflow_appearance(e, ui);
}

module void configure_presets(MdEditor e, Ui ui, const MdPresetCatalog *catalog) {
  e.presets.catalog = catalog;
  if (!e.appearance_open) {
    e.presets.mode = MD_STYLE_MENU;
    e.presets.open_panel = false;
    e.presets.error[0] = 0;
  }
  if (!previewing_draft(e)) apply_selected_preset(e, ui);
}

void MdEditor.finish_preset_request(MdEditor e, const char *error) {
  snprintf(e.presets.error, sizeof e.presets.error, "%s", error ? error : "");
  if (!error) e.presets.mode = MD_STYLE_MENU;
  if (e.focus_ui) {
    if (error && e.presets.mode == MD_STYLE_MENU)
      e.focus_ui.toast("Could not select style", description: String.new(error), tone: danger);
    e.focus_ui.request_redraw();
  }
}

static float heading_track_x(cui_rect area, float ratio) {
  return area.x + MD_TRACK_INSET + (area.w - 2 * MD_TRACK_INSET) *
    (ratio - MD_HEADING_MIN) / (MD_HEADING_MAX - MD_HEADING_MIN);
}

static cui_rect heading_thumb(cui_rect area, float ratio, int level) {
  float y = area.y + 3 + level * 18 + (level >= 3 ? 11 : 0);
  return (cui_rect){heading_track_x(area, ratio) - 14, y, 28, 17};
}

static void paint_heading_track(Ui ui, cui_rect area, void *user) {
  MdEditor e = *(MdEditor *)user;
  e.heading_track.rect = area;
  cui_color line = ui.color_of(border_strong);
  float axis = area.y + MD_TRACK_MIDDLE;
  ui.draw_rect((cui_rect){area.x + MD_TRACK_INSET, axis - 1,
    area.w - 2 * MD_TRACK_INSET, 2}, (cui_corners){1, 1, 1, 1}, line);
  cui_rect thumbs[6];
  const cui_theme *theme = ui.theme_get();
  for (int i = 0; i < 6; i++) {
    thumbs[i] = heading_thumb(area, md_heading_ratio(theme, &e.appearance, i), i);
    float y = thumbs[i].y + thumbs[i].h / 2;
    ui.draw_rect((cui_rect){thumbs[i].x + 14, fminf(y, axis), 1, fabsf(y - axis)},
      (cui_corners){0}, ui.color_of(border));
  }
  for (int i = 0; i < 6; i++) {
    bool selected = i == e.heading_track.level;
    cui_rect thumb = thumbs[i];
    cui_color outline = selected && cui_focus_visible(ui, e.heading_track.id)
      ? ui.color_of(CUI_TOKEN_COLOR(CUI_TOKEN_FOCUS_RING)) : line;
    ui.draw_rect_border(thumb, (cui_corners){4, 4, 4, 4},
      selected ? ui.color_of(accent_subtle) : ui.color_of(surface), outline, 1);
    char label[] = {'H', '1' + i, 0};
    float size = 10 * theme.font_scale;
    cui_text_metrics metrics = ui.measure_text(CUI_FONT_MEDIUM, size, label, 2);
    ui.draw_text(CUI_FONT_MEDIUM, size,
      (cui_vec2){thumb.x + (thumb.w - metrics.width) / 2,
                 thumb.y + (thumb.h - metrics.line_height) / 2},
      ui.color_of(foreground), label, 2);
  }
}

static void set_heading_ratio(MdEditor e, Ui ui, float proposed) {
  int level = e.heading_track.level;
  const cui_theme *theme = ui.theme_get();
  float lower = level == 5 ? MD_HEADING_MIN : md_heading_ratio(theme, &e.appearance, level + 1);
  float upper = level == 0 ? MD_HEADING_MAX : md_heading_ratio(theme, &e.appearance, level - 1);
  float ratio = fmaxf(lower, fminf(upper, proposed));
  if (ratio == md_heading_ratio(theme, &e.appearance, level)) return;
  for (int i = 0; i < 6; i++)
    e.appearance.heading_scale[i] = md_heading_ratio(theme, &e.appearance, i);
  e.appearance.heading_scale[level] = ratio;
  reflow_appearance(e, ui);
}

static bool start_heading_drag(MdEditor e, Ui ui) {
  cui_rect area = e.heading_track.rect;
  cui_vec2 mouse = ui.mouse_pos();
  if (mouse.x < area.x || mouse.x >= area.x + area.w ||
      mouse.y < area.y || mouse.y >= area.y + area.h) return false;
  const cui_theme *theme = ui.theme_get();
  for (int i = 0; i < 6; i++) {
    float ratio = md_heading_ratio(theme, &e.appearance, i);
    cui_rect thumb = heading_thumb(area, ratio, i);
    if (mouse.x < thumb.x || mouse.x >= thumb.x + thumb.w ||
        mouse.y < thumb.y || mouse.y >= thumb.y + thumb.h) continue;
    e.heading_track.level = i;
    e.heading_track.drag_x = mouse.x;
    e.heading_track.drag_ratio = ratio;
    e.heading_track.dragging = true;
    ui.request_component_focus(e.heading_track.id);
    ui.request_redraw();
    return true;
  }
  return false;
}

module bool heading_track_event(MdEditor e, Ui ui, const cui_input_event *event) {
  if (e.appearance_section != MD_STYLE_HEADINGS ||
      e.heading_track.rect.w <= 2 * MD_TRACK_INSET) return false;
  if (event.kind == CUI_INPUT_MOUSE_LEAVE) e.heading_track.dragging = false;
  if (event.kind == CUI_INPUT_MOUSE_BUTTON && event.button == CUI_MOUSE_LEFT) {
    if (event.down) return start_heading_drag(e, ui);
    if (!e.heading_track.dragging) return false;
    e.heading_track.dragging = false;
    return true;
  }
  if (event.kind == CUI_INPUT_MOUSE_MOVE && e.heading_track.dragging) {
    cui_rect area = e.heading_track.rect;
    float distance = event.position.x - e.heading_track.drag_x;
    float ratio = e.heading_track.drag_ratio + distance * (MD_HEADING_MAX - MD_HEADING_MIN) /
      (area.w - 2 * MD_TRACK_INSET);
    set_heading_ratio(e, ui, fabsf(distance) < 0.5f ? e.heading_track.drag_ratio
      : roundf(ratio * 20) / 20);
    return false;
  }
  if (event.kind != CUI_INPUT_KEY || !event.down ||
      cui_focused_id(ui) != e.heading_track.id || (event.mods & ~CUI_MOD_SHIFT)) return false;
  int level = e.heading_track.level;
  float ratio = md_heading_ratio(ui.theme_get(), &e.appearance, level);
  float step = event.mods & CUI_MOD_SHIFT ? 0.1f : 0.05f;
  switch (event.key) {
    case CUI_KEY_UP: if (level > 0) e.heading_track.level--; break;
    case CUI_KEY_DOWN: if (level < 5) e.heading_track.level++; break;
    case CUI_KEY_LEFT: set_heading_ratio(e, ui, ratio - step); break;
    case CUI_KEY_RIGHT: set_heading_ratio(e, ui, ratio + step); break;
    case CUI_KEY_HOME: set_heading_ratio(e, ui, MD_HEADING_MIN); break;
    case CUI_KEY_END: set_heading_ratio(e, ui, MD_HEADING_MAX); break;
    default: return false;
  }
  ui.request_redraw();
  return true;
}

static bool draw_text_appearance(MdEditor e, Ui ui, MdAppearance &style) {
  bool changed = false;
  // The choice colors the document pane only. "App" follows the host's theme.
  ui.row (width: fill, align: center, justify: between) {
    ui.text("Theme", color: text_secondary);
    if (ui.segmented("Theme", %("App" "Light" "Dark"), style.theme, size: sm))
      changed = true;
  }
  changed |= (cui_step_slider_ex(ui, "Font family", &style.font_family,
    0, MD_FONT_COUNT - 1, &(cui_step_slider_opts){.labels = md_style_font_names()})
    & CUI_WELL_CHANGED) != 0;
  float body = style.body_size ? style.body_size : ui.theme_get().text_body;
  if (e.presets.catalog) {
    if (cui_prop_float_ex(ui, "Body text size", &body,
        &(cui_prop_opts){.min = 12, .max = 24, .step = 1, .suffix = "pt"})) {
      style.body_size = body;
      changed = true;
    }
    changed |= cui_prop_float_ex(ui, "Line spacing", &style.line_spacing,
      &(cui_prop_opts){.min = 1.35f, .max = 2.0f, .step = 0.05f, .suffix = "×"});
    changed |= cui_prop_float_ex(ui, "Paragraph spacing", &style.paragraph_spacing,
      &(cui_prop_opts){.min = 0, .max = 32, .step = 1, .suffix = "pt"});
    return changed;
  }
  if (ui.slider("Body text size", body, 12, 24,
      step: 1, show_value: true, format: "%.0f pt", width: fill)) {
    style.body_size = body;
    changed = true;
  }
  changed |= ui.slider("Line spacing", style.line_spacing, 1.35f, 2.0f,
    step: 0.05f, show_value: true, format: "%.2f×", width: fill);
  changed |= ui.slider("Paragraph spacing", style.paragraph_spacing, 0, 32,
    step: 1, show_value: true, format: "%.0f pt", width: fill);
  return changed;
}

static bool draw_color_setting(Ui ui, String label, cui_color &value,
                               cui_color fallback, String reset) {
  bool custom = value.a != 0;
  cui_color color = custom ? value : fallback;
  if (!custom && color.a != 255) {
    cui_color base = ui.color_of(surface);
    int a = color.a, rest = 255 - a;
    color = (cui_color){(a * color.r + rest * base.r) / 255,
      (a * color.g + rest * base.g) / 255, (a * color.b + rest * base.b) / 255, 255};
  }
  bool changed = false;
  ui.id (label) ui.row (width: fill, gap: 8, align: center) {
    if (cui_prop_color_ex(ui, label, &color, NULL)) {
      value = color;
      changed = true;
    }
    if (ui.button(reset, size: sm, variant: ghost, disabled: !custom)) {
      value = (cui_color){0};
      changed = true;
    }
  }
  return changed;
}

static bool draw_page_appearance(MdEditor e, Ui ui, MdAppearance &style) {
  bool changed = draw_color_setting(ui, "Body text", style.body_text,
    md_content_color(e, ui, CUI_COLOR_FOREGROUND), "Auto");
  changed |= draw_color_setting(ui, "Page background", style.page_background,
    md_content_color(e, ui, CUI_COLOR_SURFACE), "Auto");
  // Text fills the pane between the side paddings.
  if (e.presets.catalog) {
    changed |= cui_prop_float_ex(ui, "Side padding", &style.page_padding_x,
      &(cui_prop_opts){.min = 0, .max = MD_PAGE_PADDING_MAX, .step = 4, .suffix = "pt"});
    changed |= cui_prop_float_ex(ui, "Top and bottom padding", &style.page_padding_y,
      &(cui_prop_opts){.min = 0, .max = MD_PAGE_PADDING_MAX, .step = 4, .suffix = "pt"});
    return changed;
  }
  changed |= ui.slider("Side padding", style.page_padding_x, 0, MD_PAGE_PADDING_MAX,
    step: 4, show_value: true, format: "%.0f pt", width: fill);
  changed |= ui.slider("Top and bottom padding", style.page_padding_y, 0, MD_PAGE_PADDING_MAX,
    step: 4, show_value: true, format: "%.0f pt", width: fill);
  return changed;
}

static bool draw_heading_appearance(MdEditor e, Ui ui, MdAppearance &style) {
  int level = e.heading_track.level;
  const cui_theme *theme = ui.theme_get();
  cui_color page = md_appearance_color(e, ui, style.page_background, CUI_COLOR_SURFACE);
  float ratio = md_heading_ratio(theme, &style, level);
  md_font_faces faces = md_style_font_faces(ui, &e.fonts, style.font_family);
  cui_color background = style.heading_background[level].a ? style.heading_background[level] : page;
  ui.row (width: fill, gap: 8, align: center) {
    ui.row (width: fill, height: 36, align: center, pad_x: 6, radius: 4, bg: background) {
      ui.text(String.format("Heading %d", level + 1), font: faces.strong, nowrap: true,
        size: fminf(26, md_heading_size(theme, &style, level)),
        color: md_heading_color(e, ui, level));
    }
    ui.text(String.format("%.2f× body size", (double)ratio), color: text_secondary, nowrap: true);
  }
  e.heading_track.id = ui.make_id("Heading sizes");
  ui.canvas_input("Heading sizes", CUI_FILL, CUI_PX(124), paint_heading_track, &e, sizeof e);
  ui.push_id_int(level);
  bool changed = draw_color_setting(ui, "Text color", style.heading_text[level],
    md_heading_color(e, ui, level), "Auto");
  changed |= draw_color_setting(ui, "Background", style.heading_background[level],
    page, style.heading_background[level].a ? "Clear" : "None");
  ui.pop_id();
  return changed;
}

static void preset_mode(MdEditor e, Ui ui, int mode, int target) {
  e.presets.mode = mode;
  e.presets.target = target;
  e.presets.open_panel = previewing_draft(e);
  e.presets.error[0] = 0;
  ui.request_redraw();
}

static void request_preset(MdEditor e, int kind, int id) {
  e.presets.request = (MdPresetRequest){.kind = kind, .id = id, .appearance = e.appearance};
  snprintf(e.presets.request.name, sizeof e.presets.request.name, "%s", e.presets.name.buffer);
}

static void draw_saved_styles(MdEditor e, Ui ui) {
  const MdPresetCatalog *catalog = e.presets.catalog;
  for (int i = 0; i < catalog->count; i++) {
    const MdAppearancePreset *preset = catalog->items + i;
    bool selected = preset->id == catalog->selected_id;
    ui.push_id_int(preset->id);
    if (ui.menu_item(String.new(preset->name), checked: selected) && !selected)
      request_preset(e, MD_PRESET_SELECT, preset->id);
    ui.pop_id();
  }
}

static void draw_preset_items(MdEditor e, Ui ui) {
  const MdPresetCatalog *catalog = e.presets.catalog;
  const MdAppearancePreset *selected = find_preset(catalog, catalog->selected_id);
  if (ui.menu_item("Default", checked: !selected) && selected)
    request_preset(e, MD_PRESET_SELECT, 0);
  if (catalog->count > 6) {
    ui.scroll (id: "saved-styles", width: fill, height: 180) draw_saved_styles(e, ui);
  } else draw_saved_styles(e, ui);
  ui.menu_separator();
  if (ui.menu_item("Custom…", icon: sliders_horizontal)) {
    e.presets.name.set("");
    preset_mode(e, ui, MD_STYLE_EDIT, 0);
  }
  if (selected) {
    if (ui.menu_item("Edit current style…", icon: pencil))
      preset_mode(e, ui, MD_STYLE_EDIT, selected->id);
    if (ui.menu_item("Rename current style…", icon: type)) {
      e.presets.name.set(String.new(selected->name));
      preset_mode(e, ui, MD_STYLE_RENAME, selected->id);
    }
    if (ui.menu_item("Delete current style…", icon: trash_2, danger: true))
      preset_mode(e, ui, MD_STYLE_DELETE, selected->id);
  } else if (catalog->default_appearance && ui.menu_item("Edit Default…", icon: pencil))
    preset_mode(e, ui, MD_STYLE_EDIT_DEFAULT, 0);
}

static void draw_preset_dialog(MdEditor e, Ui ui) {
  int mode = e.presets.mode, id = e.presets.target;
  bool deleting = mode == MD_STYLE_DELETE;
  bool open = true;
  ui.dialog (deleting ? "Delete style?" : "Rename style", open,
             width: fminf(360, ui.viewport_size().x - 24)) {
    int input = 0;
    if (deleting) {
      const MdAppearancePreset *preset = find_preset(e.presets.catalog, id);
      if (preset) ui.text(String.new(preset->name), color: text_secondary);
    } else input = ui.input("preset-name", e.presets.name, label: "Style name", width: fill,
      autofocus: true, clearable: true);
    if (input & CUI_CHANGED) e.presets.error[0] = 0;
    if (*e.presets.error) ui.text(String.new(e.presets.error), color: danger, width: fill);
    ui.dialog_footer () {
      if (ui.button("Cancel", variant: ghost)) open = false;
      bool submit = deleting ? ui.button("Delete style", variant: danger)
        : ui.button("Rename", variant: primary);
      if (submit || (input & CUI_SUBMITTED))
        request_preset(e, deleting ? MD_PRESET_DELETE : MD_PRESET_RENAME, id);
    }
  }
  if (!open) preset_mode(e, ui, MD_STYLE_MENU, 0);
}

static bool draw_style_section(MdEditor e, Ui ui, MdAppearance &style) {
  switch (e.appearance_section) {
    case MD_STYLE_HEADINGS: return draw_heading_appearance(e, ui, style);
    case MD_STYLE_PAGE: return draw_page_appearance(e, ui, style);
    default: return draw_text_appearance(e, ui, style);
  }
}

static void draw_appearance_controls(MdEditor e, Ui ui) {
  bool managed = e.presets.catalog != NULL;
  const MdAppearancePreset *preset = managed ? find_preset(e.presets.catalog, e.presets.target) : NULL;
  bool editing_default = e.presets.mode == MD_STYLE_EDIT_DEFAULT;
  bool naming = managed && !preset && !editing_default;
  int input = 0;
  if (naming) {
    ui.row (width: fill, gap: 12, align: center) {
      ui.text("Custom style", font: medium);
      input = ui.input("preset-name", e.presets.name, placeholder: "Style name", width: fill,
        size: sm, clearable: true);
    }
  } else ui.text(preset ? String.new(preset->name) : editing_default ? "Default style" : "Markdown style",
                 font: medium, nowrap: true);
  if (input & CUI_CHANGED) e.presets.error[0] = 0;
  ui.segmented("Style section", %("Text" "Headings" "Page"), e.appearance_section,
    size: sm, full_width: true);
  MdAppearance style = e.appearance;
  bool changed = false;
  if (managed) {
    // The CUI popover is capped at 420 points. Reserve room for the header and footer.
    float chrome = (naming ? 159 : 145) + (*e.presets.error ? 26 : 0);
    float content_height = fmaxf(72, fminf(416, ui.viewport_size().y - 88) - chrome);
    ui.column (id: "style-controls", width: fill, max_height: content_height,
               gap: 8, scroll_y: true) changed = draw_style_section(e, ui, style);
    if (*e.presets.error) ui.text(String.new(e.presets.error), color: danger, width: fill);
    ui.separator();
  } else changed = draw_style_section(e, ui, style);
  bool reflow = e.appearance_section != MD_STYLE_HEADINGS && changed;
  ui.row (width: fill, gap: 4, justify: end) {
    if (ui.button(editing_default ? "Restore factory style" : "Reset to defaults", variant: ghost, size: sm)) {
      style = editing_default ? MD_DEFAULT_APPEARANCE : *default_style(e.presets.catalog);
      reflow = changed = true;
    }
    if (changed) {
      e.appearance = style;
      if (reflow) reflow_appearance(e, ui);
      else ui.request_redraw();
    }
    if (managed) {
      ui.spacer();
      if (ui.button("Cancel", variant: ghost, size: sm)) {
        preset_mode(e, ui, MD_STYLE_MENU, 0);
        apply_selected_preset(e, ui);
      }
      if (ui.button(editing_default ? "Save Default" : "Save style", variant: primary, size: sm) ||
          (input & CUI_SUBMITTED))
        request_preset(e, editing_default ? MD_PRESET_SAVE_DEFAULT : MD_PRESET_SAVE, preset ? preset->id : 0);
    }
  }
}

// Independent on/off choices share one row of toggle buttons.
static void draw_view_toggles(MdEditor e, Ui ui) {
  bool dark = cui_get_theme_mode(ui) == CUI_THEME_DARK;
  bool values[3] = {!e.auto_hide, e.source_view, dark};
  const char *icons[3] = {CUI_ICON_MAP_PIN, CUI_ICON_HASH, CUI_ICON_MOON};
  List labels = e.ui_theme_control ? %("Pinned" "Source" "Dark") : %("Pinned" "Source");
  ui.menu_label("View");
  ui.box (width: fill, pad_x: 4) {
    if (ui.toggle_group("View", labels, values, icons: icons, size: sm)) {
      if (values[0] == e.auto_hide) {
        e.auto_hide = !values[0];
        cui_vec2 mouse = ui.mouse_pos();
        cui_rect bar = e.toolbar_rect;
        e.toolbar_hidden = e.auto_hide && !(mouse.x >= bar.x && mouse.x < bar.x + bar.w &&
          mouse.y >= bar.y && mouse.y < bar.y + bar.h);
      }
      if (values[1] != e.source_view) e.set_source_view(values[1]);
      if (e.ui_theme_control && values[2] != dark) e.ui_theme = values[2] ? <dark> : <light>;
      ui.request_redraw();
    }
    e.view_control = ui.last_rect();
  }
  ui.menu_separator();
}

static void draw_settings_items(MdEditor e, Ui ui) {
  MdSettingsSection section = e.settings_section;
  if (section.draw && section.detail) {
    section.draw(ui, section.user);
    return;
  }
  draw_view_toggles(e, ui);
  if (section.draw) {
    section.draw(ui, section.user);
    ui.menu_separator();
  }
  ui.menu_label("Markdown Theme");
  ui.disabled (e.source_view) {
    if (e.presets.catalog) draw_preset_items(e, ui);
    else {
      bool factory = !memcmp(&e.appearance, &MD_DEFAULT_APPEARANCE, sizeof e.appearance);
      if (ui.menu_item("Default", checked: factory)) {
        e.appearance = MD_DEFAULT_APPEARANCE;
        reflow_appearance(e, ui);
      }
      ui.menu_separator();
      if (ui.menu_item("Custom…", icon: sliders_horizontal))
        preset_mode(e, ui, MD_STYLE_EDIT, 0);
    }
  }
}

/** Opens the same Settings menu as the editor's toolbar button. */
void MdEditor.open_settings(MdEditor e) {
  e.settings_requested = true;
  e.toolbar_hidden = false;
}

static bool draw_settings_tool(MdEditor e, Ui ui) {
  if (e.settings_requested) {
    e.settings_requested = false;
    cui_menu_open(ui, "Settings");
  }
  bool menu = false;
  ui.disabled (e.disabled)
  ui.menu ("Settings", icon: settings, icon_only: true, variant: ghost,
           placement: bottom_end, width: 296) {
    menu = true;
    draw_settings_items(e, ui);
  }
  if (!menu) e.settings_control = ui.last_rect();
  if (menu) return true;
  ui.flyout_mark();

  if (!previewing_draft(e)) ui.popover_close("markdown-style");
  if (e.presets.mode == MD_STYLE_RENAME || e.presets.mode == MD_STYLE_DELETE) {
    draw_preset_dialog(e, ui);
    return e.presets.mode != MD_STYLE_MENU;
  }
  if (!previewing_draft(e)) return false;
  if (e.presets.open_panel) {
    e.presets.open_panel = false;
    ui.popover_open("markdown-style");
  }
  float width = fminf(352, ui.viewport_size().x - 24);
  ui.popover ("markdown-style", placement: bottom_end, width: width, pad: 14, gap: 8)
    draw_appearance_controls(e, ui);
  return cui_popover_is_open(ui, "markdown-style");
}

module void draw_appearance_tool(MdEditor e, Ui ui) {
  bool open = draw_settings_tool(e, ui);
  if (!open || e.appearance_section != MD_STYLE_HEADINGS ||
      (e.presets.catalog && !previewing_draft(e))) {
    e.heading_track.dragging = false;
    e.heading_track.rect = (cui_rect){0};
  }
  if (e.appearance_open && !open) {
    e.presets.mode = MD_STYLE_MENU;
    apply_selected_preset(e, ui);
    e.restore_focus();
    e.reveal = false;
  }
  e.appearance_open = open;
}
