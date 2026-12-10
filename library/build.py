#!/usr/bin/env python3
"""Build the additive rich-text component against the installed CUI 1.3.1.

The original installed archive is never replaced. The pinned upstream text
sources supply the existing parser/layout and editing helpers. Their original
external entry points are renamed in this translation unit to avoid replacing
the installed widgets. All downloads, intermediate sources and objects are
kept in this application's builds directory.
"""
import argparse
import fcntl
import hashlib
import json
import pathlib
import re
import shutil
import subprocess
import tarfile
import urllib.request

HERE = pathlib.Path(__file__).resolve().parent
APP = HERE.parent
BUILD = APP / "builds" / "richtext"
PACKAGE = pathlib.Path.home() / ".local/x2c/packages/x2cui"

def run(*args):
    subprocess.run([str(a) for a in args], check=True)

def build():
    BUILD.mkdir(parents=True, exist_ok=True)
    dependency = json.loads((PACKAGE / "dependency-darwin.json").read_text())
    source = next(s for s in dependency["sources"] if s["name"] == "cui")
    if dependency["version"] != "1.3.1":
        raise SystemExit("This extension requires the inspected installed CUI 1.3.1.")
    archive = BUILD / "CUI-1.3.1.tar.gz"
    if not archive.exists():
        download = BUILD / "CUI-1.3.1.tar.gz.downloading"
        urllib.request.urlretrieve(source["url"], download)
        if hashlib.sha256(download.read_bytes()).hexdigest() != source["sha256"]:
            raise SystemExit("Downloaded CUI archive does not match the installed package pin.")
        download.replace(archive)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != source["sha256"]:
        raise SystemExit("CUI source archive does not match the installed package pin.")
    upstream = BUILD / source["root"]
    if not upstream.exists():
        with tarfile.open(archive) as tar:
            # Only source/header inputs are needed by this additive component.
            members = [m for m in tar.getmembers()
                       if m.name.startswith(source["root"] + "/src/")
                       or m.name.startswith(source["root"] + "/include/")]
            tar.extractall(BUILD, members=members, filter="data")
    markdown = BUILD / "cui_markdown.c"
    run("python3", HERE / "apply-richtext-extraction.py",
        upstream / "src/cui_markdown.c", markdown)
    textedit = upstream / "src/cui_textedit.c"
    originals = textedit.read_text() + "\n" + markdown.read_text()
    names = sorted(set(re.findall(
        r"^(?:bool|int|void|float|cui_\w+)\s+(cui_\w+)\s*\(",
        originals, flags=re.MULTILINE)))
    unit = BUILD / "richtext.c"
    unit.write_text(
        "/* Built from the installed package's pinned upstream sources. */\n"
        + "".join(f"#define {name} x2c_rich_private_{name}\n" for name in names)
        + f'#include "{textedit}"\n#include "{markdown}"\n'
        + f'#include "{HERE / "cui_zz_richtext.c"}"\n'
        + f'#include "{HERE / "cui_markdown_document.c"}"\n')
    obj = BUILD / "richtext.o"
    run("cc", "-std=c11", "-O2", "-g", "-Wall", "-Wextra",
        "-Wno-unused-function", "-I", PACKAGE / "native/include",
        "-I", upstream / "src", "-I", HERE, "-c", unit, "-o", obj)
    library = BUILD / "libcui-richtext.a"
    if library.exists():
        library.unlink()
    run("ar", "rcs", library, obj)
    manifest = {
        "base_version": dependency["version"],
        "upstream_sha256": source["sha256"],
        "base_archive_sha256": hashlib.sha256((PACKAGE / "native/lib/libcui.a").read_bytes()).hexdigest(),
        "extension_sha256": hashlib.sha256(library.read_bytes()).hexdigest(),
        "sources": {p.name: hashlib.sha256(p.read_bytes()).hexdigest()
                    for p in HERE.iterdir() if p.suffix in (".c", ".h", ".py")},
    }
    (BUILD / "richtext-manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    print(library)

def install():
    # Installation is deliberately separate from building and verification.
    library = BUILD / "libcui-richtext.a"
    if not library.exists():
        raise SystemExit("Build and verify the extension before installation.")
    for header in HERE.glob("*.h"):
        shutil.copy2(header, PACKAGE / "native/include/cui" / header.name)
    shutil.copy2(library, PACKAGE / "native/lib" / library.name)
    shutil.copy2(BUILD / "richtext-manifest.json", PACKAGE / "native/lib/richtext-manifest.json")
    # Package native inputs also reach x2c's compile-time helper linker. A
    # command-line .a or -l input alone does not reach that linker.
    response = PACKAGE / "builds/x2cui.native.rsp"
    content = response.read_text()
    entry = '"{package}/native/lib/libcui-richtext.a"'
    if entry not in content:
        backup = BUILD / "x2cui.native.rsp.before-richtext"
        if not backup.exists():
            backup.write_text(content)
        response.write_text(content + entry + "\n")
    print("Installed additive rich-text component; base libcui.a unchanged.")

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("build", "install"), default="build", nargs="?")
    args = parser.parse_args()
    BUILD.mkdir(parents=True, exist_ok=True)
    with (BUILD / "build.lock").open("w") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        (build if args.action == "build" else install)()
