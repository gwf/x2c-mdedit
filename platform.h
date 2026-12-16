#ifndef MD_PLATFORM_H
#define MD_PLATFORM_H
#include <cui/cui_app.h>
void md_document_route(const char *name, const char *session);
static inline bool md_macos(void) {
#if defined(__APPLE__) && !defined(__EMSCRIPTEN__)
    return true;
#else
    return false;
#endif
}
static inline bool md_browser(void) {
#ifdef __EMSCRIPTEN__
    return true;
#else
    return false;
#endif
}
#if defined(__EMSCRIPTEN__) && defined(MDEDIT_HOME_SCREEN)
static inline bool md_home_screen(void) { return true; }
#else
static inline bool md_home_screen(void) { return false; }
#endif
#ifdef __EMSCRIPTEN__
bool md_phone(void);
bool md_touch(void);
int md_control_size(int value);
void md_mobile_frame(cui_ctx *ui, cui_rect paper, float collection_divider, cui_rect grips);
#else
static inline int md_control_size(int value) { return value; }
static inline bool md_touch(void) { return false; }
static inline bool md_phone(void) { return false; }
static inline void md_mobile_frame(cui_ctx *ui, cui_rect paper, float collection_divider, cui_rect grips) {
    (void)ui; (void)paper; (void)collection_divider; (void)grips;
}
#endif
static inline const char *md_storage_backend(void) {
    return md_browser() ? "browser" : "directory";
}
static inline cui_vec2 md_window_minimum(void) {
#if defined(__EMSCRIPTEN__)
    /* The HTML viewport owns the size of the browser window. */
    return (cui_vec2){1, 1};
#else
    return (cui_vec2){720, 480};
#endif
}

/* The desktop demo adds the system CJK fallback when available. */
static inline void md_load_fallback_fonts(cui_ctx *ui) {
#if defined(__APPLE__) && !defined(__EMSCRIPTEN__)
    cui_font font = cui_font_load_file(ui, "/System/Library/Fonts/\xe3\x83\x92\xe3\x83\xa9\xe3\x82\xae\xe3\x83\x8e\xe8\xa7\x92\xe3\x82\xb4\xe3\x82\xb7\xe3\x83\x83\xe3\x82\xaf W3.ttc");
    if (font >= 0) {
        cui_font_add_fallback(ui, CUI_FONT_BODY, font);
        cui_font_add_fallback(ui, CUI_FONT_MEDIUM, font);
        cui_font_add_fallback(ui, CUI_FONT_DISPLAY, font);
    }
#else
    (void)ui;
#endif
}
#endif
