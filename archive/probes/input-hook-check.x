#include <cui/cui.h>
#include <cui/cui_app.h>
#include <cui/cui_render.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "cocoa-input-test.h"

typedef struct Captured {
  cui_input_event event;
  char *owned_text;
} Captured;
typedef struct Queue {
  Captured items[128];
  int count;
  bool consume;
} Queue;
typedef struct Test {
  cui_ctx *ui;
  cui_app *app;
  cui_sw_renderer *renderer;
  Queue queue;
  char text[4096];
} Test;
enum HookMode { HOOK_OFF, OBSERVE, CAPTURE_REPLAY };
static int checks, failures;

int main(int argc, char **argv) {
  bool native = false, contract = false;
  enum HookMode mode = CAPTURE_REPLAY;
  for (int i = 1; i < argc; i++) {
    if (!strcmp(argv[i], "--native")) native = true;
    else if (!strcmp(argv[i], "--contracts")) contract = true;
    else if (!strcmp(argv[i], "--off")) mode = HOOK_OFF;
    else if (!strcmp(argv[i], "--observe")) mode = OBSERVE;
  }
  void *pool = md_native_pool();
  defer md_native_drain(pool);
  if (contract)
    contracts();
  else
    for (int sequence = 0; sequence < 3; sequence++)
      for (int split = 0; split < 2; split++)
        regression(native, mode, sequence, split);
  printf("summary,checks=%d,failures=%d\n", checks, failures);
  return failures ? 1 : 0;
}

