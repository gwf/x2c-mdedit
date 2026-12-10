#include "style-storage.h"
#include <stdlib.h>

#ifdef __EMSCRIPTEN__
#include <emscripten.h>

EM_JS(char *, read_browser_styles, (int *status), {
    try {
        const text = localStorage.getItem('md-edit.styles.v1');
        HEAP32[Number(status) >> 2] = text === null ? 0 : 1;
        return text === null ? 0n : BigInt(stringToNewUTF8(text));
    } catch (error) {
        HEAP32[Number(status) >> 2] = -1;
        return 0n;
    }
});

EM_JS(int, write_browser_styles, (const char *previous, const char *text, int replace), {
    try {
        const expected = previous ? UTF8ToString(Number(previous)) : null;
        if (!replace && localStorage.getItem('md-edit.styles.v1') !== expected) return 2;
        localStorage.setItem('md-edit.styles.v1', UTF8ToString(Number(text)));
        return 1;
    } catch (error) {
        return 0;
    }
});

int md_style_read(char **text) {
    int status = 0;
    *text = read_browser_styles(&status);
    return status;
}

int md_style_write(const char *previous, const char *text) {
    return write_browser_styles(previous, text, false);
}

int md_style_replace(const char *text) {
    return write_browser_styles(NULL, text, true);
}

#else
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/file.h>
#include <unistd.h>

static bool style_path(char *path, size_t size, const char *suffix) {
    const char *home = getenv("HOME");
    if (!home || !*home) return false;
    int n = snprintf(path, size, "%s/Library/Application Support/md-edit%s", home, suffix);
    return n >= 0 && (size_t)n < size;
}

int md_style_read(char **text) {
    *text = NULL;
    char path[4096];
    if (!style_path(path, sizeof path, "/styles.json")) return -1;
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

static bool replace_style_config(const char *text) {
    char path[4096], temp[4096];
    if (!style_path(path, sizeof path, "/styles.json") ||
        !style_path(temp, sizeof temp, "/.styles.XXXXXX")) return false;
    int fd = mkstemp(temp);
    if (fd < 0) return false;
    FILE *file = fdopen(fd, "wb");
    bool ok = false;
    if (file) {
        size_t size = strlen(text);
        ok = fwrite(text, 1, size, file) == size && fflush(file) == 0 && fsync(fd) == 0;
        if (fclose(file) != 0) ok = false;
    } else close(fd);
    if (ok && rename(temp, path) == 0) return true;
    unlink(temp);
    return false;
}

static bool make_directories(char *path) {
    for (char *p = path + 1;; p++) {
        if (*p && *p != '/') continue;
        char end = *p;
        struct stat info;
        *p = 0;
        bool ok = mkdir(path, 0700) == 0 || errno == EEXIST ||
            (stat(path, &info) == 0 && S_ISDIR(info.st_mode));
        *p = end;
        if (!ok || !end) return ok;
    }
}

static int write_styles(const char *previous, const char *text, bool replace) {
    char directory[4096], lock_path[4096];
    if (!style_path(directory, sizeof directory, "") ||
        !style_path(lock_path, sizeof lock_path, "/.styles.lock") ||
        !make_directories(directory)) return MD_STYLE_WRITE_FAILED;
    int lock = open(lock_path, O_CREAT | O_RDWR, 0600);
    if (lock < 0) return MD_STYLE_WRITE_FAILED;
    int result = MD_STYLE_WRITE_FAILED;
    if (flock(lock, LOCK_EX) == 0) {
        char *current = NULL;
        int read_status = replace ? 0 : md_style_read(&current);
        if (read_status >= 0) {
            bool same = previous ? current && !strcmp(previous, current) : !current;
            if (!replace && !same) result = MD_STYLE_WRITE_CONFLICT;
            else if (replace_style_config(text)) result = MD_STYLE_WRITE_SAVED;
        }
        free(current);
    }
    close(lock);
    return result;
}

int md_style_write(const char *previous, const char *text) {
    return write_styles(previous, text, false);
}

int md_style_replace(const char *text) {
    return write_styles(NULL, text, true);
}
#endif
