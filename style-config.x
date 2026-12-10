import "md_edit" with MdAppearance, MdAppearancePreset, MdPresetRequest,
  MD_PRESET_NAME_SIZE, MD_PRESET_SELECT, MD_PRESET_SAVE, MD_PRESET_RENAME, MD_PRESET_DELETE,
  MD_PRESET_SAVE_DEFAULT, MD_THEME_APP, MD_THEME_LIGHT, MD_THEME_DARK;
#include "json.x"
#include "style-storage.h"
#include <limits.h>

typedef struct MdStyleConfig {
  Block items;
  int selected_id, next_id;
  MdAppearance default_appearance;
} MdStyleConfig;

MdStyleConfig md_style_config_new(void) =>
  (MdStyleConfig){.items = Block.new(sizeof(MdAppearancePreset)), .next_id = 1,
    .default_appearance = MdAppearance.defaults()};

static int style_index(MdStyleConfig config, int id) {
  const MdAppearancePreset *items = config.items.bytes;
  for (int i = 0; i < config.items.length; i++) if (items[i].id == id) return i;
  return -1;
}

static String style_color_json(cui_color color) =>
  color.a ? String.format("#%02X%02X%02X%02X", color.r, color.g, color.b, color.a) : "auto";

static cui_color read_style_color(Var value) {
  String hex = value.str();
  if (!strcmp(hex, "auto")) return (cui_color){0};
  if (hex.len() != 9 || hex[0] != '#' || strspn(hex + 1, "0123456789abcdefABCDEF") != 8)
    raise %(bad-arg (reason "invalid style color"));
  unsigned long color = strtoul(hex + 1, NULL, 16);
  return (cui_color){color >> 24, color >> 16, color >> 8, color};
}

static Map appearance_json(MdAppearance appearance) {
  Array headings = [];
  for (int i = 0; i < 6; i++) {
    Map heading = {"scale": (double)appearance.heading_scale[i],
      "text": style_color_json(appearance.heading_text[i]),
      "background": style_color_json(appearance.heading_background[i])};
    headings.push(heading);
  }
  return {"bodySize": (double)appearance.body_size, "font": String.new(appearance.font_key()),
    "theme": appearance.theme == MD_THEME_DARK ? "dark"
      : appearance.theme == MD_THEME_LIGHT ? "light" : "app",
    "lineSpacing": (double)appearance.line_spacing,
    "paragraphSpacing": (double)appearance.paragraph_spacing, "headings": headings,
    "bodyText": style_color_json(appearance.body_text),
    "page": style_color_json(appearance.page_background),
    "pagePaddingX": (double)appearance.page_padding_x,
    "pagePaddingY": (double)appearance.page_padding_y};
}

String md_style_config_json(MdStyleConfig config) {
  Array styles = [];
  const MdAppearancePreset *items = config.items.bytes;
  for (int i = 0; i < config.items.length; i++) {
    Map row = {"id": items[i].id, "name": String.new(items[i].name),
      "appearance": appearance_json(items[i].appearance)};
    styles.push(row);
  }
  Map root = {"version": 4, "selectedStyleId": config.selected_id,
    "defaultAppearance": appearance_json(config.default_appearance),
    "nextStyleId": config.next_id, "styles": styles};
  return ((Var)root).json();
}

static float read_style_number(Var value, float min, float max, bool allow_zero) {
  double n = value.double();
  if (!(allow_zero && n == 0) && (!isfinite(n) || n < min || n > max))
    raise %(bad-arg (reason "invalid style number"));
  return n;
}

