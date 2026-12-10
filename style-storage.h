#ifndef MD_STYLE_STORAGE_H
#define MD_STYLE_STORAGE_H

#include <stdbool.h>

/* On success, the caller frees *text. Status is 0 for a missing config. */
int md_style_read(char **text);
enum { MD_STYLE_WRITE_FAILED, MD_STYLE_WRITE_SAVED, MD_STYLE_WRITE_CONFLICT };
/* Fails with MD_STYLE_WRITE_CONFLICT unless the stored text equals previous. */
int md_style_write(const char *previous, const char *text);
/* Replaces the stored text even when it cannot be read. */
int md_style_replace(const char *text);

#endif
