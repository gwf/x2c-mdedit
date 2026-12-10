/* Appended after CUI's amalgamation. This adapter reuses the installed Markdown
 * parser, including delimiter matching, escapes, entities and link parsing. */
static void *cui_md_alloc(size_t n,void *user) {(void)user;return malloc(n);}
static void *cui_md_realloc(void *p,size_t n,void *user) {(void)user;return realloc(p,n);}
static void cui_md_free(void *p,void *user) {(void)user;free(p);}
typedef void (*cui_md_document_emit)(void *, const char *, int, unsigned, const char *, int);
void cui_markdown_document_inline(const char *source, int length,
                                 cui_md_document_emit emit, void *user) {
    cui_ctx scratch = {0};
    scratch.alloc.alloc = cui_md_alloc;
    scratch.alloc.realloc = cui_md_realloc;
    scratch.alloc.free = cui_md_free;
    md_inline in = md_parse_inline(&scratch, source, length, false);
    for (int i = 0; i < in.nruns; i++) {
        md_run *r = &in.runs[i];
        unsigned marks = (r->style & MS_STRONG ? 1 : 0) |
                         (r->style & MS_EM ? 2 : 0) |
                         (r->style & MS_CODE ? 4 : 0) |
                         (r->style & MS_STRIKE ? 8 : 0);
        md_link *link = r->link >= 0 ? &in.links[r->link] : NULL;
        if (r->style & MS_BREAK) emit(user, "\n", 1, 0, NULL, 0);
        else if (link && link->www) {
            char *url = malloc((size_t)link->len + 9);
            memcpy(url, "https://", 8); memcpy(url + 8, link->url, link->len);
            emit(user, r->p, r->len, marks, url, link->len + 8); free(url);
        } else emit(user, r->p, r->len, marks, link ? link->url : NULL, link ? link->len : 0);
    }
    while (scratch.arena_overflow) {
        struct cui_arena_block *next = scratch.arena_overflow->next;
        free(scratch.arena_overflow); scratch.arena_overflow = next;
    }
    free(scratch.arena);
}

/* Kind values match MdStyle; callers retain indentation and fenced-block state. */
int cui_markdown_document_block(const char *source, int length, int *offset, int *content_length) {
    md_line line = {source, length, 0}, content;
    int bytes = 0, level = 0;
    md_indent(line, &bytes); md_line trimmed = md_skip(line, bytes);
    *offset = bytes; *content_length = length - bytes;
    if (md_atx(trimmed, &level, &content)) {
        *offset = (int)(content.s-source); *content_length = content.len; return level;
    }
    if (md_hrule(trimmed)) return 11;
    if (trimmed.len && trimmed.s[0] == '>') {
        int skip = 1 + (trimmed.len > 1 && md_sp(trimmed.s[1]));
        *offset += skip; *content_length -= skip; return 9;
    }
    md_marker marker;
    if (md_list_marker(trimmed, &marker)) {
        int skip = marker.w;
        while (skip < trimmed.len && md_sp(trimmed.s[skip])) skip++;
        *offset += skip; *content_length -= skip;
        if (!marker.ordered && *content_length >= 3 && source[*offset] == '[' && source[*offset+2] == ']' &&
            (source[*offset+1] == ' ' || source[*offset+1] == 'x' || source[*offset+1] == 'X') &&
            (*content_length == 3 || md_sp(source[*offset+3]))) {
            int done = source[*offset+1] != ' ';
            skip = *content_length == 3 ? 3 : 4; *offset += skip; *content_length -= skip;
            return done ? 13 : 12;
        }
        return marker.ordered ? 8 : 7;
    }
    return 0;
}
