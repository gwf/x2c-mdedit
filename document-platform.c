/* Browser navigation identifies the same document after reload or bookmarking. */
#include "platform.h"

#ifdef __EMSCRIPTEN__
#include <emscripten.h>
EM_JS_DEPS(md_browser_route, "$UTF8ToString");
EM_JS(void, md_browser_route, (const char *name, const char *session), {
    const file = name ? UTF8ToString(Number(name)) : null;
    const sessionId = session ? UTF8ToString(Number(session)) : null;
    if (Module['mobile']?.route) {
        Module['mobile'].route(sessionId);
        return;
    }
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

#ifdef __EMSCRIPTEN__
#include <SDL.h>
#include <stdlib.h>
EM_JS_DEPS(md_mobile, "$UTF8ToString,$stringToNewUTF8");

EM_JS(int, browser_control_size, (int installed, int value), {
    const key = installed ? 'md-edit.offline.controls.v1' : 'md-edit.controls.v1';
    try {
        if (value) localStorage.setItem(key, String(value));
        else value = Number(localStorage.getItem(key));
    } catch {}
    return value === 26 || value === 40 ? value : 30;
});
int md_control_size(int value) { return browser_control_size(md_home_screen(), value); }

EM_JS(bool, md_touch, (void), {
    return !!Module['mobile'] && navigator.maxTouchPoints > 0 && matchMedia('(pointer: coarse)').matches;
});
EM_JS(bool, md_phone, (void), { return !!Module['mobile']?.phone; });

/* Pass committed text through the same queue as the desktop editor. */
EMSCRIPTEN_KEEPALIVE
void md_mobile_input(cui_ctx *ui, char *text, int action) {
    if (text) {
        cui_input_text(ui, text);
        free(text);
    } else if (action) {
        cui_key key = action == 1 ? CUI_KEY_ENTER : CUI_KEY_BACKSPACE;
        cui_input_key(ui, key, true, 0);
        cui_input_key(ui, key, false, 0);
    }
    SDL_Event wake = {.type = SDL_USEREVENT};
    SDL_PushEvent(&wake);
    cui_request_redraw(ui);
}

EM_JS(void, md_input_area, (cui_ctx *ui, float left, float top, float width, float height, float collection_divider,
                             float gx, float gy, float gw, float gh), {
    const mobile = Module['mobile'];
    if (!mobile) return;
    if (!mobile.input) mobile.input = (action, text) =>
        _md_mobile_input(ui, text ? BigInt(stringToNewUTF8(text)) : 0n, action);
    mobile.area(left, top, width, height, collection_divider, gx, gy, gw, gh);
});

void md_mobile_frame(cui_ctx *ui, cui_rect paper, float collection_divider, cui_rect grips) {
    md_input_area(ui, paper.x, paper.y, paper.w, paper.h, collection_divider,
                  grips.x, grips.y, grips.w, grips.h);
}
#endif
