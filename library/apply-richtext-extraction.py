#!/usr/bin/env python3
"""Add an editor policy to CUI 1.3.1's shared Markdown inline layout.

The default Markdown entry point keeps its original whitespace semantics.
The rich editor calls the same implementation with preserved whitespace.
Input and output paths must be build-local copies, never the installed package.
"""
import pathlib
import sys

source = pathlib.Path(sys.argv[1]).read_text()
def replace_once(old, new):
    global source
    if source.count(old) != 1:
        raise SystemExit('CUI extraction anchor is missing or ambiguous: ' + old[:90])
    source = source.replace(old, new, 1)
replace_once('static void md_layout(cui_ctx *ui, const md_inline *in, const md_font *f, float W, int align, md_lay *L) {',
             'static void md_layout_ex(cui_ctx *ui, const md_inline *in, const md_font *f, float W, int align, md_lay *L, bool preserve) {')
replace_once('''        if (md_space_char(R->p[bi])) {
            if (sp_run < 0)''', '''        if (md_space_char(R->p[bi])) {
            if (preserve) {
                float sw = md_piece_w(ui, f, R, bi, bi + 1);
                if (x > 0 && x + sw > W) { md_finish_line(L, &first, x, W, align); x = 0; }
                md_seg_add(ui, L, in, ri, R->p + bi, 1, x, sw);
                x += sw; bi++; continue;
            }
            if (sp_run < 0)''')
replace_once('''    if (L->n > first) md_finish_line(L, &first, x, W, align);
}

/* ------------------------------------------------------------------------ */
/* Painting''', '''    if (L->n > first || (preserve && L->lines == 0)) md_finish_line(L, &first, x, W, align);
}

static void md_layout(cui_ctx *ui, const md_inline *in, const md_font *f, float W, int align, md_lay *L) {
    md_layout_ex(ui, in, f, W, align, L, false);
}

/* ------------------------------------------------------------------------ */
/* Painting''')
pathlib.Path(sys.argv[2]).write_text(source)
