/* Event-driven regression tests for the reusable CUI rich-text control. */
#include "cui_richtext.h"
#include <cui/cui_render.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

enum { CAP = 4096 };
typedef struct fixture {
    cui_ctx *ui;
    cui_sw_renderer *sw;
    char text[2][CAP], clipboard[CAP];
    cui_rich_style style[2][CAP];
    cui_rich_document doc[2];
    cui_rich_editor_result result[2];
    cui_id bold_id;
    float width;
    bool two, read_only;
    int before_count, after_count, edit_start, removed, inserted;
} fixture;
static int checks, failures;
static const char *case_name;
#define CHECK(expr) do { checks++; if (!(expr)) { failures++; fprintf(stderr,"FAIL %s:%d [%s]: %s\n",__FILE__,__LINE__,case_name, #expr); } } while(0)
#define SAME(actual, expected) do { const char *a_=(actual), *b_=(expected); checks++; if(strcmp(a_,b_)) { failures++; fprintf(stderr,"FAIL [%s] text <%s>, expected <%s>\n",case_name,a_,b_); } } while(0)
static void clipboard_set(void *user,const char *text) {
    fixture *f=user;snprintf(f->clipboard,sizeof f->clipboard,"%s",text);
}
static const char *clipboard_get(void *user) {return ((fixture *)user)->clipboard;}
static void before_edit(void *user,int kind) {(void)kind;((fixture *)user)->before_count++;}
static void after_edit(void *user,int start,int removed,int inserted) {
    fixture *f=user;f->after_count++;f->edit_start=start;f->removed=removed;f->inserted=inserted;
}
static void build(fixture *f) {
    cui_ctx *ui=f->ui;
    cui_column(ui,.width=CUI_FILL,.height=CUI_FILL,.pad=16,.gap=8) {
        bool bold=cui_button(ui,"Bold");f->bold_id=cui_last_id(ui);
        if(bold) {
            cui_rich_document *d=&f->doc[0];
            int a=d->anchor<d->cursor?d->anchor:d->cursor,b=d->anchor>d->cursor?d->anchor:d->cursor;
            for(int i=a;i<b;i++)d->style[i].marks|=CUI_RICH_BOLD;
            d->typing.marks|=CUI_RICH_BOLD;
            cui_rich_editor_focus(ui,"first");
        }
        cui_rich_editor_opts opts={.width=CUI_PX(f->width),.height=f->two?240:600,.read_only=f->read_only};
        f->result[0]=cui_rich_editor_ex(ui,"first",&f->doc[0],&opts);
        if(f->two)f->result[1]=cui_rich_editor_ex(ui,"second",&f->doc[1],&opts);
    }
}
static void frame(fixture *f,int count) {
    for(int i=0;i<count;i++) {cui_begin_frame(f->ui,1.0f/60);build(f);cui_end_frame(f->ui);}
}
static fixture *open_fixture(const char *text,float width) {
    fixture *f=calloc(1,sizeof *f);f->width=width;
    f->sw=cui_sw_create();f->ui=cui_create(&(cui_ctx_desc){.renderer=cui_sw_iface(f->sw)});
    cui_set_viewport(f->ui,900,760,1);cui_set_reduced_motion(f->ui,true);
    cui_set_platform(f->ui,&(cui_platform_iface){.user=f,.set_clipboard=clipboard_set,.get_clipboard=clipboard_get});
    for(int i=0;i<2;i++)f->doc[i]=(cui_rich_document){.text=f->text[i],.style=f->style[i],.capacity=CAP,.user=f,.before_edit=before_edit,.after_edit=after_edit};
    snprintf(f->text[0],CAP,"%s",text);f->doc[0].length=(int)strlen(text);
    frame(f,4);return f;
}
static void close_fixture(fixture *f) {cui_destroy(f->ui);cui_sw_destroy(f->sw);free(f);}
static void key(fixture *f,cui_key key,int mods) {
    cui_input_key(f->ui,key,true,mods);cui_input_key(f->ui,key,false,mods);frame(f,2);
}
static void type(fixture *f,const char *text) {cui_input_text(f->ui,text);frame(f,2);}
static void select_at(fixture *f,int anchor,int cursor) {
    cui_rich_editor_select(&f->doc[0],anchor,cursor);cui_rich_editor_focus(f->ui,"first");frame(f,2);
}
static cui_rect geometry(fixture *f,const char *id,int offset) {
    cui_rect r={0};CHECK(cui_rich_editor_geometry(f->ui,id,offset,&r));return r;
}
static void click(fixture *f,float x,float y) {
    cui_input_mouse_move(f->ui,x,y);frame(f,1);
    cui_input_mouse_button(f->ui,CUI_MOUSE_LEFT,true);frame(f,1);
    cui_input_mouse_button(f->ui,CUI_MOUSE_LEFT,false);frame(f,2);
}
static void click_offset(fixture *f,const char *id,int offset) {
    cui_rect r=geometry(f,id,offset);click(f,r.x+0.25f,r.y+r.h/2);
}
static bool boundary(cui_rich_document *d,int offset) {
    return offset>=0 && offset<=d->length && (((unsigned char)d->text[offset]&0xc0)!=0x80);
}
static void test_desired_x(void) {
    case_name="desired x through empty and short rows";
    fixture *f=open_fixture("abcdefghij\n\nx\nabcdefghij",700);cui_rich_document *d=&f->doc[0];
    select_at(f,8,8);cui_rect first=geometry(f,"first",8);
    key(f,CUI_KEY_DOWN,0);CHECK(d->cursor==11);
    key(f,CUI_KEY_DOWN,0);CHECK(d->cursor==13);
    key(f,CUI_KEY_DOWN,0);CHECK(d->cursor==22);
    cui_rect last=geometry(f,"first",d->cursor);CHECK(fabsf(first.x-last.x)<1);
    key(f,CUI_KEY_UP,0);CHECK(d->cursor==13);
    key(f,CUI_KEY_UP,0);CHECK(d->cursor==11);
    key(f,CUI_KEY_UP,0);CHECK(d->cursor==8);
    key(f,CUI_KEY_DOWN,CUI_MOD_SHIFT);key(f,CUI_KEY_DOWN,CUI_MOD_SHIFT);key(f,CUI_KEY_DOWN,CUI_MOD_SHIFT);
    CHECK(d->anchor==8 && d->cursor==22);
    key(f,CUI_KEY_UP,0);key(f,CUI_KEY_LEFT,0);key(f,CUI_KEY_DOWN,0);
    CHECK(d->cursor==14);
    close_fixture(f);
}
static void test_variable_heights(void) {
    case_name="adjacent rows with different block heights";
    fixture *f=open_fixture("abcdefghij\nabcdefghij\nabcdefghij\nabcdefghij",700);
    for(int i=11;i<22;i++)f->style[0][i].kind=CUI_RICH_H1;
    for(int i=33;i<=43;i++) {f->style[0][i].kind=CUI_RICH_BULLET;f->style[0][i].depth=2;}
    frame(f,3);select_at(f,0,0);
    key(f,CUI_KEY_DOWN,0);CHECK(f->doc[0].cursor==11);
    key(f,CUI_KEY_DOWN,0);CHECK(f->doc[0].cursor==22);
    key(f,CUI_KEY_DOWN,0);CHECK(f->doc[0].cursor==33);
    key(f,CUI_KEY_UP,0);CHECK(f->doc[0].cursor==22);
    key(f,CUI_KEY_UP,0);CHECK(f->doc[0].cursor==11);
    key(f,CUI_KEY_UP,0);CHECK(f->doc[0].cursor==0);
    close_fixture(f);
}
static int visual_row(fixture *f,int offset) {
    cui_rect point=geometry(f,"first",offset);int n=cui_rich_editor_row_count(f->ui,"first");
    for(int i=0;i<n;i++) {cui_rich_row row;CHECK(cui_rich_editor_row_at(f->ui,"first",i,&row));if(fabsf(row.rect.y-point.y)<1)return i;}
    return -1;
}
static void test_wrapping(void) {
    case_name="soft wraps and resize";
    fixture *f=open_fixture("The quick brown fox jumps over the lazy dog and then returns home. The quick brown fox jumps over the lazy dog and then returns home.",180);
    CHECK(cui_rich_editor_row_count(f->ui,"first")>=4);
    select_at(f,4,4);int row=visual_row(f,4);key(f,CUI_KEY_DOWN,0);CHECK(visual_row(f,f->doc[0].cursor)==row+1);
    key(f,CUI_KEY_DOWN,0);CHECK(visual_row(f,f->doc[0].cursor)==row+2);
    key(f,CUI_KEY_UP,0);CHECK(visual_row(f,f->doc[0].cursor)==row+1);
    key(f,CUI_KEY_UP,0);CHECK(f->doc[0].cursor==4);
    cui_rich_row first_row;CHECK(cui_rich_editor_row_at(f->ui,"first",0,&first_row));
    key(f,CUI_KEY_END,0);CHECK(f->doc[0].cursor==first_row.end);
    CHECK(visual_row(f,f->doc[0].cursor)==0);
    key(f,CUI_KEY_LEFT,0);CHECK(f->doc[0].cursor<first_row.end);
    key(f,CUI_KEY_RIGHT,0);key(f,CUI_KEY_RIGHT,0);
    CHECK(f->doc[0].cursor>first_row.end || visual_row(f,f->doc[0].cursor)==1);
    select_at(f,4,19);int narrow=cui_rich_editor_row_count(f->ui,"first");
    f->width=500;frame(f,4);CHECK(cui_rich_editor_row_count(f->ui,"first")<narrow);
    CHECK(f->doc[0].anchor==4 && f->doc[0].cursor==19);
    close_fixture(f);
}
static void test_pointer_selection(void) {
    case_name="pointer drag and shift-click";
    fixture *f=open_fixture("abcdefghij\nklmnopqrst",700);
    click_offset(f,"first",3);CHECK(f->doc[0].cursor==3 && f->doc[0].anchor==3);
    cui_rect a=geometry(f,"first",2),b=geometry(f,"first",16);
    cui_input_mouse_move(f->ui,a.x+.25f,a.y+a.h/2);frame(f,30);
    cui_input_mouse_button(f->ui,CUI_MOUSE_LEFT,true);frame(f,1);
    cui_input_mouse_move(f->ui,b.x+.25f,b.y+b.h/2);frame(f,1);
    cui_input_mouse_button(f->ui,CUI_MOUSE_LEFT,false);frame(f,2);
    CHECK(f->doc[0].anchor==2 && f->doc[0].cursor==16);
    type(f,"Q");SAME(f->text[0],"abQpqrst");
    close_fixture(f);
}
static void test_clipboard_unicode(void) {
    case_name="Unicode scalar editing and clipboard";
    fixture *f=open_fixture("ab",700);select_at(f,1,1);type(f,"é中🙂");
    SAME(f->text[0],"aé中🙂b");CHECK(f->doc[0].cursor==10);
    key(f,CUI_KEY_LEFT,0);CHECK(f->doc[0].cursor==6);
    key(f,CUI_KEY_LEFT,0);CHECK(f->doc[0].cursor==3);
    key(f,CUI_KEY_DELETE,0);SAME(f->text[0],"aé🙂b");
    key(f,CUI_KEY_BACKSPACE,0);SAME(f->text[0],"a🙂b");CHECK(f->doc[0].cursor==1);
    select_at(f,5,1);key(f,CUI_KEY_C,CUI_MOD_PRIMARY);SAME(f->clipboard,"🙂");
    key(f,CUI_KEY_X,CUI_MOD_PRIMARY);SAME(f->text[0],"ab");SAME(f->clipboard,"🙂");
    key(f,CUI_KEY_V,CUI_MOD_PRIMARY);SAME(f->text[0],"a🙂b");
    CHECK(boundary(&f->doc[0],f->doc[0].cursor));CHECK(boundary(&f->doc[0],f->doc[0].anchor));
    select_at(f,0,f->doc[0].length);snprintf(f->clipboard,CAP,"one\r\ntwo\nthree");key(f,CUI_KEY_V,CUI_MOD_PRIMARY);
    SAME(f->text[0],"one\ntwo\nthree");
    close_fixture(f);
}
static void test_toolbar_focus(void) {
    case_name="toolbar preserves selection and typing focus";
    fixture *f=open_fixture("alpha beta gamma",700);select_at(f,6,10);
    cui_rect button=cui_get_rect(f->ui,f->bold_id);click(f,button.x+button.w/2,button.y+button.h/2);
    CHECK(f->doc[0].anchor==6 && f->doc[0].cursor==10);
    for(int i=6;i<10;i++)CHECK(f->style[0][i].marks&CUI_RICH_BOLD);
    type(f,"B");SAME(f->text[0],"alpha B gamma");CHECK(f->style[0][6].marks&CUI_RICH_BOLD);
    CHECK(!(f->style[0][5].marks&CUI_RICH_BOLD));CHECK(!(f->style[0][7].marks&CUI_RICH_BOLD));
    for(int i=0;i<4;i++) {
        button=cui_get_rect(f->ui,f->bold_id);click(f,button.x+button.w/2,button.y+button.h/2);
        type(f,"x");key(f,CUI_KEY_LEFT,0);key(f,CUI_KEY_RIGHT,0);
    }
    SAME(f->text[0],"alpha Bxxxx gamma");CHECK(f->doc[0].cursor==11);
    close_fixture(f);
}
static void test_two_editors(void) {
    case_name="two editors isolate keyboard focus";
    fixture *f=open_fixture("first",700);f->two=true;snprintf(f->text[1],CAP,"second");f->doc[1].length=6;frame(f,4);
    click_offset(f,"second",0);type(f,"B");SAME(f->text[0],"first");SAME(f->text[1],"Bsecond");
    click_offset(f,"first",0);type(f,"A");SAME(f->text[0],"Afirst");SAME(f->text[1],"Bsecond");
    close_fixture(f);
}
static void test_repeated_keys(void) {
    case_name="repeated input events in one frame";
    fixture *f=open_fixture("abcdef\nabcdef\nabcdef\nabcdef",700);select_at(f,0,0);
    for(int i=0;i<3;i++)cui_input_key(f->ui,CUI_KEY_RIGHT,true,0);
    cui_input_key(f->ui,CUI_KEY_RIGHT,false,0);frame(f,2);CHECK(f->doc[0].cursor==3);
    for(int i=0;i<2;i++)cui_input_key(f->ui,CUI_KEY_DOWN,true,0);
    cui_input_key(f->ui,CUI_KEY_DOWN,false,0);frame(f,2);CHECK(f->doc[0].cursor==17);
    close_fixture(f);
}
static void test_refused_and_readonly(void) {
    case_name="refused edits are atomic and read-only blocks mutation";
    fixture *f=open_fixture("abcd",700);select_at(f,2,2);f->doc[0].capacity=5;
    cui_input_text(f->ui,"é");frame(f,1);
    SAME(f->text[0],"abcd");CHECK(f->doc[0].cursor==2 && f->doc[0].anchor==2);CHECK(f->result[0].refused);
    CHECK(f->before_count==0 && f->after_count==0);
    f->read_only=true;f->doc[0].capacity=CAP;frame(f,2);
    type(f,"Q");key(f,CUI_KEY_BACKSPACE,0);key(f,CUI_KEY_DELETE,0);SAME(f->text[0],"abcd");
    select_at(f,1,3);key(f,CUI_KEY_C,CUI_MOD_PRIMARY);SAME(f->clipboard,"bc");
    key(f,CUI_KEY_X,CUI_MOD_PRIMARY);SAME(f->text[0],"abcd");
    close_fixture(f);
}
static void test_scrolling(void) {
    case_name="wheel scrolling and page navigation";
    char text[CAP]={0};
    for(int i=0;i<50;i++)strcat(text,"abcdefghij\n");
    fixture *f=open_fixture(text,700);select_at(f,4,4);
    cui_rect before=geometry(f,"first",4),area=f->result[0].rect;
    cui_input_mouse_move(f->ui,area.x+area.w/2,area.y+area.h/2);frame(f,1);
    cui_input_scroll(f->ui,0,-4);frame(f,4);
    cui_rect after=geometry(f,"first",4);CHECK(after.y<before.y);
    CHECK(f->doc[0].cursor==4 && f->doc[0].anchor==4);
    key(f,CUI_KEY_PAGE_DOWN,0);CHECK(f->doc[0].cursor>4);
    cui_rect caret=geometry(f,"first",f->doc[0].cursor);
    CHECK(caret.y>=area.y-1 && caret.y+caret.h<=area.y+area.h+1);
    close_fixture(f);
}
static void test_multiline_transaction(void) {
    case_name="multiline replacement preserves attributes and emits one transaction";
    fixture *f=open_fixture("abCDxy",700);
    for(int i=0;i<2;i++)f->style[0][i].marks=CUI_RICH_ITALIC;
    for(int i=2;i<4;i++)f->style[0][i].marks=CUI_RICH_BOLD;
    for(int i=4;i<6;i++)f->style[0][i].marks=CUI_RICH_CODE;
    frame(f,2);select_at(f,4,2);f->doc[0].typing=f->style[0][2];
    snprintf(f->clipboard,CAP,"Q\n中");key(f,CUI_KEY_V,CUI_MOD_PRIMARY);SAME(f->text[0],"abQ\n中xy");
    CHECK(f->before_count==1 && f->after_count==1);
    CHECK(f->edit_start==2 && f->removed==2 && f->inserted==5);
    CHECK(f->doc[0].cursor==7 && f->doc[0].anchor==7);
    CHECK(f->style[0][0].marks==CUI_RICH_ITALIC && f->style[0][1].marks==CUI_RICH_ITALIC);
    for(int i=2;i<7;i++)CHECK(f->style[0][i].marks==CUI_RICH_BOLD);
    CHECK(f->style[0][7].marks==CUI_RICH_CODE && f->style[0][8].marks==CUI_RICH_CODE);
    close_fixture(f);
}
static void test_task_control(void) {
    case_name="task checkbox is an independent undoable control";
    fixture *f=open_fixture("first task\nsecond task",700);
    for(int i=0;i<=f->doc[0].length;i++)f->style[0][i].kind=CUI_RICH_TASK;
    frame(f,4);cui_rect text=geometry(f,"first",0);
    click(f,text.x-20,text.y+text.h/2);
    CHECK(f->style[0][0].kind==CUI_RICH_DONE);CHECK(f->style[0][11].kind==CUI_RICH_TASK);
    CHECK(f->before_count==1 && f->after_count==1);SAME(f->text[0],"first task\nsecond task");
    f->read_only=true;frame(f,2);text=geometry(f,"first",11);
    click(f,text.x-20,text.y+text.h/2);CHECK(f->style[0][11].kind==CUI_RICH_TASK);
    close_fixture(f);
}
int main(void) {
    test_desired_x();test_variable_heights();test_wrapping();test_pointer_selection();
    test_clipboard_unicode();test_toolbar_focus();test_two_editors();test_repeated_keys();test_refused_and_readonly();test_scrolling();
    test_multiline_transaction();
    test_task_control();
    printf("Rich text event checks: %d checks, %d failures\n",checks,failures);
    return failures?1:0;
}
