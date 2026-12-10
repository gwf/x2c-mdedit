import "x2cui" with Ui;
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "cocoa-input-test.h"

typedef struct Boundary {
  Ui ui;
  cui_app *app;
  cui_sw_renderer *renderer;
  char text[4096];
  cui_code_editor_result result;
  bool left_seen;
  int mods_seen;
} Boundary;

int main(int argc, char **argv) {
  bool native = argc > 1 && !strcmp(argv[1], "--native");
  void *pool = md_native_pool();
  defer md_native_drain(pool);

  int failures = 0;
  for (int sequence = 0; sequence < 3; sequence++)
    for (int split = 0; split < 2; split++)
      failures += run(native, sequence, split);
  printf("summary,semantic_failures=%d\n", failures);
  return failures ? 1 : 0;
}

static int run(bool native, int sequence, bool split) {
  Boundary probe = {0};
  defer probe.close();
  if (native) {
    cui_app_desc desc = {
      .title = "md-edit input boundary probe",
      .width = 560, .height = 300, .hidden = true, .continuous = true,
      .renderer = CUI_RENDERER_SOFTWARE
    };
    probe.app = cui_app_create(&desc);
    if (!probe.app) {
      puts("BLOCKED: hidden native window creation failed");
      return 2;
    }
    probe.ui = cui_app_ui(probe.app);
  } else {
    probe.renderer = cui_sw_create();
    cui_ctx_desc desc = { .renderer = cui_sw_iface(probe.renderer) };
    probe.ui = cui_create(&desc);
    probe.ui.set_viewport(560, 300, 1);
  }
  probe.ui.set_reduced_motion(true);
  for (int i = 0; i < 3; i++) probe.frame();
  probe.ui.code_editor_select("document", 0, 0);
  probe.frame();

  const char *expected;
  if (sequence == 0) {
    probe.commit("A");
    if (split) probe.frame();
    probe.left();
    if (split) probe.frame();
    probe.commit("B");
    expected = "BA";
  } else if (sequence == 1) {
    probe.left();
    if (split) probe.frame();
    probe.commit("AB");
    expected = "AB";
  } else {
    expected = "é中🙂";
    probe.commit(expected);
  }
  probe.frame();

  bool failed = strcmp(probe.text, expected) != 0;
  printf("case,path=%s,sequence=%d,delivery=%s,expected=%s,actual=%s,"
         "cursor=%d,anchor=%d,focused=%d,left_seen=%d,mods=%d,result=%s\n",
         native ? "cocoa-responder" : "offscreen", sequence,
         split ? "split" : "one-batch", expected, probe.text,
         probe.result.cursor, probe.result.anchor, probe.result.focused,
         probe.left_seen, probe.mods_seen, failed ? "FAIL" : "PASS");
  fflush(stdout);
  return failed;
}

static void Boundary.frame(Boundary &probe) {
  Ui ui = probe.ui;
  if (probe.app) {
    if (!cui_app_frame(probe.app)) abort();
  } else {
    ui.begin_frame(0);
  }
  probe.left_seen = ui.key_pressed(CUI_KEY_LEFT);
  probe.mods_seen = ui.key_mods();
  cui_code_editor_opts options = { .height = 240, .no_line_numbers = true };
  probe.result = cui_code_editor_ex(ui, "document", probe.text,
                                    sizeof probe.text, &options);
  ui.end_frame();
}

static void Boundary.commit(Boundary &probe, const char *text) {
  if (probe.app) md_native_commit(cui_app_native_window(probe.app), text);
  else probe.ui.input_text(text);
}

static void Boundary.left(Boundary &probe) {
  if (probe.app) {
    void *window = cui_app_native_window(probe.app);
    md_native_left(window, true);
    md_native_left(window, false);
  } else {
    probe.ui.input_key(CUI_KEY_LEFT, true, 0);
    probe.ui.input_key(CUI_KEY_LEFT, false, 0);
  }
}

static void Boundary.close(Boundary &probe) {
  if (probe.app) cui_app_destroy(probe.app);
  else if (probe.renderer) {
    cui_destroy(probe.ui);
    cui_sw_destroy(probe.renderer);
  }
}
