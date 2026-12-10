// Renders the same Markdown through MdEditor and the CUI reference renderer.
import "x2cui" with Ui, Offscreen, TextField;
import "md_editor" with MdEditor, MdEditorOptions, MD_CAP;
#include "path.x"

int main(int argc, char **argv) {
  if (argc < 4) return 2;
  Path source = argv[1];
  int scroll = atoi(argv[3]);
  TextField text = TextField.new(MD_CAP * 4);
  defer {
    xfree(text.buffer);
    xfree(text);
  }
  text.set(source.read_text());
  MdEditor editor = auto MdEditor.new();
  Offscreen screen = auto Offscreen.open(1200, 900);
  Ui ui = screen.ui();
  for (int i = 0; i < 8; i++) {
    screen.begin();
    ui.row (width: fill, height: fill, pad: 20, gap: 20,
            bg: background, align: start) {
      ui.column (width: fill, height: fill, gap: 8) {
        ui.text("MdEditor", font: medium, color: text_secondary);
        editor.draw(ui, "editor", text.buffer, text.capacity,
                    (MdEditorOptions){.height = -1});
      }
      ui.column (width: fill, height: fill, gap: 8) {
        ui.text("cui_markdown", font: medium, color: text_secondary);
        ui.scroll (id: "reference", width: fill, height: fill, pad: 12) {
          ui.markdown("md", text.buffer);
        }
      }
    }
    if (i == 3 && scroll) {
      ui.id ("editor") ui.scroll_to("document-scroll", scroll);
      ui.scroll_to("reference", scroll);
    }
    screen.end();
  }
  screen.write_png(argv[2]);
  return 0;
}