// Version 2 used the style's theme for the whole window, and "light" was the
// value of every style that never chose one. It now reads as the app's theme.
static MdAppearance read_appearance(Map map, int version) {
  MdAppearance appearance = {0};
  if (version > 1) {
    String theme = map["theme"].str();
    if (!strcmp(theme, "dark")) appearance.theme = MD_THEME_DARK;
    else if (!strcmp(theme, "light")) appearance.theme = version > 2 ? MD_THEME_LIGHT : MD_THEME_APP;
    else if (version < 3 || strcmp(theme, "app")) raise %(bad-arg (reason "invalid style theme"));
  }
  appearance.font_family = MdAppearance.font_from_key(map["font"].str());
  appearance.body_size = read_style_number(map["bodySize"], 12, 24, true);
  appearance.line_spacing = read_style_number(map["lineSpacing"], 1.35f, 2, false);
  appearance.paragraph_spacing = read_style_number(map["paragraphSpacing"], 0, 32, false);
  appearance.body_text = read_style_color(map["bodyText"]);
  appearance.page_background = read_style_color(map["page"]);
  // Version 4 replaced side gutter colors with page padding.
  MdAppearance factory = MdAppearance.defaults();
  appearance.page_padding_x = version > 3
    ? read_style_number(map["pagePaddingX"], 0, 96, true) : factory.page_padding_x;
  appearance.page_padding_y = version > 3
    ? read_style_number(map["pagePaddingY"], 0, 96, true) : factory.page_padding_y;
  Array headings = map["headings"].array();
  if (headings.len() != 6) raise %(bad-arg (reason "expected six headings"));
  for (int i = 0; i < 6; i++) {
    Map heading = headings[i].map();
    appearance.heading_scale[i] = read_style_number(heading["scale"], 0.8f, 3, true);
    if (i && ((appearance.heading_scale[i] == 0) != (appearance.heading_scale[i - 1] == 0) ||
              appearance.heading_scale[i] > appearance.heading_scale[i - 1]))
      raise %(bad-arg (reason "invalid heading order"));
    appearance.heading_text[i] = read_style_color(heading["text"]);
    appearance.heading_background[i] = read_style_color(heading["background"]);
  }
  return appearance;
}

static bool valid_style_name(const char *name) {
  if (!*name || !strcmp(name, "Default") || strstr(name, "##")) return false;
  for (const unsigned char *p = (const unsigned char *)name; *p; p++)
    if (*p < 32 || *p == 127) return false;
  return true;
}

static bool name_in_use(Block rows, const char *name, int except) {
  const MdAppearancePreset *items = rows.bytes;
  for (int i = 0; i < rows.length; i++)
    if (items[i].id != except && !strcmp(items[i].name, name)) return true;
  return false;
}

bool md_style_config_load(String json, MdStyleConfig &config) {
  Pool.open();
  defer Pool.close();
  try {
    Map root = Json.parse(json).map();
    int version = root["version"].int();
    if (version < 1 || version > 4) return false;
    if (version > 1) config.default_appearance = read_appearance(root["defaultAppearance"].map(), version);
    config.selected_id = root["selectedStyleId"].int();
    config.next_id = root["nextStyleId"].int();
    if (config.selected_id < 0 || config.next_id < 1) return false;
    Array styles = root["styles"].array();
    for (int i = 0; i < styles.len(); i++) {
      Map row = styles[i].map();
      MdAppearancePreset preset = {.id = row["id"].int()};
      String name = row["name"].str();
      if (preset.id <= 0 || preset.id >= config.next_id || style_index(config, preset.id) >= 0 ||
          name.len() >= sizeof preset.name || !valid_style_name(name) ||
          name_in_use(config.items, name, 0)) return false;
      strcpy(preset.name, name);
      preset.appearance = read_appearance(row["appearance"].map(), version);
      config.items.push(&preset);
    }
    return !config.selected_id || style_index(config, config.selected_id) >= 0;
  }
  catch %(*): { return false; }
}

// Apply to a temporary catalog. The caller publishes it after storage succeeds.
const char *md_style_config_apply(MdStyleConfig &config, const MdPresetRequest *request) {
  int index = style_index(config, request->id);
  MdAppearancePreset *items = config.items.bytes;
  if (request->id && index < 0) return "That style is no longer available.";
  if (request->kind == MD_PRESET_SAVE_DEFAULT) {
    config.default_appearance = request->appearance;
    config.selected_id = 0;
  } else if (request->kind == MD_PRESET_SELECT) config.selected_id = request->id;
  else if (request->kind == MD_PRESET_DELETE) {
    if (index < 0) return "Default cannot be deleted.";
    memmove(items + index, items + index + 1,
      (config.items.length - index - 1) * sizeof *items);
    config.items.pop();
    if (config.selected_id == request->id) config.selected_id = 0;
  } else if (request->kind == MD_PRESET_SAVE || request->kind == MD_PRESET_RENAME) {
    if (index >= 0 && request->kind == MD_PRESET_SAVE) {
      items[index].appearance = request->appearance;
      config.selected_id = request->id;
      return NULL;
    }
    if (index < 0 && request->kind == MD_PRESET_RENAME) return "Default cannot be renamed.";
    char name[MD_PRESET_NAME_SIZE];
    const char *start = request->name;
    while (*start == ' ') start++;
    size_t length = strlen(start);
    while (length && start[length - 1] == ' ') length--;
    memcpy(name, start, length);
    name[length] = 0;
    if (!valid_style_name(name)) return "Enter a style name other than Default.";
    if (name_in_use(config.items, name, request->id)) return "A style already uses that name.";
    if (index >= 0) strcpy(items[index].name, name);
    else {
      if (config.next_id == INT_MAX) return "No more style IDs are available.";
      MdAppearancePreset preset = {.id = config.next_id++, .appearance = request->appearance};
      strcpy(preset.name, name);
      config.items.push(&preset);
      config.selected_id = preset.id;
    }
  }
  return NULL;
}

