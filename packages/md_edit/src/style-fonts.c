#include "style-fonts.h"
#include <string.h>

typedef struct { const void *bytes; size_t size; } FontAsset;
typedef struct { FontAsset regular, strong; } FontFamily;

#include "style-font-data.inc"

const char *const *md_style_font_names(void) { return font_names; }

const char *md_style_font_key(int index) {
    return font_keys[index >= 0 && index < MD_FONT_COUNT ? index : 0];
}

int md_style_font_index(const char *key) {
    for (int i = 0; i < MD_FONT_COUNT; i++)
        if (!strcmp(font_keys[i], key)) return i;
    return 0;
}

md_font_faces md_style_font_faces(cui_ctx *ui, md_font_cache *cache, int index) {
    const md_font_faces inter = {CUI_FONT_BODY, CUI_FONT_MEDIUM};
    if (index == 0) return inter;
    if (index == 1) return (md_font_faces){CUI_FONT_DISPLAY, CUI_FONT_DISPLAY};
    if (index == 2) return (md_font_faces){CUI_FONT_MONO, CUI_FONT_MONO};
    int family = index - MD_FONT_BUILTINS;
    if (family < 0 || family >= MD_FONT_BUNDLED) return inter;
    if (cache->ui != ui) *cache = (md_font_cache){.ui = ui};
    if (!cache->loaded[family]) {
        FontFamily assets = font_families[family];
        cui_font regular = cui_font_load_memory(ui, assets.regular.bytes,
                                                assets.regular.size, false);
        cui_font strong = cui_font_load_memory(ui, assets.strong.bytes,
                                               assets.strong.size, false);
        if (regular >= 0) cui_font_add_fallback(ui, regular, CUI_FONT_BODY);
        if (strong >= 0) cui_font_add_fallback(ui, strong, CUI_FONT_MEDIUM);
        cache->faces[family] = (md_font_faces){regular >= 0 ? regular : inter.regular,
                                               strong >= 0 ? strong : inter.strong};
        cache->loaded[family] = true;
    }
    return cache->faces[family];
}
