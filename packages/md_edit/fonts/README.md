# Markdown editor fonts

The editor uses Inter, Geist, and Geist Mono from CUI. The other 21 families
come from [Google Fonts revision 06bfe0d](https://github.com/google/fonts/tree/06bfe0d62a98375cb09c942fa18e68bd32cff057/ofl).
Each family directory includes its SIL Open Font License and copyright notice.

Atkinson Hyperlegible, Barlow, Crimson Text, IBM Plex Mono, Space Mono, and
Zilla Slab use upstream static faces. The rest use instances at weights 400 and
600. DM Sans, Literata, Newsreader, and Source Serif 4 use optical size 18.
Variable width, where available, is set to the regular width. The editor embeds
the font files in both builds and loads the selected family into CUI on first use.