static void expect(bool value, const char *name) {
  checks++;
  if (value) return;
  failures++;
  fprintf(stderr, "FAIL: %s\n", name);
}
static bool capture(cui_ctx *ui, const cui_input_event *event, void *user) {
  (void)ui;
  Queue *q = user;
  if (q.count == 128) abort();
  Captured *item = &q.items[q.count++];
  item.event = *event;
  item.owned_text = NULL;
  if (event.kind == CUI_INPUT_TEXT) {
    item.owned_text = strdup(event.text);
    if (!item.owned_text) abort();
    item.event.text = item.owned_text;
  }
  return q.consume;
}
static void Queue.clear(Queue &q) {
  for (int i = 0; i < q.count; i++) free(q.items[i].owned_text);
  q.count = 0;
}
static void Test.frame(Test &p) {
  if (p.app) {
    if (!cui_app_frame(p.app)) abort();
  } else
    cui_begin_frame(p.ui, 0);
  cui_code_editor_opts opts = {.height = 240, .no_line_numbers = true};
  cui_code_editor_ex(p.ui, "document", p.text, sizeof p.text, &opts);
  cui_end_frame(p.ui);
}
static void inject(cui_ctx *ui, const cui_input_event *e) {
  switch (e.kind) {
  case CUI_INPUT_MOUSE_MOVE:
    cui_input_mouse_move(ui, e.position.x, e.position.y);
    break;
  case CUI_INPUT_MOUSE_BUTTON:
    cui_input_mouse_button(ui, e.button, e.down);
    break;
  case CUI_INPUT_MOUSE_LEAVE:
    cui_input_mouse_leave(ui);
    break;
  case CUI_INPUT_SCROLL:
    cui_input_scroll(ui, e.delta.x, e.delta.y);
    break;
  case CUI_INPUT_KEY:
    cui_input_key(ui, e.key, e.down, e.mods);
    break;
  case CUI_INPUT_TEXT:
    cui_input_text(ui, e.text);
    break;
  case CUI_INPUT_FOCUS:
    cui_input_focus(ui, e.focused);
    break;
  }
}
static void Test.flush(Test &p, enum HookMode mode) {
  cui_set_input_hook(p.ui, NULL, NULL);
  if (mode == CAPTURE_REPLAY) {
    for (int i = 0; i < p.queue.count; i++) {
      inject(p.ui, &p.queue.items[i].event);
      p.frame();
    }
  } else
    p.frame();
  p.queue.clear();
  if (mode != HOOK_OFF) cui_set_input_hook(p.ui, capture, &p.queue);
}
static void Test.open(Test &p, bool native) {
  if (native) {
    cui_app_desc desc = {.title = "md-edit isolated input hook regression",
                         .width = 560,
                         .height = 300,
                         .hidden = true,
                         .continuous = true,
                         .renderer = CUI_RENDERER_SOFTWARE};
    p.app = cui_app_create(&desc);
    if (!p.app) {
      fputs("Native window creation failed\n", stderr);
      exit(2);
    }
    p.ui = cui_app_ui(p.app);
  } else {
    p.renderer = cui_sw_create();
    cui_ctx_desc desc = {.renderer = cui_sw_iface(p.renderer)};
    p.ui = cui_create(&desc);
    cui_set_viewport(p.ui, 560, 300, 1);
  }
  cui_set_reduced_motion(p.ui, true);
  for (int i = 0; i < 3; i++) p.frame();
  cui_code_editor_select(p.ui, "document", 0, 0);
  p.frame();
}
static void Test.close(Test &p) {
  cui_set_input_hook(p.ui, NULL, NULL);
  p.queue.clear();
  if (p.app)
    cui_app_destroy(p.app);
  else {
    cui_destroy(p.ui);
    cui_sw_destroy(p.renderer);
  }
}
static void Test.commit(Test &p, const char *text) {
  if (p.app)
    md_native_commit(cui_app_native_window(p.app), text);
  else
    cui_input_text(p.ui, text);
}
static void Test.left(Test &p) {
  if (p.app) {
    void *window = cui_app_native_window(p.app);
    md_native_left(window, true);
    md_native_left(window, false);
  } else {
    cui_input_key(p.ui, CUI_KEY_LEFT, true, 0);
    cui_input_key(p.ui, CUI_KEY_LEFT, false, 0);
  }
}
static void regression(bool native, enum HookMode mode, int sequence,
                       bool split) {
  Test p = {0};
  p.open(native);
  defer p.close();
  p.queue.consume = mode == CAPTURE_REPLAY;
  if (mode != HOOK_OFF) cui_set_input_hook(p.ui, capture, &p.queue);
  const char *expected;
  if (sequence == 0) {
    p.commit("A");
    if (split) p.flush(mode);
    p.left();
    if (split) p.flush(mode);
    p.commit("B");
    expected = "BA";
  } else if (sequence == 1) {
    p.left();
    if (split) p.flush(mode);
    p.commit("AB");
    expected = "AB";
  } else {
    p.commit("é中🙂");
    expected = "é中🙂";
  }
  if (mode != HOOK_OFF && !split) {
    int count = sequence == 0 ? 4 : sequence == 1 ? 3 : 1;
    expect(p.queue.count == count, "exact native capture count");
    if (sequence == 0 && p.queue.count == 4) {
      expect(p.queue.items[0].event.kind == CUI_INPUT_TEXT &&
                 !strcmp(p.queue.items[0].event.text, "A"),
             "first native commit");
      expect(p.queue.items[1].event.kind == CUI_INPUT_KEY &&
                 p.queue.items[1].event.key == CUI_KEY_LEFT &&
                 p.queue.items[1].event.down,
             "native Left down follows A");
      expect(p.queue.items[2].event.kind == CUI_INPUT_KEY &&
                 !p.queue.items[2].event.down,
             "native Left up retained");
      expect(p.queue.items[3].event.kind == CUI_INPUT_TEXT &&
                 !strcmp(p.queue.items[3].event.text, "B"),
             "second native commit follows Left");
    }
  }
  p.flush(mode);
  bool correct = !strcmp(p.text, expected);
  const char *mode_names[] = {"off", "observe", "capture-replay"};
  printf("regression,path=%s,mode=%s,sequence=%d,delivery=%s,expected=%s,"
         "actual=%s,result=%s\n", native ? "cocoa-responder" : "offscreen",
         mode_names[mode], sequence, split ? "split" : "one-batch",
         expected, p.text, correct ? "PASS" : "FAIL");
  expect(correct, "ordered editing regression");
}
static void contracts(void) {
  Test p = {0};
  p.open(false);
  defer p.close();
  p.queue.consume = true;
  cui_set_input_hook(p.ui, capture, &p.queue);
  char mutable_text[] = "é中🙂";
  cui_input_text(p.ui, mutable_text);
  mutable_text[0] = 'x';
  cui_input_key(p.ui, CUI_KEY_LEFT, true, CUI_MOD_SHIFT);
  cui_input_key(p.ui, CUI_KEY_LEFT, true, CUI_MOD_ALT);
  cui_input_key(p.ui, CUI_KEY_LEFT, false, 0);
  cui_input_key(p.ui, CUI_KEY_NONE, false, CUI_MOD_SUPER);
  expect(p.queue.count == 5, "repeats and modifier-only calls retained");
  expect(!strcmp(p.queue.items[0].event.text, "é中🙂"),
         "owned copy outlives callback input");
  expect(p.queue.items[1].event.mods == CUI_MOD_SHIFT &&
             p.queue.items[2].event.mods == CUI_MOD_ALT &&
             p.queue.items[3].event.mods == 0 &&
             p.queue.items[4].event.key == CUI_KEY_NONE,
         "per-event modifier values retained");
  expect(!cui_key_down(p.ui, CUI_KEY_LEFT) &&
             !cui_key_pressed(p.ui, CUI_KEY_LEFT),
         "consumed keys absent from legacy state");
  p.frame();
  expect(!*p.text, "consumed text never reaches built-in editor");
  p.queue.clear();
  cui_input_mouse_move(p.ui, 31, 47);
  cui_input_mouse_button(p.ui, CUI_MOUSE_LEFT, true);
  cui_input_scroll(p.ui, 2, -3);
  cui_input_mouse_leave(p.ui);
  cui_input_focus(p.ui, false);
  expect(p.queue.count == 5,
         "all pointer scroll and focus producers intercepted");
  expect(p.queue.items[0].event.position.x == 31 &&
             p.queue.items[0].event.position.y == 47,
         "pointer coordinates preserved");
  expect(p.queue.items[1].event.down &&
             p.queue.items[1].event.button == CUI_MOUSE_LEFT,
         "pointer button preserved");
  expect(p.queue.items[2].event.delta.x == 2 &&
             p.queue.items[2].event.delta.y == -3,
         "scroll units preserved");
  expect(p.queue.items[3].event.kind == CUI_INPUT_MOUSE_LEAVE &&
             !p.queue.items[4].event.focused,
         "leave and focus loss preserved");
  expect(!cui_mouse_down(p.ui, CUI_MOUSE_LEFT),
         "consumed pointer absent from legacy state");
  p.queue.clear();
  char long_text[1025];
  memset(long_text, 'q', 1024);
  long_text[1024] = 0;
  cui_input_text(p.ui, long_text);
  expect(p.queue.count == 1 && strlen(p.queue.items[0].event.text) == 1024,
         "capture precedes legacy text buffer limit");
  p.queue.clear();
  cui_set_input_hook(p.ui, NULL, NULL);
  cui_input_key(p.ui, CUI_KEY_A, true, 0);
  cui_input_mouse_button(p.ui, CUI_MOUSE_LEFT, true);
  cui_input_focus(p.ui, false);
  expect(!cui_key_down(p.ui, CUI_KEY_A) &&
             !cui_mouse_down(p.ui, CUI_MOUSE_LEFT),
         "unhooked focus loss clears held state");
  cui_input_focus(p.ui, true);
  cui_code_editor_select(p.ui, "document", 0, 0);
  p.frame();
  p.queue.consume = false;
  cui_set_input_hook(p.ui, capture, &p.queue);
  cui_input_text(p.ui, "P");
  p.frame();
  expect(!strcmp(p.text, "P") && p.queue.count == 1,
         "false callback preserves default text delivery");
  p.queue.clear();
  p.queue.consume = true;
  cui_input_key(p.ui, CUI_KEY_A, true, 0);
  cui_input_mouse_button(p.ui, CUI_MOUSE_LEFT, true);
  cui_input_focus(p.ui, false);
  cui_set_input_hook(p.ui, NULL, NULL);
  for (int i = 0; i < p.queue.count; i++)
    inject(p.ui, &p.queue.items[i].event);
  expect(!cui_key_down(p.ui, CUI_KEY_A) &&
             !cui_mouse_down(p.ui, CUI_MOUSE_LEFT),
         "replayed focus loss clears held state");
  printf("contracts,checks=%d,failures=%d\n", checks, failures);
}
