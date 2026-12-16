#include "style-storage.h"
#include <stdlib.h>

#ifdef __EMSCRIPTEN__
#include <emscripten.h>
#include "platform.h"

EM_JS(char *, read_browser_styles, (int *status, int installed), {
    try {
        const text = localStorage.getItem(installed ? 'md-edit.offline.styles.v1' : 'md-edit.styles.v1');
        HEAP32[Number(status) >> 2] = text === null ? 0 : 1;
        return text === null ? 0n : BigInt(stringToNewUTF8(text));
    } catch (error) {
        HEAP32[Number(status) >> 2] = -1;
        return 0n;
    }
});

int md_legacy_styles(char **text) {
    int status = 0;
    *text = read_browser_styles(&status, md_home_screen());
    return status;
}

#else
#include <errno.h>
#include <stdio.h>
#include <string.h>

int md_legacy_styles(char **text) {
    *text = NULL;
    const char *home = getenv("HOME");
    if (!home || !*home) return -1;
    char path[4096];
    int n = snprintf(path, sizeof path, "%s/Library/Application Support/md-edit/styles.json", home);
    if (n < 0 || (size_t)n >= sizeof path) return -1;
    FILE *file = fopen(path, "rb");
    if (!file) return errno == ENOENT ? 0 : -1;
    long length = -1;
    if (fseek(file, 0, SEEK_END) == 0) length = ftell(file);
    char *value = length >= 0 && fseek(file, 0, SEEK_SET) == 0
        ? malloc((size_t)length + 1) : NULL;
    bool ok = value && fread(value, 1, (size_t)length, file) == (size_t)length &&
        fgetc(file) == EOF && !ferror(file) && !memchr(value, 0, (size_t)length);
    fclose(file);
    if (!ok) {
        free(value);
        return -1;
    }
    value[length] = 0;
    *text = value;
    return 1;
}

#endif
