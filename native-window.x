import "x2cui" with AppMenu;
#include "app.x"
#include "app-about.h"
import "app_crash" with AppCrash;
import "app_native" with NativeApp;

void md_mark_test(bool fixture) { AppCrash.mark_test(fixture); }

void md_run_window(MdApp state, App app) {
  auto NativeApp host = $native_app(app, true);
  state.native = host;
  defer state.native = NULL;
  state.run(app, host.menu, draw, route);
}

static void draw(Ui ui, void *user) {
  MdApp state = user;
  NativeApp host = state.native;
  ui.box (dir: stack, width: fill, height: fill) {
    ui.column (width: fill, height: fill) state.draw(ui);
    host.notice(ui);
  }
  host.dialogs(ui);
}

static bool route(Ui ui, void *user, const cui_input_event *event) {
  MdApp state = user;
  NativeApp host = state.native;
  return !host.owns_input(ui, event) && state.event(ui, event);
}
