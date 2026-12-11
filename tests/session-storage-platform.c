#include <stdint.h>

#ifdef __EMSCRIPTEN__
#include <emscripten.h>
#include <emscripten/heap.h>

uint64_t md_session_test_peak(void) { return emscripten_get_heap_size(); }
int md_session_test_browser(void) { return 1; }

EM_JS(void, inject_quota_failure, (), {
    const put = IDBObjectStore.prototype.put;
    IDBObjectStore.prototype.put = function(value, key) {
        if (!['MDEdit.sessions.spike', 'MDEdit.sessions.v1'].includes(this.transaction.db.name)) {
            return put.call(this, value, key);
        }
        IDBObjectStore.prototype.put = put;
        throw new DOMException('Injected checkpoint quota failure', 'QuotaExceededError');
    };
});
void md_session_test_fail_next_write(void) { inject_quota_failure(); }

#else
#include <sys/resource.h>

uint64_t md_session_test_peak(void) {
    struct rusage usage;
    if (getrusage(RUSAGE_SELF, &usage)) return 0;
#ifdef __APPLE__
    return (uint64_t)usage.ru_maxrss;
#else
    return (uint64_t)usage.ru_maxrss * 1024;
#endif
}

int md_session_test_browser(void) { return 0; }
void md_session_test_fail_next_write(void) {}
#endif
