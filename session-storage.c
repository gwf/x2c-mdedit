/* The native file and browser transaction share the same compare/write contract. */
#include "session-storage.h"
#include <stdbool.h>
#include <stdint.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

enum { ID_SIZE = 32, META_LIMIT = 16 * 1024, BODY_LIMIT = 512 * 1024 * 1024,
    LIST_LIMIT = 16 * 1024 * 1024, PINS_LIMIT = 1024 * 1024 };
enum { LIST, READ, WRITE, REMOVE };
static const char pins_key[] = MD_PINS_KEY;

struct MdSessionOp {
    atomic_int refs, status;
    int action;
    bool trash;
    char id[ID_SIZE + 1], expected[ID_SIZE + 1], version[ID_SIZE + 1];
    unsigned char *metadata, *body;
    size_t metadata_size, body_size;
};

static bool valid_id(const char *id) {
    if (!id || strlen(id) != ID_SIZE) return false;
    for (size_t i = 0; i < ID_SIZE; i++)
        if (!strchr("0123456789abcdef", id[i])) return false;
    return true;
}

void md_session_close(MdSessionOp *op) {
    if (!op || atomic_fetch_sub(&op->refs, 1) != 1) return;
    free(op->metadata);
    free(op->body);
    free(op);
}

static void finish(MdSessionOp *op, int status) {
    atomic_store(&op->status, status);
    md_session_close(op);
}

int md_session_status(MdSessionOp *op) {
    return op ? atomic_load(&op->status) : MD_SESSION_ERROR;
}

const char *md_session_version(MdSessionOp *op) { return op->version; }

const unsigned char *md_session_metadata(MdSessionOp *op, size_t *size) {
    *size = op->metadata_size;
    return op->metadata;
}

const unsigned char *md_session_body(MdSessionOp *op, size_t *size) {
    *size = op->body_size;
    return op->body;
}

#ifdef __EMSCRIPTEN__
#include <emscripten.h>
#include "platform.h"

EM_JS(int, md_session_id, (char *destination), {
    try {
        const bytes = crypto.getRandomValues(new Uint8Array(16));
        const hex = '0123456789abcdef';
        const at = Number(destination);
        for (let i = 0; i < bytes.length; i++) {
            HEAPU8[at + 2 * i] = hex.charCodeAt(bytes[i] >> 4);
            HEAPU8[at + 2 * i + 1] = hex.charCodeAt(bytes[i] & 15);
        }
        HEAPU8[at + 32] = 0;
        return 1;
    } catch (_) { return 0; }
});

EMSCRIPTEN_KEEPALIVE uintptr_t md_session_web_allocate(MdSessionOp *op, int part, size_t length) {
    if (length > (part ? BODY_LIMIT : LIST_LIMIT)) return 0;
    unsigned char *bytes = malloc(length ? length : 1);
    if (!bytes) return 0;
    if (part) { op->body = bytes; op->body_size = length; }
    else { op->metadata = bytes; op->metadata_size = length; }
    return (uintptr_t)bytes;
}

EMSCRIPTEN_KEEPALIVE void md_session_web_finish(MdSessionOp *op, int status) {
    finish(op, status);
}

