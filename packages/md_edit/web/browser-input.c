#include <emscripten.h>
#include <SDL.h>
#include <stdbool.h>
#include <stdlib.h>

int __real_SDL_SetClipboardText(const char *text);

EM_JS(void, write_browser_clipboard, (const char *text), {
  const clipboard = navigator.clipboard;
  if (clipboard) {
    // Memory64 delivers a BigInt pointer. The editor heap is at most 1 GiB.
    clipboard.writeText(UTF8ToString(Number(text))).catch(error => {
      console.warn('Browser clipboard write failed:', error.name);
    });
  }
});

// Keep SDL's copy for in-app paste and send it to the system clipboard too.
int __wrap_SDL_SetClipboardText(const char *text) {
  int result = __real_SDL_SetClipboardText(text);
  if (result == 0 && text) write_browser_clipboard(text);
  return result;
}

// Deliver browser clipboard actions through the same focused CUI input path.
EMSCRIPTEN_KEEPALIVE
void md_browser_clipboard_action(int action, char *text) {
  SDL_Keycode key = action == 0 ? SDLK_c : action == 1 ? SDLK_x : SDLK_v;
  if (key == SDLK_v) {
    // An earlier queued Cut can supply the text before CUI handles Paste.
    bool ready = text && __real_SDL_SetClipboardText(text) == 0;
    free(text);
    if (!ready) return;
  }
  SDL_Event event = {0};
  event.key.type = SDL_KEYDOWN;
  event.key.state = SDL_PRESSED;
  event.key.keysym.sym = key;
  event.key.keysym.scancode = SDL_GetScancodeFromKey(key);
  // Emscripten builds CUI with Control as the primary modifier. CUI text
  // fields accept clipboard keys only with it; the editor accepts it too.
  event.key.keysym.mod = KMOD_LCTRL;
  SDL_PushEvent(&event);
  event.key.type = SDL_KEYUP;
  event.key.state = SDL_RELEASED;
  event.key.keysym.mod = KMOD_NONE;
  SDL_PushEvent(&event);
}

EM_JS(void, install_browser_input, (void), {
  const canvas = Module.canvas;
  const mac = /Mac|iPhone|iPad/.test(navigator.platform);
  canvas.addEventListener('keydown', event => {
    if (event.altKey || event.metaKey === event.ctrlKey) return;
    if (!event.shiftKey && ['KeyC', 'KeyX', 'KeyV'].includes(event.code)) {
      // Keep the key from SDL. The browser's clipboard event delivers it once.
      // Control-C/X/V on macOS raise no clipboard event and stay with SDL.
      if (event.metaKey || !mac) event.stopPropagation();
      return;
    }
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

  canvas.addEventListener('copy', event => {
    event.preventDefault();
    _md_browser_clipboard_action(0, 0n);
  });
  canvas.addEventListener('cut', event => {
    event.preventDefault();
    _md_browser_clipboard_action(1, 0n);
  });
  canvas.addEventListener('paste', event => {
    event.preventDefault();
    if (!event.clipboardData) return;
    const text = event.clipboardData.getData('text/plain');
    _md_browser_clipboard_action(2, BigInt(stringToNewUTF8(text)));
  });
});

// Call once after the runtime starts: Module._md_install_browser_input().
EMSCRIPTEN_KEEPALIVE
void md_install_browser_input(void) {
  install_browser_input();
}
