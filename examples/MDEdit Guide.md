# MDEdit Guide

This guide describes every part of MDEdit: the toolbar, editing, formatting, Find, the sidebar, files, settings, and limits.

On a Mac, shortcuts use Command. In the browser, Ctrl also works for the file and sidebar shortcuts.

## The window

The window has three parts:

- The **toolbar** along the top holds editing commands.
- The **document** fills the middle. You type here.
- The **status bar** along the bottom shows the note name and caret position on the left, messages in the center, and line, word, and character counts on the right.

The optional **sidebar** on the left lists your notes. Its header and the toolbar line up as one header.

On a touchscreen, swipe up or down in the document or the notes list to scroll. Drag across a line to select text. To select several lines, hold for half a second before dragging. Drag the divider to resize the sidebar.

## The toolbar

From left to right, the toolbar has these controls:

- **Show sidebar** appears while the sidebar is hidden.
- **Undo** and **Redo** step through your changes.
- **Find** opens the Find bar.
- **Block type** sets the current paragraph to Text, Heading 1 to Heading 6, Quote, Code block, or Divider.
- **Bold**, **Italic**, **Strikethrough**, and **Inline code** format the selection.
- **Link** adds, changes, or removes a link.
- **Bulleted list**, **Numbered list**, and **Task list** change the current paragraph into a list item.
- **Save** stays beside Copy Markdown in the toolbar. When you have unsaved changes, tap Save to save without closing the note. A check mark confirms the save.
- **Copy Markdown** copies the whole note as Markdown.
- **Settings** holds view options, writing checks, and Markdown themes.

When space is limited, the formatting controls collapse into one **Format** button. Its menu starts with a row of icons for the marks, Link, and the lists. The block types follow as a list.

If **Pinned** is off in Settings, the toolbar fades when the pointer leaves it. Move the pointer back to the top of the window to show it again.

## Writing and moving

- Click to place the caret. Drag or Shift-click to select.
- Double-click selects a word. Triple-click selects a paragraph.
- Up and Down follow wrapped lines as you see them.
- Home and End, or Command-Left and Command-Right, move to the ends of the visible line.
- Ctrl-A and Ctrl-E also move to the start and end of the line, as in other Mac text fields.
- Command-A selects the whole note.
- Escape clears a selection.

## Formatting text

Select text, then use a toolbar button or a shortcut:

