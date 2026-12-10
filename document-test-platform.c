#ifdef __EMSCRIPTEN__
#include <emscripten.h>
void md_document_test_pause(void) { emscripten_sleep(1); }
EM_JS(void, md_document_test_cleanup, (const char *space), {
    const request = indexedDB.deleteDatabase(UTF8ToString(Number(space)));
    const completion = new Promise((resolve, reject) => {
        request.onsuccess = () => resolve();
        request.onerror = () => reject(request.error);
    });
    (window.mdDocumentCleanup ||= []).push(completion);
});
EM_JS(void, md_document_test_finish, (int result), { window.mdDocumentResult = result; });
#else
void md_document_test_pause(void) { }
void md_document_test_cleanup(const char *space) { (void)space; }
void md_document_test_finish(int result) { (void)result; }
#endif
