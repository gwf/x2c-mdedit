import "x2cui" with AppMenu;
#include "app.x"
#include "app-about.h"
#include "app-update-dialog.x"

void md_run_window(MdApp state, App app) {
  auto AppMenu menu = AppMenu.open_with_updates(app, String.new(APP_NAME), String.new(APP_VERSION), true);
  menu.set_about(String.new(APP_BUILD), String.new(APP_AUTHOR),
    String.new(APP_HOMEPAGE), String.new(APP_BUILT_WITH));
  auto AppUpdateDialog updates = AppUpdateDialog.new(String.new(APP_ID), String.new(APP_SLUG),
    String.new(APP_HOMEPAGE), String.new(APP_VERSION), String.new(APP_BUILD), String.new(APP_COMMIT));
  state.updates = updates;
  defer { state.updates = NULL; }
  state.run(app, menu, draw, route);
}

static void draw(Ui ui, void *user) {
  MdApp state = user;
  state.draw(ui);
  AppUpdateDialog.draw(state.updates, state.menu, ui);
}

static bool route(Ui ui, void *user, const cui_input_event *event) {
  MdApp state = user;
  return !state.updates.visible && state.event(ui, event);
}
