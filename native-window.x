import "x2cui" with AppMenu;
#include "app.x"
#include "app-identity.h"
#include "app-update-dialog.x"

void md_run_window(MdApp state, App app) {
  auto AppMenu menu = AppMenu.open_with_updates(app, APP_NAME, APP_VERSION, true);
  auto AppUpdateDialog updates = AppUpdateDialog.new(APP_ID, APP_SLUG, APP_HOMEPAGE,
    APP_VERSION, APP_BUILD, APP_COMMIT);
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
