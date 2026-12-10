#ifndef MD_STYLE_FONTS_H
#define MD_STYLE_FONTS_H

#include <cui/cui.h>

typedef struct md_font_faces { cui_font regular, strong; } md_font_faces;
enum { MD_FONT_BUILTINS = 3, MD_FONT_BUNDLED = 21,
       MD_FONT_COUNT = MD_FONT_BUILTINS + MD_FONT_BUNDLED };
typedef struct md_font_cache {
    cui_ctx *ui;
    md_font_faces faces[MD_FONT_BUNDLED];
    bool loaded[MD_FONT_BUNDLED];
} md_font_cache;

const char *const *md_style_font_names(void);
const char *md_style_font_key(int index);
int md_style_font_index(const char *key);
md_font_faces md_style_font_faces(cui_ctx *ui, md_font_cache *cache, int index);

#endif
