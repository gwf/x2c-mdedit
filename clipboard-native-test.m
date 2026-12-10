/* Test-only Cocoa clipboard and responder calls. */
#import <Cocoa/Cocoa.h>
#include <spawn.h>
#include <stdbool.h>
#include <stdio.h>
#include <sys/wait.h>
#include <unistd.h>
#include <errno.h>

extern char **environ;
static NSArray<NSPasteboardItem *> *saved_items;
static NSInteger owned_change;

bool md_clipboard_begin(void) {
  NSPasteboard *pasteboard = NSPasteboard.generalPasteboard;
  NSInteger before = pasteboard.changeCount;
  NSMutableArray *items = [NSMutableArray array];
  for (NSPasteboardItem *item in pasteboard.pasteboardItems) {
    NSPasteboardItem *copy = [[NSPasteboardItem alloc] init];
    for (NSString *type in item.types) {
      NSData *data = [item dataForType:type];
      if (!data || ![copy setData:[data copy] forType:type]) return false;
    }
    [items addObject:copy];
  }
  if (pasteboard.changeCount != before) return false;
  saved_items = items;
  owned_change = before;
  return true;
}

bool md_clipboard_owned(void) {
  return NSPasteboard.generalPasteboard.changeCount == owned_change;
}

bool md_clipboard_own(const char *expected) {
  NSPasteboard *pasteboard = NSPasteboard.generalPasteboard;
  NSInteger before = pasteboard.changeCount;
  NSString *text = [pasteboard stringForType:NSPasteboardTypeString];
  if (pasteboard.changeCount != before ||
      ![text isEqualToString:[NSString stringWithUTF8String:expected]]) return false;
  owned_change = before;
  return true;
}

bool md_clipboard_unchanged(const char *expected) {
  if (!md_clipboard_owned()) return false;
  return md_clipboard_own(expected);
}

bool md_clipboard_end(void) {
  bool restored = true;
  if (saved_items && md_clipboard_owned()) {
    NSPasteboard *pasteboard = NSPasteboard.generalPasteboard;
    [pasteboard clearContents];
    if (saved_items.count) restored = [pasteboard writeObjects:saved_items];
  }
  saved_items = nil;
  return restored;
}

void md_clipboard_key(void *window, char key) {
  NSWindow *native = (__bridge NSWindow *)window;
  NSString *characters = [NSString stringWithFormat:@"%c", key];
  unsigned short code = key == 'c' ? 8 : key == 'x' ? 7 : 9;
  for (int down = 1; down >= 0; down--) {
    NSEvent *event = [NSEvent
      keyEventWithType:down ? NSEventTypeKeyDown : NSEventTypeKeyUp
      location:NSZeroPoint modifierFlags:NSEventModifierFlagCommand
      timestamp:0 windowNumber:native.windowNumber context:nil
      characters:characters charactersIgnoringModifiers:characters
      isARepeat:NO keyCode:code];
    if (down) [native.contentView keyDown:event];
    else [native.contentView keyUp:event];
  }
}

void md_clipboard_report(int descriptor) {
  long change = owned_change;
  while (write(descriptor, &change, sizeof change) < 0 && errno == EINTR) { }
  close(descriptor);
}

int md_clipboard_copy_process(const char *binary, const char *mode) {
  int descriptors[2];
  if (pipe(descriptors)) return 1;
  posix_spawn_file_actions_t actions;
  posix_spawn_file_actions_init(&actions);
  posix_spawn_file_actions_adddup2(&actions, descriptors[1], 3);
  if (descriptors[0] != 3) posix_spawn_file_actions_addclose(&actions, descriptors[0]);
  if (descriptors[1] != 3) posix_spawn_file_actions_addclose(&actions, descriptors[1]);
  pid_t process;
  char *arguments[] = {(char *)binary, (char *)mode, "3", NULL};
  int error = posix_spawn(&process, binary, &actions, NULL, arguments, environ);
  posix_spawn_file_actions_destroy(&actions);
  close(descriptors[1]);
  if (error) { close(descriptors[0]); return error; }
  long change;
  ssize_t count;
  do { count = read(descriptors[0], &change, sizeof change); }
  while (count < 0 && errno == EINTR);
  close(descriptors[0]);
  int status;
  if (waitpid(process, &status, 0) < 0) return 1;
  // Claim only the child's reported write, including a failed assertion.
  if (count != sizeof change || NSPasteboard.generalPasteboard.changeCount != change)
    return 1;
  owned_change = change;
  return WIFEXITED(status) ? WEXITSTATUS(status) : 1;
}
