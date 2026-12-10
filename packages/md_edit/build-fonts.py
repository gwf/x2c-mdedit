"""Embed the editor's local TrueType assets for native and WebAssembly."""

from pathlib import Path
import sys
from tempfile import NamedTemporaryFile


ROOT = Path(__file__).resolve().parent
FAMILIES = (
    'Atkinson Hyperlegible', 'Barlow', 'DM Sans', 'Figtree', 'Instrument Sans',
    'Manrope', 'Public Sans', 'Rubik', 'Work Sans',
    'Alegreya', 'Cormorant Garamond', 'Crimson Text', 'Literata', 'Newsreader',
    'Source Serif 4', 'Vollkorn', 'Zilla Slab',
    'IBM Plex Mono', 'Inconsolata', 'JetBrains Mono', 'Space Mono',
)


def write_catalog(out):
    for i, family in enumerate(FAMILIES):
        for variant in ('Regular', 'Strong'):
            data = (ROOT / 'fonts' / family / (variant + '.ttf')).read_bytes()
            out.write(f'static const unsigned char font_{i}_{variant}[] =\n')
            for begin in range(0, len(data), 64):
                escaped = ''.join(f'\\{byte:03o}' for byte in data[begin:begin + 64])
                out.write(f'"{escaped}"\n')
            out.write(';\n')
    out.write('static const FontFamily font_families[] = {\n')
    for i in range(len(FAMILIES)):
        regular, strong = f'font_{i}_Regular', f'font_{i}_Strong'
        out.write(f'    {{{{{regular}, sizeof {regular} - 1}}, '
                  f'{{{strong}, sizeof {strong} - 1}}}},\n')
    names = ('Inter', 'Geist', 'Geist Mono', *FAMILIES)
    out.write('};\nstatic const char *const font_names[] = {\n')
    for family in names:
        out.write(f'    "{family}",\n')
    out.write('};\nstatic const char *const font_keys[] = {\n')
    for family in names:
        out.write(f'    "{family.lower().replace(" ", "-")}",\n')
    out.write('};\n_Static_assert(sizeof font_families / sizeof *font_families '
              '== MD_FONT_BUNDLED, "font cache and catalog size must agree");\n')


if __name__ == '__main__':
    output = Path(sys.argv[1])
    output.parent.mkdir(parents=True, exist_ok=True)
    with NamedTemporaryFile(mode='w', dir=output.parent, delete=False) as temp:
        write_catalog(temp)
    Path(temp.name).replace(output)
