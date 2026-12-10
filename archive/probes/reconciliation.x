import "x2cui" with Ui;
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

enum { EV_MOVE, EV_DOWN, EV_UP, EV_TEXT, EV_KEY_DOWN, EV_KEY_UP };
enum { TARGET_BOLD, TARGET_LINK, TARGET_APPLY, TARGET_CANCEL, TARGET_URL };
enum Scenario {
  BOLD_THEN_TEXT, TEXT_THEN_BOLD, APPLY_THEN_TEXT, CANCEL_THEN_TEXT,
  TWO_ESCAPES_THEN_TEXT, OPEN_TYPE_APPLY_TEXT, TWO_BOLD_CLICKS, SCENARIO_COUNT
};
enum Reconciliation { CONDITIONAL, ALWAYS, SUPPRESSED };

typedef struct ScenarioSpec {
  const char *name;
  bool starts_open, types_url;
  int conditional_passes;
} ScenarioSpec;

static const ScenarioSpec scenarios[] = {
  [BOLD_THEN_TEXT] = {"bold-then-text", false, false, 0},
  [TEXT_THEN_BOLD] = {"text-then-bold", false, false, 1},
  [APPLY_THEN_TEXT] = {"apply-then-text", true, true, 1},
  [CANCEL_THEN_TEXT] = {"cancel-then-text", true, true, 1},
  [TWO_ESCAPES_THEN_TEXT] = {"two-escapes-then-text", true, true, 1},
  [OPEN_TYPE_APPLY_TEXT] = {"open-type-apply-text", false, true, 2},
  [TWO_BOLD_CLICKS] = {"two-bold-clicks", false, false, 0}
};

typedef struct Event {
  int kind;
  cui_vec2 pos;
  cui_key key;
  int mods;
  char text[64];
} Event;
typedef struct Probe {
  Ui ui;
  cui_sw_renderer *renderer;
  char document[4096], url[4096];
  bool toolbar_after, dialog_first, open, dirty, reconciling, bold, restore;
  enum Reconciliation policy;
  int saved_anchor, saved_cursor, actions_bold, actions_open, actions_apply,
      actions_cancel, actions_escape;
  int doc_changes, url_changes, insertion_mark, input_passes, reconcile_passes,
      events, peak_queue;
  int callback_replays, invalid_focus, step;
  bool verbose;
  cui_rect targets[5];
  cui_code_editor_result result;
  int url_result;
  Event queue[128];
  int count;
} Probe;
static int failures;

int main(int argc, char **argv) {
  if (argc > 1 && !strcmp(argv[1], "--bench")) return benchmark();
  bool suppress_reconciliation = argc > 1 &&
    !strcmp(argv[1], "--no-reconcile");
  bool verbose = argc > 1 && !strcmp(argv[1], "--trace");
  for (int after = 0; after < 2; after++)
    for (int dialog_first = 0; dialog_first < 2; dialog_first++)
      for (int always = 0; always < (suppress_reconciliation ? 1 : 2);
           always++)
        for (int kind = 0; kind < SCENARIO_COUNT; kind++) {
          enum Reconciliation policy = suppress_reconciliation ? SUPPRESSED :
            always ? ALWAYS : CONDITIONAL;
          Probe *p = fixture(after, dialog_first, policy,
                             scenarios[kind].starts_open);
          defer close_probe(p);
          p.verbose = verbose;
          enqueue(p, kind);
          int before = failures;
          double wall = now(CLOCK_MONOTONIC),
                 cpu = now(CLOCK_PROCESS_CPUTIME_ID);
          drain(p);
          cpu = now(CLOCK_PROCESS_CPUTIME_ID) - cpu;
          wall = now(CLOCK_MONOTONIC) - wall;
          verify(p, kind);
          printf(
              "case,%s,toolbar_after=%d,dialog_first=%d,always=%d,"
              "suppressed=%d,events=%d,input=%d,reconcile=%d,cpu_ms=%.6f,"
              "wall_ms=%.6f,failures=%d\n",
              scenarios[kind].name, after, dialog_first, always,
              suppress_reconciliation, p.events, p.input_passes,
              p.reconcile_passes, cpu * 1000, wall * 1000, failures - before);
        }
  printf("summary,failures=%d\n", failures);
  return failures ? 1 : 0;
}