EM_JS(void, submit, (MdSessionOp *op, int verb, const char *key, const char *expected,
    char *version, const void *meta, size_t meta_len, const void *body, size_t body_len, int trash, int installed), {
    const id = UTF8ToString(Number(key));
    const pins = id === 'pins';
    const maxBody = (pins ? 1 : 512) * 1024 * 1024;
    const chunkSize = 16 * 1024 * 1024;
    const wanted = UTF8ToString(Number(expected));
    const next = UTF8ToString(Number(version));
    let database, tx, done = false, status = 1;
    const complete = outcome => {
        if (done) return;
        done = true;
        if (database) database.close();
        _md_session_web_finish(op, outcome);
    };
    const fail = () => {
        status = 4;
        if (tx) {
            try { tx.abort(); return; } catch (_) {}
        }
        complete(status);
    };
    const valid = head => head && /^[0-9a-f]{32}$/.test(head.version) &&
        head.metadata instanceof ArrayBuffer && head.metadata.byteLength >= 3 &&
        head.metadata.byteLength <= 16384 &&
        Number.isInteger(head.length) && head.length > 0 && head.length <= maxBody;
    const output = (part, length) => {
        const at = Number(_md_session_web_allocate(op, part, BigInt(length)));
        if (!at) throw new Error('Session allocation failed');
        return at;
    };
    try {
        const prefix = installed ? 'MDEdit.offline.' : 'MDEdit.';
        const request = indexedDB.open(prefix + (trash ? 'trash.v1' : pins ? 'pins.v1' : 'sessions.v1'), 1);
        request.onblocked = () => complete(4);
        request.onupgradeneeded = () => {
            if (done) { request.transaction.abort(); return; }
            request.result.createObjectStore('sessions');
            request.result.createObjectStore('chunks');
        };
        request.onerror = () => complete(4);
        request.onsuccess = () => {
            database = request.result;
            if (done) { database.close(); return; }
            try {
                tx = database.transaction(['sessions', 'chunks'], verb >= 2 ? 'readwrite' : 'readonly',
                    verb >= 2 ? {durability: 'strict'} : undefined);
                tx.oncomplete = () => complete(status);
                tx.onabort = () => complete(4);
                const sessions = tx.objectStore('sessions');
                const chunks = tx.objectStore('chunks');
                if (verb === 0) {
                    const rows = [];
                    let length = 0;
                    const cursor = sessions.openCursor();
                    cursor.onsuccess = () => {
                        try {
                            const row = cursor.result;
                            if (row) {
                                if (typeof row.key === 'string' && /^[0-9a-f]{32}$/.test(row.key)) {
                                    const head = valid(row.value) ? row.value :
                                        {version: '0'.repeat(32), metadata: Uint8Array.of(2, 0, 0).buffer};
                                    rows.push([row.key, head]);
                                    length += 68 + head.metadata.byteLength;
                                    if (length > 16 * 1024 * 1024) { fail(); return; }
                                }
                                row.continue();
                                return;
                            }
                            let at = output(0, length);
                            const encoder = new TextEncoder();
                            for (const [id, head] of rows) {
                                HEAPU8.set(encoder.encode(id + head.version), at);
                                const count = head.metadata.byteLength;
                                new DataView(HEAPU8.buffer).setUint32(at + 64, count, true);
                                HEAPU8.set(new Uint8Array(head.metadata), at + 68);
                                at += 68 + count;
                            }
                        } catch (_) { fail(); }
                    };
                    return;
                }
                const lookup = sessions.get(id);
                lookup.onsuccess = () => {
                    try {
                        const old = lookup.result;
                        if (old && !valid(old)) { fail(); return; }
                        if (verb === 1) {
                            if (!old) { status = 2; return; }
                            stringToUTF8(old.version, Number(version), 33);
                            const metadata = output(0, old.metadata.byteLength);
                            HEAPU8.set(new Uint8Array(old.metadata), metadata);
                            const storage = output(1, old.length);
                            for (let offset = 0, i = 0; offset < old.length; offset += chunkSize, i++) {
                                const piece = chunks.get([id, i]);
                                piece.onsuccess = () => {
                                    try {
                                        const value = piece.result;
                                        if (!(value instanceof ArrayBuffer) ||
                                            value.byteLength !== Math.min(old.length - offset, chunkSize)) {
                                            fail(); return;
                                        }
                                        HEAPU8.set(new Uint8Array(value), storage + offset);
                                    } catch (_) { fail(); }
                                };
                            }
                            return;
                        }
                        if ((old ? old.version : '') !== wanted) { status = 3; return; }
                        if (old) {
                            for (let i = 0; i < Math.ceil(old.length / chunkSize); i++) chunks.delete([id, i]);
                        }
                        if (verb === 3) { sessions.delete(id); return; }
                        const start = Number(body), length = Number(body_len);
                        for (let offset = 0, i = 0; offset < length; offset += chunkSize, i++) {
                            const piece = HEAPU8.slice(start + offset, start + Math.min(length, offset + chunkSize));
                            chunks.put(piece.buffer, [id, i]);
                        }
                        const startMeta = Number(meta);
                        sessions.put({version: next, length,
                            metadata: HEAPU8.slice(startMeta, startMeta + Number(meta_len)).buffer}, id);
                    } catch (_) { fail(); }
                };
            } catch (_) { fail(); }
        };
    } catch (_) { fail(); }
});

