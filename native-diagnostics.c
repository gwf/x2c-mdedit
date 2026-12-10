#include "native-diagnostics.h"
#ifndef __EMSCRIPTEN__
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>

/* Only semantic labels enter this opt-in, local development log. */
void md_native_action(const char *action) {
  static const char *allowed[] = {
    "settings.open", "settings.close", "theme.light", "theme.dark",
    "document.new", "document.open", "document.save", "document.save-as",
    "document.close", "document.quit", "style.select", "style.save",
    "style.rename", "style.delete"
  };
  const char *path = getenv("MDEDIT_ACTION_LOG");
  if (!path || !*path || !action) return;
  size_t i;
  for (i = 0; i < sizeof allowed / sizeof *allowed; i++)
    if (!strcmp(action, allowed[i])) break;
  if (i == sizeof allowed / sizeof *allowed) return;
  struct stat info;
  const char *mode = !stat(path, &info) && info.st_size >= 65536 ? "w" : "a";
  FILE *out = fopen(path, mode);
  if (!out) return;
  fprintf(out, "{\"action\":\"%s\"}\n", action);
  fclose(out);
}
#else
void md_native_action(const char *action) { (void) action; }
#endif