static void expect(bool yes, const char *name) {
  if (!yes) {
    failures++;
    fprintf(stderr, "FAIL %s\n", name);
  }
}
static double now(clockid_t id) {
  struct timespec t;
  clock_gettime(id, &t);
  return t.tv_sec + t.tv_nsec / 1e9;
}
static void save_selection(Probe *p) {
  p.saved_anchor = p.result.anchor;
  p.saved_cursor = p.result.cursor;
}
static void toolbar(Probe *p) {
  cui_toolbar_opts opts = {0};
  cui_toolbar_begin(p.ui, "tools", &opts);
  cui_tool_opts bold = {.label = "Bold", .toggle = &p.bold};
  if (cui_toolbar_button_ex(p.ui, NULL, &bold)) {
    p.actions_bold++;
    save_selection(p);
    p.restore = true;
    if (p.reconciling) p.callback_replays++;
  }
  p.targets[TARGET_BOLD] = cui_last_rect(p.ui);
  cui_tool_opts link = {.label = "Link"};
  if (cui_toolbar_button_ex(p.ui, NULL, &link)) {
    p.actions_open++;
    save_selection(p);
    p.open = true;
    p.dirty = true;
    if (p.reconciling) p.callback_replays++;
  }
  p.targets[TARGET_LINK] = cui_last_rect(p.ui);
  cui_toolbar_end(p.ui);
}
static void document(Probe *p) {
  cui_push_disabled(p.ui, p.open);
  cui_code_editor_opts opts = {
      .height = 220, .no_line_numbers = true, .read_only = p.open};
  p.result = cui_code_editor_ex(p.ui, "document", p.document,
                                sizeof p.document, &opts);
  if (p.result.changed) {
    p.doc_changes++;
    p.insertion_mark = p.bold;
    if (p.open) p.invalid_focus++;
    if (p.reconciling) p.callback_replays++;
  }
  cui_pop_disabled(p.ui);
}
static void dialog(Probe *p) {
  bool before = p.open;
  cui_dialog_opts opts = {.width = 460, .no_close_button = true};
  if (cui_dialog_begin(p.ui, "Link", &p.open, &opts)) {
    cui_input_opts in = {.label = "URL", .autofocus = true};
    p.url_result = cui_input_ex(p.ui, "url", p.url, sizeof p.url, &in);
    p.targets[TARGET_URL] = cui_last_rect(p.ui);
    if (p.url_result & CUI_CHANGED) {
      p.url_changes++;
      if (p.reconciling) p.callback_replays++;
    }
    cui_dialog_footer_begin(p.ui);
    cui_button_opts button = {0};
    if (cui_button_ex(p.ui, "Cancel", &button)) {
      p.actions_cancel++;
      p.open = false;
      p.restore = true;
      p.dirty = true;
      if (p.reconciling) p.callback_replays++;
    }
    p.targets[TARGET_CANCEL] = cui_last_rect(p.ui);
    if (cui_button_ex(p.ui, "Apply", &button)) {
      p.actions_apply++;
      p.open = false;
      p.restore = true;
      p.dirty = true;
      if (p.reconciling) p.callback_replays++;
    }
    p.targets[TARGET_APPLY] = cui_last_rect(p.ui);
    cui_dialog_footer_end(p.ui);
    cui_dialog_end(p.ui);
  }
  if (before && !p.open) {
    if (!p.restore) p.actions_escape++;
    p.restore = true;
    p.dirty = true;
  }
}
static void draw(Probe *p) {
  if (p.dialog_first) dialog(p);
  Ui ui = p.ui;
  ui.column (width: fill, height: fill, pad: 16, gap: 12) {
    if (!p.toolbar_after) toolbar(p);
    document(p);
    if (p.toolbar_after) toolbar(p);
  }
  if (!p.dialog_first) dialog(p);
}
static void pass(Probe *p, bool reconciliation) {
  p.reconciling = reconciliation;
  if (reconciliation)
    p.reconcile_passes++;
  else
    p.input_passes++;
  // A focus request is kept as application selection data, not a callback.
  if (p.restore && !p.open) {
    cui_code_editor_select(p.ui, "document", p.saved_anchor, p.saved_cursor);
    p.restore = false;
  }
  cui_begin_frame(p.ui, 0.0f);
  draw(p);
  cui_end_frame(p.ui);
  if (p.verbose)
    printf(
        "trace,step=%d,pass=%s,open=%d,dirty=%d,restore=%d,focused=%d,"
        "doc=%s,url=%s,bold=%d\n",
        p.step, reconciliation ? "reconcile" : "input", p.open, p.dirty,
        p.restore, p.result.focused, p.document, p.url, p.bold);
}
static void add(Probe *p, int kind, const char *text, int target,
                cui_key key) {
  if (p.count >= sizeof p.queue / sizeof p.queue[0]) abort();
  Event *e = &p.queue[p.count++];
  *e = (Event){.kind = kind, .key = key};
  if (text) {
    size_t length = strlen(text);
    if (length >= sizeof e.text) abort();
    memcpy(e.text, text, length + 1);
  }
  if (kind == EV_MOVE) {
    cui_rect r = p.targets[target];
    e.pos = (cui_vec2){r.x + r.w / 2, r.y + r.h / 2};
  }
}
static void click(Probe *p, int target) {
  add(p, EV_MOVE, NULL, target, 0);
  add(p, EV_DOWN, NULL, 0, 0);
  add(p, EV_UP, NULL, 0, 0);
}
static void type(Probe *p, const char *s) { add(p, EV_TEXT, s, 0, 0); }
static void escape(Probe *p) {
  add(p, EV_KEY_DOWN, NULL, 0, CUI_KEY_ESCAPE);
  add(p, EV_KEY_UP, NULL, 0, CUI_KEY_ESCAPE);
}
static void drain(Probe *p) {
  p.peak_queue = p.count;
  for (int i = 0; i < p.count; i++) {
    p.step = i;
    Event *e = &p.queue[i];
    p.events++;
    switch (e.kind) {
      case EV_MOVE: cui_input_mouse_move(p.ui, e.pos.x, e.pos.y); break;
      case EV_DOWN: cui_input_mouse_button(p.ui, CUI_MOUSE_LEFT, true); break;
      case EV_UP: cui_input_mouse_button(p.ui, CUI_MOUSE_LEFT, false); break;
      case EV_TEXT: cui_input_text(p.ui, e.text); break;
      case EV_KEY_DOWN: case EV_KEY_UP:
        cui_input_key(p.ui, e.key, e.kind == EV_KEY_DOWN, e.mods);
        break;
    }
    pass(p, false);
    int rebuilds = 0;
    if (p.policy != SUPPRESSED && (p.policy == ALWAYS || p.dirty)) {
      do {
        if (++rebuilds > 4) {
          expect(false, "reconciliation did not converge");
          return;
        }
        p.dirty = false;
        pass(p, true);
      } while (p.dirty);
    }
  }
  // The installed code-editor focus setter is deferred until its next
  // submission. If the batch ends with a request, flush it before reporting
  // settled focus.
  if (p.restore && !p.open) {
    p.step = p.count;
    pass(p, true);
  }
  p.count = 0;
}
static void reset_counts(Probe *p) {
  p.actions_bold = p.actions_open = p.actions_apply = p.actions_cancel =
      p.actions_escape = 0;
  p.doc_changes = p.url_changes = p.input_passes = p.reconcile_passes =
      p.events = 0;
  p.callback_replays = p.invalid_focus = 0;
  p.insertion_mark = -1;
  p.dirty = false;
}
static Probe *fixture(bool after, bool dialog_first,
                      enum Reconciliation policy, bool opened) {
  Probe *p = calloc(1, sizeof *p);
  p.toolbar_after = after;
  p.dialog_first = dialog_first;
  p.policy = policy;
  p.renderer = cui_sw_create();
  cui_ctx_desc desc = {.renderer = cui_sw_iface(p.renderer)};
  p.ui = cui_create(&desc);
  cui_set_viewport(p.ui, 1040, 820, 1);
  cui_set_reduced_motion(p.ui, true);
  strcpy(p.document, "abcd");
  p.saved_anchor = 1;
  p.saved_cursor = 3;
  for (int i = 0; i < 4; i++) pass(p, false);
  p.restore = true;
  pass(p, false);
  if (opened) {
    p.open = true;
    for (int i = 0; i < 4; i++) pass(p, false);
  } else {
    // Obtain future modal coordinates from a different context. This context's
    // dialog is genuinely unopened when its queued Link click arrives.
    Probe *geometry = fixture(after, dialog_first, policy, true);
    defer close_probe(geometry);
    for (int i = TARGET_APPLY; i <= TARGET_URL; i++)
      p.targets[i] = geometry.targets[i];
  }
  reset_counts(p);
  return p;
}
static void close_probe(Probe *p) {
  cui_destroy(p.ui);
  cui_sw_destroy(p.renderer);
  free(p);
}
static void enqueue(Probe *p, enum Scenario scenario) {
  switch (scenario) {
    case BOLD_THEN_TEXT:
      click(p, TARGET_BOLD);
      type(p, "X");
      break;
    case TEXT_THEN_BOLD:
      type(p, "X");
      click(p, TARGET_BOLD);
      break;
    case APPLY_THEN_TEXT: case CANCEL_THEN_TEXT: case TWO_ESCAPES_THEN_TEXT:
      type(p, "Z");
      if (scenario == TWO_ESCAPES_THEN_TEXT) {
        escape(p);
        escape(p);
      } else {
        click(p, scenario == APPLY_THEN_TEXT ? TARGET_APPLY : TARGET_CANCEL);
      }
      type(p, "X");
      break;
    case OPEN_TYPE_APPLY_TEXT:
      click(p, TARGET_LINK);
      type(p, "Z");
      click(p, TARGET_APPLY);
      type(p, "X");
      break;
    case TWO_BOLD_CLICKS:
      click(p, TARGET_BOLD);
      type(p, "X");
      click(p, TARGET_BOLD);
      type(p, "Y");
      break;
    case SCENARIO_COUNT: break;
  }
}

