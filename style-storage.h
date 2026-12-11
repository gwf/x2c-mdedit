#ifndef MD_STYLE_STORAGE_H
#define MD_STYLE_STORAGE_H

#include <stdbool.h>

/* Read the old catalog once when the new preferences store has no catalog.
   Returns 1 with caller-owned text, 0 for absence, or -1 on read failure. */
int md_legacy_styles(char **text);

#endif
