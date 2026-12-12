"""Use the packager's icon and manifest in both local previews."""
from pathlib import Path
import sys
from zipfile import ZipFile

archive, *previews = map(Path, sys.argv[1:])
with ZipFile(archive) as package:
    files = package.namelist()
    for name in ('app-icon.png', 'app.webmanifest'):
        member = f'{archive.stem}/{name}'
        if files.count(member) != 1:
            sys.exit(f'{archive}: expected one {member}, found {files.count(member)}')
        data = package.read(member)
        for directory in previews:
            (directory / name).write_bytes(data)