- Command-B makes text **bold**.
- Command-I makes text *italic*.
- Command-K adds a [link](https://commonmark.org/help/).
- The toolbar adds ~~strikethrough~~ and `inline code`.

With no selection, a format applies to the text you type next.

To add a link, select the text and press Command-K. Type the address and press Enter or choose **Apply**. To remove a link, open the same popover and choose the trash button. Escape closes the popover without a change.

## Blocks and lists

Type a prefix and a space at the start of a paragraph to change its type:

- `# ` through `###### ` make Heading 1 through Heading 6.
- `- `, `* `, or `+ ` start a bulleted list.
- `1. ` starts a numbered list.
- `> ` starts a quote.

The Block type menu also offers Code block and Divider.

In a list:

- Enter adds the next item.
- Enter on an empty item ends the list.
- Tab indents an item one level. Shift-Tab moves it back out.
- Lists nest up to eight levels.
- Backspace at the start of an item changes it back to a paragraph.

Click a task box to check or uncheck it. Undo and Redo include these clicks.

In a code block, Tab inserts four spaces.

## Copy, paste, and undo

- Command-C and Command-X copy and cut the selection.
- Command-V pastes. Text copied inside MDEdit keeps its formatting.
- **Copy Markdown** in the toolbar copies the whole note as Markdown source.
- Command-Z undoes. Command-Shift-Z or Command-Y redoes.

Undo history has no fixed step limit. It keeps up to 128 MiB of changes and discards the oldest changes only after that.

## Review

Pause after typing. A red squiggle marks a possible English spelling error. A second kind of squiggle marks repeated words such as “the the”.

Click a marked word or its squiggle. A menu opens beside the word. Click a correction or press Enter for the first one. Escape closes the menu. Command-Z undoes a correction.

Use F7 and Shift-F7 to move between marked words. Hover over a button at the bottom of the menu to see its name.

- **Ignore once** hides this occurrence until the next edit.
- **Ignore in this note** skips the word until you switch notes or reopen the note.
- **Add to dictionary** remembers the word across notes. Go to **Settings → Writing checks** to filter or remove learned words.
- The last two buttons switch spelling and repetition checks on or off. Press F7 to turn checks back on if there are no marks.

**Settings → Writing checks** also lets you turn on capitalization, repeated punctuation, and extra spaces. These three checks start off.

The checks run locally in Source and formatted views. Spelling covers common US and British English words. The checker skips code, link destinations, web addresses, and many technical terms. Names and uncommon words can still get a squiggle.

## Find

Press Command-F or choose **Find** in the toolbar.

- Type to highlight every match in the note.
- Enter or Command-G goes to the next match.
- Shift-Enter or Command-Shift-G goes to the previous match.
- The count after the arrows shows the current match and the total, such as `3/12`.
- Escape closes Find and returns to the document.

In a narrow window, Find uses a second row below the toolbar.

## Source view

Open **Settings** and turn on **Source** to edit the Markdown source directly. Turn it off to return to the formatted view.

Switching views does not change the file. Edits in the source view keep your exact spelling of the Markdown. Edits in the formatted view write standard Markdown for the paragraphs you change.

## Settings

**Settings** is the last button in the toolbar.

The **View** row has three toggles:

- **Pinned** keeps the toolbar visible.
- **Source** shows the Markdown source.
- **Dark** uses the dark interface theme.

In the touch web editor, choose **Settings** and select **Small**, **Default**, or **Large** under **Control size**. This changes button sizes without changing the note’s text size.

**Markdown Theme** lists **Default** and your saved styles. Choose **Custom…** to open the style editor. Changes preview while you make them.

The style editor has three tabs:

- **Text** sets the font family, body size, line spacing, and paragraph spacing.
- **Headings** sets each heading's size and colors. Drag a heading on the shared track. Each size stays between its neighbors.
- **Page** sets the text and page colors and the padding around the text.

Enter a name and choose **Save style** to keep the style. **Auto** restores a theme color. **Reset to defaults** previews the Default style.

## The sidebar

The sidebar shows the selected collection. The editor's first toolbar button shows the sidebar. Command-Shift-B shows or hides it. Drag the sidebar edge to change its width.

The sidebar header has these controls. On touchscreens, **Hide sidebar** is on the left and **Show or hide collections** is on the right.

- **Show or hide collections** opens or closes the collection picker.
- **Back** and **Forward** step through folders and documents you have visited.
- **Reload** reads the folders again after files change.
- **Open folder** (desktop app) shows any folder on your Mac.
- **Hide sidebar** closes the sidebar.

**Notes** returns to the folder the sidebar started with. Its subfolders appear before its notes. Click a breadcrumb segment to show that folder at the top. Select the current folder in the breadcrumb for **+** to create a note there.

Each note shows its title, which is its first level-one heading. A note without one shows its file name.

- Click a folder's row to open or close it. The folder icon shows which.
- Point at a folder's icon and it fills in. Click it to show only that folder.
- Select a folder and click its **+** to start a new note inside it. Type a name where the note will appear and press Return. Press Escape or click elsewhere to cancel.
- An empty folder dims when you open it.
- Click a note to open it. Select a note or folder to show its bookmark. Drag a pin by its handle to reorder it.
- Select a pinned note in the collection picker for its table of contents. You can hide the picker and keep the outline open.
- Select a note for its Trash button. Select an item in Trash for its Restore button.

The footer at the bottom of the sidebar says what the item under the pointer does.

The highlighted row shows the available actions. The open note stays bold when you select a folder. A dot means the note has unsaved changes. The colored icon marks the active collection.

## Files

- Command-N starts a new note. Type its name in the field that appears and press Enter.
- Command-O opens a note.
- Command-S saves. Command-Shift-S saves under a new name.
- Command-W closes the note.

In the touch web editor, select **Notes**, tap **+**, enter a name and press Return to create a Markdown file. MDEdit adds the .md extension if needed.

Choose **Save** to write your changes. Wait for the check mark before leaving. A browser recovery draft is separate from the saved note. If MDEdit restores a draft, review it and choose **Save** to keep the changes in the note.

Closing a modified note gives you a choice to save, discard, or cancel.

If another program changes a file after you open it, Save stops and offers Save As. Your text stays in the editor.

In the browser, notes are stored in this browser for this site. They are not files on your computer. Clearing site data removes them. The Home Screen app and the ordinary web editor use separate libraries.

## Supported Markdown

MDEdit supports:

- Headings, levels 1 to 6
- Paragraphs
- Bold, italic, strikethrough, and inline code
- Inline links
- Bulleted, numbered, and task lists, nested up to eight levels
- Block quotes
- Fenced code blocks with light syntax tinting
- Horizontal rules

MDEdit does not support tables, images, HTML, reference links, footnotes, math, or underlined (setext) headings. That syntax shows as plain text and stays unchanged in the file.

## Limits

- A note can hold up to 16 MiB of Markdown.
- A note can hold up to 4,095 different link addresses and code-block languages.
- MDEdit does not yet support right-to-left text or input-method composition shown inline.

## Getting the examples back

These examples appear when the library is empty.

- **Desktop app:** the library is the folder `Documents/MDEdit` in your home folder. To get the examples back, move every file out of that folder and start MDEdit again without a file.
- **Browser:** clear this site's data in your browser and reload the page. Clearing site data also removes every other note saved here.