static void start(MdSessionOp *op) {
    submit(op, op->action, op->id, op->expected, op->version,
        op->metadata, op->metadata_size, op->body, op->body_size, op->trash, md_home_screen());
}

#else

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdio.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

int md_session_id(char *id) {
    unsigned char random[16];
    int fd = open("/dev/urandom", O_RDONLY | O_CLOEXEC);
    if (fd < 0) return 0;
    ssize_t received = read(fd, random, sizeof random);
    close(fd);
    if (received != sizeof random) return 0;
    const char hex[] = "0123456789abcdef";
    for (size_t i = 0; i < sizeof random; i++) {
        id[2 * i] = hex[random[i] >> 4];
        id[2 * i + 1] = hex[random[i] & 15];
    }
    id[32] = 0;
    return 1;
}

static int open_directory(const MdSessionOp *op) {
    const char *base = getenv("XDG_STATE_HOME");
    const char *suffix = "/mdedit";
    if (!base || base[0] != '/') {
        base = getenv("HOME");
        suffix = "/.local/state/mdedit";
    }
    if (!base || base[0] != '/') return -1;
    char path[4096];
    const char *subdir = op->trash ? "/trash" : !strcmp(op->id, pins_key) ? "" : "/sessions";
    int length = snprintf(path, sizeof path, "%s%s%s", base, suffix, subdir);
    if (length < 0 || (size_t)length >= sizeof path) return -1;
    for (char *at = path + 1; ; at++) {
        if (*at != '/' && *at) continue;
        char saved = *at;
        *at = 0;
        if (mkdir(path, 0700) && errno != EEXIST) return -1;
        *at = saved;
        if (!saved) break;
    }
    int dir = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
    if (dir < 0) return -1;
    struct stat info;
    if (fstat(dir, &info) || info.st_uid != geteuid() || (info.st_mode & 0077)) {
        close(dir);
        return -1;
    }
    return dir;
}

static bool read_exact(int fd, void *bytes, size_t length) {
    unsigned char *at = bytes;
    while (length) {
        ssize_t n = read(fd, at, length);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return false;
        at += n;
        length -= (size_t)n;
    }
    return true;
}

static bool write_exact(int fd, const void *bytes, size_t length) {
    const unsigned char *at = bytes;
    while (length) {
        ssize_t n = write(fd, at, length);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return false;
        at += n;
        length -= (size_t)n;
    }
    return true;
}

static void put_size(unsigned char *at, size_t n) {
    for (size_t i = 0; i < 4; i++) at[i] = (unsigned char)(n >> (8 * i));
}

static size_t read_size(const unsigned char *at) {
    return (size_t)at[0] | (size_t)at[1] << 8 | (size_t)at[2] << 16 | (size_t)at[3] << 24;
}

static bool read_header(int file, char *version, size_t *metadata, size_t *body) {
    unsigned char header[44];
    struct stat st;
    if (fstat(file, &st) || !S_ISREG(st.st_mode) ||
        !read_exact(file, header, sizeof header) || memcmp(header, "MDF1", 4)) return false;
    memcpy(version, header + 4, ID_SIZE);
    version[ID_SIZE] = 0;
    *metadata = read_size(header + 36);
    *body = read_size(header + 40);
    return valid_id(version) && *metadata >= 3 && *metadata <= META_LIMIT &&
        *body && *body <= BODY_LIMIT &&
        (uint64_t)st.st_size == sizeof header + *metadata + *body;
}

