"""Rebuild English data from a local wordlist-english 1.2.1 tarball."""
import gzip
import hashlib
import json
from pathlib import Path
import re
import sys
import tarfile

root = Path(__file__).parent
archive = Path(sys.argv[1])
if hashlib.sha256(archive.read_bytes()).hexdigest() != '478eb732b831172d8212d26628fab33df08585b821fcfffa871760e060c76432':
    sys.exit('Expected wordlist-english-1.2.1.tgz')

# The source lists omit calendar names and several common editor terms.
extras = """monday tuesday wednesday thursday friday saturday sunday
january february march april may june july august september october november december
english american british offline checkbox checkboxes markdown mdedit wasm""".split()
words = {word: 35 for word in extras}
with tarfile.open(archive) as source:
    for level in (10, 20, 35, 40, 50, 55):
        for dialect in ('english', 'american', 'british'):
            data = source.extractfile(f'package/{dialect}-words-{level}.json')
            for word in json.load(data):
                if re.fullmatch('[a-z]+', word):
                    words[word] = min(level, words.get(word, level))
    (root / 'NOTICE').write_bytes(
        b'MDEdit uses a modified subset of SCOWL (wordlist-english 1.2.1).\n'
        b'Combined English, American and British lists through level 55,\n'
        b'limited to lowercase ASCII words and sorted with size levels.\n'
        b'MDEdit adds calendar names and common editing terms.\n\n'
        + source.extractfile('package/Copyright').read())

text = ''.join(f'{words[word]} {word}\n' for word in sorted(words))
with gzip.GzipFile(root / 'english.gz', 'wb', mtime=0) as out:
    out.write(text.encode('ascii'))
