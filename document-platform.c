/* Browser navigation identifies the same document after reload or bookmarking. */
#include "platform.h"

#if defined(__APPLE__) && !defined(__EMSCRIPTEN__)
void x2cui_title_bar(void *window, bool dark, unsigned rgb);
#endif

bool md_native_frame(cui_app *app) {
#if defined(__APPLE__) && !defined(__EMSCRIPTEN__)
    cui_ctx *ui = cui_app_ui(app);
    cui_color color = cui_color_of(ui, CUI_COLOR_BACKGROUND);
    x2cui_title_bar(cui_app_native_window(app), cui_get_theme_mode(ui) == CUI_THEME_DARK,
                   (unsigned)color.r << 16 | (unsigned)color.g << 8 | color.b);
#endif
    return cui_app_frame(app);
}

#ifdef __EMSCRIPTEN__
#include <emscripten.h>
EM_JS_DEPS(md_browser_route, "$UTF8ToString");
EM_JS(void, md_browser_route, (const char *name, const char *session), {
    const file = name ? UTF8ToString(Number(name)) : null;
    const sessionId = session ? UTF8ToString(Number(session)) : null;
    const url = new URL(window.location.href);
    if (url.searchParams.get('file') === file && url.searchParams.get('session') === sessionId) return;
    if (file) url.searchParams.set('file', file);
    else url.searchParams.delete('file');
    if (sessionId) url.searchParams.set('session', sessionId);
    else url.searchParams.delete('session');
    history.replaceState(null, "", url);
});
void md_document_route(const char *name, const char *session) { md_browser_route(name, session); }
#else
void md_document_route(const char *name, const char *session) { (void)name; (void)session; }
#endif
