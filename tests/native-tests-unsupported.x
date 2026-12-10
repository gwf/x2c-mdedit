#include "app.x"
#include <stdio.h>

// The native window checks drive Cocoa directly. Other platforms report that
// --window-check is unavailable instead of linking the Cocoa test hooks.
int md_native_check(MdApp state) {
  (void)state;
  fputs("mdedit: --window-check requires macOS.\n", stderr);
  return 2;
}
