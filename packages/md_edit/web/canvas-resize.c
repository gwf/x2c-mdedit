#include <stdbool.h>
#include <emscripten/html5.h>
#include <SDL.h>
#include <cui/cui_app.h>

// The browser demo owns one SDL window and one canvas.
typedef struct CanvasSize {
  int width, height;
} CanvasSize;

static bool frame_loop_started;
static const char *resize_target;
static CanvasSize requested_size, frame_size, displayed_size;

EMSCRIPTEN_RESULT __real_emscripten_set_canvas_element_size(
  const char *target, int width, int height);
void __real_SDL_GL_GetDrawableSize(SDL_Window *window, int *width, int *height);
bool __real_cui_app_frame(cui_app *app);

EMSCRIPTEN_RESULT __wrap_emscripten_set_canvas_element_size(
  const char *target, int width, int height) {
  if (!frame_loop_started || width <= 0 || height <= 0) {
    // SDL probes CSS sizing at window creation and releases the canvas on exit.
    resize_target = NULL;
    frame_size = (CanvasSize){0};
    EMSCRIPTEN_RESULT result =
      __real_emscripten_set_canvas_element_size(target, width, height);
    if (result == EMSCRIPTEN_RESULT_SUCCESS)
      displayed_size = (CanvasSize){width, height};
    return result;
  }
  resize_target = target;
  requested_size = (CanvasSize){width, height};
  return EMSCRIPTEN_RESULT_SUCCESS;
}

void __wrap_SDL_GL_GetDrawableSize(SDL_Window *window, int *width, int *height) {
  if (!resize_target) {
    __real_SDL_GL_GetDrawableSize(window, width, height);
    return;
  }
  // CUI begins the next layout with the new drawable size.
  frame_size = requested_size;
  if (width) *width = frame_size.width;
  if (height) *height = frame_size.height;
}

bool __wrap_cui_app_frame(cui_app *app) {
  frame_loop_started = true;
  // CUI presents the completed frame before waiting for more input.
  if (resize_target && frame_size.width > 0 &&
      (frame_size.width != displayed_size.width ||
       frame_size.height != displayed_size.height)) {
    if (__real_emscripten_set_canvas_element_size(resize_target,
          frame_size.width, frame_size.height) == EMSCRIPTEN_RESULT_SUCCESS)
      displayed_size = frame_size;
  }
  return __real_cui_app_frame(app);
}
