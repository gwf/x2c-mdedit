/* Browser navigation identifies the same document after reload or bookmarking. */
#ifdef __EMSCRIPTEN__
#include <emscripten.h>
EM_JS_DEPS(md_browser_route, "$UTF8ToString");
EM_JS(void, md_browser_route, (const char *name), {
    const file = name ? UTF8ToString(Number(name)) : null;
    const url = new URL(window.location.href);
    if (url.searchParams.get('file') === file) return;
    if (file) url.searchParams.set('file', file);
    else url.searchParams.delete('file');
    history.replaceState(null, "", url);
});
void md_document_route(const char *name) { md_browser_route(name); }
#else
void md_document_route(const char *name) { (void)name; }
#endif
