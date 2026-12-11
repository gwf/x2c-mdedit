#include <emscripten.h>

/* Shared x2cui clipboard support also serves embedded editors without menus. */
void x2cui_install_browser_clipboard(void);

EM_JS(void, install_editor_shortcuts, (void), {
  const canvas = Module.canvas;
  canvas.addEventListener('keydown', event => {
    if (event.altKey || event.metaKey === event.ctrlKey) return;
    // SDL still receives the key. Cancel the browser action and keypress.
    if (event.code === 'KeyZ' || event.code === 'KeyG' ||
        (!event.shiftKey &&
         ['KeyB', 'KeyI', 'KeyF', 'KeyK', 'KeyY'].includes(event.code)))
      event.preventDefault();
  }, true);
  canvas.addEventListener('keypress', event => {
    if (event.metaKey || (event.ctrlKey && !event.altKey)) {
      event.preventDefault();
      event.stopPropagation();
    }
  }, true);
});

EMSCRIPTEN_KEEPALIVE
void md_install_browser_input(void) {
  x2cui_install_browser_clipboard();
  install_editor_shortcuts();
}