int md_style_config_check(void) {
  Pool.open();
  defer Pool.close();
  MdStyleConfig config = md_style_config_new(), restored = md_style_config_new(),
    legacy = md_style_config_new();
  defer config.items.free();
  defer restored.items.free();
  defer legacy.items.free();
  MdPresetRequest default_change = {.kind = MD_PRESET_SAVE_DEFAULT,
    .appearance = MdAppearance.defaults()};
  default_change.appearance.theme = MD_THEME_DARK;
  default_change.appearance.body_size = 18;
  MdPresetRequest request = {.kind = MD_PRESET_SAVE, .name = "Linen",
    .appearance = {.font_family = MdAppearance.font_from_key("source-serif-4"),
      .body_size = 16, .line_spacing = 1.45f, .paragraph_spacing = 12,
      .page_background = CUI_RGB(0xF2E8D2), .page_padding_x = 40, .page_padding_y = 24}};
  bool ok = !md_style_config_apply(config, &request) &&
    md_style_config_apply(config, &request) && config.items.length == 1 &&
    !md_style_config_apply(config, &default_change) && config.selected_id == 0 &&
    md_style_config_load(md_style_config_json(config), restored) && restored.selected_id == 0 &&
    restored.default_appearance.theme == MD_THEME_DARK && restored.default_appearance.body_size == 18;
  Map old_appearance = appearance_json(request.appearance);
  old_appearance.del("theme");
  Map old_row = {"id": 1, "name": "Linen", "appearance": old_appearance};
  Array old_styles = [old_row];
  Map old_root = {"version": 1, "selectedStyleId": 1, "nextStyleId": 2, "styles": old_styles};
  ok = ok && md_style_config_load(((Var)old_root).json(), legacy) && legacy.selected_id == 1 &&
    legacy.default_appearance.body_size == 0 && legacy.default_appearance.theme == MD_THEME_APP;
  if (ok) {
    MdAppearancePreset *preset = restored.items.bytes;
    const MdAppearancePreset *old_preset = legacy.items.bytes;
    ok = old_preset->appearance.theme == MD_THEME_APP && old_preset->appearance.body_size == 16 &&
      preset->appearance.theme == MD_THEME_APP &&
      preset->appearance.body_size == 16 && preset->appearance.page_background.r == 0xF2 &&
      preset->appearance.page_padding_x == 40 && preset->appearance.page_padding_y == 24 &&
      old_preset->appearance.page_padding_x == 16 && old_preset->appearance.page_padding_y == 16 &&
      !strcmp(preset->appearance.font_key(), "source-serif-4");
    request.kind = MD_PRESET_RENAME;
    request.id = preset->id;
    strcpy(request.name, "Parchment");
    ok = ok && !md_style_config_apply(restored, &request) &&
      !strcmp(preset->name, "Parchment") && preset->id == request.id;
    request.kind = MD_PRESET_SAVE;
    request.appearance.body_size = 20;
    ok = ok && !md_style_config_apply(restored, &request) &&
      preset->appearance.body_size == 20 && restored.items.length == 1;
    // A version 2 "light" follows the app. A version 3 "light" stays light.
    Map light = appearance_json(request.appearance);
    light["theme"] = "light";
    ok = ok && read_appearance(light, 2).theme == MD_THEME_APP &&
      read_appearance(light, 3).theme == MD_THEME_LIGHT;
    request.kind = MD_PRESET_DELETE;
    ok = ok && !md_style_config_apply(restored, &request) &&
      restored.items.length == 0 && restored.selected_id == 0 &&
      restored.default_appearance.theme == MD_THEME_DARK;
  }
  printf("Style config: %s\n", ok ? "passed" : "failed");
  return !ok;
}
