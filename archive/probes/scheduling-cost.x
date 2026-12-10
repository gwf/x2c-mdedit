import "x2cui" with Ui;
#include <stdio.h>
#include "buffer.x"
#include <time.h>

enum Workload { TOOLBAR, CANVAS, MARKDOWN, LONG_MARKDOWN, ROUTING };

typedef struct Routing {
  char buffer[4096], action_text[4096];
  cui_rect button_rect;
  cui_code_editor_result result;
  bool marked;
  int insertion_mark;
} Routing;

int main(void) {
  puts("kind,workload,passes_per_event,trial,events,passes,"
       "cpu_ms,wall_ms,commands");
  for (int workload = TOOLBAR; workload <= LONG_MARKDOWN; workload++)
    measure_workload(workload);
  for (int order = 0; order < 2; order++)
    for (int batch = 0; batch < 2; batch++)
      for (int text_first = 0; text_first < 2; text_first++)
        routing(order, batch, text_first);
  interleaved(true);
  interleaved(false);
  return 0;
}

static double seconds(clockid_t clock_id) {
  struct timespec t;
  clock_gettime(clock_id, &t);
  return t.tv_sec + t.tv_nsec / 1e9;
}
static void paint(cui_ctx *ui, cui_rect rect, void *user) {
  (void)user;
  for (int i = 0; i < 36; i++) {
    cui_vec2 p = {rect.x + 12, rect.y + 12 + i * 20};
    cui_draw_text(ui, CUI_FONT_BODY, 14, p, CUI_COLOR_FOREGROUND,
                  "A cached visible row with plain and styled text.", -1);
  }
}
static void button(Ui ui, Routing &routing) {
  if (ui.button("Bold")) {
    snprintf(routing.action_text, sizeof routing.action_text, "%s",
             routing.buffer);
    routing.marked = true;
    cui_code_editor_select(ui, "edit", 1, 3);
  }
  routing.button_rect = cui_last_rect(ui);
}
static void editor(Ui ui, Routing &routing) {
  cui_code_editor_opts opts = {.height = 240, .no_line_numbers = true};
  routing.result = cui_code_editor_ex(ui, "edit", routing.buffer,
                                      sizeof routing.buffer, &opts);
  if (routing.result.changed) routing.insertion_mark = routing.marked;
}
static void draw(Ui ui, int workload, const char *document, Routing &routing,
                 bool reversed) {
  ui.column (width: fill, height: fill, pad: 16, gap: 8) {
    if (workload == ROUTING) {
      if (reversed) {
        editor(ui, routing);
        button(ui, routing);
      } else {
        button(ui, routing);
        editor(ui, routing);
      }
    } else {
      ui.row (width: fill, gap: 8) {
        ui.button("Bold");
        ui.button("Italic");
        ui.button("Link");
        ui.button("Find");
        ui.button("Save");
      }
      if (workload == CANVAS)
        cui_canvas(ui, "document", CUI_FILL, CUI_PX(740), paint, NULL, 0);
      if (workload == MARKDOWN || workload == LONG_MARKDOWN) {
        ui.scroll (id: "scroll", width: fill, height: 740) {
          cui_markdown_opts opts = {0};
          cui_markdown_ex(ui, "document", document, &opts);
        }
      }
    }
  }
}
static void frame(Ui ui, int workload, const char *document, Routing &routing,
                  bool reversed) {
  cui_begin_frame(ui, 0.001f);
  draw(ui, workload, document, routing, reversed);
  cui_end_frame(ui);
}
static void routing(bool reversed, bool batch, bool text_first) {
  cui_sw_renderer *renderer = cui_sw_create();
  defer cui_sw_destroy(renderer);
  cui_ctx_desc desc = {.renderer = cui_sw_iface(renderer)};
  Ui ui = cui_create(&desc);
  defer cui_destroy(ui);
  cui_set_viewport(ui, 1040, 820, 1);
  Routing state = {.buffer = "abcd", .insertion_mark = -1};
  for (int i = 0; i < 4; i++) frame(ui, ROUTING, "", state, reversed);
  cui_code_editor_select(ui, "edit", 1, 3);
  frame(ui, ROUTING, "", state, reversed);
  cui_rect rect = state.button_rect;
  cui_input_mouse_move(ui, rect.x + rect.w / 2, rect.y + rect.h / 2);
  frame(ui, ROUTING, "", state, reversed);
  if (text_first) {
    cui_input_text(ui, "X");
    if (!batch) frame(ui, ROUTING, "", state, reversed);
  }
  cui_input_mouse_button(ui, CUI_MOUSE_LEFT, true);
  if (!batch) frame(ui, ROUTING, "", state, reversed);
  cui_input_mouse_button(ui, CUI_MOUSE_LEFT, false);
  if (!batch) frame(ui, ROUTING, "", state, reversed);
  if (!text_first) cui_input_text(ui, "X");
  frame(ui, ROUTING, "", state, reversed);
  printf(
      "routing,%s,%s,%s,marked=%d,text=%s,insertion_saw_mark=%d,"
      "action_saw_text=%s,cursor=%d,anchor=%d,focused=%d\n",
      reversed ? "editor-first" : "toolbar-first", batch ? "batched" : "split",
      text_first ? "text-first" : "click-first", state.marked, state.buffer,
      state.insertion_mark, state.action_text, state.result.cursor,
      state.result.anchor, state.result.focused);
}
static void interleaved(bool batch) {
  cui_sw_renderer *renderer = cui_sw_create();
  defer cui_sw_destroy(renderer);
  cui_ctx_desc desc = {.renderer = cui_sw_iface(renderer)};
  Ui ui = cui_create(&desc);
  defer cui_destroy(ui);
  cui_set_viewport(ui, 1040, 820, 1);
  Routing state = {0};
  for (int i = 0; i < 4; i++) frame(ui, ROUTING, "", state, false);
  cui_code_editor_select(ui, "edit", 0, 0);
  frame(ui, ROUTING, "", state, false);
  cui_input_text(ui, "A");
  if (!batch) frame(ui, ROUTING, "", state, false);
  cui_input_key(ui, CUI_KEY_LEFT, true, 0);
  cui_input_key(ui, CUI_KEY_LEFT, false, 0);
  if (!batch) frame(ui, ROUTING, "", state, false);
  cui_input_text(ui, "B");
  frame(ui, ROUTING, "", state, false);
  printf("interleaved,%s,text=%s,expected=BA\n", batch ? "batched" : "split",
         state.buffer);
}

