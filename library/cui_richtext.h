#ifndef CUI_RICHTEXT_H
#define CUI_RICHTEXT_H
#include <cui/cui.h>

/* Visible document offsets are UTF-8 byte boundaries. Attributes include the
 * final insertion position, so style has capacity entries, as does text. */
typedef struct cui_rich_style {
    unsigned char marks, kind, depth;
    unsigned short link, info;
} cui_rich_style;
enum { CUI_RICH_BOLD=1, CUI_RICH_ITALIC=2, CUI_RICH_CODE=4, CUI_RICH_STRIKE=8 };
enum { CUI_RICH_PARAGRAPH, CUI_RICH_H1, CUI_RICH_H2, CUI_RICH_H3,
       CUI_RICH_H4, CUI_RICH_H5, CUI_RICH_H6, CUI_RICH_BULLET,
       CUI_RICH_ORDERED, CUI_RICH_QUOTE, CUI_RICH_FENCE, CUI_RICH_RULE,
       CUI_RICH_TASK, CUI_RICH_DONE, CUI_RICH_RAW };

typedef struct cui_rich_document {
    char *text;
    cui_rich_style *style;
    int length;
    size_t capacity;
    int anchor, cursor;
    cui_rich_style typing;
    void *user;
    /* before_edit runs once before an actual change; after_edit runs once
     * after it. kind is 1 insertion, 2 deletion, 3 replacement. */
    void (*before_edit)(void *user, int kind);
    void (*after_edit)(void *user, int start, int removed, int inserted);
    bool (*undo)(void *user, bool redo);
    /* True means the command was handled. The callback owns its history.
     * Enter, Tab and unmodified Backspace are offered before default edits. */
    bool (*command)(void *user, int key, int mods);
} cui_rich_document;
typedef struct cui_rich_editor_opts {
    cui_size width;
    float height; /* Negative fills parent; zero uses 320 points. */
    float size;   /* Zero uses theme body size. */
    bool read_only;
} cui_rich_editor_opts;
typedef struct cui_rich_editor_result {
    bool changed, selection_changed, refused, focused;
    cui_rect rect;
    float height;
} cui_rich_editor_result;
typedef struct cui_rich_row {
    int start, end;
    cui_rect rect;
} cui_rich_row;

CUI_API cui_rich_editor_result cui_rich_editor_ex(cui_ctx *ui, const char *id,
    cui_rich_document *document, const cui_rich_editor_opts *opts);
enum { CUI_RICH_CUT, CUI_RICH_COPY, CUI_RICH_PASTE, CUI_RICH_SELECT_ALL,
       CUI_RICH_UNDO, CUI_RICH_REDO };
/* Menu actions use the same document splice and history hooks as the keyboard.
 * Mutation respects the read_only option from the last editor frame. */
CUI_API cui_rich_editor_result cui_rich_editor_action(cui_ctx *ui, const char *id,
    cui_rich_document *document, int action);
CUI_API void cui_rich_editor_select(cui_rich_document *document, int anchor, int cursor);
/* Restore the document's single keyboard focus after a toolbar command. */
CUI_API void cui_rich_editor_focus(cui_ctx *ui, const char *id);
/* Geometry is from the completed CUI layout, in viewport coordinates. It is
 * available after end_frame; false until the first completed layout. */
CUI_API bool cui_rich_editor_geometry(cui_ctx *ui, const char *id, int offset, cui_rect *rect);
CUI_API int cui_rich_editor_row_count(cui_ctx *ui, const char *id);
CUI_API bool cui_rich_editor_row_at(cui_ctx *ui, const char *id, int index, cui_rich_row *row);
#endif
