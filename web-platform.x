#include "app.x"

int md_native_check(MdApp state) {
  (void)state;
  fputs("--window-check requires the native macOS build.\n", stderr);
  return 1;
}
