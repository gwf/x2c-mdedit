#ifndef MD_SESSION_STORAGE_H
#define MD_SESSION_STORAGE_H

#include <stddef.h>

typedef struct MdSessionOp MdSessionOp;

enum {
    MD_SESSION_PENDING,
    MD_SESSION_OK,
    MD_SESSION_MISSING,
    MD_SESSION_CONFLICT,
    MD_SESSION_ERROR,
    MD_SESSION_UNCERTAIN
};

/* Session IDs and versions are lowercase hexadecimal, each 32 bytes plus NUL.
   Read and write also accept MD_PINS_KEY, which uses a separate store. */
#define MD_PINS_KEY "pins"
int md_session_id(char *id);
MdSessionOp *md_session_list(void);
MdSessionOp *md_session_read(const char *id);
MdSessionOp *md_session_write(const char *id, const char *expected,
    const void *metadata, size_t metadata_size, const void *body, size_t body_size);
MdSessionOp *md_session_remove(const char *id, const char *expected);
MdSessionOp *md_trash_list(void);
MdSessionOp *md_trash_add(const char *id, const void *metadata, size_t metadata_size);
MdSessionOp *md_trash_remove(const char *id, const char *expected);
int md_session_status(MdSessionOp *op);
const char *md_session_version(MdSessionOp *op);
const unsigned char *md_session_metadata(MdSessionOp *op, size_t *size);
const unsigned char *md_session_body(MdSessionOp *op, size_t *size);
void md_session_close(MdSessionOp *op);

#endif