static void measure_workload(int workload) {
  const char *paragraph =
    "A paragraph with **bold**, *italic*, `code`, and a "
    "[link](https://example.test). Wrapping gives layout work.\n\n";
  Buffer text = auto Buffer.new();
  int paragraphs = workload == LONG_MARKDOWN ? 400 : 20;
  for (int i = 0; i < paragraphs; i++) text.write(paragraph);
  String document = text;
  Routing state = {.buffer = "abcd"};
  cui_sw_renderer *renderer = cui_sw_create();
  defer cui_sw_destroy(renderer);
  cui_ctx_desc desc = {.renderer = cui_sw_iface(renderer)};
  Ui ui = cui_create(&desc);
  defer cui_destroy(ui);
  cui_set_viewport(ui, 1040, 820, 1);
  for (int i = 0; i < 12; i++) frame(ui, workload, document, state, false);
  for (int trial = 0; trial < 7; trial++) {
    for (int which = 0; which < 2; which++) {
      int passes = ((trial + which) % 2) + 1;
      int events = 200;
      double wall = seconds(CLOCK_MONOTONIC),
             cpu = seconds(CLOCK_PROCESS_CPUTIME_ID);
      for (int i = 0; i < events; i++)
        for (int j = 0; j < passes; j++)
          frame(ui, workload, document, state, false);
      cpu = seconds(CLOCK_PROCESS_CPUTIME_ID) - cpu;
      wall = seconds(CLOCK_MONOTONIC) - wall;
      printf("cost,%d,%d,%d,%d,%d,%.6f,%.6f,%d\n", workload, passes, trial,
             events, events * passes, cpu * 1000, wall * 1000,
             cui_get_draw_data(ui)->command_count);
    }
  }
}
