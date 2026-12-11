#ifndef MD_COCOA_INPUT_TEST_H
#define MD_COCOA_INPUT_TEST_H
/* Test-only calls to Cocoa's public responder methods. No event interception. */
#include <objc/message.h>
#include <objc/runtime.h>
#include <stdint.h>
typedef struct { unsigned long location, length; } MdNativeRange;
typedef struct { double x, y; } MdNativePoint;
static id md_native_get(id obj, const char *name) {
    return ((id (*)(id, SEL))objc_msgSend)(obj, sel_registerName(name));
}
static id md_native_string(const char *text) {
    return ((id (*)(id, SEL, const char *))objc_msgSend)((id)objc_getClass("NSString"), sel_registerName("stringWithUTF8String:"), text);
}
static void *md_native_pool(void) {
    id pool = md_native_get((id)objc_getClass("NSAutoreleasePool"), "alloc");
    return md_native_get(pool, "init");
}
static void md_native_drain(void *pool) {
    ((void (*)(id, SEL))objc_msgSend)((id)pool, sel_registerName("drain"));
}
static void md_native_commit(void *window, const char *text) {
    id view = md_native_get((id)window, "contentView");
    MdNativeRange range = { UINT64_MAX, 0 };
    ((void (*)(id, SEL, id, MdNativeRange))objc_msgSend)(view, sel_registerName("insertText:replacementRange:"), md_native_string(text), range);
}
static void md_native_key(void *window, bool down, unsigned short code, const char *characters) {
    long number = ((long (*)(id, SEL))objc_msgSend)((id)window, sel_registerName("windowNumber"));
    MdNativePoint point = {0, 0}; id chars = md_native_string(characters);
    id event = ((id (*)(id, SEL, unsigned long, MdNativePoint, unsigned long, double, long, id, id, id, bool, unsigned short))objc_msgSend)(
        (id)objc_getClass("NSEvent"),
        sel_registerName("keyEventWithType:location:modifierFlags:timestamp:windowNumber:context:characters:charactersIgnoringModifiers:isARepeat:keyCode:"),
        down ? 10 : 11, point, 0, 0, number, (id)0, chars, chars, false, code);
    id view = md_native_get((id)window, "contentView");
    ((void (*)(id, SEL, id))objc_msgSend)(view, sel_registerName(down ? "keyDown:" : "keyUp:"), event);
}
static void md_native_left(void *window, bool down) {md_native_key(window,down,123,"\xef\x9c\x82");}
static const char *md_native_window_title(void *window) {
    id title = md_native_get((id)window, "title");
    return ((const char *(*)(id, SEL))objc_msgSend)(title, sel_registerName("UTF8String"));
}
static void md_native_request_close(void *window) {
    ((void (*)(id, SEL, id))objc_msgSend)((id)window, sel_registerName("performClose:"), (id)0);
}
static void md_native_request_quit(void) {
    id app = md_native_get((id)objc_getClass("NSApplication"), "sharedApplication");
    ((void (*)(id, SEL, id))objc_msgSend)(app, sel_registerName("terminate:"), (id)0);
}
static void md_native_set_window_delegate(void *window, bool restore) {
    id app = md_native_get((id)objc_getClass("NSApplication"), "sharedApplication");
    id delegate = restore ? md_native_get(app, "delegate") : (id)0;
    ((void (*)(id, SEL, id))objc_msgSend)((id)window, sel_registerName("setDelegate:"), delegate);
}
#endif
