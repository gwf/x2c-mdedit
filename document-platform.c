/* Browser navigation identifies the same document after reload or bookmarking. */
#include "platform.h"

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