static void verify(Probe *p, enum Scenario scenario) {
  bool two_clicks = scenario == TWO_BOLD_CLICKS;
  expect(!strcmp(p.document, two_clicks ? "aXYd" : "aXd"),
         scenarios[scenario].name);
  expect(!p.open, "dialog closed");
  expect(p.result.focused, "document has focus");
  int caret = two_clicks ? 3 : 2;
  expect(p.result.anchor == caret && p.result.cursor == caret,
         "exact restored selection");
  expect(p.callback_replays == 0,
         "no actions or edits replay during reconciliation");
  expect(p.invalid_focus == 0, "no document edit under modal");
  expect(p.doc_changes == (two_clicks ? 2 : 1), "exact document edit count");
  if (scenarios[scenario].types_url)
    expect(!strcmp(p.url, "Z") && p.url_changes == 1,
           "dialog receives text once");
  switch (scenario) {
    case BOLD_THEN_TEXT:
      expect(p.insertion_mark == 1 && p.actions_bold == 1,
             "Bold precedes insertion");
      break;
    case TEXT_THEN_BOLD:
      expect(p.insertion_mark == 0 && p.actions_bold == 1,
             "insertion precedes Bold");
      break;
    case OPEN_TYPE_APPLY_TEXT:
      expect(p.actions_apply == 1, "Apply exactly once");
      expect(p.actions_open == 1, "Link opens exactly once");
      break;
    case APPLY_THEN_TEXT:
      expect(p.actions_apply == 1, "Apply exactly once");
      break;
    case CANCEL_THEN_TEXT:
      expect(p.actions_cancel == 1, "Cancel exactly once");
      break;
    case TWO_ESCAPES_THEN_TEXT:
      expect(p.actions_escape == 1, "Escape closes exactly once");
      break;
    case TWO_BOLD_CLICKS:
      expect(p.actions_bold == 2 && !p.bold && p.insertion_mark == 0,
             "two toolbar actions ordered");
      break;
    case SCENARIO_COUNT: break;
  }
  if (p.policy == CONDITIONAL)
    expect(p.reconcile_passes == scenarios[scenario].conditional_passes,
           "conditional pass count");
}

