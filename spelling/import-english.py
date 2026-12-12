"""Regenerate the offline dictionary. Normal builds only read english.gz."""
import argparse
import csv
import gzip
import hashlib
from pathlib import Path
import re
import tarfile
from urllib.request import Request, urlopen

root = Path(__file__).resolve().parent
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--cache', type=Path, default=root.parent / 'builds' / 'wordlists')
parser.add_argument('--download', action='store_true', help='fetch missing inputs')
args = parser.parse_args()


def checked(name, url, sha256):
    path = args.cache / name
    if args.download and not path.exists():
        path.parent.mkdir(parents=True, exist_ok=True)
        request = Request(url, headers={"User-Agent": "MDEdit dictionary importer (https://github.com/gwf/x2c-mdedit)"})
        with urlopen(request, timeout=60) as response:
            data = response.read()
        if hashlib.sha256(data).hexdigest() != sha256:
            raise SystemExit(f'Unexpected content from {url}')
        path.write_bytes(data)
    if not path.exists():
        raise SystemExit(f'Missing {path}. Use --download to fetch the pinned inputs.')
    if hashlib.sha256(path.read_bytes()).hexdigest() != sha256:
        raise SystemExit(f'Unexpected checksum for {path}')
    return path


esdb = checked('esdb.tgz',
    'https://codeload.github.com/en-wl/wordlist-diff/tar.gz/refs/tags/rel-2026.02.25',
    'b7c6deeffb53a655945f572ed807ef12ec8647ccfa23fb7d6717233aa02ef1f9')
software = checked('cspell.tgz',
    'https://registry.npmjs.org/@cspell/dict-software-terms/-/dict-software-terms-5.4.11.tgz',
    '6ca6c5e9e7f480d9d99564c48c3993be48112371cce2a2c33dd1999067a0eb2c')
frequency = checked('written.csv',
    'https://lingevo.com/resources/oanc/oanc_wordfreq_written.csv',
    '855339c4623c94dd106e9f967e7b018f450019f97e0d8bf3eae27fc39f83e6e7')


def lowercase(data):
    # Preserve the distinction between ordinary words and case-sensitive names.
    return {word for word in data.decode().splitlines() if re.fullmatch('[a-z]+', word)}


words = set()
with tarfile.open(esdb) as source:
    prefix = 'wordlist-diff-rel-2026.02.25/'
    for spelling in ('en_US', 'en_GB-ise', 'en_GB-ize'):
        words.update(lowercase(source.extractfile(prefix + spelling + '.txt').read()))
    copyright = source.extractfile(prefix + 'Copyright').read().decode().split('===')[0]

with tarfile.open(software) as source:
    terms = gzip.decompress(source.extractfile('package/dict/softwareTerms.txt.gz').read())
    words.update(lowercase(terms))
    license_text = source.extractfile('package/LICENSE').read().decode()

# The checker folds initial capitals. Keep calendar names and MDEdit terminology.
words.update("""monday tuesday wednesday thursday friday saturday sunday
january february march april may june july august september october november december
english american british offline checkbox checkboxes markdown mdedit wasm""".split())

# Frequency only ranks existing words. Keep one byte per word, with zero reserved
# for missing entries. Doubling the count adds one point.
counts = dict.fromkeys(words, 0)
with frequency.open(encoding='utf-8') as f:
    for row in csv.DictReader(f):
        if row['lemma'] in counts:
            counts[row['lemma']] += int(row['count'])

with gzip.GzipFile(root / 'english.gz', 'wb', mtime=0) as out:
    for word, count in sorted(counts.items()):
        out.write(f'{1 + count.bit_length()} {word}\n'.encode('ascii'))

(root / 'NOTICE').write_text(f"""MDEdit uses lowercase ASCII entries from the standard US and British lists
of the English Speller Database (2026.02.25), https://wordlist.aspell.net/dicts/
and from softwareTerms in @cspell/dict-software-terms 5.4.11,
https://github.com/streetsidesoftware/cspell-dicts.
MDEdit adds calendar names and editing terms.

Suggestion ranking uses written word counts from https://lingevo.com/resources/.
Word lists by Lingevo (lingevo.com).
Contains data derived from the Open American National Corpus (OANC), https://anc.org/data/oanc/

{copyright.strip()}

{license_text.strip()}
""", encoding='utf-8')
print(f'{len(words):,} entries')
