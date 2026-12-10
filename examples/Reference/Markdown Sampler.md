# Markdown Sampler

This note uses every kind of Markdown that MDEditor supports. Use it to check formatting, editing, and Source view.

## Headings

# Heading level 1
## Heading level 2
### Heading level 3
#### Heading level 4
##### Heading level 5
###### Heading level 6

## Inline formatting

Plain text, **bold text**, *italic text*, ~~strikethrough text~~, and `inline code`.

Marks can combine: ***bold italic***, **bold with `code` inside**, and *italic with a [link](https://example.com) inside*.

Links can point anywhere: [CommonMark help](https://commonmark.org/help/), [a page anchor](https://example.com/guide#install), and [a long address](https://example.com/a/very/long/path/that/keeps/going/to/test/wrapping/in/narrow/windows?with=query&and=more).

## Paragraphs and wrapping

This paragraph is long on purpose. It should wrap across several lines in an ordinary window, and across many more in a narrow one. Up and Down should follow the wrapped lines as you see them, not the hidden line breaks in the file. Try placing the caret in the middle of this paragraph and pressing Up and Down a few times.

A second paragraph follows the first. Formatted edits keep one blank line between paragraphs.

## Bulleted list

- First item
- Second item with **bold** and *italic*
  - Nested item
    - Deeper nested item
      - Fourth level
  - Back to the second level
- Third item

## Numbered list

1. Preheat the oven.
2. Mix the dry ingredients.
3. Fold in the wet ingredients.
   1. Do not overmix.
   2. Stop when no flour shows.
4. Bake for 25 minutes.

## Task list

- [ ] An open task
- [x] A finished task
- [ ] A task with a [link](https://example.com)
  - [ ] A nested task
  - [x] A finished nested task

## Quote

> A quote can hold **formatting**, *emphasis*, and `code`.

> A second quote follows the first one.

## Code blocks

```c
#include <stdio.h>

int main(void) {
  const char *name = "world";
  printf("Hello, %s!\n", name);
  return 0;
}
```

```python
def greet(name: str) -> str:
    """Return a greeting."""
    return f"Hello, {name}!"

print(greet("world"))
```

```
A code block with no language.
    Indented lines keep their spaces.
```

## Divider

Text above the divider.

---

Text below the divider.

## Unicode

Accented letters: naïve, résumé, façade, Ångström.

Other scripts: 日本語, 中文, 한국어, Ελληνικά, Русский.

Symbols: — – … “quotes” ‘single’ € £ ¥ © ™ → ← ✓.

Emoji: 🙂 🚀 📝 🌍.

## Not supported

The lines below show syntax that MDEditor does not format. It stays as plain text and is saved unchanged.

| Column | Table |
| ------ | ----- |
| tables | are not supported |

![An image](https://example.com/image.png)

Footnote reference[^1].

[^1]: Footnotes are not supported.
