#include "english.h"
#include <string.h>
#include "english-data.inc"

int md_english_available(void) { return *words != 0; }

// Index every sixteenth word. Within a group the level precedes each
// NUL-terminated word. No dictionary allocation or startup pass.
int md_english_level(const char *word) {
    int first = 0, last = sizeof offsets / sizeof *offsets;
    while (first + 1 < last) {
        int mid = (first + last) / 2;
        if (strcmp(words + offsets[mid] + 1, word) <= 0) first = mid;
        else last = mid;
    }
    const char *entry = words + offsets[first];
    for (int i = 0; i < 16 && *entry; i++) {
        int cmp = strcmp(entry + 1, word);
        if (!cmp) return *entry;
        if (cmp > 0) break;
        entry += 2 + strlen(entry + 1);
    }
    return 0;
}