static int read_note(MdSessionOp *op, int dir) {
    int file = openat(dir, op->id, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
    if (file < 0) return errno == ENOENT ? MD_SESSION_MISSING : MD_SESSION_ERROR;
    int status = MD_SESSION_ERROR;
    if (read_header(file, op->version, &op->metadata_size, &op->body_size) &&
        (strcmp(op->id, pins_key) || op->body_size <= PINS_LIMIT)) {
        op->metadata = malloc(op->metadata_size ? op->metadata_size : 1);
        op->body = malloc(op->body_size);
        if (op->metadata && op->body && read_exact(file, op->metadata, op->metadata_size) &&
            read_exact(file, op->body, op->body_size)) status = MD_SESSION_OK;
    }
    close(file);
    return status;
}

static int list_notes(MdSessionOp *op, int dir) {
    int listing = dup(dir);
    if (listing < 0) return MD_SESSION_ERROR;
    DIR *stream = fdopendir(listing);
    if (!stream) { close(listing); return MD_SESSION_ERROR; }
    int status = MD_SESSION_OK;
    struct dirent *item;
    while ((item = readdir(stream))) {
        if (!valid_id(item->d_name)) continue;
        int file = openat(dir, item->d_name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
        if (file < 0) continue;
        char version[33];
        size_t metadata, body;
        bool valid = read_header(file, version, &metadata, &body);
        if (!valid) { memset(version, '0', 32); metadata = 3; }
        size_t count = op->metadata_size + 68 + metadata;
        unsigned char *grown = count > LIST_LIMIT ? NULL : realloc(op->metadata, count);
        if (!grown) { close(file); status = MD_SESSION_ERROR; break; }
        op->metadata = grown;
        unsigned char *row = grown + op->metadata_size;
        memcpy(row, item->d_name, 32);
        memcpy(row + 32, version, 32);
        if (valid && !read_exact(file, row + 68, metadata)) valid = false;
        if (!valid) {
            row[68] = 2;
            row[69] = row[70] = 0;
            metadata = 3;
        }
        put_size(row + 64, metadata);
        op->metadata_size += 68 + metadata;
        close(file);
    }
    closedir(stream);
    return status;
}

static int commit(MdSessionOp *op, int dir, const char *staged) {
    int lock = openat(dir, ".lock", O_CREAT | O_NOFOLLOW | O_RDWR | O_CLOEXEC, 0600);
    if (lock < 0) return MD_SESSION_ERROR;
    int status = MD_SESSION_ERROR;
    if (flock(lock, LOCK_EX) == 0) {
        char current[ID_SIZE + 1] = "";
        size_t metadata, body;
        int file = openat(dir, op->id, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC);
        bool valid = file < 0 ? errno == ENOENT : read_header(file, current, &metadata, &body);
        if (file >= 0) close(file);
        if (valid && strcmp(current, op->expected)) status = MD_SESSION_CONFLICT;
        else if (valid) {
            int error = staged ? renameat(dir, staged, dir, op->id) : unlinkat(dir, op->id, 0);
            if (!error) status = fsync(dir) ? MD_SESSION_UNCERTAIN : MD_SESSION_OK;
        }
    }
    close(lock);
    return status;
}

static int write_note(MdSessionOp *op, int dir) {
    char staged[ID_SIZE + 2] = ".";
    memcpy(staged + 1, op->version, ID_SIZE + 1);
    int file = openat(dir, staged, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC, 0600);
    if (file < 0) return MD_SESSION_ERROR;
    unsigned char header[44];
    memcpy(header, "MDF1", 4);
    memcpy(header + 4, op->version, 32);
    put_size(header + 36, op->metadata_size);
    put_size(header + 40, op->body_size);
    bool ok = write_exact(file, header, sizeof header) &&
        write_exact(file, op->metadata, op->metadata_size) &&
        write_exact(file, op->body, op->body_size) && !fsync(file);
    if (close(file)) ok = false;
    int status = ok ? commit(op, dir, staged) : MD_SESSION_ERROR;
    if (status != MD_SESSION_OK && status != MD_SESSION_UNCERTAIN) unlinkat(dir, staged, 0);
    return status;
}

static void *run(void *argument) {
    MdSessionOp *op = argument;
    int dir = open_directory(op);
    int status = MD_SESSION_ERROR;
    if (dir >= 0) {
        switch (op->action) {
            case LIST: status = list_notes(op, dir); break;
            case READ: status = read_note(op, dir); break;
            case WRITE: status = write_note(op, dir); break;
            case REMOVE: status = commit(op, dir, NULL); break;
        }
        close(dir);
    }
    finish(op, status);
    return NULL;
}

static void start(MdSessionOp *op) {
    pthread_t thread;
    if (pthread_create(&thread, NULL, run, op)) finish(op, MD_SESSION_ERROR);
    else pthread_detach(thread);
}

#endif

static MdSessionOp *operation(int action, const char *id, const char *expected) {
    if (expected && !valid_id(expected)) return NULL;
    MdSessionOp *op = calloc(1, sizeof *op);
    if (!op) return NULL;
    atomic_init(&op->refs, 1);
    atomic_init(&op->status, MD_SESSION_PENDING);
    op->action = action;
    if (id) strcpy(op->id, id);
    if (expected) memcpy(op->expected, expected, ID_SIZE);
    return op;
}

static MdSessionOp *submit_op(MdSessionOp *op) {
    if (op) {
        atomic_fetch_add(&op->refs, 1);
        start(op);
    }
    return op;
}

MdSessionOp *md_session_list(void) { return submit_op(operation(LIST, NULL, NULL)); }
MdSessionOp *md_session_read(const char *id) {
    return (valid_id(id) || (id && !strcmp(id, pins_key)))
        ? submit_op(operation(READ, id, NULL)) : NULL;
}

static MdSessionOp *write_record(const char *id, const char *expected,
    const void *metadata, size_t metadata_size, const void *body, size_t body_size, bool trash) {
    bool pins = id && !strcmp(id, pins_key);
    if ((!pins && !valid_id(id)) || metadata_size < 3 || metadata_size > META_LIMIT ||
        !body_size || body_size > (pins ? PINS_LIMIT : BODY_LIMIT)) return NULL;
    MdSessionOp *op = operation(WRITE, id, expected);
    if (!op) return NULL;
    op->trash = trash;
    op->metadata = malloc(metadata_size);
    op->body = malloc(body_size);
    if (!op->metadata || !op->body || !md_session_id(op->version)) {
        md_session_close(op);
        return NULL;
    }
    memcpy(op->metadata, metadata, metadata_size);
    memcpy(op->body, body, body_size);
    op->metadata_size = metadata_size;
    op->body_size = body_size;
    return submit_op(op);
}

MdSessionOp *md_session_write(const char *id, const char *expected,
    const void *metadata, size_t metadata_size, const void *body, size_t body_size) {
    return write_record(id, expected, metadata, metadata_size, body, body_size, false);
}

MdSessionOp *md_trash_list(void) {
    MdSessionOp *op = operation(LIST, NULL, NULL);
    if (op) op->trash = true;
    return submit_op(op);
}

MdSessionOp *md_trash_add(const char *id, const void *metadata, size_t metadata_size) {
    return valid_id(id) ? write_record(id, NULL, metadata, metadata_size, "1", 1, true) : NULL;
}

MdSessionOp *md_trash_remove(const char *id, const char *expected) {
    if (!expected || !valid_id(id)) return NULL;
    MdSessionOp *op = operation(REMOVE, id, expected);
    if (op) op->trash = true;
    return submit_op(op);
}

MdSessionOp *md_session_remove(const char *id, const char *expected) {
    if (!expected || !valid_id(id)) return NULL;
    return submit_op(operation(REMOVE, id, expected));
}