static int benchmark(void) {
  enum Scenario cases[] = {
    BOLD_THEN_TEXT, APPLY_THEN_TEXT, OPEN_TYPE_APPLY_TEXT
  };
  for (int trial = 0; trial < 7; trial++)
    for (int scenario = 0; scenario < 3; scenario++)
      for (int after = 0; after < 2; after++)
        for (int dialog_first = 0; dialog_first < 2; dialog_first++)
          for (int variant = 0; variant < 3; variant++) {
            enum Reconciliation policy = (trial + variant) % 3;
            enum Scenario kind = cases[scenario];
            int inputs = 0, reconciles = 0, events = 0;
            double cpu_total = 0, wall_total = 0;
            int before = failures;
            for (int batch = 0; batch < 100; batch++) {
              Probe *p = fixture(after, dialog_first, policy,
                                 scenarios[kind].starts_open);
              defer close_probe(p);
              enqueue(p, kind);
              double wall = now(CLOCK_MONOTONIC),
                     cpu = now(CLOCK_PROCESS_CPUTIME_ID);
              drain(p);
              cpu_total += now(CLOCK_PROCESS_CPUTIME_ID) - cpu;
              wall_total += now(CLOCK_MONOTONIC) - wall;
              verify(p, kind);
              inputs += p.input_passes;
              reconciles += p.reconcile_passes;
              events += p.events;
            }
            printf(
                "bench,%s,trial=%d,toolbar_after=%d,dialog_first=%d,"
                "always=%d,suppressed=%d,batches=100,events=%d,input=%d,"
                "reconcile=%d,cpu_ms=%.6f,wall_ms=%.6f,failures=%d\n",
                scenarios[kind].name, trial, after, dialog_first,
                policy == ALWAYS, policy == SUPPRESSED, events, inputs,
                reconciles,
                cpu_total * 1000, wall_total * 1000, failures - before);
            fflush(stdout);
          }
  printf("summary,failures=%d\n", failures);
  return failures ? 1 : 0;
}
