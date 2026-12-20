import "x2cui" with AppMenu;
#include "app.x"
#include "app-identity.h"

int md_relaunch(void) => 0;

void md_mark_test(bool fixture) { (void)fixture; }

void md_run_window(MdApp state, App app) {
  auto AppMenu menu = AppMenu.open(app, String.new(APP_NAME), String.new(APP_VERSION), true);
  state.run(app, menu, draw, route);
}

static void draw(Ui ui, void *user) {
  MdApp state = user;
  state.draw(ui);
}

static bool route(Ui ui, void *user, const cui_input_event *event) {
  MdApp state = user;
  return state.event(ui, event);
}

int md_native_check(MdApp state) {
  (void)state;
  fputs("--window-check requires the native macOS build.\n", stderr);
  return 1;
}
