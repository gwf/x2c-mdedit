import "x2cui" with AppMenu;
#include "app.x"
#include "app-about.h"
import "app_crash" with AppCrash;
import "app_native" with NativeApp;

int md_relaunch(void) => NativeApp.relaunch();

void md_mark_test(bool fixture) { AppCrash.mark_test(fixture); }

void md_run_window(MdApp state, App app) {
  auto NativeApp host = $native_app(app, true);
  host.enable_restart();
  state.native = host;
  defer state.native = NULL;
  state.run(app, host.menu, draw, route);
  if (state.restart == <accept>) {
    // A conflicting checkpoint may have forked the session during quit.
    String argument = "--resume=";
    if (state.active_session) argument = "--resume=" + String.new(state.active_session.id);
    else if (state.file.name && state.file.location)
      argument = Path.join(String.new(state.file.location), String.new(state.file.name));
    if (!host.restart(argument))
      fputs("MDEdit could not schedule restart. Reopen the application manually.\n", stderr);
  }
}

static void draw(Ui ui, void *user) {
  MdApp state = user;
  NativeApp host = state.native;
  ui.box (dir: stack, width: fill, height: fill) {
    ui.column (width: fill, height: fill) state.draw(ui);
    host.notice(ui);
  }
  host.dialogs(ui);
  if (state.restart == <cancel>) {
    host.defer_restart();
    state.restart = 0;
  } else if (host.restart_pending() && !state.restart) state.request_restart(ui);
}

static bool route(Ui ui, void *user, const cui_input_event *event) {
  MdApp state = user;
  NativeApp host = state.native;
  return !host.owns_input(ui, event) && state.event(ui, event);
}
