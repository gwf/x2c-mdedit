#include "ollama.h"
#include <stdlib.h>
#include <string.h>

#ifdef __EMSCRIPTEN__
// The web editor has no model connection.
MdOllama *md_ollama_start(const char *json) { return NULL; }
int md_ollama_poll(MdOllama *op) { return -1; }
const char *md_ollama_reply(MdOllama *op) { return NULL; }
void md_ollama_close(MdOllama *op) {}
#else
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

enum { REPLY_LIMIT = 16384 };

struct MdOllama {
    char reply[REPLY_LIMIT + 1];
    int length, fd, pid;
};

const char *md_ollama_reply(MdOllama *op) { return op->reply; }

extern char **environ;

// Use the same system curl as the updater. The request goes over stdin,
// never in command arguments, temporary files or logs.
MdOllama *md_ollama_start(const char *json) {
    char *args[] = {"/usr/bin/curl", "-q", "--silent", "--fail", "--noproxy", "*",
        "--max-time", "45", "--max-filesize", "16384", "-H", "Content-Type: application/json",
        "--data-binary", "@-", "http://127.0.0.1:11434/api/chat", NULL};
    MdOllama *op = calloc(1, sizeof *op);
    if (!op) return NULL;
    int pair[2];
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, pair)) { free(op); return NULL; }
    op->fd = pair[0];
    posix_spawn_file_actions_t io;
    if (posix_spawn_file_actions_init(&io)) goto fail;
    int error = posix_spawn_file_actions_addclose(&io, pair[0]) ||
        posix_spawn_file_actions_adddup2(&io, pair[1], STDIN_FILENO) ||
        posix_spawn_file_actions_adddup2(&io, pair[1], STDOUT_FILENO) ||
        posix_spawn_file_actions_addclose(&io, pair[1]) ||
        posix_spawn(&op->pid, args[0], &io, NULL, args, environ);
    posix_spawn_file_actions_destroy(&io);
    if (error) { op->pid = 0; goto fail; }
    close(pair[1]);
    int flags = MSG_DONTWAIT;
#ifdef SO_NOSIGPIPE
    int on = 1;
    if (setsockopt(op->fd, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof on)) goto cancel;
#else
    flags |= MSG_NOSIGNAL;
#endif
    size_t n = strlen(json);
    if (send(op->fd, json, n, flags) != (ssize_t)n || shutdown(op->fd, SHUT_WR)) goto cancel;
    return op;
fail:
    close(pair[1]);
cancel:
    md_ollama_close(op);
    return NULL;
}

int md_ollama_poll(MdOllama *op) {
    for (;;) {
        char *at = op->reply + op->length;
        ssize_t n = recv(op->fd, at, sizeof op->reply - op->length, MSG_DONTWAIT);
        if (n < 0) return errno == EAGAIN || errno == EINTR ? 0 : -1;
        if (!n) break;
        if (memchr(at, 0, n) || (op->length += n) > REPLY_LIMIT) return -1;
    }
    int status;
    int done = waitpid(op->pid, &status, WNOHANG);
    if (!done || (done < 0 && errno == EINTR)) return 0;
    op->pid = 0;
    return done > 0 && WIFEXITED(status) && !WEXITSTATUS(status) && op->length ? 1 : -1;
}

void md_ollama_close(MdOllama *op) {
    if (!op) return;
    close(op->fd);
    if (op->pid > 0) {
        kill(op->pid, SIGKILL);
        while (waitpid(op->pid, NULL, 0) < 0 && errno == EINTR) {}
    }
    free(op);
}
#endif
